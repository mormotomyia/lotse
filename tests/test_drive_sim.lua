--[[
Test vehicle simulator (tests/sim/Vehicle.lua): kinematic bicycle model, stepped with the driver's output
(target point in vehicle-local coordinates, left +x / forward +z, speed in m/s, forward flag).
]]
local lu = require("luaunit")
dofile(ROOT .. "/tests/sim/Vehicle.lua")

local function cmd(localX, localZ, speed, overrides)
    local c = { localX = localX, localZ = localZ, speed = speed, moveForwards = true, allowedToDrive = true }
    for k, v in pairs(overrides or {}) do
        c[k] = v
    end
    return c
end

local function run(v, seconds, c, dt)
    dt = dt or 0.05
    for _ = 1, math.floor(seconds / dt + 0.5) do
        v:step(dt, c)
    end
end

TestDriveSim = {}

function TestDriveSim:testMinTurningRadiusFromWheelbaseAndSteering()
    local v = SimVehicle.new({ wheelbase = 4, maxSteeringAngle = math.atan(0.8) })
    lu.assertAlmostEquals(v:minTurningRadius(), 5, 1e-9)
end

function TestDriveSim:testPoseHasUnitDirectionAndSpeed()
    local v = SimVehicle.new({ x = 3, z = 4, yaw = math.pi / 2, speed = 2 })
    local p = v:getPose()
    lu.assertEquals(p.x, 3)
    lu.assertEquals(p.z, 4)
    lu.assertAlmostEquals(p.dirX, 1, 1e-9)     -- yaw = atan2(dirX, dirZ): 90 degrees faces +x
    lu.assertAlmostEquals(p.dirZ, 0, 1e-9)
    lu.assertEquals(p.speed, 2)
    lu.assertAlmostEquals(p.yaw, math.pi / 2, 1e-9)
end

function TestDriveSim:testWorldToLocalUsesLeftIsPlusX()
    local v = SimVehicle.new({ x = 10, z = 10, yaw = 0 })     -- facing +z, left is +x
    local lx, lz = v:worldToLocal(12, 15)
    lu.assertAlmostEquals(lx, 2, 1e-9)
    lu.assertAlmostEquals(lz, 5, 1e-9)
    v = SimVehicle.new({ x = 0, z = 0, yaw = math.pi / 2 })   -- facing +x, left is -z
    lx, lz = v:worldToLocal(5, -1)
    lu.assertAlmostEquals(lx, 1, 1e-9)
    lu.assertAlmostEquals(lz, 5, 1e-9)
end

function TestDriveSim:testLocalToWorldIsTheInverse()
    local v = SimVehicle.new({ x = 7, z = -3, yaw = 0.7 })
    local wx, wz = v:localToWorld(1.5, 4)
    local lx, lz = v:worldToLocal(wx, wz)
    lu.assertAlmostEquals(lx, 1.5, 1e-9)
    lu.assertAlmostEquals(lz, 4, 1e-9)
end

function TestDriveSim:testAcceleratesWithLimitedAcceleration()
    local v = SimVehicle.new({ acceleration = 1 })
    run(v, 1, cmd(0, 10, 5))
    lu.assertAlmostEquals(v:getPose().speed, 1, 1e-9)
end

function TestDriveSim:testSpeedIsCappedAtMaxSpeed()
    local v = SimVehicle.new({ maxSpeed = 3, acceleration = 10 })
    run(v, 2, cmd(0, 10, 20))
    lu.assertAlmostEquals(v:getPose().speed, 3, 1e-9)
end

function TestDriveSim:testDrivesStraightToATargetAhead()
    local v = SimVehicle.new({ speed = 2 })
    run(v, 2, cmd(0, 10, 2))
    local p = v:getPose()
    lu.assertAlmostEquals(p.x, 0, 1e-9)
    lu.assertAlmostEquals(p.z, 4, 1e-6)
    lu.assertAlmostEquals(v.distance, 4, 1e-6)
end

function TestDriveSim:testNotAllowedToDriveBrakesToStandstill()
    local v = SimVehicle.new({ speed = 3, deceleration = 2 })
    run(v, 0.5, cmd(0, 10, 3, { allowedToDrive = false }))
    lu.assertAlmostEquals(v:getPose().speed, 2, 1e-9)
    run(v, 5, cmd(0, 10, 3, { allowedToDrive = false }))
    lu.assertEquals(v:getPose().speed, 0)
