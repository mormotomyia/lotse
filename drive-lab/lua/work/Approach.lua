--[[
drive-lab - work.Approach (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A way from where a vehicle stands to a place near by: to where its work begins, or back to its way after a pause
(features/crew_in_game.feature). plan.Planner finds one nearly everywhere, but beside the crop and the edge of the field it
looks for minutes. So first what a driver would do is tried, all of it made of bends of one radius and straight pieces:
  forwards there; back a little first, then forwards
  a chopper (nothing behind it that swings) also: backwards in a bend to somewhere behind its place, then forwards there; or
  forwards to somewhere near, backwards in a bend, forwards there
The shortest that keeps `gap` is taken, only then the planner is asked.
Asked for it (backIn), a rig also: on a little, backwards in a bend onto the line behind its place, forwards there; backwards
its trailer's axle follows the bend (drive.Driver), as a driver backs into a track off the open ground (work.Around).

Approach.find(vehicle (sim.Vehicles, where it stands), make(pose), goal { x, z, yaw }, obstacles (polygons), gap, opts)
  -> { sections } or nil, why            in a job of team.Thinking it hands on
  opts = { quick = true (not the planner: only what a driver would do), backIn = true (a rig may back in, as above), last = m
    (a chopper: straight onto its place at least so far, where it has to stand there exactly) }
Approach.radius(vehicle) -> m: the bends its ways are made of
Approach.drives(make, vehicle, sections, goal, obstacles, gap, within) -> does the vehicle, driven along them in thought from where it
  stands, keep `gap` and come to `goal` (within = { m, yaw (rad) }: so near; nil: 0.6 m, 5.7 degrees)
]]
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Dubins = require("plan.Dubins")
local Obstacles = require("world.Obstacles")
local Planner = require("plan.Planner")
local Thinking = require("team.Thinking")

local Approach = {}
Approach.DEFAULTS = {
    radius = 9, wider = 1.5,        -- m: a chopper's bends; a tractor's are the planner's for its trailer, this much wider
    last = 4, lastRig = { 4, 9 },   -- m straight onto the place
    back = { 3, 6, 9, 12, 16, 20 }, -- m straight back first
    behind = { 4, 8, 12, 16 },      -- m behind its place it may come to backwards, ...
    aside = { 0, -3, 3, -6, 6, -10, 10 }, turned = { 0, 25, -25, 50, -50 },    -- ... so far beside it, turned by (degrees)
    ahead = { 5, 10, 16, 22, 28 },  -- m straight on before it goes backwards
    onBefore = { 0, 8, 16, 26, 38, 52, 68 }, asideIn = { 0, 4, -4 }, -- a rig backing in: m on first, so far to the side, ...
    behindIn = { 0, 3, 6, 9 }, lastIn = 3, -- ... backwards to so far behind its place (0: into it), straight on there at last
    near = { -24, -16, -8, 8, 16, 24 }, behindNear = { 0, 6, 12 }, -- m beside and behind its place, where it turns round on the way
    reverse = 1.5, change = 12,     -- a metre backwards counts as many forwards, a change of direction as many m
    step = 1,                       -- m between the places looked at
    looks = 150,                    -- so many of the ways are looked at
    most = 20000,                   -- steps of the planner's search
    planner = 1,                    -- units of team.Thinking one of plan.Planner's is
}

local sin, cos, pi, max, min, abs, sqrt = math.sin, math.cos, math.pi, math.max, math.min, math.abs, math.sqrt

local function on(p, along, aside, turned)
    local s, c = sin(p.yaw), cos(p.yaw)
    return { x = p.x + s * along + c * (aside or 0), z = p.z + c * along - s * (aside or 0), yaw = p.yaw + (turned or 0) }
end

--- a piece of a way: straight, or the shortest bend between two poses; backwards: the vehicle faces the other way
local function bend(from, to, radius, backwards)
    local a = backwards and pi or 0
    local path = Dubins.solve({ x = from.z, y = from.x, t = from.yaw + a }, { x = to.z, y = to.x, t = to.yaw + a }, radius)
    Thinking.spend(0.6)
    return path and { path = path, length = Dubins.length(path), reverse = backwards == true }
end
local function straight(from, length)
    return { from = from, length = abs(length), reverse = length < 0 }
end

--- how many steps of `step` m at most a piece is cut into
local function steps(piece, step)
    if piece.path then return max(1, math.ceil(piece.length / step - 1e-9)) end
    return max(1, math.ceil(piece.length / step))
end

--- the pose so far (m) on along a piece
local function poseOn(piece, s)
    if piece.path then
        local q = Dubins.sample(piece.path, min(piece.length, s))
        return { x = q.y, z = q.x, yaw = q.t - (piece.reverse and pi or 0) }
    end
    return on(piece.from, (piece.reverse and -1 or 1) * s)
end

--- the poses of a piece `step` m apart
local function poses(piece, step)
    local out, n = {}, steps(piece, step)
    for i = 0, n do out[i + 1] = poseOn(piece, piece.length * i / n) end
    -- (a bend's point: about a fifth of a unit)
    Thinking.spend(n / 5)
    return out
end

--- the ways a driver would try; tail: m from a rig's point that is on its way to its trailer's axle, when it may back in;
--- lastChopper: m a chopper drives straight onto its place at least
local function waysOf(kind, at, goal, radius, trailerBehind, tail, lastChopper)
    local D, out = Approach.DEFAULTS, {}
    local chopper = kind ~= "rig"            -- (nothing behind it that swings: a chopper, a tractor with mowers)
    local function add(...)
        local way = { pieces = {}, cost = 0 }
        for i = 1, select("#", ...) do
            local piece = select(i, ...)
            if not piece then return end
            local prev = way.pieces[i - 1]
            way.pieces[i] = piece
            way.cost = way.cost + piece.length * (piece.reverse and D.reverse or 1) + (prev and prev.reverse ~= piece.reverse and D.change or 0)
        end
        out[#out + 1] = way
    end
    local last, before, on2
    for _, l in ipairs(chopper and { lastChopper or D.last } or D.lastRig) do
        last, before = l, on(goal, -l)
        on2 = straight(before, last)
        add(bend(at, before, radius), on2)
        if trailerBehind then
            for _, d in ipairs(D.back) do add(straight(at, -d), bend(on(at, -d), before, radius), on2) end
        end
    end
    if tail and trailerBehind then
        -- (backwards its trailer's axle follows the bend: from behind where it stands to behind where it is to be; behind its
        -- place 0: backwards right into it, where there is no room behind it. On first, to the side: out of the way of one that
        -- stands by its place, or where the bend has more room)
        for _, ahead in ipairs(D.onBefore) do
            for _, aside in ipairs(ahead > 0 and D.asideIn or { 0 }) do
                local from = on(at, ahead, aside)
                local first = ahead > 0 and (aside == 0 and straight(at, ahead) or bend(at, from, radius)) or nil
                for _, d in ipairs(D.behindIn) do
                    local p = d > 0 and on(goal, -D.lastIn - d) or goal
                    local back = bend(on(from, -tail), on(p, -tail), radius, true)
                    if d > 0 and first then add(first, back, straight(p, d + D.lastIn))
                    elseif d > 0 then add(back, straight(p, d + D.lastIn))
                    elseif first then add(first, back)
                    elseif ahead == 0 then add(back) end
                end
            end
        end
    end
    if not chopper then return out end
    for _, d in ipairs(D.behind) do
        local p = on(goal, -last - d)
        add(bend(at, p, radius, true), straight(p, d + last))
        for _, ahead in ipairs(D.ahead) do add(straight(at, ahead), bend(on(at, ahead), p, radius, true), straight(p, d + last)) end
        for _, aside in ipairs(D.aside) do
            for _, turned in ipairs(D.turned) do
                if aside ~= 0 or turned ~= 0 then
                    local q = on(goal, -last - d, aside, math.rad(turned))
                    add(bend(at, q, radius, true), bend(q, before, radius), on2)
                end
            end
        end
    end
    for _, aside in ipairs(D.near) do
        for _, d in ipairs(D.behindNear) do
            for turned = 0, 315, 45 do
                local q = on(goal, -last - d, aside, math.rad(turned))
                local there = bend(at, q, radius)
                for _, b in ipairs({ 6, 14 }) do
                    local p = on(goal, -last - b)
                    add(there, bend(q, p, radius, true), straight(p, b + last))
                end
            end
        end
    end
    return out
end

--- its sections, as drive.Course takes them
local function sectionsOf(way)
    local out = {}
    for _, piece in ipairs(way.pieces) do
        local sec = out[#out]
        if not sec or sec.reverse ~= piece.reverse then sec = { reverse = piece.reverse, points = {} }; out[#out + 1] = sec end
        for i, p in ipairs(poses(piece, 0.5)) do
            if i > 1 or #sec.points == 0 then sec.points[#sec.points + 1] = { x = p.x, z = p.z } end
        end
    end
    return out
end

--- does a chopper keep clear on the way
local function isClear(v, way, ground, gap)
    for _, piece in ipairs(way.pieces) do
        -- (one pose after the other: most ways are given up at one of their first)
        local n = steps(piece, Approach.DEFAULTS.step)
        for i = 0, n do
            local p = poseOn(piece, piece.length * i / n)
            v.x, v.z, v.yaw = p.x, p.z, p.yaw
            Thinking.spend(1.2)
            -- (where it stands now it may be nearer to something)
            if not ground:boxesClear(v:outline(), piece == way.pieces[1] and i < 3 and 0.02 or gap) then return false end
        end
    end
    return true
end

--- does a rig, driven along its sections in thought (most: s at most)
local function drivesAlong(make, vehicle, sections, goal, ground, gap, most, within)
    local v = make({ x = vehicle.x, z = vehicle.z, yaw = vehicle.yaw, articulation = vehicle.yaw - vehicle.trailerYaw })
    local course = Course.new(sections, Thinking.SLICED)
    local d = Driver.new(v, course, { reverseSpeed = 1.5 })
    local t, driven = 0, 0
    while not d:isFinished() do
        local before = v.distance
        v:step(0.1, d:update(0.1, { pose = v:pose(), trailer = v:trailerPose() }))
        t = t + 0.1
        Thinking.spend(3)
        driven = driven + v.distance - before
        if driven > 0.8 then
            driven = 0
            if not ground:boxesClear(v:outline(), v.distance < 3 and 0.02 or gap) then return false end
        end
        if t > (most or 180) or v:isJackknifed() then return false end
    end
    local m, c = within and within.m or 0.6, within and cos(within.yaw) or 0.995
    return (v.x - goal.x) ^ 2 + (v.z - goal.z) ^ 2 < m * m and cos(v.yaw - goal.yaw) > c and cos(v.trailerYaw - v.yaw) > 0.96
end

local function drives(make, vehicle, way, goal, ground, gap)
    return drivesAlong(make, vehicle, sectionsOf(way), goal, ground, gap)
end

function Approach.drives(make, vehicle, sections, goal, obstacles, gap, within)
    local length = 0
    for _, sec in ipairs(sections) do
        for i = 2, #sec.points do
            local a, b = sec.points[i - 1], sec.points[i]
            length = length + sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        end
    end
    -- (as long as it takes slowly, and then some)
    return drivesAlong(make, vehicle, sections, goal, Obstacles.new(obstacles), gap, 60 + length, within)
end

function Approach.radius(vehicle)
    local D = Approach.DEFAULTS
    if vehicle.kind ~= "rig" then return max(D.radius, vehicle.minTurningRadius + 0.5) end
    return D.wider + Planner.limits({ tractor = vehicle.tractor, trailer = vehicle.trailer }, function(n) Thinking.spend(n) end).rigRadius
end

function Approach.find(vehicle, make, goal, obstacles, gap, opts)
    local D, rig = Approach.DEFAULTS, vehicle.kind == "rig"
    local at = { x = vehicle.x, z = vehicle.z, yaw = vehicle.yaw }
    local radius = Approach.radius(vehicle)
    local ground = Obstacles.new(obstacles)
    local tail = rig and opts and opts.backIn and vehicle.hitchOffset + vehicle.drawbarLength or nil
    local ways = waysOf(vehicle.kind, at, goal, radius, not rig or abs(sin(vehicle.yaw - vehicle.trailerYaw)) < 0.15, tail, opts and opts.last)
    table.sort(ways, function(a, b) return a.cost < b.cost end)
    local like = not rig and make(at)
    for n = 1, min(#ways, D.looks) do
        local ok
        if rig then ok = drives(make, vehicle, ways[n], goal, ground, gap) else ok = isClear(like, ways[n], ground, gap) end
        if ok then return { sections = sectionsOf(ways[n]) } end
    end
    if opts and opts.quick then return nil, "no way found" end
    local t = { vehicle = vehicle.kind, start = at, goal = goal, obstacles = obstacles, gap = gap, maxExpansions = D.most }
    if rig then
        t.tractor, t.trailer = vehicle.tractor, vehicle.trailer
        at.articulation = math.atan2(sin(vehicle.yaw - vehicle.trailerYaw), cos(vehicle.yaw - vehicle.trailerYaw))
    else
        t.chopper = {}
        for _, k in ipairs({ "headerWidth", "headerAhead", "headerDepth", "bodyFront", "bodyRear", "bodyWidth", "minTurningRadius", "wheelbase" }) do
            t.chopper[k] = vehicle[k]
        end
    end
    -- (as team.Rows has it)
    local job = Planner.start(t)
    repeat
        local done = job:step(Thinking.share())
        Thinking.spend(job.lastUnits * D.planner)
    until done
    if not job.result.sections then return nil, job.result.reason end
    return job.result
end

return Approach
