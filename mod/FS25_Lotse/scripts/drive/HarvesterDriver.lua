--[[
FS25_Lotse - HarvesterDriver
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Drives a combine or forage harvester along a fieldwork course (docs/kursformat.md), including the
headland turns, and provides the harvester state the unloader needs (ChopperEscort.compute).

Each update takes the vehicle pose and returns a command that maps directly onto GIANTS'
AIVehicleUtil.driveToPoint(vehicle, dt, acceleration, allowedToDrive, moveForwards, localX, localZ, maxSpeedKmh):
  localX, localZ   pure pursuit target in vehicle-local coordinates (left +x, forward +z)
  speed            m/s (maxSpeedKmh = speed * 3.6)
  moveForwards     always true: all maneuvers are forward only
  allowedToDrive   false when waiting for the unloader or at the course end
  finished         the course end is reached

How it works:
  * DrivePath inserts the turn maneuvers (TurnPlanner) into the course, planned with
    turningRadius * turnRadiusMargin so the vehicle keeps a steering reserve. Each turn ends with
    turnExitStraight metres on the next row's line, so the vehicle is straight when it reaches turnEnd.
  * Progress: the closest path point ahead of the last one, within searchDistance and with a heading
    check, so overshooting or skipping waypoints does not matter. If that point is further away than
    relocateDistance, the whole rest of the path is searched.
  * Steering: pure pursuit, the target is lookahead metres further along the path,
    lookahead = speed * lookaheadTime within [minLookahead, maxLookahead].
  * Speed: workingSpeed on rows, turnSpeed in turns, braking with `deceleration` before turns, curves
    (maxLateralAcceleration) and the course end.

The pose must be the centre of the non-steered axle (rear axle for front-steered vehicles).
Pure logic, no engine calls. Tests: tests/test_drive_harvester_driver.lua, tests/test_drive_sim_driving.lua.
]]

HarvesterDriver = {}
HarvesterDriver.__index = HarvesterDriver

HarvesterDriver.DEFAULTS = {
    turningRadius = 6.0,            -- m, smallest radius the vehicle can drive
    turnRadiusMargin = 1.2,         -- turns are planned with turningRadius * turnRadiusMargin
    workingSpeed = 3.0,             -- m/s on rows and headland passes
    turnSpeed = 1.5,                -- m/s in turn maneuvers
    deceleration = 0.5,             -- m/s^2, planned braking before turns, curves and the course end
    maxLateralAcceleration = 1.0,   -- m/s^2 in curves
    creepSpeed = 0.3,               -- m/s, minimum speed while approaching the course end
    stopTolerance = 0.3,            -- m before the course end counts as reached
    lookaheadTime = 1.2,            -- s
    minLookahead = 3.0,             -- m
    maxLookahead = 8.0,             -- m
    searchDistance = 20.0,          -- m along the path searched for the vehicle's progress
    relocateDistance = 5.0,         -- m off the path: search the whole rest of the path
    speedPreviewDistance = 30.0,    -- m ahead checked for curves
    turnStep = 0.5,                 -- m between generated turn points
    turnExitStraight = 4.0,         -- m straight on the next row's line at the end of a turn
}

---@param course table see docs/kursformat.md
---@param params table|nil overrides of HarvesterDriver.DEFAULTS
function HarvesterDriver.new(course, params)
    local self = setmetatable({}, HarvesterDriver)
    self.p = {}
    for k, v in pairs(HarvesterDriver.DEFAULTS) do
        self.p[k] = v
    end
    for k, v in pairs(params or {}) do
        self.p[k] = v
    end
    self.course = course
    self.path = DrivePath.build(course, self:getTurnRadius(),
                                 { turnStep = self.p.turnStep, turnExitStraight = self.p.turnExitStraight })
    self.waitForUnload = false
    self.finished = false
    return self
end

--- radius the turn maneuvers are planned with
function HarvesterDriver:getTurnRadius()
    return self.p.turningRadius * self.p.turnRadiusMargin
end

function HarvesterDriver:getPath()
    return self.path
end

--- distance driven along the path, m
function HarvesterDriver:getProgress()
    return self.s
end

function HarvesterDriver:isFinished()
    return self.finished
end

function HarvesterDriver:setWaitForUnload(wait)
    self.waitForUnload = wait and true or false
