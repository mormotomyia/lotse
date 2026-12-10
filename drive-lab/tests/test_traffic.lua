--[[
Traffic: several vehicles at once (stage 2, features/following.feature). Rule A, decided by the user 2026-12-08, holds
for every vehicle at every moment: gap >= 5 m + v x 1 s + v^2 / (2 x its deceleration), the gap measured along its
own way from its front to the first other vehicle's outline in a corridor as wide as itself. Every vehicle publishes
its way (central reservation, 2026-12-06); traffic.Traffic (the mod side) finds who is ahead and gives each driver a
speed cap; Lab.runMany moves them all and checks rule A on its own.
Scale (the user, 2026-12-08): 50 vehicles at once; per frame per vehicle only constant work; the search for who is
ahead goes through a spatial hash of the reservations, level 0 vehicles are checked round-robin, level 1 every frame.
]]
local lu = require("luaunit")
local Lab = require("Lab")
local Traffic = require("traffic.Traffic")
local Vehicles = require("sim.Vehicles")
local Course = require("drive.Course")
local Driver = require("drive.Driver")

local function straight(x, z0, z1)
    return { { points = { { x = x, z = z0 }, { x = x, z = z1 } } } }
end

local function failures(r)
    return table.concat(r.failures, "; ")
end

--- the first sample time at which the vehicle's reference point is at z or beyond
local function timeAt(v, z)
    for _, s in ipairs(v.samples) do
        if s.z >= z then return s.t end
    end
    return math.huge
end

---------------------------------------------------------------------------------------------------------------------
-- the parts

TestTraffic = {}

function TestTraffic:testTheCapIsTheFastestSpeedThatKeepsRuleA()
    lu.assertAlmostEquals(Traffic.requiredGap(0, 3), 5, 1e-9)
    lu.assertAlmostEquals(Traffic.requiredGap(4, 3), 5 + 4 + 16 / 6, 1e-9)
    lu.assertAlmostEquals(Traffic.requiredGap(-4, 3), 5 + 4 + 16 / 6, 1e-9, "backwards the same")
    lu.assertEquals(Traffic.capFor(4, 3), 0)
    lu.assertEquals(Traffic.capFor(5, 3), 0)
    for _, v in ipairs({ 0.5, 2, 4, 11 }) do
        lu.assertAlmostEquals(Traffic.capFor(Traffic.requiredGap(v, 2.5), 2.5), v, 1e-9)
    end
end

--- a traffic with these vehicles ({ vehicle, course points } each), updated once
local function trafficOf(list)
    local t = Traffic.new()
    for _, e in ipairs(list) do
        local course = Course.new(e.sections)
        t:add(e.vehicle, Driver.new(e.vehicle, course, { speed = e.speed or 3 }))
    end
    t:update(0.05)
    return t
end

function TestTraffic:testItFindsWhoIsFirstOnItsWayAheadAndNotWhoIsBesideIt()
    local a = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local b = Vehicles.rig({ x = 0, z = -40, yaw = 0 })
    local c = Vehicles.rig({ x = 8, z = -20, yaw = 0 })     -- beside B's way, 8 m to the left
    local t = trafficOf({ { vehicle = a, sections = straight(0, 0, 100) },
                          { vehicle = b, sections = straight(0, -40, 100) },
                          { vehicle = c, sections = straight(8, -20, 100) } })
    lu.assertNil(t:ahead(1))
    lu.assertEquals(t:ahead(2), 1)
    -- B's front 4 m ahead of its rear axle; A's trailer ends 1.5 + 6 + 5.5 m behind A's rear axle
    lu.assertAlmostEquals(t:gap(2), (0 - 13) - (-40 + 4), 0.3)
    lu.assertAlmostEquals(t:cap(2), Traffic.capFor(23, b.deceleration), 0.6)
    lu.assertNil(t:ahead(3))
    lu.assertNil(t:cap(3))
end

