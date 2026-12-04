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