end

function HarvesterDriver:isWaitingForUnload()
    return self.waitForUnload
end

--- harvester state as ChopperEscort.compute expects it, nil before the first update
function HarvesterDriver:getState()
    return self.state
end

function HarvesterDriver:updateProgress(pose)
    local p = self.p
    local c
    if self.index == nil then
        c = DrivePath.findClosest(self.path, pose.x, pose.z, pose.dirX, pose.dirZ, 1, math.huge)
    else
        c = DrivePath.findClosest(self.path, pose.x, pose.z, pose.dirX, pose.dirZ, self.index, p.searchDistance)
        if c.distance > p.relocateDistance then
            local far = DrivePath.findClosest(self.path, pose.x, pose.z, pose.dirX, pose.dirZ, self.index, math.huge)
            if far.distance < c.distance then
                c = far
            end
        end
    end
    self.index, self.s = c.index, c.s
end

--- highest speed that still allows braking to `targetSpeed` within `distance`
local function brakingSpeed(targetSpeed, distance, deceleration)
    return math.sqrt(targetSpeed * targetSpeed + 2 * deceleration * math.max(0, distance))
end

function HarvesterDriver:targetSpeed()
    local p, pts = self.p, self.path.points
    local current = pts[self.index]
    local v = p.workingSpeed
    if current.inTurn then
        v = math.min(v, p.turnSpeed)
    end
    if current.nextTurnStartS then
        v = math.min(v, brakingSpeed(p.turnSpeed, current.nextTurnStartS - self.s, p.deceleration))
    end
    local k = self.index
    while k <= #pts and pts[k].s - self.s <= p.speedPreviewDistance do
        local curvature = math.abs(pts[k].curvature)
        if curvature > 1e-6 then
            local curveSpeed = math.sqrt(p.maxLateralAcceleration / curvature)
            v = math.min(v, brakingSpeed(curveSpeed, pts[k].s - self.s, p.deceleration))
        end
        k = k + 1
    end
    local toEnd = self.path.length - self.s
    v = math.min(v, math.max(p.creepSpeed, brakingSpeed(0, toEnd, p.deceleration)))
    return v
end

---@param dt number s since the last update
---@param pose table {x, z, dirX, dirZ, speed} of the non-steered axle centre, speed in m/s
---@return table command for AIVehicleUtil.driveToPoint, see the file header
function HarvesterDriver:update(dt, pose)
    local p = self.p
    self:updateProgress(pose)
    if self.s >= self.path.length - p.stopTolerance then
        self.finished = true
    end

    local speed = math.abs(pose.speed or 0)
    local lookahead = math.max(p.minLookahead, math.min(p.maxLookahead, speed * p.lookaheadTime))
    local tx, tz = DrivePath.pointAt(self.path, self.s + lookahead, self.index)
    local dx, dz = tx - pose.x, tz - pose.z
    local localX = dx * pose.dirZ - dz * pose.dirX
    local localZ = dx * pose.dirX + dz * pose.dirZ

    local targetSpeed = 0
    if not self.finished and not self.waitForUnload then
        targetSpeed = self:targetSpeed()
    end

    -- curvature of the arc pure pursuit drives to the target, limited to what the vehicle can do
    local d2 = localX * localX + localZ * localZ
    local curvature = d2 > 1e-9 and 2 * localX / d2 or 0
    local maxCurvature = 1 / p.turningRadius
    curvature = math.max(-maxCurvature, math.min(maxCurvature, curvature))

    local current = self.path.points[self.index]
    local wp = self.course.waypoints[current.courseIndex]
    self.state = {
        x = pose.x,
        z = pose.z,
        dirX = pose.dirX,
        dirZ = pose.dirZ,
        speed = speed,
        turnRate = curvature * speed,
        pipeSide = wp.harvestedSide or false,
        distanceToHeadland = current.nextTurnStartS and (current.nextTurnStartS - self.s) or nil,
        isTurning = current.inTurn,
    }

    return {
        localX = localX,
        localZ = localZ,
        speed = targetSpeed,
        maxSpeedKmh = targetSpeed * 3.6,
        moveForwards = true,
        allowedToDrive = targetSpeed > 0,
        finished = self.finished,
    }
end