function TestTraffic:testOnlyVehiclesNearItsWayAreLookedAt()
    -- the reservations are in a spatial hash: the search only meets vehicles whose way or outline shares cells with
    -- its own way ahead, not all of them
    local list = {}
    for i = 0, 19 do
        local x = i * 50
        table.insert(list, { vehicle = Vehicles.rig({ x = x, z = 0, yaw = 0 }), sections = straight(x, 0, 200) })
    end
    local t = trafficOf(list)
    lu.assertEquals(t.stats.candidates, 0, "20 lanes 50 m apart: nobody near anybody's way")
    lu.assertEquals(t.stats.checks, 20, "everyone checked once when it joins")
end

function TestTraffic:testLevelZeroIsCheckedRoundRobinLevelOneEveryFrame()
    local list = {}
    for i = 0, 9 do
        local x = i * 50
        table.insert(list, { vehicle = Vehicles.rig({ x = x, z = 0, yaw = 0 }), sections = straight(x, 0, 200) })
    end
    local t = trafficOf(list)
    t.stats.checks = 0
    for _ = 1, 20 do t:update(0.05) end       -- 1 s
    lu.assertEquals(t:level(1), 0)
    lu.assertEquals(t.stats.checks, 10 * 20 / t.params.checkFrames, "each one every checkFrames frames")
    -- a level is only a field: switching it does no work (no allocation, no rebuild)
    t:setLevel(1, 1)
    t.stats.checks = 0
    for _ = 1, 10 do t:update(0.05) end
    lu.assertEquals(t.stats.checks, 9 * 10 / t.params.checkFrames + 10)
end

function TestTraffic:testTheLevelComesFromTheGapWithHysteresis()
    -- enter level 1 below 2x the rule A gap, leave above 3x, at least about 1 s in a level
    local a = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local b = Vehicles.rig({ x = 0, z = -30, yaw = 0, speed = 4 })
    local t = Traffic.new()
    t:add(a, Driver.new(a, Course.new(straight(0, 0, 300)), { speed = 4 }))
    t:add(b, Driver.new(b, Course.new(straight(0, -30, 300)), { speed = 4 }))
    -- B 13 m gap at 4 m/s: rule A asks 11.7 m, below 2x of it
    t:update(0.05)
    lu.assertEquals(t:level(2), 1)
    -- A drives off: the gap grows beyond 3x, but B stays in level 1 for its dwell time first
    a.z = 50
    a.tz = a.tz + 50
    t:update(0.05)
    lu.assertEquals(t:level(2), 1, "the minimum dwell")
    for _ = 1, 25 do t:update(0.05) end
    lu.assertEquals(t:level(2), 0)
end

---------------------------------------------------------------------------------------------------------------------
-- the scenarios of features/following.feature

TestFollowing = {}

local function catchingUp()
    -- the front rig's trailer ends 13 m behind its rear axle, the rear rig's front is 4 m ahead of its: 60 m between
    return { vehicles = {
        { name = "front", vehicle = "rig", sections = straight(0, 0, 200), speed = 2 },
        { name = "rear", vehicle = "rig", sections = straight(0, -77, 120), speed = 4 } }, maxTime = 200 }
end

function TestFollowing:testAFasterVehicleCatchesUpAndStaysBehind()
    -- Scenario: A faster vehicle catches up and stays behind
    local r = Lab.runMany(catchingUp())
    lu.assertTrue(r.passed, failures(r))
    local front, rear = r.vehicles[1], r.vehicles[2]
    lu.assertAlmostEquals(rear.samples[1].gap, 60, 0.3)
    lu.assertTrue(rear.metrics.maxSpeed >= 3.95, "it drove 4 m/s before it caught up")
    -- Then the rear rig slows down to 2 m/s before its gap gets below rule A; it never is closer
    lu.assertTrue(r.metrics.minGapMargin >= 0, string.format("%.2f m below rule A", -r.metrics.minGapMargin))
    -- And it does not hang back much further: at most 3 m more than rule A asks
    local steady = 0
    for i, s in ipairs(rear.samples) do
        local f = front.samples[i]
        if math.abs(s.speed - 2) < 0.05 and math.abs(f.speed - 2) < 0.01 and s.gap then
            steady = steady + 1
            lu.assertTrue(s.gap - s.requiredGap <= 3, string.format("t=%.1f: %.2f m above rule A", s.t,
                    s.gap - s.requiredGap))
            lu.assertEquals(s.ahead, 1)
        end
    end
    lu.assertTrue(steady > 50, "following at 2 m/s for a while: " .. steady .. " samples")
