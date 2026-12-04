--[[
PathFollower: drives a planned path (forward and reverse legs, e.g. from UnloaderTurnPlanner) with pure pursuit.
Commands are in the format of HarvesterDriver.update (localX/localZ in vehicle-local coordinates, left +x).
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/PathFollower", "harvest/UnloaderTurnPlanner" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")

local P = PathFollower.DEFAULTS

--- straight path along +z from z0 to z1 (forward) or backwards (reverse: the vehicle faces +z and backs down)
local function straight(z0, z1, forward)
    local pts = {}
    local step = z1 > z0 and 0.5 or -0.5
    for z = z0, z1, step do
        table.insert(pts, { x = 0, z = z, yaw = 0, forward = forward })
    end
    return pts
end

local function pose(x, z, yaw, speed)
    return { x = x, z = z, dirX = math.sin(yaw or 0), dirZ = math.cos(yaw or 0), speed = speed or 0 }
end

TestPathFollower = {}

function TestPathFollower:testAimsAheadOnTheForwardPath()
    local f = PathFollower.new(straight(0, 30, true))
    local cmd = f:update(pose(0, 5))
    lu.assertTrue(cmd.moveForwards)
    lu.assertAlmostEquals(cmd.localX, 0, 1e-9)
    lu.assertAlmostEquals(cmd.localZ, P.lookahead, 0.51)
    lu.assertTrue(cmd.speed > 0)
end

function TestPathFollower:testSteersBackToThePathFromTheSide()
    local f = PathFollower.new(straight(0, 30, true))
    local cmd = f:update(pose(1, 5))       -- 1 m left of the path (+x): steer right
    lu.assertTrue(cmd.localX < 0)
end

function TestPathFollower:testReverseLegDrivesBackwards()
    local f = PathFollower.new(straight(20, 0, false))
    local cmd = f:update(pose(0, 15))
    lu.assertFalse(cmd.moveForwards)
    lu.assertTrue(cmd.localZ < 0, "the aim point is behind the vehicle")
    lu.assertTrue(cmd.speed <= P.maxReverseSpeed + 1e-9)
end

function TestPathFollower:testSlowsDownBeforeACuspAndNeverAimsAcrossIt()
    local pts = straight(0, 20, true)
    for _, p in ipairs(straight(20, 10, false)) do table.insert(pts, p) end
    local f = PathFollower.new(pts, { speed = 5 })
    local far = f:update(pose(0, 5, 0, 5))
    local near = f:update(pose(0, 19, 0, 1))
    lu.assertTrue(near.speed < far.speed)
    lu.assertTrue(near.moveForwards)
    lu.assertTrue(near.localZ <= 1 + 1e-9, "aims at the cusp, not beyond it")
end

function TestPathFollower:testAfterTheCuspItReverses()
    local pts = straight(0, 20, true)
    for _, p in ipairs(straight(20, 10, false)) do table.insert(pts, p) end
    local f = PathFollower.new(pts)
    f:update(pose(0, 19.8))
    local cmd = f:update(pose(0, 19.9))
    lu.assertFalse(cmd.moveForwards)
end

function TestPathFollower:testIndexIsTheClosestPointOnTheCurrentLeg()
    local f = PathFollower.new(straight(0, 30, true))
    lu.assertEquals(f:getIndex(), 1)
    f:update(pose(0.3, 10.1))
    lu.assertEquals(f:getIndex(), 21)               -- z = 10
end

function TestPathFollower:testFinishedAtTheEnd()
    local f = PathFollower.new(straight(0, 10, true))
    lu.assertFalse(f:isFinished())
    f:update(pose(0, 9.5))
    lu.assertTrue(f:isFinished())
end

--- closed loop: the vehicle drives a planned 3-point turn and stays on it
function TestPathFollower:testDrivesAPlannedThreePointTurnClosely()
    local function headland8m(x, z)
        return (z >= -1 and z <= 8 and x >= -30 and x <= 30) or (x >= -3.75 and x <= 3.75 and z < 0)
    end
    local path = UnloaderTurnPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = 0, z = -2, yaw = math.pi },
                                          { turningRadius = 6, isAllowed = headland8m })
    lu.assertNotNil(path)
    lu.assertTrue(path.reverseLength > 0)
    local v = SimVehicle.new({ x = 0, z = 0, yaw = 0, wheelbase = 3, maxSteeringAngle = math.atan(3 / 6),
                               steeringRate = 3 })
    local f = PathFollower.new(path, { speed = 2 })
    local maxOff, reversed = 0, false
    for _ = 1, 4000 do
        local p = v:getPose()
        local cmd = f:update(p)
        if f:isFinished() then break end
        reversed = reversed or cmd.moveForwards == false
        v:step(0.05, cmd)
        local best = math.huge
        for _, q in ipairs(path) do
            best = math.min(best, (q.x - v.x) ^ 2 + (q.z - v.z) ^ 2)
        end
        maxOff = math.max(maxOff, math.sqrt(best))
    end
    lu.assertTrue(f:isFinished(), "did not reach the end")
    lu.assertTrue(reversed)
    lu.assertTrue(maxOff < 1.0, string.format("%.2f m off the path", maxOff))
    lu.assertTrue(math.cos(v.yaw - math.pi) > 0.9, "ends facing the goal heading")
end

function TestPathFollower:testPassingNearTheEndPointEarlyDoesNotFinish()
    -- up the lane to z = 20, a loop, and back down to z = 10: on the way up it passes the end point
    local pts = straight(0, 20, true)
    for a = 0, math.pi, 0.05 do
        table.insert(pts, { x = 3 - 3 * math.cos(a), z = 20 + 3 * math.sin(a), forward = true })
    end
    for z = 20, 10, -0.5 do
        table.insert(pts, { x = 6, z = z, forward = true })
    end
    table.insert(pts, { x = 0.5, z = 10, forward = true })
    local f = PathFollower.new(pts)
    f:update(pose(0, 9))
    f:update(pose(0, 10))
    lu.assertFalse(f:isFinished())
end
