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

function TestTraffic:testWhoGivesWayWaitsBeforeItsBend()
    -- down the lane at x = 25.75, from z = 0 on off it in a bend to -x; against it, on the lane at x = 20.3, the other one
    local points = { { x = 25.75, z = 50 } }
    for a = 0, 90, 5 do
        points[#points + 1] = { x = 25.75 - 12 * (1 - math.cos(math.rad(a))), z = -12 * math.sin(math.rad(a)) }
    end
    points[#points + 1] = { x = -30, z = -12 }
    local function stopsAt(team)
        local a = Vehicles.rig({ x = 25.75, z = 22, yaw = math.pi })
        local b = Vehicles.rig({ x = 20.3, z = -40, yaw = 0, speed = 6 })
        a.speed, b.speed = 3, 6
        local t = Traffic.new()
        t:add(a, Driver.new(a, Course.new({ { points = points } }), { speed = 3 }))
        t:add(b, Driver.new(b, Course.new(straight(20.3, -40, 100)), { speed = 6 }))
        if team then t:setTeam({ 1 }); t:setTeam({ 2 }) end
        t:update(0.05)
        lu.assertEquals(t:yieldTo(1), 2)
        return 22 - (t:gap(1) - 5)              -- (z of its rear axle where it would stand, along its way)
    end
    -- on the road, as ever: rule A's gap before the place they cross, here in its bend
    local inBend = stopsAt(false)
    lu.assertTrue(inBend < -1, inBend)
    -- on a field: before the bend begins, and no further back than that takes
    local before = stopsAt(true)
    lu.assertTrue(before >= -1 and before < inBend + 15, before)
end

function TestTraffic:testTheStopLineStaysUntilTheFirstOneIsPast()
    local t = setmetatable({ params = Traffic.DEFAULTS, time = 10, pairs = {} }, { __index = Traffic })
    local function rig(id, s, speed) return { id = id, s = s, front = 3, back = 14, decel = 2, vehicle = { speed = speed }, run = {} } end
    local waits, first = rig(1, 50, 0), rig(2, 40, 3.8)
    -- the first one turns in front of it: they meet 60 m on its own way, 50 m on the first one's
    lu.assertEquals(t:priority(waits, first, 60, 50), 2)
    lu.assertEquals(t:lineFor(waits, first, 60), 60)
    -- its front is past there, what is left of its way meets the other one further on: the line stays
    first.s, t.time = 55, 14
    lu.assertEquals(t:priority(waits, first, 66, 60), 2)
    lu.assertEquals(t:lineFor(waits, first, 66), 60)
    -- all of it is past there: on to where they meet next
    first.s, t.time = 65, 17
    lu.assertEquals(t:priority(waits, first, 72, 70), 2)
    lu.assertEquals(t:lineFor(waits, first, 72), 72)
    -- nearer than before: at once
    t.time = 17.1
    lu.assertEquals(t:priority(waits, first, 70, 69), 2)
    lu.assertEquals(t:lineFor(waits, first, 70), 70)
end

-- Scenario: The compactor is in the silo, its way unknown (features/bunker_silo.feature)
function TestTraffic:testAVehicleWhoseWayNobodyKnows()
    -- a rig down x = 0 towards +z; another one, its way known to itself only, crosses 40 m ahead from -x
    local function setup(at, unknown, reverse)
        local a = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
        local c = Vehicles.rig({ x = at, z = reverse and -40 or 40, yaw = math.pi / 2 })
        a.speed, c.speed = reverse and -2 or 3, 3
        local t = Traffic.new()
        local own = reverse and { { reverse = true, points = { { x = 0, z = a.tz }, { x = 0, z = -100 } } } } or straight(0, 0, 100)
        t:add(a, Driver.new(a, Course.new(own), { speed = 3, reverseSpeed = 2 }))
        t:add(c, Driver.new(c, Course.new({ { points = { { x = at, z = c.z }, { x = 80, z = c.z } } } }), { speed = 3 }),
              { unknown = unknown })
        t:update(0.05)
        return t
    end
    -- known, their ways cross ahead: one of them waits for the other there
    lu.assertEquals(setup(-20, false):yieldTo(1), 2)
    -- unknown: only where it is counts, and it is not on the way yet
    local t = setup(-20, true)
    lu.assertNil(t:yieldTo(1))
    lu.assertNil(t:ahead(1))
    -- its body on the way ahead: rule A to it, front to rear
    t = setup(0, true)
    lu.assertEquals(t:ahead(1), 2)
    lu.assertTrue(t:gap(1) > 30 and t:gap(1) < 40, t:gap(1))
    -- backwards the same, from the wagon's rear on
    t = setup(0, true, true)
    lu.assertEquals(t:ahead(1), 2)
    lu.assertTrue(t:gap(1) > 15 and t:gap(1) < 40, t:gap(1))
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

--- along a lane at `z` towards +x, from x = `from` on, then round a bend (radius r) onto x = 0, towards -z to zEnd: into a gate
local function intoTheGate(z, from, r, zEnd)
    local pts = { { x = from, z = z } }
    for a = 0, 90, 5 do
        pts[#pts + 1] = { x = r * (math.sin(math.rad(a)) - 1), z = z + r * (math.cos(math.rad(a)) - 1) }
    end
    pts[#pts + 1] = { x = 0, z = zEnd }
    return { { points = pts } }
end

function TestFollowing:testTwoLanesIntoOneGateOneAfterTheOther()
    -- (the second one's lane is the outer one: its way comes to the gate beside the first one's wagon)
    for _, behind in ipairs({ 26, 34, 42 }) do
        local function rig(name, sections)
            return { name = name, vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", sections = sections,
                     speed = 25 / 3.6, lateralAcceleration = 1 }
        end
        local r = Lab.runMany({ maxTime = 100, vehicles = { rig("A", intoTheGate(-3.6, -60, 10, -120)),
                                                            rig("B", intoTheGate(0, -60 - behind, 12, -80)) } })
        lu.assertTrue(r.passed, behind .. " m: " .. failures(r))
    end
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
-- the load: 50 vehicles at once (the user, 2026-12-08: 20 at least, 50 the aim). The mod's time per frame for this
-- load (level 0, level 1's work, the total, a switch storm) is measured in tests/bench_traffic.lua
-- (luajit drive-lab/tests/bench.lua), not here: a busy machine must not turn the suite red.

TestTrafficLoad = {}

local loadChallenge = dofile(LAB .. "/tests/fixture_traffic_load.lua")

function TestTrafficLoad:testFiftyVehiclesKeepRuleAAndNoOneTouches()
    -- on autopilot in the lab, judged in full (rule A for all 50, touching)
    local natural = Lab.runMany(loadChallenge(), { timing = true })
    lu.assertTrue(natural.metrics.modTime.level1 >= 3, "some of them are attentive")
    lu.assertEquals(#natural.metrics.breaches, 0, "rule A")
    lu.assertTrue(natural.metrics.minGapMargin >= 0)
    for _, f in ipairs(natural.failures) do
        lu.assertNotStrContains(f, "touched")
    end
end
