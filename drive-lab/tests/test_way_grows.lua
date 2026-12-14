--[[
A way that grows while the vehicle is on it (features/silo_by_road.feature): from the field onto the road and from the road
onto the field, without a stop, and without losing its place in a junction it is at.
]]
local lu = require("luaunit")
local ADBuild = require("network.ADBuild")
local AD = require("network.ADNetwork")
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Traffic = require("traffic.Traffic")
local Junctions = require("traffic.Junctions")
local Vehicles = require("sim.Vehicles")

local function rig(pose) return Vehicles.rig(pose, { tractor = "fendt1050", trailer = "cargos750" }) end
local function line(x0, z0, x1, z1) return { reverse = false, points = { { x = x0, z = z0 }, { x = x1, z = z1 } } } end

--- the sections one after the other as one course; each has its own table, the same in every course it is in
local known = setmetatable({}, { __mode = "k" })
local function courseOf(...)
    local course = { sections = {}, length = 0 }
    for i, sec in ipairs({ ... }) do
        known[sec] = known[sec] or Course.new({ sec }).sections[1]
        course.sections[i] = known[sec]
        course.length = course.length + known[sec].length
    end
    return course
end

TestWayGrows = {}

function TestWayGrows:testItDrivesOnWithoutAStop()
    local first, second = line(0, 0, 0, 60), line(0, 60, 0, 120)
    local v = rig({ x = 0, z = 0, yaw = 0 })
    local course = courseOf(first, second)
    course.sections[1].goesOn = true
    local d = Driver.new(v, course, { speed = 5 })
    local slowest = math.huge
    for _ = 1, 2000 do
        if d:isFinished() then break end
        v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() }))
        if v.z > 30 and v.z < 90 then slowest = math.min(slowest, v.speed) end
    end
    lu.assertTrue(d:isFinished())
    lu.assertTrue(v.z > 119.5)
    lu.assertTrue(slowest > 4.9, "down to " .. slowest)
end

--- a bend at the beginning of the next section is braked for in time
function TestWayGrows:testItBrakesForTheBendBeyond()
    local bend = { reverse = false, points = {} }
    for a = 0, 90, 3 do
        bend.points[#bend.points + 1] = { x = 12 * (1 - math.cos(math.rad(a))), z = 60 + 12 * math.sin(math.rad(a)) }
    end
    local v = rig({ x = 0, z = 0, yaw = 0 })
    local course = courseOf(line(0, 0, 0, 60), bend)
    course.sections[1].goesOn = true
    local d = Driver.new(v, course, { speed = 8, lateralAcceleration = 1 })
    local there
    while v.z < 61 and not there do
        v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() }))
        if v.z > 60.5 then there = v.speed end
    end
    lu.assertTrue(there < math.sqrt(12) + 0.4, "into the bend at " .. tostring(there))
end

--- the last section has no next one: there it stops as ever; so it does where it turns round
function TestWayGrows:testItStopsWhereItsWayEnds()
    local v = rig({ x = 0, z = 0, yaw = 0 })
    local course = courseOf(line(0, 0, 0, 40))
    course.sections[1].goesOn = true
    local d = Driver.new(v, course, { speed = 5 })
    for _ = 1, 1000 do v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() })) end
    lu.assertTrue(d:isFinished())
    lu.assertTrue(math.abs(v.z - 40) < 0.5)
    -- it has come to its end; now the way goes on
    d:extend(courseOf(line(0, 0, 0, 40), line(0, 40, 0, 80)))
    lu.assertFalse(d:isFinished())
end

--- the way grown is the same as one worked out anew
function TestWayGrows:testAGrownWayIsTheWholeOne()
    local a, b, c = line(0, 0, 0, 43.3), line(0, 43.3, 0, 90), line(0, 90, 30, 160)
    local t, v = Traffic.new(), rig({ x = 0, z = 0, yaw = 0 })
    t:setNetwork({ nodes = {}, byId = {}, markers = {} }, { byApproachEdge = {}, byNode = {} })
    local d = Driver.new(v, courseOf(a, b), { speed = 5 })
    local id = t:add(v, d)
    t:update(0.05)
    d:extend(courseOf(a, b, c))
    t:wayGrew(id, { road = { route = {}, routeS = {} } })
    local w = rig({ x = 0, z = 0, yaw = 0 })
    local whole = Traffic.new()
    whole:add(w, Driver.new(w, courseOf(a, b, c), { speed = 5 }))
    local grown, new = t.vehicles[id].run, whole.vehicles[1].run
    lu.assertEquals(grown.n, new.n)
    lu.assertEquals(grown.last, 3)
    for _, key in ipairs({ "xs", "zs", "ss", "ccx", "ccz", "ccr", "offset" }) do
        for i = 1, #new[key] do lu.assertAlmostEquals(grown[key][i], new[key][i], 1e-6, key .. i) end
    end
end

--- a rig on the arm from the south of a T-junction, its route to the east
local function atAJunction()
    local g = ADBuild.crossing({ arms = { "S", "W", "E" } })
    local s = g.arm.S
    local route = assert(AD.findRoute(g, s.inStart.id, g.arm.E.outEnd.id)).nodes
    local points = {}
    for i, id in ipairs(route) do points[i] = { x = g.byId[id].x, z = g.byId[id].z } end
    local t = Traffic.new()
    t:setNetwork(g, AD.junctionAreas(g, { mode = "area" }))
    return t, g, route, { reverse = false, points = points }
