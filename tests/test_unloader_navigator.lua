--[[
UnloaderNavigator: the unloaders' ways across the field and on the road (features/field_logistics.feature).
Field 600 m x 200 m, fully harvested; road around it 5 m from the edge, silo 2000 m away (tests/sim/Roads.lua).
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/PathFollower", "drive/TrailerReverser", "drive/FieldPathPlanner", "road/RoadNetwork",
                     "road/RoadDriver", "harvest/NarrowPassages", "harvest/UnloaderNavigator" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Roads.lua")

local W, H = 600, 200
local roads

local function outside(x, z)
    return math.max(-x, x - W, -z, z - H, 0)
end

local function nav()
    roads = roads or SimRoads.ring(W, H)
    return UnloaderNavigator.new({
        network = roads.network, siloTargets = roads.siloBays, candidates = roads.ringNodes,
        isNearLane = roads.isNearLane,
        isDrivable = function(x, z) return outside(x, z) <= 12 end,
        bounds = { minX = -13, minZ = -13, maxX = W + 13, maxZ = H + 13 },
    })
end

local function lastPoint(leg)
    local pts = leg.path or leg.route
    return pts[#pts]
end

TestUnloaderNavigator = {}

function TestUnloaderNavigator:testToTheSiloAcrossTheFieldThenOnTheRoad()
    local n = nav()
    -- facing north: forward it would get onto the road at the top and drive more than half round the field; it
    -- turns round first (a turning leg) and goes south across the field
    local legs = n:tripToSilo({ x = 450, z = 150, yaw = 0 })
    lu.assertNotNil(legs)
    lu.assertFalse(legs.roundsTheField)
    local k = legs[1].turning and 2 or 1
    lu.assertEquals(#legs, k + 1)
    lu.assertEquals(legs[k].kind, "field")
    lu.assertEquals(legs[k + 1].kind, "road")
    local e, b = lastPoint(legs[k + 1]), roads.network:getNode(roads.siloBays[1])
    lu.assertAlmostEquals(e.x, b.x, 1e-6)
    lu.assertAlmostEquals(e.z, b.z, 1e-6)
    -- the field leg ends where the road leg starts
    local f, r = lastPoint(legs[k]), legs[k + 1].route[1]
    lu.assertTrue(math.sqrt((f.x - r.x) ^ 2 + (f.z - r.z) ^ 2) < 1)
end

function TestUnloaderNavigator:testTheSiloBaysAreUsedInTurn()
    local n = nav()
    local a = n:tripToSilo({ x = 300, z = 20, yaw = 0 })
    local b = n:tripToSilo({ x = 300, z = 20, yaw = 0 })
    lu.assertNotEquals(lastPoint(a[#a]).x, lastPoint(b[#b]).x)
end

function TestUnloaderNavigator:testFromTheSiloOnTheRoadThenAcrossTheField()
    local n = nav()
    local bay = n:nodePose(roads.siloBays[1])
    local goal = { x = 500, z = 100, yaw = 0 }
    local legs = n:tripTo({ x = bay.x, z = bay.z, yaw = bay.yaw }, goal)
    lu.assertNotNil(legs)
    lu.assertEquals(legs[1].kind, "road")
    lu.assertEquals(legs[2].kind, "field")
    local e = lastPoint(legs[2])
    lu.assertTrue(math.sqrt((e.x - goal.x) ^ 2 + (e.z - goal.z) ^ 2) < 1)
end

function TestUnloaderNavigator:testOnTheFieldOnlyAcrossTheField()
    local legs = nav():tripTo({ x = 100, z = 100, yaw = 0 }, { x = 150, z = 150, yaw = 0 })
    lu.assertEquals(#legs, 1)
    lu.assertEquals(legs[1].kind, "field")
end

function TestUnloaderNavigator:testItKeepsClearOfObstacles()
    local n = nav()
    n:setObstacles({ { x = 125, z = 125, r = 6 } })
    local legs = n:tripTo({ x = 100, z = 100, yaw = math.pi / 4 }, { x = 150, z = 150, yaw = math.pi / 4 })
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue((p.x - 125) ^ 2 + (p.z - 125) ^ 2 >= 36 - 1e-6)
    end
end

function TestUnloaderNavigator:testItCanAlwaysLeaveWhereItStandsAnObstacleTooCloseIsShrunk()
    -- measured (v58): A2 stood 7.9 m from its standing chopper, whose circle (7 m) plus its own half width covered
    -- its start; every plan failed, 26 times, and it never moved again
    local n = nav()
    n:setObstacles({ { x = 107.9, z = 100, r = 7, id = "H2" } }, "A2")
    local legs = n:tripTo({ x = 100, z = 100, yaw = math.pi }, { x = 100, z = 60, yaw = math.pi })
    lu.assertNotNil(legs, "it finds a way away from the chopper")
    -- the obstacle still keeps it from driving into the chopper
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue((p.x - 107.9) ^ 2 + (p.z - 100) ^ 2 >= 3 ^ 2)
    end
end

function TestUnloaderNavigator:testWithATrailerTheTractorNeverBacksUpOnABend()
    -- decided by the user (2026-12-07): trailers are simulated; measured (v68): the tractor backed up on an arc,
    -- the trailer jackknifed within 5 s and the rig never moved again
    local n = nav()
    n.trailer = true
    local list = n:turnManeuvers({ x = 100, z = 100, yaw = 0 })
    lu.assertTrue(#list > 0)
    for _, m in ipairs(list) do
        local path = m.leg.path or { length = 0 }   -- the trailer's bends: see the next test
        for _, p in ipairs(path) do
            lu.assertFalse(p.forward ~= false, "backing up only")
            lu.assertAlmostEquals(p.yaw, 0, 1e-9, "straight")
        end
        lu.assertTrue(path.length <= UnloaderNavigator.DEFAULTS.trailerMaxReverse + 1e-6)
    end
end

function TestUnloaderNavigator:testWithATrailerItTurnsRoundBackingTheTrailerRoundABend()
    -- decided by the user (2026-12-07): reverse properly with the trailer instead of driving round the field; to
    -- turn round it backs the trailer round a quarter circle (as a driver does in a gateway), then on forwards
    local n = nav()
    n.trailer = true
    local list = n:turnManeuvers({ x = 100, z = 100, yaw = 0 })
    local arcs = 0
    for _, m in ipairs(list) do
        if m.leg.trailerPath then
            arcs = arcs + 1
            local turned = math.abs(math.deg(m.endPose.yaw))
            lu.assertTrue(turned > 60 and turned < 120, string.format("turned %.0f degrees", turned))
        end
    end
    lu.assertTrue(arcs >= 2, "left and right")
end

function TestUnloaderNavigator:testItIgnoresItsOwnEntryInTheObstacles()
    local n = nav()
    n:setObstacles({ { x = 100, z = 100, r = 3.5, id = "A" } }, "A")
    lu.assertTrue(n:drivable()(100, 100))
    n:setObstacles({ { x = 100, z = 100, r = 3.5, id = "A" } }, "B")
    lu.assertFalse(n:drivable()(100, 100))
end

function TestUnloaderNavigator:testTheFloodFromWhereItIsIsReusedForSeveralGoals()
    -- e.g. the places behind the chopper tried one after the other: planning costs frame time
    local n = nav()
    n:setObstacles({}, "A")
    local floods, flood = 0, FieldPathPlanner.flood
    FieldPathPlanner.flood = function(...)
        floods = floods + 1
        return flood(...)
    end
    local from = { x = 100, z = 100, yaw = 0 }
    n:tripTo(from, { x = 150, z = 150, yaw = 0 })
    local first = floods
    n:tripTo(from, { x = 160, z = 150, yaw = 0 })
    FieldPathPlanner.flood = flood
    lu.assertEquals(floods - first, first - 1, "only the flood from the goal again")
end

function TestUnloaderNavigator:testItCanBackUpToAPlaceBehindIt()
    -- e.g. from beside its chopper onto the chopper's track behind it, to make room for another unloader
    local n = nav()
    local leg = n:reverseTo({ x = 100, z = 100, yaw = 0 }, { x = 107, z = 84, yaw = 0 })
    lu.assertNotNil(leg)
    lu.assertEquals(leg.kind, "field")
    for _, p in ipairs(leg.path) do
        lu.assertFalse(p.forward)
    end
    local first, last = leg.path[1], leg.path[#leg.path]
    lu.assertAlmostEquals(first.x, 100, 0.5)
    lu.assertAlmostEquals(first.z, 100, 0.5)
    lu.assertAlmostEquals(last.x, 107, 0.5)
    lu.assertAlmostEquals(last.z, 84, 0.5)
    n.isDrivable = function(x, z) return x < 103 end
    lu.assertNil(n:reverseTo({ x = 100, z = 100, yaw = 0 }, { x = 107, z = 84, yaw = 0 }))
end

function TestUnloaderNavigator:testAHopelessWayCostsOnlyAFewPlans()
    -- measured: from a waiting spot in the strip a place it could not turn into cost 300 ms of planning, every time
    lu.assertEquals(UnloaderNavigator.DEFAULTS.maxTripOptions, 3)
    local n = nav()
    n.isDrivable = function(x, z)
        local out = outside(x, z)
        if out > 0 then return out <= 12 end
        return x >= 100 and x <= 106 and z <= 30          -- a 6 m dead end into the crop
    end
    local plans, plan = 0, FieldPathPlanner.plan
    FieldPathPlanner.plan = function(...)
        plans = plans + 1
        return plan(...)
    end
    n:tripTo({ x = -2.5, z = 100, yaw = 0 }, { x = 103, z = 25, yaw = 0 })   -- facing into the crop
    FieldPathPlanner.plan = plan
    -- the way without turning round, then at most turnTries ways after turning round
    lu.assertTrue(plans <= 3 * (1 + #n.aheads) * (1 + n.turnTries), plans .. " plans")
end

function TestUnloaderNavigator:testTheNextAttemptTriesTheNextWays()
    -- with only a few ways tried per attempt, a failed attempt must not try the same ones again
    local n = nav()
    n.maxTripOptions, n.failSkip = 1, 0
    local goals, plan = {}, FieldPathPlanner.plan
    FieldPathPlanner.plan = function(s, g, ...)
        table.insert(goals, string.format("%.1f,%.1f", g.x, g.z))
        return nil, "test"
    end
    n:tripTo({ x = 300, z = 100, yaw = 0 }, { x = 350, z = 150, yaw = 0 }, 1)
    local first = goals[1]
    goals = {}
    n:tripTo({ x = 300, z = 100, yaw = 0 }, { x = 350, z = 150, yaw = 0 }, 2)
    FieldPathPlanner.plan = plan
    lu.assertNotNil(goals[1])
    lu.assertNotEquals(goals[1], first)
end

function TestUnloaderNavigator:testWhatItCanReach()
    local n = nav()
    n.isDrivable = function(x, z) return outside(x, z) <= 12 and not (x > 200 and x < 300) end
    lu.assertTrue(n:reachable({ x = 100, z = 100, yaw = 0 }, { x = 150, z = 50 }))
    lu.assertFalse(n:reachable({ x = 100, z = 100, yaw = 0 }, { x = 250, z = 50 }))
    -- from the road (e.g. at the silo, far outside the field) it may get anywhere: the planner decides
    local bay = n:nodePose(roads.siloBays[1])
    lu.assertTrue(n:reachable({ x = bay.x, z = bay.z, yaw = bay.yaw }, { x = 250, z = 50 }))
end

function TestUnloaderNavigator:testOnlyWhereItMayDrive()
    local n = nav()
    local legs = n:tripToSilo({ x = 450, z = 150, yaw = 0 })
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue(outside(p.x, p.z) <= 12)
    end
end

function TestUnloaderNavigator:testFullBehindTheChopperItTurnsRoundOntoTheLaneTowardsTheSilo()
    -- outer headland ring along the top edge cut up to x = 382 (the chopper is there), crop ahead and inside;
    -- the unloader faces +x, the near lane runs -x (towards the silo road): it turns round in strip and road
    local n = nav()
    local function drivable(x, z)
        return outside(x, z) > 0 and outside(x, z) <= 12 or (z >= 192.5 and x <= 382)
    end
    n.isDrivable = drivable
    local legs = n:tripToSilo({ x = 369, z = 196.2, yaw = math.pi / 2 })
    lu.assertNotNil(legs)
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue(drivable(p.x, p.z), string.format("(%.1f, %.1f) not drivable", p.x, p.z))
    end
    -- onto the near lane (it leads towards the silo road), not around the whole field on the far lane
    lu.assertTrue(roads.isNearLane[legs[2].route[1].node])
end

function TestUnloaderNavigator:testToAChopperFarAlongTheHeadlandNotRoundTheWholeField()
    -- the bottom headland is harvested (z <= 22.5), the rest of the field still stands; the unloader in the
    -- headland near the east end faces -x, its chopper's track is 330 m further west
    local n = nav()
    n.isDrivable = function(x, z)
        return outside(x, z) > 0 and outside(x, z) <= 12 or z <= 22.5
    end
    n.isOnFieldOrStrip = function(x, z) return outside(x, z) <= 5 end
    n:setObstacles({ { x = 575, z = -8, r = 4 } })      -- something on the road right below it
    local a = math.atan2(-0.984, -0.181)
    local legs = n:tripTo({ x = 583, z = 18.7, yaw = a }, { x = 254.8, z = 18.8, yaw = -math.pi / 2 })
    lu.assertNotNil(legs)
    -- straight across the headland takes about 330 m / fieldSpeed = 79 s: no way it takes may be slower
    local time = 0
    for _, leg in ipairs(legs) do
        local pts = leg.path or leg.route
        local speed = leg.kind == "road" and n.roadSpeed or n.fieldSpeed
        for i = 2, #pts do
            time = time + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].z - pts[i - 1].z) ^ 2) / speed
            lu.assertTrue(pts[i].z < 30, string.format("(%.0f, %.0f): round the field", pts[i].x, pts[i].z))
        end
    end
    lu.assertTrue(time < 85, string.format("%.0f s", time))
end

function TestUnloaderNavigator:testInACutItCannotTurnRoundInItLeavesForwardToTheRoad()
    -- a row cut through standing crop from the west headland to the east one (7.5 m wide, z 125.75 .. 133.25),
    -- the headland harvested all round; the unloader faces east 148 m from the west end: the way back west is
    -- shorter, but it cannot turn round in the cut
    local n = nav()
    local function drivable(x, z)
        local out = outside(x, z)
        if out > 0 then return out <= 12 end
        return x <= 22.5 or x >= W - 22.5 or z <= 22.5 or z >= H - 22.5 or (z >= 125.75 and z <= 133.25)
    end
    n.isDrivable = drivable
    local legs = n:tripToSilo({ x = 148.2, z = 129.5, yaw = math.pi / 2 })
    lu.assertNotNil(legs, "no way out of the cut")
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue(drivable(p.x, p.z), string.format("(%.1f, %.1f) not drivable", p.x, p.z))
    end
    local maxX = 0
    for _, p in ipairs(legs[1].path) do
        if p.z >= 125.75 and p.z <= 133.25 then
            lu.assertTrue(p.x >= 148.2 - 0.5, "it does not turn round in the cut")
        end
        maxX = math.max(maxX, p.x)
    end
    lu.assertTrue(maxX >= W - 22.5, "forward, out of the east end of the cut")
end

function TestUnloaderNavigator:testInACutThatEndsAtTheChopperItBacksOutOfIt()
    -- decided by the user (2026-12-06): a cut one unloader wide from the bottom headland to the chopper (crop
    -- beyond it); the full unloader in it cannot turn round and there is no way forward: it backs out of the cut
    -- and goes from there. Measured (300 x 150, v38): it found no way at all and stood there for 45 minutes.
    local n = nav()
    local function drivable(x, z)
        local out = outside(x, z)
        if out > 0 then return out <= 12 end
        return x <= 22.5 or x >= W - 22.5 or z <= 22.5 or z >= H - 22.5
                or (x >= 146.25 and x <= 153.75 and z <= 110)
    end
    n.isDrivable = drivable
    local legs = n:tripToSilo({ x = 150, z = 95, yaw = 0 })
    lu.assertNotNil(legs, "no way out of the cut")
    local back = legs[1]
    for _, p in ipairs(back.path) do
        lu.assertFalse(p.forward ~= false, "the first leg only reverses")
        lu.assertTrue(drivable(p.x, p.z), string.format("(%.1f, %.1f) not drivable", p.x, p.z))
    end
    lu.assertTrue(back.path[#back.path].z < 22.5, "out of the cut, onto the headland")
    lu.assertNotNil(back.narrow, "it holds the cut while it backs out (NarrowPassages)")
    for _, leg in ipairs(legs) do
        for _, p in ipairs(leg.path or {}) do
            lu.assertTrue(drivable(p.x, p.z), string.format("(%.1f, %.1f) not drivable", p.x, p.z))
        end
    end
end

function TestUnloaderNavigator:testInADoubleCutTooNarrowToTurnRoundItLeavesForward()
    -- measured in LogisticsSim (600 x 200, t = 1400): the double cut of a pair (z 117 .. 133) narrows to the first
    -- chopper's row (z 126 .. 133) after x = 490; the full unloader faces east 64 m from the west headland. The
    -- quickest entries (the flood ignores the heading) are behind it: it would have to turn round in 16 m.
    local n = nav()
    local function drivable(x, z)
        local out = outside(x, z)
        if out > 0 then return out <= 12 end
        if x <= 22.5 or x >= W - 22.5 or z <= 22.5 or z >= H - 22.5 then return true end
        return (z >= 118 and z <= 133.5 and x < 500) or (z >= 126 and z <= 138)
    end
    n.isDrivable = drivable
    local legs = n:tripToSilo({ x = 86.4, z = 129.1, yaw = math.pi / 2 })
    lu.assertNotNil(legs, "no way out of the double cut")
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue(drivable(p.x, p.z), string.format("(%.1f, %.1f) not drivable", p.x, p.z))
    end
end

function TestUnloaderNavigator:testInStandingCropItLeavesItByTheShortestWay()
    -- measured: an unloader ended up 13 m deep in the standing crop (its own turn at the end of a row) and found no
    -- way at all from there, for the rest of the run
    local n = nav()
    local function harvested(x, z)
        local out = outside(x, z)
        if out > 0 then return out <= 12 end
        return x <= 22.5 or x >= W - 22.5 or z <= 22.5 or z >= 112
    end
    n.isDrivable = harvested
    local legs = n:tripToSilo({ x = 26.9, z = 100.9, yaw = math.rad(-150) })
    lu.assertNotNil(legs)
    local inCrop = 0
    for i = 2, #legs[1].path do
        local p, q = legs[1].path[i], legs[1].path[i - 1]
        if not harvested(p.x, p.z) then
            inCrop = inCrop + math.sqrt((p.x - q.x) ^ 2 + (p.z - q.z) ^ 2)
        end
    end
    lu.assertTrue(inCrop <= 20, string.format("%.1f m through the crop", inCrop))
end

---------------------------------------------------------------------------------------------------------------------
-- turning round (decided by the user): the road in both directions, turning round instead of a round of the field
---------------------------------------------------------------------------------------------------------------------
TestUnloaderNavigatorTurning = {}

--- the field still standing: only the strip and the road (as at the start)
local function stripOnly()
    local n = nav()
    n.isDrivable = function(x, z) local out = outside(x, z) return out > 0 and out <= 12 end
    n.isOnFieldOrStrip = function(x, z) return outside(x, z) <= 5 end
    return n
end

local function routeLength(route)
    local len = 0
    for i = 2, #route do
        len = len + math.sqrt((route[i].x - route[i - 1].x) ^ 2 + (route[i].z - route[i - 1].z) ^ 2)
    end
    return len
end

--- metres driven on road legs, all points, whether it reverses anywhere
local function summary(legs)
    local road, points, reverses = 0, {}, false
    for _, leg in ipairs(legs) do
        local pts = leg.path or leg.route
        if leg.kind == "road" then
            road = road + routeLength(pts)
        end
        for _, p in ipairs(pts) do
            table.insert(points, p)
            if p.forward == false then
                reverses = true
            end
        end
    end
    return road, points, reverses
end

function TestUnloaderNavigatorTurning:testAWayMoreThanHalfRoundTheFieldIsMarked()
    -- on the road round the field: up the left side and along the top is less than half, on down the right side more
    local n = nav()
    local function roadLeg(pts)
        local route = {}
        for _, p in ipairs(pts) do table.insert(route, { x = p[1], z = p[2] }) end
        return { kind = "road", route = route }
    end
    lu.assertFalse(n:roundsTheField({ roadLeg({ { -10, 20 }, { -10, 210 }, { 300, 210 } }) }))
    lu.assertTrue(n:roundsTheField({ roadLeg({ { -10, 20 }, { -10, 210 }, { 610, 210 }, { 610, 20 } }) }))
    -- the road to the silo (outside the field's surroundings) does not count
    lu.assertFalse(n:roundsTheField({ roadLeg({ { 300, -10 }, { 150, -10 }, { 150, -2000 } }) }))
end

function TestUnloaderNavigatorTurning:testFromTheMiddleOfOneSideToTheNextSideItTurnsRoundNotDrivesRoundTheField()
    -- measured: in the strip in the middle of the top, facing east, to a place on the left side facing north: it
    -- drove east round three sides of the field (1389 m) instead of turning round and 430 m west
    local n = stripOnly()
    local legs = n:tripTo({ x = 300, z = H + 2.5, yaw = math.pi / 2 }, { x = -2.5, z = 100, yaw = 0 })
    lu.assertNotNil(legs)
    lu.assertFalse(legs.roundsTheField == true)
    local _, points = summary(legs)
    for _, p in ipairs(points) do
        lu.assertTrue(p.x < 400, string.format("(%.0f, %.0f): round the field", p.x, p.z))
    end
end

function TestUnloaderNavigatorTurning:testAfterTurningRoundItTriesTheBestWaysAgain()
    -- measured: after several failed attempts (attempt 12) the ways after turning round were the twelfth best ones,
    -- none fitted, and it drove round the field: from a new place the best ways come first again
    local n = stripOnly()
    local legs = n:tripTo({ x = 300, z = H + 2.5, yaw = math.pi / 2 }, { x = -2.5, z = 100, yaw = 0 }, 12)
    lu.assertNotNil(legs)
    lu.assertFalse(legs.roundsTheField == true)
end

function TestUnloaderNavigatorTurning:testOnTheRoadAGoalAcrossTheFieldIsReachedThroughTheCrossLane()
    -- measured: on the road at the top beside the cross lane, its goal at the bottom: 899 m round the field instead
    -- of 200 m down the lane
    local n = nav()
    n.isDrivable = function(x, z)
        local out = outside(x, z)
        return (out > 0 and out <= 12) or (out == 0 and math.abs(x - 300) <= 3.75)
    end
    n.isOnFieldOrStrip = function(x, z) return outside(x, z) <= 5 end
    local legs = n:tripTo({ x = 282, z = H + 10.25, yaw = math.pi / 2 }, { x = 300, z = -2.5, yaw = math.pi / 2, anyHeading = true })
    lu.assertNotNil(legs)
    local road = summary(legs)
    lu.assertTrue(road <= 60, string.format("%.0f m on the road", road))
end

function TestUnloaderNavigatorTurning:testAWayOffTheFieldAndBackToAGoalNearbyIsADetour()
    -- measured (A15 at 55:35): called to a chopper close by, it drove off the field, along the road and back on;
    -- a way that leaves the field and takes more than detourFactor times the straight line is a detour
    local n = nav()
    local function leg(kind, pts)
        local route = {}
        for _, p in ipairs(pts) do table.insert(route, { x = p[1], z = p[2] }) end
        return kind == "road" and { kind = "road", route = route } or { kind = "field", path = route }
    end
    local from, goal = { x = 100, z = 100, yaw = 0 }, { x = 160, z = 100, yaw = math.pi / 2 }
    local detour = { leg("field", { { 100, 100 }, { 100, 210 } }), leg("road", { { 100, 210 }, { 160, 210 } }),
                     leg("field", { { 160, 210 }, { 160, 100 } }) }
    lu.assertTrue(n:isDetour(detour, from, goal))
    lu.assertFalse(n:isDetour({ leg("field", { { 100, 100 }, { 130, 120 }, { 160, 100 } }) }, from, goal))
    -- off the field, but not much longer than the straight line: no detour
    lu.assertFalse(n:isDetour({ leg("field", { { 100, 100 }, { 100, 101 } }), leg("road", { { 100, 101 }, { 160, 101 } }),
                                leg("field", { { 160, 101 }, { 160, 100 } }) }, from, goal))
end

function TestUnloaderNavigatorTurning:testFromOffTheFieldTheRoadIsNoDetour()
    -- measured: from the car park at the junction every way to a chopper counted as a detour (it is off the field
    -- already), so a called unloader drove to a waiting spot first; a detour leaves the field and comes back to it
    local n = nav()
    n.isOnField = function(x, z) return z >= -5 end            -- the car park lies at z < -5
    local function leg(kind, pts)
        local route = {}
        for _, p in ipairs(pts) do table.insert(route, { x = p[1], z = p[2] }) end
        return kind == "road" and { kind = "road", route = route } or { kind = "field", path = route }
    end
    local goal = { x = 100, z = 150, yaw = 0 }
    local way = { leg("field", { { 120, -15 }, { 120, -7 } }), leg("road", { { 120, -7 }, { 300, -7 }, { 300, 210 },
                  { 100, 210 } }), leg("field", { { 100, 210 }, { 100, 150 } }) }
    lu.assertFalse(n:isDetour(way, { x = 120, z = -15 }, goal), "from the car park")
    lu.assertTrue(n:isDetour(way, { x = 120, z = 0 }, goal), "the same way from the field is one")
end

function TestUnloaderNavigatorTurning:testDefaults()
    local d = UnloaderNavigator.DEFAULTS
    lu.assertEquals(d.turnSpeed, 1.0)       -- m/s while turning round (on the road: across it, not along it)
    lu.assertEquals(d.turnSlack, 30)        -- s a way may be slower than the straight estimate before it turns round
    lu.assertEquals(d.nearRoad, 40)         -- m from where it gets onto / off the road a field leg may use the lanes
end

function TestUnloaderNavigatorTurning:testOnTheRoadItTurnsRoundInsteadOfDrivingRoundTheField()
    -- measured at the start: on the far lane heading north, its place 20 m behind it: a round of the whole field
    local n = stripOnly()
    local legs = n:tripTo({ x = -10.25, z = 100, yaw = 0 }, { x = -2.5, z = 80, yaw = math.pi })
    lu.assertNotNil(legs)
    local road, points, reverses = summary(legs)
    lu.assertTrue(road <= 60, string.format("%.0f m on the road", road))
    for _, p in ipairs(points) do
        lu.assertTrue(p.z > 40 and p.z < 160, string.format("(%.0f, %.0f): round the field", p.x, p.z))
    end
    lu.assertTrue(reverses, "in 12 m of strip and road: a 3-point turn")
end

function TestUnloaderNavigatorTurning:testAFullUnloaderFacingAwayFromTheSiloTurnsRound()
    local n = stripOnly()
    local legs = n:tripToSilo({ x = -10.25, z = 30, yaw = 0 })
    lu.assertNotNil(legs)
    local _, points = summary(legs)
    for _, p in ipairs(points) do
        lu.assertTrue(p.z < 70, string.format("(%.0f, %.0f): round the field", p.x, p.z))
    end
end

function TestUnloaderNavigatorTurning:testAgainstTheDirectionOfALaneOnlyAtWalkingPace()
    -- crossing the road or turning round on it is fine, driving along a lane the wrong way is not
    local n = stripOnly()
    for _, from in ipairs({ { x = -10.25, z = 30, yaw = 0 }, { x = -6.75, z = 150, yaw = 0 } }) do
        local legs = n:tripToSilo(from)
        lu.assertNotNil(legs)
        for _, leg in ipairs(legs) do
            if leg.kind == "field" then
                for _, p in ipairs(leg.path) do
                    local lx, lz = n:laneDirectionAt(p.x, p.z)
                    if lx and (p.forward ~= false) and math.sin(p.yaw) * lx + math.cos(p.yaw) * lz < -0.5 then
                        lu.assertTrue((p.maxSpeed or math.huge) <= n.turnSpeed + 1e-9,
                                string.format("(%.1f, %.1f) %.1f m/s against the lane", p.x, p.z, p.maxSpeed or -1))
                    end
                end
            end
        end
    end
end

function TestUnloaderNavigatorTurning:testFromTheSiloToAPlaceFacingTheOtherWayItTurnsRoundNotDrivesRoundTheField()
    -- measured: back from the silo to a chopper 100 m east of the silo road, facing west: the only lane running
    -- west there is reached by a round of the whole field
    -- only the outermost headland ring along the bottom has been harvested (7.5 m: no room for a loop)
    local n = nav()
    n.isDrivable = function(x, z)
        local out = outside(x, z)
        return (out > 0 and out <= 12) or (out == 0 and z <= 7.5)
    end
    n.isOnFieldOrStrip = function(x, z) return outside(x, z) <= 5 end
    local bay = n:nodePose(roads.siloBays[1])
    local legs = n:tripTo({ x = bay.x, z = bay.z, yaw = bay.yaw }, { x = 250, z = 3.75, yaw = -math.pi / 2 })
    lu.assertNotNil(legs)
    local _, points = summary(legs)
    for _, p in ipairs(points) do
        lu.assertTrue(p.z < 60 and p.x < 400, string.format("(%.0f, %.0f): round the field", p.x, p.z))
    end
    local last = lastPoint(legs[#legs])
    lu.assertAlmostEquals(last.x, 250, 1)
    lu.assertAlmostEquals(last.z, 3.75, 1)
end

function TestUnloaderNavigatorTurning:testWhileTurningRoundItIsSlow()
    local n = stripOnly()
    local legs = n:tripTo({ x = -10.25, z = 100, yaw = 0 }, { x = -2.5, z = 80, yaw = math.pi })
    local turns = 0
    for _, leg in ipairs(legs) do
        if leg.turning then
            turns = turns + 1
            for _, p in ipairs(leg.path) do
                lu.assertTrue((p.maxSpeed or 0) <= 1.0 + 1e-9)
            end
        end
    end
    lu.assertTrue(turns >= 1)
end

function TestUnloaderNavigatorTurning:testFieldLegsStayOffTheLanesExceptWhereTheyGetOnOrOff()
    local n = nav()
    n.isOnFieldOrStrip = function(x, z) return outside(x, z) <= 5 end
    for _, from in ipairs({ { x = 300, z = 100, yaw = math.pi }, { x = 590, z = 190, yaw = 0 }, { x = 10, z = 100, yaw = 0 } }) do
        local legs = n:tripToSilo(from)
        lu.assertNotNil(legs)
        for _, leg in ipairs(legs) do
            if leg.kind == "field" then
                local e = lastPoint(leg)
                for _, p in ipairs(leg.path) do
                    if outside(p.x, p.z) > 5.5 then
                        local d = math.sqrt((p.x - e.x) ^ 2 + (p.z - e.z) ^ 2)
                        local s = math.sqrt((p.x - leg.path[1].x) ^ 2 + (p.z - leg.path[1].z) ^ 2)
                        lu.assertTrue(math.min(d, s) <= n.nearRoad + 1,
                                string.format("(%.1f, %.1f) on the road %.0f m from where it gets on", p.x, p.z, d))
                    end
                end
            end
        end
    end
end

function TestUnloaderNavigatorTurning:testItWaitsBeforeGettingOntoTheRoadWhileAVehicleComes()
    local n = nav()
    local legs = n:tripToSilo({ x = 160, z = 30, yaw = math.pi })
    local leg = legs[1]
    local path = leg.path
    -- 8 m before it gets on
    local k = #path
    local s = 0
    while k > 2 and s < 8 do
        s = s + math.sqrt((path[k].x - path[k - 1].x) ^ 2 + (path[k].z - path[k - 1].z) ^ 2)
        k = k - 1
    end
    local p = path[k]
    local pose = { x = p.x, z = p.z, dirX = math.sin(p.yaw), dirZ = math.cos(p.yaw), speed = 2 }
    local e = path[#path]
    local np = n:nodePose(legs[2].route[1].node)
    local lx, lz = math.sin(np.yaw), math.cos(np.yaw)
    local coming = { x = e.x - lx * 30, z = e.z - lz * 30, dirX = lx, dirZ = lz, speed = 11 }
    lu.assertEquals(leg:update(pose, { coming }).speed, 0, "a vehicle 30 m before it on the lane")
    local gone = { x = e.x + lx * 30, z = e.z + lz * 30, dirX = lx, dirZ = lz, speed = 11 }
    lu.assertTrue(leg:update(pose, { gone }).speed > 0, "30 m beyond it")
    lu.assertTrue(leg:update(pose, {}).speed > 0)
end

function TestUnloaderNavigatorTurning:testAWayThatWasNotFoundIsOnlyLookedForAgainNowAndThen()
    -- planning costs frame time: the same request from the same place fails again; only every failSkip + 1st
    -- request is planned
    local n = stripOnly()
    lu.assertEquals(n.failSkip, 3)
    local plans, plan = 0, FieldPathPlanner.plan
    FieldPathPlanner.plan = function(...)
        plans = plans + 1
        return nil, "test"
    end
    local from, goal = { x = -2.5, z = 100, yaw = 0 }, { x = -2.5, z = 160, yaw = 0 }
    lu.assertNil(n:tripTo(from, goal))
    local first = plans
    for _ = 1, 3 do
        lu.assertNil(n:tripTo(from, goal))
    end
    lu.assertEquals(plans, first, "not planned again")
    n:tripTo(from, goal)
    FieldPathPlanner.plan = plan
    lu.assertTrue(plans > first, "the 5th request is planned again")
end

function TestUnloaderNavigator:testEtaGrowsWithTheDistance()
    local n = nav()
    lu.assertTrue(n:eta({ x = 0, z = 0 }, { x = 100, z = 0 }) < n:eta({ x = 0, z = 0 }, { x = 300, z = 0 }))
end

function TestUnloaderNavigator:testAStretchOnlyOneUnloaderWideIsMarkedNarrow()
    -- a cut 7.5 m wide at x = 300 through standing crop from z = 30 to 170; harvested around it
    lu.assertEquals(UnloaderNavigator.DEFAULTS.narrowHalfWidth, 4.5)
    local n = nav()
    n.isDrivable = function(x, z)
        return z < 30 or z > 170 or math.abs(x - 300) <= 3.75
    end
    local path = {}
    for z = 10, 190, 2 do table.insert(path, { x = 300, z = z, yaw = 0 }) end
    local stretches = n:narrowStretches(path)
    lu.assertEquals(#stretches, 1)
    local st = stretches[1]
    lu.assertTrue(path[st.from].z >= 30 - 1e-9 and path[st.from].z <= 32 + 1e-9, "from " .. path[st.from].z)
    lu.assertTrue(path[st.to].z >= 168 - 1e-9 and path[st.to].z <= 170 + 1e-9, "to " .. path[st.to].z)
    -- the cells it covers, with the direction it is driven there
    local c = st.cells[NarrowPassages and NarrowPassages.key(300, 100) or nil]
    lu.assertNotNil(c)
    lu.assertAlmostEquals(c.dz, 1, 1e-9)
    -- open ground: nothing narrow; one side open: not narrow either
    n.isDrivable = function() return true end
    lu.assertEquals(#n:narrowStretches(path), 0)
    n.isDrivable = function(x) return x <= 303.75 end
    lu.assertEquals(#n:narrowStretches(path), 0)
end

function TestUnloaderNavigator:testTwoWaysThroughTheSameNarrowLaneShareItsCells()
    -- measured: two ways through a lane at x = 300 lay at 299.99 and 300.01, on both sides of a cell border
    local n = nav()
    n.isDrivable = function(x, z) return z < 30 or z > 170 or math.abs(x - 300) <= 3.75 end
    local up, down = {}, {}
    for z = 10, 190, 2 do
        table.insert(up, { x = 299.99, z = z, yaw = 0 })
        table.insert(down, { x = 300.01, z = 200 - z, yaw = math.pi })
    end
    local a, b = n:narrowStretches(up)[1], n:narrowStretches(down)[1]
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("A", a, 1))
    lu.assertFalse(p:request("B", b, 1))
end

function TestUnloaderNavigator:testAWayWithATrailerBendHasALengthAndATime()
    -- measured (v73): the time and the detour check of a way read every leg's path; the trailer's bend has only
    -- the trailer's path
    local n = nav()
    local leg = TrailerReverser.leg({ { x = 0, z = 0 }, { x = 0, z = -10 } })
    local legs = { leg }
    lu.assertTrue(n:tripTime(legs) > 0)
    lu.assertFalse(n:isDetour(legs, { x = 0, z = 0 }, { x = 0, z = -10 }))
end

function TestUnloaderNavigator:testWithATrailerItPlansForTheRigButBacksUpWithTheTractorsFullLock()
    -- measured (v73): planned for the tractor's 6 m the rig turned so tight forwards that the trailer jackknifed
    -- (6 m drawbar); the rig's radius is what the planner uses, backing up the tractor steers as hard as it can
    local n = nav()
    n.trailer, n.turningRadius, n.tractorTurningRadius = true, 10, 6
    for _, m in ipairs(n:turnManeuvers({ x = 100, z = 100, yaw = 0 })) do
        if m.leg.reverser then
            lu.assertEquals(m.leg.reverser.minTurningRadius, 6)
        end
    end
end

function TestUnloaderNavigator:testWithATrailerItDrivesPastAPlaceItCannotReachForwardsAndBacksIn()
    -- decided by the user (2026-12-07): reverse sensibly instead of driving round the field; measured (v77): beside
    -- the chopper after its corner there was no forward way for the rig (10 m radius) - a driver drives past and
    -- backs in
    local n = nav()
    n.trailer = true
    local goal = { x = 100, z = 100, yaw = math.pi / 2 }                -- facing +x
    local function plan(p, g)
        if math.abs(g.x - goal.x) < 1e-6 then return nil end           -- not forwards into the place itself
        local leg = { kind = "field", path = { { x = p.x, z = p.z }, { x = g.x, z = g.z } } }
        return { leg }
    end
    local legs = n:backingIn({ x = 0, z = 0, yaw = 0 }, goal, plan)
    lu.assertNotNil(legs, "past it and back in")
    local last = legs[#legs]
    lu.assertNotNil(last.trailerPath, "the last leg backs the trailer in")
    local e = last.trailerPath[#last.trailerPath]
    -- the trailer ends trailerOffset behind the tractor's place
    lu.assertAlmostEquals(e.x, goal.x - n.trailerOffset, 0.01)
    lu.assertAlmostEquals(e.z, goal.z, 0.01)
    local s = last.trailerPath[1]
    lu.assertTrue(s.x > e.x, "it backs up from further on")
end

function TestUnloaderNavigator:testItBacksInBesideAStandingChopperWhoseCircleReachesThePlace()
    -- measured (v78): the place beside the pipe of a standing chopper lay at the edge of the chopper's planning
    -- circle; the back-in was refused there
    local n = nav()
    n.trailer = true
    n:setObstacles({ { x = 100, z = 93, r = 7, id = "H1" } }, "A1")
    local goal = { x = 100, z = 100, yaw = math.pi / 2 }
    local function plan(p, g)
        if math.abs(g.x - goal.x) < 1e-6 then return nil end
        return { { kind = "field", path = { { x = p.x, z = p.z }, { x = g.x, z = g.z } } } }
    end
    lu.assertNotNil(n:backingIn({ x = 0, z = 0, yaw = 0 }, goal, plan))
end
