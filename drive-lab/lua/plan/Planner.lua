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
maxArticulation.
The rig's limits come from the vehicle (Planner.limits; the user 2026-12-08: the model general, a wagon only data),
each a margin (articulationMargin) inside the next: the joint's limit M (there it jackknifes) > what the driver aims at
most backwards (M - margin, drive.Driver) > maxArticulation, what a planned way may reach (M - 2 margins) > where the
rig's moves settle (M - 3 margins): forwards the tightest radius (at least the tractor's) whose steady turn holds the
trailer there (with its forced steering, as fast as the driver drives), backwards the trailer's radius that does
(drive.Driver.steadyArticulation).
A search that finds no way within hurryAfter steps starts again with the estimate counting hurryWeight times and the
tractor's full lock among the forwards moves (a short swing, as long as the trailer allows: where there is little
room, e.g. turning round in a lane): a little longer way in a second rather than the shortest in a minute.
Cost: length, backwards times reversePenalty, a change of direction switchPenalty, a change of curvature steerPenalty
per step. Estimate: the length of the shortest way round the obstacles on a grid (no turning
radius), at least the straight line; onto a goal pose at least the shortest way of the vehicle's radius (Dubins, no
obstacles) to where it comes in straight or to where it backs in (and that). States are told apart by cell, heading
and (rig) articulation.
A goal counts as reached within goalPosition m, goalYaw of its heading and (rig) goalArticulation: the rig stands
where the user put it, the trailer straight behind. Every analyticEvery steps the search tries to get there from the
state it is at, each way a candidate at its cost:
  forwards       the shortest way of the vehicle's radius (Dubins), coming in straight for the shortest lead-in
                 (leadIns, at least 10 m: the driver settles on it) that straightens the trailer
  backwards      straight backwards onto the goal (reverse parking), only if short (reverseStretch) and round one
                 bend at most (reverseTurn)
  backing in     as a driver parks: forwards to where he stops (backInPoses: the vehicle driven forwards out of the
                 goal) and from there backwards along the way it came out
After its first candidate the search goes on lookOn steps for a cheaper one (or until no open state can be cheaper)
and takes the cheapest: forwards is preferred as backwards costs more. A waypoint counts within waypointPosition m,
any heading.
The search's way is made of fixed bends and snakes; it is smoothed afterwards: pieces in a row forwards are replaced
by the shortest way of the vehicle's radius between their ends, when the whole way, driven again, still keeps its
gap, passes the waypoints in their order and ends on the goal. The way comes out as course sections: forwards the
tractor's (chopper's) way, backwards with a trailer the trailer's way, as the driver drives them.

Planner.plan{ vehicle = "rig" | "chopper", tractor, trailer (the rig's: names or data, sim.Vehicles),
              start = {x, z, yaw}, goal = {x, z, yaw}, waypoints = { {x, z} }, obstacles = { polygon, ... }, gap = 1, maxExpansions }
  -> { sections, length, expansions } or { reason }
Planner.limits{ tractor, trailer } -> { maxArticulation, rigRadius, trailerRadius, settle } (the rig's, see above)
]]

local Vehicles = require("sim.Vehicles")
local Obstacles = require("world.Obstacles")
local Dubins = require("plan.Dubins")
local Course = require("drive.Course")
local Driver = require("drive.Driver")

local Planner = {}

