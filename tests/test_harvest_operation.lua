--[[
HarvestOperation: what is decided per frame on one field. Here: what every unloader learns about the traffic
around it, and where unloaders that are not needed wait (features/field_logistics.feature).
The closed loop on a whole field is tests/sim/LogisticsSim.lua.
]]
local lu = require("luaunit")
for _, f in ipairs({ "course/CourseGeometry", "course/HeadlandPlan", "course/CourseCoverage", "course/ConflictChecker",
                     "course/FieldCourse", "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath",
                     "drive/HarvesterDriver", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "drive/PathFollower", "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam",
                     "harvest/FieldCoordinator", "harvest/FillRateEstimator", "harvest/UnloaderCoordinator",
                     "harvest/FieldLogistics", "harvest/ParkingLot", "harvest/NarrowPassages", "harvest/ApproachStrategies", "harvest/UnloaderDriver", "harvest/StuckWatch",
                     "harvest/HarvestOperation" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end

local W, H = 300, 150
local BOUNDARY = { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = 0, z = H } }

local function newOperation(extra)
    local courses = assert(FieldCourse.generate({ boundary = BOUNDARY, workingWidth = 7.5, headerWidth = 7.5,
                                                  nVehicles = 2, nHeadlands = 2, turningRadius = 3.5 }))
    local params = { team = { driver = { turningRadius = 3.5 } }, nav = {}, unloaders = { "A", "B", "C" },
                     boundary = BOUNDARY, headlandWidth = 15 }
    for k, v in pairs(extra or {}) do
        params[k] = v
    end
    return HarvestOperation.new(courses, params)
end

local function chopperAt(id, x, z, finished)
    return { id = id, x = x, z = z, dirX = 1, dirZ = 0, speed = 3, fillRate = 0, finished = finished or false }
end

local function vehicle(key, x, z, speed)
    return { key = key, pose = { x = x, z = z, dirX = 0, dirZ = 1, speed = speed or 0 } }
end

TestHarvestOperation = {}

function TestHarvestOperation:testDefaults()
    local d = HarvestOperation.DEFAULTS
    lu.assertEquals(d.obstacleRadius, 3.5)       -- a 3 m wide unloader passes a waiting one at about 5 m
    lu.assertEquals(d.waitingSpacing, 20)
    lu.assertEquals(d.chopperClearance, 15)      -- a waiting spot on the headland and a working chopper
end

function TestHarvestOperation:testEveryUnloaderKnowsWhoStandsForWhom()
    local op = newOperation()
    local a, b = op:getDriver("A"), op:getDriver("B")
    a.state, b.state = "toSilo", "toWaiting"
    b.blocked = { id = "A", time = 1 }
    b.givingWay = { id = "A", untilTime = 100 }
    local vehicles = { vehicle("c1", 10, 20, 3), vehicle("A", 0, 0), vehicle("B", 0, 9), vehicle("C", 50, -3) }
    local traffic = op:trafficFor("A", vehicles)
    lu.assertEquals(#traffic, 2, "only the vehicles near it")
    local byId = {}
    for _, t in ipairs(traffic) do byId[t.id] = t end
    lu.assertNil(byId.A, "not itself")
    lu.assertEquals(byId.B.blockedBy, "A")
    lu.assertEquals(byId.B.givingWayTo, "A")
    lu.assertEquals(byId.B.priority, b:priority())
    lu.assertEquals(byId.B.z, 9)
    lu.assertEquals(byId.c1.speed, 3)
    lu.assertNil(byId.c1.blockedBy)
    -- a chopper is longer: more room (1 m between the outlines of a standing chopper and an unloader)
    lu.assertEquals(byId.c1.clearance, HarvestOperation.DEFAULTS.chopperYieldClearance)
    lu.assertEquals(byId.c1.radius, HarvestOperation.DEFAULTS.chopperObstacleRadius)
    lu.assertNil(byId.B.clearance)
end

function TestHarvestOperation:testOneListOfNarrowPassagesForTheField()
    -- the unloaders ask it before they drive into a passage only one unloader wide (single-lane bridge)
    local op = newOperation()
    lu.assertNotNil(op.passages)
    lu.assertTrue(op.passages:request("A", { cells = {} }, 1))
end

function TestHarvestOperation:testAChopperCountsWithItsHeader()
    -- measured (300 x 150, v38): an unloader planned its way round a circle about the standing chopper's pose and
    -- drove into the header 6 m ahead of it, backed off and did it again, for 45 minutes. The chopper's entry is
    -- the middle of body and header, its circle reaches past the header's corners.
    local d = HarvestOperation.DEFAULTS
    lu.assertEquals(d.chopperFront, 6.2)        -- tests/sim/Bodies.lua: header front
    lu.assertEquals(d.chopperRear, 4)           -- body rear
    lu.assertEquals(d.chopperHalfWidth, 3.75)   -- header
    local op = newOperation()
    local traffic = op:trafficFor("A", { vehicle("c1", 0, 20), vehicle("A", 0, 0) })
    local c = traffic[1]
    lu.assertEquals(c.id, "c1")
    lu.assertAlmostEquals(c.x, 0, 1e-9)
    lu.assertAlmostEquals(c.z, 21.1, 1e-9)
    local corner = math.sqrt(5.1 ^ 2 + 3.75 ^ 2)
    lu.assertTrue(c.radius >= corner + 0.5, "planning: the planner keeps half the unloader's width more")
    lu.assertTrue(c.clearance >= corner + 1.5 + 0.5, "stopping: its own half width and a margin")
end

function TestHarvestOperation:testAStandingChopperIsAnObstacleForPlanning()
    -- measured (v46): an unloader planned a turn right behind the standing chopper and hit it. Its circle covers
    -- the chopper (header corners 6.3 m from its middle); a bigger one (room for the unloader's front all round)
    -- left a full unloader 10 m behind it no room to turn (field_logistics.feature): the front is the driver's
    -- business, along its way (UnloaderDriver.conflict, yieldFront).
    local d = HarvestOperation.DEFAULTS
    local op = newOperation()
    local function chopperObstacle(speed)
        local _, obstacles = op:trafficFor("A", { vehicle("c1", 0, 20, speed), vehicle("A", 0, 0) })
        for _, o in ipairs(obstacles) do
            if o.id == "c1" then return o end
        end
    end
    local o = chopperObstacle(0)
    lu.assertNotNil(o)
    lu.assertAlmostEquals(o.z, 21.1, 1e-9)
    lu.assertTrue(o.r >= math.sqrt(5.1 ^ 2 + 3.75 ^ 2) + 0.5, "the whole chopper")
    lu.assertTrue(o.r + 1.5 <= 10 - 1.1, "an unloader 10 m behind it (its pose) has room to turn away")
    -- a moving one is not: it will be elsewhere
    lu.assertNil(chopperObstacle(3))
end

function TestHarvestOperation:testTrafficOnlyContainsTheVehiclesNearIt()
    -- decided by the user: no all-pairs work per frame; an unloader only learns about vehicles within trafficRadius
    lu.assertEquals(HarvestOperation.DEFAULTS.trafficRadius, 30)
    local op = newOperation()
    op:indexVehicles({ vehicle("A", 0, 0), vehicle("B", 29, 0), vehicle("C", 31, 0), vehicle("c1", -20, 20),
                       vehicle("c2", 500, 500) })
    local ids = {}
    for _, t in ipairs(op:trafficFor("A")) do ids[#ids + 1] = t.id end
    table.sort(ids)
    lu.assertEquals(ids, { "B", "c1" })
end

function TestHarvestOperation:testWhoIsAskedToMakeRoom()
    -- an unloader that another one near it stands for (or gives way to)
    local op = newOperation()
    op:getDriver("B").blocked = { id = "A", time = 5 }
    op:getDriver("C").givingWay = { id = "B", untilTime = 1e9 }
    op:getDriver("C").time = 0
    op:indexVehicles({ vehicle("A", 0, 0), vehicle("B", 0, 12), vehicle("C", 0, 60) })
    lu.assertTrue(op:roomWanted("A"))
    lu.assertFalse(op:roomWanted("B"), "C is 48 m away")
    lu.assertFalse(op:roomWanted("C"))
    -- not for an unloader of its own chopper (that one waits behind it anyway)
    op:getDriver("A").chopperId, op:getDriver("B").chopperId = 1, 1
    lu.assertFalse(op:roomWanted("A"))
end

function TestHarvestOperation:testWaitingUnloadersAreKeptClearOfWhenPlanning()
    local op = newOperation()
    op:getDriver("C").state = "waiting"
    op:getDriver("B").state = "toSilo"
    op:getDriver("A").state = "toWaiting"
    local _, obstacles = op:trafficFor("A", { vehicle("A", 0, 0), vehicle("B", 0, 9), vehicle("C", 50, -3) })
    -- all waiting ones, also far away (one list per frame for everybody; its own entry is skipped by the navigator)
    lu.assertEquals(#obstacles, 1)
    lu.assertEquals({ obstacles[1].x, obstacles[1].z, obstacles[1].r, obstacles[1].id }, { 50, -3, 3.5, "C" })
end

function TestHarvestOperation:testBeforeTheHeadlandIsHarvestedUnloadersWaitInTheStrip()
    local op = newOperation({ isHarvested = function() return false end, parking = false })
    local spot = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 4) }, {})
    lu.assertAlmostEquals(spot.z, -2.5, 1e-9)
    lu.assertTrue(spot.anyHeading)
end

function TestHarvestOperation:testOnceTheHeadlandIsHarvestedUnloadersWaitOnIt()
    local op = newOperation({ isHarvested = function() return true end, parking = false })
    local choppers = { chopperAt(1, 150, 40), chopperAt(2, 150, 100) }
    local spot = op:waitingSpotFor(op:getDriver("A"), choppers, {})
    lu.assertTrue(spot.onHeadland)
    lu.assertAlmostEquals(spot.z, 6, 1e-9, "6 m inside the edge: the strip and 4.5 m of headland stay free")
    lu.assertTrue(spot.anyHeading)
    -- the next one: apart from it, and away from the working choppers
    op:getDriver("A").spot = spot
    local second = op:waitingSpotFor(op:getDriver("B"), choppers, {})
    lu.assertTrue(math.sqrt((second.x - spot.x) ^ 2 + (second.z - spot.z) ^ 2) >= 20 - 1e-9)
    for _, c in ipairs(choppers) do
        for _, s in ipairs({ spot, second }) do
            lu.assertTrue(math.sqrt((s.x - c.x) ^ 2 + (s.z - c.z) ^ 2) >= 15 - 1e-9)
        end
    end
end

-- The car park (decided by the user): unloaders that are not called (idle or reserved) wait in a lot, side by side
-- at 45 degrees, each in its own bay. At the junction of the road to the silo (given with the map: params.junctionLot)
-- until the headland along the long side near the junction is harvested; then on that headland. Already parked at
-- the junction it stays there until called.
local JUNCTION = { origin = { x = 100, z = -15 }, along = { x = 0, z = -1 }, inward = { x = 1, z = 0 } }

function TestHarvestOperation:testBeforeTheHeadlandIsHarvestedTheyParkAtTheJunction()
    local op = newOperation({ isHarvested = function() return false end, junctionLot = JUNCTION })
    local choppers = { chopperAt(1, 150, 4) }
    local a = op:waitingSpotFor(op:getDriver("A"), choppers, {})
    local b = op:waitingSpotFor(op:getDriver("B"), choppers, {})
    lu.assertTrue(a.bay)
    lu.assertTrue(a.x > 100 and a.z < -15, "in the lot beside the road to the silo")
    lu.assertNotEquals({ a.x, a.z }, { b.x, b.z }, "each in its own bay")
    lu.assertNil(a.anyHeading, "into its bay forwards: one heading")
    lu.assertAlmostEquals(math.abs(math.sin(a.yaw)), math.sin(math.pi / 4), 1e-9)
end

function TestHarvestOperation:testOnceTheHeadlandThereIsHarvestedTheyParkOnIt()
    local op = newOperation({ isHarvested = function() return true end, junctionLot = JUNCTION })
    local spot = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 60) }, {})
    lu.assertTrue(spot.bay)
    -- inside the field on the headland of the long side nearest the junction (the bottom, z = 0), away from the
    -- row ends
    lu.assertTrue(spot.z > 0 and spot.z < 15, string.format("at (%.1f, %.1f)", spot.x, spot.z))
    lu.assertTrue(spot.x > 15 + 10 and spot.x < W - 15 - 10)
