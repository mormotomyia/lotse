--[[
drive-lab - team.Round (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

An unloader's ways off the field and back to its chopper (features/change_wagons.feature, silo_trips.feature), as a
driver takes them: on a lane round the field on the harvested ground, forwards only, and in one bend out of the gate or
in through it. Everyone drives on the right: with the chopper (the maize on the right) on an inner lane, against it on
the outer one; on the road beyond the gate too. Several lanes, wider and tighter bends are tried, the shortest way
first; a way is taken if the rig, driven along it in thought, keeps `clear` m to the maize, the edge and whatever else
is there.

In thought it drives as drive.Driver steers and sim.Vehicles moves, but on the bends themselves rather than their points,
in longer steps, straight on from check to check (tests/test_round.lua holds it against the two). What keeps it cheap:
a leg (the bends from one pose to the next) is looked at roughly once for all the ways that have it; a way that begins
with the same legs as one driven before goes on from where they part; one with the legs another one failed in is not
driven at all.
In the game it runs in time slices, as plan.Planner's plans (a frame must not wait for it).

q = { edge = { x0, x1, z0, z1 } (the outer edge of what may be driven on), gate = { x, z, yaw (out of the field: one of
  the four directions), width, road (m of straight road beyond it, from there on it is the network's: network.FieldAccess;
  nil: the yard; yard, opens: m of road from it to the yard and to where that opens out, if not as Round.DEFAULTS) },
  standing = { x0, x1, z0, z1 } (the maize; nil: none is left), around = polygons (more
  to keep off), withOnly = true (only the choppers' way round: the next crew comes from the other side), place (which
  place in the yard is its own: 1), with, against (several crews: the lanes round the field, below; nil: one crew alone, any way), others = { { trace, at (s: where on it the other one is
  when this one sets off; < 0: so long before it sets off), drivesOn = true (it does not stay at the end of its trace) } } (who else
  is on a way then: never close to each other) }
Round.off(rig (a model of it; it stays as it is), q + { from = { x, z, yaw } (along one side, the maize on its right),
  ahead = true (it may not turn back before the end of its lane), out = { m, ... } (it leaves the field outward over its
  edge: q.edge is that of the open ground round it, its first pose on the way round it so many m on) }) -> points { x, z } from `from` to the yard, length, s it takes, trace (where
  it is every `checkEvery` s: { x, z, tx, tz }); or nil where there is no such way
Round.back(rig, q + { to = { x, z, yaw } (along one side, the maize on its right), onRoad = { x, z, yaw } (it waits on the road
  before the gate: from there), from = the same (a place on the field
  it sets off from; nil: the yard) }) -> points to `to`, length, s it takes, trace; or nil,
  true: there is one, but the others are in the way
Round.startOff(rig, q, { clock (s; only for a budget of time) }), Round.startBack(the same) -> job
  job:step(units, seconds) -> done     works until either is used up (nil: no limit), stops at the next hand-over
  job.result                           once done: { points, length, seconds, trace }, or { met = true: only the others }
  job:abandon()                        done, without a result
  job.units, job.lastUnits             the units it took so far, and in its last step
  (the request belongs to the job until it is done: do not change it, nor the others' traces, meanwhile)
With gate.road the ways off the field end on the right lane of that road, gate.road m beyond the gate, those back begin beside
that place on the other lane (Round.yard, Round.waits): what comes beyond is the network's (team.Trips).
Where several rounds are cut the lanes by the edge are far out: it may turn off its own lane straight onto the next
side's, and off a lane by the edge straight onto the one it goes to.
A lane inside the field, between two blocks of maize (standing, around), is left at its end and entered at its beginning,
from there on round the field either way: with the chopper, or against it on the outer lanes, whichever is shorter.

Several crews on the field (q.with, q.against: m from the edge, as { 10, 12, 14 }, { 3, 4.5 }): the lanes round it are like a
road, one side for each direction, so that two can always pass each other.
  Along every side a way is exactly on one lane of its direction, from its beginning to its end on the same one, never on
  one of the others'. It is off it only for a short stretch, as long as its bends need, three radii or so: where it joins or
  leaves it, at the gate, at a corner.
  A place beside the maize (from, to): it changes to the lane at once, and leaves it only shortly before the place; near the
  end of its line it goes on to that and onto the next side's lane. Far inside the field it goes squarely across.
  A gate beside such a place, or straight ahead of its line: squarely across the lanes between the two.
One crew on its headland while only a round or two of it are cut (q.oneWay: lanes, m from the edge): no room for two to pass each
other at a corner, so everybody drives round with the chopper, close to the edge: there its corners are wide enough.
  q.within: no lane further in than that (m from the edge): there the crew is at work.
  withOnly: with the chopper, or out of a lane inside the field to a gate in the side that leads to.
  Are only the others in the way, it does not go round half the field to get clear of them (`detour`): nil, true.
]]
local Dubins = require("plan.Dubins")
local Obstacles = require("world.Obstacles")
local Planner = require("plan.Planner")
local Driver = require("drive.Driver")
local Thinking = require("team.Thinking")

local Round = {}
Round.DEFAULTS = {
    yard = 80,                              -- m of road from the gate to where it unloads
    gateWidth = 20, roadLane = 3.5,         -- m; the middle of its lane is so far right of the road's
    with = { 10, 8, 12, 14 },                  -- m from the edge to the middle of its lane, with the chopper ...
    against = { 3, 4.5, 6 },              -- ... and against it
    radii = { 1.25, 1.05 },                 -- times the rig's tightest bend
    straight = { 3, 8, 13 },                -- m beyond the gate from which on it is straight on the road
    turn = { 0, 12, -12 },                  -- m further on along the side where it turns round onto its lane
    turnInside = { 1, 12 },                 -- ... and on its own line, from a place far inside the field, with several crews
    along = { 2, 1.4, 0 },                  -- bends' radii along the gate's side until it is on the lane there (0: not at all)
    air = 0.25,                             -- m more than its bends need to change lanes, with several crews ...
    nearby = 3,                             -- ... and so many radii a way may be without a lane at a corner or the gate
    deep = { 0, 2, 4 },                     -- m deeper into the field than the lane it turns at the gate against the choppers' way:
                                            -- its wagon cuts in less on the gate's post
    late = 0.75,                            -- radii before the next side's lane it may begin to turn onto it: it swings out beyond
    inside = 30,                            -- m from the edge: from there on a lane is one inside the field ...
    mouth = { 22, 14 },                     -- ... and m from the edge where it is left or entered, straight to the gate
    swing = 12,                             -- m from the edge it may come along to a gate close to a corner, to swing out
    clear = 0.3, rough = 0.25,              -- m to keep; so much less when a way is first looked at roughly
    speed = 25 / 3.6, lateralAcceleration = 1,
    step = 0.5, checkEvery = 0.3,           -- m between the points; s between the checks ...
    strides = 3,                            -- ... and so many steps in between in bends
    road = 31,                              -- m of road from the gate until the yard opens out
    straightIn = 18,                        -- m straight into a place in the yard
    bays = 6, pullsOn = 6,                  -- m between the places in the yard; straight on from there before it turns
    apart = 4.6, within = 8,                -- m two on their ways keep from each other (middles), s before and after
    tries = 14,                             -- so many ways are tried to keep clear of the others ...
    detour = 200,                           -- m further than the first one only the others are on: then it rather waits (q.with)
    drives = 40,                            -- ... and so many driven in thought at all
}

local HAND_ON = 25                          -- units after which a search hands on
Round.MOST_AT_ONCE = 100                    -- units it does at most between two hand-overs

-- what the parts of the work take, in units of about a microsecond with LuaJIT, as plan.Planner's (tests/bench_round.lua)
local UNITS = {
    leg = 2,                                -- the shortest bends between two poses
    way = 1,                                -- a way put together
    look = 0.5,                             -- a place on a way held against the obstacles
    stride = 0.7,                           -- a step driven in thought
    outline = 0.8,                          -- the outline against the obstacles, and the others
    point = 0.1,                            -- a point of the way that is taken
}

local sin, cos, tan, atan, atan2, sqrt, abs = math.sin, math.cos, math.tan, math.atan, math.atan2, math.sqrt, math.abs
local pi, min, max, floor, ceil, huge = math.pi, math.min, math.max, math.floor, math.ceil, math.huge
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

--- on the road, `on` m beyond the gate, on the right lane out (or in)
local function onRoad(G, on, inwards)
    local s, c = sin(G.yaw), cos(G.yaw)
    local aside = (inwards and 1 or -1) * Round.DEFAULTS.roadLane
    return { x = G.x + s * on + c * aside, z = G.z + c * on - s * aside, yaw = inwards and G.yaw + pi or G.yaw }
end

--- where an unloader unloads: the end of its way off the field, the place-th beside the first one; where a road of the
--- network begins beyond the gate (gate.road): the end of the straight piece before that
function Round.yard(gate, place)
    if gate.road then return onRoad(gate, gate.road) end
    local p = onRoad(gate, gate.yard or Round.DEFAULTS.yard)
    local aside = Round.DEFAULTS.bays * ((place or 1) - 1)
    p.x, p.z = p.x - cos(gate.yaw) * aside, p.z + sin(gate.yaw) * aside
    return p
end

--- where an empty one that comes by road waits before the gate (gate.road): there its way onto the field begins
function Round.waits(gate) return onRoad(gate, gate.road, true) end

--- m beyond the gate up to which the road is straight
function Round.straightRoad(gate) return gate.road or Round.DEFAULTS.yard - 22 end

--- adds the poses from the road to its place there: aside first, then straight in between those who stand there
local function intoYard(poses, gate, place)
    local p = Round.yard(gate, place)
    if (place or 1) > 1 and not gate.road then
        local back = Round.DEFAULTS.straightIn
        poses[#poses + 1] = onRoad(gate, gate.opens or Round.DEFAULTS.road)
        poses[#poses + 1] = { x = p.x - sin(gate.yaw) * back, z = p.z - cos(gate.yaw) * back, yaw = p.yaw }
    end
    poses[#poses + 1] = p
    return poses
end

--- the poses from its place there back in through the gate: straight on first, clear of who stands beside it or comes in there;
--- in the yard everyone drives round the same way: in behind those who stand there, out in front of them
local function wayIn(gate, place, radius, straight, at)
    at = at or gate.road and Round.waits(gate)
    if at then return { at, onRoad(gate, straight, true) } end
    local D, p = Round.DEFAULTS, Round.yard(gate, place)
    local s, c = sin(gate.yaw), cos(gate.yaw)
    local function at(on, aside, yaw) return { x = gate.x + s * on + c * aside, z = gate.z + c * on - s * aside, yaw = yaw } end
    local poses = { p, { x = p.x + s * D.pullsOn, z = p.z + c * D.pullsOn, yaw = p.yaw } }
    local from, to = -D.roadLane - D.bays * ((place or 1) - 1) + radius + 1, D.roadLane - radius - 1
    local front = D.yard + D.pullsOn
    if (place or 1) > 1 then
        poses[#poses + 1] = at(front + radius + 1, from, gate.yaw + pi / 2)
    end
    if from < to then
        poses[#poses + 1] = at(front + radius + 1, to, gate.yaw + pi / 2)
    end
    poses[#poses + 1] = onRoad(gate, D.yard - 20, true)
    poses[#poses + 1] = onRoad(gate, straight, true)
    return poses
end

--- the others, each with the most it moves from one place of its trace to the next (m; the wagon too)
local function prepared(others, tick)
    local all = {}
    for i, o in ipairs(others or {}) do
        local trace, most = o.trace, 0
        for k = 2, #trace do
            local a, b = trace[k - 1], trace[k]
            most = max(most, (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2, (a.tx - b.tx) ^ 2 + (a.tz - b.tz) ^ 2)
            if k % 64 == 0 then tick(64 * UNITS.point) end
        end
        all[i] = { trace = trace, at = o.at, drivesOn = o.drivesOn, moves = max(0.01, sqrt(most)) }
    end
    return all
end

--- does the rig (x, z; its wagon tx, tz), t s after it set off, come close to one of the others then or a little
--- before or after
local function meets(others, t, x, z, tx, tz)
    local D = Round.DEFAULTS
    local apart, every = D.apart, D.checkEvery
    for i = 1, #others do
        local o = others[i]
        local trace, from, to = o.trace, o.at + t - D.within, o.at + t + D.within
        local n = #trace
        -- (at its end it stays there)
        local k, last = max(1, min(n, floor(from / every) + 1)), min(n, floor(to / every) + 1)
        if o.drivesOn and from / every > n then last = 0 end
        while k <= last do
            local p = trace[k]
            local px, pz, ptx, ptz = p.x, p.z, p.tx, p.tz
            local d2 = min((px - x) ^ 2 + (pz - z) ^ 2, (ptx - x) ^ 2 + (ptz - z) ^ 2,
                    (px - tx) ^ 2 + (pz - tz) ^ 2, (ptx - tx) ^ 2 + (ptz - tz) ^ 2)
            if d2 >= apart * apart then
                -- (far away it takes the other one a while to come close)
                k = k + max(1, floor((sqrt(d2) - apart) / o.moves))
            else
                -- one behind the other the same way is no meeting, as long as the one ahead drives on
                local ax, az, bx, bz = x - tx, z - tz, px - ptx, pz - ptz
                if k == n or ax * bx + az * bz < 0.3 * sqrt((ax * ax + az * az) * (bx * bx + bz * bz)) then return true end
                k = k + 1
            end
        end
    end
    return false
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

---------------------------------------------------------------------------------------------------------------------
-- the ways that are tried: poses, the shortest bends (Dubins) between them its legs. Many ways share their poses and
-- their legs: each is worked out once.

-- the curvature of a Dubins word's three segments, times the bend's radius
local WORDS = { LSL = { 1, 0, 1 }, LSR = { 1, 0, -1 }, RSL = { -1, 0, 1 }, RSR = { -1, 0, -1 }, RLR = { -1, 1, -1 },
                LRL = { 1, -1, 1 } }

--- the one table for a pose with these numbers
local function known(poses, a)
    local byX = poses[a.x]
    if not byX then byX = {}; poses[a.x] = byX end
    local byZ = byX[a.z]
    if not byZ then byZ = {}; byX[a.z] = byZ end
    local p = byZ[a.yaw]
    if not p then
        p = { x = a.z, y = a.x, t = a.yaw, legs = {} }          -- (as plan.Dubins has it)
        byZ[a.yaw] = p
    end
    return p
end

--- the leg from a to b, nil where there is none: { x, z, yaw (its start), length, k1, l1, k2, l2, k3, l3 (its segments:
--- their curvature, > 0 to the left, and length), open (nil: not looked at yet) }
local function legBetween(s, a, b, radius)
    local leg = a.legs[b]
    if leg == nil then
        local l1, l2, l3, word = Dubins.shortest(a, b, radius)
        s.tick(UNITS.leg)
        leg = false
        if l1 then
            local w = WORDS[word]
            leg = { x = a.y, z = a.x, yaw = a.t, length = (l1 + l2 + l3) * radius, k1 = w[1] / radius, l1 = l1 * radius,
                    k2 = w[2] / radius, l2 = l2 * radius, k3 = w[3] / radius, l3 = l3 * radius }
        end
        a.legs[b] = leg
    end
    return leg or nil
end

--- d m on from a pose, on curvature k
local function onArc(x, z, yaw, k, d)
    if k == 0 then return x + sin(yaw) * d, z + cos(yaw) * d, yaw end
    local to = yaw + k * d
    return x + (cos(yaw) - cos(to)) / k, z + (sin(to) - sin(yaw)) / k, to
end

--- a segment of a leg, roughly: do the tractor's middle and the one of its front keep clear, as it would drive exactly
--- on its way. Where they are far from everything the next place to look at is far on.
local function segmentOpen(s, x, z, yaw, k, length)
    local ground, need, front = s.ground, s.need, s.front
    if k == 0 then
        local line = s.line
        line.x, line.z, line.yaw, line.front = x, z, yaw, length + front
        s.tick(UNITS.look)
        return ground:boxesClear(s.lines, need)
    end
    -- (the front moves faster round a bend)
    local slower = 1 / sqrt(1 + (k * front) ^ 2)
    local d = 0
    while true do
        local px, pz, a = onArc(x, z, yaw, k, d)
        local far = min(ground:distanceTo(px, pz), ground:distanceTo(px + sin(a) * front, pz + cos(a) * front))
        s.tick(UNITS.look)
        if far < need then return false end
        if d >= length then return true end
        d = min(length, d + max(1, (far - need) * slower))
    end
end

local function legOpen(s, leg)
    if leg.open == nil then
        local x, z, yaw = leg.x, leg.z, leg.yaw
        leg.open = segmentOpen(s, x, z, yaw, leg.k1, leg.l1)
        if leg.open then
            x, z, yaw = onArc(x, z, yaw, leg.k1, leg.l1)
            leg.open = segmentOpen(s, x, z, yaw, leg.k2, leg.l2)
        end
        if leg.open then
            x, z, yaw = onArc(x, z, yaw, leg.k2, leg.l2)
            leg.open = segmentOpen(s, x, z, yaw, leg.k3, leg.l3)
        end
    end
    return leg.open
end

-- the ways by what they cost: a binary heap
local function before(a, b)
    if a.cost ~= b.cost then return a.cost < b.cost end
    return a.n < b.n
end

local function push(heap, way)
    local i = #heap + 1
    while i > 1 do
        local above = floor(i / 2)
        if not before(way, heap[above]) then break end
        heap[i] = heap[above]
        i = above
    end
    heap[i] = way
end

local function pop(heap)
    local n = #heap
    local top, way = heap[1], heap[n]
    heap[n] = nil
    n = n - 1
    if n < 1 then return top end
    local i = 1
    while true do
        local c = 2 * i
        if c > n then break end
        if c < n and before(heap[c + 1], heap[c]) then c = c + 1 end
        if not before(heap[c], way) then break end
        heap[i] = heap[c]
        i = c
    end
    heap[i] = way
    return top
end

---------------------------------------------------------------------------------------------------------------------
-- driving a way in thought: as drive.Driver steers and sim.Vehicles moves the rig, but along the way's segments
-- themselves (no points), in steps of `stride` s (straight on: from check to check), the trailer in one go a step

local SMOOTH = 1.06         -- m: so far each way drive.Course's points smooth the way's curvature
local SETTLES = 35        -- m: so far on it does not show any more how the trailer stood
-- for the speed a bend counts from EASE m inside it on, and it is driven a little faster than its curvature says (its
-- points are not quite on it): both measured against drive.Driver on 250 ways, its place is then right to 1.5 m
local EASE, FASTER = 1.2, 1.025

local function clamp(v, lo, hi) return max(lo, min(hi, v)) end

--- the way's segments one after the other, in flat lists: S (m from its start), X, Z, YAW (running on: no jumps), K, L;
--- V2: the speed (squared) it may have at most where the segment begins, braked in time for all that comes
local function layOut(s, way)
    local S, X, Z, YAW, K, L, n = {}, {}, {}, {}, {}, {}, 0
    local at, yaw = 0, way.legs[1].yaw
    for _, leg in ipairs(way.legs) do
        local x, z = leg.x, leg.z
        for m = 1, 3 do
            local k, l = leg.k1, leg.l1
            if m == 2 then k, l = leg.k2, leg.l2 elseif m == 3 then k, l = leg.k3, leg.l3 end
            if l > 1e-4 then
                if k == 0 and n > 0 and K[n] == 0 then
                    L[n] = L[n] + l
                else
                    n = n + 1
                    S[n], X[n], Z[n], YAW[n], K[n], L[n] = at, x, z, yaw, k, l
                end
                at = at + l
                x, z, yaw = onArc(x, z, yaw, k, l)
            end
        end
        s.tick(UNITS.way)
    end
    local D, V2, MOST2, braking = Round.DEFAULTS, {}, {}, Driver.DEFAULTS.deceleration
    local v2 = huge
    for m = n, 1, -1 do
        -- (a bend shorter than the smoothing is not driven as tight as it is)
        local tight = abs(K[m]) * min(1, L[m] / (1.5 * SMOOTH))
        MOST2[m] = min(D.speed ^ 2, tight > 1e-6 and FASTER * D.lateralAcceleration / tight or huge)
        v2 = min(MOST2[m], v2 + 2 * braking * L[m])
        V2[m] = v2
    end
    V2[n + 1] = huge
    way.S, way.X, way.Z, way.YAW, way.K, way.L, way.n, way.V2, way.MOST2 = S, X, Z, YAW, K, L, n, V2, MOST2
    way.total = at
end

--- what driving the rig needs of it, worked out once
local function vehicleOf(rig)
    local axles, aim = rig.trailerSpec.axles, Driver.aimLimit(rig)
    local v = { wheelbase = rig.wheelbase, hitch = rig.hitchOffset, pivot = rig.trailerSpec.pivot, axles = axles,
                forced = rig.trailerSpec.steering, steers = rig.steeringRate, speedsUp = rig.acceleration,
                brakes = rig.deceleration, joint = rig.maxArticulation, sumD = 0, sumD2 = 0,
                kMost = 1 / rig.minTurningRadius, lock = atan(rig.wheelbase / rig.minTurningRadius) }
    for _, a in ipairs(axles) do v.sumD, v.sumD2 = v.sumD + a.distance, v.sumD2 + a.distance ^ 2 end
    -- (near its joint's limit it steers no tighter: drive.Driver)
    v.guard, v.kJoint = aim - Driver.DEFAULTS.jointGuard, sin(aim) / (v.pivot + v.hitch * cos(aim))
    return v
end

--- the way's heading at `at`, from segment j on
local function headingAt(way, at, j)
    local S = way.S
    while j < way.n and at > S[j + 1] do j = j + 1 end
    while j > 1 and at < S[j] do j = j - 1 end
    return way.YAW[j] + way.K[j] * (at - S[j])
end

--- where on its way the rig m is: m.along, m.j (the segment) -> how far to the left of it, the way's heading there
local function onItsWay(way, m)
    while true do
        local j = m.j
        local k, yaw, dx, dz = way.K[j], way.YAW[j], m.x - way.X[j], m.z - way.Z[j]
        local lateral, along
        if k == 0 then
            along = dx * sin(yaw) + dz * cos(yaw)
            lateral = dx * cos(yaw) - dz * sin(yaw)
        else
            local side = k > 0 and 1 or -1
            local rx, rz = dx - cos(yaw) / k, dz + sin(yaw) / k
            -- (a bend may go round more than half a circle: from where it was)
            local was = yaw + k * (m.along - way.S[j])
            local turned = atan2(rz * side, -rx * side) - was
            along = (was + turned - 2 * pi * floor(turned / (2 * pi) + 0.5) - yaw) / k
            lateral = 1 / k - side * sqrt(rx * rx + rz * rz)
        end
        m.along = way.S[j] + along
        if j == way.n or along <= way.L[j] then return lateral, yaw + k * along end
        m.j = j + 1
    end
end

--- how the rig m is driven on (drive.Driver) -> the speed, the curvature it steers for, is it straight on its way with
--- nothing to turn for before the next check
local function driven(s, way, m, lateral, wayYaw)
    local D, P, v = Round.DEFAULTS, Driver.DEFAULTS, s.vehicle
    local S, j, along, braking = way.S, m.j, m.along, P.deceleration
    -- (a bend's curvature comes and goes smoothly: from EASE m inside it on it counts)
    local most2 = way.MOST2[j] + 2 * braking * max(0, S[j] + EASE - along)
    if j < way.n then
        local rest = S[j + 1] + EASE - along
        most2 = min(rest < 2 * EASE and D.speed ^ 2 or most2, way.V2[j + 1] + 2 * braking * rest)
    end
    local rest = max(0, way.total - along - P.endTolerance)
    local speed = max(sqrt(min(most2, 2 * braking * rest)), rest > 0.5 and P.creepSpeed or 0)
    local ahead = max(SMOOTH, min(along + max(0.5, speed * P.preview), way.total - SMOOTH))
    local kWay = (headingAt(way, ahead + SMOOTH, j) - headingAt(way, ahead - SMOOTH, j)) / (2 * SMOOTH)
    local off, theta = sin(m.yaw - wayYaw), m.yaw - m.trailerYaw
    local k = kWay - P.gainLateral * lateral - P.gainHeading * off
    if abs(theta) >= v.guard and k * theta > 0 then
        local most = max(v.kJoint, 1.1 * abs(kWay))
        k = clamp(k, -most, most)
    end
    local straight = way.K[j] == 0 and abs(kWay) < 1e-9 and abs(lateral) < 0.05 and abs(off) < 0.02 and abs(theta) < 0.1
            and abs(m.steering) < 0.02 and S[j] + way.L[j] - along > speed * (D.checkEvery + P.preview) + SMOOTH + EASE
    return speed, clamp(k, -v.kMost, v.kMost), straight
end

--- the rig m moves for dt s (sim.Vehicles: the tractor on an arc, its trailer so that its tyres' side slip balances)
local function move(v, m, speed, k, dt)
    local forced, axles, factor = v.forced, v.axles, 1
    if forced.endSpeed ~= forced.startSpeed then
        factor = clamp(1 - (m.speed * 3.6 - forced.startSpeed) / (forced.endSpeed - forced.startSpeed), 0, 1)
    end
    local turns, sideways = forced.rate * dt, 0
    m.axle = m.axle + clamp((m.yaw - m.trailerYaw) * factor - m.axle, -turns, turns)
    for i = 1, #axles do
        local a = axles[i]
        if a.steerScale ~= 0 then sideways = sideways + a.distance * tan(clamp(m.axle * a.steerScale, -a.rotMax, a.rotMax)) end
    end
    m.speed = m.speed + clamp(speed - m.speed, -v.brakes * dt, v.speedsUp * dt)
    m.steering = m.steering + clamp(clamp(atan(v.wheelbase * k), -v.lock, v.lock) - m.steering, -v.steers * dt, v.steers * dt)
    local curve, hitch = tan(m.steering) / v.wheelbase, v.hitch
    local hx, hz = m.x - sin(m.yaw) * hitch, m.z - cos(m.yaw) * hitch
    local x, z, yaw = onArc(m.x, m.z, m.yaw, abs(curve) < 1e-9 and 0 or curve, m.speed * dt)
    m.x, m.z, m.yaw = x, z, yaw
    -- (in one go a step, by its heading halfway)
    local dx, dz = x - sin(yaw) * hitch - hx, z - cos(yaw) * hitch - hz
    local fx, fz = sin(m.trailerYaw), cos(m.trailerYaw)
    local half = ((dx * fz - dz * fx) * v.sumD - (dx * fx + dz * fz) * sideways) / v.sumD2 / 2
    fx, fz = sin(m.trailerYaw + half), cos(m.trailerYaw + half)
    m.trailerYaw = m.trailerYaw + ((dx * fz - dz * fx) * v.sumD - (dx * fx + dz * fz) * sideways) / v.sumD2
end

--- is the rig m, t s on its way, clear of everything; false, true: of all but another one
local function clearHere(s, m, t)
    local v, rig = s.vehicle, s.rig
    local tx = m.x - sin(m.yaw) * v.hitch - sin(m.trailerYaw) * v.pivot
    local tz = m.z - cos(m.yaw) * v.hitch - cos(m.trailerYaw) * v.pivot
    m.tx, m.tz = tx, tz
    s.tick(UNITS.outline)
    if t > 900 or abs(m.yaw - m.trailerYaw) > v.joint then return false end
    rig.x, rig.z, rig.yaw, rig.tx, rig.tz, rig.trailerYaw = m.x, m.z, m.yaw, tx, tz, m.trailerYaw
    if not s.ground:boxesClear(rig:outline(s.outline), Round.DEFAULTS.clear) then return false end
    if meets(s.others, t, m.x, m.z, tx, tz) then return false, true end
    return true
end

local function copy(m)
    return { x = m.x, z = m.z, yaw = m.yaw, speed = m.speed, steering = m.steering, trailerYaw = m.trailerYaw,
             axle = m.axle, along = m.along, j = m.j, checks = m.checks }
end

--- drives the way from `from` on (a state kept on a way that begins alike; nil: from its start), way.trace: where it has
--- been up to there -> true if it is clear all the way, its seconds; or false, true if another one is in the way.
--- way.kept: its states every few checks, way.failedAt: so far it came
local function drive(s, way, from)
    local D, trace, kept = Round.DEFAULTS, way.trace, way.kept
    local every, strides = D.checkEvery, D.strides
    local m = from and copy(from) or { x = way.X[1], z = way.Z[1], yaw = way.YAW[1], trailerYaw = way.YAW[1],
                                       speed = 10 / 3.6, steering = 0, axle = 0, along = 0, j = 1, checks = 0 }
    local arrived = way.total - Driver.DEFAULTS.endTolerance
    while true do
        local t = m.checks * every
        local clear, met = clearHere(s, m, t)
        if not clear then
            way.failedAt = m.along
            return false, met
        end
        if m.checks % 5 == 0 and not (from and m.checks == from.checks) then kept[#kept + 1] = copy(m) end
        m.checks = m.checks + 1
        trace[m.checks] = { x = m.x, z = m.z, tx = m.tx, tz = m.tz }
        -- on to the next check: straight on in one go
        local stride = 0
        while stride < strides do
            local lateral, wayYaw = onItsWay(way, m)
            if m.along >= arrived then return true, t + stride * every / strides end
            local speed, k, straight = driven(s, way, m, lateral, wayYaw)
            local steps = stride == 0 and straight and strides or 1
            move(s.vehicle, m, speed, k, every * steps / strides)
            stride = stride + steps
            s.tick(UNITS.stride)
        end
    end
end

--- the legs that made a way fail: those from SETTLES m before the place (what lies before does not show there any more)
--- to what it looks ahead to from there -> the first one's number, the last one's
local function failedIn(s, way)
    local at, first, last = 0, 1, #way.legs
    for i, leg in ipairs(way.legs) do
        if at <= way.failedAt - SETTLES then first = i end
        at = at + leg.length
        if at >= way.failedAt + s.looksAhead then return first, i end
    end
    return first, last
end

--- does the way have the legs, in their order, in which another one failed (all of them: to its end where they were the
--- other one's end)
local function failsAlike(way, w)
    local first, last = w.failsFrom, w.failsTo
    for i = 0, #way.legs - (last - first + 1) do
        local same = 0
        while same <= last - first and way.legs[i + 1 + same] == w.legs[first + same] do same = same + 1 end
        if same > last - first and (i == 0) == (first == 1) and (last < #w.legs or i + same == #way.legs) then return true end
    end
    return false
end

--- how much of the way is driven already: another one begins with the same legs -> the last state kept there before
--- what comes after them counts (it brakes, and looks ahead), that way; or nil; or false: it would fail as another one did
local function drivenAlready(s, way)
    local best, like
    for _, w in ipairs(s.driven) do
        local same, upTo = 0, 0
        while way.legs[same + 1] and way.legs[same + 1] == w.legs[same + 1] do
            same = same + 1
            upTo = upTo + way.legs[same].length
        end
        upTo = upTo - s.looksAhead
        if w.failedAt and w.failedAt <= upTo or w.failsFrom and failsAlike(way, w) then return false end
        local i = #w.kept
        while i > 0 and w.kept[i].along > upTo do i = i - 1 end
        if i > 0 and (best == nil or w.kept[i].along > best.along) then best, like = w.kept[i], w end
    end
    return best, like
end

--- the points of a way, `step` m apart at most
local function pointsOf(s, way)
    local points, D = {}, Round.DEFAULTS
    local lx, lz = huge, huge
    for _, leg in ipairs(way.legs) do
        local n = max(1, ceil(leg.length / D.step - 1e-9))
        local x2, z2, yaw2 = onArc(leg.x, leg.z, leg.yaw, leg.k1, leg.l1)
        local x3, z3, yaw3 = onArc(x2, z2, yaw2, leg.k2, leg.l2)
        for i = 0, n do
            local d, x, z = leg.length * i / n, nil, nil
            if d < leg.l1 then x, z = onArc(leg.x, leg.z, leg.yaw, leg.k1, d)
            elseif d < leg.l1 + leg.l2 then x, z = onArc(x2, z2, yaw2, leg.k2, d - leg.l1)
            else x, z = onArc(x3, z3, yaw3, leg.k3, d - leg.l1 - leg.l2) end
            if (lx - x) ^ 2 + (lz - z) ^ 2 > 0.01 then
                points[#points + 1] = { x = x, z = z }
                lx, lz = x, z
            end
            if i % 64 == 63 then s.tick(64 * UNITS.point) end
        end
    end
    return points
end

local radiusOf = setmetatable({}, { __mode = "k" })     -- by rig: its tightest bend (worked out once)

--- the search for one way: tries(radius, add(poses)) says which ways there are -> the shortest one that can be driven.
--- A way with a leg that is not even roughly open is none; the rest are driven in thought, the shortest first, as far as
--- they differ from those driven before.
local function searcher(rig, q, tick)
    local D = Round.DEFAULTS
    return function(tries)
        local polygons = walls(q.edge, q.gate)
        local M = q.standing
        if M then polygons[#polygons + 1] = polygon(M.x0, M.x1, M.z0, M.z1) end
        for _, p in ipairs(q.around or {}) do polygons[#polygons + 1] = p end
        local s = { tick = tick, ground = Obstacles.new(polygons), others = prepared(q.others, tick),
                    vehicle = vehicleOf(rig), outline = {}, driven = {},
                    -- (the rig as it is in thought: the model itself stays as it is, another search may use it meanwhile)
                    rig = setmetatable({}, { __index = rig }),
                    -- what comes so many metres on counts for how it drives: it brakes for it, and looks ahead
                    looksAhead = D.speed ^ 2 / 2 / Driver.DEFAULTS.deceleration + 2 * SMOOTH + 5,
                    -- the rough look: so far from its middle, and from the middle of its front so far ahead of it
                    need = rig.tractorWidth / 2 + D.clear - D.rough, front = rig.tractorFront - rig.tractorWidth / 2,
                    line = { rear = 0, width = 0 } }
        s.lines = { s.line }
        local tightest = radiusOf[rig]
        if not tightest then
            tightest = Planner.limits({ tractor = rig.tractor, trailer = rig.trailer }, tick).rigRadius
            radiusOf[rig] = tightest
        end
        local ways, n = {}, 0
        for _, times in ipairs(D.radii) do
            local radius, poses = tightest * times, {}
            tries(radius, function(through)
                local legs, length = {}, 0
                local a = known(poses, through[1])
                for i = 2, #through do
                    local b = known(poses, through[i])
                    local leg = legBetween(s, a, b, radius)
                    if not leg or not legOpen(s, leg) then return end
                    legs[i - 1], length, a = leg, length + leg.length, b
                end
                n = n + 1
                -- (a little longer rather than tighter)
                push(ways, { legs = legs, length = length, cost = length + (times < 1.1 and 10 or 0), n = n })
                s.tick(UNITS.way)
            end)
        end
        local met, anyMet, longest = 0, false, huge
        while ways[1] do
            local way = pop(ways)
            if way.length > longest then break end
            s.tick(UNITS.way)
            local from, like = drivenAlready(s, way)
            if from ~= false then
                if #s.driven >= D.drives then break end
                s.driven[#s.driven + 1] = way
                layOut(s, way)
                way.trace, way.kept = {}, {}
                if from then
                    for i = 1, from.checks do way.trace[i] = like.trace[i] end
                    for i = 1, #like.kept do
                        if like.kept[i].along > from.along then break end
                        way.kept[i] = like.kept[i]
                    end
                end
                local clear, what = drive(s, way, from)
                if clear then return { points = pointsOf(s, way), length = way.length, seconds = what, trace = way.trace } end
                if what then
                    met, anyMet = met + 1, true
                    if q.with then longest = min(longest, way.length + D.detour) end
                    if met >= D.tries then break end
                else
                    way.failsFrom, way.failsTo = failedIn(s, way)
                end
            end
        end
        return { met = anyMet }
    end
end

--- is the place p beside one of the field's sides in its interior (a lane between two blocks of maize, or deep inside a
--- spiral): so far from the edge on its left that its lane is none of those round the field
local function isInside(E, p)
    local side = sideOf(p.yaw)
    local h, c = HEADING[side], cornersOf(E, 0)[side]
    return (c.x - p.x) * cos(h) - (c.z - p.z) * sin(h) > Round.DEFAULTS.inside
end

--- on the line of p, `inset` m from the edge of a side ahead of it or behind it; how far ahead that is
local function onItsLine(E, p, side, inset)
    local c = cornersOf(E, inset)[side]
    local ahead = (c.x - p.x) * sin(p.yaw) + (c.z - p.z) * cos(p.yaw)
    return { x = p.x + sin(p.yaw) * ahead, z = p.z + cos(p.yaw) * ahead, yaw = p.yaw }, ahead
end

---------------------------------------------------------------------------------------------------------------------
-- several crews on the field (q.with): the lanes round it are roads. A way is exactly on one of them along every side; it
-- comes onto it, and leaves it, over as short a stretch as its bends need. So there is a pose where it has come onto a
-- lane and one where it begins to leave it: between the two, and round the corners, the shortest bends are the lane.

--- m along its line before one that crosses it at a right angle until the bend onto that one begins (or ends, the other way
--- round); room: so far on it has to be on that one. Less than the radius: it swings out to the other side first
local function bendTakes(radius, room)
    if room >= radius then return radius + Round.DEFAULTS.air end
    local c = (1 + max(0, room) / radius) / 2
    return radius * (1 + 2 * sqrt(1 - c * c)) + Round.DEFAULTS.air
end

--- m along a lane it takes to change to one `aside` m beside it: a bend and one back (further apart: straight across)
local function shiftTakes(radius, aside)
    aside = min(abs(aside), 2 * radius)
    return sqrt(aside * (4 * radius - aside)) + Round.DEFAULTS.air
end

--- the side a way comes to after this one
local function nextSide(side, against) return against and (side - 2) % 4 + 1 or side % 4 + 1 end

--- one lane round the field, `inset` m from the edge, with the chopper or against it: along[side] (m from corner to corner),
--- at(side, p) -> how far along the side, as one drives, it is level with the place p; pose(side, at)
local function ring(E, inset, against)
    local corner, long, wide = cornersOf(E, inset), E.z1 - E.z0 - 2 * inset, E.x1 - E.x0 - 2 * inset
    local lane = { inset = inset, against = against, along = { long, wide, long, wide } }
    function lane.at(side, p)
        local h, c = HEADING[side], corner[side]
        local d = (p.x - c.x) * sin(h) + (p.z - c.z) * cos(h)
        return against and -d or lane.along[side] + d
    end
    function lane.pose(side, at)
        local h, c = HEADING[side], corner[side]
        local d = against and -at or at - lane.along[side]
        return { x = c.x + sin(h) * d, z = c.z + cos(h) * d, yaw = against and h + pi or h }
    end
    return lane
end

--- turning round between the place p, far inside the field, and the lane against the chopper's way beside the same side:
--- squarely across, so not close to a corner (that would be on the lanes of the side before or after). way: 1 from the
--- place onto the lane, -1 from the lane to the place -> { how far along the lane it is on it, or leaves it, the pose on
--- the place's line where it begins, or ends, to turn }
local function turnsInside(lane, side, p, radius, way)
    local D, all = Round.DEFAULTS, {}
    for _, on in ipairs(D.turnInside) do
        local at, room = lane.at(side, p) - way * on, D.nearby * radius
        if at > room and at < lane.along[side] - room then
            all[#all + 1] = { at = at + way * D.air, turns = { x = p.x + sin(p.yaw) * way * on, z = p.z + cos(p.yaw) * way * on, yaw = p.yaw } }
        end
    end
    return all
end

--- how a way comes onto the lane: { side, at (there it is on it), poses (the last one there) }, from a place on the field
--- (turns: it may turn round to go against the chopper's way at once)
local function ontoFromPlace(E, lane, p, radius, turns)
    local D, all = Round.DEFAULTS, {}
    local side, inside = sideOf(p.yaw), isInside(E, p)
    local function add(s, at, ...)
        local poses = { p, ... }
        poses[#poses + 1] = lane.pose(s, at)
        all[#all + 1] = { side = s, at = at, poses = poses }
    end
    if not lane.against then
        local c = cornersOf(E, lane.inset)[side]
        local aside = (c.x - p.x) * cos(p.yaw) - (c.z - p.z) * sin(p.yaw)
        add(side, lane.at(side, p) + shiftTakes(radius, aside))
    elseif turns and inside then
        for _, w in ipairs(turnsInside(lane, side, p, radius, 1)) do add(side, w.at, w.turns) end
    elseif turns then
        for _, on in ipairs(D.turn) do add(side, lane.at(side, p) - on) end
    end
    -- (near the end of its line, or where that is a lane inside the field: on to its end and onto the next side's lane)
    local ends = side % 4 + 1
    local last, rest = onItsLine(E, p, ends, lane.inset)
    if (inside or rest <= D.nearby * radius and not lane.against) and rest > radius / 2 then
        local level, any = lane.at(ends, p), false
        -- (it swings out beyond the lane: it comes back gently, its crew turns beside it)
        local function on(bend) return level + (bend < radius and max(D.nearby * radius, bendTakes(radius, bend)) or bendTakes(radius, bend)) end
        -- (later than it needs to: the wagon cuts in less on those it leaves behind on that side)
        for _, bend in ipairs({ radius + D.air, D.late * radius }) do
            if rest > bend + 1 then
                any = true
                add(ends, on(bend), { x = last.x - sin(p.yaw) * bend, z = last.z - cos(p.yaw) * bend, yaw = p.yaw })
            end
        end
        if not any then add(ends, on(rest)) end
    end
    return all
end

--- how a way leaves the lane for a place on the field: the same the other way round, its first pose on the lane
local function offToPlace(E, lane, p, radius)
    local D, all = Round.DEFAULTS, {}
    local side, inside = sideOf(p.yaw), isInside(E, p)
    if not lane.against then
        local c = cornersOf(E, lane.inset)[side]
        local aside = (c.x - p.x) * cos(p.yaw) - (c.z - p.z) * sin(p.yaw)
        local at = lane.at(side, p) - shiftTakes(radius, aside)
        all[1] = { side = side, at = at, poses = { lane.pose(side, at), p } }
    elseif inside then
        for _, w in ipairs(turnsInside(lane, side, p, radius, -1)) do
            all[#all + 1] = { side = side, at = w.at, poses = { lane.pose(side, w.at), w.turns, p } }
        end
    else
        -- (past it, then round)
        for _, on in ipairs(D.turn) do
            local at = lane.at(side, p) - on + 10
            all[#all + 1] = { side = side, at = at, poses = { lane.pose(side, at), p } }
        end
    end
    local begins = (side + 2) % 4 + 1
    local first, ahead = onItsLine(E, p, begins, lane.inset)
    local rest = -ahead
    if (inside or rest <= D.nearby * radius and not lane.against) and rest > radius / 2 then
        local at, bend = lane.at(begins, p) - bendTakes(radius, rest), radius + D.air
        local poses = { lane.pose(begins, at) }
        if rest > bend + 1 then
            poses[2] = { x = first.x + sin(p.yaw) * bend, z = first.z + cos(p.yaw) * bend, yaw = p.yaw }
        end
        poses[#poses + 1] = p
        all[#all + 1] = { side = begins, at = at, poses = poses }
    end
    return all
end

--- in through the gate onto the lane; road: the poses up to the last one on the road. Close to a corner: onto the next
--- side's lane
local function ontoFromGate(lane, gate, road, radius)
    local side, p = Round.gateSide(gate), road[#road]
    local level, room = lane.at(side, p), lane.inset + (p.x - gate.x) * sin(gate.yaw) + (p.z - gate.z) * cos(gate.yaw)
    local function onto(s, at)
        local poses = {}
        for i, r in ipairs(road) do poses[i] = r end
        poses[#poses + 1] = lane.pose(s, at)
        return { side = s, at = at, poses = poses }
    end
    local all = { onto(side, level + bendTakes(radius, room)) }
    if lane.along[side] - level <= Round.DEFAULTS.nearby * radius then all[2] = onto(nextSide(side, lane.against), 2 * radius) end
    return all
end

--- off the lane out through the gate, straight on the road from `straight` m beyond it on (< 0: before it); close to a
--- corner: off the lane of the side before
local function offToGate(lane, gate, straight, radius)
    local side, p = Round.gateSide(gate), onRoad(gate, straight)
    local level = lane.at(side, p)
    local at = level - bendTakes(radius, lane.inset + straight)
    local all = { { side = side, at = at, poses = { lane.pose(side, at), p } } }
    if level <= Round.DEFAULTS.nearby * radius then
        local s = nextSide(side, not lane.against)
        at = lane.along[s] - 2 * radius
        all[2] = { side = s, at = at, poses = { lane.pose(s, at), p } }
    end
    return all
end

--- adds the ways along the lane from each of `starts` to each of `goals`, round at most `corners` corners; finish(poses):
--- with what comes after that
local function alongLane(lane, starts, goals, radius, corners, add, finish)
    for _, a in ipairs(starts) do
        for _, b in ipairs(goals) do
            local side = a.side
            for n = 0, corners do
                if side == b.side and (n > 0 or b.at >= a.at) and (n == 0 or a.at <= lane.along[a.side] - radius + 0.01
                        and b.at >= radius - 0.01) then
                    local poses, s = {}, a.side
                    for i, p in ipairs(a.poses) do poses[i] = p end
                    for _ = 1, n do
                        s = nextSide(s, lane.against)
                        poses[#poses + 1] = lane.pose(s, radius)
                    end
                    for _, p in ipairs(b.poses) do poses[#poses + 1] = p end
                    add(finish and finish(poses) or poses)
                end
                side = nextSide(side, lane.against)
            end
        end
    end
end

--- the place p's line and the one of a pose on the road lead into each other, or nearly: no lane between the two. ahead: m
--- from the one to the other along them -> m it takes to change over; nil: too far apart, or too close
local function straightThrough(p, r, ahead, radius)
    local aside = abs((r.x - p.x) * cos(p.yaw) - (r.z - p.z) * sin(p.yaw))
    local takes = shiftTakes(radius, aside)
    if aside <= 2 * radius and takes <= ahead then return takes end
end

--- the place p is beside the gate's side and the gate close by: the poses from the one to the other, squarely across the
--- lanes between them, r being the one on the road (way: 1 off the field, -1 back; the poses as from p on); or nil
local function squareThrough(G, p, r, radius, way)
    if sideOf(p.yaw) ~= Round.gateSide(G) then return nil end
    local s, c, gs, gc, air = sin(p.yaw), cos(p.yaw), sin(G.yaw), cos(G.yaw), Round.DEFAULTS.air
    local on, across = way * ((r.x - p.x) * s + (r.z - p.z) * c), (r.x - p.x) * gs + (r.z - p.z) * gc
    if on > (Round.DEFAULTS.nearby + 1) * radius or across < radius then return nil end
    -- (too close to the gate already, or a little past it: it swings out and back while it crosses)
    if on < radius then
        if radius - on > 2 * radius or radius + shiftTakes(radius, radius - on) > across then return nil end
        return { p, r }
    end
    local poses, bend = { p }, radius + air
    if on > bend + 1 then poses[2] = { x = p.x + s * way * (on - bend), z = p.z + c * way * (on - bend), yaw = p.yaw } end
    if across > bend + 1 then poses[#poses + 1] = { x = r.x - gs * (across - bend), z = r.z - gc * (across - bend), yaw = r.yaw } end
    poses[#poses + 1] = r
    return poses
end

--- the ways off the field, or back to q.to, that keep to the lanes
local function onLanes(q, search)
    local D, E, G = Round.DEFAULTS, q.edge, q.gate
    local from, to = q.from, q.to
    local lanes = {}
    for _, inset in ipairs(q.with) do lanes[#lanes + 1] = ring(E, inset, false) end
    for _, inset in ipairs(q.against or D.against) do lanes[#lanes + 1] = ring(E, inset, true) end
    -- (only the choppers' way round: out of a lane inside the field to the gate in the side it leads to either way, though)
    local function corners(lane) return lane.against and q.withOnly and 0 or 4 end
    local turns = not q.ahead and not q.withOnly
    return search(function(radius, add)
        if from and to then
            for _, lane in ipairs(lanes) do
                alongLane(lane, ontoFromPlace(E, lane, from, radius, turns), offToPlace(E, lane, to, radius), radius, corners(lane), add)
            end
            -- (close before it already)
            if sideOf(from.yaw) == sideOf(to.yaw) then
                local ahead = (to.x - from.x) * sin(from.yaw) + (to.z - from.z) * cos(from.yaw)
                if ahead <= 4 * radius and straightThrough(from, to, ahead, radius) then add({ from, to }) end
            end
            return
        end
        -- (one that waits on the road closer than that to the gate turns in from there)
        local onRoadAt = q.onRoad and (q.onRoad.x - G.x) * sin(G.yaw) + (q.onRoad.z - G.z) * cos(G.yaw)
        local function roadIn(straight)
            if onRoadAt and onRoadAt < straight + 1 then return { q.onRoad } end
            return wayIn(G, q.place, radius, straight, q.onRoad)
        end
        local function yard(poses) return intoYard(poses, G, q.place) end
        for _, lane in ipairs(lanes) do
            local place = from and ontoFromPlace(E, lane, from, radius, turns) or to and offToPlace(E, lane, to, radius)
            for _, deeper in ipairs(lane.against and D.deep or { 0 }) do
                -- (the bend at the gate begins, or ends, where the one onto the lane takes it)
                local straight = radius + D.air - lane.inset - deeper
                if from then
                    alongLane(lane, place, offToGate(lane, G, straight, radius), radius, corners(lane), add, yard)
                else
                    alongLane(lane, ontoFromGate(lane, G, roadIn(straight), radius), place, radius, corners(lane), add)
                end
            end
        end
        for _, straight in ipairs(D.straight) do
            -- (its line leads to the gate, or comes from there: across the lanes)
            local p, r = from or to, onRoad(G, straight, not from)
            local ahead = ((r.x - p.x) * sin(p.yaw) + (r.z - p.z) * cos(p.yaw)) * (from and 1 or -1)
            local poses = squareThrough(G, p, r, radius, from and 1 or -1)
            if cos(p.yaw - r.yaw) > 0.9 and (isInside(E, p) or ahead <= D.nearby * radius + straight) then
                local takes = straightThrough(p, r, ahead, radius)
                if takes then
                    local d = (from and 1 or -1) * (ahead - takes)
                    poses = { p, { x = p.x + sin(p.yaw) * d, z = p.z + cos(p.yaw) * d, yaw = p.yaw } }
                    if ahead - takes < 1 then poses[2] = nil end
                    poses[#poses + 1] = r
                end
            end
            if poses and from then
                add(yard(poses))
            elseif poses then
                local way = roadIn(straight)
                for i = #poses - 1, 1, -1 do way[#way + 1] = poses[i] end
                add(way)
            end
        end
    end)
end

---------------------------------------------------------------------------------------------------------------------
-- one crew alone on the field: any way round it that is short

--- the lanes (m from the edge) for a way with the chopper or against it
local function lanes(q, against)
    if q.oneWay then return against and {} or q.oneWay end
    local all = against and q.against or Round.DEFAULTS[against and "against" or "with"]
    if not q.within then return all end
    local out = {}
    for _, inset in ipairs(all) do if inset <= q.within then out[#out + 1] = inset end end
    return out
end

--- adds the ways from a lane's end (from; nil: in through the gate) to a lane's beginning (to; nil: out through it), round
--- the field either way: with the chopper or against it, on the lanes by the edge. A lane is left and entered straight,
--- with one bend off or from the lane by the edge.
local function eitherWayRound(q, radius, add, from, to)
    local D, E, G = Round.DEFAULTS, q.edge, q.gate
    local gateSide = Round.gateSide(G)
    local first = from and sideOf(from.yaw) % 4 + 1 or gateSide
    local last = to and (sideOf(to.yaw) + 2) % 4 + 1 or gateSide
    local function begin(straight)
        return from and { from } or wayIn(G, q.place, radius, straight, q.onRoad)
    end
    local function finish(poses, straight, inset)
        if to then
            local enters, ahead = onItsLine(E, to, last, inset)
            if ahead < -0.5 then poses[#poses + 1] = enters end
            poses[#poses + 1] = to
        else
            poses[#poses + 1] = onRoad(G, straight)
            intoYard(poses, G, q.place)
        end
        add(poses)
    end
    for _, straight in ipairs(from and to and { 0 } or D.straight) do
        for _, against in ipairs(q.withOnly and { false } or { false, true }) do
            local turn = against and -radius or radius
            for _, inset in ipairs(lanes(q, against)) do
                local corner = cornersOf(E, inset)
                for n = 0, 3 do
                    if (first + (against and -n or n) - last) % 4 == 0 then
                        for _, along in ipairs(from and { 1 } or D.along) do
                            local poses, p = begin(straight), from or G
                            if along > 0 then poses[#poses + 1] = onLane(corner, first, p.x, p.z, along * turn, against) end
                            roundCorners(poses, corner, first, n, radius, against)
                            finish(poses, straight, inset + radius)
                        end
                        -- (the gate close to a corner: the lane between the two left out)
                        if n > 0 and not from then
                            local poses = begin(straight)
                            roundCorners(poses, corner, first, n, radius, against)
                            local p = poses[#poses - n + 1]
                            p.x, p.z = p.x + sin(p.yaw) * radius, p.z + cos(p.yaw) * radius
                            finish(poses, straight, inset + radius)
                        elseif n > 0 and not to then
                            local poses = { from, onLane(corner, first, from.x, from.z, turn, against) }
                            roundCorners(poses, corner, first, n - 1, radius, against)
                            finish(poses, straight)
                            if against then
                                -- (or further in on it: room to swing out through the gate)
                                poses = { from, onLane(corner, first, from.x, from.z, turn, against) }
                                roundCorners(poses, corner, first, n, radius, against)
                                local p, swing = poses[#poses], D.swing - inset
                                p.x, p.z = p.x + cos(p.yaw) * swing, p.z - sin(p.yaw) * swing
                                finish(poses, straight)
                            end
                        end
                    end
                end
            end
        end
        -- (the gate in the side where the lane ends or begins: between the two without a lane there)
        if first == last and not (from and to) then
            for _, mouth in ipairs(D.mouth) do
                local poses = begin(straight)
                if from then
                    local leaves, ahead = onItsLine(E, from, first, mouth)
                    if ahead > 0.5 then poses[2] = leaves end
                end
                finish(poses, straight, mouth)
            end
        end
    end
end

local function off(q, search)
    if q.with then return onLanes(q, search) end
    local D, G = Round.DEFAULTS, q.gate
    local from, first, last = q.from, sideOf(q.from.yaw), Round.gateSide(G)
    local inside = isInside(q.edge, from)
    return search(function(radius, add)
        if inside then eitherWayRound(q, radius, add, from, nil) end
        for _, straight in ipairs(D.straight) do
            for _, inset in ipairs(lanes(q, false)) do
                local corner = cornersOf(q.edge, inset)
                local function way(n, straightOff, out)
                    local poses = { from }
                    -- (outward over the edge, q.out: straight onto the way round the field, so many m on)
                    if out then poses[2] = onLane(corner, first, from.x, from.z, out) end
                    if straightOff and n > 0 then
                        poses[2] = onLane(corner, first % 4 + 1, from.x, from.z, radius)
                        roundCorners(poses, corner, first % 4 + 1, n - 1, radius)
                    else
                        roundCorners(poses, corner, first, n, radius)
                    end
                    poses[#poses + 1] = onRoad(G, straight)
                    intoYard(poses, G, q.place)
                    add(poses)
                end
                for n = 0, 4 do
                    if (first + n - last) % 4 == 0 and q.out then
                        for _, out in ipairs(q.out) do way(n, false, out) end
                        -- (close to the next corner: straight onto the way round it beyond; the gate just ahead: straight to it)
                        if n > 0 then way(n, true) else way(0) end
                    elseif (first + n - last) % 4 == 0 then
                        way(n)
                        if n > 0 then way(n, true) end
                    end
                end
            end
            -- (the gate in the next side: from its lane to it, without the lane there)
            if (first + 1 - last) % 4 == 0 and not q.out then add(intoYard({ from, onRoad(G, straight) }, G, q.place)) end
            for _, inset in ipairs((q.ahead or q.withOnly) and {} or lanes(q, true)) do
                local corner = cornersOf(q.edge, inset)
                for _, on in ipairs(D.turn) do
                    for n = 0, 4 do
                        if (first - n - last) % 4 == 0 then
                            local poses = { from, onLane(corner, first, from.x, from.z, on, true) }
                            roundCorners(poses, corner, first, n, radius, true)
                            poses[#poses + 1] = onRoad(G, straight)
                            intoYard(poses, G, q.place)
                            add(poses)
                        end
                    end
                end
            end
        end
    end)
end

local function back(q, search)
    if q.with then return onLanes(q, search) end
    local D, G = Round.DEFAULTS, q.gate
    local to, last, first = q.to, sideOf(q.to.yaw), Round.gateSide(G)
    local inside = isInside(q.edge, to)
    if q.from then
        -- from a place on the field: on the way it faces, round to the other side
        local from = q.from
        first = sideOf(from.yaw)
        inside = inside or isInside(q.edge, from)
        return search(function(radius, add)
            if inside then eitherWayRound(q, radius, add, from, to) end
            if first == last then
                -- (its place is behind it beside the same side: round, back down, and round again before it)
                local s, c = sin(from.yaw), cos(from.yaw)
                local function beside(p, aside, on)
                    return { x = p.x + c * aside + s * on, z = p.z - s * aside + c * on, yaw = from.yaw + pi }
                end
                if (from.x - to.x) * s + (from.z - to.z) * c > 2 * radius then
                    for _, here in ipairs({ 2, -2 }) do
                        for _, there in ipairs({ 2, -2 }) do
                            add({ from, beside(from, here * radius, 0), beside(to, there * radius, -3), to })
                        end
                    end
                end
            end
            for _, inset in ipairs(lanes(q, false)) do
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
    return search(function(radius, add)
        if inside then eitherWayRound(q, radius, add, nil, to) end
        for _, straight in ipairs(D.straight) do
            for _, inset in ipairs(lanes(q, false)) do
                local corner = cornersOf(q.edge, inset)
                for n = 0, 4 do
                    for _, along in ipairs((first + n - last) % 4 == 0 and (n > 0 and D.along or { 0 }) or {}) do
                        local poses = wayIn(G, q.place, radius, straight, q.onRoad)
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
            for _, inset in ipairs(lanes(q, true)) do
                local corner = cornersOf(q.edge, inset)
                for _, on in ipairs(D.turn) do
                    for n = 0, 4 do
                        for _, along in ipairs((first - n - last) % 4 == 0 and (n > 0 and D.along or { 2 }) or {}) do
                            local poses = wayIn(G, q.place, radius, straight, q.onRoad)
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

---------------------------------------------------------------------------------------------------------------------
-- a search as a job in time slices, as plan.Planner's

local Job = {}
Job.__index = Job

local function start(find, rig, q, opts)
    local job = setmetatable({ clock = opts and opts.clock, done = false, units = 0, lastUnits = 0, budget = huge }, Job)
    local count = 0
    local function tick(units)
        count = count + units
        if count < HAND_ON then return end
        job.units, job.lastUnits, count = job.units + count, job.lastUnits + count, 0
        if job.lastUnits >= job.budget or (job.ends and job.clock() >= job.ends) then coroutine.yield() end
    end
    job.co = coroutine.create(function() return find(q, searcher(rig, q, tick)) end)
    return job
end

--- works on it until `units` units or `seconds` s (by its clock) are used up (nil: no limit), at least to the next
--- hand-over -> done
function Job:step(units, seconds)
    self.lastUnits = 0
    if self.done then return true end
    self.budget = units or huge
    self.ends = seconds and assert(self.clock, "a budget of time needs a clock (Round.startOff)")() + seconds
    local ok, value = coroutine.resume(self.co)
    if not ok then error(value, 0) end
    if coroutine.status(self.co) == "dead" then self.done, self.result, self.co = true, value, nil end
    return self.done
end

--- nobody needs it any more: nothing more is worked on, what it held is let go
function Job:abandon()
    self.done, self.co = true, nil
end

function Round.startOff(rig, q, opts) return start(off, rig, q, opts) end
function Round.startBack(rig, q, opts) return start(back, rig, q, opts) end

--- in one go, or within team.Thinking's share of each frame
local function whole(job)
    repeat
        local done = job:step(Thinking.share())
        Thinking.spend(job.lastUnits)
    until done
    local r = job.result
    if not r.points then return nil, r.met end
    return r.points, r.length, r.seconds, r.trace
end

function Round.off(rig, q) return whole(start(off, rig, q)) end
function Round.back(rig, q) return whole(start(back, rig, q)) end

return Round