end

function TestWayGrows:testOnItsWayOntoTheRoadItGetsItsJunctions()
    local t, g, route, road = atAJunction()
    local p, q = road.points[1], road.points[2]
    local l = math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2)
    local ux, uz = (q.x - p.x) / l, (q.z - p.z) / l
    local field = line(p.x - 30 * ux, p.z - 30 * uz, p.x, p.z)
    local v = rig({ x = field.points[1].x, z = field.points[1].z, yaw = math.atan2(ux, uz) })
    local d = Driver.new(v, courseOf(field), { speed = 5 })
    local id = t:add(v, d)
    t:update(0.05)
    lu.assertFalse(t.vehicles[id].net)
    local whole = courseOf(field, road)
    -- (where each node is along the new section)
    local own = Traffic.new()
    own:setNetwork(g, t.network.areas)
    local w = rig({ x = p.x, z = p.z, yaw = v.yaw })
    own:add(w, Driver.new(w, courseOf(road), {}), { route = route })
    d:extend(whole)
    t:wayGrew(id, { road = { route = route, routeS = own.vehicles[1].routeS } })
    local r, o = t.vehicles[id], own.vehicles[1]
    lu.assertTrue(r.net)
    lu.assertTrue(#r.passages > 0)
    lu.assertEquals(#r.passages, #o.passages)
    for i, P in ipairs(r.passages) do
        lu.assertEquals(P.area, o.passages[i].area)
        lu.assertAlmostEquals(P.entryS, o.passages[i].entryS + 30, 0.01)
    end
end

--- its crew finds a place for it while it is on the road: its way on over the field is added; at the junction nothing changes
function TestWayGrows:testOnTheRoadItKeepsItsPlaceAtTheJunction()
    local t, _, route, road = atAJunction()
    local p, q = road.points[1], road.points[2]
    local v = rig({ x = p.x, z = p.z, yaw = math.atan2(q.x - p.x, q.z - p.z) })
    local d = Driver.new(v, courseOf(road), { speed = 5 })
    local id = t:add(v, d, { route = route })
    local function drive()
        t:update(0.05)
        v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v:trailerPose(), speedCap = t:cap(id) }))
    end
    local r = t.vehicles[id]
    while r.passages[1].state == "approach" do drive() end
    local e, before = road.points[#road.points], road.points[#road.points - 1]
    local l = math.sqrt((e.x - before.x) ^ 2 + (e.z - before.z) ^ 2)
    local on = line(e.x, e.z, e.x + 50 * (e.x - before.x) / l, e.z + 50 * (e.z - before.z) / l)
    local passage, state, s = r.passages[1], r.passages[1].state, r.s
    d:extend(courseOf(road, on))
    t:wayGrew(id, {})
    lu.assertTrue(r.passages[1] == passage)
    lu.assertEquals(passage.state, state)
    lu.assertAlmostEquals(r.s, s, 1e-9)
    lu.assertTrue(r.net)
    -- from the end of the road on it is off the network
    known[road].goesOn = true
    while not d:isFinished() do
        drive()
        if d:sectionIndex() == 2 and r.s > r.run.endS - 40 then lu.assertFalse(r.net) end
    end
    lu.assertEquals(#Junctions.log(r), 1)
end

--- two of one crew: on the field their ways beside each other are no merge, on the road they are like anyone's
function TestWayGrows:testOnTheRoadTheyAreNoTeam()
    local function yields(net)
        local t = Traffic.new()
        local ids = {}
        for i, from in ipairs({ { 0, 25 }, { -24, 23 } }) do
            local len = math.sqrt(from[1] ^ 2 + (60 - from[2]) ^ 2)
            local v = rig({ x = from[1], z = from[2], yaw = math.atan2(-from[1] / len, (60 - from[2]) / len) })
            v.speed = 5
            ids[i] = t:add(v, Driver.new(v, courseOf(line(from[1], from[2], 0, 60), line(0, 60, 0, 120)), { speed = 5 }))
        end
        t:setTeam(ids)
        for _, r in ipairs(t.vehicles) do r.net = net end
        t:update(0.05)
        return t:yieldTo(1) or t:yieldTo(2)
    end
    lu.assertNil(yields(false))
    lu.assertNotNil(yields(true))
end

--- what a way by road needs at its junctions is the same worked out beforehand, a little at a time
function TestWayGrows:testAWayByRoadWorkedOutBeforehand()
    local t, g, route, road = atAJunction()
    local p, q = road.points[1], road.points[2]
    local v = rig({ x = p.x, z = p.z, yaw = math.atan2(q.x - p.x, q.z - p.z) })
    local course = courseOf(road)
    local d = Driver.new(v, course, { speed = 5, strictJoint = true })
    local id = t:add(v, d, { route = route })
    local ticks = 0
    local known = t:prepareRoad(id, course.sections[1], route, function(n) ticks = ticks + n end)
    lu.assertTrue(ticks > 100)
    local r = t.vehicles[id]
    lu.assertEquals(#known.routeS, #route)
    for i, s in ipairs(r.routeS) do lu.assertAlmostEquals(known.routeS[i], s, 1e-9) end
    lu.assertTrue(#r.passages > 0)
    for _, P in ipairs(r.passages) do lu.assertEquals(known.wide[Junctions.wideKey(P)], P.wide) end
    lu.assertEquals(g, t.network.g)
end
