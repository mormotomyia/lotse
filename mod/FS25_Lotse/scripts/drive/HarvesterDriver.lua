--[[
FS25_Lotse - HarvesterDriver
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Drives a combine or forage harvester along a fieldwork course (docs/course-format.md), including the
headland turns, and provides the harvester state the unloader needs (ChopperEscort.compute), including the
turn ahead (getState().nextTurn) so the unloader can plan its own turn or keep out of a corner manoeuvre.

Each update takes the vehicle pose and returns a command that maps directly onto GIANTS'
AIVehicleUtil.driveToPoint(vehicle, dt, acceleration, allowedToDrive, moveForwards, localX, localZ, maxSpeedKmh):
  localX, localZ   pure pursuit target in vehicle-local coordinates (left +x, forward +z)
  speed            m/s (maxSpeedKmh = speed * 3.6)
  moveForwards     false only on the reverse leg of a headland corner's 3-point turn
  allowedToDrive   false when waiting for the unloader or at the course end
  finished         the course end is reached

How it works:
  * DrivePath inserts the turn maneuvers (TurnPlanner) into the course, planned with
    turningRadius * turnRadiusMargin so the vehicle keeps a steering reserve. Each turn ends with
    turnExitStraight metres on the next row's line, so the vehicle is straight when it reaches turnEnd.
  * Sharp headland corners are 3-point turns (TurnPlanner.planCorner): forwards past the corner while still
    harvesting, reverse onto the next side's line, then on forwards. Once past the corner the driver hands the
    manoeuvre to a PathFollower (pure pursuit with cusps) and takes over again where it ends.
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
    turnSpeed = 10 / 3.6,           -- m/s in turn maneuvers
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
    cornerMinReverseAngle = math.rad(45),   -- headland corners turning at least this much are 3-point turns
    cornerOvershoot = 0.5,          -- m further past the corner than the header needs
    cornerEndTolerance = 0.5,       -- m from the end of the reverse leg where the 3-point turn counts as done
}

---@param course table see docs/course-format.md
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
                                 { turnStep = self.p.turnStep, turnExitStraight = self.p.turnExitStraight,
                                   cornerMinReverseAngle = self.p.cornerMinReverseAngle,
                                   cornerOvershoot = self.p.cornerOvershoot })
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

