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

-- opening cut: no free side ----------------------------------------------------

function TestChopperEscort:testOpeningCutDrivesBehind()
    -- false, not nil: the override helper skips nil values
    local r = ChopperEscort.compute(harvester({ pipeSide = false }), unloaderAt(0, -P.openingBehind))
    lu.assertEquals(r.mode, "behind")
    lu.assertAlmostEquals(r.sideOffset, 0, 1e-9)
    lu.assertAlmostEquals(r.longitudinal, -P.openingBehind, 1e-9)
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
    lu.assertTrue(r.speed <= 3 + P.maxSpeedDelta + 1e-9)
end

function TestChopperEscort:testSlowsDownWhenAheadOfTarget()
    local r = ChopperEscort.compute(harvester(), unloaderAt(P.pipeLateral, P.alongOffset + 5))
    lu.assertTrue(r.speed < 3)
    lu.assertTrue(r.speed >= 0)
end

function TestChopperEscort:testNeverReversesOnItsOwn()
    local r = ChopperEscort.compute(harvester({ speed = 0.5 }), unloaderAt(P.pipeLateral, P.alongOffset + 50))
    lu.assertEquals(r.speed, 0)
end

function TestChopperEscort:testCatchUpIsCapped()
    local r = ChopperEscort.compute(harvester(), unloaderAt(P.pipeLateral, P.alongOffset - 100))
    lu.assertAlmostEquals(r.speed, 3 + P.maxSpeedDelta, 1e-9)
end
