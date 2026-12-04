--[[
Headland turn maneuvers (scripts/drive/TurnPlanner.lua), generated at runtime from the turning radius.
Poses are world poses {x, z, yaw} with yaw = atan2(dirX, dirZ): facing +z is yaw 0, left is +x, yaw grows
when turning left. Turn points carry x, z, yaw and curvature (1/m, positive = left).
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/Dubins.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/TurnPlanner.lua")

local R = 5

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

--- row ends at the origin facing +z, next row `w` to the left (+x) going back (-z)
local function plan(w, forwardOffset, radius)
    return TurnPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = w, z = forwardOffset or 0, yaw = math.pi }, radius or R)
end

local function assertEndsAt(turn, x, z, yaw)
    local first, last = turn.points[1], turn.points[#turn.points]
    lu.assertAlmostEquals(first.x, 0, 1e-6)
    lu.assertAlmostEquals(first.z, 0, 1e-6)
    lu.assertAlmostEquals(last.x, x, 1e-6)
    lu.assertAlmostEquals(last.z, z, 1e-6)
    lu.assertAlmostEquals(angleDiff(last.yaw, yaw), 0, 1e-6)
end

local function assertCurvatureWithin(turn, radius)
    for _, p in ipairs(turn.points) do
        lu.assertTrue(math.abs(p.curvature) <= 1 / radius + 1e-9)
    end
end

TestDriveTurnPlanner = {}

function TestDriveTurnPlanner:testWideRowIsAForwardUTurn()
    local turn = plan(2 * R + 4)
    lu.assertEquals(turn.type, "uTurn")
    lu.assertEquals(turn.direction, "left")
    lu.assertAlmostEquals(turn.rowDistance, 2 * R + 4, 1e-9)
    lu.assertAlmostEquals(turn.length, math.pi * R + 4, 1e-6)
    assertEndsAt(turn, 2 * R + 4, 0, math.pi)
    assertCurvatureWithin(turn, R)
end

function TestDriveTurnPlanner:testRowExactlyTwoRadiiAwayIsStillAUTurn()
    lu.assertEquals(plan(2 * R).type, "uTurn")
    -- the Dubins word can be LSR here (zero-length first arc), the maneuver is still a U-turn
    local turn = TurnPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = -2 * R, z = 0, yaw = math.pi }, R, { exitStraight = 4 })
    lu.assertEquals(turn.type, "uTurn")
end

function TestDriveTurnPlanner:testUTurnToTheRight()
    local turn = plan(-(2 * R + 2))
    lu.assertEquals(turn.type, "uTurn")
    lu.assertEquals(turn.direction, "right")
    lu.assertAlmostEquals(turn.rowDistance, 2 * R + 2, 1e-9)
    assertEndsAt(turn, -(2 * R + 2), 0, math.pi)
    for _, p in ipairs(turn.points) do
        lu.assertTrue(p.curvature <= 1e-9)    -- never steers left
    end
end

function TestDriveTurnPlanner:testCloseRowIsABulbTurn()
    local turn = plan(R)
    lu.assertEquals(turn.type, "bulb")
    lu.assertEquals(turn.direction, "left")
    assertEndsAt(turn, R, 0, math.pi)
    assertCurvatureWithin(turn, R)
    -- it swings out to the right first, away from the next row
    lu.assertTrue(turn.points[2].curvature < 0)
end

function TestDriveTurnPlanner:testVeryCloseRowToTheRight()
    local turn = plan(-1)
    lu.assertEquals(turn.type, "bulb")
    lu.assertEquals(turn.direction, "right")
    assertEndsAt(turn, -1, 0, math.pi)
end

function TestDriveTurnPlanner:testTurnStaysInTheHeadland()
    for _, w in ipairs({ -14, -3, 1, 5, 9, 12 }) do
        local turn = plan(w)
        for _, p in ipairs(turn.points) do
            lu.assertTrue(p.z >= -1e-6)       -- never back into the field behind the row end
        end
        lu.assertTrue(turn.depth > 0)
    end
end

function TestDriveTurnPlanner:testDepthIsHowFarTheTurnReachesIntoTheHeadland()
    lu.assertAlmostEquals(plan(2 * R + 4).depth, R, 0.05)
    lu.assertTrue(plan(R).depth > R)          -- a bulb needs more room
end

function TestDriveTurnPlanner:testStaggeredRowEnds()
    local turn = plan(12, 4)
    lu.assertEquals(turn.type, "uTurn")
    assertEndsAt(turn, 12, 4, math.pi)