end

function TestHarvestOperation:testABayIsKeptUntilItIsCalledAway()
    local op = newOperation({ isHarvested = function() return false end, junctionLot = JUNCTION })
    local choppers = { chopperAt(1, 150, 4) }
    local a = op:waitingSpotFor(op:getDriver("A"), choppers, {})
    -- the headland is harvested meanwhile: it keeps its bay at the junction
    op.isHarvested = function() return true end
    local again = op:waitingSpotFor(op:getDriver("A"), choppers, {})
    lu.assertEquals({ again.x, again.z }, { a.x, a.z })
    op.time = 10                                -- the field lot is checked again at most every lotCheckEvery s
    op:freeBay("A")
    local onField = op:waitingSpotFor(op:getDriver("A"), choppers, {})
    lu.assertTrue(onField.z > 0, "after it was called away, its next bay is on the field")
end

function TestHarvestOperation:testTheWholeUnloaderStandsInItsBay()
    -- tractor and wagon: unloaderFront m before the pose, unloaderRear m behind it
    local d = HarvestOperation.DEFAULTS
    lu.assertEquals({ d.unloaderFront, d.unloaderRear }, { 4, 12 })
    local op = newOperation({ isHarvested = function() return false end, junctionLot = JUNCTION })
    local s = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 4) }, {})
    local bay = op.junctionLot:bayOf("A")
    local fx, fz = math.sin(s.yaw), math.cos(s.yaw)
    for _, along in ipairs({ d.unloaderFront, -d.unloaderRear }) do
        local x, z = s.x + fx * along, s.z + fz * along
        local fromCentre = (x - bay.x) * fx + (z - bay.z) * fz
        lu.assertTrue(math.abs(fromCentre) <= ParkingLot.DEFAULTS.bayLength / 2 + 1e-9, string.format("%.1f m", fromCentre))
    end
