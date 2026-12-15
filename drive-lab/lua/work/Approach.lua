--[[
drive-lab - work.Approach (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A way from where a vehicle stands to a place near by: to where its work begins, or back to its way after a pause
(features/crew_in_game.feature). plan.Planner finds one nearly everywhere, but beside the crop and the edge of the field it
looks for minutes. So first what a driver would do is tried, all of it made of bends of one radius and straight pieces:
  forwards there; back a little first, then forwards
  a chopper (nothing behind it that swings) also: backwards in a bend to somewhere behind its place, then forwards there; or
  forwards to somewhere near, backwards in a bend, forwards there
The shortest that keeps `gap` is taken, only then the planner is asked.

Approach.find(vehicle (sim.Vehicles, where it stands), make(pose), goal { x, z, yaw }, obstacles (polygons), gap)
  -> { sections } or nil, why            in a job of team.Thinking it hands on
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
    near = { -24, -16, -8, 8, 16, 24 }, behindNear = { 0, 6, 12 }, -- m beside and behind its place, where it turns round on the way
    reverse = 1.5, change = 12,     -- a metre backwards counts as many forwards, a change of direction as many m
    step = 1,                       -- m between the places looked at
    looks = 150,                    -- so many of the ways are looked at
    most = 20000,                   -- steps of the planner's search
    planner = 1,                    -- units of team.Thinking one of plan.Planner's is
}

local sin, cos, pi, max, min, abs = math.sin, math.cos, math.pi, math.max, math.min, math.abs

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

--- the poses of a piece `step` m apart
local function poses(piece, step)
    local out = {}
    if piece.path then
        for i, q in ipairs(Dubins.sampleMany(piece.path, step)) do
            out[i] = { x = q.y, z = q.x, yaw = q.t - (piece.reverse and pi or 0) }
        end
    else
        local n = max(1, math.ceil(piece.length / step))
        for i = 0, n do out[i + 1] = on(piece.from, (piece.reverse and -1 or 1) * piece.length * i / n) end
    end
    return out
end

--- the ways a driver would try
local function waysOf(kind, at, goal, radius, trailerBehind)
    local D, out = Approach.DEFAULTS, {}
    local chopper = kind == "chopper"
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
    for _, l in ipairs(chopper and { D.last } or D.lastRig) do
        last, before = l, on(goal, -l)
        on2 = straight(before, last)
        add(bend(at, before, radius), on2)
        if trailerBehind then
            for _, d in ipairs(D.back) do add(straight(at, -d), bend(on(at, -d), before, radius), on2) end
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
        for i, p in ipairs(poses(piece, Approach.DEFAULTS.step)) do
            v.x, v.z, v.yaw = p.x, p.z, p.yaw
            Thinking.spend(1)
            -- (where it stands now it may be nearer to something)
            if not ground:boxesClear(v:outline(), piece == way.pieces[1] and i <= 3 and 0.02 or gap) then return false end
        end
    end
    return true
end

--- does a rig, driven along it in thought
local function drives(make, vehicle, way, goal, ground, gap)
    local v = make({ x = vehicle.x, z = vehicle.z, yaw = vehicle.yaw, articulation = vehicle.yaw - vehicle.trailerYaw })
    local course = Course.new(sectionsOf(way), Thinking.SLICED)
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
        if t > 180 or v:isJackknifed() then return false end
    end
    return (v.x - goal.x) ^ 2 + (v.z - goal.z) ^ 2 < 0.36 and cos(v.yaw - goal.yaw) > 0.995 and cos(v.trailerYaw - v.yaw) > 0.96
end

function Approach.find(vehicle, make, goal, obstacles, gap)
    local D, rig = Approach.DEFAULTS, vehicle.kind == "rig"
    local at = { x = vehicle.x, z = vehicle.z, yaw = vehicle.yaw }
    local radius = rig and D.wider + Planner.limits({ tractor = vehicle.tractor, trailer = vehicle.trailer }, function(n) Thinking.spend(n) end).rigRadius
            or max(D.radius, vehicle.minTurningRadius + 0.5)
    local ground = Obstacles.new(obstacles)
    local ways = waysOf(vehicle.kind, at, goal, radius, not rig or abs(sin(vehicle.yaw - vehicle.trailerYaw)) < 0.15)
    table.sort(ways, function(a, b) return a.cost < b.cost end)
    local like = not rig and make(at)
    for n = 1, min(#ways, D.looks) do
        local ok
        if rig then ok = drives(make, vehicle, ways[n], goal, ground, gap) else ok = isClear(like, ways[n], ground, gap) end
        if ok then return { sections = sectionsOf(ways[n]) } end
    end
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