end

function TestDriveTurnPlanner:testPointsAreDenseAndHeadingsAreConsistent()
    local turn = plan(2 * R + 4)
    for i = 2, #turn.points do
        local a, b = turn.points[i - 1], turn.points[i]
        local d = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        lu.assertTrue(d <= TurnPlanner.DEFAULTS.step + 1e-9)
        -- the heading points from one sample to the next
        local yaw = math.atan2(b.x - a.x, b.z - a.z)
        lu.assertTrue(math.abs(angleDiff(yaw, (a.yaw + b.yaw) / 2)) < 0.05 or
                      math.abs(angleDiff(yaw, b.yaw)) < 0.2)
    end
end

function TestDriveTurnPlanner:testWorksInAnyWorldOrientation()
    -- row ends facing +x (yaw 90 deg): left is -z, next row 14 m to the left going -x
    local turn = TurnPlanner.plan({ x = 100, z = 50, yaw = math.pi / 2 }, { x = 100, z = 36, yaw = -math.pi / 2 }, R)
    lu.assertEquals(turn.type, "uTurn")
    lu.assertEquals(turn.direction, "left")
    lu.assertAlmostEquals(turn.points[#turn.points].z, 36, 1e-6)
    lu.assertTrue(turn.points[3].curvature > 0)
end

function TestDriveTurnPlanner:testOtherManeuversAreDubins()
    -- not a row change: e.g. a 90 degree corner
    local turn = TurnPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = 30, z = 20, yaw = math.pi / 2 }, R)
    lu.assertEquals(turn.type, "dubins")
end

