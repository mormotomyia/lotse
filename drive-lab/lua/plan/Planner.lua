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
A goal counts as reached within goalPosition m, goalYaw of its heading and (rig) goalArticulation: the rig stands
where the user put it, the trailer straight behind. It is reached by driving there on the shortest way of the
vehicle's radius (Dubins), coming in straight for the shortest lead-in (leadIns) that straightens the trailer; the
search tries that every analyticEvery steps. A waypoint counts within waypointPosition m, any heading.
The search's way is made of fixed bends and snakes; it is smoothed afterwards: pieces in a row forwards are replaced
by the shortest way of the vehicle's radius between their ends, when the whole way, driven again, still keeps its
gap, passes the waypoints in their order and ends on the goal. The way comes out as course sections: forwards the tractor's (chopper's) way, backwards with a trailer the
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
    goalPosition = 0.25,        -- m: the goal is where the user put it ...
    goalYaw = math.rad(2),      -- ... facing as the user set it ...
    goalArticulation = math.rad(2), -- ... and the trailer straight behind (asked for by the user 2026-12-08)
    leadIns = { 0, 4, 8, 12, 16, 20, 25, 30 }, -- m straight onto the goal to try: the shortest that straightens it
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
-- pieces of the way
--   { reverse, controls = { {k, ds}, ... } }  the tractor (chopper: its front axle) on these curvatures, ds m each
--   { reverse = true, trailerCurvature, length }  the rig backwards: its trailer on an arc, steered by the
--                                                 articulation as the driver does it

--- a vehicle in a planning state, steering set at once (no lag: planning)
local function vehicleAt(kind, s)
    local v = kind == "chopper" and Vehicles.chopper({ x = s.x, z = s.z, yaw = s.yaw })
            or Vehicles.rig({ x = s.x, z = s.z, yaw = s.yaw, articulation = s.art or 0 })
    v.steeringRate, v.acceleration, v.deceleration, v.maxReverseSpeed = 1e9, 1e9, 1e9, 1e9
    v.maxSteering = math.pi / 2 - 0.01
    return v
end

local function stateOf(v)
    return { x = v.x, z = v.z, yaw = v.yaw, art = v.articulation and v:articulation() or 0 }
end

local function arcPiece(p, reverse, k, length)
    local n = math.max(1, math.floor(length / p.substep + 0.5))
    local controls = {}
    for i = 1, n do controls[i] = { k, length / n } end
    return { reverse = reverse, controls = controls }
end

--- drives a piece from state s. nil if it hits something or the trailer folds too far; else the new state, the
--- points of the way (forwards the tractor's, backwards with a trailer the trailer's) and the tractor's points
local function drive(p, kind, s, piece, obstacles)
    local v = vehicleAt(kind, s)
    local h, L = v.hitchOffset, v.drawbarLength
    local trailerWay = piece.reverse and kind == "rig"
    local function ref()
        if trailerWay then
            local t = v:trailerPose()
            return { x = t.x, z = t.z }
        end
        return { x = v.x, z = v.z }
    end
    local pts, tractor = { ref() }, { { x = v.x, z = v.z } }
    local n = piece.controls and #piece.controls or math.max(1, math.floor(piece.length / p.substep + 0.5))
    local travelled, nextCheck = 0, p.checkEvery
    for i = 1, n do
        local k, d
        if piece.controls then
            k, d = piece.controls[i][1], piece.controls[i][2]
        else
            d = piece.length / n
            -- the trailer backs on its arc: the articulation that holds it there, steered to by the tractor
            local c = piece.trailerCurvature
            local aim = 0
            for _ = 1, 3 do aim = -math.asin(clamp(c * (L + h * math.cos(aim)), -0.99, 0.99)) end
            local theta = v:articulation()
            k = (p.gainArticulation * (theta - aim) + math.sin(theta) / L) / (1 + h * math.cos(theta) / L)
            k = clamp(k, -1 / v.minTurningRadius, 1 / v.minTurningRadius)
        end
        v.steering = math.atan(v.wheelbase * k)
        v:step(1, { curvature = k, speed = piece.reverse and -d or d })
        if v.articulation and math.abs(v:articulation()) > p.maxArticulation then
            return nil
        end
        travelled = travelled + d
        if travelled >= nextCheck - 1e-9 or i == n then
            nextCheck = travelled + p.checkEvery
            if not obstacles:outlineClear(v:outline(), p.gap) then
                return nil
            end
        end
        table.insert(pts, ref())
        table.insert(tractor, { x = v.x, z = v.z })
    end
    return stateOf(v), pts, tractor
