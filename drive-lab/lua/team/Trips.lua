--[[
drive-lab - team.Trips (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The full unloaders of a field by road to the silo and back (features/silo_by_road.feature). One for all crews on the field.

Who decides: up to the straight piece of track outside the gate the crew (team.RowTeam, Alone, Ends, Round); from there on the
network: the route as AutoDrive weighs it, the course the rig can drive (traffic.Fleet's planning), the right of way
(traffic.Junctions). An unloader's way is one for all of it, it grows: off the field, on by road to the silo, back by road
to the gate, on over the field to its crew; so it stops nowhere but at the silo, or where it has to wait.

  out    past the gate: its way goes on to the silo
  silo   it unloads (its crew's state for it: "yard"). Empty, it drives back if it is needed (its crew: isNeeded), or if
         another full one comes: that one needs the place
  back   ("road") its crew looks for a place to join it already (team.Alone), with how long the rest of its way by road takes
         (Trips:secondsToField); once there is one it belongs to that ("coming"). Is there none yet when it comes to the
         gate, it waits on the track, off the road
There is room for one to wait at the gate. Others that no crew has a place for yet rest on the way back, the first one nearest
the field: on recorded tracks only, not on the map's roads, clear of the junctions and of the silo. Nobody gets past anybody
there: the one nearest the field is called first. (Is there no such place on the way, they wait one behind the other at the
gate: the last of them may stand on the road.)

The ways by road are the same each time: worked out once for rigs of the same radius and speed, a little each frame
(team.Thinking). rig.roadSpeed (m/s): as fast as it may drive by road (in the game: what is set in AutoDrive).

The silo's kind sits behind one function (Trips.siloKind): an unloading trigger (it unloads standing at the marker), or a
bunker silo open at both ends (features/bunker_silo.feature, team.Bunker; one closed at an end is refused: team.SiloEnds).
There the marker lies before one of its ends; the next one waits at it while another one is in the silo. Its turn, it
drives on into the silo on a lane of the place to tip next, tips while it drives, drives through and out of the other
end, and joins the road where the way back from the marker has left the silo behind (its way back by road starts there).
The ways into and through the silo, one for each lane, are worked out with the ways by road.

Trips.connect(network, field, at, silo, rig (a model)) -> { g (the network in the field's frame, the track in it), gate (for the
  field), out, back (node ids of the track's ends), silo, exits (network.FieldAccess.exits: where a full one may leave over the
  edge onto the road elsewhere, field.exits; their tracks in g too) }, or nil, why
A full one that has left over the edge (its unit's `exit`, team.Rows:leave) goes by road from there; its way there is worked
out when it sets off (Trips:exitWay), it comes back by the gate.
Trips.new(pool (RowTeam.newPool's), q (what connect gave), { areas, maxCut, prepare })      prepare(k, course section, route,
                                 tick) -> { routeS, wide }: what the traffic needs of a way for rigs like k (Traffic:prepareRoad)
                                 (pool.atSilo: empty unloaders that begin at the silo)
trips:update(dt, fills)          each frame, before the crews decide
trips:parks(k, t)                the work is done: on from the silo to a place to rest, nearest the silo ("parked")
trips:isOff(k)                   it is on its way off the field: its way by road comes yet
trips:isBack(k)                  it is on its way back by road (or waits), the one nearest the field: it may be called
trips:isNext(k)                  no other one without a crew is nearer to the field
trips:place(k)                   where on its way by road it is: the leg (ways.out, .back), m on it; nil: not on one
trips:secondsToField(k)          until it comes to the gate; 0 if it is there or has no way by road ahead
trips:speedOf(k)                 m/s it may drive by road, nil: it is not on the road
trips.log                        one entry a trip: { k, off, silo, empty, sets, there (s: past the gate, at the silo, empty, setting off
                                 back, back at the gate), reckoned (s the way back was to take), rested (on the way) }
trips.why                        there is no way by road: why
Trips.connect(..., bunker)       bunker = { area (the game's inner area, on the map), hitsItself(ray) (team.SiloEnds: does
                                 the game's ray along its middle hit the silo itself) }: a bunker silo at the marker
                                 (q.bunker, q.entry); nil, why: it is closed at an end
Trips.connect(..., bunker, near)  near = { x, z }: where the chopper stands, in the field's frame: the gate is the one nearest
                                 to it (network.FieldAccess.find)
Trips.new(..., { bodies })       bodies(k) -> polygons of everyone but unloader k where they are now (a bunker silo: is its
                                 lane free)
Trips.siloKind(q) -> { kind = "trigger" / "bunker", unloads(trips, k) }
trips:unloads(k)                 it unloads (tips) now
]]
local AD = require("network.ADNetwork")
local Bunker = require("team.Bunker")
local SiloEnds = require("team.SiloEnds")
local Course = require("drive.Course")
local Dubins = require("plan.Dubins")
local Planner = require("plan.Planner")
local FieldAccess = require("network.FieldAccess")
local Fleet = require("traffic.Fleet")
local RouteCourse = require("drive.RouteCourse")
local Round = require("team.Round")
local Rows = require("team.Rows")
local Thinking = require("team.Thinking")

local Trips = {}
Trips.__index = Trips
Trips.DEFAULTS = {
    speed = 40 / 3.6,           -- m/s by road of a rig without a roadSpeed
    follow = 25 / 3.6,          -- m/s of one that works for nobody, off the road
    lateralAcceleration = 1,    -- m/s^2 in bends, as on the field
    acceleration = 1,           -- m/s^2 reckoned with, speeding up and braking
    unit = 2.5,                 -- units of team.Thinking one of traffic.Fleet's is, without a compiler
    distances = 10,             -- so many distances worked out are one
    aheadOfGate = 60,           -- m from the gate to the next corner where the chopper begins with the headland
    pastGate = 1,               -- m beyond the gate its way by road is added
    gap = 6,                    -- m between two that rest one behind the other, and to who unloads
    beforeJunction = 25,        -- m one that rests keeps to the next junction
    rejoin = 25,                -- m at least from where it leaves a bunker silo to where it joins the road (a bend onto it),
    wider = 1.3, detour = 1.4,  -- ... forwards: in bends this much wider than its tightest, at most this
                                -- times the straight line (a shorter one it reaches only backing)
    aroundSilo = 3,             -- m round a bunker silo where the road is not joined
    onPiece = 4,                -- m of the straight piece beyond a place to leave over the edge, past the open ground round the field
}

local sin, cos, sqrt, min, max, abs, huge = math.sin, math.cos, math.sqrt, math.min, math.max, math.abs, math.huge

--- m from the point of a rig that is on its way to its rear end
local function backOf(rig) return rig.hitchOffset + rig.trailerSpec.pivot + rig.trailerRear end

function Trips.connect(network, field, at, silo, rig, bunker, near)
    if bunker then
        local usable, why = SiloEnds.usable(bunker.area, bunker.hitsItself)
        if not usable then return nil, why end
    end
    local g = FieldAccess.inFrame(network, at)
    local q = { silo = silo }
    if bunker then
        q.bunker = Bunker.fromArea(bunker.area, at)
        local n = g.byId[silo]
        local why
        q.entry, why = Bunker.entry(q.bunker, n.x, n.z)
        if not q.entry then return nil, why end
    end
    local access, why = FieldAccess.find(g, { edge = Rows.edge(field), gate = field.gate, near = near, silo = silo, beside = field.beside, radius = RouteCourse.minRadius(rig),
                                              back = backOf(rig), ahead = field.roundsCut == 0 and Trips.DEFAULTS.aheadOfGate or nil })
    if not access then return nil, why end
    g = FieldAccess.join(g, access)
    -- (open ground round the field: a way over it comes onto the straight piece beyond it, Rows:outward)
    local exits = FieldAccess.exits(g, { edge = Rows.edge(field), silo = silo, beside = field.beside, radius = RouteCourse.minRadius(rig), back = backOf(rig),
                                         least = field.openAround and field.openAround + Trips.DEFAULTS.onPiece })
    g = FieldAccess.joinExits(g, exits)
    q.g, q.gate, q.out, q.back, q.access, q.exits = g, access.gate, access.out.first, access.back.last, access, exits
    return q
end

--- the silo's kind: what the rest of Trips asks of it
local KINDS = {
    trigger = { kind = "trigger",
                unloads = function(trips, k)
                    return trips.pool.state[k] == "yard" and trips.trip[k] ~= nil and abs(trips.pool.rigs[k].speed) < 0.01
                end },
    bunker = { kind = "bunker", unloads = function(trips, k) return trips:tipsNow(k) end },
}
function Trips.siloKind(q) return q.bunker and KINDS.bunker or KINDS.trigger end

function Trips.new(pool, q, opts)
    local self = setmetatable({ D = setmetatable({}, { __index = Trips.DEFAULTS }), pool = pool, g = q.g, gate = q.gate, q = q,
                                areas = opts and opts.areas, prepare = opts and opts.prepare, time = 0, trip = {}, team = {}, ways = {}, log = {},
                                kind = Trips.siloKind(q), bodies = opts and opts.bodies }, Trips)
    if q.bunker then
        -- (the places as the first unloader has them: one heap for all)
        self.bunker = Bunker.new(q.bunker, pool.models[1], q.entry)
    end
    self.fleet = Fleet.new(q.g, nil, { areas = self.areas, maxCut = opts and opts.maxCut })
    for k in ipairs(pool.models) do self:adds(k) end
    pool.trips = self
    if next(pool.atSilo) then self:beginAtSilo(pool.atSilo) end
    return self
end

--- unloader k of the pool drives by road too: its ways (the same as those of one like it)
function Trips:adds(k)
    local rig = self.pool.models[k]
    local radius = RouteCourse.minRadius(rig)
    local speed = rig.roadSpeed or self.D.speed
    local key = string.format("%.1f %.1f %.1f %.1f", radius, rig.minTurningRadius, backOf(rig), speed)
    if not self.ways[key] then
        local ways = { speed = speed }
        self.ways[key] = ways
        ways.job = self.pool.thinking:start(function() self:plan(ways, k, rig, radius) end)
    end
    self.ways[k] = self.ways[key]
end

--- these empty ones stand at the silo before they set off, one behind the other on the way there
function Trips:beginAtSilo(who)
    local route = AD.route(self.g, self.q.out, self.q.silo)
    local before = 0
    for _, k in ipairs(who) do
        local points, left = {}, before + 2             -- (back from the silo, so far)
        for i = route and #route.nodes or 0, 1, -1 do
            local n, l = self.g.byId[route.nodes[i] ], points[1]
            local d = l and sqrt((n.x - l.x) ^ 2 + (n.z - l.z) ^ 2) or 0
            local u = d > left and left / d or 1
            table.insert(points, 1, l and { x = l.x + (n.x - l.x) * u, z = l.z + (n.z - l.z) * u } or { x = n.x, z = n.z })
            left = left - d
            if left <= 0 then break end
        end
        local rig = self.pool.models[k]
        before = before + rig.tractorFront + backOf(rig) + self.D.gap
        local list = self.pool.units[k].list
        list[#list + 1] = { reverse = false, points = points }
        self.pool.owner[k]:newWay(k)
        self.trip[k] = { k = k, off = 0, silo = 0 }
    end
end

---------------------------------------------------------------------------------------------------------------------
-- the ways by road

--- s it takes to each point of a section, as the driver drives it: no faster than its bends allow, braked for in time
local function times(sec, D, speed)
    local pts, v2, T = sec.points, {}, { 0 }
    local n = #pts
    local last = 0              -- (it stops at its end)
    for i = n, 1, -1 do
        local most = speed ^ 2
        local k = abs(pts[i].curvature)
        if k > 1e-6 then most = min(most, D.lateralAcceleration / k) end
        last = min(most, last + 2 * D.acceleration * (i < n and pts[i + 1].s - pts[i].s or 0))
        v2[i] = last
        if i % 200 == 0 then Thinking.spend(20) end
    end
    local at = 0
    for i = 2, n do
        local ds = pts[i].s - pts[i - 1].s
        local on = min(v2[i], at + 2 * D.acceleration * ds)
        T[i] = T[i - 1] + 2 * ds / max(0.3, sqrt(at) + sqrt(on))
        at = on
        if i % 200 == 0 then Thinking.spend(20) end
    end
    return T
end

--- m's way by road to a node, for rigs like k: { course (its one section), nodes, routeS (by node: m along it), wide, times }; or
--- nil, why
function Trips:leg(k, m, to, speed)
    local plan = coroutine.create(function() return self.fleet:wayTo(m, to) end)
    -- (it hands on with the units it took; in the end: the route, the corners, how often it was planned again, the course)
    local ok, route, built, _, course
    while true do
        ok, route, built, _, course = coroutine.resume(plan)
        if not ok then error(route, 0) end
        if coroutine.status(plan) == "dead" then break end
        Thinking.spend((route or 0) * self.D.unit)
    end
    if not route then return nil, "there is none" end
    for _, c in ipairs(built.cuts) do
        if Fleet.cannotDrive(c) then return nil, string.format("a corner too tight at node %d (radius %.1f m)", c.node, c.radius) end
    end
    if #course.sections ~= 1 or course.sections[1].reverse then return nil, "some of it has to be driven backwards" end
    local sec = course.sections[1]
    local count, each = 0, self.D.distances
    local known = self.prepare(k, sec, route.nodes, function(n)
        count = count + n
        if count >= 20 * each then Thinking.spend(count / each); count = 0 end
    end)
    return { course = sec, nodes = route.nodes, routeS = known.routeS, wide = known.wide, times = times(sec, self.D, speed) }
end

--- m along a way back where one may rest, the one nearest the field first
function Trips:restsOn(leg, rig)
    local D, out = self.D, {}
    local front, back = rig.tractorFront, backOf(rig)
    local byNode = self.areas and self.areas.byNode or {}
    -- (by node: is the way there somebody's road, or a junction)
    local function isTaken(i)
        return math.floor(self.g.byId[leg.nodes[i] ].flags / 2) % 2 == 1 or byNode[leg.nodes[i] ] ~= nil
    end
    local at = leg.routeS[#leg.routeS] - front - back - D.gap
    while at - back - D.gap > front do
        local free = true
        for i, s in ipairs(leg.routeS) do
            if isTaken(i) and (s > at - back - 3 and s < at + front + D.beforeJunction) then
                -- (before that one, then)
                free, at = false, s - front - D.beforeJunction - 0.1
                break
            end
        end
        if free then
            out[#out + 1] = at
            at = at - front - back - D.gap
        end
        Thinking.spend(#leg.routeS / 10)
    end
    return out
end

--- a leg cut at `cuts` (m, the largest first): parts = { { section (as Rows has them, its course worked out), from (m), nodes,
--- routeS (from its start) }, ... }
local function cutUp(leg, cuts)
    local parts, sec = {}, leg.course
    local first, node = 1, 1
    for c = #cuts, 0, -1 do
        local to = cuts[c] or huge
        local points, from = {}, sec.points[first].s
        for i = first, #sec.points do
            local p = sec.points[i]
            points[#points + 1] = { x = p.x, z = p.z, s = p.s - from, yaw = p.yaw, curvature = p.curvature }
            first = i
            if p.s >= to then break end
            if i % 200 == 0 then Thinking.spend(20) end
        end
        local length = points[#points].s
        local part = { from = from, nodes = {}, routeS = {},
                       section = { reverse = false, points = points, course = { reverse = false, points = points, length = length, goesOn = true } } }
        -- (its first node is the last one of the part before: there the route goes on)
        for i = max(1, node - 1), #leg.nodes do
            if i >= node and leg.routeS[i] > from + length and c > 0 then break end
            part.nodes[#part.nodes + 1], part.routeS[#part.routeS + 1] = leg.nodes[i], leg.routeS[i] - from
            node = i + 1
        end
        parts[#parts + 1] = part
    end
    return parts
end

--- there and back for rigs of one radius
function Trips:plan(ways, k, rig, radius)
    local m = { id = 0, at = self.q.out, radius = radius,
                steerRadius = max(rig.minTurningRadius + 1, self.fleet.p.steerShare * radius) }
    local out, why = self:leg(k, m, self.q.silo, ways.speed)
    if not out then self.why = "to the silo: " .. why; return end
    m.at, m.prev, m.route = self.q.silo, out.nodes[#out.nodes - 1], out.nodes
    local back
    back, why = self:leg(k, m, self.q.back, ways.speed)
    if not back then self.why = "back from the silo: " .. why; return end
    if self.bunker then
        back, why = self:intoTheSilo(ways, k, rig, m, out, back)
        if not back then self.why = why; return end
    end
    back.rests = self:restsOn(back, rig)
    out.parts, back.parts = cutUp(out, {}), cutUp(back, back.rests)
    ways.out, ways.back = out, back
    -- (over the edge elsewhere too: from where it cannot get to the silo nobody leaves, a full one stood there for good)
    for _, exit in ipairs(self.q.exits or {}) do self:exitWay(k, exit) end
end

--- a way by road from node `from` (one put in off the field) to the field, for rigs like k: as the ways back, with places to rest
--- -> leg, or nil, why
function Trips:legFrom(k, from)
    local rig, ways = self.pool.models[k], self.ways[k]
    local radius = RouteCourse.minRadius(rig)
    local m = { id = 0, at = from, radius = radius, steerRadius = max(rig.minTurningRadius + 1, self.fleet.p.steerShare * radius) }
    local leg, why = self:leg(k, m, self.q.back, ways.speed)
    if not leg then return nil, why end
    leg.rests = self:restsOn(leg, rig)
    leg.parts = cutUp(leg, leg.rests)
    return leg
end

--- the parts of a leg from `first` to `last`: their sections, and their route by road (node ids, m along these sections)
local function partsOf(leg, first, last)
    local sections, road, s = {}, { route = {}, routeS = {}, wide = leg.wide }, 0
    for n = first, last do
        local part = leg.parts[n]
        sections[#sections + 1] = part.section
        for i, id in ipairs(part.nodes) do
            if road.route[#road.route] ~= id then
                road.route[#road.route + 1], road.routeS[#road.routeS + 1] = id, s + part.routeS[i]
            end
        end
        s = s + part.section.course.length
    end
    return sections, road
end

--- the parts of `leg` unloader k drives on now, as one that has driven none of it yet (Trips:goesOn) -> first, last
function Trips:partsNow(k, leg)
    return 1, #leg.parts - min(self:nearer(k), #leg.rests)
end

--- what Trips:comesFrom will add to unloader k's way, worked out beforehand and changing nothing (FieldWork:fetch does it a
--- little each frame, so that the frame it sets off in only swaps it in): { lead (its sections onto the road), sections
--- (lead, then those by road), first, last, road, length, at (its list as it was) }, or nil: nothing to work out beforehand
function Trips:coming(k, sections, leg)
    local list, lead = self.pool.units[k].list, {}
    for _, sec in ipairs(sections) do
        local points = {}
        for i, p in ipairs(sec.points) do points[i] = { x = p.x, z = p.z } end
        lead[#lead + 1] = { reverse = sec.reverse == true, points = points }
    end
    local first, last = self:partsNow(k, leg)
    if #lead == 0 or first > last then return nil end
    local byRoad, road = partsOf(leg, first, last)
    local all = {}
    for i, sec in ipairs(lead) do all[i] = sec end
    for _, sec in ipairs(byRoad) do all[#all + 1] = sec end
    return { lead = lead, sections = all, first = first, last = last, road = road, length = #list, at = list[#list] }
end

--- unloader k drives `sections` (onto the road) and then `leg` (Trips:legFrom) to the field, as one that comes back from the
--- silo. ready (optional): Trips:coming's, with way and prepared (RowTeam:newWay): taken if nothing has changed meanwhile
function Trips:comesFrom(k, sections, leg, ready)
    local list = self.pool.units[k].list
    if ready and (#list ~= ready.length or list[#list] ~= ready.at) then ready = nil end
    if ready then
        for _, sec in ipairs(ready.lead) do list[#list + 1] = sec end
    else
        for _, sec in ipairs(sections) do
            local points = {}
            for i, p in ipairs(sec.points) do points[i] = { x = p.x, z = p.z } end
            list[#list + 1] = { reverse = sec.reverse == true, points = points }
        end
    end
    local t = { k = k, off = self.time, sets = self.time }
    self.trip[k] = t
    self.log[#self.log + 1] = t
    self.pool.state[k] = "road"
    self:goesOn(k, leg, t, ready)
end

--- the pose a section of a way ends in (or begins: first)
local function poseOf(sec, first)
    local pts = sec.points
    local p = first and pts[1] or pts[#pts]
    return { x = p.x, z = p.z, yaw = p.yaw }
end

local SLICED = { yield = function(n) Thinking.spend(n / 8) end, yieldEvery = 400 }

--- a bunker silo: where its way back joins the road again, the way back by road from there, and the ways into and through
--- the silo, one for each lane (ways.tip): -> the way back, or nil, why
function Trips:intoTheSilo(ways, k, rig, m, out, back)
    local D, silo, b = self.D, self.q.bunker, self.bunker
    local waits = poseOf(out.course)
    -- (where it leaves the silo, on the middle lane: the end of its lane, beyond the far end)
    local lx, lz = Bunker.at(silo, b.entry, silo.length + backOf(rig) + Bunker.DEFAULTS.clear, 0)
    local leaves = { x = lx, z = lz, yaw = silo.ends[b.entry].yaw }
    local radius = Planner.limits({ tractor = rig.tractor, trailer = rig.trailer }).rigRadius
    --- can it get there forwards, in bends it drives, without a loop
    local function forwards(n, prev)
        local yaw = math.atan2(n.x - prev.x, n.z - prev.z)
        local path = Dubins.solve({ x = leaves.z, y = leaves.x, t = leaves.yaw }, { x = n.z, y = n.x, t = yaw }, radius * D.wider)
        Thinking.spend(2)
        return path ~= nil and Dubins.length(path) <= D.detour * sqrt((n.x - lx) ^ 2 + (n.z - lz) ^ 2)
    end
    -- the first node of the way back that is beyond the silo and beyond the one that waits at the marker, far enough off
    local inSilo = 0
    for i, id in ipairs(back.nodes) do
        local n = self.g.byId[id]
        local along, across = Bunker.place(silo, n.x, n.z)
        if along > -D.aroundSilo and along < silo.length + D.aroundSilo and abs(across) < silo.width / 2 + D.aroundSilo then inSilo = i end
    end
    local at
    for i, id in ipairs(back.nodes) do
        local n = self.g.byId[id]
        if i > inSilo and i > 1 and back.routeS[i] > rig.tractorFront + D.gap + backOf(rig)
                and (n.x - lx) ^ 2 + (n.z - lz) ^ 2 > D.rejoin ^ 2 and forwards(n, self.g.byId[back.nodes[i - 1] ]) then
            at = i
            break
        end
        Thinking.spend(1)
    end
    if not at then return nil, "the way back from the bunker silo never leaves it" end
    local route = {}
    for i = 1, at do route[i] = back.nodes[i] end
    m.at, m.prev, m.route = back.nodes[at], back.nodes[at - 1], route
    local why
    back, why = self:leg(k, m, self.q.back, ways.speed)
    if not back then return nil, "back from the bunker silo: " .. why end
    local onto = poseOf(back.course, true)
    ways.tip = {}
    for lane, offset in ipairs(b.lanes) do
        local course
        course, why = Bunker.course(silo, rig, b.entry, offset, waits, onto)
        if not course then return nil, string.format("lane %d of the bunker silo: %s", lane, why) end
        for _, sec in ipairs(course.sections) do sec.course = Course.new({ sec }, SLICED).sections[1] end
        ways.tip[lane] = course
    end
    return back
end

--- the way by road to the silo from where a full one left over the edge, for rigs like k: the leg, or nil while it is worked
--- out (a little each frame), false if there is none
function Trips:exitWay(k, exit)
    local ways = self.ways[k]
    ways.exits = ways.exits or {}
    local e = ways.exits[exit]
    if e == nil then
        e = { }
        ways.exits[exit] = e
        local rig = self.pool.models[k]
        e.job = self.pool.thinking:start(function()
            local radius = RouteCourse.minRadius(rig)
            local m = { id = 0, at = exit.out.first, radius = radius,
                        steerRadius = max(rig.minTurningRadius + 1, self.fleet.p.steerShare * radius) }
            local leg = self:leg(k, m, self.q.silo, ways.speed)
            if leg then leg.parts = cutUp(leg, {}) end
            e.leg, exit.closed = leg or false, not leg or nil
        end)
    end
    return e.leg
end

---------------------------------------------------------------------------------------------------------------------
-- who is where

--- unloader k's way goes on by road: the parts of the leg from `first` to `last`. ready: Trips:coming's (way, prepared), if
--- it is for these parts
function Trips:add(k, leg, first, last, ready)
    local team, list, t = self.team[k], self.pool.units[k].list, self.trip[k]
    local sections, road = partsOf(leg, first, last)
    list[#list].goesOn = true
    if t.leg ~= leg then t.leg, t.section = leg, #list + 1 - first + 1 end
    for _, sec in ipairs(sections) do list[#list + 1] = sec end
    t.part = last
    -- (no tighter than its wagon allows, even where its course is: drive.Driver)
    self.pool.drivers[k].strictJoint = true
    if ready and ready.first == first and ready.last == last and ready.way then
        team:newWay(k, { road = road, way = ready.way, prepared = ready.prepared })
    else
        team:newWay(k, { road = road })
    end
end

--- m beyond the gate (or another one: G), along the track
function Trips:beyondGate(v, G)
    G = G or self.gate
    return (v.x - G.x) * sin(G.yaw) + (v.z - G.z) * cos(G.yaw)
end

--- does unloader k's way lead off the field to where the road begins (of the gate, or of another one: G)
function Trips:leadsOff(k, G)
    local list, e = self.pool.units[k].list, Round.yard(G or self.gate)
    local p = list[#list].points[#list[#list].points]
    return (p.x - e.x) ^ 2 + (p.z - e.z) ^ 2 < 1
end

--- is a full one on its way to the silo, but k
function Trips:isAwaited(k)
    for n, state in pairs(self.pool.state) do
        if n ~= k and state == "leaving" and self.trip[n] then return true end
    end
    return false
end

--- the others without a place at a crew that are nearer to the field: how many (unowned: only those that work for nobody)
function Trips:nearer(k, unowned)
    local n, own = 0, self.pool.state[k] == "road" and self:secondsToField(k) or huge
    for o, state in pairs(self.pool.state) do
        if o ~= k and state == "road" and not (unowned and self.pool.owner[o]) then
            local s = self:secondsToField(o)
            if s < own or s == own and o < k then n = n + 1 end
        end
    end
    return n
end

--- may the empty one at the silo set off back
function Trips:setsOff(k)
    local owner = self.pool.owner[k]
    return owner and not owner.over and owner:isNeeded(owner.row, owner.cut) and self:nearer(k) <= #self.ways[k].back.rests
            or self:isAwaited(k)
end

--- on the way back: to the gate, or if others wait there to the place to rest behind them
function Trips:goesOn(k, leg, t, ready)
    local first, others = (t.leg == leg and t.part or 0) + 1, self:nearer(k)
    -- (the parts end: at the last place to rest, ..., at the first one, at the gate)
    local last = #leg.parts - min(others, #leg.rests)
    if first > last then return false end
    t.rested = first > 1 or t.rested
    self:add(k, leg, first, last, ready)
    return true
end

function Trips:update(dt, fills)
    local pool = self.pool
    self.time, self.fills = self.time + dt, fills
    for k, rig in ipairs(pool.rigs or {}) do
        local state, owner, t, ways = pool.state[k], pool.owner[k], self.trip[k], self.ways[k]
        if owner then self.team[k] = owner end
        -- (a bunker silo: on its way back, or parked, once it is out of it the next one may go in)
        if self.bunker and t and t.tip and (t.sets or t.parks) then
            local d = pool.drivers[k]
            if t.section and d:sectionIndex() >= t.section or not t.section and d:isFinished() then self.bunker:left(k) end
        end
        if state == "leaving" and not t then
            -- (over the edge elsewhere: from there; its way by road is worked out as it sets off)
            local exit = pool.units[k].exit
            local out = ways.out
            if exit then out = self:exitWay(k, exit) end
            local G = exit and exit.gate or self.gate
            if out and self:beyondGate(rig, G) > self.D.pastGate and self:leadsOff(k, G) then
                self.trip[k] = { k = k, off = self.time, exit = exit }
                self.log[#self.log + 1] = self.trip[k]
                pool.units[k].exit = nil
                owner.free[k] = nil             -- (nobody turning waits for it any more)
                self:add(k, out, 1, 1)
            end
        elseif state == "yard" and t and self.bunker then
            t.silo = t.silo or self.time
            self:tipping(k, t, rig, fills[k], ways)
        elseif state == "yard" and t then
            t.silo = t.silo or self.time
            if fills[k] <= 0 and abs(rig.speed) < 0.01 then
                t.empty = t.empty or self.time
                if owner and owner.over then
                    -- (the work is done: it rests by the silo, also when another one comes after it: that is room for it)
                    if not t.parks then self:parks(k, t) end
                elseif ways.back and self:setsOff(k) then
                    t.sets, t.reckoned = self.time, ways.back.times[#ways.back.times]
                    self:goesOn(k, ways.back, t)
                    pool.state[k] = "road"
                end
            end
        elseif t and t.sets and not t.parks then
            if self:secondsToField(k) < 0.5 then
                t.there = self.time
                pool.drivers[k].strictJoint = false
                self.trip[k] = nil
            elseif t.part < #t.leg.parts and pool.drivers[k]:isFinished() then
                self:goesOn(k, t.leg, t)
            end
        end
        if not owner then pool.speeds[k] = self:speedOf(k) or self.D.follow end
    end
end

--- the work is done: empty, it drives on from the silo to a place to rest on the way back, the first one that comes furthest, so
--- that nobody has to get past anybody; none: it stays where it unloaded ("parked")
function Trips:parks(k, t)
    local back, pool = self.ways[k].back, self.pool
    self.parked = (self.parked or 0) + 1
    t.parks, pool.state[k] = true, "parked"
    if #back.parts < 2 then return end
    -- (those on their way back already rest at the places nearest the field)
    local onWay = 0
    for o, state in pairs(pool.state) do if o ~= k and state == "road" then onWay = onWay + 1 end end
    t.sets, t.reckoned = self.time, 0
    self:add(k, back, 1, max(1, min(#back.parts - 1 - onWay, #pool.models - self.parked + 1)))
end

function Trips:isOff(k) return self.trip[k] == nil end
function Trips:isBack(k) return self.pool.state[k] == "road" and self:nearer(k) == 0 end
function Trips:isNext(k) return self:nearer(k, true) == 0 end

function Trips:place(k)
    local t, d = self.trip[k], self.pool.drivers and self.pool.drivers[k]
    if not t or not t.leg or not d then return nil end
    local n = d:sectionIndex() - t.section + 1
    if n < 1 then return t.leg, 0 end
    -- (it rests)
    if n > t.part and t.part < #t.leg.parts then return t.leg, t.leg.parts[n].from end
    local part = t.leg.parts[n]
    return part and t.leg, part and part.from + (d.projected and d.s or 0)
end

function Trips:secondsToField(k)
    local t = self.trip[k]
    local leg, s = self:place(k)
    if not t or not t.sets or not leg then return 0 end
    local T, pts = leg.times, leg.course.points
    local i = max(1, min(#pts, math.floor(s / 0.5) + 1))
    while i > 1 and pts[i].s > s do i = i - 1 end
    while i < #pts and pts[i + 1].s <= s do i = i + 1 end
    return T[#T] - T[i]
end

function Trips:speedOf(k)
    local t = self.trip[k]
    if t and t.tip and t.tip.first <= self.pool.drivers[k]:sectionIndex() and not (t.sets and self.pool.drivers[k]:sectionIndex() >= t.section) then
        return self:tipSpeed(k, t)
    end
    if not t or not t.leg then return nil end
    local n = self.pool.drivers[k]:sectionIndex() - t.section + 1
    return n >= 1 and n <= t.part and self.ways[k].speed or nil
end

---------------------------------------------------------------------------------------------------------------------
-- a bunker silo

function Trips:unloads(k) return self.kind.unloads(self, k) end

--- m along from the end it came in at, where its wagon's rear is (where it tips)
function Trips:rearAlong(k)
    local rig = self.pool.rigs[k]
    local x, z = rig.tx - sin(rig.trailerYaw) * rig.trailerRear, rig.tz - cos(rig.trailerYaw) * rig.trailerRear
    local along = Bunker.place(self.q.bunker, x, z)
    return self.bunker.entry == "back" and self.q.bunker.length - along or along
end

--- the unloader's way goes on by sections of a way of its own (into the silo and out of it)
function Trips:addOff(k, sections)
    local list = self.pool.units[k].list
    list[#list].goesOn = true
    for _, sec in ipairs(sections) do list[#list + 1] = sec end
    self.pool.drivers[k].strictJoint = false
    self.team[k]:newWay(k)
end

--- at the bunker silo: it waits at the marker for its turn and a lane that is free, drives in on it, tips, and once on its
--- way out of it, its way back by road is added
function Trips:tipping(k, t, rig, fill, ways)
    local b, d = self.bunker, self.pool.drivers[k]
    if not t.tip then
        if not ways.tip or not d:isFinished() or not b:mayEnter(k) then return end
        local bodies = self.bodies and self.bodies(k) or {}
        local i = b:next(function(p) return b:laneFree(p.offset, bodies) end)
        if not i then return end
        b:enter(k)
        local place, course = b.places[i], ways.tip[b.places[i].lane]
        local first = #self.pool.units[k].list + 1
        t.tip = { i = i, place = place, first = first, lane = first + course.lane - 1, out = first + course.out - 1,
                  v = Bunker.speed(place, fill * rig.trailerSpec.load.capacity, rig.trailerSpec.drop.rate) }
        self:addOff(k, course.sections)
    elseif not t.sets and d:sectionIndex() >= t.tip.out then
        if not t.tip.counted then
            b:tipped(t.tip.i)
            t.tip.counted = true
            t.empty = self.time
        end
        local owner = self.pool.owner[k]
        if owner and owner.over then
            -- (the work is done: on its way out of the silo it drives on to a place to rest, as from an unloading trigger)
            if not t.parks then self:parks(k, t) end
        elseif self:goesOn(k, ways.back, t) then
            t.sets, t.reckoned = self.time, ways.back.times[#ways.back.times]
            self.pool.state[k] = "road"
        end
    end
end

--- does it tip now: its wagon's rear over its place (or beyond it with some left), driving fast enough
function Trips:tipsNow(k)
    local t = self.trip[k]
    if not t or not t.tip or t.sets then return false end
    local n = self.pool.drivers[k]:sectionIndex()
    if n ~= t.tip.lane then return false end
    local rig = self.pool.rigs[k]
    return Bunker.tips(t.tip.place, self:rearAlong(k), rig.speed, t.tip.v, self.fills[k], self.q.bunker.length)
end

--- how fast in the silo: at most the tipping speed; on its place so fast that the load spreads over it; it stands at the end
--- of its lane until it is empty
function Trips:tipSpeed(k, t)
    local tip, n, D = t.tip, self.pool.drivers[k]:sectionIndex(), Bunker.DEFAULTS
    local fill = self.fills[k]
    if n == tip.lane then
        local rear = self:rearAlong(k)
        if rear >= tip.place.from - 2 and fill > 0 then
            local rig = self.pool.rigs[k]
            local room = self.q.bunker.length - rear
            return min(tip.v, sqrt(2 * rig.deceleration * max(0, room)))
        end
        return D.tipSpeed
    end
    return D.tipSpeed
end

return Trips
