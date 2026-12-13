--[[
drive-lab - team.Round (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

An unloader's ways off the field and back to its chopper (features/change_wagons.feature, silo_trips.feature), as a
driver takes them: on a lane round the field on the harvested ground, forwards only, and in one bend out of the gate or
in through it. Everyone drives on the right: with the chopper (the maize on the right) on an inner lane, against it on
the outer one; on the road beyond the gate too. Several lanes, wider and tighter bends are tried, the shortest way
first; a way is taken if the rig, driven along it in thought (drive.Driver), keeps `clear` m to the maize, the edge and
whatever else is there.

q = { edge = { x0, x1, z0, z1 } (the outer edge of what may be driven on), gate = { x, z, yaw (out of the field: one of
  the four directions), width }, standing = { x0, x1, z0, z1 } (the maize; nil: none is left), around = polygons (more
  to keep off), place (which place in the yard is its own: 1), others = { { trace, at (s: where on it the other one is
  when this one sets off; < 0: so long before it sets off) } } (who else is on a way then: never close to each other) }
Round.off(rig (a model of it, moved about here), q + { from = { x, z, yaw } (along one side, the maize on its right),
  ahead = true (it may not turn back) }) -> points { x, z } from `from` to the yard, length, s it takes, trace (where
  it is every `checkEvery` s: { x, z, tx, tz }); or nil where there is no such way
Round.back(rig, q + { to = { x, z, yaw } (along one side, the maize on its right), from = the same (a place on the field
  it sets off from; nil: the yard) }) -> points to `to`, length, s it takes, trace; or nil,
  true: there is one, but the others are in the way
Where several rounds are cut the lanes by the edge are far out: it may turn off its own lane straight onto the next
side's, and off a lane by the edge straight onto the one it goes to.
]]
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Dubins = require("plan.Dubins")
local Obstacles = require("world.Obstacles")
local Planner = require("plan.Planner")

local Round = {}
Round.DEFAULTS = {
    yard = 80,                              -- m of road from the gate to where it unloads
    gateWidth = 20, roadLane = 3.5,         -- m; the middle of its lane is so far right of the road's
    with = { 10, 8, 12, 14 },                  -- m from the edge to the middle of its lane, with the chopper ...
    against = { 3, 4.5, 6 },              -- ... and against it
    radii = { 1.25, 1.05 },                 -- times the rig's tightest bend
    straight = { 3, 8, 13 },                -- m beyond the gate from which on it is straight on the road
    turn = { 0, 12, -12 },                  -- m further on along the side where it turns round onto its lane
    along = { 2, 1.4, 0 },                  -- bends' radii along the gate's side until it is on the lane there (0: not at all)
    clear = 0.3,
    speed = 25 / 3.6, lateralAcceleration = 1,
    step = 0.5, checkEvery = 0.3,           -- m between the points; s between the checks
    bays = 6, pullsOn = 6,                  -- m between the places in the yard; straight on from there before it turns
    apart = 4.6, within = 8,                -- m two on their ways keep from each other (middles), s before and after
    tries = 14,                             -- so many ways are tried to keep clear of the others ...
    drives = 40,                            -- ... and so many driven in thought at all
}

local sin, cos, pi, min, max, floor = math.sin, math.cos, math.pi, math.min, math.max, math.floor
-- the sides as one drives round the maize with it on the right: up the left edge (+x), then towards -x, down, towards +x
local HEADING = { 0, -pi / 2, pi, pi / 2 }

local function sideOf(yaw)
    for s, h in ipairs(HEADING) do if cos(yaw - h) > 0.7 then return s end end
end

--- the side the gate is in: driving along it, the gate is on the left
function Round.gateSide(gate) return sideOf(gate.yaw - pi / 2) end

local function polygon(x0, x1, z0, z1)
    return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } }
end

