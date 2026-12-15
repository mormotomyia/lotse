--[[
drive-lab - team.Trips (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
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

Trips.connect(network, field, at, silo, rig (a model)) -> { g (the network in the field's frame, the track in it), gate (for the
  field), out, back (node ids of the track's ends), silo }, or nil, why
Trips.new(pool (RowTeam.newPool's), q (what connect gave), { areas, maxCut, prepare })      prepare(k, course section, route,
                                 tick) -> { routeS, wide }: what the traffic needs of a way for rigs like k (Traffic:prepareRoad)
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
]]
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
    pastGate = 1,               -- m beyond the gate its way by road is added
    gap = 6,                    -- m between two that rest one behind the other, and to who unloads
    beforeJunction = 25,        -- m one that rests keeps to the next junction
}

local sin, cos, sqrt, min, max, abs, huge = math.sin, math.cos, math.sqrt, math.min, math.max, math.abs, math.huge

--- m from the point of a rig that is on its way to its rear end
local function backOf(rig) return rig.hitchOffset + rig.trailerSpec.pivot + rig.trailerRear end

function Trips.connect(network, field, at, silo, rig)
    local g = FieldAccess.inFrame(network, at)
    local access, why = FieldAccess.find(g, { edge = Rows.edge(field), gate = field.gate, silo = silo, radius = RouteCourse.minRadius(rig),
                                              back = backOf(rig) })
    if not access then return nil, why end
    g = FieldAccess.join(g, access)
    return { g = g, gate = access.gate, out = access.out.first, back = access.back.last, silo = silo, access = access }
end

function Trips.new(pool, q, opts)
    local self = setmetatable({ D = setmetatable({}, { __index = Trips.DEFAULTS }), pool = pool, g = q.g, gate = q.gate, q = q,
                                areas = opts and opts.areas, prepare = opts and opts.prepare, time = 0, trip = {}, team = {}, ways = {}, log = {} }, Trips)
    self.fleet = Fleet.new(q.g, nil, { areas = self.areas, maxCut = opts and opts.maxCut })
    for k in ipairs(pool.models) do self:adds(k) end
    pool.trips = self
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
    back.rests = self:restsOn(back, rig)
    out.parts, back.parts = cutUp(out, {}), cutUp(back, back.rests)
    ways.out, ways.back = out, back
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

--- unloader k drives `sections` (onto the road) and then `leg` (Trips:legFrom) to the field, as one that comes back from the silo
function Trips:comesFrom(k, sections, leg)
    local list = self.pool.units[k].list
    for _, sec in ipairs(sections) do
        local points = {}
        for i, p in ipairs(sec.points) do points[i] = { x = p.x, z = p.z } end
        list[#list + 1] = { reverse = sec.reverse == true, points = points }
    end
    local t = { k = k, off = self.time, sets = self.time }
    self.trip[k] = t
    self.log[#self.log + 1] = t
    self.pool.state[k] = "road"
    self:goesOn(k, leg, t)
end

---------------------------------------------------------------------------------------------------------------------
-- who is where

--- unloader k's way goes on by road: the parts of the leg from `first` to `last`
function Trips:add(k, leg, first, last)
    local team, list, t = self.team[k], self.pool.units[k].list, self.trip[k]
    local road, s = { route = {}, routeS = {}, wide = leg.wide }, 0
    list[#list].goesOn = true
    if t.leg ~= leg then t.leg, t.section = leg, #list + 1 - first + 1 end
    for n = first, last do
        local part = leg.parts[n]
        list[#list + 1] = part.section
        for i, id in ipairs(part.nodes) do
            if road.route[#road.route] ~= id then
                road.route[#road.route + 1], road.routeS[#road.routeS + 1] = id, s + part.routeS[i]
            end
        end
        s = s + part.section.course.length
    end
    t.part = last
    -- (no tighter than its wagon allows, even where its course is: drive.Driver)
    self.pool.drivers[k].strictJoint = true
    team:newWay(k, { road = road })
end

--- m beyond the gate, along the track
function Trips:beyondGate(v)
    local G = self.gate
    return (v.x - G.x) * sin(G.yaw) + (v.z - G.z) * cos(G.yaw)
end

--- does unloader k's way lead off the field to where the road begins
function Trips:leadsOff(k)
    local list, e = self.pool.units[k].list, Round.yard(self.gate)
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
function Trips:goesOn(k, leg, t)
    local first, others = (t.leg == leg and t.part or 0) + 1, self:nearer(k)
    -- (the parts end: at the last place to rest, ..., at the first one, at the gate)
    local last = #leg.parts - min(others, #leg.rests)
    if first > last then return false end
    t.rested = first > 1 or t.rested
    self:add(k, leg, first, last)
    return true
end

function Trips:update(dt, fills)
    local pool = self.pool
    self.time = self.time + dt
    for k, rig in ipairs(pool.rigs or {}) do
        local state, owner, t, ways = pool.state[k], pool.owner[k], self.trip[k], self.ways[k]
        if owner then self.team[k] = owner end
        if state == "leaving" and not t then
            if ways.out and self:beyondGate(rig) > self.D.pastGate and self:leadsOff(k) then
                self.trip[k] = { k = k, off = self.time }
                self.log[#self.log + 1] = self.trip[k]
                owner.free[k] = nil             -- (nobody turning waits for it any more)
                self:add(k, ways.out, 1, 1)
            end
        elseif state == "yard" and t then
            t.silo = t.silo or self.time
            if fills[k] <= 0 and abs(rig.speed) < 0.01 then
                t.empty = t.empty or self.time
                if self:setsOff(k) then
                    t.sets, t.reckoned = self.time, ways.back.times[#ways.back.times]
                    self:goesOn(k, ways.back, t)
                    pool.state[k] = "road"
                elseif owner and owner.over and not t.parks then
                    self:parks(k, t)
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
    if not t or not t.leg then return nil end
    local n = self.pool.drivers[k]:sectionIndex() - t.section + 1
    return n >= 1 and n <= t.part and self.ways[k].speed or nil
end

return Trips