end

function TestHarvestOperation:testAParkedUnloaderIsKeptClearOfAlongItsLengthSoTheBayBesideItIsFree()
    -- a circle round its pose would block the bays beside it (4.5 m apart): circles along tractor and wagon instead
    local op = newOperation()
    local c = op:getDriver("C")
    c.state, c.spot = "waiting", { x = 50, z = 0, yaw = math.pi / 2, bay = true }
    local _, obstacles = op:trafficFor("A", { vehicle("A", 0, 0),
                                              { key = "C", pose = { x = 50, z = 0, dirX = 1, dirZ = 0, speed = 0 } } })
    lu.assertTrue(#obstacles >= 3)
    local function blocked(x, z)
        for _, o in ipairs(obstacles) do
            if (x - o.x) ^ 2 + (z - o.z) ^ 2 < o.r * o.r then return true end
        end
        return false
    end
    -- its whole length is kept clear of (with half another one's width more by the planner)
    for along = -12, 4, 1 do
        lu.assertTrue(blocked(50 + along, 0), "at " .. along)
    end
    -- one in the bay beside it (4.5 m across) keeps half its width clear: 3 m from the line is free
    for along = -12, 4, 1 do
        lu.assertFalse(blocked(50 + along, 3), "beside it at " .. along)
    end
end

function TestHarvestOperation:testABayComesWithItsWayOut()
    -- decided by the user: forwards out of the bay, along the aisle, at the end of the lot round to the road
    local op = newOperation({ isHarvested = function() return false end, junctionLot = JUNCTION })
    local s = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 4) }, {})
    lu.assertNotNil(s.exit)
    lu.assertAlmostEquals(s.exit[1].x, s.x, 1e-9)
    lu.assertAlmostEquals(s.exit[1].z, s.z, 1e-9)
    local e = s.exit[#s.exit]
    -- the lot lies along x = 100 from z = -15 southwards, the road at x < 100: it ends just before the line, facing
    -- the road, beyond the lot's end (from there onto the road is planned like any way)
    lu.assertAlmostEquals(e.x, 100 + HarvestOperation.DEFAULTS.lotExitBefore, 0.5)
    lu.assertAlmostEquals(math.sin(e.yaw), -1, 1e-6, "facing the road")
    lu.assertTrue(e.z < -15 - op.junctionLot:length(), string.format("beyond the end of the lot: z %.1f", e.z))
end

function TestHarvestOperation:testTheFieldLotOnlyWhenItsWayOutIsHarvestedToo()
    -- measured: the bays on the headland were harvested, the ground behind them not: a called unloader stood in its
    -- bay for 26 minutes
    local depth = 20
    local op = newOperation({ isHarvested = function(x, z) return z < depth end, junctionLot = JUNCTION })
    local s = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 60) }, {})
    lu.assertTrue(s.z < 0, "the bays on the field lie on harvested ground, the aisle behind them not: at the junction")
    depth = 40
    op.time = 10                                -- checked again at most every lotCheckEvery s
    op:freeBay("A")
    s = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 60) }, {})
    lu.assertTrue(s.z > 0, "with the aisle harvested: on the field")
