--[[
Harvester driver (scripts/drive/HarvesterDriver.lua), single updates with given poses.
Closed-loop behaviour with the simulated vehicle is in test_drive_sim_driving.lua.

driver:update(dt, pose) with pose = {x, z, dirX, dirZ, speed} returns the command for
AIVehicleUtil.driveToPoint: localX/localZ (left +x, forward +z), speed (m/s), maxSpeedKmh, moveForwards,
allowedToDrive, finished. driver:getState() is the harvester state ChopperEscort.compute expects.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/Dubins.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/TurnPlanner.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/DrivePath.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/HarvesterDriver.lua")
dofile(ROOT .. "/tests/sim/Courses.lua")

local PARAMS = { turningRadius = 5, turnRadiusMargin = 1.2, workingSpeed = 3, turnSpeed = 1.5 }

local function newDriver(course, overrides)
    local p = {}
    for k, v in pairs(PARAMS) do
        p[k] = v
    end
    for k, v in pairs(overrides or {}) do
        p[k] = v
    end
    return HarvesterDriver.new(course or SimCourses.twoRows(60, 14, "left"), p)
end

local function pose(x, z, yaw, speed)
    yaw = yaw or 0
    return { x = x, z = z, dirX = math.sin(yaw), dirZ = math.cos(yaw), speed = speed or 3 }
end

--- pose on the generated path at distance s, heading along the path
local function poseOnPath(driver, s, speed)
    local path = driver:getPath()
    local x, z, i = DrivePath.pointAt(path, s)
    return pose(x, z, path.points[i].yaw, speed)
end

local function sOfTurn(driver, fraction)
    local turn = driver:getPath().turns[1]
    local a = driver:getPath().points[turn.startIndex].s
    local b = driver:getPath().points[turn.endIndex].s
    return a + (b - a) * fraction
end

TestDriveHarvesterDriver = {}

-- configuration ----------------------------------------------------------------------

function TestDriveHarvesterDriver:testTurnsArePlannedWithAMargin()
    local driver = newDriver()
    lu.assertAlmostEquals(driver:getTurnRadius(), 6, 1e-9)
    lu.assertEquals(driver:getPath().turns[1].type, "uTurn")    -- 14 m >= 2 * 6 m
end

function TestDriveHarvesterDriver:testTurnsEndWithAStraightOnTheNextRow()
    local driver = newDriver()
    lu.assertTrue(HarvesterDriver.DEFAULTS.turnExitStraight > 0)
    lu.assertAlmostEquals(driver:getPath().turns[1].depth, 6 + HarvesterDriver.DEFAULTS.turnExitStraight, 0.05)
end

function TestDriveHarvesterDriver:testDefaultsAreUsed()
    local driver = HarvesterDriver.new(SimCourses.straight(50))
    local cmd = driver:update(0.1, pose(0, 0, 0, 0))
    lu.assertAlmostEquals(cmd.speed, HarvesterDriver.DEFAULTS.workingSpeed, 1e-9)
end

function TestDriveHarvesterDriver:testNoStateBeforeTheFirstUpdate()
    lu.assertNil(newDriver():getState())
end

-- steering ----------------------------------------------------------------------------

function TestDriveHarvesterDriver:testOnTheRowTheTargetIsStraightAhead()
    local driver = newDriver()
    local cmd = driver:update(0.1, pose(0, 10))
    lu.assertAlmostEquals(cmd.localX, 0, 1e-9)
    lu.assertTrue(cmd.localZ > 0)
    lu.assertTrue(cmd.moveForwards)
    lu.assertTrue(cmd.allowedToDrive)
    lu.assertFalse(cmd.finished)
end

function TestDriveHarvesterDriver:testRightOfTheRowItSteersLeft()
    local driver = newDriver()
    local cmd = driver:update(0.1, pose(-1, 10))     -- facing +z, -x is right of the row
    lu.assertTrue(cmd.localX > 0)
end

function TestDriveHarvesterDriver:testLookaheadGrowsWithSpeedWithinLimits()
    local d = HarvesterDriver.DEFAULTS
    local slow = newDriver():update(0.1, pose(0, 10, 0, 0))
    lu.assertAlmostEquals(slow.localZ, d.minLookahead, 1e-9)
    local medium = newDriver():update(0.1, pose(0, 10, 0, 3))
    lu.assertAlmostEquals(medium.localZ, math.max(d.minLookahead, math.min(d.maxLookahead, 3 * d.lookaheadTime)), 1e-9)
    local fast = newDriver():update(0.1, pose(0, 10, 0, 100))
    lu.assertAlmostEquals(fast.localZ, d.maxLookahead, 1e-9)
end

function TestDriveHarvesterDriver:testStartsWhereTheVehicleIsOnTheCourse()
    -- vehicle placed in the middle of row 2: progress is found there, not at the course start
    local driver = newDriver()
    driver:update(0.1, pose(14, 30, math.pi))
    lu.assertTrue(driver:getProgress() > 60)
    lu.assertNil(driver:getState().distanceToHeadland)
end

-- speed ---------------------------------------------------------------------------------

function TestDriveHarvesterDriver:testWorkingSpeedOnTheRow()
    local cmd = newDriver():update(0.1, pose(0, 5))
    lu.assertAlmostEquals(cmd.speed, 3, 1e-9)
    lu.assertAlmostEquals(cmd.maxSpeedKmh, 3 * 3.6, 1e-9)
end

function TestDriveHarvesterDriver:testSlowsDownBeforeTheTurn()
    local speeds = {}
    for _, z in ipairs({ 30, 54, 57, 59.9 }) do
        table.insert(speeds, newDriver():update(0.1, pose(0, z)).speed)
    end
    lu.assertAlmostEquals(speeds[1], 3, 1e-9)
    for i = 2, #speeds do
        lu.assertTrue(speeds[i] < speeds[i - 1])
    end
    lu.assertTrue(speeds[#speeds] >= 1.5 - 1e-9)
    lu.assertAlmostEquals(speeds[#speeds], 1.5, 0.1)
end

function TestDriveHarvesterDriver:testTurnSpeedInTheTurn()
    local driver = newDriver()
    local cmd = driver:update(0.1, poseOnPath(driver, sOfTurn(driver, 0.5), 1.5))
    lu.assertAlmostEquals(cmd.speed, 1.5, 1e-9)
end

function TestDriveHarvesterDriver:testSlowsDownInTightCurvesOnTheRow()
    -- a 20 m radius curve on the row: lateral acceleration limit applies before and in it
    local course = SimCourses.curve(20, math.pi / 2, "left")
    local driver = newDriver(course, { maxLateralAcceleration = 0.2 })
    local inCurve = driver:update(0.1, poseOnPath(driver, 30)).speed
    lu.assertAlmostEquals(inCurve, math.sqrt(0.2 * 20), 0.15)
    lu.assertTrue(inCurve < 3)
end

function TestDriveHarvesterDriver:testSlowsDownToTheCourseEndAndStops()
    local course = SimCourses.straight(50)
    local before = newDriver(course):update(0.1, pose(0, 45)).speed
    lu.assertTrue(before < 3)
    lu.assertTrue(before > 0)
    local nearly = newDriver(course):update(0.1, pose(0, 49.5)).speed
    lu.assertTrue(nearly >= HarvesterDriver.DEFAULTS.creepSpeed - 1e-9)
    lu.assertTrue(nearly < before)
    local driver = newDriver(course)
    local cmd = driver:update(0.1, pose(0, 49.9))
    lu.assertEquals(cmd.speed, 0)
    lu.assertFalse(cmd.allowedToDrive)
    lu.assertTrue(cmd.finished)
    lu.assertTrue(driver:isFinished())
end

function TestDriveHarvesterDriver:testFinishedStaysFinished()
    local course = SimCourses.straight(50)
    local driver = newDriver(course)
    driver:update(0.1, pose(0, 50))
    lu.assertTrue(driver:update(0.1, pose(0, 49)).finished)
end

-- waiting for the unloader ---------------------------------------------------------------

function TestDriveHarvesterDriver:testWaitForUnloadStopsOnTheSpotAndResumes()
    local driver = newDriver()
    driver:setWaitForUnload(true)
    lu.assertTrue(driver:isWaitingForUnload())
    local cmd = driver:update(0.1, pose(0, 10))
    lu.assertEquals(cmd.speed, 0)
    lu.assertEquals(cmd.maxSpeedKmh, 0)
    lu.assertFalse(cmd.allowedToDrive)
    lu.assertFalse(cmd.finished)
    driver:setWaitForUnload(false)
    cmd = driver:update(0.1, pose(0, 10))
    lu.assertAlmostEquals(cmd.speed, 3, 1e-9)
    lu.assertTrue(cmd.allowedToDrive)
end

-- harvester state for the escort ------------------------------------------------------------

function TestDriveHarvesterDriver:testStateCopiesThePose()
    local driver = newDriver()
    driver:update(0.1, pose(0.2, 10, 0.1, 2.5))
    local s = driver:getState()
    lu.assertEquals(s.x, 0.2)
    lu.assertEquals(s.z, 10)
    lu.assertAlmostEquals(s.dirX, math.sin(0.1), 1e-12)
    lu.assertAlmostEquals(s.dirZ, math.cos(0.1), 1e-12)
    lu.assertEquals(s.speed, 2.5)
end

function TestDriveHarvesterDriver:testDistanceToHeadlandAlongTheCourse()
    local driver = newDriver()
    driver:update(0.1, pose(0, 12))
    lu.assertAlmostEquals(driver:getState().distanceToHeadland, 48, 1e-9)
    driver:update(0.1, pose(0.5, 30))
    lu.assertAlmostEquals(driver:getState().distanceToHeadland, 30, 1e-9)
end

function TestDriveHarvesterDriver:testNoHeadlandAfterTheLastTurn()
    local driver = newDriver()
    driver:update(0.1, pose(14, 50, math.pi))
    lu.assertNil(driver:getState().distanceToHeadland)
end

function TestDriveHarvesterDriver:testIsTurningOnlyInTheTurn()
    local driver = newDriver()
    driver:update(0.1, pose(0, 30))
    lu.assertFalse(driver:getState().isTurning)
    driver:update(0.1, poseOnPath(driver, sOfTurn(driver, 0.3)))
    lu.assertTrue(driver:getState().isTurning)
    driver:update(0.1, pose(14, 55, math.pi))
    lu.assertFalse(driver:getState().isTurning)
end

function TestDriveHarvesterDriver:testPipeSideFollowsTheHarvestedSide()
    local driver = newDriver()                       -- row 1 harvested right, row 2 left
    driver:update(0.1, pose(0, 30))
    lu.assertEquals(driver:getState().pipeSide, "right")
    -- during the turn the pipe stays where the unloader is: the side of the row just finished
    driver:update(0.1, poseOnPath(driver, sOfTurn(driver, 0.5)))
    lu.assertEquals(driver:getState().pipeSide, "right")
    driver:update(0.1, pose(14, 50, math.pi))
    lu.assertEquals(driver:getState().pipeSide, "left")
end

function TestDriveHarvesterDriver:testNoHarvestedSideMeansNoPipeSide()
    local course = SimCourses.straight(50)
    for _, wp in ipairs(course.waypoints) do
        wp.harvestedSide = nil
    end
    local driver = newDriver(course)
    driver:update(0.1, pose(0, 10))
    lu.assertEquals(driver:getState().pipeSide, false)
end

function TestDriveHarvesterDriver:testTurnRateSign()
    local driver = newDriver(SimCourses.twoRows(60, 14, "left"))
    driver:update(0.1, poseOnPath(driver, sOfTurn(driver, 0.5), 1.5))
    lu.assertTrue(driver:getState().turnRate > 0.05)        -- left turn
    driver = newDriver(SimCourses.twoRows(60, 14, "right"))
    driver:update(0.1, poseOnPath(driver, sOfTurn(driver, 0.5), 1.5))
    lu.assertTrue(driver:getState().turnRate < -0.05)       -- right turn
end

function TestDriveHarvesterDriver:testTurnRateIsCurvatureTimesSpeed()
    local driver = newDriver(SimCourses.twoRows(60, 14, "left"))
    driver:update(0.1, poseOnPath(driver, sOfTurn(driver, 0.5), 1.5))
    -- the middle of the turn is on an arc of radius 6: about speed / radius
    lu.assertAlmostEquals(driver:getState().turnRate, 1.5 / 6, 0.03)
end

function TestDriveHarvesterDriver:testTurnRateIsLimitedByTheVehicle()
    local driver = newDriver()
    driver:update(0.1, pose(-3, 10, 0, 2))           -- far off the row: hard steering wanted
    lu.assertTrue(driver:getState().turnRate <= 2 / 5 + 1e-9)
end

function TestDriveHarvesterDriver:testTurnRateZeroOnAStraightRowAndWhenStanding()
    local driver = newDriver()
    driver:update(0.1, pose(0, 10))
    lu.assertAlmostEquals(driver:getState().turnRate, 0, 1e-9)
    driver:update(0.1, pose(-1, 12, 0, 0))
    lu.assertEquals(driver:getState().turnRate, 0)
end
