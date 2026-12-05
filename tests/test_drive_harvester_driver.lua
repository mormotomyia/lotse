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
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/PathFollower.lua")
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

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

--- headland corner: along +z to (0, 40), turnStart and turnEnd both there, then along +x (a left corner).
--- The second leg has no harvestedSide.
local function cornerCourse()
    local wps = {}
    for z = 0, 40, 5 do
        table.insert(wps, { x = 0, z = z, section = "headland", headlandIndex = 1, harvestedSide = "right" })
    end
    wps[#wps].turnStart = true
    for x = 0, 40, 5 do
        table.insert(wps, { x = x, z = 40, section = "headland", headlandIndex = 1, turnEnd = x == 0 or nil })
    end
    return { vehicleIndex = 1, nVehicles = 1, workingWidth = 9, strategy = "single", waypoints = wps }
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

function TestDriveHarvesterDriver:testTurnsAreDrivenAtTenKmhByDefault()
    lu.assertAlmostEquals(HarvesterDriver.DEFAULTS.turnSpeed, 10 / 3.6, 1e-9)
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

function TestDriveHarvesterDriver:testStateTellsTheSectionOfTheCourse()
    -- so others know whether the harvester is still on its headland (FieldCoordinator)
    local driver = newDriver(cornerCourse())
    driver:update(0.1, pose(0, 10))
    lu.assertEquals(driver:getState().section, "headland")
    local rows = newDriver()
    rows:update(0.1, pose(0, 12))
    lu.assertEquals(rows:getState().section, SimCourses.twoRows(60, 14, "left").waypoints[1].section)
end

function TestDriveHarvesterDriver:testOnTheWayToItsParkingPlaceTheHeaderIsFolded()
    -- the course ends with a "park" section (to the field edge): moving, but not cutting
    local wps = {}
    for z = 0, 40, 5 do
        table.insert(wps, { x = 0, z = z, section = "row", harvestedSide = "left" })
    end
    for z = 45, 70, 5 do
        table.insert(wps, { x = 0, z = z, section = "park", harvestedSide = "left" })
    end
    local course = { vehicleIndex = 1, nVehicles = 1, workingWidth = 9, strategy = "single", waypoints = wps }
    local driver = newDriver(course)
    driver:update(0.1, pose(0, 20))
    lu.assertTrue(driver:getState().isWorking)
    driver = newDriver(course)
    driver:update(0.1, pose(0, 55))
    lu.assertEquals(driver:getState().section, "park")
    lu.assertFalse(driver:getState().isWorking)
    lu.assertTrue(driver:getState().speed > 0)
end

function TestDriveHarvesterDriver:testStateTellsTheRow()
    -- so others know who is on which row (two harvesters on neighbouring rows)
    local course = SimCourses.twoRows(60, 14, "left")
    local rows = newDriver(course)
    rows:update(0.1, pose(0, 12))
    lu.assertNotNil(course.waypoints[1].rowIndex)
    lu.assertEquals(rows:getState().rowIndex, course.waypoints[1].rowIndex)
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

-- the turn ahead, for the escort ----------------------------------------------------------------

function TestDriveHarvesterDriver:testNoTurnAheadOnAStraightCourse()
    local driver = newDriver(SimCourses.straight(50))
    driver:update(0.1, pose(0, 10))
    lu.assertNil(driver:getState().nextTurn)
    lu.assertEquals(driver:getState().turnDistance, 0)
end

function TestDriveHarvesterDriver:testRowChangeAhead()
    local driver = newDriver()                       -- row 1 up at x = 0, row 2 back down at x = 14
    driver:update(0.1, pose(0, 12))
    local t = driver:getState().nextTurn
    lu.assertEquals(t.kind, "rowChange")
    lu.assertAlmostEquals(t.startS, 60, 1e-9)
    lu.assertAlmostEquals(t.endS, driver:getPath().points[driver:getPath().turns[1].endIndex].s, 1e-9)
    lu.assertAlmostEquals(t.length, t.endS - t.startS, 1e-9)
    -- the planned maneuver's length (the path's chords are a bit shorter than the arcs)
    lu.assertAlmostEquals(t.length, driver:getPath().turns[1].length, 0.05)
    lu.assertAlmostEquals(t.distanceToStart, 48, 1e-9)
    lu.assertAlmostEquals(t.startPose.x, 0, 1e-9)
    lu.assertAlmostEquals(t.startPose.z, 60, 1e-9)
    lu.assertAlmostEquals(t.startPose.yaw, 0, 1e-9)
    lu.assertAlmostEquals(t.endPose.x, 14, 1e-9)
    lu.assertAlmostEquals(t.endPose.z, 60, 1e-9)
    lu.assertAlmostEquals(angleDiff(t.endPose.yaw, math.pi), 0, 1e-9)    -- facing back down row 2
    lu.assertEquals(t.nextHarvestedSide, "left")
    lu.assertEquals(driver:getState().turnDistance, 0)