end

function TestDriveSim:testSpeedZeroStops()
    local v = SimVehicle.new({ speed = 1, deceleration = 2 })
    run(v, 2, cmd(0, 10, 0))
    lu.assertEquals(v:getPose().speed, 0)
end

function TestDriveSim:testTargetOnTheLeftTurnsLeft()
    local v = SimVehicle.new({ speed = 2 })
    run(v, 1, cmd(3, 10, 2))
    local p = v:getPose()
    lu.assertTrue(p.x > 0)
    lu.assertTrue(p.yaw > 0)                  -- yaw grows when turning left
end

function TestDriveSim:testSteeringFollowsTheArcThroughTheTarget()
    -- target on a circle of radius 10 to the left: steady state yaw rate = speed / 10
    local v = SimVehicle.new({ wheelbase = 3, speed = 2, steeringRate = 100 })
    local r = 10
    local a = 0.5                             -- target 0.5 rad ahead on that circle
    v:step(0.01, cmd(r * (1 - math.cos(a)), r * math.sin(a), 2))
    lu.assertAlmostEquals(v.steering, math.atan(3 / r), 1e-9)
    lu.assertAlmostEquals(v.requestedSteering, math.atan(3 / r), 1e-9)
end

function TestDriveSim:testSteeringRateIsLimited()
    local v = SimVehicle.new({ steeringRate = 0.5, speed = 1 })
    v:step(0.1, cmd(5, 1, 1))
    lu.assertAlmostEquals(v.steering, 0.05, 1e-9)
end

function TestDriveSim:testSteeringIsClampedButTheRequestIsRecorded()
    local v = SimVehicle.new({ maxSteeringAngle = 0.5, steeringRate = 100, speed = 1 })
    v:step(0.05, cmd(2, 0.5, 1))
    lu.assertAlmostEquals(v.steering, 0.5, 1e-9)
    lu.assertTrue(v.requestedSteering > 0.5)
    lu.assertAlmostEquals(v.maxRequestedSteering, v.requestedSteering, 1e-9)
    v:step(0.05, cmd(0, 10, 1))
    lu.assertTrue(v.maxRequestedSteering > 0.5)   -- the maximum is kept
end

function TestDriveSim:testFullLockDrivesTheMinimumCircle()
    local v = SimVehicle.new({ wheelbase = 4, maxSteeringAngle = math.atan(0.8), steeringRate = 100, speed = 2 })
    local c = cmd(-1, 0.1, 2)                 -- hard right
    v:step(0.05, c)
    local p0 = v:getPose()
    -- centre of the circle is minTurningRadius to the right of the vehicle (right = -left)
    local cx, cz = p0.x - p0.dirZ * 5, p0.z + p0.dirX * 5
    for _ = 1, 200 do
        v:step(0.05, c)
        local p = v:getPose()
        lu.assertAlmostEquals(math.sqrt((p.x - cx) ^ 2 + (p.z - cz) ^ 2), 5, 1e-6)
    end
    lu.assertTrue(v.yaw < 0)                  -- turned right
end

function TestDriveSim:testReversesWhenNotMovingForwards()
    local v = SimVehicle.new({ acceleration = 2 })
    run(v, 1, cmd(0, -10, 1, { moveForwards = false }))
    local p = v:getPose()
    lu.assertTrue(p.z < 0)
    lu.assertAlmostEquals(p.speed, 1, 1e-9)   -- speed is reported unsigned
    lu.assertAlmostEquals(v.speed, -1, 1e-9)  -- internal speed is signed
end

function TestDriveSim:testReversingTowardATargetBehindLeftMovesLeft()
    local v = SimVehicle.new({ speed = -1, steeringRate = 100 })
    run(v, 1, cmd(1, -5, 1, { moveForwards = false }))
    lu.assertTrue(v:getPose().x > 0)
end

function TestDriveSim:testTargetOnTheVehicleKeepsTheSteering()
    local v = SimVehicle.new({ speed = 1, steeringRate = 100 })
    v:step(0.05, cmd(2, 5, 1))
    local before = v.steering
    v:step(0.05, cmd(0, 0, 1))
    lu.assertEquals(v.steering, before)
end
