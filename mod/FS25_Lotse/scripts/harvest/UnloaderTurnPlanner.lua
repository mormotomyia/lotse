--[[
FS25_Lotse - UnloaderTurnPlanner
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Plans the unloader's own turn from its current pose to a target pose (position + heading), with the
unloader's turning radius, inside an allowed area (e.g. the harvested headland + the lane) and outside a
forbidden one (e.g. the chopper's turn corridor while the chopper is in it). Typical use: the chopper turns
180 degrees at the headland of a land, the unloader has to come back into (almost) the lane it came from,
heading the other way.

Search, cheapest first:
  1. forward only: every Dubins word (Dubins.lua) from start to goal, also with a straight piece after the
     start (0, the radius, or the caller's startExtensions, e.g. to leave a lane first) and/or a straight pre-goal extension (so the vehicle arrives aligned); the shortest valid one wins.
  2. only if no forward path fits, one reversing manoeuvre (e.g. a 3-point turn):
       forward arc from the start (left/right, 0..maxFirstAngle in angleStep steps),
       reverse arc or straight (left/straight/right, k * angleStep * radius long),
       forward Dubins (every word) to the goal.
     Levels of k are searched in increasing order, so the first level with a valid candidate has the least
     reverse length on the grid; within the level the shortest candidate wins.
A candidate is valid when every sample (step apart) is allowed and not forbidden.

Cost: forward 48 candidates (12 more per extra start extension); reversing at most maxReverseSteps levels of 13 * 3 * 6 = 234 Dubins solves
(arithmetic only). Each leg is validated once and the result cached (legs are shared between candidates);
a validation looks at every 8th sample first and stops at the first bad one. The number of leg validations
is capped by maxChecks (then the plan gives up with "no path"). Measured (radius 6, step 0.5): land U-turn
in a deep headland 1 validation / 89 samples; 8 m headland (3-point turn) 670 validations / ~3300 samples,
about 10 ms in LuaJIT; path.checks and path.samples report the numbers.

Path: list of points {x, z, yaw, curvature, forward, maxSpeed}, from the start pose to the goal pose, at most
step apart. yaw is the vehicle heading also while reversing, curvature is the steering (1/m, positive =
left), maxSpeed is set on reverse points only (maxReverseSpeed). At a cusp the last point of the forward
leg is followed by the first reverse point. Fields: length, reverseLength, type ("forward" | "reversing"),
word (legs as letters, upper case forward, lower case reverse, e.g. "LrLSR"), checks (leg validations
done), samples (isAllowed/isForbidden sample checks done), maxReverseSpeed.

Poses are world poses {x, z, yaw}, yaw = atan2(dirX, dirZ) (GIANTS: facing +z has its left at +x, yaw grows
when turning left). Dubins works in a frame with X = z, Y = x, t = yaw, where "L" is left.
Pure logic, no engine calls. Tests: tests/test_unloader_turn_planner.lua.
]]

UnloaderTurnPlanner = {}

UnloaderTurnPlanner.DEFAULTS = {
    step = 0.5,                     -- m between path points (and validation samples)
    maxReverseSpeed = 10 / 3.6,     -- m/s on reverse points
    maxChecks = 1500,               -- max. leg validations per plan
    angleStep = math.pi / 12,       -- grid of the reversing manoeuvre (first arc angle, reverse length / radius)
    maxFirstAngle = math.pi / 2,    -- largest forward arc before the reverse leg (the last leg can turn on)
    maxReverseSteps = 12,           -- longest reverse leg = maxReverseSteps * angleStep * radius
}

local DUBINS_WORDS = { "LSL", "LSR", "RSL", "RSR", "RLR", "LRL" }
local EPS = 1e-9

local function normalizeAngle(a)
    while a > math.pi do
        a = a - 2 * math.pi
    end
    while a <= -math.pi do
        a = a + 2 * math.pi
    end
    return a
end

------------------------------------------------------------------------------------------------------------------------
-- Legs: a primitive (constant curvature, forward or reverse) or a forward Dubins path
------------------------------------------------------------------------------------------------------------------------

--- pose after driving the distance u along a primitive leg
local function primitivePose(leg, u)
    local s = leg.sign * u
    local yaw = leg.yaw + leg.curvature * s
    local x, z
    if math.abs(leg.curvature) < EPS then
        x = leg.x + s * math.sin(leg.yaw)
        z = leg.z + s * math.cos(leg.yaw)
    else
        x = leg.x + (math.cos(leg.yaw) - math.cos(yaw)) / leg.curvature
        z = leg.z + (math.sin(yaw) - math.sin(leg.yaw)) / leg.curvature
    end
    return { x = x, z = z, yaw = yaw }
end

---@param sign number 1 forward, -1 reverse
local function newPrimitive(pose, curvature, length, sign)
    local leg = { x = pose.x, z = pose.z, yaw = pose.yaw, curvature = curvature, length = length, sign = sign,
                  forward = sign > 0 }
    leg.endPose = primitivePose(leg, length)
    local letter = curvature > EPS and "L" or (curvature < -EPS and "R" or "S")
    leg.word = leg.forward and letter or letter:lower()
    return leg
end

local function newDubins(from, to, radius, word)
    local path = Dubins.solve({ x = from.z, y = from.x, t = from.yaw }, { x = to.z, y = to.x, t = to.yaw }, radius,
                              { Dubins.PathType[word] })
    if path == nil then
        return nil
    end
    return { dubins = path, length = Dubins.length(path), forward = true, endPose = to, word = word }
end

local function samplePoints(leg, step)
    if leg.points then
        return leg.points
    end
    local points = {}
    if leg.dubins then
        for _, q in ipairs(Dubins.sampleMany(leg.dubins, step)) do
            table.insert(points, { x = q.y, z = q.x, yaw = normalizeAngle(q.t), curvature = q.curvature })
        end
    else
        local n = math.max(1, math.ceil(leg.length / step - EPS))
        for i = 0, n do
            local p = primitivePose(leg, leg.length * i / n)
            p.yaw = normalizeAngle(p.yaw)
            p.curvature = leg.curvature
            table.insert(points, p)
        end
    end
    leg.points = points
    return points
end

------------------------------------------------------------------------------------------------------------------------
-- Validation
------------------------------------------------------------------------------------------------------------------------

local function isFree(ctx, x, z)
    return ctx.isAllowed(x, z) and not ctx.isForbidden(x, z)
end

--- pose at the distance u along any leg, without building the point list
local function legPose(leg, u)
    if leg.dubins then
        local q = Dubins.sample(leg.dubins, math.min(u, leg.length))
        return q.y, q.x
    end
    local p = primitivePose(leg, u)
    return p.x, p.z
end

local COARSE = 8   -- validation looks at every COARSE-th sample first: most bad legs fail there

local function checkLeg(ctx, leg)
    local n = math.max(1, math.ceil(leg.length / ctx.step - EPS))
    for pass = 1, 2 do
        for i = 0, n do
            if (i % COARSE == 0) == (pass == 1) then
                ctx.samples = ctx.samples + 1
                if not isFree(ctx, legPose(leg, leg.length * i / n)) then
                    return false
                end
            end
        end
    end
    return true
end

--- true / false, or nil when the validation budget is used up
local function isLegValid(ctx, leg)
    if leg.valid == nil then
        if ctx.checks >= ctx.maxChecks then
            return nil
        end
        ctx.checks = ctx.checks + 1
        leg.valid = checkLeg(ctx, leg)
    end
    return leg.valid
end

local function isCandidateValid(ctx, candidate)
    for _, leg in ipairs(candidate.legs) do
        if leg.length > EPS then
            local valid = isLegValid(ctx, leg)
            if not valid then
                return valid
            end
        end
    end
    return true
end

local function newCandidate(legs, index)
    local candidate = { legs = {}, length = 0, reverseLength = 0, word = "", index = index }
    for _, leg in ipairs(legs) do
        if leg.length > EPS then
            table.insert(candidate.legs, leg)
            candidate.length = candidate.length + leg.length
            if not leg.forward then
                candidate.reverseLength = candidate.reverseLength + leg.length
            end
            candidate.word = candidate.word .. leg.word
        end
    end
    return candidate
end

local function byLength(a, b)
    if math.abs(a.length - b.length) > EPS then
        return a.length < b.length
    end
    return a.index < b.index
end

--- the shortest valid candidate; second result true when the validation budget ran out
local function firstValid(ctx, candidates)
    table.sort(candidates, byLength)
    for _, candidate in ipairs(candidates) do
        local valid = isCandidateValid(ctx, candidate)
        if valid then
            return candidate
        elseif valid == nil then
            return nil, true
        end
    end
    return nil, false
end

------------------------------------------------------------------------------------------------------------------------
-- Candidates
------------------------------------------------------------------------------------------------------------------------

local function forwardCandidates(start, goal, radius, startExtensions)
    local candidates = {}
    local goalDirX, goalDirZ = math.sin(goal.yaw), math.cos(goal.yaw)
    local extensions = { 0, radius }
    for _, e in ipairs(startExtensions or {}) do
        table.insert(extensions, e)
    end
    for _, startExtension in ipairs(extensions) do
        local startLeg = newPrimitive(start, 0, startExtension, 1)
        for _, goalExtension in ipairs({ 0, radius / 2, radius, 2 * radius }) do
            local preGoal = { x = goal.x - goalDirX * goalExtension, z = goal.z - goalDirZ * goalExtension,
                              yaw = goal.yaw }
            local goalLeg = newPrimitive(preGoal, 0, goalExtension, 1)
            for _, word in ipairs(DUBINS_WORDS) do
                local turn = newDubins(startLeg.endPose, preGoal, radius, word)
                if turn then
                    table.insert(candidates, newCandidate({ startLeg, turn, goalLeg }, #candidates + 1))
                end
            end
        end
    end
    return candidates
end

--- forward arcs from the start, shared by all reverse levels; the first one is "no arc"
local function firstLegs(start, radius, params)
    local legs = { newPrimitive(start, 0, 0, 1) }
    local n = math.floor(params.maxFirstAngle / params.angleStep + 0.5)
    for i = 1, n do
        for _, curvature in ipairs({ 1 / radius, -1 / radius }) do
            table.insert(legs, newPrimitive(start, curvature, i * params.angleStep * radius, 1))
        end
    end
    return legs
end

local function reversingCandidates(firsts, goal, radius, reverseLength)
    local candidates = {}
    for _, first in ipairs(firsts) do
        for _, curvature in ipairs({ 1 / radius, 0, -1 / radius }) do
            local reverse = newPrimitive(first.endPose, curvature, reverseLength, -1)
            for _, word in ipairs(DUBINS_WORDS) do
                local last = newDubins(reverse.endPose, goal, radius, word)
                if last then
                    table.insert(candidates, newCandidate({ first, reverse, last }, #candidates + 1))
                end
            end
        end
    end
    return candidates
end

------------------------------------------------------------------------------------------------------------------------

local function buildPath(ctx, candidate, turnType)
    local path = {}
    for legIndex, leg in ipairs(candidate.legs) do
        local points = samplePoints(leg, ctx.step)
        for i = (legIndex == 1) and 1 or 2, #points do
            local p = points[i]
            table.insert(path, { x = p.x, z = p.z, yaw = p.yaw, curvature = p.curvature, forward = leg.forward,
                                 maxSpeed = (not leg.forward) and ctx.maxReverseSpeed or nil })
        end
    end
    path.length = candidate.length
    path.reverseLength = candidate.reverseLength
    path.type = turnType
    path.word = candidate.word
    path.checks = ctx.checks
    path.samples = ctx.samples
    path.maxReverseSpeed = ctx.maxReverseSpeed
    return path
end

local function always()
    return true
end

local function never()
    return false
end

---@param start table {x, z, yaw} current pose of the unloader
---@param goal table {x, z, yaw} target pose
---@param opts table turningRadius (m, required), isAllowed(x, z), isForbidden(x, z), step, maxReverseSpeed,
---  maxChecks, angleStep, maxFirstAngle, maxReverseSteps (see DEFAULTS), startExtensions (extra lengths of
---  the straight before the turn, e.g. to leave a lane first; 0 and the radius are always tried)
---@return table|nil path, string|nil reason ("no turning radius", "start not allowed", "goal not allowed", "no path")
function UnloaderTurnPlanner.plan(start, goal, opts)
    opts = opts or {}
    local radius = opts.turningRadius
    if radius == nil or radius <= 0 then
        return nil, "no turning radius"
    end
    local defaults = UnloaderTurnPlanner.DEFAULTS
    local params = {}
    for key, value in pairs(defaults) do
        params[key] = opts[key] or value
    end
    local ctx = {
        isAllowed = opts.isAllowed or always,
        isForbidden = opts.isForbidden or never,
        step = params.step,
        maxReverseSpeed = params.maxReverseSpeed,
        maxChecks = params.maxChecks,
        checks = 0,
        samples = 0,
    }
    if not isFree(ctx, start.x, start.z) then
        return nil, "start not allowed"
    end
    if not isFree(ctx, goal.x, goal.z) then
        return nil, "goal not allowed"
    end

    local best, exhausted = firstValid(ctx, forwardCandidates(start, goal, radius, opts.startExtensions))
    if best then
        return buildPath(ctx, best, "forward")
    end
    local firsts = firstLegs(start, radius, params)
    for k = 1, params.maxReverseSteps do
        if exhausted then
            break
        end
        best, exhausted = firstValid(ctx, reversingCandidates(firsts, goal, radius, k * params.angleStep * radius))
        if best then
            return buildPath(ctx, best, "reversing")
        end
    end
    return nil, "no path"
end
