--[[
drive-lab - Planner
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A drivable way from a start to a goal around obstacles, through waypoints in their order (decided by the user
2026-12-08: automatic, waypoints steer it, reversing when needed, forwards preferred). tests/test_planner.lua.

A search (hybrid A*) over the vehicle's own moves, each `step` m long:
  forwards   the tractor (chopper: its front axle) on an arc of curvature -1, -1/2, 0, 1/2, 1 times 1 / radius
             (the rig's radius: tighter its trailer turns too far); the trailer follows as in the simulation
  backwards  rig: the trailer on an arc of -1, 0, 1 times 1 / trailerRadius, steered by the articulation as the driver
             does it; chopper: as forwards, backwards
A move is taken if every `checkEvery` m the outline keeps `gap` to the obstacles and the articulation stays below
maxArticulation. Cost: length, backwards times reversePenalty, a change of direction switchPenalty, a change of
curvature steerPenalty per step. Estimate: the length of the shortest way round the obstacles on a grid (no turning
radius), at least the straight line. States are told apart by cell, heading and (rig) articulation.
A goal counts as reached within goalPosition m (a waypoint: waypointPosition m, any heading) and goalYaw of its
heading. The way comes out as course sections: forwards the tractor's (chopper's) way, backwards with a trailer the
trailer's way, as the driver drives them.

Planner.plan{ vehicle = "rig" | "chopper", start = {x, z, yaw}, goal = {x, z, yaw}, waypoints = { {x, z} },
              obstacles = { polygon, ... }, gap = 1, maxExpansions }
  -> { sections, length, expansions } or { reason }
]]

local Vehicles = require("sim.Vehicles")
local Obstacles = require("world.Obstacles")
local Dubins = require("plan.Dubins")

local Planner = {}

Planner.DEFAULTS = {
    step = 3,                   -- m per move
    substep = 0.25,             -- m of integration
    checkEvery = 1.5,           -- m between outline checks on a move
    sampleStep = 1.0,           -- m between the sampled points of the outline
    cell = 1.0,                 -- m
    yawBins = 36,               -- 10 degrees
    articulationBin = math.rad(15),
    rigRadius = 10,             -- m, the rig forwards (tighter its trailer turns beyond 45 degrees)
    chopperRadius = 9,          -- m
    trailerRadius = 12,         -- m, the trailer backwards
    maxArticulation = math.rad(50),
    gainArticulation = 0.8,     -- as drive.Driver
    reversePenalty = 1.5,
    switchPenalty = 10,
    steerPenalty = 0.3,
    goalPosition = 1.0,
    goalYaw = math.rad(10),
    waypointPosition = 2.0,
    gap = 1.0,
    margin = 40,                -- m round everything the search may use
    maxExpansions = 60000,
    weight = 1.5,               -- the estimate counts this much (faster, a little longer ways)
    analyticEvery = 5,          -- every this many steps of the search: straight to the goal on a Dubins way?
}

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

---------------------------------------------------------------------------------------------------------------------
-- a binary heap of nodes by f
local Heap = {}
Heap.__index = Heap
local function newHeap() return setmetatable({ n = 0 }, Heap) end
function Heap:push(node)
    self.n = self.n + 1
    local i = self.n
    self[i] = node
    while i > 1 do
        local p = math.floor(i / 2)
        if self[p].f <= self[i].f then break end
        self[p], self[i] = self[i], self[p]
        i = p
    end
end
function Heap:pop()
    if self.n == 0 then return nil end
    local top = self[1]
    self[1] = self[self.n]
    self[self.n] = nil
    self.n = self.n - 1
    local i = 1
    while true do
        local l, r, m = 2 * i, 2 * i + 1, i
        if l <= self.n and self[l].f < self[m].f then m = l end
        if r <= self.n and self[r].f < self[m].f then m = r end
        if m == i then break end
        self[m], self[i] = self[i], self[m]
        i = m
    end
    return top
end

---------------------------------------------------------------------------------------------------------------------
-- the estimate: shortest way on a grid round the (grown) obstacles, from the goal