Planner.DEFAULTS = {
    step = 3,                   -- m per move
    substep = 0.25,             -- m of integration
    checkEvery = 1.5,           -- m between outline checks on a move
    sampleStep = 1.0,           -- m between the sampled points of the outline
    cell = 1.0,                 -- m
    yawBins = 36,               -- 10 degrees
    articulationBin = math.rad(15),
    articulationMargin = math.rad(5), -- the rig's limits from its joint's limit (Planner.limits)
    rigRadius = false,          -- m, the rig forwards; false: from the vehicle (Planner.limits)
    chopperRadius = 9,          -- m
    trailerRadius = false,      -- m, the trailer backwards; false: from the vehicle
    maxArticulation = false,    -- rad; false: from the vehicle
    lockRadius = false,         -- m, the tractor on full lock (forwards, short swings); false: from the vehicle
    gainArticulation = 0.8,     -- as drive.Driver
    reversePenalty = 1.5,
    switchPenalty = 10,
    steerPenalty = 0.3,
    goalPosition = 0.25,        -- m: the goal is where the user put it ...
    goalYaw = math.rad(2),      -- ... facing as the user set it ...
    goalArticulation = math.rad(2), -- ... and the trailer straight behind (asked for by the user 2026-12-08)
    leadIns = { 10, 15, 20, 25, 30 }, -- m straight onto the goal to try: the shortest that straightens the trailer;
                                      -- at least 10 m: the driver (its steering lags) settles on it
    reverseLeadIns = { 8, 12, 16, 20, 25, 30 }, -- m straight backwards onto the goal (the trailer settles on it)
    backInStraights = { 4, 8, 12, 16, 20 }, -- m a driver drives out of the goal straight before he turns (backInPoses)
    backInSettle = 10,          -- m straight on after the turn: the trailer straightens
    reverseStretch = 1.5,       -- a backwards way onto the goal (before its lead-in) at most this times the straight
                                -- line: reversing only as far as needed
    reverseTurn = math.pi / 2 + 0.1, -- ... and turning at most a quarter turn: a driver backs round one bend at most
    waypointPosition = 2.0,
    gap = 1.0,
    margin = 40,                -- m round everything the search may use
    maxExpansions = 60000,
    weight = 1.5,               -- the estimate counts this much (faster, a little longer ways)
    hurryAfter = 300,           -- steps of the search; then it searches again with ...
    hurryWeight = 4,            -- ... the estimate counting this much (Planner.plan)
    analyticEvery = 5,          -- every this many steps of the search: straight to the goal on a Dubins way?
    lookOn = 100,               -- steps the search goes on after its first way onto the goal, for a cheaper one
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
-- the rig's limits from the vehicle

--- the articulation (rad) of rig v driven forwards round and round with its tractor's rear axle on radius R (m), at
--- kmh: the trailer turns round the same centre. Its axles' side slip balances about the point x0 behind the hitch
--- that moves along the trailer (sim.Vehicles: the trailer turns sum(d_i (v - u tan delta_i)) / sum(d_i^2); turning at
--- the rate w, the point x behind the hitch moves across it at v - w x, and u / w = R_t, the centre's distance from
--- the trailer's line):
---   x0 = sum(d_i^2) / sum(d_i) + R_t sum(d_i tan delta_i) / sum(d_i)     (axles straight: the pivot)
--- the centre square to the trailer at x0: R_t^2 + x0^2 = R_h^2 = R^2 + h^2 (the hitch's distance from the centre),
--- theta = atan(h / R) + atan(x0 / R_t). The forced steering turns the axles after theta (delta_i = clamp(theta x
--- speed factor x steerScale_i, +-rotMax_i)): solved by iteration. pi / 2 if the trailer cannot go round (R_h < x0).
function Planner.forwardArticulation(v, R, kmh)
    local t, h = v.trailerSpec, v.hitchOffset
    local st = t.steering
    local factor = 1
    if st.endSpeed ~= st.startSpeed then
        factor = clamp(1 - (kmh - st.startSpeed) / (st.endSpeed - st.startSpeed), 0, 1)
    end
    local s1, s2 = 0, 0
    for _, a in ipairs(t.axles) do s1, s2 = s1 + a.distance, s2 + a.distance * a.distance end
    local L, rh2 = s2 / s1, R * R + h * h
    local theta = 0
    for _ = 1, 40 do
        local st1 = 0
        for _, a in ipairs(t.axles) do
            if a.steerScale ~= 0 then
                st1 = st1 + a.distance * math.tan(clamp(theta * factor * a.steerScale, -a.rotMax, a.rotMax))
            end
        end
        local q = st1 / s1
        -- R_t^2 + (L + q R_t)^2 = R_h^2
        local A, B, C = 1 + q * q, 2 * L * q, L * L - rh2
        local disc = B * B - 4 * A * C
        local rt = disc >= 0 and (-B + math.sqrt(disc)) / (2 * A) or -1
        local new = rt > 0 and math.atan(h / R) + math.atan2(L + q * rt, rt) or math.pi / 2
        theta = (theta + new) / 2           -- (damped: the steering and the articulation settle together)
    end
    return theta
end

--- the rig's limits from its tractor and trailer (t: { tractor, trailer, articulationMargin }), see the header:
--- { maxArticulation, rigRadius, trailerRadius, settle (the articulation its moves settle at) }
function Planner.limits(t)
    local m = t.articulationMargin or Planner.DEFAULTS.articulationMargin
    local v = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = t.tractor, trailer = t.trailer })
    local M = v.maxArticulation
    local settle = M - 3 * m
    -- forwards: the tightest radius (at least the tractor's) whose steady turn settles there, as fast as the driver
    -- drives (the forced steering fades with speed): bisection, the articulation falls as the radius grows
    local kmh = Driver.DEFAULTS.speed * 3.6
    local lo, hi = v.minTurningRadius, v.minTurningRadius
    if Planner.forwardArticulation(v, lo, kmh) > settle then
        while Planner.forwardArticulation(v, hi, kmh) > settle do lo, hi = hi, hi * 2 end
        for _ = 1, 30 do
            local mid = (lo + hi) / 2
            if Planner.forwardArticulation(v, mid, kmh) > settle then lo = mid else hi = mid end
        end
    end
    -- backwards (the axles straight): the trailer's curvature whose steady state is that articulation
    local L, h = v.drawbarLength, v.hitchOffset
    local clo, chi = 0, 1 / L
    for _ = 1, 40 do
        local mid = (clo + chi) / 2
        if Driver.steadyArticulation(mid, L, h) > settle then chi = mid else clo = mid end
    end
    return { maxArticulation = M - 2 * m, rigRadius = hi, trailerRadius = 1 / clo, settle = settle,
             lockRadius = v.minTurningRadius }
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
--   { reverse = true, trailerPath }                the rig backwards: its trailer along a course section, steered
--                                                 as drive.Driver does it (articulation, its feedback, its gains)

--- a vehicle in a planning state, steering set at once (no lag: planning)
--- (a state carries the rig's trailer and its forced steering's angle along)
local function vehicleAt(kind, s)
    local v = kind == "chopper" and Vehicles.chopper({ x = s.x, z = s.z, yaw = s.yaw })
            or Vehicles.rig({ x = s.x, z = s.z, yaw = s.yaw, articulation = s.art or 0, axleAngle = s.axle },
                            { trailer = s.trailer, tractor = s.tractor })
    v.steeringRate, v.acceleration, v.deceleration, v.maxReverseSpeed = 1e9, 1e9, 1e9, 1e9
    v.maxSteering = math.pi / 2 - 0.01
    return v
end

local function stateOf(v)
    return { x = v.x, z = v.z, yaw = v.yaw, art = v.articulation and v:articulation() or 0,
             axle = v.axleAngle, trailer = v.trailer, tractor = v.tractor }
end

local function arcPiece(p, reverse, k, length)
    local n = math.max(1, math.floor(length / p.substep + 0.5))
    local controls = {}
    for i = 1, n do controls[i] = { k, length / n } end
    return { reverse = reverse, controls = controls }
end

--- drives a piece from state s. nil if it hits something or the trailer folds too far; else the new state, the
--- points of the way (forwards the tractor's, backwards with a trailer the trailer's), the tractor's points and (rig)
--- the trailer's points
local function drive(p, kind, s, piece, obstacles)
    local v = vehicleAt(kind, s)
    local h, L = v.hitchOffset, v.drawbarLength
    local trailerWay = piece.reverse and kind == "rig"
    -- the forced steering fades with speed: as fast as the driver will drive it
    v.assumedSpeed = (piece.reverse and Driver.DEFAULTS.reverseSpeed or Driver.DEFAULTS.speed) * 3.6
    local function ref()
        if trailerWay then
            local t = v:trailerPose()
            return { x = t.x, z = t.z }
        end
        return { x = v.x, z = v.z }
    end
    local function trailerPoint()
        if kind == "rig" then
            local t = v:trailerPose()
            return { x = t.x, z = t.z }
        end
    end
    local pts, tractor, trailer = { ref() }, { { x = v.x, z = v.z } }, { trailerPoint() }
    local sec, hint = piece.trailerPath, 1
    local n = piece.controls and #piece.controls
            or sec and math.ceil(2 * sec.length / p.substep) + 40
            or math.max(1, math.floor(piece.length / p.substep + 0.5))
    local travelled, nextCheck = 0, p.checkEvery
    local D = Driver.DEFAULTS
    local aimMax = Driver.aimLimit(v)     -- (backwards along a way: as the driver aims)
    for i = 1, n do
        local k, d
        if piece.controls then
            k, d = piece.controls[i][1], piece.controls[i][2]
        elseif sec then
            local t = v:trailerPose()
            local q = Course.project(sec, t.x, t.z, hint)
            hint = q.index
            if q.s >= sec.length - 1e-3 then break end
            d = math.min(p.substep, sec.length - q.s)
            local c = Course.curvatureAt(sec, q.s + math.max(0.5, D.reverseSpeed * D.preview))
                    - D.trailerGainLateral * q.lateral
                    - D.trailerGainHeading * math.sin(normalise(t.yaw + math.pi - q.yaw))
            local aim = clamp(-Driver.steadyArticulation(c, L, h), -aimMax, aimMax)
            local theta = v:articulation()
            k = (D.gainArticulation * (theta - aim) + math.sin(theta) / L) / (1 + h * math.cos(theta) / L)
            k = clamp(k, -1 / v.minTurningRadius, 1 / v.minTurningRadius)
        else
            d = piece.length / n
            -- the trailer backs on its arc: the articulation that holds it there, steered to by the tractor
            local aim = -Driver.steadyArticulation(piece.trailerCurvature, L, h)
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
        trailer[#trailer + 1] = trailerPoint()
    end
    if sec and not obstacles:outlineClear(v:outline(), p.gap) then
        return nil
    end
    return stateOf(v), pts, tractor, trailer
end

local function moves(p, kind)
    local list = {}
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    for _, f in ipairs({ 0, 0.5, -0.5, 1, -1 }) do
        table.insert(list, { reverse = false, steer = f, piece = arcPiece(p, false, f / R, p.step) })
    end
    if p.hurried and kind == "rig" and p.lockRadius and p.lockRadius < 0.8 * R then
        -- the tractor on full lock: tighter than the trailer can follow for long, but a short swing is what turns
        -- it round where there is little room (the articulation is checked as it goes); only in the hurried search
        -- (Planner.plan): with room the rig's own radius makes the calmer way
        for _, f in ipairs({ R / p.lockRadius, -R / p.lockRadius }) do
            table.insert(list, { reverse = false, steer = f, piece = arcPiece(p, false, f / R, p.step) })
        end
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
local function dubinsControls(p, R, s, q, controls)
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
--- the points of a way driven on controls { {k, ds} } from pose `from` (its yaw: the direction of travel)
local function integrate(from, controls)
    local pts, x, z, yaw = { { x = from.x, z = from.z } }, from.x, from.z, from.yaw
    for _, c in ipairs(controls) do
        local mid = yaw + c[1] * c[2] / 2
        x, z, yaw = x + math.sin(mid) * c[2], z + math.cos(mid) * c[2], yaw + c[1] * c[2]
        table.insert(pts, { x = x, z = z })
    end
    return pts
end

--- a quick test before a way is driven: its reference point keeps half the vehicle's width and the gap to the
--- obstacles (less a little, the grid is approximate) every metre. Only a way that passes it can hold.
local function roughlyClear(p, kind, obstacles, pts)
    local need = (kind == "chopper" and 1.65 or 1.5) + p.gap - 0.3
    for i = 1, #pts, 4 do
        if obstacles:distance(pts[i].x, pts[i].z) < need then return false end
    end
    return true
end

local function approach(p, kind, s, q, obstacles, isGoal)
    local leadIns = isGoal and p.leadIns or { 0 }
    for _, d in ipairs(leadIns) do
        local fx, fz = math.sin(q.yaw), math.cos(q.yaw)
        local pre = { x = q.x - fx * d, z = q.z - fz * d, yaw = q.yaw }
        local controls = dubinsControls(p, kind == "chopper" and p.chopperRadius or p.rigRadius, s, pre, {})
        if controls then
            if d > 0 then
                local n = math.max(1, math.floor(d / p.substep + 0.5))
                for _ = 1, n do table.insert(controls, { 0, d / n }) end
            end
            if roughlyClear(p, kind, obstacles, integrate(s, controls)) then
                local piece = { reverse = false, controls = controls }
                local e, pts, tractor = drive(p, kind, s, piece, obstacles)
                if e and (not isGoal or math.abs(e.art) <= p.goalArticulation) then
                    return piece, e, pts, tractor
                end
            end
        end
    end
    return nil
end

local function onGoal(p, e, q)
    return math.sqrt((e.x - q.x) ^ 2 + (e.z - q.z) ^ 2) <= p.goalPosition
            and math.abs(normalise(e.yaw - q.yaw)) <= p.goalYaw and math.abs(e.art) <= p.goalArticulation
end

local function lengthOf(controls)
    local length = 0
    for _, c in ipairs(controls) do length = length + c[2] end
    return length
end

--- a backwards way no longer than reverseStretch times the straight line from a to b and turning at most
--- reverseTurn: reversing only as far as needed (a long loop backwards is not what a driver does: he drives forwards
--- and backs in a short way, round one bend at most)
local function shortEnough(p, controls, a, b)
    local turn = 0
    for _, c in ipairs(controls) do turn = turn + math.abs(c[1] * c[2]) end
    return lengthOf(controls) <= p.reverseStretch * math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) + 1e-6
            and turn <= p.reverseTurn
end

--- backwards from state s onto the goal pose q (reverse parking). The rig: its trailer on the shortest way of
--- trailerRadius to where it stands behind the tractor on the goal, the last lead-in m straight, steered as the
--- driver does it. The chopper: its front axle on the shortest way of its radius. Only short ways (shortEnough).
--- The shortest lead-in that ends on the goal; nil if none does or each hits something. Else as approach.
local function approachBackwards(p, kind, s, q, obstacles)
    local fx, fz = math.sin(q.yaw), math.cos(q.yaw)
    local v0 = vehicleAt(kind, s)
    for _, d in ipairs(p.reverseLeadIns) do
        local piece
        if kind == "chopper" then
            -- in its direction of travel (heading turned round): the lead-in ends on q, d m ahead of q it starts
            local pre = { x = q.x + fx * d, z = q.z + fz * d, yaw = q.yaw + math.pi }
            local controls = dubinsControls(p, p.chopperRadius, { x = s.x, z = s.z, yaw = s.yaw + math.pi }, pre, {})
            if controls and not shortEnough(p, controls, s, pre) then controls = nil end
            if controls then
                local n = math.max(1, math.floor(d / p.substep + 0.5))
                for _ = 1, n do table.insert(controls, { 0, d / n }) end
                if roughlyClear(p, kind, obstacles, integrate({ x = s.x, z = s.z, yaw = s.yaw + math.pi }, controls)) then
                    -- backwards the vehicle's curvature is the other way round to the one of its way
                    for _, c in ipairs(controls) do c[1] = -c[1] end
                    piece = { reverse = true, controls = controls }
                end
            end
        else
            local back = v0.hitchOffset + v0.drawbarLength
            local tg = { x = q.x - fx * back, z = q.z - fz * back }
            local tr = v0:trailerPose()
            local from = { x = tr.x, z = tr.z, yaw = tr.yaw + math.pi }
            local pre = { x = tg.x + fx * d, z = tg.z + fz * d, yaw = q.yaw + math.pi }
            local controls = dubinsControls(p, p.trailerRadius, from, pre, {})
            if controls and not shortEnough(p, controls, from, pre) then controls = nil end
            if controls then
                -- the trailer's way: the Dubins way, then straight onto where it stands
                local pts = integrate(from, controls)
                table.insert(pts, { x = tg.x, z = tg.z })
                if roughlyClear(p, kind, obstacles, pts) then
                    local course = Course.new({ { reverse = true, points = pts } })
                    piece = { reverse = true, trailerPath = course.sections[1] }
                end
            end
        end
        if piece then
            local e, pts, tractor = drive(p, kind, s, piece, obstacles)
            if e and onGoal(p, e, q) then
                return piece, e, pts, tractor
            end
        end
    end
    return nil
end

local function straightOn(p, controls, d)
    local n = math.max(1, math.floor(d / p.substep + 0.5))
    for _ = 1, n do table.insert(controls, { 0, d / n }) end
end

--- where a driver stops to back onto the goal q, as a driver does it (forwards past, then a short way back): the
--- vehicle driven forwards out of the goal, straight on for one of backInStraights m, a quarter turn of its radius
--- either way, straight on backInSettle m (the trailer straightens), or straight on only. Each way out that keeps
--- the gap, driven back (the rig: its trailer along the way the trailer came out, as the driver backs it; the
--- chopper: on the same bends) and still ending on the goal: { pose, piece (the way back in), length }, the shortest
--- first. rig: a state whose tractor and trailer it is.
local function backInPoses(p, kind, q, obstacles, rig)
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    local outs = {}
    for _, a in ipairs(p.backInStraights) do
        for _, side in ipairs({ 1, -1 }) do
            local c = {}
            straightOn(p, c, a)
            local arc = math.pi / 2 * R
            local n = math.ceil(arc / p.substep)
            for _ = 1, n do table.insert(c, { side / R, arc / n }) end
            straightOn(p, c, p.backInSettle)
            table.insert(outs, c)
        end
        local c = {}
        straightOn(p, c, a + p.backInSettle)
        table.insert(outs, c)
    end
    local poses = {}
    local from = { x = q.x, z = q.z, yaw = q.yaw, art = 0, tractor = rig.tractor, trailer = rig.trailer }
    for _, c in ipairs(outs) do
        local e, _, _, trailer = drive(p, kind, from, { reverse = false, controls = c }, obstacles)
        if e then
            local piece
            if kind == "chopper" then
                -- backwards on the same bends it retraces its way
                local back = {}
                for i = #c, 1, -1 do table.insert(back, { c[i][1], c[i][2] }) end
                piece = { reverse = true, controls = back }
            else
                local pts = {}
                for i = #trailer, 1, -1 do table.insert(pts, trailer[i]) end
                piece = { reverse = true, trailerPath = Course.new({ { reverse = true, points = pts } }).sections[1] }
            end
            -- it gets there with the trailer straight (approach): from there back in
            local pose = { x = e.x, z = e.z, yaw = e.yaw, art = 0, tractor = rig.tractor, trailer = rig.trailer }
            local g = drive(p, kind, pose, piece, obstacles)
            if g and onGoal(p, g, q) then
                local length = piece.trailerPath and piece.trailerPath.length or lengthOf(piece.controls)
                -- what backing in costs: its length backwards and the change of direction
                table.insert(poses, { pose = pose, piece = piece, length = length,
                                      cost = length * p.reversePenalty + p.switchPenalty })
            end
        end
    end
    table.sort(poses, function(a, b) return a.length < b.length end)
    return poses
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
    local backIn = not isWaypoint and backInPoses(p, kind, goal, obstacles, start) or {}
    -- onto a goal pose at least the shortest way of the vehicle's radius (no obstacles) to where its shortest
    -- lead-in starts and the lead-in, or to where it backs in and backing in: it tells the search which headings
    -- lead there, and that it comes in straight
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    local ends = {}
    if not isWaypoint then
        local d = p.leadIns[1]
        table.insert(ends, { x = goal.x - math.sin(goal.yaw) * d, y = goal.z - math.cos(goal.yaw) * d,
                             t = math.pi / 2 - goal.yaw, cost = d })
        for _, b in ipairs(backIn) do
            table.insert(ends, { x = b.pose.x, y = b.pose.z, t = math.pi / 2 - b.pose.yaw, cost = b.cost })
        end
    end
    local function estimate(s)
        local e = h(s.x, s.z)
        local from, way = { x = s.x, y = s.z, t = math.pi / 2 - s.yaw }, math.huge
        for _, q in ipairs(ends) do
            if way <= e then break end      -- (the estimate is e, whatever the other ends give)
            -- a Dubins way is no shorter than the straight line: only an end that could be nearer is solved
            if math.sqrt((q.x - from.x) ^ 2 + (q.y - from.y) ^ 2) + q.cost < way then
                local path = Dubins.solve(from, q, R)
                if path then way = math.min(way, Dubins.length(path) + q.cost) end
            end
        end
        return way < math.huge and math.max(e, way) or e
    end
    local root = { s = start, g = 0, f = p.weight * estimate(start) }
    local heap = newHeap()
    heap:push(root)
    local closed = {}
    local expansions = 0
    local candidate                 -- the cheapest way onto the goal found so far
    local lookUntil                 -- the search looks for a cheaper one until this step
    --- a way onto the goal from node: pieces { {piece, state after it} }, a candidate at its cost (the search takes
    --- the cheapest; forwards preferred: backwards costs more, as with the moves)
    local function offer(node, chain)
        local parent, g, move = node, node.g, node.move
        for _, c in ipairs(chain) do
            local piece = c[1]
            local length = piece.trailerPath and piece.trailerPath.length or lengthOf(piece.controls)
            g = g + length * (piece.reverse and p.reversePenalty or 1)
            if move and move.reverse ~= piece.reverse then
                g = g + p.switchPenalty
            end
            move = { reverse = piece.reverse, steer = 0 }
            parent = { s = c[2], g = g, f = g, parent = parent, piece = piece, move = move }
        end
        if candidate == nil or g < candidate.g then
            candidate = parent
        end
        lookUntil = lookUntil or expansions + p.lookOn
    end
    while true do
        local node = heap:pop()
        if candidate and (node == nil or expansions >= lookUntil or node.f >= candidate.g) then
            return candidate, nil, expansions
        end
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
            if not isWaypoint and expansions % p.analyticEvery == 1 and (candidate == nil
                    or node.g + math.sqrt((node.s.x - goal.x) ^ 2 + (node.s.z - goal.z) ^ 2) < candidate.g) then
                -- onto the goal from here: forwards, backwards, forwards to where it backs in and back in
                for _, try in ipairs({ approach, approachBackwards }) do
                    local piece, s = try(p, kind, node.s, goal, obstacles, true)
                    if piece then offer(node, { { piece, s } }) end
                end
                for _, b in ipairs(backIn) do
                    -- at least the straight line there and backing in: tried only if that could be cheaper
                    local piece, s
                    if candidate == nil or node.g + math.sqrt((node.s.x - b.pose.x) ^ 2 + (node.s.z - b.pose.z) ^ 2)
                            + b.cost < candidate.g then
                        piece, s = approach(p, kind, node.s, b.pose, obstacles, true)
                    end
                    if piece then
                        local e = drive(p, kind, s, b.piece, obstacles)
                        if e and onGoal(p, e, goal) then offer(node, { { piece, s }, { b.piece, e } }) end
                    end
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
                    heap:push({ s = s, g = g, f = g + p.weight * estimate(s), parent = node, move = m, piece = m.piece })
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
    if kind == "rig" then
        local limits = Planner.limits({ tractor = t.tractor, trailer = t.trailer, articulationMargin = p.articulationMargin })
        for _, k in ipairs({ "maxArticulation", "rigRadius", "trailerRadius", "lockRadius" }) do
            p[k] = p[k] or limits[k]
        end
    end
    local obstacles = Obstacles.new(t.obstacles or {})
    -- the area the search may use
    local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
    local function grow(q) minX, maxX = math.min(minX, q.x), math.max(maxX, q.x); minZ, maxZ = math.min(minZ, q.z), math.max(maxZ, q.z) end
    grow(t.start); grow(t.goal)
    for _, w in ipairs(t.waypoints or {}) do grow(w) end
    for _, poly in ipairs(t.obstacles or {}) do for _, q in ipairs(poly) do grow(q) end end
    local bounds = { minX = minX - p.margin, maxX = maxX + p.margin, minZ = minZ - p.margin, maxZ = maxZ + p.margin }

    local start = { x = t.start.x, z = t.start.z, yaw = t.start.yaw or 0, art = t.start.articulation or 0,
                    trailer = t.trailer, tractor = t.tractor }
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
        -- no way within hurryAfter steps: again, the estimate counting hurryWeight times (it heads for the goal,
        -- a little longer way soon rather than the shortest in a minute), the tractor's full lock among the moves
        local first = setmetatable({ maxExpansions = math.min(p.hurryAfter, p.maxExpansions) }, { __index = p })
        local node, reason, n = searchLeg(first, kind, from, leg, obstacles, bounds, leg.waypoint)
        expansions = expansions + n
        if node == nil and n > first.maxExpansions and p.maxExpansions > first.maxExpansions then
            local hurried = setmetatable({ weight = p.hurryWeight, maxExpansions = p.maxExpansions - n, hurried = true },
                                         { __index = p })
            node, reason, n = searchLeg(hurried, kind, from, leg, obstacles, bounds, leg.waypoint)
            expansions = expansions + n
            if node == nil and n > hurried.maxExpansions then
                reason = string.format("no way found within %d steps of the search", p.maxExpansions)
            end
        end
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
