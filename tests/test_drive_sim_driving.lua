--[[
Harvester driver in closed loop with the simulated vehicle (tests/sim/Vehicle.lua).
Vehicle: wheelbase 4 m, full lock gives a 5 m radius, steering moves at most 0.8 rad/s.
Driver: turningRadius 5 m, turns planned with 6 m (margin 1.2), 3 m/s on rows, 1.5 m/s in turns.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/Dubins.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/TurnPlanner.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/DrivePath.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/PathFollower.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/HarvesterDriver.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ChopperEscort.lua")
dofile(ROOT .. "/tests/sim/Vehicle.lua")
dofile(ROOT .. "/tests/sim/Courses.lua")
dofile(ROOT .. "/tests/sim/Run.lua")

local WORKING_SPEED, TURN_SPEED = 3, 1.5

local function newDriver(course)
    return HarvesterDriver.new(course, { turningRadius = 5, turnRadiusMargin = 1.2, workingSpeed = WORKING_SPEED,
                                         turnSpeed = TURN_SPEED })
end

local function newVehicle(overrides)
    local p = { wheelbase = 4, maxSteeringAngle = math.atan(4 / 5), steeringRate = 0.8, acceleration = 1,
                deceleration = 2 }
    for k, v in pairs(overrides or {}) do
        p[k] = v
    end
    return SimVehicle.new(p)
end

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

--- drive a headland turn from row 1 (x = 0, +z) to row 2 (rowSpacing to the side, -z) and measure it
local function driveTurn(rowSpacing, side)
    local course = SimCourses.twoRows(60, rowSpacing, side)
    local driver = newDriver(course)
    local vehicle = newVehicle()
    local rowX = (side == "right" and -1 or 1) * rowSpacing
    local r = { maxTurnSpeed = 0, maxRowSpeed = 0, wasTurning = false, maxRow2Lateral = 0, turnRates = {} }
    r.result = DriveSim.run(driver, vehicle, {
        onStep = function(_, pose, _, state)
            if state.isTurning then
                r.wasTurning = true
                r.maxTurnSpeed = math.max(r.maxTurnSpeed, pose.speed)
                table.insert(r.turnRates, state.turnRate)
            elseif not r.wasTurning then
                r.maxRowSpeed = math.max(r.maxRowSpeed, pose.speed)
            else
                if r.endLateral == nil then
                    r.endLateral = pose.x - rowX
                    r.endHeading = angleDiff(pose.yaw, math.pi)
                    r.pipeSideAfter = state.pipeSide
                end
                r.maxRow2Lateral = math.max(r.maxRow2Lateral, math.abs(pose.x - rowX))
            end
        end,
    })
    r.driver, r.vehicle = driver, vehicle
    r.turn = driver:getPath().turns[1]
    return r
end

local function assertGoodTurn(r, expectedType)
    lu.assertEquals(r.turn.type, expectedType)
    lu.assertTrue(r.result.finished)
    lu.assertTrue(r.wasTurning)
    -- ends aligned with the next row
    lu.assertTrue(math.abs(r.endLateral) < 0.5, "lateral error at turn end " .. r.endLateral)
    lu.assertTrue(math.abs(r.endHeading) < math.rad(5), "heading error at turn end " .. math.deg(r.endHeading))
    lu.assertTrue(r.maxRow2Lateral < 0.5, "lateral error on the next row " .. r.maxRow2Lateral)
    -- never asks for more steering than the vehicle has
    lu.assertTrue(r.vehicle.maxRequestedSteering <= r.vehicle.maxSteeringAngle,
                  "requested steering " .. math.deg(r.vehicle.maxRequestedSteering))
    -- slower in the turn than on the row
    lu.assertTrue(r.maxTurnSpeed <= TURN_SPEED + 0.05, "turn speed " .. r.maxTurnSpeed)
    lu.assertAlmostEquals(r.maxRowSpeed, WORKING_SPEED, 0.01)
end

TestDriveSimDriving = {}

-- rows ----------------------------------------------------------------------------------

function TestDriveSimDriving:testFollowsAStraightRow()
    local driver, vehicle = newDriver(SimCourses.straight(100)), newVehicle()
    local maxLateral = 0
    local result = DriveSim.run(driver, vehicle, {
        onStep = function(_, pose)
            maxLateral = math.max(maxLateral, math.abs(pose.x))
        end,
    })
    lu.assertTrue(result.finished)
    lu.assertTrue(maxLateral < 0.3)
    lu.assertAlmostEquals(vehicle.z, 100, 0.5)        -- stops at the course end
    lu.assertEquals(vehicle:getPose().speed, 0)
end

function TestDriveSimDriving:testConvergesToTheRowFromAnOffset()
    local driver, vehicle = newDriver(SimCourses.straight(100)), newVehicle({ x = -1 })
    local maxLateralLater = 0
    DriveSim.run(driver, vehicle, {
        onStep = function(_, pose)
            if pose.z > 20 then
                maxLateralLater = math.max(maxLateralLater, math.abs(pose.x))
            end
        end,
    })
    lu.assertTrue(maxLateralLater < 0.3, "lateral error after 20 m " .. maxLateralLater)
end

local function driveCurve(side)
    local course = SimCourses.curve(40, math.pi / 2, side)
    local driver, vehicle = newDriver(course), newVehicle()
    local maxError = 0
    local result = DriveSim.run(driver, vehicle, {
        onStep = function(_, pose)
            local c = DrivePath.findClosest(driver:getPath(), pose.x, pose.z, pose.dirX, pose.dirZ, 1, math.huge)
            maxError = math.max(maxError, c.distance)
        end,
    })
    lu.assertTrue(result.finished)
    lu.assertTrue(maxError < 0.3, "max distance to the curved row " .. maxError)
end

function TestDriveSimDriving:testFollowsAGentleLeftCurve()
    driveCurve("left")
end

function TestDriveSimDriving:testFollowsAGentleRightCurve()
    driveCurve("right")
end

-- headland turns ---------------------------------------------------------------------------

function TestDriveSimDriving:testUTurnLeftWhenTheNextRowIsWide()
    assertGoodTurn(driveTurn(14, "left"), "uTurn")
end

function TestDriveSimDriving:testUTurnRightWhenTheNextRowIsWide()
    assertGoodTurn(driveTurn(14, "right"), "uTurn")
end

function TestDriveSimDriving:testUTurnWithMuchSpace()
    assertGoodTurn(driveTurn(30, "left"), "uTurn")
end

function TestDriveSimDriving:testBulbTurnLeftWhenTheNextRowIsClose()
    assertGoodTurn(driveTurn(9, "left"), "bulb")
end

function TestDriveSimDriving:testBulbTurnRightWhenTheNextRowIsClose()
    assertGoodTurn(driveTurn(9, "right"), "bulb")
end

function TestDriveSimDriving:testBulbTurnForTheNeighbouringPass()
    assertGoodTurn(driveTurn(4, "left"), "bulb")
end

function TestDriveSimDriving:testHarvestsAFieldOfFourRows()
    local driver, vehicle = newDriver(SimCourses.rows(4, 50, 9)), newVehicle()
    local turns, wasTurning, maxRowError = 0, false, 0
    local pipeSides = {}
    local result = DriveSim.run(driver, vehicle, {
        onStep = function(_, pose, _, state)
            if state.isTurning and not wasTurning then
                turns = turns + 1
            end
            wasTurning = state.isTurning
            if not state.isTurning then
                local c = DrivePath.findClosest(driver:getPath(), pose.x, pose.z, pose.dirX, pose.dirZ, 1, math.huge)
                maxRowError = math.max(maxRowError, c.distance)
                pipeSides[tostring(state.pipeSide)] = true
            end
        end,
    })
    lu.assertTrue(result.finished)
    lu.assertEquals(turns, 3)
    lu.assertEquals(#driver:getPath().turns, 3)
    lu.assertTrue(maxRowError < 0.3, "max distance to the rows " .. maxRowError)
    lu.assertTrue(pipeSides["false"])               -- opening cut
    lu.assertTrue(pipeSides.left)
    lu.assertTrue(pipeSides.right)
    lu.assertAlmostEquals(vehicle.x, 27, 0.3)       -- last row
    lu.assertAlmostEquals(vehicle.z, 0, 0.5)        -- row 4 runs back down to z = 0
end

-- headland corners ----------------------------------------------------------------------------------

--- headland 40 m along +z to the corner (0, 40), then 40 m with heading yawOutDeg (90 = +x, a left corner);
--- turnStart and turnEnd at the corner, header 9 m
local function cornerCourse(yawOutDeg)
    local wps = {}
    for z = 0, 40, 5 do
        table.insert(wps, { x = 0, z = z, section = "headland", headlandIndex = 1, harvestedSide = "right" })
    end
    wps[#wps].turnStart = true
    local yaw = math.rad(yawOutDeg)
    for d = 0, 40, 5 do
        table.insert(wps, { x = d * math.sin(yaw), z = 40 + d * math.cos(yaw), section = "headland",
                            headlandIndex = 1, harvestedSide = "right", turnEnd = d == 0 or nil })
    end
    return { vehicleIndex = 1, nVehicles = 1, workingWidth = 9, strategy = "single", waypoints = wps }
end

--- drive the corner course and measure: driving directions in order ("FRF"), how far past the corner,
--- heading change, reverse speed, distance from the next side's line 10 m after the corner
local function driveCorner(yawOutDeg)
    local driver, vehicle = newDriver(cornerCourse(yawOutDeg)), newVehicle()
    local yaw = math.rad(yawOutDeg)
    local outX, outZ = math.sin(yaw), math.cos(yaw)
    local r = { legs = "", pastCorner = -math.huge, headingChange = 0, maxReverseSpeed = 0, maxLateralAfter = 0,
                reversingStates = 0, workingWhileReversing = false, notTurningWhileReversing = false }
    local lastYaw
    r.result = DriveSim.run(driver, vehicle, {
        onStep = function(_, pose, cmd, state)
            if vehicle.speed > 0.01 or vehicle.speed < -0.01 then
                local leg = vehicle.speed > 0 and "F" or "R"
                if r.legs:sub(-1) ~= leg then
                    r.legs = r.legs .. leg
                end
            end
            if vehicle.speed < 0 then
                r.maxReverseSpeed = math.max(r.maxReverseSpeed, -vehicle.speed)
            end
            if state.isReversing then
                r.reversingStates = r.reversingStates + 1
                lu.assertFalse(cmd.moveForwards)
                r.workingWhileReversing = r.workingWhileReversing or state.isWorking
                r.notTurningWhileReversing = r.notTurningWhileReversing or not state.isTurning
            end
            r.pastCorner = math.max(r.pastCorner, pose.z - 40)
            if lastYaw then
                r.headingChange = r.headingChange + math.abs(angleDiff(pose.yaw, lastYaw))
            end
            lastYaw = pose.yaw
            -- 10 m and more along the next side, after the corner
            r.passedCorner = r.passedCorner or pose.z > 40
            local along = pose.x * outX + (pose.z - 40) * outZ
            if r.passedCorner and along > 10 and not state.isTurning then
                r.maxLateralAfter = math.max(r.maxLateralAfter, math.abs(pose.x * outZ - (pose.z - 40) * outX))
            end
        end,
    })
    r.vehicle, r.driver = vehicle, driver
    return r
end

local function assertGoodThreePointTurn(r, angle)
    lu.assertTrue(r.result.finished)
    lu.assertEquals(r.legs, "FRF")
    lu.assertTrue(r.reversingStates > 10)
    lu.assertFalse(r.workingWhileReversing)
    lu.assertFalse(r.notTurningWhileReversing)
    -- the swath corner (4.5 m * tan(angle / 2) past the corner) is reached by the vehicle
    lu.assertTrue(r.pastCorner >= 4.5 * math.tan(math.rad(angle) / 2), "past the corner " .. r.pastCorner)
    lu.assertTrue(r.maxReverseSpeed <= TURN_SPEED + 1e-6, "reverse speed " .. r.maxReverseSpeed)
    lu.assertTrue(r.maxReverseSpeed > 0.3)
    lu.assertTrue(r.headingChange <= math.rad(angle + 30), "heading changed by " .. math.deg(r.headingChange))
    lu.assertTrue(r.maxLateralAfter < 0.5, "lateral error on the next side " .. r.maxLateralAfter)
    lu.assertTrue(r.vehicle.maxRequestedSteering <= r.vehicle.maxSteeringAngle + 1e-9,
                  "requested steering " .. math.deg(r.vehicle.maxRequestedSteering))
end

function TestDriveSimDriving:testLeftCornerIsAThreePointTurn()
    assertGoodThreePointTurn(driveCorner(90), 90)
end

function TestDriveSimDriving:testRightCornerIsAThreePointTurn()
    assertGoodThreePointTurn(driveCorner(-90), 90)
end

function TestDriveSimDriving:testObtuseCornerIsAThreePointTurn()
    assertGoodThreePointTurn(driveCorner(120), 120)
end

function TestDriveSimDriving:testGentleBendIsDrivenForwards()
    local r = driveCorner(30)
    lu.assertTrue(r.result.finished)
    lu.assertEquals(r.legs, "F")
    lu.assertEquals(r.reversingStates, 0)
    lu.assertTrue(r.maxLateralAfter < 0.5, "lateral error on the next side " .. r.maxLateralAfter)
end

-- harvester state during the run ----------------------------------------------------------------

function TestDriveSimDriving:testTurnRateSignAndPipeSideThroughATurn()
    local left = driveTurn(14, "left")
    local positive = 0
    for _, rate in ipairs(left.turnRates) do
        lu.assertTrue(rate > -0.05)                  -- never noticeably to the right
        if rate > 0.1 then
            positive = positive + 1
        end
    end
    lu.assertTrue(positive > #left.turnRates / 2)
    lu.assertEquals(left.pipeSideAfter, "left")

    local right = driveTurn(14, "right")
    for _, rate in ipairs(right.turnRates) do
        lu.assertTrue(rate < 0.05)
    end
    lu.assertEquals(right.pipeSideAfter, "right")
end

function TestDriveSimDriving:testDistanceToHeadlandCountsDown()
    local driver, vehicle = newDriver(SimCourses.twoRows(60, 14, "left")), newVehicle()
    local last, checked = math.huge, 0
    DriveSim.run(driver, vehicle, {
        onStep = function(_, pose, _, state)
            if state.isTurning then
                return true
            end
            lu.assertTrue(state.distanceToHeadland <= last + 1e-9)
            lu.assertAlmostEquals(state.distanceToHeadland, 60 - pose.z, 0.05)
            last = state.distanceToHeadland
            checked = checked + 1
        end,
    })
    lu.assertTrue(checked > 100)
end

function TestDriveSimDriving:testTurnAheadThroughATurn()
    local driver, vehicle = newDriver(SimCourses.twoRows(60, 14, "left")), newVehicle()
    local lastDistance, lastTurnDistance, turning, after = math.huge, 0, 0, 0
    DriveSim.run(driver, vehicle, {
        onStep = function(_, _, _, state)
            if state.isTurning then
                lu.assertEquals(state.nextTurn.kind, "rowChange")
                lu.assertTrue(state.turnDistance >= lastTurnDistance - 1e-9)
                lu.assertAlmostEquals(state.nextTurn.distanceToStart, -state.turnDistance, 1e-9)
                lastTurnDistance = state.turnDistance
                turning = turning + 1
            elseif turning == 0 then
                lu.assertTrue(state.nextTurn.distanceToStart <= lastDistance + 1e-9)
                lu.assertEquals(state.turnDistance, 0)
                lastDistance = state.nextTurn.distanceToStart
            else
                lu.assertNil(state.nextTurn)
                lu.assertEquals(state.turnDistance, 0)
                after = after + 1
            end
        end,
    })
    lu.assertTrue(turning > 50)
    lu.assertTrue(after > 50)
    lu.assertAlmostEquals(lastTurnDistance, driver:getPath().turns[1].endS - driver:getPath().turns[1].startS, 0.5)
end

function TestDriveSimDriving:testEscortSeesTheHarvesterStates()
    local driver, vehicle = newDriver(SimCourses.twoRows(60, 14, "left")), newVehicle()
    local modes = {}
    DriveSim.run(driver, vehicle, {
        onStep = function(_, pose, _, state)
            -- unloader 7 m to the right of the harvester (its pipe side on row 1)
            local unloader = { x = pose.x - pose.dirZ * 7, z = pose.z + pose.dirX * 7 }
            modes[ChopperEscort.compute(state, unloader).mode] = true
            return state.isTurning and pose.z > 63
        end,
    })
    lu.assertTrue(modes.beside)
    lu.assertTrue(modes.headland)
    lu.assertTrue(modes.turn)
end

-- stopping ---------------------------------------------------------------------------------------

function TestDriveSimDriving:testWaitForUnloadStopsOnTheSpotAndResumes()
    local driver, vehicle = newDriver(SimCourses.straight(100)), newVehicle()
    local stoppedAt, waitedSteps = nil, 0
    local result = DriveSim.run(driver, vehicle, {
        onStep = function(t, pose)
            if t >= 10 and t < 30 then
                driver:setWaitForUnload(true)
                if pose.speed == 0 then
                    stoppedAt = stoppedAt or pose.z
                    lu.assertAlmostEquals(pose.z, stoppedAt, 1e-9)    -- does not creep
                    waitedSteps = waitedSteps + 1
                end
            else
                driver:setWaitForUnload(false)
            end
        end,
    })
    lu.assertNotNil(stoppedAt)
    lu.assertTrue(stoppedAt < 40)                    -- stopped right away, around 10 s * 3 m/s
    lu.assertTrue(waitedSteps > 300)
    lu.assertTrue(result.finished)                   -- and drove on afterwards
end
