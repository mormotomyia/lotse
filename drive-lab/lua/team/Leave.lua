--[[
drive-lab - team.Leave (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A full unloader's way off the field (features/change_wagons.feature), as a driver takes it: on a lane round the field on
the harvested ground, on ahead or after turning round, and in one bend out of the gate onto the road. Forwards only.
Lanes nearer to and further from the edge, wider and tighter bends are tried, the shortest way first; a way is taken if
the rig, driven along it in thought (drive.Driver), keeps `clear` m to the maize, the edge and whatever else is there.

Leave.way(rig (a model of it, moved about here), { edge = { x0, x1, z0, z1 } (the outer edge of what may be driven on),
  gate = { x, z, yaw (out of the field: one of the four directions), width (12) }, from = { x, z, yaw } (along one side,
  the maize on its right), standing = { x0, x1, z0, z1 } (the maize), around = polygons (more to keep off),
  ahead = true (it may not turn back) })
  -> points { x, z } from `from` to the end of the road, or nil where there is no such way
]]
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Dubins = require("plan.Dubins")
local Obstacles = require("world.Obstacles")
local Planner = require("plan.Planner")

local Leave = {}
Leave.DEFAULTS = {
    road = 60,                              -- m of road it drives beyond the gate: out of everyone's way
    gateWidth = 12,
    insets = { 2.5, 5, 8, 11, 14, 17 },     -- m from the edge to the middle of its lane
    radii = { 1.25, 1.05 },                 -- times the rig's tightest bend
    straight = { 3, 8, 13 },                -- m beyond the gate from which on it is straight on the road
    back = { 0, 12, -12 },                  -- m further on along the side where it is on its lane back
    clear = 0.3,
    speed = 25 / 3.6, lateralAcceleration = 1,
    step = 0.5, checkEvery = 0.3,           -- m between the points; s between the checks
}

local sin, cos, pi, abs = math.sin, math.cos, math.pi, math.abs
-- the sides as one drives round the maize with it on the right: up the left edge (+x), then towards -x, down, towards +x
local HEADING = { 0, -pi / 2, pi, pi / 2 }

local function sideOf(yaw)
    for s, h in ipairs(HEADING) do if cos(yaw - h) > 0.7 then return s end end
end

local function polygon(x0, x1, z0, z1)
    return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } }
end

--- the side the gate is in: driving along it, the gate is on the left
function Leave.gateSide(gate) return sideOf(gate.yaw - pi / 2) end

--- beyond the edge, open at the gate
local function walls(E, G)
    local hw, T, all = (G.width or Leave.DEFAULTS.gateWidth) / 2, 6, {}
    local function wall(alongX, a0, a1, c0, c1, open, at)
        local function put(p, q)
            if q - p > 0.1 then all[#all + 1] = alongX and polygon(p, q, c0, c1) or polygon(c0, c1, p, q) end
        end
        if open then put(a0, at - hw); put(at + hw, a1) else put(a0, a1) end
    end
    local side = Leave.gateSide(G)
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

function Leave.way(rig, q)
    local D, E, G = Leave.DEFAULTS, q.edge, q.gate
    local polygons = walls(E, G)
    polygons[#polygons + 1] = polygon(q.standing.x0, q.standing.x1, q.standing.z0, q.standing.z1)
    for _, p in ipairs(q.around or {}) do polygons[#polygons + 1] = p end
    local ground = Obstacles.new(polygons)
    local tightest = Planner.limits({ tractor = rig.tractor, trailer = rig.trailer }).rigRadius
    local gx, gz = sin(G.yaw), cos(G.yaw)
    local from, first = q.from, sideOf(q.from.yaw)
    local last = Leave.gateSide(G)

    local ways = {}
    for _, inset in ipairs(D.insets) do
        local corner = { { x = E.x1 - inset, z = E.z1 - inset }, { x = E.x0 + inset, z = E.z1 - inset },
                         { x = E.x0 + inset, z = E.z0 + inset }, { x = E.x1 - inset, z = E.z0 + inset } }
        for _, times in ipairs(D.radii) do
            local radius = tightest * times
            for _, straight in ipairs(D.straight) do
                local gate = { x = G.x + gx * straight, z = G.z + gz * straight, yaw = G.yaw }
                local function try(poses)
                    poses[#poses + 1] = gate
                    local paths, length = chain(poses, radius)
                    -- (a little longer rather than tighter)
                    if paths then ways[#ways + 1] = { paths = paths, cost = length + (times < 1.1 and 10 or 0), n = #ways } end
                end
                -- on ahead: 0 to 4 corners
                for corners = 0, 4 do
                    if (first + corners - last) % 4 == 0 then
                        local poses = { from }
                        for k = 0, corners - 1 do
                            local s = (first + k - 1) % 4 + 1
                            local h = HEADING[s % 4 + 1]
                            poses[#poses + 1] = { x = corner[s].x + sin(h) * radius, z = corner[s].z + cos(h) * radius, yaw = h }
                        end
                        try(poses)
                    end
                end
                -- round onto its lane back
                for _, on in ipairs(q.ahead and {} or D.back) do
                    local h = HEADING[first]
                    local ux, uz = sin(h), cos(h)
                    local c = corner[first]
                    -- (level with where it is, on the lane)
                    local d = (from.x - c.x) * ux + (from.z - c.z) * uz + on
                    for corners = 0, 4 do
                        if (first - corners - last) % 4 == 0 then
                            local poses = { from, { x = c.x + ux * d, z = c.z + uz * d, yaw = h + pi } }
                            for k = 0, corners - 1 do
                                local s = (first - k - 2) % 4 + 1
                                local hb = HEADING[s] + pi
                                poses[#poses + 1] = { x = corner[s].x + sin(hb) * radius, z = corner[s].z + cos(hb) * radius, yaw = hb }
                            end
                            try(poses)
                        end
                    end
                end
            end
        end
    end
    table.sort(ways, function(a, b)
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a.n < b.n
    end)

    for _, w in ipairs(ways) do
        local points = {}
        for _, path in ipairs(w.paths) do
            for _, p in ipairs(Dubins.sampleMany(path, D.step)) do
                local l = points[#points]
                if not l or (l.x - p.y) ^ 2 + (l.z - p.x) ^ 2 > 0.01 then points[#points + 1] = { x = p.y, z = p.x } end
            end
        end
        points[#points + 1] = { x = G.x + gx * D.road, z = G.z + gz * D.road }
        -- (roughly first: the middle of its way)
        local ok = true
        for i = 1, #points - 1, 3 do if ground:distance(points[i].x, points[i].z) < 1 then ok = false; break end end
        if ok then
            rig:place({ x = from.x, z = from.z, yaw = from.yaw, speed = 10 / 3.6 })
            local course = Course.new({ { points = points } })
            local driver = Driver.new(rig, course, { speed = D.speed, lateralAcceleration = D.lateralAcceleration })
            local t, nextCheck = 0, 0
            while not driver:isFinished() do
                if t >= nextCheck then
                    nextCheck = nextCheck + D.checkEvery
                    if t > 900 or rig:isJackknifed() or not ground:outlineClear(rig:outline(), D.clear) then ok = false; break end
                end
                rig:step(0.05, driver:update(0.05, { pose = rig:pose(), trailer = rig:trailerPose() }))
                t = t + 0.05
            end
            if ok then return points end
        end
    end
    return nil
end

return Leave
