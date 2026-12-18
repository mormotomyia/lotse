--[[
drive-lab - Planner
Copyright (C) 2026 Lotse contributors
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

In the game a frame must not wait for a plan (a tenth of a second to some seconds; the whole mod has 5 ms per frame at
most): the same plan runs in time slices, as traffic.Fleet's plans do. Every part of it (the estimate's wave, each way
driven in thought, the ways tried onto the goal, the smoothing) says how much work it did: p.tick(units), a unit being
about a microsecond with LuaJIT (UNITS; the game's Lua is slower: there a budget of time is the safer one).
Every HAND_ON units the plan hands on: it calls its caller's tick(units), which may yield; never more than MOST_AT_ONCE
units come at once. Without a tick it runs through: the same code, the same way.
Plain Lua 5.1: nothing that hands on is called through pcall, table.sort or a metamethod (one cannot yield there). All
a plan needs while it runs is its own (its vehicle, its obstacles): any number may be under way, and one nobody needs
any more is simply dropped.

What keeps it cheap (the results are the same without it, bit for bit):
  one vehicle for the whole plan, put from state to state; points of a way only made where the way is needed
  the estimate's wave spreads only as far as it is asked for; the obstacles' distances are worked out where they are
  asked for (world.Obstacles); both, and the ways to back in, are kept for the hurried search
  a way onto the goal is tested roughly before anything is made or driven; forwards the tractor goes first alone
  (its way does not depend on the trailer, whose following is most of the work): if it touches something, that is all
  smoothing drives only what comes after the pieces it replaces: what lies before is the same as before

Planner.plan({ vehicle = "rig" | "chopper", tractor, trailer (the rig's: names or data, sim.Vehicles), chopper (its data, optional),
               start = {x, z, yaw}, goal = {x, z, yaw}, waypoints = { {x, z} }, obstacles = { polygon, ... }, gap = 1,
               maxExpansions }, tick (optional))
  -> { sections, length, expansions } or { reason }
Planner.start(the same request, { clock (s; only for a budget of time) }) -> job
  job:step(units, seconds) -> done     works until either is used up (nil: no limit), stops at the next hand-over
  job.result                           once done: what plan gives
  job:abandon()                        done, without a result
  job.units, job.lastUnits             the units it took so far, and in its last step
  (the request belongs to the job until it is done: do not change it meanwhile)
Planner.limits{ tractor, trailer } -> { maxArticulation, rigRadius, trailerRadius, settle } (the rig's, see above)
]]

local Vehicles = require("sim.Vehicles")
local Obstacles = require("world.Obstacles")
local Dubins = require("plan.Dubins")
local Course = require("drive.Course")
local Driver = require("drive.Driver")

local Planner = {}

local sin, cos, atan, abs, sqrt = math.sin, math.cos, math.atan, math.abs, math.sqrt
local floor, ceil, min, max, huge = math.floor, math.ceil, math.min, math.max, math.huge

local HAND_ON = 25                  -- units after which a plan hands on (Planner.plan's tick)
Planner.MOST_AT_ONCE = 100          -- units it hands on at most at once

-- what the parts of the work take, in units: about 1300 steps of the Lua machine each, so that they keep their
-- proportions whatever runs them (2026-12-12, tests/bench_planner.lua: 0.9 us with LuaJIT, 4 us with its compiler off)
local UNITS = {
    substep = 1.3,                  -- a substep driven in thought
    follow = 1.9,                   -- ... more, backwards along a way
    outline = 2,                    -- the outline against the obstacles
    alone = 1.5,                    -- the tractor alone to its next check, and that
    gridPoint = 0.3,                -- a distance to the obstacles worked out (world.Obstacles)
    wave = 0.4,                     -- a point of the estimate's wave
    dubins = 0.6,                   -- a shortest way of the vehicle's radius
    point = 0.05,                   -- a point of a way tested roughly, or made
    node = 1,                       -- a state taken from the open ones, or put there
    limits = 5,                     -- an articulation of the rig's limits (forwardArticulation)
}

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
    return max(lo, min(hi, v))
end

--- p.tick for a plan: counts the work the parts say they did (and the obstacles' distances worked out meanwhile) and
--- hands on to the caller's tick every HAND_ON units. Without a caller's tick nothing is counted.
local function counter(tick, obstacles)
    if tick == nil then return function() end end
    local count, worked = 0, 0
    return function(units)
        count = count + units
        local w = obstacles.worked
        if w and w ~= worked then
            count, worked = count + (w - worked) * UNITS.gridPoint, w
        end
        if count >= HAND_ON then
            units, count = count, 0
            tick(units)
        end
    end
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
--- { maxArticulation, rigRadius, trailerRadius, settle (the articulation its moves settle at) }; tick(units): optional
function Planner.limits(t, tick)
    local m = t.articulationMargin or Planner.DEFAULTS.articulationMargin
    local v = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = t.tractor, trailer = t.trailer })
    local M = v.maxArticulation
    local settle = M - 3 * m
    -- forwards: the tightest radius (at least the tractor's) whose steady turn settles there, as fast as the driver
    -- drives (the forced steering fades with speed): bisection, the articulation falls as the radius grows
    local kmh = Driver.DEFAULTS.speed * 3.6
    local function tooTight(R)
        if tick then tick(UNITS.limits) end
        return Planner.forwardArticulation(v, R, kmh) > settle
    end
    local lo, hi = v.minTurningRadius, v.minTurningRadius
    if tooTight(lo) then
        while tooTight(hi) do lo, hi = hi, hi * 2 end
        for _ = 1, 30 do
            local mid = (lo + hi) / 2
            if tooTight(mid) then lo = mid else hi = mid end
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
    local i, f = self.n + 1, node.f
    self.n = i
    while i > 1 do
        local p = floor(i / 2)
        local above = self[p]
        if above.f <= f then break end
        self[i] = above
        i = p
    end
    self[i] = node
end
function Heap:pop()
    local n = self.n
    if n == 0 then return nil end
    local top, node = self[1], self[n]
    self[n] = nil
    n = n - 1
    self.n = n
    if n == 0 then return top end
    -- the last one goes down from the top
    local i, f = 1, node.f
    while true do
        local l, r, m, mf = 2 * i, 2 * i + 1, i, f
        if l <= n and self[l].f < mf then m, mf = l, self[l].f end
        if r <= n and self[r].f < mf then m = r end
        if m == i then break end
        self[i] = self[m]
        i = m
    end
    self[i] = node
    return top
end

---------------------------------------------------------------------------------------------------------------------
-- the estimate: shortest way on a grid round the (grown) obstacles, from the goal. A wave (Dijkstra) spreads from the
-- goal, only as far as it was asked for: a point nearer than the wave's edge has its final distance.

local BLOCKED = -1
local WAVE_STEP = 32                    -- points of the wave between two ticks

local function heuristicGrid(p, obstacles, bounds, goal, halfWidth)
    local tick = p.tick
    local c, minX, minZ, goalX, goalZ = p.cell, bounds.minX, bounds.minZ, goal.x, goal.z
    local nx = ceil((bounds.maxX - minX) / c) + 1
    local nz = ceil((bounds.maxZ - minZ) / c) + 1
    local limit = halfWidth + p.gap - 0.5
    local D = sqrt(2) * c
    local columns = {}                  -- [i][j + 1]: the distance so far (huge: not reached yet), or BLOCKED
    local function column(i)
        local col = {}
        for j = 1, nz do col[j] = huge end
        columns[i] = col
        return col
    end
    local function isBlocked(i, j)
        return obstacles:distance(minX + i * c, minZ + j * c) < limit
    end
    -- the wave's edge: a binary heap in flat lists (distance, point)
    local F, I, J, n = {}, {}, {}, 0
    local function push(f, i, j)
        n = n + 1
        local a = n
        while a > 1 do
            local b = floor(a / 2)
            if F[b] <= f then break end
            F[a], I[a], J[a] = F[b], I[b], J[b]
            a = b
        end
        F[a], I[a], J[a] = f, i, j
    end
    local function pop()
        local f0, i0, j0 = F[1], I[1], J[1]
        local f, i, j = F[n], I[n], J[n]
        F[n], I[n], J[n] = nil, nil, nil
        n = n - 1
        if n > 0 then
            local a = 1
            while true do
                local b = 2 * a
                if b > n then break end
                if b < n and F[b + 1] < F[b] then b = b + 1 end
                if F[b] >= f then break end
                F[a], I[a], J[a] = F[b], I[b], J[b]
                a = b
            end
            F[a], I[a], J[a] = f, i, j
        end
        return f0, i0, j0
    end
    local function spread()
        local f, i0, j0 = pop()
        if f > columns[i0][j0 + 1] then return end
        for i = max(0, i0 - 1), min(nx - 1, i0 + 1) do
            local col = columns[i] or column(i)
            for j = max(0, j0 - 1), min(nz - 1, j0 + 1) do
                local d = col[j + 1]
                local nd = f + ((i ~= i0 and j ~= j0) and D or c)
                if nd < d then                  -- (the point itself: never; a blocked one neither)
                    if d == huge and isBlocked(i, j) then
                        col[j + 1] = BLOCKED
                    else
                        col[j + 1] = nd
                        push(nd, i, j)
                    end
                end
            end
        end
    end
    local gi = clamp(floor((goalX - minX) / c + 0.5), 0, nx - 1)
    local gj = clamp(floor((goalZ - minZ) / c + 0.5), 0, nz - 1)
    column(gi)[gj + 1] = 0
    push(0, gi, gj)
    return function(x, z)
        local e = sqrt((x - goalX) ^ 2 + (z - goalZ) ^ 2)
        local i = floor((x - minX) / c + 0.5)
        local j = floor((z - minZ) / c + 0.5) + 1
        if i < 0 or j < 1 or i >= nx or j > nz then return e end
        local col = columns[i] or column(i)
        if col[j] == huge and isBlocked(i, j - 1) then col[j] = BLOCKED end
        local count = 0
        while n > 0 and F[1] < col[j] do
            spread()
            count = count + 1
            if count == WAVE_STEP then
                tick(count * UNITS.wave)
                count = 0
            end
        end
        if count > 0 then tick(count * UNITS.wave) end
        local d = col[j]
        return d ~= BLOCKED and d < huge and max(e, d) or e
    end
end

---------------------------------------------------------------------------------------------------------------------
-- pieces of the way
--   { reverse, controls = { {k, ds, n}, ... } }  the tractor (chopper: its front axle) on these curvatures, n times
--                                                 ds m each
--   { reverse = true, trailerCurvature, length }  the rig backwards: its trailer on an arc, steered by the
--                                                 articulation as the driver does it
--   { reverse = true, trailerPath }                the rig backwards: its trailer along a course section, steered
--                                                 as drive.Driver does it (articulation, its feedback, its gains)
-- A state is the vehicle's pose: { x, z, yaw, articulation, axleAngle (the forced steering's) }.

--- the plan's vehicle, steering set at once (no lag: planning); put from state to state (place)
local function makeVehicle(kind, t)
    local pose = { x = 0, z = 0, yaw = 0 }
    local v = kind == "chopper" and Vehicles.chopper(pose, t.chopper)
            or Vehicles.rig(pose, { trailer = t.trailer, tractor = t.tractor })
    v.steeringRate, v.acceleration, v.deceleration, v.maxReverseSpeed = 1e9, 1e9, 1e9, 1e9
    v.maxSteering = math.pi / 2 - 0.01
    return v
end

--- d m on curvature k, in substeps: one entry of a piece's controls
local function arc(p, k, d)
    local n = max(1, floor(d / p.substep + 0.5))
    return { k, d / n, n }
end

local function arcPiece(p, reverse, k, length)
    return { reverse = reverse, controls = { arc(p, k, length) } }
end

local function substepsOf(controls)
    local n = 0
    for _, c in ipairs(controls) do n = n + c[3] end
    return n
end

--- forwards the tractor's way does not depend on the trailer: does it keep its gap, driven on controls from state s
--- (the same steps and checks as in drive)
local function tractorClear(p, s, controls, obstacles)
    local v, cmd, tick = p.vehicle, p.command, p.tick
    v:place(s)
    local travelled, nextCheck = 0, p.checkEvery
    local left = #controls
    for _, c in ipairs(controls) do
        left = left - 1
        local k, d, n = c[1], c[2], c[3]
        v.steering = atan(v.wheelbase * k)
        cmd.curvature, cmd.speed = k, d
        for i = 1, n do
            v:move(1, cmd)
            travelled = travelled + d
            if travelled >= nextCheck - 1e-9 or (left == 0 and i == n) then
                nextCheck = travelled + p.checkEvery
                v:outline(p.outline)
                local clear = obstacles:outlineClear(p.tractorBox, p.gap, tick)
                tick(UNITS.alone)
                if not clear then return false end
            end
        end
    end
    return true
end

--- drives a piece from state s. nil if it hits something or the trailer folds too far; else the new state and, if
--- wanted ("way" or "trailer"), the points of the way (forwards the tractor's, backwards with a trailer the
--- trailer's), the tractor's points and ("trailer", rig) the trailer's points
local function drive(p, kind, s, piece, obstacles, want)
    local v, cmd, tick = p.vehicle, p.command, p.tick
    local isRig, reverse = kind == "rig", piece.reverse
    local boxes = p.outline
    if isRig and not reverse then
        if not tractorClear(p, s, piece.controls, obstacles) then return nil end
        boxes = p.trailerBoxes          -- (the others have been looked at)
    end
    v:place(s)
    local h, L = v.hitchOffset, v.drawbarLength
    local trailerWay = reverse and isRig
    local D = Driver.DEFAULTS
    -- the forced steering fades with speed: as fast as the driver will drive it
    v.assumedSpeed = (reverse and D.reverseSpeed or D.speed) * 3.6
    local pts, tractor, trailer
    if want then
        tractor = { { x = v.x, z = v.z } }
        pts = trailerWay and { { x = v.tx, z = v.tz } } or tractor
        trailer = want == "trailer" and isRig and { { x = v.tx, z = v.tz } } or nil
    end
    local controls, sec, hint = piece.controls, piece.trailerPath, 1
    local n = controls and substepsOf(controls)
            or sec and ceil(2 * sec.length / p.substep) + 40
            or max(1, floor(piece.length / p.substep + 0.5))
    local travelled, nextCheck = 0, p.checkEvery
    local gap, maxArticulation, wheelbase = p.gap, p.maxArticulation, v.wheelbase
    local lock = 1 / v.minTurningRadius
    local aimMax = Driver.aimLimit(v)     -- (backwards along a way: as the driver aims)
    local unit, counted = UNITS.substep + (sec and UNITS.follow or 0), 0
    local entry, left = 0, 0
    local k, d
    for i = 1, n do
        if controls then
            if left == 0 then
                entry = entry + 1
                local c = controls[entry]
                k, d, left = c[1], c[2], c[3]
            end
            left = left - 1
        elseif sec then
            local q = Course.project(sec, v.tx, v.tz, hint)
            hint = q.index
            if q.s >= sec.length - 1e-3 then break end
            d = min(p.substep, sec.length - q.s)
            local c = Course.curvatureAt(sec, q.s + max(0.5, D.reverseSpeed * D.preview))
                    - D.trailerGainLateral * q.lateral
                    - D.trailerGainHeading * sin(normalise(v.trailerYaw + math.pi - q.yaw))
            local aim = clamp(-Driver.steadyArticulation(c, L, h), -aimMax, aimMax)
            local theta = v:articulation()
            k = (D.gainArticulation * (theta - aim) + sin(theta) / L) / (1 + h * cos(theta) / L)
            k = clamp(k, -lock, lock)
        else
            d = piece.length / n
            -- the trailer backs on its arc: the articulation that holds it there, steered to by the tractor
            local aim = -Driver.steadyArticulation(piece.trailerCurvature, L, h)
            local theta = v:articulation()
            k = (p.gainArticulation * (theta - aim) + sin(theta) / L) / (1 + h * cos(theta) / L)
            k = clamp(k, -lock, lock)
        end
        v.steering = atan(wheelbase * k)
        cmd.curvature, cmd.speed = k, reverse and -d or d
        v:step(1, cmd)
        if isRig and abs(v:articulation()) > maxArticulation then
            tick((i - counted) * unit)
            return nil
        end
        travelled = travelled + d
        if travelled >= nextCheck - 1e-9 or i == n then
            nextCheck = travelled + p.checkEvery
            v:outline(p.outline)
            local clear = obstacles:outlineClear(boxes, gap, tick)
            tick((i - counted) * unit + UNITS.outline)
            counted = i
            if not clear then return nil end
        end
        if want then
            tractor[#tractor + 1] = { x = v.x, z = v.z }
            if trailerWay then pts[#pts + 1] = { x = v.tx, z = v.tz } end
            if trailer then trailer[#trailer + 1] = { x = v.tx, z = v.tz } end
        end
    end
    if sec then
        local clear = obstacles:outlineClear(v:outline(p.outline), gap, tick)
        tick(UNITS.outline)
        if not clear then return nil end
    end
    return { x = v.x, z = v.z, yaw = v.yaw, articulation = isRig and v:articulation() or 0, axleAngle = v.axleAngle },
            pts, tractor, trailer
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

--- each segment of a Dubins word: its curvature's sign in our frame (there "left" turns counter-clockwise, to the right
--- in ours)
local SIGNS = {}
for _, word in ipairs({ "LSL", "LSR", "RSL", "RSR", "RLR", "LRL" }) do
    SIGNS[word] = {}
    for i = 1, 3 do SIGNS[word][i] = ({ L = -1, R = 1, S = 0 })[word:sub(i, i)] end
end

local dubinsFrom, dubinsTo = {}, {}         -- (dubinsControls' own, filled anew by each call)

--- the shortest forwards way (Dubins, radius R) from state s to the pose at x, z facing yaw, as a piece's controls.
--- Dubins' frame: x, y = z, heading counter-clockwise from +x
local function dubinsControls(p, R, s, x, z, yaw)
    local a, b = dubinsFrom, dubinsTo
    a.x, a.y, a.t = s.x, s.z, math.pi / 2 - s.yaw
    b.x, b.y, b.t = x, z, math.pi / 2 - yaw
    local p1, p2, p3, word = Dubins.shortest(a, b, R)
    if p1 == nil then return nil end
    -- segment by segment, so that each bend is driven exactly as long as it is
    local controls, signs = {}, SIGNS[word]
    for i = 1, 3 do
        local length = (i == 1 and p1 or i == 2 and p2 or p3) * R
        if length > 1e-6 then
            local n = max(1, ceil(length / p.substep - 1e-9))
            controls[#controls + 1] = { signs[i] / R, length / n, n }
        end
    end
    return controls
end

--- the points of a way driven on controls from pose `from` (its yaw: the direction of travel)
local function integrate(from, controls)
    local x, z, yaw = from.x, from.z, from.yaw
    local pts = { { x = x, z = z } }
    for _, c in ipairs(controls) do
        local turn, ds = c[1] * c[2], c[2]
        for _ = 1, c[3] do
            local mid = yaw + turn / 2
            x, z, yaw = x + sin(mid) * ds, z + cos(mid) * ds, yaw + turn
            pts[#pts + 1] = { x = x, z = z }
        end
    end
    return pts
end

--- what a way's reference point keeps at least to the obstacles: half the vehicle's width and the gap (less a little,
--- the grid is approximate)
local function roughNeed(p, kind)
    return (kind == "chopper" and 1.65 or 1.5) + p.gap - 0.3
end

--- a quick test before a way is driven: its reference point keeps roughNeed to the obstacles every metre. Only a way
--- that passes it can hold.
local function roughlyClear(p, kind, obstacles, pts)
    local need = roughNeed(p, kind)
    local clear = true
    for i = 1, #pts, 4 do
        if obstacles:distance(pts[i].x, pts[i].z) < need then clear = false break end
    end
    p.tick(#pts * UNITS.point)
    return clear
end

--- the same for a way given as controls from pose x, z, yaw (its direction of travel): no points made
local function controlsRoughlyClear(p, kind, obstacles, x, z, yaw, controls)
    local need = roughNeed(p, kind)
    local clear, i, counted = obstacles:distance(x, z) >= need, 0, 0
    for _, c in ipairs(controls) do
        if not clear then break end
        local turn, ds = c[1] * c[2], c[2]
        local half = turn / 2
        for _ = 1, c[3] do
            local mid = yaw + half
            x, z, yaw = x + sin(mid) * ds, z + cos(mid) * ds, yaw + turn
            i = i + 1
            if i % 4 == 0 and obstacles:distance(x, z) < need then clear = false break end
            if i - counted == 32 then
                p.tick(32 * UNITS.point)
                counted = i
            end
        end
    end
    p.tick(UNITS.dubins + (i - counted) * UNITS.point)
    return clear
end

local NO_LEAD_IN = { 0 }

--- forwards from state s onto pose q. Onto the goal (isGoal) the rig comes in straight for the last leadIn m, so
--- that its trailer stands straight behind it: the shortest lead-in that does it. Nil if each way hits something.
--- Else the piece, the state it ends in and (want: as drive) the points and the tractor's points.
local function approach(p, kind, s, q, obstacles, isGoal, want)
    local leadIns = isGoal and p.leadIns or NO_LEAD_IN
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    local fx, fz = sin(q.yaw), cos(q.yaw)
    for _, d in ipairs(leadIns) do
        local controls = dubinsControls(p, R, s, q.x - fx * d, q.z - fz * d, q.yaw)
        if controls then
            if d > 0 then controls[#controls + 1] = arc(p, 0, d) end
            if controlsRoughlyClear(p, kind, obstacles, s.x, s.z, s.yaw, controls) then
                local piece = { reverse = false, controls = controls }
                local e, pts, tractor = drive(p, kind, s, piece, obstacles, want)
                if e and (not isGoal or abs(e.articulation) <= p.goalArticulation) then
                    return piece, e, pts, tractor
                end
            end
        end
    end
    return nil
end

local function onGoal(p, e, q)
    return sqrt((e.x - q.x) ^ 2 + (e.z - q.z) ^ 2) <= p.goalPosition
            and abs(normalise(e.yaw - q.yaw)) <= p.goalYaw and abs(e.articulation) <= p.goalArticulation
end

local function lengthOf(controls)
    local length = 0
    for _, c in ipairs(controls) do
        for _ = 1, c[3] do length = length + c[2] end
    end
    return length
end

--- a backwards way no longer than reverseStretch times the straight line from a to x, z and turning at most
--- reverseTurn: reversing only as far as needed (a long loop backwards is not what a driver does: he drives forwards
--- and backs in a short way, round one bend at most)
local function shortEnough(p, controls, a, x, z)
    local turn = 0
    for _, c in ipairs(controls) do
        local t = abs(c[1] * c[2])
        for _ = 1, c[3] do turn = turn + t end
    end
    return turn <= p.reverseTurn
            and lengthOf(controls) <= p.reverseStretch * sqrt((a.x - x) ^ 2 + (a.z - z) ^ 2) + 1e-6
end

--- the course section of points driven backwards
local function backwardsSection(p, pts)
    return Course.new({ { reverse = true, points = pts } },
            { yieldEvery = 200, yield = function(steps) p.tick(steps * UNITS.point) end }).sections[1]
end

--- backwards from state s onto the goal pose q (reverse parking). The rig: its trailer on the shortest way of
--- trailerRadius to where it stands behind the tractor on the goal, the last lead-in m straight, steered as the
--- driver does it. The chopper: its front axle on the shortest way of its radius. Only short ways (shortEnough).
--- The shortest lead-in that ends on the goal: the piece and the state it ends in; nil if none does or each hits
--- something.
local function approachBackwards(p, kind, s, q, obstacles)
    local fx, fz = sin(q.yaw), cos(q.yaw)
    -- what drives there (the rig: its trailer), facing its direction of travel (heading turned round), and where to
    local from, to = { x = s.x, z = s.z, yaw = s.yaw + math.pi }, q
    local R = kind == "chopper" and p.chopperRadius or p.trailerRadius
    if kind ~= "chopper" then
        local v = p.vehicle
        v:place(s)
        local back = v.hitchOffset + v.drawbarLength
        from = { x = v.tx, z = v.tz, yaw = v.trailerYaw + math.pi }
        to = { x = q.x - fx * back, z = q.z - fz * back }
    end
    for _, d in ipairs(p.reverseLeadIns) do
        -- the lead-in starts d m ahead of where it ends
        local x, z = to.x + fx * d, to.z + fz * d
        local controls = dubinsControls(p, R, from, x, z, q.yaw + math.pi)
        p.tick(UNITS.dubins)
        local piece
        if controls and shortEnough(p, controls, from, x, z) then
            if kind == "chopper" then
                controls[#controls + 1] = arc(p, 0, d)
                if controlsRoughlyClear(p, kind, obstacles, from.x, from.z, from.yaw, controls) then
                    -- backwards the vehicle's curvature is the other way round to the one of its way
                    for _, c in ipairs(controls) do c[1] = -c[1] end
                    piece = { reverse = true, controls = controls }
                end
            else
                -- the trailer's way: the Dubins way, then straight onto where it stands
                local pts = integrate(from, controls)
                pts[#pts + 1] = { x = to.x, z = to.z }
                if roughlyClear(p, kind, obstacles, pts) then
                    piece = { reverse = true, trailerPath = backwardsSection(p, pts) }
                end
            end
        end
        if piece then
            local e = drive(p, kind, s, piece, obstacles)
            if e and onGoal(p, e, q) then
                return piece, e
            end
        end
    end
    return nil
end

--- where a driver stops to back onto the goal q, as a driver does it (forwards past, then a short way back): the
--- vehicle driven forwards out of the goal, straight on for one of backInStraights m, a quarter turn of its radius
--- either way, straight on backInSettle m (the trailer straightens), or straight on only. Each way out that keeps
--- the gap, driven back (the rig: its trailer along the way the trailer came out, as the driver backs it; the
--- chopper: on the same bends) and still ending on the goal: { pose, piece (the way back in), length }, the shortest
--- first.
local function backInPoses(p, kind, q, obstacles)
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    local outs = {}
    for _, a in ipairs(p.backInStraights) do
        for _, side in ipairs({ 1, -1 }) do
            local bend = math.pi / 2 * R
            local n = ceil(bend / p.substep)
            outs[#outs + 1] = { arc(p, 0, a), { side / R, bend / n, n }, arc(p, 0, p.backInSettle) }
        end
        outs[#outs + 1] = { arc(p, 0, a + p.backInSettle) }
    end
    local poses = {}
    local from = { x = q.x, z = q.z, yaw = q.yaw, articulation = 0 }
    for _, c in ipairs(outs) do
        local e, _, _, trailer = drive(p, kind, from, { reverse = false, controls = c }, obstacles, "trailer")
        if e then
            local piece
            if kind == "chopper" then
                -- backwards on the same bends it retraces its way
                local back = {}
                for i = #c, 1, -1 do back[#back + 1] = c[i] end
                piece = { reverse = true, controls = back }
            else
                local pts = {}
                for i = #trailer, 1, -1 do pts[#pts + 1] = trailer[i] end
                piece = { reverse = true, trailerPath = backwardsSection(p, pts) }
            end
            -- it gets there with the trailer straight (approach): from there back in
            local pose = { x = e.x, z = e.z, yaw = e.yaw, articulation = 0 }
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

--- what each search for a way to a goal needs, however it searches: the estimate, where it can back in
local function prepareLeg(p, kind, goal, obstacles, bounds, isWaypoint)
    local tick = p.tick
    local h = heuristicGrid(p, obstacles, bounds, goal, kind == "chopper" and 1.65 or 1.5)
    local backIn = not isWaypoint and backInPoses(p, kind, goal, obstacles) or {}
    -- onto a goal pose at least the shortest way of the vehicle's radius (no obstacles) to where its shortest
    -- lead-in starts and the lead-in, or to where it backs in and backing in: it tells the search which headings
    -- lead there, and that it comes in straight
    local R = kind == "chopper" and p.chopperRadius or p.rigRadius
    local ends = {}
    if not isWaypoint then
        local d = p.leadIns[1]
        table.insert(ends, { x = goal.x - sin(goal.yaw) * d, y = goal.z - cos(goal.yaw) * d,
                             t = math.pi / 2 - goal.yaw, cost = d })
        for _, b in ipairs(backIn) do
            table.insert(ends, { x = b.pose.x, y = b.pose.z, t = math.pi / 2 - b.pose.yaw, cost = b.cost })
        end
    end
    local from = {}
    local function estimate(s)
        local e = h(s.x, s.z)
        local way, solved = huge, 0
        from.x, from.y, from.t = s.x, s.z, math.pi / 2 - s.yaw
        for i = 1, #ends do
            if way <= e then break end      -- (the estimate is e, whatever the other ends give)
            local q = ends[i]
            -- a Dubins way is no shorter than the straight line: only an end that could be nearer is solved
            if sqrt((q.x - from.x) ^ 2 + (q.y - from.y) ^ 2) + q.cost < way then
                local p1, p2, p3 = Dubins.shortest(from, q, R)
                solved = solved + 1
                if p1 then way = min(way, (p1 + p2 + p3) * R + q.cost) end
            end
        end
        tick(UNITS.node + solved * UNITS.dubins)
        return way < huge and max(e, way) or e
    end
    return { estimate = estimate, backIn = backIn }
end

--- the search; ready: what prepareLeg gave for this goal
local function searchLeg(p, kind, start, goal, obstacles, bounds, isWaypoint, ready)
    local tick = p.tick
    local list = moves(p, kind)
    local estimate, backIn = ready.estimate, ready.backIn
    -- the states searched already: closed[cell x][cell z, heading and articulation in one number]
    local closed = {}
    local yawBin = 2 * math.pi / p.yawBins
    local yawMost = ceil(p.yawBins / 2) + 1             -- (headings from -yawMost to yawMost)
    local artMost = ceil(math.pi / p.articulationBin) + 1
    local yaws, arts = 2 * yawMost + 1, 2 * artMost + 1
    local function key(s)
        local a = kind == "rig" and floor(s.articulation / p.articulationBin + 0.5) or 0
        return floor(s.x / p.cell),
                (floor(s.z / p.cell) * yaws + floor(normalise(s.yaw) / yawBin + 0.5) + yawMost) * arts + a + artMost
    end
    local function isClosed(s)
        local x, k = key(s)
        local column = closed[x]
        return column ~= nil and column[k] == true
    end
    local function close(s)
        local x, k = key(s)
        local column = closed[x]
        if column == nil then
            column = {}
            closed[x] = column
        end
        column[k] = true
    end
    local function reached(s)
        if isWaypoint then
            return sqrt((s.x - goal.x) ^ 2 + (s.z - goal.z) ^ 2) <= p.waypointPosition
        end
        return onGoal(p, s, goal)
    end
    local root = { s = start, g = 0, f = p.weight * estimate(start) }
    local heap = newHeap()
    heap:push(root)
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
        tick(UNITS.node)
        if not isClosed(node.s) then
            close(node.s)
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
                        and not isClosed(s) then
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

--- drives the pieces one after the other: nil if one hits something, misses a waypoint (in order, waypointPosition m)
--- or does not end on the goal with the trailer straight; else the way: { states (after each piece; 0: the start),
--- ways (each piece's points), passed (the waypoint it heads for after each piece) }. known (optional): the way of
--- other pieces whose first `same` are these too (driven again they would give the same), driven: what the piece after
--- them gave when it was driven from there { state, points, the tractor's points }.
local function check(p, kind, start, pieces, waypoints, goal, obstacles, known, same, driven)
    local states, ways, passed = { [0] = start }, {}, { [0] = 1 }
    same = same or 0
    for i = 1, same do states[i], ways[i], passed[i] = known.states[i], known.ways[i], known.passed[i] end
    local w, s = passed[same], states[same]
    for i = same + 1, #pieces do
        local e, pts, tractor
        if driven and i == same + 1 then
            e, pts, tractor = driven[1], driven[2], driven[3]
        else
            e, pts, tractor = drive(p, kind, s, pieces[i], obstacles, "way")
        end
        if e == nil then return nil end
        for _, q in ipairs(tractor) do
            local wp = waypoints[w]
            if wp and (q.x - wp.x) ^ 2 + (q.z - wp.z) ^ 2 <= p.waypointPosition ^ 2 then
                w = w + 1
            end
        end
        p.tick(#tractor * UNITS.point)
        states[i], ways[i], passed[i], s = e, pts, w, e
    end
    if w <= #waypoints or not onGoal(p, s, goal) then return nil end
    return { states = states, ways = ways, passed = passed }
end

--- the search's way snakes (pieces of fixed bends, no straight way to a waypoint): from each state, the farthest
--- later state on the same forwards run reachable on the shortest way of the vehicle's radius takes the place of
--- the pieces in between, if the whole way still holds (check)
local function smooth(p, kind, start, pieces, waypoints, goal, obstacles)
    local way = check(p, kind, start, pieces, waypoints, goal, obstacles)
    if way == nil then return pieces, nil end
    local i = 0
    while i < #pieces - 1 do
        if not pieces[i + 1].reverse then
            local last = i + 1
            while last < #pieces and not pieces[last + 1].reverse do last = last + 1 end
            for j = last, i + 2, -1 do
                local isGoal = j == #pieces
                local piece, e, pts, tractor = approach(p, kind, way.states[i], isGoal and goal or way.states[j],
                        obstacles, isGoal, "way")
                if piece then
                    local trial = {}
                    for a = 1, i do trial[a] = pieces[a] end
                    trial[i + 1] = piece
                    for a = j + 1, #pieces do trial[#trial + 1] = pieces[a] end
                    local held = check(p, kind, start, trial, waypoints, goal, obstacles, way, i, { e, pts, tractor })
                    if held then
                        pieces, way = trial, held
                        break
                    end
                end
            end
        end
        i = i + 1
    end
    return pieces, way.ways
end

--- course sections from the pieces' points (same direction merged)
local function sectionsOf(p, pieces, ways)
    local sections = {}
    for i, piece in ipairs(pieces) do
        local last = sections[#sections]
        if last == nil or last.reverse ~= piece.reverse then
            last = { reverse = piece.reverse, points = { ways[i][1] } }
            table.insert(sections, last)
        end
        local pts, n = last.points, #last.points
        for a = 2, #ways[i] do
            pts[n + a - 1] = ways[i][a]
        end
        p.tick(#ways[i] * UNITS.point)
    end
    return sections
end

--- a way for the request t, or why there is none (see the header). tick(units), optional: called every HAND_ON units of
--- work; it may yield (the plan then runs in a coroutine of the caller's: Planner.start, or a planner around it)
function Planner.plan(t, tick)
    local p = {}
    for k, v in pairs(Planner.DEFAULTS) do p[k] = v end
    for k, v in pairs(t) do if Planner.DEFAULTS[k] ~= nil then p[k] = v end end
    -- (a vehicle without a trailer, a chopper or a tractor with mowers, is planned as a chopper of its sizes: t.chopper)
    local kind = (t.vehicle == nil or t.vehicle == "rig") and "rig" or "chopper"
    local obstacles = Obstacles.new(t.obstacles or {})
    -- the plan's own: how it hands on, the vehicle it drives in thought
    p.tick = counter(tick, obstacles)
    p.vehicle, p.command = makeVehicle(kind, t), {}
    p.outline = p.vehicle:outline()
    p.tractorBox, p.trailerBoxes = { p.outline[1] }, { p.outline[2], p.outline[3] }
    if kind == "rig" then
        local limits = Planner.limits({ tractor = t.tractor, trailer = t.trailer,
                                        articulationMargin = p.articulationMargin }, p.tick)
        for _, k in ipairs({ "maxArticulation", "rigRadius", "trailerRadius", "lockRadius" }) do
            p[k] = p[k] or limits[k]
        end
    end
    -- the area the search may use
    local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
    local function grow(q) minX, maxX = math.min(minX, q.x), math.max(maxX, q.x); minZ, maxZ = math.min(minZ, q.z), math.max(maxZ, q.z) end
    grow(t.start); grow(t.goal)
    for _, w in ipairs(t.waypoints or {}) do grow(w) end
    for _, poly in ipairs(t.obstacles or {}) do for _, q in ipairs(poly) do grow(q) end end
    local bounds = { minX = minX - p.margin, maxX = maxX + p.margin, minZ = minZ - p.margin, maxZ = maxZ + p.margin }

    local start = { x = t.start.x, z = t.start.z, yaw = t.start.yaw or 0, articulation = t.start.articulation or 0 }
    p.vehicle:place(start)
    if not obstacles:outlineClear(p.vehicle:outline(p.outline), 0) then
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
        local ready = prepareLeg(p, kind, leg, obstacles, bounds, leg.waypoint)
        local node, reason, n = searchLeg(first, kind, from, leg, obstacles, bounds, leg.waypoint, ready)
        expansions = expansions + n
        if node == nil and n > first.maxExpansions and p.maxExpansions > first.maxExpansions then
            local hurried = setmetatable({ weight = p.hurryWeight, maxExpansions = p.maxExpansions - n, hurried = true },
                                         { __index = p })
            node, reason, n = searchLeg(hurried, kind, from, leg, obstacles, bounds, leg.waypoint, ready)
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
    local sections = sectionsOf(p, pieces, ways)
    local length = 0
    for _, s in ipairs(sections) do
        for i = 2, #s.points do
            length = length + math.sqrt((s.points[i].x - s.points[i - 1].x) ^ 2 + (s.points[i].z - s.points[i - 1].z) ^ 2)
        end
    end
    return { sections = sections, length = length, expansions = expansions }
end

---------------------------------------------------------------------------------------------------------------------
-- a plan as a job in time slices

local Job = {}
Job.__index = Job

function Planner.start(t, opts)
    return setmetatable({ co = coroutine.create(function() return Planner.plan(t, coroutine.yield) end),
                          clock = opts and opts.clock, done = false, units = 0, lastUnits = 0 }, Job)
end

--- works on it until `units` units or `seconds` s (by its clock) are used up (nil: no limit), at least to the next
--- hand-over -> done
function Job:step(units, seconds)
    self.lastUnits = 0
    if self.done then return true end
    units = units or huge
    local clock = seconds and assert(self.clock, "a budget of time needs a clock (Planner.start)")
    local t0 = clock and clock()
    repeat
        local ok, value = coroutine.resume(self.co)
        if not ok then error(value, 0) end
        if coroutine.status(self.co) == "dead" then
            self.done, self.result, self.co = true, value, nil
            return true
        end
        self.units, self.lastUnits = self.units + value, self.lastUnits + value
    until self.lastUnits >= units or (clock and clock() - t0 >= seconds)
    return false
end

--- nobody needs it any more: nothing more is worked on, what it held is let go
function Job:abandon()
    self.done, self.co = true, nil
end

return Planner
