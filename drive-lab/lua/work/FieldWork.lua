--[[
drive-lab - work.FieldWork (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One chopper and its unloaders on one field, from where they stand to where nothing stands any more (features/crew_in_game.feature).
It puts the modules together and feeds them each frame, as Lab.runMany does in the lab: team.RowTeam (who drives where, how
fast), team.Trips (by road to the silo), traffic.Traffic (who gives way), a drive.Driver for each. Whoever runs it (the mod,
or a test with simulated vehicles) reads the vehicles, and does what it wants of them.

  preparing   the field is looked at, the ways by road and the first rows are worked out, a little each frame
  approach    each drives to where it begins, one after the other: the chopper, the one at its pipe, the one behind it; from
              beyond another side of the field round it over the open ground, where there is some (work.Around);
              meanwhile the junctions of the roads near the field are worked out
  work        until nothing stands and everybody has come to the end of his way
  done        nobody drives any more
  failed      why says why; nobody drives
  stopped     the player has stopped it; nobody drives

A field with corners missing is worked in parts, one after the other (features/field_in_parts.feature): each is a FieldWork of its
own. While there is another part, the emptiest unloader on the field stays there at the end, the others unload, and the chopper
neither folds nor drives to the edge. FieldWork:nextPart() -> the work on the next part, with the same rigs from where they
stand, once this one is done; nil: there is none

FieldWork.new(q) -> work
  q = { map (work.FieldShape.of: the field on the map), or field: as world.CropField has it, with its place `at`
        chopper = rig, unloaders = { rig, ... } (beyond two: FieldWork:begin)      rig = { id, name, vehicle (sim.Vehicles: where it is now, in the
              field's frame once there is one), make(pose) (another one like it), state { pose, trailer }, speed (m/s, the chopper's) }
        seenFrom(at): from now on the rigs are read as seen from there (the field's frame)
        network (network.ADNetwork's graph, on the map) and silo (one of its nodes): nil: no way off the field
        bunker: the silo is a bunker silo open at both ends ({ area, hitsItself } as team.Trips.connect takes it): the full ones
              drive through it and tip while they drive (team.Trips, team.Bunker); nil: an unloading trigger at the marker }
work:update(dt)         each frame, after each rig was read. What is read besides where it is: rig.reads =
    unloader: fill (0..1), can (the wagon could unload into what is there now)
    chopper:  headerDown, loads (its pipe is over a wagon that takes it)
  work.others = boxes { x, z, yaw, front, rear, width } of all other vehicles near, in the field's frame (work.Ahead)
  and then for each rig: rig.command = { curvature, speed } (what drive.Driver gives; nil: it is not driven), rig.wants =
    unloader: unload (into the trigger where it stands), tip (a bunker silo: to the ground, while it drives)
    chopper: work (unfolded, turned on, the pipe out), header ("down", "up"), fold (at the end: folded)
work:pause(id)          -> true, or false, why. An unloader stands and may be driven by the player; its place is kept. Not the chopper
work:goOn(id, how)      -> true, or false, why. It drives back to where it was on its way; replaced: off the field from where it
                        stands, to the silo, and back as the next one in the queue (how is what order.Order says; what was done counts)
work:replace(id)        a paused one: the next one takes its place, the crew goes on without it (team.RowTeam:release); at the pipe
                        once the next one has taken over there. Only with a silo. -> true, or false, why
work:stop()             nobody drives any more
work:wayOf(id, q)       -> what is shown of its way on the map (work.Way.ahead's pieces; q: metres, step), or nil: it is
                        not driven now (features/way_shown.feature)
work:rig(id) -> the rig; work:does(id) -> what it is about: "prepares", "waits", "toItsPlace", "harvests", "turns", "pipe", "behind",
    "leaving", "toSilo", "unloads", "road", "coming", "waiting", "paused", "back" (to its way), "parked" (at the end), "toEdge" (the chopper, at the end), "rejoins" (looks for its way off the
    field: let go on after it was replaced, or added), "away" (put in off the field: its way by road is worked out), "spare" (waits
    where it stands until it is needed: more than two without a road), "done"
work:add(rig)           -> true, or false, why. One more unloader (FieldWork:add)
work.phase, work.why (a text), work.code (why there is no field: FieldShape's), work.left (0..1 of the rows), work.litres (per m^2, as harvested so far)
]]
local Ahead = require("work.Ahead")
local Approach = require("work.Approach")
local Around = require("work.Around")
local AD = require("network.ADNetwork")
local Beside = require("team.Beside")
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local FieldAccess = require("network.FieldAccess")
local FieldShape = require("work.FieldShape")
local Headland = require("team.Headland")
local Pattern = require("team.Pattern")
local Rows = require("team.Rows")
local RowTeam = require("team.RowTeam")
local Thinking = require("team.Thinking")
local Traffic = require("traffic.Traffic")
local Trips = require("team.Trips")
local Unloading = require("work.Unloading")
local Way = require("work.Way")

local FieldWork = {}
FieldWork.__index = FieldWork
FieldWork.DEFAULTS = {
    chopperSpeed = 10 / 3.6,    -- m/s while it harvests, if the rig says nothing
    reverseSpeed = 2,
    lowersAt = 5,               -- m before it stands before the crop the header goes down
    misses = 0.7,               -- s the pipe may be off the wagon before the chopper stands
    keeps = 30,                 -- m: others are looked for that far ahead, beyond rule A's gap
    there = 0.6, thereYaw = math.rad(6), -- m, rad: so near its place it need not drive there first
    gap = 0.4,                  -- m its way to its place keeps to crop, edge and others
    wall = 6,                   -- m thick: what lies beyond the edge of the field, for a planner
    back = 60,                  -- m: from further off it does not find back to its way by itself
    learns = 400,               -- m^2 harvested until it is known how much really stands
    beside = 150,               -- m beside the ways by road: so much of the network it knows
    nobody = 90,                -- s without anybody getting on: something is wrong
    reachesRoad = 150,          -- m: one put in from off the field drives onto a road it knows no further off than that
    edgeGap = 2,                -- m between the chopper's side and the edge where it stands at the end
    fromCorner = 20,            -- m from a corner of the field at least
    fromGate = 35,              -- m from the gate at least
    queues = 10,                -- s one that is to park stands behind another one: it stays there
    roomOnPart = 15,            -- m round one that stands on a part of the field that is harvested already: there it is free
    roomBehind = 13,            -- m on along its way: one that comes over the open ground round the field may come to its
                                -- way there: it backs into the gate's track past it, pulls forward to it, and backs straight
                                -- on to its place (work.Around, FieldWork:backsOn)
}

local sin, cos, abs, min, max, huge, sqrt = math.sin, math.cos, math.abs, math.min, math.max, math.huge, math.sqrt

function FieldWork.new(q)
    local self = setmetatable({ D = setmetatable(q.opts or {}, { __index = FieldWork.DEFAULTS }), q = q, chopper = q.chopper,
                                unloaders = q.unloaders, rigs = { q.chopper }, others = {}, phase = "preparing", time = 0, stood = 0,
                                thinking = Thinking.new(q.thinking) }, FieldWork)
    for _, u in ipairs(q.unloaders) do self.rigs[#self.rigs + 1] = u end
    for _, r in ipairs(self.rigs) do r.wants, r.command, r.reads = { header = "up" }, nil, r.reads or {} end
    if #q.unloaders == 0 then self:fail("a chopper needs an unloader")
    else self.job = self.thinking:start(function() return self:prepare() end) end
    return self
end

function FieldWork:fail(why, code)
    self.phase, self.why, self.code = "failed", why, code
    for _, r in ipairs(self.rigs) do r.command, r.wants = nil, { header = "up" } end
end

function FieldWork:stop()
    if self.phase == "done" or self.phase == "failed" or self.phase == "stopped" then return end
    self:fail("stopped")
    self.phase = "stopped"
    if self.job and not self.job.done then self.thinking:drop(self.job) end
    if self.junctions and not self.junctions.done then self.thinking:drop(self.junctions) end
    for _, r in ipairs(self.rigs) do
        if r.ahead then self.thinking:drop(r.ahead.job); r.ahead = nil end
    end
end

function FieldWork:rig(id)
    for _, r in ipairs(self.rigs) do if r.id == id then return r end end
end

function FieldWork:wayOf(id, q)
    local driver = Way.driverOf(self:rig(id))
    if driver == nil then return nil end
    return Way.onMap(Way.ahead(driver, q), self.field and self.field.at)
end

---------------------------------------------------------------------------------------------------------------------
-- before they set off: a job, a little each frame
---------------------------------------------------------------------------------------------------------------------

--- rig's driver on `course`, with how fast it may be driven at each place
local function drives(rig, course, opts)
    rig.driver = Driver.new(rig.vehicle, course, opts)
    rig.driver:prepareProfiles(course, function() Thinking.spend(0.2) end)
end

--- -> true, or nil, why
function FieldWork:prepare()
    local q, D = self.q, self.D
    local field, why, code = q.field, nil, nil
    if not field then
        local rest
        field, rest, code = FieldShape.next(q.map)
        if not field then return nil, rest, code end
        self.rest = rest
    end
    self.field = field
    q.seenFrom(field.at)
    local makeRigs, fills, how, stand = {}, {}, {}, {}
    for k, u in ipairs(self.unloaders) do
        makeRigs[k], fills[k] = u.make, u.reads.fill or 0
        how[k] = self:howOf()
        -- (beyond those that set off with the chopper: where it stands it waits until it is needed)
        if k > 1 then stand[k] = { x = u.vehicle.x, z = u.vehicle.z, yaw = u.vehicle.yaw } end
    end
    local road
    if q.network and q.silo then
        -- (the rig that needs the most room says where the track runs)
        local widest = self.unloaders[1].vehicle
        for _, u in ipairs(self.unloaders) do
            if u.vehicle.minTurningRadius > widest.minTurningRadius then widest = u.vehicle end
        end
        -- (a field has no gate of its own: with nothing cut the chopper begins there, so it is by the road where the chopper is
        -- nearest, the user 2026-12-16; with the headland cut it begins on that, and the gate is the unloaders' alone: the best by road)
        local chopper = self.chopper.vehicle
        local near = field.roundsCut == 0 and { x = chopper.x, z = chopper.z } or nil
        road, why = Trips.connect(q.network, field, field.at, q.silo, widest, q.bunker, near)
        if not road then return nil, "the field and the road: " .. tostring(why) end
        field.gate, field.exits = road.gate, road.exits
        -- (the rest of the map is not needed, and working its junctions out takes long; from the places to leave over the edge too)
        local ways = { { road.out, road.silo }, { road.silo, road.back } }
        for _, e in ipairs(road.exits or {}) do ways[#ways + 1] = { e.out.first, road.silo } end
        road.g = assert(FieldAccess.near(road.g, ways, D.beside))
    end
    if field.roundsCut == 0 then
        -- (nothing is cut: the chopper cuts the headland itself, as wide as the rigs need to turn: team.Headland)
        field, why = Headland.field(field, self.chopper.make, makeRigs)
        if not field then return nil, "the headland: " .. tostring(why) end
        self.field = field
    end
    -- (the junctions of the roads near the field are needed once they drive by road: worked out while they drive to their
    -- places, FieldWork:begin waits for them)
    self.traffic = Traffic.new()
    -- (a frame of its own: team.Rows works out the rigs' limits in one go, 5.4 ms without the compiler; once Rows hands on there
    -- as plan.Planner can, this is not needed: notes/crews-in-game.md)
    Thinking.spend(Thinking.share() or 0)
    local team
    team, why = RowTeam.prepare(field, self.chopper.make, makeRigs,
            { fill = fills, chopper = { speed = self.chopper.speed or D.chopperSpeed, reverseSpeed = D.reverseSpeed }, rigs = how, stand = stand })
    if not team then return nil, string.format("no way round at the end of row %s: %s", tostring(why.row), tostring(why.reason)) end
    self.team, self.road, self.total = team, road, 0
    for _, p in ipairs(team.rows.passes) do self.total = self.total + p.length * p.width end
    -- each one's way, with how fast it may be driven at each place
    drives(self.chopper, team.chopperWay.course, { speed = self.chopper.speed or D.chopperSpeed, reverseSpeed = D.reverseSpeed })
    for k, u in ipairs(self.unloaders) do self:drivesUnloader(k, u) end
    return true
end

--- what team.RowTeam is told of how an unloader is driven
function FieldWork:howOf()
    return { reverseSpeed = self.D.reverseSpeed, lateralAcceleration = RowTeam.DEFAULTS.lateralAcceleration }
end

--- unloader k's driver on its way
function FieldWork:drivesUnloader(k, u)
    u.number = k
    u.unloading = Unloading.new()
    drives(u, self.team.ways[k].course, { speed = max(Beside.DEFAULTS.catchUpSpeed, u.vehicle.roadSpeed or 0), reverseSpeed = self.D.reverseSpeed,
                                          lateralAcceleration = RowTeam.DEFAULTS.lateralAcceleration })
end

---------------------------------------------------------------------------------------------------------------------
-- a way to a place: to where it begins, and back to its way after a pause
---------------------------------------------------------------------------------------------------------------------

local function polygon(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
local function corners(b)
    local s, c, h, out = sin(b.yaw), cos(b.yaw), b.width / 2, {}
    for i, q in ipairs({ { b.front, h }, { b.front, -h }, { -b.rear, -h }, { -b.rear, h } }) do
        out[i] = { x = b.x + s * q[1] + c * q[2], z = b.z + c * q[1] - s * q[2] }
    end
    return out
end

--- what `rig` may not drive on now: what stands, beyond the edge of the field, everybody else. open: the open ground round
--- the field is not beyond (work.Around: what lies beyond that). elsewhere = { [another rig] = pose }: it will stand there
function FieldWork:ground(rig, open, elsewhere)
    local D, team, out = self.D, self.team, {}
    local row, standing = team.rows.rows[team.row], nil
    if row then
        standing = row.pass.standing
        -- (the row they are in: what of it is cut is free)
        local cut = min(row.length, (team.cut or 0) + 1.5)
        if self.phase == "work" and cut > 1.5 then
            local after = team.rows.rows[team.row + 1]
            standing = after and after.pass.standing or nil
            if cut < row.length then
                local h = row.pass.width / 2
                local x0, z0 = Pattern.at(row.pass, cut, -h)
                local x1, z1 = Pattern.at(row.pass, row.length, h)
                out[#out + 1] = polygon(min(x0, x1), max(x0, x1), min(z0, z1), max(z0, z1))
            end
        end
    end
    if standing and not team.over then out[#out + 1] = polygon(standing.x0, standing.x1, standing.z0, standing.z1) end
    for _, p in ipairs(self.field.beside or {}) do out[#out + 1] = p end
    -- (one that stands half out of the field already has to get back in: no further out than it stands)
    local E, w = {}, D.wall
    for k, at in pairs(Rows.edge(self.field)) do E[k] = at end
    for _, b in ipairs(rig.vehicle:outline()) do
        for _, p in ipairs(corners(b)) do
            E.x0, E.x1 = min(E.x0, p.x - 2 * D.gap), max(E.x1, p.x + 2 * D.gap)
            E.z0, E.z1 = min(E.z0, p.z - 2 * D.gap), max(E.z1, p.z + 2 * D.gap)
        end
    end
    for _, p in ipairs(open and {} or { { E.x0 - w, E.x0, E.z0 - w, E.z1 + w }, { E.x1, E.x1 + w, E.z0 - w, E.z1 + w },
                                        { E.x0, E.x1, E.z0 - w, E.z0 }, { E.x0, E.x1, E.z1, E.z1 + w } }) do
        out[#out + 1] = polygon(p[1], p[2], p[3], p[4])
    end
    for _, r in ipairs(self.rigs) do
        local at = elsewhere and elsewhere[r]
        if r ~= rig then for _, b in ipairs(at and r.make(at):outline() or r.vehicle:outline()) do out[#out + 1] = corners(b) end end
    end
    for _, b in ipairs(self.others) do out[#out + 1] = corners(b) end
    return out
end

local function angle(a) return math.atan2(sin(a), cos(a)) end

--- is it at `pose` already
function FieldWork:isAt(rig, pose)
    local v, D = rig.vehicle, self.D
    local s, c, dx, dz = sin(pose.yaw), cos(pose.yaw), v.x - pose.x, v.z - pose.z
    return abs(dx * s + dz * c) < D.there and abs(dx * c - dz * s) < D.there and abs(angle(v.yaw - pose.yaw)) < D.thereYaw
            and (not v.trailerYaw or abs(angle(v.trailerYaw - v.yaw)) < 2 * D.thereYaw)
end

--- may `rig` drive to `pose` over the open ground round the field: both lie beyond its edge (the place by the gate where
--- nothing is cut, and it stands anywhere round the field)
function FieldWork:overOpenGround(rig, pose)
    local E = Rows.edge(self.field)
    return self.field.openAround ~= nil and self.field.gate ~= nil and Around.isBeyond(E, rig.vehicle) and Around.isBeyond(E, pose)
end

--- is there no way at all for `rig` to `pose`: it stands beyond another side of the field than that, there is no open ground
--- round the field, and round a corner of it the strip between the maize and the edge is too narrow even for its tightest bend
--- (plan.Planner would look for minutes in vain)
function FieldWork:noWayRound(rig, pose)
    local E = Rows.edge(self.field)
    if self.field.openAround or not Around.isAcross(E, rig.vehicle, pose) then return false end
    local row = self.team.rows.rows[self.team.row]
    local S = row and row.pass.standing
    if not S then return false end
    local strip = min(S.x0 - E.x0, E.x1 - S.x1, S.z0 - E.z0, E.z1 - S.z1)
    local half = 0
    for _, b in ipairs(rig.vehicle:outline()) do half = max(half, b.width / 2) end
    return strip < rig.vehicle.minTurningRadius + half + self.D.gap
end

--- where a way begins
local function beginOf(course)
    local p = course.sections[1].points[1]
    return { x = p.x, z = p.z, yaw = p.yaw }
end

--- a place on a way, so far (m) on from where it begins, on its first section if that is driven forwards
local function onFrom(course, s)
    local sec = course.sections[1]
    if not sec.reverse then
        for _, p in ipairs(sec.points) do
            if p.s >= s then return { x = p.x, z = p.z, yaw = p.yaw } end
        end
    end
    return beginOf(course)
end

--- what `rig` may not drive on, on its way to `pose`: obstacles; round: over the open ground round the field (work.Around),
--- if it may drive there; across: from beyond another side. onWay, elsewhere: as FieldWork:wayTo
function FieldWork:groundTo(rig, pose, onWay, elsewhere)
    local obstacles = self:ground(rig, false, elsewhere)
    if not self:overOpenGround(rig, pose) then return obstacles end
    -- (round the field, the user 2026-12-16: the open ground round it, but not beyond, the gate's track as far as its place)
    local boxes = {}
    for _, b in ipairs(rig.vehicle:outline()) do boxes[#boxes + 1] = b end
    for _, p in ipairs({ pose, onWay }) do
        for _, b in ipairs(rig.make(p):outline()) do boxes[#boxes + 1] = b end
    end
    local round = self:ground(rig, true, elsewhere)
    for _, p in ipairs(Around.walls(Rows.edge(self.field), self.field.openAround, self.field.gate, boxes,
                                          self.q.map and self.q.map.parts and self.D.roomOnPart or nil)) do round[#round + 1] = p end
    return obstacles, round, Around.isAcross(Rows.edge(self.field), rig.vehicle, pose)
end

--- it is to drive to `pose`; then: what comes after. onWay: as FieldWork:wayTo
function FieldWork:sendTo(rig, pose, thinking, onWay)
    rig.way = { pose = pose, job = thinking:start(self:wayTo(rig, pose, onWay), 3), stood = self:standing() }
end

--- where everybody is, that stands now: { [rig] = { x, z } }
function FieldWork:standing()
    local out = {}
    for _, r in ipairs(self.rigs) do
        if abs(r.vehicle.speed) < 0.01 then out[r] = { x = r.vehicle.x, z = r.vehicle.z } end
    end
    return out
end

--- the work of finding its way to `pose`, for a job of team.Thinking -> function() -> course (false: it is there; nil, why: no
--- way), nil, its sections. onWay: a place on the way it sets off on from `pose`, with room behind it: over the open ground round
--- the field it may come by there (it backs into the gate's track past it, pulls forward to it, backs straight on to `pose`).
--- elsewhere = { [another rig] = pose }: that one will stand there (FieldWork:ahead)
function FieldWork:wayTo(rig, pose, onWay, elsewhere)
    local obstacles, round, across = self:groundTo(rig, pose, onWay, elsewhere)
    return function()
        local found, why = nil, nil
        if round then
            -- (what a driver would do from where it stands first, as anywhere else)
            found = Approach.find(rig.vehicle, rig.make, pose, obstacles, self.D.gap, { quick = true })
            local q = { edge = Rows.edge(self.field), open = self.field.openAround, ground = round, gap = self.D.gap }
            -- (from beyond another side it comes along the open ground: backing into the gate's track right to its place
            -- mostly leaves the trailer askew, so the place on its way first)
            local places = { pose }
            if onWay then table.insert(places, across and 1 or 2, onWay) end
            for _, p in ipairs(places) do
                if not found then
                    local also
                    found, also = Around.find(rig.vehicle, rig.make, p, q)
                    why = why or also
                    if found and p ~= pose then
                        -- (from the place on its way it backs straight on to its own: it sets off where the crew has it, the
                        -- others' ways are worked out with that; a bug 2026-12-16: one fetched by road stood on the road for good)
                        local sections = self:backsOn(rig, found.sections, p, pose, round)
                        found = sections and { sections = sections } or nil
                    end
                end
            end
            -- (beyond the same side: as anywhere else at last)
            if not found and not across then found, why = Approach.find(rig.vehicle, rig.make, pose, obstacles, self.D.gap) end
        else
            found, why = Approach.find(rig.vehicle, rig.make, pose, obstacles, self.D.gap)
        end
        if not found then return nil, why end
        if #found.sections == 0 then return false end
        return Course.new(found.sections, Thinking.SLICED), nil, found.sections
    end
end

--- how near its place one that backs on to it comes at least (backwards it does not get back onto the line quite as close)
function FieldWork:backsOnTo() return { m = self.D.there + 0.4, yaw = self.D.thereYaw } end

--- a rig's way to `from` (on its way), and on backwards along its line to `to` (its place: behind `from`) -> its sections, if it
--- keeps clear of the ground all along, driven in thought; else nil
function FieldWork:backsOn(rig, sections, from, to, ground)
    local v = rig.vehicle
    local tail = v.hitchOffset + v.drawbarLength
    local back = { reverse = true, points = {} }
    local length = sqrt((to.x - from.x) ^ 2 + (to.z - from.z) ^ 2)
    local n = math.max(1, math.ceil(length / 0.5))
    -- (backwards its trailer's axle follows the line: drive.Driver)
    for i = 0, n do
        local x, z = from.x + (to.x - from.x) * i / n, from.z + (to.z - from.z) * i / n
        back.points[#back.points + 1] = { x = x - sin(to.yaw) * tail, z = z - cos(to.yaw) * tail }
    end
    local out = {}
    for i, sec in ipairs(sections) do out[i] = sec end
    out[#out + 1] = back
    if Approach.drives(rig.make, v, out, to, ground, self.D.gap, self:backsOnTo()) then return out end
    return nil
end

--- the next one to its place works out its way while `rig` is still on its way to `pose`, as if it stood there already: once
--- that one is there, it sets off at once (they still drive one after the other)
function FieldWork:ahead(rig, pose)
    local after = self.order[self.turn + 1]
    if not after or after.ahead or after.way or after.paused or after == self.chopper then return end
    local place = beginOf(after.driver.course)
    if self:isAt(after, place) or self:noWayRound(after, place) then return end
    after.ahead = { pose = place, job = self.thinking:start(self:wayTo(after, place, onFrom(after.driver.course, self.D.roomBehind),
                                                                         { [rig] = pose }), 1) }
end

--- its way worked out ahead (FieldWork:ahead), now that the one before it is there: does it hold, with everybody where they are
--- now -> its way, as FieldWork:sendTo's; or nil: not yet known
function FieldWork:takesItsWay(rig)
    local A = rig.ahead
    if not A.job.done then return nil end
    rig.ahead = nil
    local course, why, sections = A.job.result[1], A.job.result[2], A.job.result[3]
    if not course then
        -- (none, or there already: that the one before stands a little beside its place changes nothing)
        return { pose = A.pose, job = { done = true, result = { course, why } } }
    end
    local onWay = onFrom(rig.driver.course, self.D.roomBehind)
    local obstacles, round = self:groundTo(rig, A.pose, onWay)
    return { pose = A.pose, stood = self:standing(), job = self.thinking:start(function()
        if Approach.drives(rig.make, rig.vehicle, sections, A.pose, round or obstacles, self.D.gap, self:backsOnTo()) then return course end
        return self:wayTo(rig, A.pose, onWay)()
    end, 3) }
end

--- one that is on its way to a place: -> "there", "fails" and why, or nil: not there yet. It is given its command
function FieldWork:onItsWay(rig, dt)
    local W = rig.way
    if W.driver then
        local s = rig.state
        s.speedCap = self:capFor(rig, W.driver, true)
        rig.command = W.driver:update(dt, s)
        if not W.driver:isFinished() then return nil end
        rig.way = nil
        return "there"
    end
    rig.command = { curvature = 0, speed = 0 }
    if not W.job.done then return nil end
    local course, why = W.job.result[1], W.job.result[2]
    if course == nil then return "fails", why end
    if course == false then rig.way = nil; return "there" end
    W.driver = Driver.new(rig.vehicle, course, { reverseSpeed = 1.5 })
    return nil
end

--- the most it may drive for those that are not known to the traffic. crew: for everyone else of the crew too
function FieldWork:capFor(rig, driver, crew)
    local v, D = rig.vehicle, self.D
    local boxes = self.others
    if crew then
        boxes = {}
        for i, b in ipairs(self.others) do boxes[i] = b end
        for _, r in ipairs(self.rigs) do
            -- (one that stands where it stood when the way was found: that way keeps clear of it, all of both was looked at. The
            -- corridor here is wider in bends than what the header really sweeps: a chopper stood beside the rig for good)
            local stood = rig.way and rig.way.stood and rig.way.stood[r]
            local there = stood and abs(r.vehicle.speed) < 0.01 and (stood.x - r.vehicle.x) ^ 2 + (stood.z - r.vehicle.z) ^ 2 < 0.01
            if r ~= rig and not there then for _, b in ipairs(r.vehicle:outline()) do boxes[#boxes + 1] = b end end
        end
    end
    if #boxes == 0 then return nil end
    local sec = driver.course.sections[driver:sectionIndex()]
    if not sec then return nil end
    local front, half = nil, nil
    if v.kind == "chopper" then
        front, half = sec.reverse and v.bodyRear or v.headerAhead + v.headerDepth, max(v.headerWidth, v.bodyWidth) / 2
    else
        front, half = sec.reverse and v.trailerRear or v.tractorFront, max(v.tractorWidth, v.trailerWidth) / 2
    end
    local place = sec.reverse and v.kind == "rig" and { x = v.tx, z = v.tz } or v
    -- (its own way was planned close to the others: there they only have to miss each other)
    half = half + (crew and 0.1 or Traffic.DEFAULTS.sideMargin)
    local gap = Ahead.gap(driver, place, front, half, boxes, D.keeps + Traffic.requiredGap(v.speed, v.deceleration))
    rig.behind = gap
    if not gap then return nil end
    if crew then return max(gap > 0.5 and 0.5 or 0, Traffic.capFor(gap + 3.5, v.deceleration)) end
    return Traffic.capFor(gap - Traffic.DEFAULTS.safety, v.deceleration)
end

---------------------------------------------------------------------------------------------------------------------
-- each frame
---------------------------------------------------------------------------------------------------------------------

--- they drive to where they begin, one after the other
function FieldWork:approach(dt)
    if not self.order then
        -- (those that set off with the chopper: by a road with nothing cut only the one at its pipe, team.RowTeam)
        local team = self.team
        self.order, self.turn = { self.chopper, self.unloaders[team.lead], team.second and self.unloaders[team.second] or nil }, 1
        -- (a part of a field: one way round it is mostly blocked by the part beside it, so the rig has to back into the gate's track
        -- close to a corner. For that it needs the track to itself; the chopper gets past it easily)
        if self.field.beside then self.order[1], self.order[2] = self.order[2], self.order[1] end
    end
    local rig = self.order[self.turn]
    for _, r in ipairs(self.rigs) do if r ~= rig then r.command = { curvature = 0, speed = 0 } end end
    if not rig then return self:begin() end
    if rig.paused then rig.command = nil return end
    local pose = beginOf(rig.driver.course)
    if not rig.way then
        if self:isAt(rig, pose) then self.turn = self.turn + 1 return end
        if self:noWayRound(rig, pose) then return self:cannotGo(rig, "no way round the field over the open ground") end
        if rig.ahead then
            -- (worked out while the one before drove to its place)
            rig.way = self:takesItsWay(rig)
            if not rig.way then rig.command = { curvature = 0, speed = 0 } return end
        else
            -- (an unloader that comes over the open ground round the field may come by a place a little on along its way,
            -- and back on from there to its own)
            self:sendTo(rig, pose, self.thinking, rig ~= self.chopper and onFrom(rig.driver.course, self.D.roomBehind) or nil)
        end
    end
    local how, why = self:onItsWay(rig, dt)
    -- (meanwhile the next one works out its way, from where this one will be)
    if rig.way and rig.way.driver then self:ahead(rig, rig.way.pose) end
    if how == "fails" and self.field.beside and self.turn == 1 and not self.swapped and self.order[2] then
        -- (the other one stands in its way: that one first, then)
        self.swapped, rig.way = true, nil
        self.order[1], self.order[2] = self.order[2], self.order[1]
    elseif how == "fails" then
        self:cannotGo(rig, why)
    elseif how == "there" then
        self.turn = self.turn + 1
    end
end

--- `rig` finds no way to where it begins: nobody drives, and it says so
function FieldWork:cannotGo(rig, why)
    if rig == self.chopper and self.road then
        -- (it always begins by the road, the user 2026-12-16: from another side of the field it finds no way there,
        -- mostly other fields lie beside it)
        self:fail(string.format("%s finds no way to the side of the field by the road: drive it there", rig.name or tostring(rig.id)))
        return
    end
    self:fail(string.format("%s finds no way to where it begins: %s", rig.name or tostring(rig.id), tostring(why)))
end

--- all of them are at their places: from now on the crew says who drives where
function FieldWork:begin()
    if self.junctions then
        -- (they stand at their places until the junctions of the roads are known)
        if not self.junctions.done then return end
        self.junctions = nil
    end
    local team, traffic, drivers, models, ids = self.team, self.traffic, {}, {}, {}
    for _, r in ipairs(self.rigs) do r.index = traffic:add(r.vehicle, r.driver) end
    for k, u in ipairs(self.unloaders) do drivers[k], models[k], ids[k] = u.driver, u.vehicle, u.index end
    ids[#ids + 1] = self.chopper.index
    if self.road then
        self.trips = Trips.new(team.pool, self.road, { areas = traffic.network.areas, prepare = function(k, sec, nodes, tick)
            return traffic:prepareRoad(self.unloaders[k].index, sec, nodes, tick)
        end, bodies = function(k) return self:bodiesBut(self.unloaders[k]) end })
    end
    team:start(self.chopper.vehicle, models, self.chopper.driver, drivers, function(k, _, prepared, byRoad)
        traffic:wayGrew(self.unloaders[k].index, { prepared = prepared, road = byRoad })
    end, function(k, course, section, yield, every)
        return traffic:prepareWay(self.unloaders[k].index, course, nil, yield, every, section)
    end)
    traffic:setTeam(ids)
    -- (more than set off with the chopper, by road: off the field at once, by the silo into the queue on the way back, where
    -- nobody is in the way of anybody: team.Trips; one that stands off the field onto the road from there, FieldWork:fetch.
    -- Without a road they wait where they stand)
    if self.road then
        for k, u in ipairs(self.unloaders) do
            if k ~= team.lead and k ~= team.second then
                if Rows.isInside(Rows.edge(self.field), u.vehicle) then team:comesAgain(k) else team:standsOff(k); self:fetch(u) end
            end
        end
    end
    self.phase, self.fills = "work", {}
end

--- the header, and how fast the chopper may drive for it and for the pipe
function FieldWork:header(dt)
    local D, team, rig = self.D, self.team, self.chopper
    local v, reads, r = rig.vehicle, rig.reads, team.rows.rows[team.row]
    local along = Pattern.along(r.pass, v.x, v.z)
    -- (a corner of the headland through the maize: it cuts round the bend, team.Rows row.curve)
    local into = not team.over and rig.driver:sectionIndex() == r.chopperSection and (r.curve ~= nil or cos(v.yaw - r.pass.yaw) > 0.97)
    local down = into and along > r.standAt - D.lowersAt and along <= r.workTo
    rig.wants.work, rig.wants.header = not team.over, down and "down" or "up"
    if not down or team.over then self.off = 0 return nil end
    self.off = reads.loads and 0 or (self.off or 0) + dt
    if along < r.standAt + 0.5 then
        -- before the crop: not into it before all is ready
        if reads.headerDown and reads.loads then return nil end
        return Beside.stopWithin(r.standAt - along, v.deceleration, 0.3)
    end
    if not reads.headerDown or self.off > D.misses then return 0 end
end

--- how much stands really: what the wagons took in for what was cut
function FieldWork:learn()
    local team, litres, m2 = self.team, 0, 0
    for k, u in ipairs(self.unloaders) do
        local now, before = u.reads.fill or 0, self.fills[k] or 0
        -- (what it unloads does not count)
        if now > before and now - before < 0.05 then litres = litres + (now - before) * u.vehicle.trailerSpec.load.capacity end
    end
    local r = team.rows.rows[team.row]
    if team:working() then
        local cut = min(r.length, team.cut)
        if self.cutRow == team.row and cut > self.cutTo then m2 = (cut - self.cutTo) * r.pass.width end
        self.cutRow, self.cutTo = team.row, cut
    end
    self.took, self.harvested = (self.took or 0) + litres, (self.harvested or 0) + m2
    if self.harvested > self.D.learns then
        local real = self.took / self.harvested
        self.litres = real
        -- (only where it matters: what is planned already stays)
        if real > 0.5 and abs(real / team.litres - 1) > 0.04 then team.litres = real end
    end
end

--- everybody's outline but `rig`'s, as polygons: the crew's and the others near (a bunker silo: is a lane free)
function FieldWork:bodiesBut(rig)
    local out = {}
    for _, r in ipairs(self.rigs) do
        if r ~= rig then for _, b in ipairs(r.vehicle:outline()) do out[#out + 1] = corners(b) end end
    end
    for _, b in ipairs(self.others) do out[#out + 1] = corners(b) end
    return out
end

--- the wagons at the silo -> the most unloader u may drive. A bunker silo: team.Trips says when it tips (rig.wants.tip), and
--- how fast it drives meanwhile
function FieldWork:unload(u, dt)
    local trips, k = self.trips, u.number
    local t = trips and trips.trip[k]
    u.wants.unload = nil
    if trips and trips.bunker then
        u.wants.tip = trips:unloads(k)
        return nil
    end
    if not t or t.sets then u.unloading:reset() return nil end
    local left = 0
    if not u.driver:isFinished() then
        local leg, s = trips:place(k)
        if leg ~= trips.ways[k].out then return nil end
        left = leg.course.length - s
    end
    local out = u.unloading:update(dt, { fill = u.reads.fill or 0, can = u.reads.can, speed = abs(u.vehicle.speed), left = left })
    u.wants.unload, u.trouble = out.unload, out.why
    return out.stands and 0 or nil
end

function FieldWork:work(dt)
    local team, traffic, D = self.team, self.traffic, self.D
    local back
    for _, r in ipairs(self.rigs) do if r.way then back = r end end
    traffic:update(dt)
    for _, u in ipairs(self.unloaders) do if u.fetch then self:fetched(u) end end
    self:learn()
    for k, u in ipairs(self.unloaders) do
        local fill = u.reads.fill or 0
        self.fills[k] = fill
    end
    local seen = {}
    for k, u in ipairs(self.unloaders) do
        -- (replaced: to the crew its wagon is full, so the next one takes over: RowTeam:isFullNow)
        seen[k] = u.replaced and team.lead == k and 1 or self.fills[k]
        if u.replaced and team.lead ~= k then self:release(u) end
    end
    local chopperCap, caps = team:update(seen, dt)
    local held = self:header(dt)
    local moved = false
    for i, r in ipairs(self.rigs) do
        local k = r.number
        local cap = traffic:cap(r.index)
        local own = k and caps[k] or not k and min(chopperCap or huge, held or huge) or nil
        if own then cap = min(cap or huge, own) end
        if k then
            local close = team:isCloseBehind(k) and self.chopper.index or nil
            traffic:setClose(r.index, close)
            if team:isDone(k) then r.driver:finish() end
            cap = min(cap or huge, self:unload(r, dt) or huge)
        end
        cap = min(cap or huge, self:capFor(r, r.driver) or huge)
        -- (while one finds back to its way the others wait for it)
        if back and r ~= back or r.paused then cap = 0 end
        if r == back then
            local how, why = self:onItsWay(r, dt)
            if how == "fails" then
                r.way, r.paused, r.trouble = nil, true, "it finds no way back to where it was: " .. tostring(why)
            end
        elseif r.paused then
            r.command = nil
        else
            r.state.speedCap = cap < huge and cap or nil
            r.command = r.driver:update(dt, r.state)
        end
        r.cap = cap
        if i and abs(r.vehicle.speed) > 0.05 then moved = true end
        if r.paused or r.wants.unload or back then moved = true end
    end
    self.stood = moved and 0 or self.stood + dt
    if self.trips and self.trips.why then self.why = "no way by road " .. self.trips.why
    elseif team.stuck then self.why = team.stuck
    elseif not self.road and team.lead and self.fills[team.lead] >= Beside.DEFAULTS.fullFill then
        self.why = "the wagon is full, and there is no silo it could drive to"
    elseif self.stood > D.nobody then self.why = "nobody gets on"
    else self.why = nil end
    self:isOver(dt)
end

--- there is another part of the field: the unloader that stays on it meanwhile (the emptiest one there), or nil
function FieldWork:keeps()
    if not self.rest or #self.rest == 0 or not self.trips then return nil end
    if not self.keeper then
        for k, u in ipairs(self.unloaders) do
            local s = self.team.state[k]
            if (s == "crew" or s == "coming") and not u.paused
                    and (not self.keeper or (u.reads.fill or 0) < (self.unloaders[self.keeper].reads.fill or 0)) then self.keeper = k end
        end
    end
    return self.keeper
end

function FieldWork:nextPart()
    if self.phase ~= "done" or not self.rest or #self.rest == 0 then return nil end
    local q, map, v, at = {}, {}, self.chopper.vehicle, self.field.at
    for key, x in pairs(self.q) do q[key] = x end
    for key, x in pairs(self.q.map) do map[key] = x end
    local x, z = FieldShape.onMap(at, v.x, v.z)
    map.parts, map.from, map.litres = self.rest, { x = x, z = z }, self.litres or map.litres
    q.map, q.field, q.unloaders = map, nil, {}
    -- (the one that stayed on the field goes first to the pipe)
    local first = self.unloaders[self.keeper or 1]
    q.unloaders[1] = first
    for _, u in ipairs(self.unloaders) do if u ~= first then q.unloaders[#q.unloaders + 1] = u end end
    for _, r in ipairs(self.rigs) do
        r.driver, r.way, r.ahead, r.fetch, r.index, r.number, r.unloading, r.stood = nil, nil, nil, nil, nil, nil, nil, nil
        r.trouble, r.replaced, r.released, r.behind, r.cap = nil, nil, nil, nil, nil
    end
    return FieldWork.new(q)
end

--- has everybody come to the end
--- the end (the user, 2026-12-14): by road every unloader off the field, to the silo, unloads and parks there (team.Trips:parks);
--- one that is empty on its way back already stays where it rests (not at the silo); then the chopper folds and drives to the
--- edge of the field, in nobody's way
function FieldWork:isOver(dt)
    local team, c = self.team, self.chopper
    if not team.over or not c.driver:isFinished() then return end
    local all, keeper = true, self:keeps()
    for k, u in ipairs(self.unloaders) do
        local s = team.state[k]
        if k == keeper then
            if not u.driver:isFinished() or abs(u.vehicle.speed) > 0.05 then all = false end
        elseif self.trips and not u.paused then
            -- (still on the field, where its way ends: off it from there)
            if (s == "crew" or s == "coming") and u.driver:isFinished() and abs(u.vehicle.speed) < 0.05 then team:comesAgain(k) end
            -- (an empty one on its way back stays where it rests, or waits at the gate, off the road: in nobody's way)
            local stands = abs(u.vehicle.speed) < 0.05
            u.stood = stands and (u.stood or 0) + dt or 0
            -- (more of them than places to rest: the last ones stand behind the others, on the way out of the silo)
            local parked = s == "parked" and (u.driver:isFinished() or u.stood > self.D.queues)
            if not (parked or s == "road" and stands and u.driver:isFinished()) then all = false end
        elseif not u.driver:isFinished() and not u.paused or u.wants.unload then
            all = false
        end
    end
    if not all then return end
    if self.rest and #self.rest > 0 then
        -- (on to the next part: nobody is let go)
        self.phase = "done"
        for _, r in ipairs(self.rigs) do r.command, r.wants = not r.paused and { curvature = 0, speed = 0 } or nil, { header = "up" } end
        return
    end
    if not self.parks then
        self.parks = true
        c.wants.fold, c.wants.work = true, nil
        local pose = self:edgePlace()
        if pose and not self:isAt(c, pose) then self:sendTo(c, pose, self.team.pool.thinking) end
        return
    end
    -- (it finds no way to the edge: it stays where it is, and says why)
    if c.way and not c.paused then return end
    self.phase = "done"
    for _, r in ipairs(self.rigs) do r.command, r.wants = nil, { header = "up", fold = r == c or nil } end
end

--- where the chopper stands at the end: by the edge of the field, along the side nearest to it, not before the gate
function FieldWork:edgePlace()
    local v, E, G, D = self.chopper.vehicle, Rows.edge(self.field), self.field.gate, self.D
    local inset = max(v.headerWidth or 0, v.bodyWidth or 0) / 2 + D.edgeGap
    local function clamp(a, lo, hi) return min(max(a, lo), hi) end
    local best, near = nil, huge
    for _, side in ipairs({
        { x = E.x0 + inset, z = clamp(v.z, E.z0 + D.fromCorner, E.z1 - D.fromCorner), along = "z" },
        { x = E.x1 - inset, z = clamp(v.z, E.z0 + D.fromCorner, E.z1 - D.fromCorner), along = "z" },
        { x = clamp(v.x, E.x0 + D.fromCorner, E.x1 - D.fromCorner), z = E.z0 + inset, along = "x" },
        { x = clamp(v.x, E.x0 + D.fromCorner, E.x1 - D.fromCorner), z = E.z1 - inset, along = "x" } }) do
        local yaw = side.along == "z" and (cos(v.yaw) >= 0 and 0 or math.pi) or (sin(v.yaw) >= 0 and math.pi / 2 or -math.pi / 2)
        local d = (side.x - v.x) ^ 2 + (side.z - v.z) ^ 2
        local byGate = G and (side.x - G.x) ^ 2 + (side.z - G.z) ^ 2 < D.fromGate ^ 2
        if not byGate and d < near then best, near = { x = side.x, z = side.z, yaw = yaw }, d end
    end
    return best
end

function FieldWork:update(dt)
    self.time = self.time + dt
    if self.phase == "failed" or self.phase == "done" or self.phase == "stopped" then return end
    self.thinking:run(dt)
    if self.phase == "preparing" then
        for _, r in ipairs(self.rigs) do r.command = not r.paused and { curvature = 0, speed = 0 } or nil end
        if not self.job.done then return end
        local ok, why, code = self.job.result[1], self.job.result[2], self.job.result[3]
        if not ok and code == "nothingStands" and self.q.map and self.q.map.parts then
            -- (nothing on the parts that were left: the field is done)
            self.phase, self.rest = "done", nil
            for _, r in ipairs(self.rigs) do r.command, r.wants = nil, { header = "up", fold = r == self.chopper or nil } end
            return
        end
        if not ok then self:fail(why, code) return end
        if self.road then
            -- (the traffic is not asked before FieldWork:begin)
            local g, traffic = self.road.g, self.traffic
            self.junctions = self.thinking:start(function() traffic:setNetwork(g, AD.junctionAreas(g, { mode = "area" })) end)
        end
        self.phase = "approach"
        self.chopper.wants.work = true
    elseif self.phase == "approach" then
        self:approach(dt)
    else
        self:work(dt)
    end
end

---------------------------------------------------------------------------------------------------------------------
-- what the player may say
---------------------------------------------------------------------------------------------------------------------

function FieldWork:pause(id)
    local r = self:rig(id)
    if not r then return false, "it does not belong to this work" end
    if self.phase == "done" or self.phase == "failed" or self.phase == "stopped" then return false, "nothing is under way" end
    -- (put off on purpose, the user 2026-12-14: what the others do meanwhile)
    if r == self.chopper then return false, "the chopper cannot be paused yet" end
    if r.paused then return true end
    if self.phase == "approach" then
        r.way = nil
        if r.ahead then self.thinking:drop(r.ahead.job); r.ahead = nil end
    end
    r.paused, r.trouble = true, nil
    return true
end

--- where on its way it was: the pose it has to come back to
function FieldWork:placeOf(rig)
    local d = rig.driver
    local i = min(d:sectionIndex(), #d.course.sections)
    local sec = d.course.sections[i]
    if d:isFinished() then
        local p = sec.points[#sec.points]
        if not sec.reverse then return { x = p.x, z = p.z, yaw = p.yaw } end
        return nil
    end
    if sec.reverse then
        -- (backwards nobody joins a way: from where it began to go back)
        if i == 1 then return nil end
        local before = d.course.sections[i - 1].points
        d.hint, d.projected, d.arrived = 1, false, false
        local p = before[#before]
        return { x = p.x, z = p.z, yaw = p.yaw }
    end
    local p = sec.points[min(d.hint or 1, #sec.points)]
    return { x = p.x, z = p.z, yaw = p.yaw }
end

function FieldWork:goOn(id, how)
    local r = self:rig(id)
    if not r or not r.paused then return false, "it is not paused" end
    r.trouble = nil
    if self.phase ~= "work" then r.paused, r.replaced = nil, nil return true end
    if r.released then
        -- (its place is taken: off the field from where it stands, to the silo, then the next one in the queue)
        r.paused, r.released = nil, nil
        self.team:comesAgain(r.number)
        return true
    end
    -- (replaced, but the next one had not taken over yet: it keeps its place after all)
    r.replaced = nil
    local pose = self:placeOf(r)
    if not pose or self:isAt(r, pose) then r.paused = nil return true end
    local off = sqrt((r.vehicle.x - pose.x) ^ 2 + (r.vehicle.z - pose.z) ^ 2)
    if off > self.D.back then
        return false, string.format("it is %.0f m from where it was: drive it nearer than %.0f m first", off, self.D.back)
    end
    r.paused = nil
    self:sendTo(r, pose, self.team.pool.thinking)
    return true
end

function FieldWork:replace(id)
    local r, team = self:rig(id), self.team
    if not r or not r.paused then return false, "it is not paused" end
    if r == self.chopper then return false, "there is no other chopper" end
    if self.phase ~= "work" or not self.road then return false, "nobody can take over here" end
    if r.replaced or r.released then return true end
    -- (at the pipe: to the crew its wagon is full, so the next one takes over as from a full one (FieldWork:work); anywhere
    -- else it is given away at once)
    if team.lead == r.number then r.replaced = true else self:release(r) end
    return true
end

--- one more unloader (the user, 2026-12-15): before they have set off everything is worked out again with it; at work it comes as
--- one that was given away and is let go on (FieldWork:goOn): off the field from where it stands, by road, the next one in the queue
function FieldWork:add(rig)
    if self.phase == "done" or self.phase == "failed" or self.phase == "stopped" then return false, "nothing is under way" end
    if self:rig(rig.id) then return true end
    if self.phase == "work" and not self.road then return false, "a crew at work takes one more only if there is a silo" end
    local k = #self.unloaders + 1
    rig.wants, rig.command, rig.reads = { header = "up" }, nil, rig.reads or {}
    self.unloaders[k], self.rigs[#self.rigs + 1] = rig, rig
    if self.phase ~= "work" then
        -- (they have not set off together yet: all of it again, from where they stand)
        if self.job and not self.job.done then self.thinking:drop(self.job) end
        if self.junctions and not self.junctions.done then self.thinking:drop(self.junctions) end
        for _, r in ipairs(self.rigs) do
            if r.ahead then self.thinking:drop(r.ahead.job) end
            r.way, r.ahead = nil, nil
        end
        self.team, self.road, self.traffic, self.order, self.turn, self.junctions = nil, nil, nil, nil, nil, nil
        self.phase = "preparing"
        self.job = self.thinking:start(function() return self:prepare() end)
        return true
    end
    local team = self.team
    team:adds(k, rig.make, rig.vehicle, rig.reads.fill, self:howOf())
    self:drivesUnloader(k, rig)
    team:joinsWith(k, rig.vehicle, rig.driver)
    rig.index = self.traffic:add(rig.vehicle, rig.driver)
    local ids = {}
    for i, u in ipairs(self.unloaders) do ids[i] = u.index end
    ids[#ids + 1] = self.chopper.index
    self.traffic:setTeam(ids)
    self.trips:adds(k)
    if Rows.isInside(Rows.edge(self.field), rig.vehicle) then team:comesAgain(k) else self:fetch(rig) end
    return true
end

--- one put in that stands off the field: its way onto the nearest road it knows (the ways between the field and the silo, and what
--- lies beside them: FieldWork:prepare), then by road to the field as one that comes back from the silo (team.Trips:comesFrom).
--- What stands beside the roads is not known: its way onto the road is one a driver would take (work.Approach)
function FieldWork:fetch(u)
    local k, trips, D, v, g = u.number, self.trips, self.D, u.vehicle, self.road.g
    u.fetch = self.team.pool.thinking:start(function()
        -- (the way back from the silo first: from there it is the others' way to the field)
        local best, near = nil, D.reachesRoad ^ 2
        local back = trips.ways[k].back
        for _, nodes in ipairs({ back and back.nodes or {}, g.nodes }) do
            for i, node in ipairs(nodes) do
                local n = type(node) == "table" and node or g.byId[node]
                local d = n and (n.x - v.x) ^ 2 + (n.z - v.z) ^ 2 or huge
                if d < near and n.out[1] and g.byId[n.out[1] ] then best, near = n, d end
                if i % 200 == 0 then Thinking.spend(1) end
            end
            if best then break end
        end
        if not best then return nil, "it stands too far from the roads between the field and the silo: drive it nearer" end
        local after = g.byId[best.out[1] ]
        local goal = { x = best.x, z = best.z, yaw = math.atan2(after.x - best.x, after.z - best.z) }
        local found, why = Approach.find(v, u.make, goal, {}, D.gap)
        if not found then return nil, "it finds no way onto the road: " .. tostring(why) end
        local leg
        leg, why = trips:legFrom(k, best.id)
        if not leg then return nil, "it finds no way by road to the field: " .. tostring(why) end
        -- (its whole new way, and what the traffic needs of it, here: the frame it sets off in only swaps it in)
        local ready = trips:coming(k, found.sections, leg)
        if ready then
            ready.way = self.team:wayWith(k, ready.sections)
            ready.prepared = self.traffic:prepareWay(u.index, ready.way.course, ready.road.route,
                    function(n) Thinking.spend(n / 8) end, 400, u.driver:sectionIndex())
        end
        return found.sections, leg, ready
    end, 1)
end

--- what has been worked out for one that is fetched
function FieldWork:fetched(u)
    local job = u.fetch
    if not job.done then return end
    u.fetch = nil
    local sections, leg = job.result[1], job.result[2]
    if not sections then u.trouble = leg return end
    if self.team.away then self.team.away[u.number] = nil end
    self.trips:comesFrom(u.number, sections, leg, job.result[3])
end

--- a paused unloader's place is given away: the crew goes on without it
function FieldWork:release(u)
    u.replaced, u.released = nil, true
    self.team:release(u.number)
end

function FieldWork:does(id)
    local r = self:rig(id)
    if not r then return nil end
    if r.paused then return "paused" end
    if self.phase == "failed" or self.phase == "stopped" then return "waits" end
    if self.phase == "done" then return "done" end
    if self.phase == "preparing" then return "prepares" end
    if r.way then return self.parks and "toEdge" or self.phase == "work" and "back" or "toItsPlace" end
    if self.phase == "approach" then return "waits" end
    if r.wants.unload or r.wants.tip then return "unloads" end
    local team = self.team
    if r == self.chopper then
        if team.over then return "done" end
        return team:working() and "harvests" or team.turning and "turns" or "waits"
    end
    local does = team:doing(r.number)
    if does == "leaving" and self.trips and not self.trips:isOff(r.number) then return "toSilo" end
    return does
end

--- the share of the crop that stands yet
function FieldWork:share()
    if not self.team or not self.total or self.total == 0 then return 1 end
    if self.team.over then return 0 end
    local m2 = 0
    for j = self.team.row, #self.team.rows.passes do
        local p = self.team.rows.passes[j]
        m2 = m2 + p.width * max(0, p.length - (j == self.team.row and self.phase == "work" and self.team.cut or 0))
    end
    return m2 / self.total
end

return FieldWork