local function heuristicGrid(p, obstacles, bounds, goal, halfWidth)
    local c = p.cell
    local nx = math.ceil((bounds.maxX - bounds.minX) / c) + 1
    local nz = math.ceil((bounds.maxZ - bounds.minZ) / c) + 1
    local blocked = {}
    local limit = halfWidth + p.gap - 0.5
    for i = 0, nx - 1 do
        for j = 0, nz - 1 do
            if obstacles:distance(bounds.minX + i * c, bounds.minZ + j * c) < limit then
                blocked[i * nz + j] = true
            end
        end
    end
    local dist = {}
    local gi = clamp(math.floor((goal.x - bounds.minX) / c + 0.5), 0, nx - 1)
    local gj = clamp(math.floor((goal.z - bounds.minZ) / c + 0.5), 0, nz - 1)
    local heap = newHeap()
    dist[gi * nz + gj] = 0
    heap:push({ f = 0, i = gi, j = gj })
    local D = math.sqrt(2) * c
    while true do
        local n = heap:pop()
        if n == nil then break end
        local k = n.i * nz + n.j
        if n.f <= dist[k] then
            for di = -1, 1 do
                for dj = -1, 1 do
                    if di ~= 0 or dj ~= 0 then
                        local i, j = n.i + di, n.j + dj
                        if i >= 0 and j >= 0 and i < nx and j < nz then
                            local kk = i * nz + j
                            if not blocked[kk] then
                                local nd = n.f + ((di ~= 0 and dj ~= 0) and D or c)
                                if dist[kk] == nil or nd < dist[kk] then
                                    dist[kk] = nd
                                    heap:push({ f = nd, i = i, j = j })
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return function(x, z)
        local e = math.sqrt((x - goal.x) ^ 2 + (z - goal.z) ^ 2)
        local i = math.floor((x - bounds.minX) / c + 0.5)
        local j = math.floor((z - bounds.minZ) / c + 0.5)
        local d = (i >= 0 and j >= 0 and i < nx and j < nz) and dist[i * nz + j] or nil
        return d and math.max(e, d) or e
    end
end

---------------------------------------------------------------------------------------------------------------------
-- the moves

--- a vehicle in a planning state, steering set at once (no lag: planning)
local function vehicleAt(kind, s)
    local v = kind == "chopper" and Vehicles.chopper({ x = s.x, z = s.z, yaw = s.yaw })
            or Vehicles.rig({ x = s.x, z = s.z, yaw = s.yaw, articulation = s.art or 0 })
    v.steeringRate, v.acceleration, v.deceleration, v.maxReverseSpeed = 1e9, 1e9, 1e9, 1e9
    v.maxSteering = math.pi / 2 - 0.01
    return v
end

--- drives one move from state s; nil if it hits something; else the new state and the points of the way
local function move(p, kind, s, m, obstacles)
    local v = vehicleAt(kind, s)
    local h, L = v.hitchOffset, v.drawbarLength
    local n = math.floor(p.step / p.substep + 0.5)
    local checkN = math.max(1, math.floor(p.checkEvery / p.substep + 0.5))
    local trailerWay = m.reverse and kind == "rig"
    local pts = {}
    local function ref()
        if trailerWay then
            local t = v:trailerPose()
            return { x = t.x, z = t.z }
        end
        return { x = v.x, z = v.z }
    end
    table.insert(pts, ref())
    for i = 1, n do
        local k = m.curvature
        if trailerWay then
            -- the trailer backs on its arc: the articulation that holds it there, steered to by the tractor
            local c = m.curvature
            local aim = 0
            for _ = 1, 3 do aim = -math.asin(clamp(c * (L + h * math.cos(aim)), -0.99, 0.99)) end
            local theta = v:articulation()
            k = (p.gainArticulation * (theta - aim) + math.sin(theta) / L) / (1 + h * math.cos(theta) / L)
            k = clamp(k, -1 / v.minTurningRadius, 1 / v.minTurningRadius)
        end
        v.steering = math.atan(v.wheelbase * k)
        v:step(p.substep, { curvature = k, speed = (m.reverse and -1 or 1) * p.substep / p.substep })
        -- (speed 1 m/s for one substep of `substep` s would move `substep` m)
        if v.articulation and math.abs(v:articulation()) > p.maxArticulation then
            return nil
        end
        if i % checkN == 0 or i == n then
            if not obstacles:outlineClear(v:outline(), p.gap) then
                return nil
            end
        end
        table.insert(pts, ref())
    end
    return { x = v.x, z = v.z, yaw = v.yaw, art = v.articulation and v:articulation() or 0 }, pts