--- harvester state as ChopperEscort.compute expects it, nil before the first update:
---   x, z, dirX, dirZ, speed     the pose of the last update (speed >= 0, also when reversing)
---   turnRate                    rad/s, + = left (the vehicle's yaw rate, also when reversing)
---   section                     section of the current waypoint ("headland" / "row" / ..., nil if the course has none)
---   rowIndex                    rowIndex of the current waypoint (nil off the rows)
---   pipeSide                    harvestedSide of the current waypoint ("left" / "right" / "both" / false)
---   distanceToHeadland          m along the path to the next turn start, nil if none ahead (also in a turn)
---   isTurning                   in a turn maneuver; for a 3-point corner from the corner until the end of the
---                               reverse leg
---   isReversing                 driving backwards (the reverse leg of a 3-point corner). Also as `reversing`,
---                               the name ChopperEscort.compute reads.
---   isWorking                   the header is cutting: on rows and headland passes and on the forward leg of a
---                               3-point corner (up to the cusp); not in other turns, not on reverse legs, not
---                               while waiting for the unloader, not on the way to the parking place (section
---                               "park": header folded), not after the course end
---   turnDistance                m driven since the start of the current turn, 0 when not turning
---   nextTurn                    the turn in progress, else the next one ahead, nil if none:
---       kind                    "rowChange" | "corner" | "other", see DrivePath.turnKind
---       reverses                true if the manoeuvre has a reverse leg (a 3-point corner)
---       startS, endS, length    path distances of the start and the end of the manoeuvre, length = endS - startS
---       distanceToStart         startS - progress, m; 0 or negative while in the turn
---       startPose, endPose      {x, z, yaw} where the manoeuvre starts (turnStart) and ends (start of the next
---                               straight section: the turnEnd waypoint; for a 3-point corner the end of the
---                               reverse leg on the next side's line, before the corner, facing along that side)
---       points                  {{x, z, forward}} the planned turn path from startPose to endPose, turnStep
---                               apart; forward = false on the reverse leg
---       nextHarvestedSide       harvestedSide of the turnEnd waypoint ("left" / "right" / "both" / false)
---   startPose, endPose and points are shared between updates: read only.
function HarvesterDriver:getState()
    return self.state
end

--- the static part of nextTurn for path turn k, built once
function HarvesterDriver:getTurnInfo(k)
    self.turnInfos = self.turnInfos or {}
    local info = self.turnInfos[k]
    if info == nil then
        local turn = self.path.turns[k]
        local points = {}
        for i = turn.startIndex, turn.endIndex do
            local p = self.path.points[i]
            table.insert(points, { x = p.x, z = p.z, forward = p.forward })
        end
        info = {
            kind = turn.kind,
            reverses = turn.reverses,
            startS = turn.startS,
            endS = turn.endS,
            length = turn.endS - turn.startS,
            startPose = turn.startPose,
            endPose = turn.endPose,
            points = points,
            nextHarvestedSide = self.course.waypoints[turn.courseEndIndex].harvestedSide or false,
        }
        self.turnInfos[k] = info
    end
    return info
end

--- index of the turn in progress or the next one ahead, nil if there is none. Progress only moves forward.
function HarvesterDriver:findTurnIndex()
    local turns = self.path.turns
    local k = self.turnIndex or 1
    while turns[k] and turns[k].endIndex <= self.index do
        k = k + 1
    end
    self.turnIndex = k
    return turns[k] and k or nil
end

--- nextTurn and turnDistance of the state
function HarvesterDriver:turnState()
    local k = self:findTurnIndex()
    if k == nil then
        return nil, 0
    end
    local info = self:getTurnInfo(k)
    local nextTurn = { distanceToStart = info.startS - self.s }
    for key, v in pairs(info) do
        nextTurn[key] = v
    end
    local turnDistance = 0
    if self.path.turns[k].startIndex <= self.index then
        turnDistance = math.max(0, self.s - info.startS)
    end
    return nextTurn, turnDistance
end

--- s of the cusp of the next turn if it reverses and the vehicle has not reached it yet, else nil
function HarvesterDriver:nextCuspS()
    local k = self:findTurnIndex()
    local turn = k and self.path.turns[k]
    if turn and turn.cuspS and self.s < turn.cuspS then
        return turn.cuspS
    end
    return nil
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
    local cuspS = self:nextCuspS()
    if cuspS then
        -- a 3-point corner ahead: stop at its cusp
        v = math.min(v, math.max(p.creepSpeed, brakingSpeed(0, cuspS - self.s, p.deceleration)))
    end
    -- curves ahead, up to the next cusp (the reverse leg is driven after a stop)
    local k = self.index
    while k <= #pts and pts[k].s - self.s <= p.speedPreviewDistance and pts[k].forward do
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

--- the vehicle has just passed the corner of a 3-point turn (path turn k): a PathFollower drives it
function HarvesterDriver:startManoeuvre(k)
    local p, turn, pts = self.p, self.path.turns[k], self.path.points
    local path = {}
    for i = turn.startIndex, turn.endIndex do
        local q = pts[i]
        local point = { x = q.x, z = q.z, forward = q.forward }
        if i > turn.cuspIndex then
            -- brake to a stop at the end of the reverse leg
            point.maxSpeed = math.max(p.creepSpeed, brakingSpeed(0, turn.endS - q.s, p.deceleration))
        end
        table.insert(path, point)
    end
    self.manoeuvre = {
        turn = turn,
        follower = PathFollower.new(path, { lookahead = p.minLookahead, speed = math.min(p.turnSpeed, p.workingSpeed),
                                            maxReverseSpeed = p.turnSpeed, deceleration = p.deceleration,
                                            creepSpeed = p.creepSpeed, endTolerance = p.cornerEndTolerance }),
    }
end

--- one step of the 3-point turn; nil when it is done (progress is then at its end)
function HarvesterDriver:driveManoeuvre(pose)
    local m = self.manoeuvre
    local cmd = m.follower:update(pose)
    if m.follower:isFinished() then
        self.manoeuvre = nil
        self.index, self.s = m.turn.endIndex, m.turn.endS
        return nil
    end
    self.index = m.turn.startIndex + m.follower:getIndex() - 1
    self.s = self.path.points[self.index].s
    return cmd
end

--- pure pursuit target and speed along the path
function HarvesterDriver:followPath(pose, speed)
    local p = self.p
    if self.s >= self.path.length - p.stopTolerance then
        self.finished = true
    end
    local lookahead = math.max(p.minLookahead, math.min(p.maxLookahead, speed * p.lookaheadTime))
    local targetS = self.s + lookahead
    local cuspS = self:nextCuspS()
    if cuspS and cuspS < targetS then
        targetS = cuspS                     -- never aim across a cusp
    end
    local tx, tz = DrivePath.pointAt(self.path, targetS, self.index)
    local dx, dz = tx - pose.x, tz - pose.z
    return { localX = dx * pose.dirZ - dz * pose.dirX, localZ = dx * pose.dirX + dz * pose.dirZ,
             speed = self:targetSpeed(), moveForwards = true }
end

---@param dt number s since the last update
---@param pose table {x, z, dirX, dirZ, speed} of the non-steered axle centre, speed in m/s
---@return table command for AIVehicleUtil.driveToPoint, see the file header
function HarvesterDriver:update(dt, pose)
    local p = self.p
    if self.manoeuvre == nil then
        self:updateProgress(pose)
        local k = self:findTurnIndex()
        local turn = k and self.path.turns[k]
        if turn and turn.reverses and self.index >= turn.startIndex and self.index < turn.endIndex then
            self:startManoeuvre(k)
        end
    end
    local speed = math.abs(pose.speed or 0)
    local cmd = self.manoeuvre and self:driveManoeuvre(pose)
    if not cmd then
        cmd = self:followPath(pose, speed)
    end
    local inManoeuvre = self.manoeuvre ~= nil
    local localX, localZ, moveForwards = cmd.localX, cmd.localZ, cmd.moveForwards ~= false

    local targetSpeed = 0
    if not self.finished and not self.waitForUnload then
        targetSpeed = cmd.speed
    end

    -- curvature of the arc pure pursuit drives to the target, limited to what the vehicle can do
    local d2 = localX * localX + localZ * localZ
    local curvature = d2 > 1e-9 and 2 * localX / d2 or 0
    local maxCurvature = 1 / p.turningRadius
    curvature = math.max(-maxCurvature, math.min(maxCurvature, curvature))

    local current = self.path.points[self.index]
    local wp = self.course.waypoints[current.courseIndex]
    local nextTurn, turnDistance = self:turnState()
    local isTurning = current.inTurn or inManoeuvre
    local reversing = inManoeuvre and not moveForwards
    self.state = {
        x = pose.x,
        z = pose.z,
        dirX = pose.dirX,
        dirZ = pose.dirZ,
        speed = speed,
        turnRate = curvature * (reversing and -speed or speed),
        pipeSide = wp.harvestedSide or false,
        section = wp.section,
        rowIndex = wp.rowIndex,
        distanceToHeadland = current.nextTurnStartS and (current.nextTurnStartS - self.s) or nil,
        isTurning = isTurning,
        isReversing = reversing,
        reversing = reversing,
        isWorking = not self.finished and not self.waitForUnload and wp.section ~= "park"
                and (not isTurning or (inManoeuvre and moveForwards)),
        turnDistance = turnDistance,
        nextTurn = nextTurn,
    }

    return {
        localX = localX,
        localZ = localZ,
        speed = targetSpeed,
        maxSpeedKmh = targetSpeed * 3.6,
        moveForwards = moveForwards,
        allowedToDrive = targetSpeed > 0,
        finished = self.finished,
    }
end