end

function TestFollowing:testTheOneAheadStopsAndTheOneBehindStops5mBehindIt()
    -- Scenario: The one ahead stops; the one behind stops 5 m behind it
    local c = { vehicles = {
        { name = "front", vehicle = "rig", speed = 3,
          sections = { { points = { { x = 0, z = 0 }, { x = 0, z = 50 } } }, { points = { { x = 0, z = 50 }, { x = 0, z = 150 } } } } },
        { name = "rear", vehicle = "rig", sections = straight(0, -30, 120), speed = 3 } }, maxTime = 200 }
    -- the front one's driver stands at the end of its first section until t = 45 s
    local r = Lab.runMany(c, { holds = { [1] = { from = 19, to = 45 } } })
    lu.assertTrue(r.passed, failures(r))
    local front, rear = r.vehicles[1], r.vehicles[2]
    local stood = 0
    for i, s in ipairs(rear.samples) do
        local f = front.samples[i]
        if s.t > 30 and s.t < 45 then
            lu.assertAlmostEquals(f.z, 50, 0.3, "the front one stands at its course's end")
            if math.abs(s.speed) < 0.01 then
                stood = stood + 1
                -- Then the rear rig stops between 5 m and 6 m behind the front one's rear
                local between = (f.tz - 5.5) - (s.z + 4)
                lu.assertTrue(between >= 5 and between <= 6, string.format("%.2f m", between))
                lu.assertTrue(s.gap >= 5 and s.gap <= 6, string.format("the lab's gap %.2f m", s.gap))
            end
        end
    end
    lu.assertTrue(stood > 20, "it stood behind it")
    -- And when the front one drives on again, the rear one follows
    lu.assertTrue(rear.finished and front.finished)
    lu.assertAlmostEquals(rear.samples[#rear.samples].z, 120, 0.3)
end

--- the user's rigs (Fendt 1050 with a Cargos 750) on one straight: A ahead parks at its course's end (z = 100),
--- B behind follows it; B's course ends at bEnd
local function parked(bEnd)
    return { vehicles = {
        { name = "A", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", speed = 2,
          sections = straight(0, 60, 100) },
        { name = "B", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", speed = 4,
          sections = straight(0, 0, bEnd) } }, maxTime = 120 }
end

--- B stood 5 m to 6 m behind A's trailer, as the lab measures it and on the straight itself
local function assertStoodBehindTheParkedOne(r)
    lu.assertEquals(#r.metrics.breaches, 0, failures(r))
    for _, f in ipairs(r.failures) do lu.assertNotStrContains(f, "touched") end
    local a, b = r.vehicles[1], r.vehicles[2]
    local trailerRear = a.dims.trailerRear
    local last, lastA = b.samples[#b.samples], a.samples[#a.samples]
    lu.assertTrue(a.finished, "A parked at its end")
    lu.assertTrue(math.abs(last.speed) < 0.01, "B stands")
    lu.assertEquals(last.ahead, 1, "the parked one is still ahead of it")
    lu.assertTrue(last.gap >= 5 and last.gap <= 6, string.format("the lab's gap %.2f m", last.gap))
    local between = (lastA.tz - trailerRear) - (last.z + b.dims.tractorFront)
    lu.assertTrue(between >= 5 and between <= 6, string.format("%.2f m", between))
end

function TestFollowing:testAParkedVehicleStaysAnObstacleForTheOneWhoseWayGoesOnPastIt()
    -- Scenario: The one ahead stops; the one behind stops 5 m behind it (the one ahead parks at its course's end,
    -- the one behind's course goes on past it: found end to end by the page, 2026-12-08)
    local r = Lab.runMany(parked(200))
    assertStoodBehindTheParkedOne(r)
    lu.assertFalse(r.vehicles[2].finished, "it cannot get past")
end

function TestFollowing:testAParkedVehicleJustBeyondTheEndOfMyCourseIsOnMyWay()
    -- Scenario: The one ahead stops; the one behind stops 5 m behind it (the harsh case: the one behind's course
    -- ends where its front would come within 2 m of the parked trailer; its way goes on past its course's end as far
    -- as its front reaches, so rule A stops it 5 m before it)
    local probe = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local aRear = 100 - probe.hitchOffset - probe.drawbarLength - probe.trailerRear
    local r = Lab.runMany(parked(aRear - 2 - probe.tractorFront))
    assertStoodBehindTheParkedOne(r)
end

--- waves: x = 5 (1 - cos(2 pi (z - 20) / 50)) for 20 <= z <= 170 (three waves, smallest radius 12.7 m), else 0
local function waves(z0, z1)
    local pts = {}
    for z = z0, z1 do
        local x = 0
        if z > 20 and z < 170 then x = 5 * (1 - math.cos(2 * math.pi * (z - 20) / 50)) end
        table.insert(pts, { x = x, z = z })
    end
    return { { points = pts } }
end

function TestFollowing:testAConvoyOfThreeThroughWaves()
    -- Scenario: A convoy of three through waves (the placeholder rig, the chopper, the user's Fendt with its Cargos)
    local c = { vehicles = {
        { name = "rig", vehicle = "rig", sections = waves(0, 190), speed = 3 },
        { name = "chopper", vehicle = "chopper", sections = waves(-25, 160), speed = 5 },
        { name = "fendt", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", sections = waves(-45, 135),
          speed = 6 } }, maxTime = 300 }
    local r = Lab.runMany(c)
    lu.assertTrue(r.passed, failures(r))
    -- Then no one is closer to the one ahead than rule A allows, in the bends too
    lu.assertTrue(r.metrics.minGapMargin >= 0)
    for k = 2, 3 do
        local inBend, held = 0, 0
        for _, s in ipairs(r.vehicles[k].samples) do
            if s.ahead == k - 1 then
                if math.abs(s.x) > 2 then inBend = inBend + 1 end
                if s.gap - s.requiredGap < 3 then held = held + 1 end
            end
        end
        lu.assertTrue(inBend > 20, r.vehicles[k].name .. " followed through the bends")
        lu.assertTrue(held > 20, r.vehicles[k].name .. " was held back by the one ahead")
    end
end

--- two ways joining into one: the main way straight north on x = 0; the side way from x = -30 north, an S-bend
--- from z = -40 to z = 20 onto x = 0, then north
local function sideWay(z0, z1)
    local pts = {}
    for z = z0, -40 do table.insert(pts, { x = -30, z = z }) end
    for z = -39, 20 do table.insert(pts, { x = -30 + 15 * (1 - math.cos(math.pi * (z + 40) / 60)), z = z }) end
    for z = 21, z1 do table.insert(pts, { x = 0, z = z }) end
    return { { points = pts } }
end

local function mergeCase(mainStart, sideStart, mainFirst)
    local c = { vehicles = {
        { name = "main", vehicle = "rig", sections = straight(0, mainStart, mainFirst and 150 or 100), speed = 4 },
        { name = "side", vehicle = "rig", sections = sideWay(sideStart, mainFirst and 100 or 150), speed = 4 } },
        maxTime = 200 }
    local r = Lab.runMany(c)
    lu.assertTrue(r.passed, failures(r))     -- (rule A all the time, and touching fails)
    local first, second = mainFirst and 1 or 2, mainFirst and 2 or 1
    -- Then the earlier one goes first
    local tFirst, tSecond = timeAt(r.vehicles[first], 30), timeAt(r.vehicles[second], 30)
    lu.assertTrue(tFirst < tSecond, string.format("%.1f s, %.1f s", tFirst, tSecond))
    -- and the other falls in behind it with the gap of rule A
    local yielded, behind = false, 0
    for _, s in ipairs(r.vehicles[second].samples) do
        if s.yieldTo == first then yielded = true end
        if s.ahead == first and s.z > 25 then behind = behind + 1 end
    end
    lu.assertTrue(yielded, "it held back at the merge for the first")
    lu.assertTrue(behind > 20, "it follows the first on the joined way")
    for _, f in ipairs(r.failures) do lu.assertNotStrContains(f, "touched") end
end

function TestFollowing:testTwoWaysMergeTheFirstAtTheMergePointGoesFirst()
    -- Scenario: Two ways merge: the first at the merge point goes first (the one on the main way is earlier)
    mergeCase(-70, -90, true)
end

function TestFollowing:testTwoWaysMergeTheOneFromTheSideIsEarlier()
    -- Scenario: Two ways merge: the first at the merge point goes first (this time the one from the side)
    mergeCase(-105, -70, false)
end

--- a way that joins x = 0 from the side `side` (-1 left, +1 right) at a shallow angle: x = 25 side (1 + cos(pi z /
--- 100)) / 2 up to z = 100, then on along x = 0 to z1
local function shallowWay(side, z0, z1)
    local pts = {}
    for z = z0, z1 do
        local x = z < 100 and 25 * side * (1 + math.cos(math.pi * math.max(z, 0) / 100)) / 2 or 0
        table.insert(pts, { x = x, z = z })
    end
    return { { points = pts } }
end

function TestFollowing:testTwoWaysMergeAtAShallowAngleNearlyAtOnce()
    -- Scenario: Two ways merge: the first at the merge point goes first (a Y at a shallow angle, the user's rigs,
    -- one only 1 m nearer: as the page's challenge l2-4b). The first one's trailer slides into the joined way from
    -- the side; the other one keeps to its stop line until the first one is past the merge point with all of it.
    local c = { vehicles = {
        { name = "A", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", sections = shallowWay(-1, 0, 260),
          speed = 3 },
        { name = "B", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", sections = shallowWay(1, -1, 238),
          speed = 3 } }, maxTime = 200 }
    local r = Lab.runMany(c)
    lu.assertTrue(r.passed, failures(r))
    lu.assertTrue(timeAt(r.vehicles[1], 120) < timeAt(r.vehicles[2], 120), "A first")
end

function TestFollowing:testAQueueAtACrossingDoesNotLock()
    -- Scenario: Two ways merge: the first at the merge point goes first (crossing ways, one of them with a queue;
    -- found in the load test, 2026-12-08). N2 is quicker to the crossing than X, but it queues behind N1, and N1
    -- waits for X: one blocked before the crossing cannot go first, or all three wait for each other for ever.
    local c = { vehicles = {
        { name = "X", vehicle = "rig", sections = { { points = { { x = -40, z = 0 }, { x = 120, z = 0 } } } }, speed = 3,
          start = { x = -40, z = 0, yaw = math.pi / 2, speed = 3 } },
        { name = "N1", vehicle = "rig", sections = straight(0, -20, 140), speed = 3, startDelay = 30 },
        { name = "N2", vehicle = "rig", sections = straight(0, -55, 110), speed = 6,
          start = { x = 0, z = -55, yaw = 0, speed = 6 } } }, maxTime = 200 }
    local r = Lab.runMany(c)
    lu.assertTrue(r.passed, failures(r))
end

function TestFollowing:testAVehicleBesideTheWayIsNoOneToBrakeFor()
    -- Scenario: A vehicle beside the way is no one to brake for (8 m apart; the faster one passes the other)
    local slow = { name = "slow", vehicle = "rig", sections = straight(0, 0, 100), speed = 3 }
    local fast = { name = "fast", vehicle = "rig", sections = straight(8, -10, 100), speed = 4 }
    local r = Lab.runMany({ vehicles = { slow, fast }, maxTime = 200 })
    lu.assertTrue(r.passed, failures(r))
    for _, v in ipairs(r.vehicles) do
        for _, s in ipairs(v.samples) do
            lu.assertNil(s.ahead, v.name .. " found someone ahead")
            lu.assertNil(s.cap, v.name .. " was capped")
        end
    end
    -- Then neither slows down because of the other: as fast as each alone
    for i, alone in ipairs({ slow, fast }) do
        local solo = Lab.runMany({ vehicles = { alone }, maxTime = 200 })
        lu.assertAlmostEquals(r.vehicles[i].metrics.time, solo.vehicles[1].metrics.time, 1e-6)
    end
end

-- Proposed rule (lesson 4, the user's roads have their two lanes only 3.0 - 3.5 m apart): an oncoming vehicle on its
-- own lane is no one to brake for as long as its outline stays out of my own width (the 0.5 m side margin of rule A's
-- corridor is not for oncoming traffic); it is on my way once it is in my own width.
local function oncoming(apart, x0)
    local north = { name = "north", vehicle = "rig", tractor = "fendt1050", trailer = "cargos760",
                    sections = straight(0, 0, 120), speed = 4 }
    local south = { name = "south", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                    sections = { { points = { { x = apart, z = x0 or 120 }, { x = apart, z = 0 } } } }, speed = 4 }
    return { vehicles = { north, south }, maxTime = 120 }
end

function TestFollowing:testAnOncomingVehicleOnTheNeighbouringLaneIsNoOneToBrakeFor()
    -- the map's lanes 3.2 m apart: a Fendt 1050 is 2.9 m wide, 0.3 m between them as they pass
    local c = oncoming(3.2)
    local r = Lab.runMany(c)
    lu.assertTrue(r.passed, failures(r))
    -- neither slows down because of the other: as fast as each alone
    for i, alone in ipairs(c.vehicles) do
        local solo = Lab.runMany({ vehicles = { alone }, maxTime = 120 })
        lu.assertAlmostEquals(r.vehicles[i].metrics.time, solo.vehicles[1].metrics.time, 1e-6)
    end
end

function TestFollowing:testAnOncomingVehicleInMyOwnWidthIsOnMyWay()
    -- 2.5 m apart: they would touch; both stop with rule A's gap
    local r = Lab.runMany(oncoming(2.5), { stuckTime = 10 })
    lu.assertEquals(#r.metrics.breaches, 0, failures(r))
    for _, f in ipairs(r.failures) do lu.assertNil(f:find("touched", 1, true), f) end
    lu.assertTrue(r.stuck)
end

function TestFollowing:testTheLabCatchesABreachOfRuleA()
    -- Scenario: The lab catches a breach of rule A (a run with the traffic switched off: the rear one drives into the
    -- front one)
    local r = Lab.runMany(catchingUp(), { traffic = false })
    lu.assertFalse(r.passed)
    local text = failures(r)
    lu.assertStrContains(text, "vehicle rear at t=")
    lu.assertStrMatches(r.failures[1], "vehicle rear at t=%d+%.%d s: gap %-?%d+%.%d+ m < %d+%.%d+ m")
    lu.assertStrContains(text, "touched")
    local b = r.metrics.breaches[1]
    lu.assertEquals(b.vehicle, "rear")
    lu.assertTrue(b.gap < b.required)
    lu.assertTrue(r.metrics.minGapMargin < 0)
end

---------------------------------------------------------------------------------------------------------------------
-- the load: 50 vehicles at once (the user, 2026-12-08: 20 at least, 50 the aim)

TestTrafficLoad = {}

--- 40 vehicles on a loop road (radius 200 m, every 5th a chopper, speeds 3 to 6 m/s: they catch up), 10 on two
--- straight ways crossing it and each other
local function loadChallenge()
    local R, n = 200, 40
    local vehicles = {}
    for i = 0, n - 1 do
        local a0 = 2 * math.pi * i / n
        local pts = {}
        for k = 0, 400 do
            local a = a0 + k / R                -- 1 m steps, anticlockwise seen from above (facing +z the left is +x)
            table.insert(pts, { x = R * math.cos(a), z = R * math.sin(a) })
        end
        local chopper = i % 5 == 0
        table.insert(vehicles, { name = "loop" .. i, vehicle = chopper and "chopper" or "rig",
                                 tractor = (not chopper and i % 2 == 1) and "fendt1050" or nil,
                                 trailer = (not chopper and i % 2 == 1) and "cargos750" or nil,
                                 sections = { { points = pts } }, speed = 3 + (i * 7) % 4 })
    end
    for i = 0, 4 do
        local d = 260 + 45 * i
        table.insert(vehicles, { name = "east" .. i, vehicle = "rig", sections = { { points = {
            { x = -d, z = 5 }, { x = 400, z = 5 } } } }, speed = 5 })
        table.insert(vehicles, { name = "north" .. i, vehicle = "rig", sections = { { points = {
            { x = 5, z = -d }, { x = 5, z = 400 } } } }, speed = 5 })
    end
    return { vehicles = vehicles, maxTime = 40 }
end

function TestTrafficLoad:testFiftyVehiclesWithinTheModsTimeBudget()
    -- the mod's time per frame (Traffic and the drivers, not the physics), on autopilot in the lab; the natural run
    -- judged in full (rule A for all 50, touching)
    local natural = Lab.runMany(loadChallenge(), { timing = true })
    -- the timings: the best of two runs each (the machine's other work makes a single timing noisy)
    local function best(opts)
        local b
        for _ = 1, 2 do
            local t = Lab.runMany(loadChallenge(), opts).metrics.modTime
            if b == nil or t.perFrame < b.perFrame then b = t end
        end
        return b
    end
    local m = best({ timing = true, judge = "light" })
    local m0 = best({ timing = true, judge = "light", trafficParams = { maxLevel = 0 } })
    print(string.format("\n  50 vehicles: %.3f ms per frame (%.1f in level 1 on average, %.0f checks per frame); " ..
            "all in level 0: %.3f ms; level 1's work %.3f ms", m.perFrame, m.level1, m.checksPerFrame,
            m0.perFrame, m.perFrame - m0.perFrame))
    lu.assertTrue(m.level1 >= 3, "some of them are attentive")
    lu.assertTrue(m0.perFrame <= 0.5, string.format("level 0 for all 50: %.3f ms per frame > 0.5 ms", m0.perFrame))
    lu.assertTrue(m.perFrame - m0.perFrame <= 0.5, string.format("level 1's work %.3f ms > 0.5 ms",
            m.perFrame - m0.perFrame))
    lu.assertTrue(m.perFrame <= 1, string.format("%.3f ms per frame > 1 ms", m.perFrame))
    lu.assertEquals(#natural.metrics.breaches, 0, "rule A")
    lu.assertTrue(natural.metrics.minGapMargin >= 0)
    for _, f in ipairs(natural.failures) do
        lu.assertNotStrContains(f, "touched")
    end
end

function TestTrafficLoad:testASwitchStormCostsNothing()
    -- every frame all 50 change level (0 <-> 1): the frame costs no more than with the same number of vehicles
    -- staying in level 1
    local function run(storm)
        return Lab.runMany(loadChallenge(), { timing = true, judge = "light", beforeTraffic = function(frame, traffic)
            for id = 1, traffic:count() do
                if storm then
                    traffic:setLevel(id, traffic:level(id) == 1 and 0 or 1)
                else
                    traffic:setLevel(id, id % 2)
                end
            end
        end })
    end
    run(false)          -- (warm up)
    -- the machine's other work makes single timings noisy: the best of three of each, taken in turns
    local steady, storm
    for _ = 1, 3 do
        local a, b = run(false).metrics.modTime, run(true).metrics.modTime
        if steady == nil or a.perFrame < steady.perFrame then steady = a end
        if storm == nil or b.perFrame < storm.perFrame then storm = b end
    end
    print(string.format("\n  switch storm: %.3f ms per frame (%.1f in level 1), steady %.3f ms (%.1f in level 1)",
            storm.perFrame, storm.level1, steady.perFrame, steady.level1))
    lu.assertTrue(storm.perFrame <= steady.perFrame * 1.25 + 0.02,
            string.format("storm %.3f ms, steady %.3f ms", storm.perFrame, steady.perFrame))
end