end

local function moves(p, kind)
    local list = {}
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    for _, f in ipairs({ 0, 0.5, -0.5, 1, -1 }) do
        table.insert(list, { reverse = false, curvature = f / R, steer = f })
    end
    if kind == "chopper" then
        for _, f in ipairs({ 0, 1, -1 }) do
            table.insert(list, { reverse = true, curvature = f / R, steer = f })
        end
    else
        for _, f in ipairs({ 0, 1, -1 }) do
            table.insert(list, { reverse = true, curvature = f / p.trailerRadius, steer = f })
        end
    end
    return list
end

--- straight to the goal pose forwards on the shortest Dubins way (radius of the rig), if it hits nothing: the new
--- state and the points of the way, else nil. Dubins' frame: x, y = z, heading counter-clockwise from +x; there
--- "left" turns counter-clockwise, which is to the right in ours (yaw grows to the left, from +z towards +x)
local function analytic(p, kind, s, goal, obstacles)
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    local q0 = { x = s.x, y = s.z, t = math.pi / 2 - s.yaw }
    local q1 = { x = goal.x, y = goal.z, t = math.pi / 2 - goal.yaw }
    local path = Dubins.solve(q0, q1, R)
    if path == nil then return nil end
    local samples = Dubins.sampleMany(path, p.substep)
    local v = vehicleAt(kind, s)
    local pts = { { x = v.x, z = v.z } }
    local checkN = math.max(1, math.floor(p.checkEvery / p.substep + 0.5))
    for i = 2, #samples do
        local a, b = samples[i - 1], samples[i]
        local ds = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
        local k = -(b.curvature or 0)
        v.steering = math.atan(v.wheelbase * k)
        v:step(1, { curvature = k, speed = ds })
        if v.articulation and math.abs(v:articulation()) > p.maxArticulation then return nil end
        if i % checkN == 0 or i == #samples then
            if not obstacles:outlineClear(v:outline(), p.gap) then return nil end
        end
        table.insert(pts, { x = v.x, z = v.z })
    end
    return { x = v.x, z = v.z, yaw = v.yaw, art = v.articulation and v:articulation() or 0 }, pts
end

---------------------------------------------------------------------------------------------------------------------
-- one leg: from a state to a goal (a pose, or a waypoint: a position)

local function searchLeg(p, kind, start, goal, obstacles, bounds, isWaypoint)
    local halfWidth = kind == "chopper" and 1.65 or 1.5
    local h = heuristicGrid(p, obstacles, bounds, goal, halfWidth)
    local list = moves(p, kind)
    local yawBin = 2 * math.pi / p.yawBins
    local function key(s)
        local k = math.floor(s.x / p.cell) .. "," .. math.floor(s.z / p.cell) .. ","
                .. math.floor(normalise(s.yaw) / yawBin + 0.5)
        if kind == "rig" then
            k = k .. "," .. math.floor(s.art / p.articulationBin + 0.5)
        end
        return k
    end
    local function reached(s)
        local d = math.sqrt((s.x - goal.x) ^ 2 + (s.z - goal.z) ^ 2)
        if isWaypoint then
            return d <= p.waypointPosition
        end
        if d > p.goalPosition then return false end
        return goal.yaw == nil or math.abs(normalise(s.yaw - goal.yaw)) <= p.goalYaw
    end
    local root = { s = start, g = 0, f = p.weight * h(start.x, start.z) }
    local heap = newHeap()
    heap:push(root)
    local closed = {}
    local expansions = 0
    while true do
        local node = heap:pop()
        if node == nil then
            return nil, "no way found", expansions
        end
        local k = key(node.s)
        if not closed[k] then
            closed[k] = true
            if reached(node.s) then
                return node, nil, expansions
            end
            expansions = expansions + 1
            if not isWaypoint and goal.yaw ~= nil and expansions % p.analyticEvery == 1 then
                local s, pts = analytic(p, kind, node.s, goal, obstacles)
                if s then
                    return { s = s, g = node.g, f = node.g, parent = node, pts = pts,
                             move = { reverse = false, steer = 0 } }, nil, expansions
                end
            end
            if expansions > p.maxExpansions then
                return nil, string.format("no way found within %d steps of the search", p.maxExpansions), expansions
            end
            for _, m in ipairs(list) do
                local s, pts = move(p, kind, node.s, m, obstacles)
                if s and s.x >= bounds.minX and s.x <= bounds.maxX and s.z >= bounds.minZ and s.z <= bounds.maxZ
                        and not closed[key(s)] then
                    local cost = p.step * (m.reverse and p.reversePenalty or 1)
                    if node.move and node.move.reverse ~= m.reverse then
                        cost = cost + p.switchPenalty
                    end
                    if node.move then
                        cost = cost + p.steerPenalty * math.abs(m.steer - node.move.steer)
                    end
                    local g = node.g + cost
                    heap:push({ s = s, g = g, f = g + p.weight * h(s.x, s.z), parent = node, move = m, pts = pts })
                end
            end
        end
    end