end

function TestHarvestOperation:testACalledUnloaderWithoutAWayYetTakesNoBay()
    -- it waits at a waiting spot until it has a way to its chopper; the bays are for those not called
    local op = newOperation({ isHarvested = function() return false end, junctionLot = JUNCTION })
    op.plan = { unloaders = { A = { role = "approaching", chopperId = 1 } }, choppers = {} }
    local spot = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 4) }, {})
    lu.assertNil(spot.bay)
    lu.assertNil(op.junctionLot:bayOf("A"))
    op.plan.unloaders.A.role = "reserved"
    lu.assertTrue(op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 4) }, {}).bay)
end

function TestHarvestOperation:testNoWaitingSpotOnTheHeadlandWhereTheRowsEnd()
    -- the choppers and their unloaders turn on the headland at the ends of the rows (and park there at the end)
    local op = newOperation({ isHarvested = function() return true end, parking = false })
    local ends = {}
    for _, course in ipairs(op.courses) do
        local wps = course.waypoints
        for i, wp in ipairs(wps) do
            if wp.section == "row" and (wps[i - 1] == nil or wps[i - 1].rowIndex ~= wp.rowIndex
                    or wps[i + 1] == nil or wps[i + 1].rowIndex ~= wp.rowIndex) then
                table.insert(ends, wp)
            end
        end
    end
    lu.assertTrue(#ends > 4)
    for _, at in ipairs({ { x = 5, z = 75 }, { x = 295, z = 75 }, { x = 150, z = 5 } }) do
        local spot = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, at.x, at.z) }, {})
        lu.assertTrue(spot.onHeadland)
        for _, e in ipairs(ends) do
            local d = math.sqrt((spot.x - e.x) ^ 2 + (spot.z - e.z) ^ 2)
            lu.assertTrue(d >= 15 + 15 - 1e-6, string.format("%.1f m from the end of a row", d))
        end
    end