--- beyond the edge, open at the gate
local function walls(E, G)
    local hw, T, all = (G.width or Round.DEFAULTS.gateWidth) / 2, 6, {}
    local function wall(alongX, a0, a1, c0, c1, open, at)
        local function put(p, q)
            if q - p > 0.1 then all[#all + 1] = alongX and polygon(p, q, c0, c1) or polygon(c0, c1, p, q) end
        end
        if open then put(a0, at - hw); put(at + hw, a1) else put(a0, a1) end
    end
    local side = Round.gateSide(G)
    wall(false, E.z0, E.z1, E.x1, E.x1 + T, side == 1, G.z)
    wall(true, E.x0 - T, E.x1 + T, E.z1, E.z1 + T, side == 2, G.x)
    wall(false, E.z0, E.z1, E.x0 - T, E.x0, side == 3, G.z)
    wall(true, E.x0 - T, E.x1 + T, E.z0 - T, E.z0, side == 4, G.x)
    return all
end

--- the poses it drives through, the shortest bends between them -> its ways, length
local function chain(poses, radius)
    local paths, length = {}, 0
    for i = 2, #poses do
        local a, b = poses[i - 1], poses[i]
        local p = Dubins.solve({ x = a.z, y = a.x, t = a.yaw }, { x = b.z, y = b.x, t = b.yaw }, radius)
        if not p then return nil end
        paths[#paths + 1] = p
        length = length + Dubins.length(p)
    end
    return paths, length
end

--- on the road, `on` m beyond the gate, on the right lane out (or in)
local function onRoad(G, on, inwards)
    local s, c = sin(G.yaw), cos(G.yaw)
    local aside = (inwards and 1 or -1) * Round.DEFAULTS.roadLane
    return { x = G.x + s * on + c * aside, z = G.z + c * on - s * aside, yaw = inwards and G.yaw + pi or G.yaw }
end

--- where an unloader unloads: the end of its way off the field, the place-th beside the first one
function Round.yard(gate, place)
    local p = onRoad(gate, Round.DEFAULTS.yard)
    local aside = Round.DEFAULTS.bays * ((place or 1) - 1)
    p.x, p.z = p.x - cos(gate.yaw) * aside, p.z + sin(gate.yaw) * aside
    return p
end

--- does the rig, t s after it set off, come close to one of the others then or a little before or after
local function meets(others, t, here)
    local D = Round.DEFAULTS
    local d2 = D.apart * D.apart
    for _, o in ipairs(others) do
        local from, to = o.at + t - D.within, o.at + t + D.within
        local n = #o.trace
        -- (at its end it stays there)
        for k = max(1, min(n, floor(from / D.checkEvery) + 1)), min(n, floor(to / D.checkEvery) + 1) do
            local p = o.trace[k]
            if (p.x - here.x) ^ 2 + (p.z - here.z) ^ 2 < d2 or (p.tx - here.x) ^ 2 + (p.tz - here.z) ^ 2 < d2
                    or (p.x - here.tx) ^ 2 + (p.z - here.tz) ^ 2 < d2 or (p.tx - here.tx) ^ 2 + (p.tz - here.tz) ^ 2 < d2 then
                return true
            end
        end
    end
end

--- the corners of the lane `inset` m from the edge: the one at the end of each side, driving with the chopper
local function cornersOf(E, inset)
    return { { x = E.x1 - inset, z = E.z1 - inset }, { x = E.x0 + inset, z = E.z1 - inset },
             { x = E.x0 + inset, z = E.z0 + inset }, { x = E.x1 - inset, z = E.z0 + inset } }
end

--- adds the poses just after each of n corners, from side `first` on, with the chopper or against it
local function roundCorners(poses, corner, first, n, radius, against)
    for k = 0, n - 1 do
        local s = against and (first - k - 2) % 4 + 1 or (first + k - 1) % 4 + 1
        local h = against and HEADING[s] + pi or HEADING[s % 4 + 1]
        poses[#poses + 1] = { x = corner[s].x + sin(h) * radius, z = corner[s].z + cos(h) * radius, yaw = h }
    end
end

--- on the lane of a side, level with the place (x, z) and `on` m further the chopper's way
local function onLane(corner, side, x, z, on, against)
    local h, c = HEADING[side], corner[side]
    local ux, uz = sin(h), cos(h)
    local d = (x - c.x) * ux + (z - c.z) * uz + on
    return { x = c.x + ux * d, z = c.z + uz * d, yaw = against and h + pi or h }
end


--- tries(add(poses, radius)) says which ways there are -> the points of the shortest one that can be driven, its length
local function shortest(rig, q, tries)
    local D = Round.DEFAULTS
    local polygons = walls(q.edge, q.gate)
    local M = q.standing
    if M then polygons[#polygons + 1] = polygon(M.x0, M.x1, M.z0, M.z1) end
    for _, p in ipairs(q.around or {}) do polygons[#polygons + 1] = p end
    local ground = Obstacles.new(polygons)
    local tightest = Planner.limits({ tractor = rig.tractor, trailer = rig.trailer }).rigRadius
    local ways = {}
    for _, times in ipairs(D.radii) do
        tries(tightest * times, function(poses)
            local paths, length = chain(poses, tightest * times)
            -- (a little longer rather than tighter)
            if paths then
                ways[#ways + 1] = { paths = paths, length = length, cost = length + (times < 1.1 and 10 or 0), n = #ways,
                                    from = poses[1] }
            end
        end)
    end
    table.sort(ways, function(a, b)
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a.n < b.n
    end)
    local others, met, driven = q.others or {}, 0, 0
    for _, w in ipairs(ways) do
        local points, trace = {}, {}
        for _, path in ipairs(w.paths) do
            for _, p in ipairs(Dubins.sampleMany(path, D.step)) do
                local l = points[#points]
                if not l or (l.x - p.y) ^ 2 + (l.z - p.x) ^ 2 > 0.01 then points[#points + 1] = { x = p.y, z = p.x } end
            end
        end
        -- (roughly first: the middle of its way)
        local ok = true
        for i = 1, #points - 1, 3 do if ground:distance(points[i].x, points[i].z) < 1 then ok = false; break end end
        if ok then
            driven = driven + 1
            if driven > D.drives then return nil, met > 0 end
            rig:place({ x = w.from.x, z = w.from.z, yaw = w.from.yaw, speed = 10 / 3.6 })
            local driver = Driver.new(rig, Course.new({ { points = points } }),
                    { speed = D.speed, lateralAcceleration = D.lateralAcceleration })
            local t, nextCheck = 0, 0
            while not driver:isFinished() do
                if t >= nextCheck then
                    nextCheck = nextCheck + D.checkEvery
                    if t > 900 or rig:isJackknifed() or not ground:outlineClear(rig:outline(), D.clear) then ok = false; break end
                    local here = { x = rig.x, z = rig.z, tx = rig.tx, tz = rig.tz }
                    trace[#trace + 1] = here
                    if meets(others, t, here) then ok, met = false, met + 1; break end
                end
                rig:step(0.05, driver:update(0.05, { pose = rig:pose(), trailer = rig:trailerPose() }))
                t = t + 0.05
            end
            if ok then return points, w.length, t, trace end
            if met >= D.tries then return nil, true end
        end
    end
    return nil, met > 0
end

function Round.off(rig, q)
    local D, G = Round.DEFAULTS, q.gate
    local from, first, last = q.from, sideOf(q.from.yaw), Round.gateSide(G)
    return shortest(rig, q, function(radius, add)
        for _, straight in ipairs(D.straight) do
            for _, inset in ipairs(D.with) do
                local corner = cornersOf(q.edge, inset)
                local function way(n, straightOff)
                    local poses = { from }
                    if straightOff and n > 0 then
                        poses[2] = onLane(corner, first % 4 + 1, from.x, from.z, radius)
                        roundCorners(poses, corner, first % 4 + 1, n - 1, radius)
                    else
                        roundCorners(poses, corner, first, n, radius)
                    end
                    poses[#poses + 1] = onRoad(G, straight)
                    poses[#poses + 1] = Round.yard(G, q.place)
                    add(poses)
                end
                for n = 0, 4 do
                    if (first + n - last) % 4 == 0 then
                        way(n)
                        if n > 0 then way(n, true) end
                    end
                end
            end
            -- (the gate in the next side: from its lane to it, without the lane there)
            if (first + 1 - last) % 4 == 0 then add({ from, onRoad(G, straight), Round.yard(G, q.place) }) end
            for _, inset in ipairs(q.ahead and {} or D.against) do
                local corner = cornersOf(q.edge, inset)
                for _, on in ipairs(D.turn) do
                    for n = 0, 4 do
                        if (first - n - last) % 4 == 0 then
                            local poses = { from, onLane(corner, first, from.x, from.z, on, true) }
                            roundCorners(poses, corner, first, n, radius, true)
                            poses[#poses + 1] = onRoad(G, straight)
                            poses[#poses + 1] = Round.yard(G, q.place)
                            add(poses)
                        end
                    end
                end
            end
        end
    end)
end

function Round.back(rig, q)
    local D, G = Round.DEFAULTS, q.gate
    local to, last, first = q.to, sideOf(q.to.yaw), Round.gateSide(G)
    local out = Round.yard(G, q.place)
    -- (straight on first: clear of who stands beside it, or comes in there)
    local further = { x = out.x + sin(G.yaw) * D.pullsOn, z = out.z + cos(G.yaw) * D.pullsOn, yaw = out.yaw }
    if q.from then
        -- from a place on the field: on the way it faces, round to the other side
        local from = q.from
        first = sideOf(from.yaw)
        return shortest(rig, q, function(radius, add)
            for _, inset in ipairs(D.with) do
                local corner = cornersOf(q.edge, inset)
                for n = 0, 4 do
                    if (first + n - last) % 4 == 0 then
                        for _, off in ipairs(n > 1 and { true, false } or { false }) do
                            for _, on in ipairs(n > (off and 1 or 0) and { true, false } or { false }) do
                                local poses = { from }
                                if off then poses[2] = onLane(corner, first % 4 + 1, from.x, from.z, radius) end
                                local done = off and 1 or 0
                                roundCorners(poses, corner, (first + done - 1) % 4 + 1, n - done - (on and 1 or 0), radius)
                                poses[#poses + 1] = to
                                add(poses)
                            end
                        end
                    end
                end
            end
        end)
    end
    return shortest(rig, q, function(radius, add)
        for _, straight in ipairs(D.straight) do
            for _, inset in ipairs(D.with) do
                local corner = cornersOf(q.edge, inset)
                for n = 0, 4 do
                    for _, along in ipairs((first + n - last) % 4 == 0 and (n > 0 and D.along or { 0 }) or {}) do
                        local poses = { out, further, onRoad(G, D.yard - 20, true), onRoad(G, straight, true) }
                        -- (first onto the lane along the gate's side, then round)
                        if along > 0 then poses[#poses + 1] = onLane(corner, first, G.x, G.z, along * radius) end
                        -- (the last corner off the lane by the edge, or straight onto its lane)
                        if n > 0 then
                            local short = {}
                            for m, p in ipairs(poses) do short[m] = p end
                            roundCorners(short, corner, first, n - 1, radius)
                            short[#short + 1] = to
                            add(short)
                        end
                        roundCorners(poses, corner, first, n, radius)
                        poses[#poses + 1] = to
                        add(poses)
                    end
                end
            end
            for _, inset in ipairs(D.against) do
                local corner = cornersOf(q.edge, inset)
                for _, on in ipairs(D.turn) do
                    for n = 0, 4 do
                        for _, along in ipairs((first - n - last) % 4 == 0 and (n > 0 and D.along or { 2 }) or {}) do
                            local poses = { out, further, onRoad(G, D.yard - 20, true), onRoad(G, straight, true) }
                            if along > 0 then poses[#poses + 1] = onLane(corner, first, G.x, G.z, -along * radius, true) end
                            roundCorners(poses, corner, first, n, radius, true)
                            -- (past where it comes in, then round)
                            poses[#poses + 1] = onLane(corner, last, to.x, to.z, on - 10, true)
                            poses[#poses + 1] = to
                            add(poses)
                        end
                    end
                end
            end
        end
    end)
end

return Round