end

function TestDriveHarvesterDriver:testDistanceToTheTurnShrinksWhileDriving()
    local driver = newDriver()
    local last = math.huge
    for _, z in ipairs({ 5, 20, 40, 55, 59 }) do
        driver:update(0.1, pose(0, z))
        local d = driver:getState().nextTurn.distanceToStart
        lu.assertAlmostEquals(d, 60 - z, 1e-9)
        lu.assertTrue(d < last)
        last = d
    end
end

function TestDriveHarvesterDriver:testInTheTurnTurnDistanceGrowsAndDistanceToStartIsNegative()
    local driver = newDriver()
    local startS = 60
    local last = 0
    for _, f in ipairs({ 0.1, 0.4, 0.7, 0.95 }) do
        local s = sOfTurn(driver, f)
        driver:update(0.1, poseOnPath(driver, s, 1.5))
        local state = driver:getState()
        lu.assertTrue(state.isTurning)
        lu.assertEquals(state.nextTurn.kind, "rowChange")          -- the turn in progress
        lu.assertAlmostEquals(state.turnDistance, s - startS, 1e-6)
        lu.assertAlmostEquals(state.nextTurn.distanceToStart, -(s - startS), 1e-6)
        lu.assertTrue(state.turnDistance > last)
        last = state.turnDistance
    end
    -- on row 2 the turn is over and none is ahead
    driver:update(0.1, pose(14, 50, math.pi))
    lu.assertNil(driver:getState().nextTurn)
    lu.assertEquals(driver:getState().turnDistance, 0)
end