end

local function moves(p, kind)
    local list = {}
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    for _, f in ipairs({ 0, 0.5, -0.5, 1, -1 }) do
        table.insert(list, { reverse = false, steer = f, piece = arcPiece(p, false, f / R, p.step) })
    end
    for _, f in ipairs({ 0, 1, -1 }) do
        local piece = kind == "chopper" and arcPiece(p, true, f / R, p.step)
                or { reverse = true, trailerCurvature = f / p.trailerRadius, length = p.step }
        table.insert(list, { reverse = true, steer = f, piece = piece })
    end
    return list
end

--- the shortest forwards way (Dubins, the vehicle's radius) from state s to pose q, as a piece. Dubins' frame: x,
--- y = z, heading counter-clockwise from +x; there "left" turns counter-clockwise, to the right in ours
local function dubinsControls(p, kind, s, q, controls)
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    local path = Dubins.solve({ x = s.x, y = s.z, t = math.pi / 2 - s.yaw }, { x = q.x, y = q.z, t = math.pi / 2 - q.yaw }, R)
    if path == nil then return nil end
    -- segment by segment, so that each bend is driven exactly as long as it is
    local sign = { L = -1, R = 1, S = 0 }
    for i, segType in ipairs({ path.type1, path.type2, path.type3 }) do
        local length = path.param[i] * path.rho
        if length > 1e-6 then
            local n = math.max(1, math.ceil(length / p.substep - 1e-9))
            for _ = 1, n do table.insert(controls, { sign[segType] / path.rho, length / n }) end
        end
    end
    return controls
end

--- forwards from state s onto pose q. Onto the goal (isGoal) the rig comes in straight for the last leadIn m, so
--- that its trailer stands straight behind it: the shortest lead-in that does it. Nil if each way hits something.
--- Else the piece, the state it ends in, the points and the tractor's points.
local function approach(p, kind, s, q, obstacles, isGoal)
    local leadIns = isGoal and p.leadIns or { 0 }
    for _, d in ipairs(leadIns) do
        local fx, fz = math.sin(q.yaw), math.cos(q.yaw)
        local pre = { x = q.x - fx * d, z = q.z - fz * d, yaw = q.yaw }
        local controls = dubinsControls(p, kind, s, pre, {})
        if controls then
            if d > 0 then
                local n = math.max(1, math.floor(d / p.substep + 0.5))
                for _ = 1, n do table.insert(controls, { 0, d / n }) end
            end
            local piece = { reverse = false, controls = controls }
            local e, pts, tractor = drive(p, kind, s, piece, obstacles)
            if e and (not isGoal or math.abs(e.art) <= p.goalArticulation) then
                return piece, e, pts, tractor
            end
        end
    end
    return nil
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
        return d <= p.goalPosition and math.abs(normalise(s.yaw - goal.yaw)) <= p.goalYaw
                and math.abs(s.art) <= p.goalArticulation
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
            if not isWaypoint and expansions % p.analyticEvery == 1 then
                local piece, s = approach(p, kind, node.s, goal, obstacles, true)
                if piece then
                    return { s = s, g = node.g, f = node.g, parent = node, piece = piece,
                             move = { reverse = false, steer = 0 } }, nil, expansions
                end
            end
            if expansions > p.maxExpansions then
                return nil, string.format("no way found within %d steps of the search", p.maxExpansions), expansions
            end
            for _, m in ipairs(list) do
                local s = drive(p, kind, node.s, m.piece, obstacles)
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
                    heap:push({ s = s, g = g, f = g + p.weight * h(s.x, s.z), parent = node, move = m, piece = m.piece })
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- the whole way: driven again from the start, checked, smoothed

--- drives all pieces from the start: nil if one hits something, misses a waypoint (in order, waypointPosition m)
--- or does not end on the goal with the trailer straight; else the states after each piece (0: the start) and
--- each piece's points
local function check(p, kind, start, pieces, waypoints, goal, obstacles)
    local states, ways = { [0] = start }, {}
    local w, s = 1, start
    for i, piece in ipairs(pieces) do
        local e, pts, tractor = drive(p, kind, s, piece, obstacles)
        if e == nil then return nil end
        for _, q in ipairs(tractor) do
            local wp = waypoints[w]
            if wp and (q.x - wp.x) ^ 2 + (q.z - wp.z) ^ 2 <= p.waypointPosition ^ 2 then
                w = w + 1
            end
        end
        states[i], ways[i], s = e, pts, e
    end
    if w <= #waypoints then return nil end
    if math.sqrt((s.x - goal.x) ^ 2 + (s.z - goal.z) ^ 2) > p.goalPosition
            or math.abs(normalise(s.yaw - goal.yaw)) > p.goalYaw or math.abs(s.art) > p.goalArticulation then
        return nil
    end
    return states, ways
end

--- the search's way snakes (pieces of fixed bends, no straight way to a waypoint): from each state, the farthest
--- later state on the same forwards run reachable on the shortest way of the vehicle's radius takes the place of
--- the pieces in between, if the whole way still holds (check)
local function smooth(p, kind, start, pieces, waypoints, goal, obstacles)
    local states, ways = check(p, kind, start, pieces, waypoints, goal, obstacles)
    if states == nil then return pieces, nil end
    local i = 0
    while i < #pieces - 1 do
        if not pieces[i + 1].reverse then
            local last = i + 1
            while last < #pieces and not pieces[last + 1].reverse do last = last + 1 end
            for j = last, i + 2, -1 do
                local isGoal = j == #pieces
                local piece = approach(p, kind, states[i], isGoal and goal or states[j], obstacles, isGoal)
                if piece then
                    local trial = {}
                    for a = 1, i do trial[a] = pieces[a] end
                    table.insert(trial, piece)
                    for a = j + 1, #pieces do table.insert(trial, pieces[a]) end
                    local st, wy = check(p, kind, start, trial, waypoints, goal, obstacles)
                    if st then
                        pieces, states, ways = trial, st, wy
                        break
                    end
                end
            end
        end
        i = i + 1
    end
    return pieces, ways
end

--- course sections from the pieces' points (same direction merged)
local function sectionsOf(pieces, ways)
    local sections = {}
    for i, piece in ipairs(pieces) do
        local last = sections[#sections]
        if last == nil or last.reverse ~= piece.reverse then
            last = { reverse = piece.reverse, points = { ways[i][1] } }
            table.insert(sections, last)
        end
        for a = 2, #ways[i] do
            table.insert(last.points, ways[i][a])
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
    local goal = { x = t.goal.x, z = t.goal.z, yaw = t.goal.yaw or 0 }
    local waypoints = t.waypoints or {}
    local legs = {}
    for _, w in ipairs(waypoints) do table.insert(legs, { x = w.x, z = w.z, waypoint = true }) end
    table.insert(legs, goal)
    local pieces, expansions = {}, 0
    local from = start
    for i, leg in ipairs(legs) do
        local node, reason, n = searchLeg(p, kind, from, leg, obstacles, bounds, leg.waypoint)
        expansions = expansions + n
        if node == nil then
            return { reason = (leg.waypoint and ("to waypoint " .. i .. ": ") or "to the goal: ") .. reason,
                     expansions = expansions }
        end
        from = node.s
        local legPieces = {}
        while node and node.piece do
            table.insert(legPieces, 1, node.piece)
            node = node.parent
        end
        for _, piece in ipairs(legPieces) do table.insert(pieces, piece) end
    end
    if #pieces == 0 then
        return { reason = "already there", sections = {}, length = 0, expansions = expansions }
    end
    local ways
    pieces, ways = smooth(p, kind, start, pieces, waypoints, goal, obstacles)
    if ways == nil then
        return { reason = "the way found does not hold when driven again", expansions = expansions }
    end
    local sections = sectionsOf(pieces, ways)
    local length = 0
    for _, s in ipairs(sections) do
        for i = 2, #s.points do
            length = length + math.sqrt((s.points[i].x - s.points[i - 1].x) ^ 2 + (s.points[i].z - s.points[i - 1].z) ^ 2)
        end
    end
    return { sections = sections, length = length, expansions = expansions }
end

return Planner