end

function TestHarvestOperation:testAWaitingSpotKeepsClearOfAWorkingChopperOnTheHeadland()
    local op = newOperation({ isHarvested = function() return true end, parking = false })
    local spot = op:waitingSpotFor(op:getDriver("A"), { chopperAt(1, 150, 4) }, {})
    lu.assertTrue(spot.onHeadland)
    lu.assertTrue(math.sqrt((spot.x - 150) ^ 2 + (spot.z - 4) ^ 2) >= 15 - 1e-9)
end

function TestHarvestOperation:testTheEventsOfAllVehiclesAreCollectedWithTimeAndVehicle()
    local op = newOperation()
    op.time = 12.5
    op:getDriver("B").onEvent({ kind = "state", from = "waiting", to = "toSilo", why = "full" })
    op:getTeam(1).onEvent({ kind = "escort", from = "beside", to = "behind", why = "no side free" })
    lu.assertEquals(#op.events, 2)
    lu.assertEquals({ op.events[1].t, op.events[1].id, op.events[1].to }, { 12.5, "B", "toSilo" })
    lu.assertEquals({ op.events[2].id, op.events[2].kind, op.events[2].why }, { "H1", "escort", "no side free" })
end

local function poseAt(x, z, dirX, dirZ, speed)
    return { x = x, z = z, dirX = dirX, dirZ = dirZ, speed = speed or 0 }
end

function TestHarvestOperation:testBesideItsChopperItMakesWayForAnotherTeamsUnloaderComingUpBehind()
    -- decided by the user: the one beside its chopper that is in the way of another team's unloader moves in behind
    -- its own chopper, so the other one gets through (seen: A5 beside H2 in H1's lane, A1 coming up behind it to
    -- H1: 0.5 m between them)
    local op = newOperation()
    op.plan = { choppers = { [2] = { activeId = "A" } }, unloaders = {} }
    op:getDriver("A").chopperId, op:getDriver("A").state = 2, "escort"
    op:getDriver("B").chopperId, op:getDriver("B").state = 1, "escort"
    -- chopper 2 drives east along z = 71, A beside it on its left in the lane z = 78.5; B comes up east in that lane
    local input = { choppers = { { pose = poseAt(180, 78.5, 1, 0, 3) }, { pose = poseAt(130, 71, 1, 0, 3) } },
                    unloaders = { A = { pose = poseAt(128, 78.5, 1, 0, 3) }, B = { pose = poseAt(100, 78.5, 1, 0, 5) },
                                  C = { pose = poseAt(0, -20, 0, 1, 0) } } }
    local side, why = op:makeWaySide(2, input)
    lu.assertEquals(side, "right")              -- GIANTS: facing +x the left side is -z, A is at +z
    lu.assertStrContains(why, "B")
    lu.assertStrContains(why, "needs to pass")
    -- B far behind, or not driving, or in another lane: nothing to do
    input.unloaders.B.pose = poseAt(60, 78.5, 1, 0, 5)
    lu.assertNil(op:makeWaySide(2, input))
    input.unloaders.B.pose = poseAt(100, 78.5, 1, 0, 0)
    lu.assertNil(op:makeWaySide(2, input))
    input.unloaders.B.pose = poseAt(100, 90, 1, 0, 5)
    lu.assertNil(op:makeWaySide(2, input))
end

function TestHarvestOperation:testTheChoppersGapIsTheOneRuleTheUnloadersSideRuleFollowsFromIt()
    -- decided by the user: the distance between two choppers is the one rule; a rule for their unloaders is never
    -- stricter. Measured (v17): two choppers on neighbouring rings 49.6 to 53.1 m apart along, the side of the rear
    -- one's unloader blocked within 50 m: it swung between beside and behind seven times in 74 s (a snake line)
    local op = newOperation()
    lu.assertTrue(op.coordinator.p.contestAlong <= op.ringGap - HarvestOperation.DEFAULTS.contestMargin,
            string.format("side blocked within %.0f m, the choppers keep %.0f m", op.coordinator.p.contestAlong, op.ringGap))
    -- given explicitly it stays as given
    lu.assertEquals(newOperation({ coordinator = { contestAlong = 12 } }).coordinator.p.contestAlong, 12)
end

function TestHarvestOperation:testANeighbourParkedInItsBayDoesNotBlockTheWayOut()
    -- measured (v23): a called unloader stood in its bay for 30 minutes "for" the unloader parked in the next bay,
    -- 4.5 m beside its way out (the drivers give way to anything within 5 m of their way); the bays leave room
    -- between them: a parked one counts only with its outline (parkedClearance)
    lu.assertEquals(HarvestOperation.DEFAULTS.parkedClearance, 3.5)
    local op = newOperation()
    local c = op:getDriver("C")
    c.state, c.spot = "waiting", { x = 50, z = 0, yaw = math.pi / 2, bay = true }
    local traffic = op:trafficFor("A", { vehicle("A", 50, 4.5),
                                         { key = "C", pose = { x = 50, z = 0, dirX = 1, dirZ = 0, speed = 0 } } })
    lu.assertEquals(#traffic, 1)
    lu.assertEquals(traffic[1].clearance, 3.5)
end

function TestHarvestOperation:testAStuckChopperSaysSoAndTheUnloaderInItsWayMakesWay()
    -- decided by the user: stuck vehicles must get unstuck; the chopper says "nothing moves here", with the one in
    -- its way; that one (lower priority) makes way
    local op = newOperation()
    local asked
    op:getDriver("A").clearWayFor = function(_, id, p) asked = { id = id, p = p }; return true end
    local function at(x, z) return { pose = { x = x, z = z, dirX = 0, dirZ = 1, speed = 0 } } end
    local input = { choppers = { at(50, 50), at(250, 120) }, unloaders = { A = at(50, 58), B = at(150, -20), C = at(160, -20) } }
    local drive, stand = { speed = 3, allowedToDrive = true, moveForwards = true }, { speed = 0, allowedToDrive = false }
    local out = { choppers = { drive, stand }, unloaders = { A = stand, B = stand, C = stand } }
    for _ = 1, math.ceil(StuckWatch.DEFAULTS.stuckTime / 0.05) + 1 do
        op:watchStuck(0.05, input, out)
    end
    lu.assertNotNil(asked, "A was asked to make way")
    lu.assertEquals(asked.id, "H1")
    lu.assertEquals(asked.p.z, 50)
    local said
    for _, e in ipairs(op.events) do
        if e.kind == "stuck" then said = e end
    end
    lu.assertNotNil(said, "in the event log")
    lu.assertEquals(said.id, "H1")
    lu.assertStrContains(said.why, "A")
end

function TestHarvestOperation:testTheUnloaderForThePipeGoesBeforeTheNextOne()
    -- measured (300 x 150, v51): the unloader called to the pipe found the chopper's next one (also called) standing
    -- in its way; with equal priority the greater id gave way - the one for the pipe -, drove back in, gave way
    -- again, for 45 minutes. The one for the pipe (here C) goes first, the next one (B) makes way.
    local op = newOperation()
    local asked = {}
    for _, id in ipairs({ "B", "C" }) do
        op:getDriver(id).clearWayFor = function(_, other) asked[id] = other; return true end
        op:getDriver(id).state = "following"
    end
    op.plan = { unloaders = { B = { role = "approaching", chopperId = 1 }, C = { role = "active", chopperId = 1 } } }
    local function at(x, z) return { pose = { x = x, z = z, dirX = 0, dirZ = 1, speed = 0 } } end
    local input = { choppers = { at(50, 80), at(250, 120) }, unloaders = { A = at(150, -20), B = at(50, 50), C = at(50, 42) } }
    local drive, stand = { speed = 3, allowedToDrive = true, moveForwards = true }, { speed = 0, allowedToDrive = false }
    local out = { choppers = { stand, stand }, unloaders = { A = stand, B = stand, C = drive } }
    for _ = 1, math.ceil(StuckWatch.DEFAULTS.stuckTime / 0.05) + 1 do
        op:watchStuck(0.05, input, out)
    end
    lu.assertEquals(asked.B, "C", "the next one makes way for the one for the pipe")
    lu.assertNil(asked.C)
end