end

--- the moves from the root to node, as course sections (same direction merged)
local function sectionsOf(nodes)
    local sections = {}
    for _, node in ipairs(nodes) do
        if node.move then
            local last = sections[#sections]
            if last == nil or last.reverse ~= node.move.reverse then
                last = { reverse = node.move.reverse, points = { node.pts[1] } }
                table.insert(sections, last)
            end
            for i = 2, #node.pts do
                table.insert(last.points, node.pts[i])
            end
        end
    end
    return sections
end

function Planner.plan(t)
    local p = {}
    for k, v in pairs(Planner.DEFAULTS) do p[k] = v end
    for k, v in pairs(t) do if Planner.DEFAULTS[k] ~= nil then p[k] = v end end
    local kind = t.vehicle or "rig"
    local obstacles = Obstacles.new(t.obstacles or {})
    -- the area the search may use
    local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
    local function grow(q) minX, maxX = math.min(minX, q.x), math.max(maxX, q.x); minZ, maxZ = math.min(minZ, q.z), math.max(maxZ, q.z) end
    grow(t.start); grow(t.goal)
    for _, w in ipairs(t.waypoints or {}) do grow(w) end
    for _, poly in ipairs(t.obstacles or {}) do for _, q in ipairs(poly) do grow(q) end end
    local bounds = { minX = minX - p.margin, maxX = maxX + p.margin, minZ = minZ - p.margin, maxZ = maxZ + p.margin }

    local start = { x = t.start.x, z = t.start.z, yaw = t.start.yaw or 0, art = t.start.articulation or 0 }
    if not obstacles:outlineClear(vehicleAt(kind, start):outline(), 0) then
        return { reason = "the start touches an obstacle" }
    end
    local goals = {}
    for _, w in ipairs(t.waypoints or {}) do table.insert(goals, { x = w.x, z = w.z, waypoint = true }) end
    table.insert(goals, { x = t.goal.x, z = t.goal.z, yaw = t.goal.yaw })
    local chain, expansions = {}, 0
    local from = start
    for i, goal in ipairs(goals) do
        local node, reason, n = searchLeg(p, kind, from, goal, obstacles, bounds, goal.waypoint)
        expansions = expansions + n
        if node == nil then
            return { reason = (goal.waypoint and ("to waypoint " .. i .. ": ") or "to the goal: ") .. reason,
                     expansions = expansions }
        end
        local legNodes = {}
        while node do
            table.insert(legNodes, 1, node)
            node = node.parent
        end
        for _, nd in ipairs(legNodes) do table.insert(chain, nd) end
        from = legNodes[#legNodes].s
    end
    local sections = sectionsOf(chain)
    -- merge across the legs (a waypoint is no stop when the direction stays)
    local merged = {}
    for _, s in ipairs(sections) do
        local last = merged[#merged]
        if last and last.reverse == s.reverse then
            for i = 2, #s.points do table.insert(last.points, s.points[i]) end
        else
            table.insert(merged, s)
        end
    end
    local length = 0
    for _, s in ipairs(merged) do
        for i = 2, #s.points do
            length = length + math.sqrt((s.points[i].x - s.points[i - 1].x) ^ 2 + (s.points[i].z - s.points[i - 1].z) ^ 2)
        end
    end
    if #merged == 0 then
        return { reason = "already there", sections = {}, length = 0, expansions = expansions }
    end
    return { sections = merged, length = length, expansions = expansions }
end

return Planner
