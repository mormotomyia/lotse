--[[
Tours on the user's real AutoDrive network (lesson 4, features/tours.feature): the behaviour at the markers and the
chopper on the road, as Lab.runMany runs it (traffic.Fleet plans the legs, traffic.Traffic keeps rule A) and through
Fleet's public functions.

Fixture: tests/data/savegame3_ad.xml, the snapshot of the user's savegame3 network (tests/test_real_network.lua).
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local Lab = require("Lab")
local Fleet = require("traffic.Fleet")
local Vehicles = require("sim.Vehicles")
local Json = require("Json")

local SNAPSHOT_REL = "tests/data/savegame3_ad.xml"

local snapshot
local function real()
    snapshot = snapshot or AD.load(LAB .. "/" .. SNAPSHOT_REL)
    return snapshot
end

local function marker(g, name)
    return assert(AD.markerByName(g, name), "no marker " .. name).id
end

local function failures(r)
    return table.concat(r.failures, "; ")
end

--- the samples of v from t0 to t1
local function samplesBetween(v, t0, t1)
    local out = {}
    for _, s in ipairs(v.samples) do
        if s.t >= t0 and s.t <= t1 then out[#out + 1] = s end
    end
    return out
end

--- the Axion 960 with its Cargos 760 standing on node `at` of the network, having come from node `prev`
local function rig(name, at, prev, tour, extra)
    local v = { name = name, vehicle = "rig", tractor = "axion960", trailer = "cargos760", speed = 5,
                route = { from = at, prev = prev }, tour = tour }
    for k, val in pairs(extra or {}) do v[k] = val end
    return v
end

--- the node of the route m m before its end, and the node before it
local function before(g, route, m)
    local acc = 0
    for i = #route - 1, 2, -1 do
        local a, b = g.byId[route[i]], g.byId[route[i + 1]]
        acc = acc + math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
        if acc >= m then return route[i], route[i - 1] end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- at the markers

TestToursAtMarkers = {}

--- Scenario: Queueing at a marker. A waits 30 s at Grain-silo-unload; B, 75 m behind it on the same way, has the same
--- marker as its goal: it stops behind A with rule A's gap and moves up when A leaves.
function TestToursAtMarkers:testTheSecondOneQueuesBehindTheOneWaitingAtItsMarker()
    local g = real()
    local way = AD.findRoute(g, marker(g, "Silo-Raps"), marker(g, "Grain-silo-unload")).nodes
    local aAt, aPrev = before(g, way, 100)
    local bAt, bPrev = before(g, way, 175)
    local r = Lab.runMany({ network = SNAPSHOT_REL, maxTime = 100, vehicles = {
        rig("A", aAt, aPrev, { "Grain-silo-unload", "Silo-Raps" }, { dwell = 30 }),
        rig("B", bAt, bPrev, { "Grain-silo-unload", "Silo-Raps" }, { dwell = 10 }) } }, { sampleEvery = 0.5 })
    lu.assertTrue(r.passed, failures(r))
    local A, B = r.vehicles[1], r.vehicles[2]
    lu.assertEquals(A.arrivals[1].marker, "Grain-silo-unload")
    local arrived, left = A.arrivals[1].t, A.arrivals[1].left
    lu.assertNotNil(left, "A left its marker")
    lu.assertTrue(left >= arrived + 30 - 1e-6, "A waited its 30 s")
    -- B stands behind A while A waits: A is the one ahead, the gap rule A's at a standstill (5 m) and not much more
    local standing = 0
    for _, s in ipairs(samplesBetween(B, arrived + 15, left - 0.5)) do
        lu.assertTrue(s.speed < 0.05, string.format("B moves at t=%.1f: %.2f m/s", s.t, s.speed))
        lu.assertEquals(s.ahead, 1, string.format("at t=%.1f B waits for A", s.t))
        lu.assertTrue(s.gap >= s.requiredGap - 1e-6, string.format("t=%.1f: gap %.2f m", s.t, s.gap))
        lu.assertTrue(s.gap <= s.requiredGap + 1.5, string.format("t=%.1f: gap %.2f m, %.2f asked", s.t, s.gap,
                s.requiredGap))
        standing = standing + 1
    end
    lu.assertTrue(standing >= 20, "B stood behind A: " .. standing .. " samples")
    -- B has not arrived while A is there; it moves up once A leaves and arrives at the marker after it
    lu.assertEquals(B.arrivals[1].marker, "Grain-silo-unload")
    lu.assertTrue(B.arrivals[1].t > left, string.format("B arrived at %.1f, A left at %.1f", B.arrivals[1].t, left))
    local movedAt
    for _, s in ipairs(samplesBetween(B, left, math.huge)) do
        if s.speed > 0.3 then movedAt = s.t break end
    end
    lu.assertNotNil(movedAt, "B moved up")
    lu.assertTrue(movedAt - left < 5, string.format("B moved up %.1f s after A left", movedAt - left))
end

--- A arrives at Grain-silo-unload (it stood 100 m before it, on the way from Silo-Raps) and waits `dwell` s; its next
--- marker `to`
local function arriveAndGoOn(to, dwell)
    local g = real()
    local way = AD.findRoute(g, marker(g, "Silo-Raps"), marker(g, "Grain-silo-unload")).nodes
    local at, prev = before(g, way, 100)
    local r = Lab.runMany({ network = SNAPSHOT_REL, maxTime = 60,
                            vehicles = { rig("A", at, prev, { "Grain-silo-unload", to }, { dwell = dwell }) } },
                          { sampleEvery = 0.1 })
    local v = r.vehicles[1]
    lu.assertEquals(v.arrivals[1].marker, "Grain-silo-unload")
    lu.assertNotNil(v.arrivals[1].left, "it drove on")
    lu.assertEquals(v.legs[2].to, to)
    return v, v.arrivals[1].t, v.arrivals[1].left, v.legs[2]
end

--- Scenario: It plans while it waits. Its way on (to Silage, 300 m) is planned in the frames it waits (in slices,
--- several frames), done before the waiting is: it drives on the moment its 10 s are up.
function TestToursAtMarkers:testItPlansItsWayOnWhileItWaits()
    local v, arrived, left, leg = arriveAndGoOn("Silage", 10)
    lu.assertTrue(leg.planFrames >= 2, "planned in slices: " .. leg.planFrames .. " frames")
    lu.assertTrue(leg.planFrames * 0.05 < 10, "and within the 10 s: " .. leg.planFrames .. " frames")
    lu.assertTrue(left >= arrived + 10 - 1e-6 and left <= arrived + 10 + 0.1,
            string.format("it left %.2f s after it arrived", left - arrived))
    for _, s in ipairs(samplesBetween(v, arrived + 0.05, left - 0.05)) do
        lu.assertEquals(s.state, "dwell", string.format("t=%.2f", s.t))
        lu.assertTrue(s.speed < 0.05, string.format("it stands at t=%.2f", s.t))
    end
end

--- ... and drives on when both the waiting and the plan are done: the way to Mehrzweck (1.1 km, round the farm) takes
--- longer to plan (about 8 s of frames) than its 1 s of waiting; it stands until the plan is done, then goes
function TestToursAtMarkers:testItDrivesOnWhenBothTheWaitingAndThePlanAreDone()
    local v, arrived, left, leg = arriveAndGoOn("Mehrzweck", 1)
    lu.assertTrue(left > arrived + 2, string.format("it left %.2f s after it arrived", left - arrived))
    -- the plan was started on arrival: it left in the frame the plan was done
    lu.assertAlmostEquals(left - arrived, leg.planFrames * 0.05, 0.1)
    local planning = 0
    for _, s in ipairs(samplesBetween(v, arrived + 0.05, left - 0.05)) do
        lu.assertTrue(s.speed < 0.05, string.format("it stands at t=%.2f", s.t))
        if s.t < arrived + 1 - 0.05 then
            lu.assertEquals(s.state, "dwell", string.format("t=%.2f", s.t))
        elseif s.t > arrived + 1 + 0.05 then
            lu.assertEquals(s.state, "planning", string.format("t=%.2f", s.t))
            planning = planning + 1
        end
    end
    lu.assertTrue(planning >= 5, "it waited for its plan: " .. planning .. " samples")
end

---------------------------------------------------------------------------------------------------------------------
-- markers it cannot leave

--- every way into marker `name`: the node each route from another marker arrives from
local function waysIn(g, name)
    local to, prevs, seen = marker(g, name), {}, {}
    for _, m in ipairs(g.markers) do
        if m.id ~= to then
            local r = AD.findRoute(g, m.id, to)
            local p = r and r.nodes[#r.nodes - 1]
            if p and not seen[p] then
                seen[p] = true
                prevs[#prevs + 1] = p
            end
        end
    end
    table.sort(prevs)
    return prevs
end

--- Scenario: A marker it cannot leave is not part of a tour. At the dead ends Feld13, Feld12 and Feld 7 AutoDrive's
--- turn rule allows no way out after arriving (however it came in): a rig there finds no route on and stays.
function TestToursAtMarkers:testAtADeadEndMarkerARigFindsNoWayOn()
    local g = real()
    for _, dead in ipairs({ "Feld13", "Feld12", "Feld 7" }) do
        local prevs = waysIn(g, dead)
        lu.assertTrue(#prevs >= 1, dead .. " can be reached")
        for _, prev in ipairs(prevs) do
            local fleet = Fleet.new(g, nil, {})
            local v = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
            local m = fleet:add(1, { vehicle = v, tour = { marker(g, "Grain-silo-unload") }, names = { "Grain-silo-unload" },
                                     at = marker(g, dead), prev = prev })
            fleet:planNow(m)
            local what = dead .. ", come in from node " .. prev
            lu.assertEquals(m.state, "idle", what)
            lu.assertEquals(#m.legs, 0, what)
            lu.assertEquals(m.skipped[1].why, "no route", what)
        end
    end
end

--- ... so no tour goes there: in the scenario files every vehicle can leave each marker of its tour on to the next
--- one, arriving the way its route arrives (from where it starts, round its tour and back to its first marker)
function TestToursAtMarkers:testEveryMarkerOfATourCanBeLeftOnToTheNext()
    local g = real()
    for _, file in ipairs({ "l4-1-echtes-netz-50", "l4-2-hof-10" }) do
        local f = assert(io.open(LAB .. "/challenges/" .. file .. ".json", "rb"))
        local c = Json.decode(f:read("*a"))
        f:close()
        for _, v in ipairs(c.vehicles) do
            lu.assertTrue(#v.tour >= 2, v.name)
            local at, prev = v.route.from, v.route.prev
            for k = 1, #v.tour + 1 do
                local name = v.tour[(k - 1) % #v.tour + 1]
                local r = AD.findRoute(g, at, marker(g, name), { prev = prev })
                lu.assertNotNil(r, string.format("%s %s: no way from node %d (come in from %d) to %s", file, v.name,
                        at, prev, name))
                at, prev = marker(g, name), r.nodes[#r.nodes - 1]
            end
        end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- the chopper on the road

TestChopperOnTheRoad = {}

--- a chopper going north on x = 0 and an oncoming rig on the neighbouring lane `apart` m to the east, the map's
--- lanes (3.0 - 3.5 m apart); header "folded" or not
local function meeting(apart, header)
    local chopper = { name = "chopper", vehicle = "chopper", header = header, speed = 4,
                      sections = { { points = { { x = 0, z = 0 }, { x = 0, z = 120 } } } } }
    local oncoming = { name = "rig", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", speed = 4,
                       sections = { { points = { { x = apart, z = 120 }, { x = apart, z = 0 } } } } }
    return { vehicles = { chopper, oncoming }, maxTime = 120 }
end

--- Scenario: A chopper folds its header on the road. Folded, its header is 3.0 m wide (the 7.5 m header of the field
--- folded), no wider than the chopper itself (3.3 m); in the tours on the network every chopper has it folded.
function TestChopperOnTheRoad:testItsHeaderIsFoldedToThreeMetres()
    local g = real()
    local way = AD.findRoute(g, marker(g, "Silo-Raps"), marker(g, "Grain-silo-unload")).nodes
    local at, prev = before(g, way, 100)
    local r = Lab.runMany({ network = SNAPSHOT_REL, maxTime = 2,
                            vehicles = { { name = "H", vehicle = "chopper", header = "folded", speed = 5,
                                           route = { from = at, prev = prev }, tour = { "Grain-silo-unload" } } } })
    local dims = r.vehicles[1].dims
    lu.assertEquals(dims.headerWidth, 3.0)
    lu.assertEquals(dims.bodyWidth, 3.3)
    lu.assertEquals(Vehicles.chopper({ x = 0, z = 0, yaw = 0 }).headerWidth, 7.5, "unfolded")
    -- its outline: no part wider than 3.3 m
    local outline = Vehicles.chopper({ x = 0, z = 0, yaw = 0 }, { headerWidth = dims.headerWidth }):outline()
    for _, box in ipairs(outline) do lu.assertTrue(box.width <= 3.3 + 1e-9, "a part " .. box.width .. " m wide") end
    -- the scenario files: every chopper on the network has its header folded
    for _, file in ipairs({ "l4-1-echtes-netz-50", "l4-2-hof-10" }) do
        local f = assert(io.open(LAB .. "/challenges/" .. file .. ".json", "rb"))
        local c = Json.decode(f:read("*a"))
        f:close()
        for _, v in ipairs(c.vehicles) do
            if v.vehicle == "chopper" then lu.assertEquals(v.header, "folded", file .. " " .. v.name) end
        end
    end
end

--- folded, it passes an oncoming rig on the neighbouring lane 3.4 m off (the chopper's 3.3 m and the Fendt's 2.9 m:
--- 0.3 m between them) and neither slows down; with the header down (7.5 m) the two could not pass at all
function TestChopperOnTheRoad:testFoldedItPassesOncomingTrafficOnTheNeighbouringLane()
    local c = meeting(3.4, "folded")
    local r = Lab.runMany(c)
    lu.assertTrue(r.passed, failures(r))
    for i, alone in ipairs(c.vehicles) do
        local solo = Lab.runMany({ vehicles = { alone }, maxTime = 120 })
        lu.assertAlmostEquals(r.vehicles[i].metrics.time, solo.vehicles[1].metrics.time, 1e-6, alone.name)
    end
    local down = Lab.runMany(meeting(3.4), { stuckTime = 10 })
    lu.assertTrue(down.stuck, "with its header down they cannot pass: " .. failures(down))
    for _, v in ipairs(down.vehicles) do lu.assertFalse(v.finished, v.name .. " got through") end
end
