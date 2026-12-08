--[[
The vehicles of the drive lab (physics only, decided by the user 2026-12-08: learn to drive first).
  Rig      tractor (kinematic bicycle, reference: the middle of its rear axle) pulling a one-axle trailer (hitch
           behind the rear axle, the trailer's axle drawbar m behind the hitch)
  Chopper  forage harvester steered by its rear wheels (reference: the middle of its front axle), header ahead
Conventions: yaw = atan2(dirX, dirZ), facing +z the left is +x, yaw grows turning left.
Command: { curvature (1/m, > 0 left, for its reference point), speed (m/s, < 0 reverse) }.
]]
local lu = require("luaunit")
local Vehicles = require("sim.Vehicles")

local DT = 0.05

local function drive(v, cmd, seconds)
    for _ = 1, math.floor(seconds / DT + 0.5) do
        v:step(DT, cmd)
    end
end

TestVehicles = {}

function TestVehicles:testTheRigDrivesStraightAndItsTrailerFollowsInLine()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    drive(rig, { curvature = 0, speed = 3 }, 10)
    lu.assertAlmostEquals(rig.x, 0, 1e-6)
    lu.assertAlmostEquals(rig.z, 30 - 3 * 3 / (2 * rig.acceleration), 0.1, "10 s at 3 m/s, less the 2 s it accelerates")
    lu.assertAlmostEquals(rig:articulation(), 0, 1e-6)
    local t = rig:trailerPose()
    lu.assertAlmostEquals(t.z, rig.z - rig.hitchOffset - rig.drawbarLength, 1e-6)
end

function TestVehicles:testTheTractorCannotSteerTighterThanItsLock()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    drive(rig, { curvature = 1, speed = 2 }, 30)
    -- full lock: the tractor runs round a circle of its minimum radius
    lu.assertAlmostEquals(rig:curvature(), 1 / rig.minTurningRadius, 1e-6)
end

function TestVehicles:testForwardsOnACircleTheTrailerSettlesInside()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    drive(rig, { curvature = 1 / 15, speed = 2 }, 120)
    -- steady state: articulation from the hitch geometry (turning left: the trailer is turned right of the tractor)
    local R, h, L = 15, rig.hitchOffset, rig.drawbarLength
    local expected = math.atan(h / R) + math.asin(L / math.sqrt(R * R + h * h))
    lu.assertAlmostEquals(rig:articulation(), expected, math.rad(1))
end

function TestVehicles:testBackingUpWithoutCorrectionTheTrailerFoldsAway()
    -- what every driver knows: backing a trailer is unstable
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(5) })
    drive(rig, { curvature = 0, speed = -1 }, 15)
    lu.assertTrue(math.abs(rig:articulation()) > math.rad(20))
end

function TestVehicles:testPastTheLimitTheRigCountsAsJackknifed()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(5) })
    drive(rig, { curvature = 0, speed = -1 }, 60)
    lu.assertTrue(rig:isJackknifed())
end

function TestVehicles:testTheChopperSteersWithItsRearWheels()
    local h = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    drive(h, { curvature = 1 / 20, speed = 2 }, 5)
    lu.assertTrue(h.x > 0, "a left curve: to +x")
    lu.assertTrue(h.yaw > 0)
    -- the rear swings out the other way: the rear axle moves to -x first
    local h2 = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    h2:step(DT, { curvature = 1 / h2.minTurningRadius, speed = 0.1 })
    for _ = 1, 40 do h2:step(DT, { curvature = 1 / h2.minTurningRadius, speed = 1 }) end
    local rear = h2:rearAxle()
    lu.assertTrue(rear.x < h2.x, "the rear axle swings out to the right")
end

function TestVehicles:testOutlinesForCollisionsAndTheDrawing()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local boxes = rig:outline()
    lu.assertEquals(#boxes, 2, "tractor and trailer")
    local h = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    lu.assertEquals(#h:outline(), 2, "body and header")
    lu.assertAlmostEquals(h:outline()[2].width, h.headerWidth, 1e-9)
end
