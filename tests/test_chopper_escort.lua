--[[
Where should the unloader drive next to a forage harvester (chopper)?

Conventions (same as GIANTS: a vehicle facing +z has its left side at +x):
  * harvester.dirX/dirZ: unit forward vector, harvester.speed in m/s
  * harvester.turnRate: rad/s, positive = turning to its LEFT
  * harvester.pipeSide: "left", "right", or nil/false (no free side yet: opening cut)
  * result.sideOffset: metres toward the pipe side, result.longitudinal: metres ahead (+) / behind (-),
    both relative to the harvester's centre and heading
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ChopperEscort.lua")

local P = ChopperEscort.DEFAULTS

--- harvester at the origin facing +z (left = +x), pipe on the right, driving 3 m/s straight
local function harvester(overrides)
    local h = { x = 0, z = 0, dirX = 0, dirZ = 1, speed = 3, turnRate = 0, pipeSide = "right",
                distanceToHeadland = 200, isTurning = false }
    for k, v in pairs(overrides or {}) do
        h[k] = v
    end
    return h
end

--- unloader given in the harvester's frame: sideOffset toward the pipe side (right = -x here), longitudinal
local function unloaderAt(sideOffset, longitudinal)
    return { x = -sideOffset, z = longitudinal }
end

local function besideUnloader()
    return unloaderAt(P.pipeLateral, P.alongOffset)
end

local TURN_RIGHT = -1   -- sign of turnRate for a turn toward the pipe side in these tests
local TURN_LEFT = 1

TestChopperEscort = {}

-- beside the pipe -----------------------------------------------------------

function TestChopperEscort:testDrivesBesideThePipeWhenGoingStraight()
    local r = ChopperEscort.compute(harvester(), besideUnloader())
    lu.assertEquals(r.mode, "beside")
    lu.assertAlmostEquals(r.sideOffset, P.pipeLateral, 1e-9)
    lu.assertAlmostEquals(r.longitudinal, P.alongOffset, 1e-9)
end

-- how far the unloader lags behind its place at the pipe (the chopper waits for it) ----------------

function TestChopperEscort:testAtThePipeTheUnloaderDoesNotLag()
    lu.assertAlmostEquals(ChopperEscort.compute(harvester(), besideUnloader()).lag, 0, 1e-9)
end

function TestChopperEscort:testBesideButFurtherBackItLags()
    local r = ChopperEscort.compute(harvester(), unloaderAt(P.pipeLateral, P.alongOffset - 20))
    lu.assertAlmostEquals(r.lag, 20, 1e-9)
end

function TestChopperEscort:testStillBehindTheChopperBeforeMovingOutItLagsToo()
    -- rejoin: it first moves out sideways, its target is level with it, but its place at the pipe is ahead
    local r = ChopperEscort.compute(harvester(), unloaderAt(0, -20))
    lu.assertEquals(r.mode, "rejoin")
    lu.assertAlmostEquals(r.lag, 20 + P.alongOffset, 1e-9)
end

function TestChopperEscort:testBehindTheChopperTheLagIsMeasuredFromItsPlaceBehind()
    local h = harvester({ pipeSide = false, speed = 0 })
    local r = ChopperEscort.compute(h, unloaderAt(0, -30))
    lu.assertEquals(r.mode, "behind")
    lu.assertAlmostEquals(r.lag, 30 + r.longitudinal, 1e-9)
end

function TestChopperEscort:testAnOldPassOfTheTrackNearbyIsNoLag()
    -- beside the chopper, but on the track it drove one row earlier: along the track that is far back
    local trail = { length = function() return 400 end, pointBack = function(_, d) return 0, -d, 0, 1 end,
                    distanceBack = function() return 364 end, pursuitPoint = function() return 0, -10 end }
    local h = harvester({ pipeSide = false, trail = trail })
    local r = ChopperEscort.compute(h, unloaderAt(7, -2))
    lu.assertEquals(r.mode, "behind")
    lu.assertEquals(r.lag, 0)
end

function TestChopperEscort:testTooCloseIsNoLag()
    local h = harvester({ pipeSide = false, speed = 0 })
    lu.assertEquals(ChopperEscort.compute(h, unloaderAt(0, -6)).lag, 0)
end

function TestChopperEscort:testWhileTheChopperTurnsNothingLags()
    local r = ChopperEscort.compute(harvester({ isTurning = true }), unloaderAt(0, -40))
    lu.assertEquals(r.lag, 0)
end

function TestChopperEscort:testAWaitingChopperIsReachedWhileMovingOut()
    -- the chopper waits for its unloader: the unloader moves out sideways while driving on slowly
    local r = ChopperEscort.compute(harvester({ speed = 0 }), unloaderAt(0, -20))
    lu.assertEquals(r.mode, "rejoin")
    lu.assertTrue(r.speed >= P.rejoinSpeed - 1e-9, string.format("%.2f m/s", r.speed))
end

function TestChopperEscort:testRightBehindTheWaitingChopperItDoesNotDriveIntoIt()
    local r = ChopperEscort.compute(harvester({ speed = 0 }), unloaderAt(0, -9))
    lu.assertEquals(r.mode, "rejoin")
    lu.assertEquals(r.speed, 0)
end

function TestChopperEscort:testWorldTargetFollowsHeadingAndPipeSide()
    -- facing +x: left is -z, so a right pipe is at +z
    local h = harvester({ x = 100, z = 50, dirX = 1, dirZ = 0 })
    local r = ChopperEscort.compute(h, { x = 100 + P.alongOffset, z = 50 + P.pipeLateral })
    lu.assertAlmostEquals(r.targetX, 100 + P.alongOffset, 1e-9)
    lu.assertAlmostEquals(r.targetZ, 50 + P.pipeLateral, 1e-9)
end

function TestChopperEscort:testLeftPipeIsOnTheLeft()
    local r = ChopperEscort.compute(harvester({ pipeSide = "left" }), { x = P.pipeLateral, z = P.alongOffset })
    lu.assertEquals(r.mode, "beside")
    lu.assertAlmostEquals(r.targetX, P.pipeLateral, 1e-9)   -- left of a +z facing harvester is +x
end

function TestChopperEscort:testHarvesterValuesOverrideDefaults()
    local r = ChopperEscort.compute(harvester({ pipeLateral = 9 }), unloaderAt(9, P.alongOffset))
    lu.assertAlmostEquals(r.sideOffset, 9, 1e-9)
end

-- yielding when the harvester steers toward the unloader ---------------------

function TestChopperEscort:testSmallestSteerTowardUnloaderMakesItMoveAway()
    local r = ChopperEscort.compute(harvester({ turnRate = TURN_RIGHT * (P.turnDeadband * 2) }), besideUnloader())
    lu.assertEquals(r.mode, "yield")
    lu.assertTrue(r.sideOffset >= P.pipeLateral + P.minYield)
end

function TestChopperEscort:testSensorNoiseBelowDeadbandIsIgnored()
    local r = ChopperEscort.compute(harvester({ turnRate = TURN_RIGHT * (P.turnDeadband / 2) }), besideUnloader())
    lu.assertEquals(r.mode, "beside")
    lu.assertAlmostEquals(r.sideOffset, P.pipeLateral, 1e-9)
end

function TestChopperEscort:testSteeringAwayDoesNotChangeTheDistance()
    local r = ChopperEscort.compute(harvester({ turnRate = TURN_LEFT * 0.05 }), besideUnloader())
    lu.assertEquals(r.mode, "beside")
    lu.assertAlmostEquals(r.sideOffset, P.pipeLateral, 1e-9)
end

function TestChopperEscort:testStrongerSteeringMeansMoreRoom()
    local small = ChopperEscort.compute(harvester({ turnRate = TURN_RIGHT * 0.02 }), besideUnloader())
    local larger = ChopperEscort.compute(harvester({ turnRate = TURN_RIGHT * 0.06 }), besideUnloader())
    lu.assertTrue(larger.sideOffset > small.sideOffset)
end

function TestChopperEscort:testSharpTurnTowardUnloaderMakesItFallBehind()
    local r = ChopperEscort.compute(harvester({ turnRate = TURN_RIGHT * 0.4 }), besideUnloader())
    lu.assertEquals(r.mode, "fallBack")
    lu.assertTrue(r.longitudinal <= -P.followDistance + 1e-9)
    lu.assertTrue(r.sideOffset >= 0)          -- stays on its own side, diagonally behind
end

function TestChopperEscort:testStandingHarvesterCannotCauseNaN()
    local r = ChopperEscort.compute(harvester({ speed = 0, turnRate = TURN_RIGHT * 0.3 }), besideUnloader())
    lu.assertEquals(r.mode, "beside")
    lu.assertTrue(r.targetX == r.targetX and r.targetZ == r.targetZ)
end

-- headland -------------------------------------------------------------------

function TestChopperEscort:testGivesMoreRoomBeforeTheHeadland()
    local r = ChopperEscort.compute(harvester({ distanceToHeadland = P.headlandDistance - 5 }), besideUnloader())
    lu.assertEquals(r.mode, "headland")
    lu.assertTrue(r.sideOffset >= P.pipeLateral + P.headlandExtraLateral - 1e-9)
    lu.assertTrue(r.longitudinal <= P.alongOffset - P.headlandDropBack + 1e-9)
end

function TestChopperEscort:testHeadlandFarAwayChangesNothing()
    local r = ChopperEscort.compute(harvester({ distanceToHeadland = P.headlandDistance + 5 }), besideUnloader())
    lu.assertEquals(r.mode, "beside")
end

function TestChopperEscort:testUnknownHeadlandDistanceChangesNothing()
    local r = ChopperEscort.compute(harvester({ distanceToHeadland = nil }), besideUnloader())
    lu.assertEquals(r.mode, "beside")
end

function TestChopperEscort:testYieldingStillAppliesNearTheHeadland()
    local plain = ChopperEscort.compute(harvester({ distanceToHeadland = 10 }), besideUnloader())
    local steering = ChopperEscort.compute(harvester({ distanceToHeadland = 10, turnRate = TURN_RIGHT * 0.06 }), besideUnloader())
    lu.assertTrue(steering.sideOffset > plain.sideOffset)
end

-- turning at the headland ----------------------------------------------------

function TestChopperEscort:testTurnAwayFromUnloaderGoesDiagonallyBehind()
    local r = ChopperEscort.compute(harvester({ isTurning = true, turnRate = TURN_LEFT * 0.3 }), besideUnloader())
    lu.assertEquals(r.mode, "turn")
    lu.assertTrue(r.longitudinal <= -P.followDistance + 1e-9)
    lu.assertAlmostEquals(r.sideOffset, P.diagonalLateral, 1e-9)
end

function TestChopperEscort:testTurnTowardUnloaderGoesStraightBehind()
    local r = ChopperEscort.compute(harvester({ isTurning = true, turnRate = TURN_RIGHT * 0.3 }), besideUnloader())
    lu.assertEquals(r.mode, "turn")
    lu.assertTrue(r.longitudinal <= -P.followDistance + 1e-9)
    lu.assertAlmostEquals(r.sideOffset, 0, 1e-9)
end

-- getting back to the pipe after the turn ----------------------------------------

function TestChopperEscort:testRejoinMovesSidewaysBeforeMovingForward()
    -- right after the turn the unloader is straight behind: it must not drive into the harvester's back
    local r = ChopperEscort.compute(harvester(), unloaderAt(0, -P.followDistance))
    lu.assertEquals(r.mode, "rejoin")
    lu.assertAlmostEquals(r.sideOffset, P.pipeLateral, 1e-9)
    lu.assertAlmostEquals(r.longitudinal, -P.followDistance, 1e-9)
end

function TestChopperEscort:testRejoinEndsOnceFarEnoughToTheSide()
    local r = ChopperEscort.compute(harvester(), unloaderAt(P.pipeLateral * P.rejoinLateralShare, -P.followDistance))
    lu.assertEquals(r.mode, "beside")
end

function TestChopperEscort:testUnloaderAlreadyAheadAndBesideIsNotARejoin()
    local r = ChopperEscort.compute(harvester(), unloaderAt(1, 6))
    lu.assertNotEquals(r.mode, "rejoin")
end

-- speed --------------------------------------------------------------------------

function TestChopperEscort:testSpeedMatchesHarvesterWhenInPlace()
    local r = ChopperEscort.compute(harvester(), besideUnloader())
    lu.assertAlmostEquals(r.speed, 3, 1e-9)
end


function TestChopperEscort:testCatchesUpWhenBehindTarget()
    local r = ChopperEscort.compute(harvester(), unloaderAt(P.pipeLateral, P.alongOffset - 5))
    lu.assertTrue(r.speed > 3)
end

function TestChopperEscort:testSlowsDownWhenAheadOfTarget()
    local r = ChopperEscort.compute(harvester(), unloaderAt(P.pipeLateral, P.alongOffset + 5))
    lu.assertTrue(r.speed < 3)
    lu.assertTrue(r.speed >= 0)
end

function TestChopperEscort:testNeverReversesOnItsOwn()
    local r = ChopperEscort.compute(harvester({ speed = 0.5 }), unloaderAt(P.pipeLateral, P.alongOffset + 50))
    lu.assertEquals(r.speed, 0)
    lu.assertTrue(r.moveForwards)
end

function TestChopperEscort:testFarBehindCatchesUpAtFieldTopSpeed()
    local r = ChopperEscort.compute(harvester({ speed = 10 / 3.6 }), unloaderAt(P.pipeLateral, P.alongOffset - 50))
    lu.assertAlmostEquals(r.speed, P.maxFieldSpeed, 1e-9)
    lu.assertAlmostEquals(P.maxFieldSpeed, 40 / 3.6, 1e-9)
end

function TestChopperEscort:testNeverFasterThanFieldTopSpeed()
    local r = ChopperEscort.compute(harvester({ speed = 18 / 3.6 }), unloaderAt(P.pipeLateral, P.alongOffset - 500))
    lu.assertAlmostEquals(r.speed, P.maxFieldSpeed, 1e-9)
end

function TestChopperEscort:testCloseBehindOnlyAsFastAsItCanBrakeToTheHarvestersSpeed()
    local v, behind = 10 / 3.6, 3
    local r = ChopperEscort.compute(harvester({ speed = v }), unloaderAt(P.pipeLateral, P.alongOffset - behind))
    lu.assertTrue(r.speed > v)
    lu.assertTrue(r.speed - v <= math.sqrt(2 * P.approachDeceleration * behind) + 1e-9)
end

function TestChopperEscort:testFastHarvesterIsCaughtUpWith()
    local v = 20 / 3.6
    local r = ChopperEscort.compute(harvester({ speed = v }), unloaderAt(P.pipeLateral, P.alongOffset - 20))
    lu.assertTrue(r.speed > v + 1)
end

-- which side: only where it is harvested ------------------------------------------

local function sideOf(r)
    if r.mode == "behind" then
        return "behind"
    end
    return r.side
end

function TestChopperEscort:testFreeLeftOnlyDrivesLeft()
    local r = ChopperEscort.compute(harvester({ pipeSide = false, freeLeft = true, freeRight = false }),
                                    { x = P.pipeLateral, z = P.alongOffset })
    lu.assertEquals(sideOf(r), "left")
    lu.assertAlmostEquals(r.targetX, P.pipeLateral, 1e-9)
end

function TestChopperEscort:testFreeRightOnlyDrivesRight()
    local r = ChopperEscort.compute(harvester({ pipeSide = false, freeLeft = false, freeRight = true }), besideUnloader())
    lu.assertEquals(sideOf(r), "right")
end

function TestChopperEscort:testBothFreeClockwiseDrivesLeft()
    local r = ChopperEscort.compute(harvester({ freeLeft = true, freeRight = true, circling = "clockwise" }),
                                    besideUnloader())
    lu.assertEquals(r.side, "left")
end

function TestChopperEscort:testBothFreeCounterclockwiseDrivesRight()
    local r = ChopperEscort.compute(harvester({ freeLeft = true, freeRight = true, circling = "counterclockwise" }),
                                    besideUnloader())
    lu.assertEquals(r.side, "right")
end

function TestChopperEscort:testBothFreeWithoutDirectionKeepsTheCourseSide()
    local r = ChopperEscort.compute(harvester({ pipeSide = "right", freeLeft = true, freeRight = true }),
                                    besideUnloader())
    lu.assertEquals(r.side, "right")
end

function TestChopperEscort:testNoFreeSideDrivesBehind()
    local r = ChopperEscort.compute(harvester({ pipeSide = false }), unloaderAt(0, -12))
    lu.assertEquals(r.mode, "behind")
end

function TestChopperEscort:testPipeSideAloneStillMeansThatSideIsFree()
    local r = ChopperEscort.compute(harvester({ pipeSide = "left" }), { x = P.pipeLateral, z = P.alongOffset })
    lu.assertEquals(r.side, "left")
end

-- the harvester driver decides -------------------------------------------------------

function TestChopperEscort:testDriverChoosesAFreeSide()
    local r = ChopperEscort.compute(harvester({ freeLeft = true, freeRight = true, circling = "clockwise",
                                                unloaderSide = "right" }), besideUnloader())
    lu.assertEquals(r.side, "right")
end

function TestChopperEscort:testDriverChoiceIntoStandingCropMeansBehind()
    local r = ChopperEscort.compute(harvester({ pipeSide = false, freeLeft = true, freeRight = false,
                                                unloaderSide = "right" }), unloaderAt(0, -12))
    lu.assertEquals(r.mode, "behind")
end

function TestChopperEscort:testDriverWantsItBehind()
    local r = ChopperEscort.compute(harvester({ pipeSide = "left", unloaderSide = "behind" }), unloaderAt(0, -12))
    lu.assertEquals(r.mode, "behind")
end

function TestChopperEscort:testAutomaticIsTheDefaultChoice()
    local r = ChopperEscort.compute(harvester({ pipeSide = "left", unloaderSide = "auto" }),
                                    { x = P.pipeLateral, z = P.alongOffset })
    lu.assertEquals(r.side, "left")
end

-- behind the harvester: gap, pipe reach, lane ------------------------------------------

local function behindHarvester(overrides)
    local h = harvester({ pipeSide = false })
    for k, v in pairs(overrides or {}) do
        h[k] = v
    end
    return h
end

local function expectedGap(speed)
    return math.min(P.behindMinGap + P.behindGapTime * speed, P.pipeReach - P.unloaderLoadOffset)
end

function TestChopperEscort:testBehindKeepsASpeedDependentGap()
    local v = 5 / 3.6
    local r = ChopperEscort.compute(behindHarvester({ speed = v }), unloaderAt(0, -12))
    lu.assertAlmostEquals(r.gap, P.behindMinGap + P.behindGapTime * v, 1e-9)
    lu.assertAlmostEquals(r.longitudinal, -(P.harvesterRearOffset + r.gap + P.unloaderFrontOffset), 1e-9)
end

function TestChopperEscort:testSlowerHarvesterMeansSmallerGapButAtLeastTheMinimum()
    local slow = ChopperEscort.compute(behindHarvester({ speed = 5 / 3.6 }), unloaderAt(0, -12))
    local normal = ChopperEscort.compute(behindHarvester({ speed = 10 / 3.6 }), unloaderAt(0, -12))
    local standing = ChopperEscort.compute(behindHarvester({ speed = 0 }), unloaderAt(0, -12))
    lu.assertTrue(slow.gap < normal.gap)
    lu.assertAlmostEquals(standing.gap, P.behindMinGap, 1e-9)
end

function TestChopperEscort:testTheTrailerStaysInPipeReach()
    local r = ChopperEscort.compute(behindHarvester({ speed = 20 / 3.6 }), unloaderAt(0, -12))
    lu.assertAlmostEquals(r.gap, expectedGap(20 / 3.6), 1e-9)
    lu.assertTrue(r.gap + P.unloaderLoadOffset <= P.pipeReach + 1e-9)
end

function TestChopperEscort:testBehindLimitsTheHarvesterSpeed()
    local r = ChopperEscort.compute(behindHarvester({ speed = 15 / 3.6 }), unloaderAt(0, -12))
    lu.assertAlmostEquals(r.harvesterMaxSpeed, P.behindHarvesterMaxSpeed, 1e-9)
    lu.assertAlmostEquals(P.behindHarvesterMaxSpeed, 10 / 3.6, 1e-9)
end

function TestChopperEscort:testBesideDoesNotLimitTheHarvesterSpeed()
    local r = ChopperEscort.compute(harvester({ speed = 20 / 3.6 }), besideUnloader())
    lu.assertNil(r.harvesterMaxSpeed)
end

function TestChopperEscort:testBehindStaysInTheLaneTheHarvesterCuts()
    local r = ChopperEscort.compute(behindHarvester({ workingWidth = 7.5, behindLateral = 5 }),
                                    { x = 0, z = -12, width = 3 })
    lu.assertAlmostEquals(r.maxLateralOffset, 2.25, 1e-9)
    lu.assertAlmostEquals(math.abs(r.sideOffset), 2.25, 1e-9)
end

function TestChopperEscort:testLaneNarrowerThanTheUnloaderMeansStraightBehind()
    local r = ChopperEscort.compute(behindHarvester({ workingWidth = 2.5, behindLateral = 1 }),
                                    { x = 0, z = -12, width = 3 })
    lu.assertAlmostEquals(r.sideOffset, 0, 1e-9)
end

function TestChopperEscort:testBehindAndHarvesterStopsThenTheUnloaderStops()
    local h = behindHarvester({ speed = 0 })
    local r0 = ChopperEscort.compute(h, unloaderAt(0, 0))
    local r = ChopperEscort.compute(h, unloaderAt(0, r0.longitudinal))
    lu.assertEquals(r.speed, 0)
end

function TestChopperEscort:testHarvesterReversesTheUnloaderBacksOffToo()
    local h = behindHarvester({ speed = 1, reversing = true })
    local r0 = ChopperEscort.compute(h, unloaderAt(0, 0))
    local inPlace = ChopperEscort.compute(h, unloaderAt(0, r0.longitudinal))
    lu.assertFalse(inPlace.moveForwards)
    lu.assertAlmostEquals(inPlace.speed, 1, 1e-9)
    local tooClose = ChopperEscort.compute(h, unloaderAt(0, r0.longitudinal + 2))
    lu.assertFalse(tooClose.moveForwards)
    lu.assertTrue(tooClose.speed > 1)
end

function TestChopperEscort:testDrivingForwardIsTheNormalCase()
    lu.assertTrue(ChopperEscort.compute(harvester(), besideUnloader()).moveForwards)
end
function TestChopperEscort:testMidDistanceApproachIsLimitedByBraking()
    -- 20 m behind: the plain gain would ask for 10 m/s more, braking to the harvester's speed allows ~8.9 m/s
    local v, behind = 0.5, 20
    local r = ChopperEscort.compute(harvester({ speed = v }), unloaderAt(P.pipeLateral, P.alongOffset - behind))
    lu.assertAlmostEquals(r.speed - v, math.sqrt(2 * P.approachDeceleration * behind), 1e-9)
end
-- following the harvester's driven track (trail) ------------------------------
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/HarvesterTrail.lua")

--- row 1 along +z from z = 0 to 50, a 180 degree left turn with radius 4, then 5 m down row 2 (x = 8):
--- the harvester is at (8, 45) facing -z, its left is -x, the pipe on the right (+x, the harvested side)
local function turnedHarvester(overrides)
    local trail = HarvesterTrail.new()
    for z = 0, 50, 0.1 do trail:add(0, z) end
    for a = 0, math.pi, 0.02 do trail:add(4 - 4 * math.cos(a), 50 + 4 * math.sin(a)) end
    for z = 50, 45, -0.1 do trail:add(8, z) end
    local h = { x = 8, z = 45, dirX = 0, dirZ = -1, speed = 10 / 3.6, turnRate = TURN_LEFT * 0.3,
                pipeSide = "right", distanceToHeadland = 200, isTurning = true, trail = trail }
    for k, v in pairs(overrides or {}) do h[k] = v end
    return h, trail
end

local function assertOnTrail(trail, x, z)
    local _, offset = trail:distanceBack(x, z)
    lu.assertTrue(offset < 0.1, string.format("%.2f m neben der Spur", offset))
end

function TestChopperEscort:testInTheTurnTheTargetIsOnTheDrivenTrack()
    local h, trail = turnedHarvester()
    local r = ChopperEscort.compute(h, { x = 0, z = 40 })
    lu.assertEquals(r.mode, "turn")
    assertOnTrail(trail, r.targetX, r.targetZ)
    lu.assertAlmostEquals(trail:distanceBack(r.targetX, r.targetZ), P.followDistance, 0.1)
    lu.assertTrue(r.targetZ > 50, "Ziel liegt im Wendebogen")
end

function TestChopperEscort:testInTheTurnTheDistanceIsMeasuredAlongTheTrack()
    -- the unloader is still on row 1 at z = 30, about 38 m back along the track but "ahead" of the turned harvester
    local h = turnedHarvester()
    local r = ChopperEscort.compute(h, { x = 0, z = 30 })
    lu.assertTrue(r.speed > h.speed, "muss aufholen")
    lu.assertTrue(r.moveForwards)
end

function TestChopperEscort:testInTheTurnTooCloseAlongTheTrackSlowsDown()
    local h, trail = turnedHarvester()
    local x, z = trail:pointBack(P.followDistance - 4)
    local r = ChopperEscort.compute(h, { x = x, z = z })
    lu.assertTrue(r.speed < h.speed)
    lu.assertTrue(r.moveForwards)
end

function TestChopperEscort:testInTheTurnTheUnloaderSteersAlongTheTrackNotAcrossIt()
    local h, trail = turnedHarvester()
    local r = ChopperEscort.compute(h, { x = 0, z = 30 })
    assertOnTrail(trail, r.aimX, r.aimZ)
    local aimBack = trail:distanceBack(r.aimX, r.aimZ)
    lu.assertAlmostEquals(aimBack, trail:distanceBack(0, 30) - P.trailLookahead, 0.1)
end

function TestChopperEscort:testBehindTheTargetIsOnTheDrivenTrack()
    local h, trail = turnedHarvester({ isTurning = false, turnRate = 0, pipeSide = false,
                                       freeLeft = false, freeRight = false })
    local r = ChopperEscort.compute(h, { x = 0, z = 40 })
    lu.assertEquals(r.mode, "behind")
    assertOnTrail(trail, r.targetX, r.targetZ)
    lu.assertAlmostEquals(trail:distanceBack(r.targetX, r.targetZ), -r.longitudinal, 0.1)
end

function TestChopperEscort:testFallingBackTheTargetIsOnTheDrivenTrack()
    local h, trail = turnedHarvester({ isTurning = false, turnRate = TURN_RIGHT * 0.4 })
    local r = ChopperEscort.compute(h, { x = 15, z = 47 })
    lu.assertEquals(r.mode, "fallBack")
    assertOnTrail(trail, r.targetX, r.targetZ)
    lu.assertAlmostEquals(trail:distanceBack(r.targetX, r.targetZ), P.followDistance, 0.1)
end

function TestChopperEscort:testBesideTheUnloaderAimsAheadOfTheTarget()
    local r = ChopperEscort.compute(harvester(), besideUnloader())
    lu.assertAlmostEquals(r.aimX, r.targetX, 1e-9)
    lu.assertAlmostEquals(r.aimZ, r.targetZ + P.aimLead, 1e-9)
end

function TestChopperEscort:testWithoutTrailTheTurnTargetIsBehindTheHarvester()
    local r = ChopperEscort.compute(harvester({ isTurning = true, turnRate = TURN_LEFT * 0.3 }), unloaderAt(0, -12))
    lu.assertEquals(r.mode, "turn")
    lu.assertAlmostEquals(r.longitudinal, -P.followDistance, 1e-9)
end

-- the target is a pose: position and heading ---------------------------------------------------------

function TestChopperEscort:testTheTargetHasTheHarvesterHeadingBesideIt()
    local r = ChopperEscort.compute(harvester({ dirX = 1, dirZ = 0 }), { x = -2, z = -7 })
    lu.assertAlmostEquals(r.targetDirX, 1, 1e-9)
    lu.assertAlmostEquals(r.targetDirZ, 0, 1e-9)
end

function TestChopperEscort:testOnTheTrackTheTargetHasTheTrackHeading()
    local h, trail = turnedHarvester()
    local r = ChopperEscort.compute(h, { x = 0, z = 40 })
    local _, _, dirX, dirZ = trail:pointBack(P.followDistance)
    lu.assertAlmostEquals(r.targetDirX, dirX, 1e-9)
    lu.assertAlmostEquals(r.targetDirZ, dirZ, 1e-9)
end

-- not running away from the chopper ------------------------------------------

--- unloader 30 m too far behind in the chopper's lane, facing (unit vector) dirX, dirZ
local function farBehindFacing(dirX, dirZ)
    local u = unloaderAt(P.pipeLateral, P.alongOffset - 30)
    u.dirX, u.dirZ = dirX, dirZ
    return u
end

function TestChopperEscort:testFacingTheChopperCatchesUpFast()
    local r = ChopperEscort.compute(harvester(), farBehindFacing(0, 1))
    lu.assertTrue(r.speed > P.awaySpeed + 1)
end

function TestChopperEscort:testFacingAwayFromTheChopperNoCatchUpSpeed()
    local r = ChopperEscort.compute(harvester({ speed = 2 }), farBehindFacing(0, -1))
    lu.assertTrue(r.speed <= P.awaySpeed + 1e-9)
end

function TestChopperEscort:testFacingAwayButChopperFasterKeepsChopperSpeed()
    local r = ChopperEscort.compute(harvester({ speed = 4 }), farBehindFacing(0, -1))
    lu.assertTrue(r.speed >= 4 - 1e-9)
    lu.assertTrue(r.speed <= math.max(P.awaySpeed, 4) + 1e-9)
end

function TestChopperEscort:testBesideAndSlightlyAheadIsNotDrivingAway()
    local u = unloaderAt(P.pipeLateral, P.alongOffset + 3)
    u.dirX, u.dirZ = 0, 1
    local withDir = ChopperEscort.compute(harvester(), u)
    local without = ChopperEscort.compute(harvester(), unloaderAt(P.pipeLateral, P.alongOffset + 3))
    lu.assertAlmostEquals(withDir.speed, without.speed, 1e-9)
end

function TestChopperEscort:testFarAwayAndMovingSlightlyAwayNoCatchUpSpeed()
    -- 60 m to the side, heading a little away from the chopper
    local u = { x = -60, z = -10, dirX = -0.2, dirZ = math.sqrt(1 - 0.04) }
    local r = ChopperEscort.compute(harvester({ speed = 2 }), u)
    lu.assertTrue(r.speed <= P.awaySpeed + 1e-9)
end