function TestDriveTurnPlanner:testExitStraightLetsTheVehicleSettleBeforeTheRow()
    local turn = TurnPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = 14, z = 0, yaw = math.pi }, R, { exitStraight = 4 })
    lu.assertEquals(turn.type, "uTurn")
    assertEndsAt(turn, 14, 0, math.pi)
    -- the curved part now ends 4 m further out: its straight runs diagonally (4 across, 4 out)
    lu.assertAlmostEquals(turn.length, math.pi * R + 4 * math.sqrt(2) + 4, 1e-6)
    lu.assertAlmostEquals(turn.depth, R + 4, 0.05)
    -- the last 4 m run straight down the next row
    for _, p in ipairs(turn.points) do
        if p.z <= 4 - 1e-6 and p.x > 7 then
            lu.assertAlmostEquals(p.x, 14, 1e-6)
            lu.assertAlmostEquals(angleDiff(p.yaw, math.pi), 0, 1e-6)
            lu.assertEquals(p.curvature, 0)
        end
    end
    local d = math.sqrt((turn.points[#turn.points].z - turn.points[#turn.points - 1].z) ^ 2)
    lu.assertTrue(d <= TurnPlanner.DEFAULTS.step + 1e-9)
end

function TestDriveTurnPlanner:testNoExitStraightByDefault()
    lu.assertEquals(TurnPlanner.DEFAULTS.exitStraight, 0)
    lu.assertAlmostEquals(plan(14).depth, R, 0.05)
end

function TestDriveTurnPlanner:testNoTurnWithoutRadius()
    lu.assertNil(plan(10, 0, 0))
end

function TestDriveTurnPlanner:testStepCanBeChosen()
    local turn = TurnPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = 14, z = 0, yaw = math.pi }, R, { step = 0.25 })
    lu.assertTrue(#turn.points >= (math.pi * R + 4) / 0.25)
end

-- headland corners ---------------------------------------------------------------------------------

--- corner at the origin: arriving along +z (yaw 0), leaving with yawOutDeg (90 = along +x, a left corner)
local function corner(yawOutDeg, params, radius)
    return TurnPlanner.planCorner({ x = 0, z = 0, yaw = 0 }, { x = 0, z = 0, yaw = math.rad(yawOutDeg) },
                                  radius or R, params)
end

--- the driving directions of the legs in order, e.g. "FR" = forward, then reverse
local function legs(turn)
    local word, last = "", nil
    for _, p in ipairs(turn.points) do
        local c = p.forward and "F" or "R"
        if c ~= last then
            word, last = word .. c, c
        end
    end
    return word
end

--- sum of all heading changes along the points
local function totalHeadingChange(turn)
    local sum = 0
    for i = 2, #turn.points do
        sum = sum + math.abs(angleDiff(turn.points[i].yaw, turn.points[i - 1].yaw))
    end
    return sum
end

function TestDriveTurnPlanner:testSharpCornerIsAThreePointTurn()
    -- header 9 m wide, radius 5 m: forwards 5 m past the corner, reverse onto the next side's line
    local turn = corner(90, { workingWidth = 9, overshoot = 0 })
    lu.assertEquals(turn.type, "threePoint")
    lu.assertTrue(turn.reverses)
    lu.assertEquals(turn.direction, "left")
    lu.assertEquals(legs(turn), "FR")
    local cusp = turn.points[turn.cuspIndex]
    lu.assertTrue(cusp.forward)
    lu.assertFalse(turn.points[turn.cuspIndex + 1].forward)
    lu.assertAlmostEquals(cusp.x, 0, 1e-9)
    lu.assertAlmostEquals(cusp.z, R, 1e-6)
    lu.assertAlmostEquals(turn.depth, R, 1e-6)
    -- the reverse ends on the next side's line (z = 0), one radius before the corner, facing along it (+x)
    local last = turn.points[#turn.points]
    lu.assertAlmostEquals(last.x, -R, 1e-6)
    lu.assertAlmostEquals(last.z, 0, 1e-6)
    lu.assertAlmostEquals(angleDiff(last.yaw, math.pi / 2), 0, 1e-6)
    lu.assertAlmostEquals(turn.endPose.x, -R, 1e-6)
    lu.assertAlmostEquals(turn.endPose.z, 0, 1e-6)
    lu.assertAlmostEquals(angleDiff(turn.endPose.yaw, math.pi / 2), 0, 1e-9)
    lu.assertAlmostEquals(turn.length, R + R * math.pi / 2, 1e-6)
end

function TestDriveTurnPlanner:testCornerStartsAtTheCornerHeadingIn()
    local turn = corner(90, { workingWidth = 9 })
    lu.assertAlmostEquals(turn.points[1].x, 0, 1e-9)
    lu.assertAlmostEquals(turn.points[1].z, 0, 1e-9)
    lu.assertAlmostEquals(turn.points[1].yaw, 0, 1e-9)
    for i = 1, turn.cuspIndex do
        lu.assertAlmostEquals(turn.points[i].x, 0, 1e-9)        -- straight on along the side it came
        lu.assertAlmostEquals(turn.points[i].yaw, 0, 1e-9)
    end
end

function TestDriveTurnPlanner:testTheHeadingTurnsOnlyByTheCornerAngle()
    for _, deg in ipairs({ 60, 90, 120, -90 }) do
        local turn = corner(deg, { workingWidth = 7.5 })
        lu.assertAlmostEquals(totalHeadingChange(turn), math.rad(math.abs(deg)), 1e-6)
    end
end

function TestDriveTurnPlanner:testWideHeaderDrivesFurtherPastTheCornerToHarvestIt()
    -- header 12 m: the corner of the swath is 6 m past the corner; then 1 m straight back before the arc
    local turn = corner(90, { workingWidth = 12, overshoot = 0 })
    lu.assertAlmostEquals(turn.points[turn.cuspIndex].z, 6, 1e-6)
    local straightBack = 0
    for i = turn.cuspIndex + 1, #turn.points do
        if math.abs(turn.points[i].x) < 1e-9 then
            straightBack = straightBack + 1
        end
    end
    lu.assertTrue(straightBack >= 2)
    local last = turn.points[#turn.points]
    lu.assertAlmostEquals(last.x, -R, 1e-6)
    lu.assertAlmostEquals(last.z, 0, 1e-6)
    lu.assertAlmostEquals(turn.length, 6 + 1 + R * math.pi / 2, 1e-6)
end

function TestDriveTurnPlanner:testOvershootDrivesALittleFurther()
    local turn = corner(90, { workingWidth = 9, overshoot = 0.5 })
    lu.assertAlmostEquals(turn.points[turn.cuspIndex].z, R + 0.5, 1e-6)
    lu.assertAlmostEquals(turn.points[#turn.points].x, -R, 1e-6)
    lu.assertAlmostEquals(turn.points[#turn.points].z, 0, 1e-6)
    lu.assertTrue(TurnPlanner.DEFAULTS.cornerOvershoot >= 0)
    lu.assertAlmostEquals(corner(90, { workingWidth = 9 }).depth, R + TurnPlanner.DEFAULTS.cornerOvershoot, 1e-6)
end

function TestDriveTurnPlanner:testRightCorner()
    local turn = corner(-90, { workingWidth = 9, overshoot = 0 })
    lu.assertEquals(turn.type, "threePoint")
    lu.assertEquals(turn.direction, "right")
    local last = turn.points[#turn.points]
    lu.assertAlmostEquals(last.x, R, 1e-6)
    lu.assertAlmostEquals(last.z, 0, 1e-6)
    lu.assertAlmostEquals(angleDiff(last.yaw, -math.pi / 2), 0, 1e-6)
end

function TestDriveTurnPlanner:testObtuseCornerReversesOntoTheNextLine()
    -- 120 degrees: further past the corner, the reverse ends R * tan(60) before it on the next side's line
    local turn = corner(120, { workingWidth = 9, overshoot = 0 })
    local t = math.tan(math.rad(60))
    lu.assertAlmostEquals(turn.points[turn.cuspIndex].z, R * t, 1e-6)
    local last = turn.points[#turn.points]
    local outX, outZ = math.sin(math.rad(120)), math.cos(math.rad(120))
    lu.assertAlmostEquals(last.x, -R * t * outX, 1e-6)
    lu.assertAlmostEquals(last.z, -R * t * outZ, 1e-6)
end

function TestDriveTurnPlanner:testReverseArcSteersWithinTheTurningRadius()
    local turn = corner(90, { workingWidth = 9 })
    local steered = 0
    for i = turn.cuspIndex + 1, #turn.points do
        local p = turn.points[i]
        lu.assertTrue(math.abs(p.curvature) <= 1 / R + 1e-9)
        -- backing into a left corner steers right
        lu.assertTrue(p.curvature <= 1e-9)
        if p.curvature < -1e-9 then
            steered = steered + 1
        end
    end
    lu.assertTrue(steered > 5)
end

function TestDriveTurnPlanner:testCornerPointsAreDenseAndDistinct()
    local turn = corner(90, { workingWidth = 7.5 })
    for i = 2, #turn.points do
        local a, b = turn.points[i - 1], turn.points[i]
        local d = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        lu.assertTrue(d <= TurnPlanner.DEFAULTS.step + 1e-9)
        lu.assertTrue(d > 1e-3, "point " .. i .. " repeats the one before")
    end
end

function TestDriveTurnPlanner:testCornerInAnyWorldOrientation()
    -- arriving facing +x (yaw 90), leaving facing -z (yaw 180): a left corner at (100, 50)
    local turn = TurnPlanner.planCorner({ x = 100, z = 50, yaw = math.pi / 2 }, { x = 100, z = 50, yaw = math.pi }, R,
                                        { workingWidth = 9, overshoot = 0 })
    lu.assertEquals(turn.direction, "left")
    lu.assertAlmostEquals(turn.points[turn.cuspIndex].x, 100 + R, 1e-6)
    lu.assertAlmostEquals(turn.points[turn.cuspIndex].z, 50, 1e-6)
    lu.assertAlmostEquals(turn.endPose.x, 100, 1e-6)
    lu.assertAlmostEquals(turn.endPose.z, 50 + R, 1e-6)
end

function TestDriveTurnPlanner:testGentleBendIsFollowedForwards()
    local turn = corner(30, { workingWidth = 9 })
    lu.assertEquals(turn.type, "follow")
    lu.assertFalse(turn.reverses)
    lu.assertEquals(legs(turn), "F")
    lu.assertEquals(#turn.points, 1)
    lu.assertAlmostEquals(turn.length, 0, 1e-9)
    lu.assertAlmostEquals(turn.endPose.x, 0, 1e-9)
    lu.assertAlmostEquals(turn.endPose.z, 0, 1e-9)
    lu.assertAlmostEquals(turn.endPose.yaw, math.rad(30), 1e-9)
end

function TestDriveTurnPlanner:testSmallestReversingCornerCanBeChosen()
    lu.assertTrue(TurnPlanner.DEFAULTS.cornerMinReverseAngle > math.rad(30))
    lu.assertTrue(TurnPlanner.DEFAULTS.cornerMinReverseAngle < math.rad(90))
    lu.assertEquals(corner(30, { minReverseAngle = math.rad(20) }).type, "threePoint")
    lu.assertEquals(corner(60, { minReverseAngle = math.rad(70) }).type, "follow")
end

function TestDriveTurnPlanner:testNoCornerWithoutRadius()
    lu.assertNil(corner(90, nil, 0))
end