function TestDriveHarvesterDriver:testTurnPointsAreThePlannedTurn()
    local driver = newDriver()
    driver:update(0.1, pose(0, 12))
    local t = driver:getState().nextTurn
    local planned = TurnPlanner.plan(t.startPose, t.endPose, driver:getTurnRadius(),
                                     { step = HarvesterDriver.DEFAULTS.turnStep,
                                       exitStraight = HarvesterDriver.DEFAULTS.turnExitStraight })
    lu.assertTrue(#t.points > 20)
    lu.assertAlmostEquals(t.points[1].x, t.startPose.x, 1e-9)
    lu.assertAlmostEquals(t.points[1].z, t.startPose.z, 1e-9)
    lu.assertAlmostEquals(t.points[#t.points].x, t.endPose.x, 1e-9)
    lu.assertAlmostEquals(t.points[#t.points].z, t.endPose.z, 1e-9)
    for i, p in ipairs(t.points) do
        local best = math.huge
        for _, q in ipairs(planned.points) do
            best = math.min(best, math.sqrt((p.x - q.x) ^ 2 + (p.z - q.z) ^ 2))
        end
        lu.assertTrue(best < 1e-6, "point " .. i .. " is " .. best .. " m off the planned turn")
        if i > 1 then
            local prev = t.points[i - 1]
            lu.assertTrue(math.sqrt((p.x - prev.x) ^ 2 + (p.z - prev.z) ^ 2) <= HarvesterDriver.DEFAULTS.turnStep + 1e-6)
        end
    end
end

function TestDriveHarvesterDriver:testHeadlandCornerAhead()
    local driver = newDriver(cornerCourse())
    driver:update(0.1, pose(0, 10))
    local t = driver:getState().nextTurn
    lu.assertEquals(t.kind, "corner")
    lu.assertTrue(t.reverses)
    lu.assertAlmostEquals(t.distanceToStart, 30, 1e-9)
    lu.assertAlmostEquals(t.startPose.x, 0, 1e-9)
    lu.assertAlmostEquals(t.startPose.z, 40, 1e-9)
    -- the 3-point turn ends on the next side's line, one turn radius before the corner, facing along it
    lu.assertAlmostEquals(t.endPose.x, -driver:getTurnRadius(), 1e-6)
    lu.assertAlmostEquals(t.endPose.z, 40, 1e-6)
    lu.assertAlmostEquals(t.endPose.yaw, math.pi / 2, 1e-9)
    lu.assertEquals(t.nextHarvestedSide, false)       -- the next leg has no harvestedSide
    -- forwards past the corner (beyond it in +z), then reverse
    local maxZ, cusps = -math.huge, 0
    for i, p in ipairs(t.points) do
        maxZ = math.max(maxZ, p.z)
        lu.assertEquals(type(p.forward), "boolean")
        if i > 1 and p.forward ~= t.points[i - 1].forward then
            cusps = cusps + 1
        end
    end
    lu.assertTrue(t.points[1].forward)
    lu.assertFalse(t.points[#t.points].forward)
    lu.assertEquals(cusps, 1)
    lu.assertTrue(maxZ >= 40 + 9 / 2)                -- at least to the corner of the 9 m swath
    lu.assertAlmostEquals(t.points[#t.points].x, t.endPose.x, 1e-9)
    lu.assertAlmostEquals(t.points[#t.points].z, t.endPose.z, 1e-9)
end

function TestDriveHarvesterDriver:testRowChangeDoesNotReverse()
    local driver = newDriver()
    driver:update(0.1, pose(0, 12))
    local t = driver:getState().nextTurn
    lu.assertFalse(t.reverses)
    for _, p in ipairs(t.points) do
        lu.assertTrue(p.forward)
    end
end

-- working and reversing ----------------------------------------------------------------------------

function TestDriveHarvesterDriver:testWorksOnTheRowButNotInARowChange()
    local driver = newDriver()
    local cmd = driver:update(0.1, pose(0, 30))
    lu.assertTrue(driver:getState().isWorking)
    lu.assertFalse(driver:getState().isReversing)
    lu.assertTrue(cmd.moveForwards)
    cmd = driver:update(0.1, poseOnPath(driver, sOfTurn(driver, 0.5), 1.5))
    lu.assertTrue(driver:getState().isTurning)
    lu.assertFalse(driver:getState().isWorking)
    lu.assertFalse(driver:getState().isReversing)
    lu.assertTrue(cmd.moveForwards)
    driver:update(0.1, pose(14, 50, math.pi))
    lu.assertTrue(driver:getState().isWorking)
end

function TestDriveHarvesterDriver:testDoesNotWorkWhileWaitingOrFinished()
    local driver = newDriver()
    driver:setWaitForUnload(true)
    driver:update(0.1, pose(0, 30))
    lu.assertFalse(driver:getState().isWorking)
    driver = newDriver(SimCourses.straight(50))
    driver:update(0.1, pose(0, 50))
    lu.assertFalse(driver:getState().isWorking)
end

--- drive the corner course's 3-point turn with given poses: up to the cusp, then backing out
local function intoCorner(driver)
    driver:update(0.1, pose(0, 38, 0, 1.5))
    return driver:update(0.1, pose(0, 41, 0, 1.5))
end

function TestDriveHarvesterDriver:testCornerForwardLegHarvestsTheCorner()
    local driver = newDriver(cornerCourse())
    local cmd = intoCorner(driver)
    local s = driver:getState()
    lu.assertTrue(s.isTurning)
    lu.assertTrue(s.isWorking)
    lu.assertFalse(s.isReversing)
    lu.assertTrue(cmd.moveForwards)
    lu.assertTrue(cmd.speed > 0)
    lu.assertTrue(cmd.speed <= 1.5 + 1e-9)
    lu.assertAlmostEquals(cmd.localX, 0, 1e-6)       -- straight on past the corner
    lu.assertTrue(cmd.localZ > 0)
    lu.assertEquals(s.nextTurn.kind, "corner")
    lu.assertTrue(s.turnDistance > 0)
end

function TestDriveHarvesterDriver:testSlowsDownToStopAtTheCusp()
    local driver = newDriver(cornerCourse())
    local far = intoCorner(driver).speed
    local cusp = driver:getPath().points[driver:getPath().turns[1].cuspIndex]
    local near = driver:update(0.1, pose(0, cusp.z - 1, 0, 1)).speed
    lu.assertTrue(near < far)
    lu.assertTrue(near <= math.sqrt(2 * HarvesterDriver.DEFAULTS.deceleration * 1) + 1e-6)
end

function TestDriveHarvesterDriver:testBeforeTheCornerItSlowsDownForTheCusp()
    -- turn speed 3 m/s and driving fast (long lookahead): the cusp 6.5 m past the corner limits both
    local driver = newDriver(cornerCourse(), { turnSpeed = 3 })
    local cmd = driver:update(0.1, pose(0, 39.9, 0, 8))
    local cuspS = driver:getPath().turns[1].cuspS
    lu.assertAlmostEquals(cuspS, 40 + 6.5, 1e-6)
    -- arrives at the corner slow enough to stop at the cusp with the planned deceleration
    lu.assertTrue(cmd.speed <= math.sqrt(2 * HarvesterDriver.DEFAULTS.deceleration * (cuspS - 39.9)) + 1e-6)
    lu.assertTrue(cmd.speed > 2)
    lu.assertTrue(cmd.localZ <= cuspS - 39.9 + 1e-6, "aims at most to the cusp")
    lu.assertTrue(cmd.localZ > 6)
end

function TestDriveHarvesterDriver:testCornerReverseLeg()
    local driver = newDriver(cornerCourse())
    intoCorner(driver)
    local cusp = driver:getPath().points[driver:getPath().turns[1].cuspIndex]
    driver:update(0.1, pose(0, cusp.z - 0.2, 0, 0.3))
    local cmd = driver:update(0.1, pose(0, cusp.z - 0.1, 0, 0))
    local s = driver:getState()
    lu.assertFalse(cmd.moveForwards)
    lu.assertTrue(cmd.allowedToDrive)
    lu.assertTrue(cmd.speed > 0)
    lu.assertTrue(cmd.speed <= 1.5 + 1e-9)            -- at most the turn speed
    lu.assertTrue(cmd.localZ < 0, "aims behind")
    lu.assertTrue(s.isTurning)
    lu.assertTrue(s.isReversing)
    lu.assertFalse(s.isWorking)
    -- backing into a left corner: the yaw rate is still to the left
    cmd = driver:update(0.1, pose(-0.3, cusp.z - 2.5, 0.2, 1))
    lu.assertTrue(driver:getState().turnRate > 0)
end

function TestDriveHarvesterDriver:testAfterTheCornerItDrivesForwardsAlongTheNextSide()
    local driver = newDriver(cornerCourse())
    intoCorner(driver)
    local cusp = driver:getPath().points[driver:getPath().turns[1].cuspIndex]
    driver:update(0.1, pose(0, cusp.z - 0.1, 0, 0))
    driver:update(0.1, pose(0, cusp.z - 0.2, 0, 0.3))
    local e = driver:getState().nextTurn.endPose
    local cmd = driver:update(0.1, pose(e.x - 0.1, e.z, e.yaw, 0.3))
    local s = driver:getState()
    lu.assertTrue(cmd.moveForwards)
    lu.assertFalse(s.isTurning)
    lu.assertFalse(s.isReversing)
    lu.assertTrue(s.isWorking)
    lu.assertNil(s.nextTurn)
    lu.assertTrue(cmd.localZ > 0)
    lu.assertAlmostEquals(cmd.localX, 0, 0.05)       -- along the next side
end

function TestDriveHarvesterDriver:testWaitingInTheCornerStops()
    local driver = newDriver(cornerCourse())
    intoCorner(driver)
    driver:setWaitForUnload(true)
    local cmd = driver:update(0.1, pose(0, 42, 0, 0))
    lu.assertFalse(cmd.allowedToDrive)
    lu.assertEquals(cmd.speed, 0)
    lu.assertFalse(driver:getState().isWorking)
    lu.assertTrue(driver:getState().isTurning)
end

function TestDriveHarvesterDriver:testNextHarvestedSideIsThatOfTheFollowingRow()
    local driver = newDriver(SimCourses.rows(3, 50, 9))
    driver:update(0.1, pose(0, 20))                  -- row 1, opening cut
    lu.assertEquals(driver:getState().pipeSide, false)
    lu.assertEquals(driver:getState().nextTurn.nextHarvestedSide, "left")
    driver:update(0.1, pose(9, 25, math.pi))         -- row 2, back down
    lu.assertEquals(driver:getState().nextTurn.nextHarvestedSide, "right")
end

function TestDriveHarvesterDriver:testTurnRateZeroOnAStraightRowAndWhenStanding()
    local driver = newDriver()
    driver:update(0.1, pose(0, 10))
    lu.assertAlmostEquals(driver:getState().turnRate, 0, 1e-9)
    driver:update(0.1, pose(-1, 12, 0, 0))
    lu.assertEquals(driver:getState().turnRate, 0)
end
