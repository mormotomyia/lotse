--[[
FS25_Lotse - HarvestTeam
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One chopper and its unloader (Gespann). Everything the two decide per frame lives here: the game and the
simulation (tests/sim/FieldSim.lua) call the same update() and only differ in where the poses come from and
where the commands go. tests/test_harvest_team.lua describes the behaviour.

Per frame:
  * the chopper waits until its start delay (course.startDelay, m of working distance) has passed
  * HarvesterDriver drives the chopper along its course
  * the chopper's driven track is recorded (HarvesterTrail)
  * with isAllowed (the field: harvested ground) the free sides are checked on the field, not taken from the plan
  * ChopperEscort decides where the unloader goes and how fast; with the unloader behind, the chopper's
    speed is limited (harvesterMaxSpeed)
  * a limit from outside the team (setHarvesterLimit, the FieldCoordinator keeping the order on the headland
    rings) also limits or stops the chopper
  * the unloader never runs away from the chopper (ChopperEscort gets its heading)
  * a side the FieldCoordinator blocks (another team's chopper drives there, setBlockedSides) is not free
  * the unloader slows down where it has to steer hard (unloaderMaxLateralAcceleration), as a driver would;
    a target behind it means turning around at full lock
  * when the chopper is done, both stop
  * own turn: when the chopper turns into the next row and the unloader will be beside it there, the unloader
    does not follow the chopper's turn. Its target is a pose: beside the chopper at the start of the next row,
    heading that way. It plans its own turn there (UnloaderTurnPlanner, with its own turning radius, only where
    isAllowed says it may drive, reversing only if needed, keeping waitingClearance from where the chopper waits)
    and drives it (PathFollower). While the chopper is still turning it gives way: within yieldDistance of the
    chopper, with the chopper ahead of it, it stops. Afterwards ChopperEscort takes over.
    The chopper does not harvest without the unloader at its pipe: after its turn it waits at the start of the
    row until the unloader has finished its own turn.

Commands are in the format of HarvesterDriver.update: localX/localZ (target in vehicle-local coordinates,
left +x, forward +z), speed (m/s), moveForwards, allowedToDrive.
]]

HarvestTeam = {}
HarvestTeam.__index = HarvestTeam

HarvestTeam.DEFAULTS = {
    unloaderTurningRadius = 6,      -- m, of the unloader's rig
    unloaderHalfWidth = 1.5,        -- m, the own turn keeps this far inside the allowed area
    ownTurnSpeed = 10 / 3.6,        -- m/s
    unloaderMaxLateralAcceleration = 2.0, -- m/s^2, the unloader slows down where it has to steer hard
    yieldDistance = 6,              -- m, the unloader stops this close to the turning chopper ahead of it
    waitingClearance = 5,           -- m, the own turn keeps this far from where the chopper waits for it
    waitingStretch = 3,             -- m beyond the end of its turn the chopper may still roll while stopping
    freeSideCheckAlong = { -5, 0, 5 }, -- m along the chopper where its sides are checked on the field
    cornerClearance = 8,            -- m, at a sharp corner the unloader waits this far from the chopper's turn path
    cornerWaitBack = 1,             -- m, straight before the unloader's turn in behind its waiting pose
    cornerPrepareDistance = 15,     -- m before the chopper's corner turn the unloader pulls out
    cornerPathClearance = 6,        -- m, pulling out keeps this far from the chopper's turn path
}

local STOP = { localX = 0, localZ = 1, speed = 0, allowedToDrive = false, moveForwards = true }

---@param course table field course of the chopper (docs/course-format.md)
---@param params table|nil driver = HarvesterDriver params, escort = ChopperEscort params, trail = HarvesterTrail params,
---       isAllowed(x, z) (where the unloader may drive, e.g. harvested ground; default everywhere),
---       isDrivable(x, z) (also off the field, where the unloader may make room at a corner; default isAllowed), and
---       overrides of HarvestTeam.DEFAULTS
function HarvestTeam.new(course, params)
    params = params or {}
    local self = setmetatable({}, HarvestTeam)
    self.course = course
    self.driver = HarvesterDriver.new(course, params.driver)
    self.escortParams = params.escort
    self.track = HarvesterTrail.new(params.trail)
    local workingSpeed = (params.driver and params.driver.workingSpeed) or HarvesterDriver.DEFAULTS.workingSpeed
    self.startTime = (course.startDelay or 0) / workingSpeed
    self.time = 0
    self.finished = false
    for key, value in pairs(HarvestTeam.DEFAULTS) do
        self[key] = params[key] or value
    end
    self.isAllowed = params.isAllowed
    self.isDrivable = params.isDrivable or params.isAllowed
    self.trailParams = params.trail
    self.plannedTurns = {}
    self.plannedCorners = {}
    return self
end

--- the unloader's target pose when the chopper starts the next row after `turn`, nil if it will be behind
function HarvestTeam:poseAfterTurn(turn, unloaderPose)
    local side = turn.nextHarvestedSide
    local yaw = turn.endPose.yaw
    if self.others and #self.others > 0 then
        -- not beside where another team's chopper will drive
        local takenLeft, takenRight = FieldCoordinator.sidesTaken(turn.endPose.x, turn.endPose.z, math.sin(yaw),
                math.cos(yaw), self.others)
        local left = (side == "left" or side == "both") and not takenLeft
        local right = (side == "right" or side == "both") and not takenRight
        side = (left and right and "both") or (left and "left") or (right and "right") or false
    end
    local h = { x = turn.endPose.x, z = turn.endPose.z, dirX = math.sin(yaw), dirZ = math.cos(yaw), speed = 0,
                turnRate = 0, isTurning = false, distanceToHeadland = math.huge, pipeSide = side,
                freeLeft = side == "left" or side == "both", freeRight = side == "right" or side == "both" }
    local r = ChopperEscort.compute(h, { x = unloaderPose.x, z = unloaderPose.z }, self.escortParams)
    if r.mode ~= "beside" then
        return nil
    end
    return { x = r.targetX, z = r.targetZ, yaw = yaw }
end

--- isAllowed with the unloader's width (its corners too)
local function withWidth(isAllowed, w)
    if isAllowed == nil then
        return nil
    end
    return function(x, z)
        return isAllowed(x, z) and isAllowed(x - w, z - w) and isAllowed(x + w, z - w)
                and isAllowed(x - w, z + w) and isAllowed(x + w, z + w)
    end
end

local function poseOf(p)
    return { x = p.x, z = p.z, yaw = math.atan2(p.dirX, p.dirZ) }
end

--- sharp corner: pull out to the waiting pose, keeping clear of the chopper's turn; nil if there is no way
function HarvestTeam:planCorner(turn, unloaderPose)
    local wait, beside = self:cornerPoses(turn)
    local clearance = self.cornerPathClearance
    local function nearTurn(x, z)
        for _, p in ipairs(turn.points) do
            if (x - p.x) ^ 2 + (z - p.z) ^ 2 < clearance * clearance then
                return true
            end
        end
        return false
    end
    -- where it stands now it may drive away from, even if the field does not know it (e.g. at the start)
    local drivable = withWidth(self.isDrivable, self.unloaderHalfWidth)
    local sx, sz = unloaderPose.x, unloaderPose.z
    local function allowed(x, z)
        return (x - sx) ^ 2 + (z - sz) ^ 2 < 9 or drivable == nil or drivable(x, z)
    end
    local path = UnloaderTurnPlanner.plan(poseOf(unloaderPose), wait, {
        turningRadius = self.unloaderTurningRadius, isAllowed = allowed, isForbidden = nearTurn })
    if path == nil then
        return
    end
    self.corner = { phase = "out", turn = turn, wait = wait, beside = beside, path = path,
                    follower = PathFollower.new(path, { speed = self.ownTurnSpeed }) }
end

--- sharp corner: out to the waiting pose, wait until the chopper has turned, then in beside it.
--- Returns the unloader's command, nil when the corner is done (escort again).
function HarvestTeam:driveCorner(state, harvesterPose, unloaderPose)
    local c = self.corner
    if c.phase == "out" then
        local cmd = c.follower:update(unloaderPose)
        if not c.follower:isFinished() then
            return cmd
        end
        c.phase = "wait"
    end
    if c.phase == "wait" then
        local turnDone = not state.isTurning and (state.nextTurn == nil or state.nextTurn.startS ~= c.turn.startS)
        if not turnDone then
            return STOP
        end
        -- the chopper's track through its turn (forward, then back) is of no use any more
        self.track = HarvesterTrail.new(self.trailParams)
        self.track:add(harvesterPose.x, harvesterPose.z)
        local hx, hz, clearance = harvesterPose.x, harvesterPose.z, self.waitingClearance
        local path = UnloaderTurnPlanner.plan(poseOf(unloaderPose), c.beside, {
            turningRadius = self.unloaderTurningRadius,
            isAllowed = withWidth(self.isDrivable, self.unloaderHalfWidth),
            isForbidden = function(x, z) return (x - hx) ^ 2 + (z - hz) ^ 2 < clearance * clearance end })
        if path == nil then
            self.corner = nil
            return nil
        end
        c.phase, c.path = "in", path
        c.follower = PathFollower.new(path, { speed = self.ownTurnSpeed })
    end
    local cmd = c.follower:update(unloaderPose)
    if c.follower:isFinished() then
        self.corner = nil
        return nil
    end
    return cmd
end

function HarvestTeam:planOwnTurn(turn, unloaderPose)
    local goal = self:poseAfterTurn(turn, unloaderPose)
    if goal == nil then
        return
    end
    local isAllowed = self.isAllowed
    local w = self.unloaderHalfWidth
    local function allowedWithWidth(x, z)
        return isAllowed(x, z) and isAllowed(x - w, z - w) and isAllowed(x + w, z - w)
                and isAllowed(x - w, z + w) and isAllowed(x + w, z + w)
    end
    local start = { x = unloaderPose.x, z = unloaderPose.z, yaw = math.atan2(unloaderPose.dirX, unloaderPose.dirZ) }
    -- it is still in its lane: first drive on to where the chopper's turn begins
    local r = self.unloaderTurningRadius
    local toTurn = (turn.startPose.x - start.x) * unloaderPose.dirX + (turn.startPose.z - start.z) * unloaderPose.dirZ
    local extensions = toTurn > 0 and { toTurn, toTurn + r / 2, toTurn + r } or nil
    -- the chopper waits at the end of its turn (rolling on a little while it stops): keep clear of it
    local e, clearance = turn.endPose, self.waitingClearance
    local ex, ez = math.sin(e.yaw), math.cos(e.yaw)
    local function nearWaitingChopper(x, z)
        local along = math.max(0, math.min(self.waitingStretch, (x - e.x) * ex + (z - e.z) * ez))
        return (x - e.x - ex * along) ^ 2 + (z - e.z - ez * along) ^ 2 < clearance * clearance
    end
    local path = UnloaderTurnPlanner.plan(start, goal, { turningRadius = r, startExtensions = extensions,
                                                         isAllowed = isAllowed and allowedWithWidth or nil,
                                                         isForbidden = nearWaitingChopper })
    if path then
        self.ownTurn = PathFollower.new(path, { speed = self.ownTurnSpeed })
        self.ownTurnPath = path
    end
end

--- sharp corner (the chopper drives a 3-point turn): where the unloader waits and where it goes afterwards.
--- beside: beside the chopper at the end of its turn, on the outer side (where the old side's lane continued);
--- wait: facing the old direction, one forward turn (unloaderTurningRadius) before `beside`, moved back along
--- the old direction until it keeps cornerClearance from every point of the chopper's turn.
---@return table wait {x, z, yaw}, table beside {x, z, yaw}
function HarvestTeam:cornerPoses(turn)
    local P = self.escortParams or {}
    local lateral = P.pipeLateral or ChopperEscort.DEFAULTS.pipeLateral
    local along = P.alongOffset or ChopperEscort.DEFAULTS.alongOffset
    local y0, y1 = turn.startPose.yaw, turn.endPose.yaw
    local d0x, d0z, d1x, d1z = math.sin(y0), math.cos(y0), math.sin(y1), math.cos(y1)
    local l1x, l1z = d1z, -d1x                                    -- left of the new direction
    local outer = (d0x * l1x + d0z * l1z) >= 0 and 1 or -1        -- the old direction points to the outer side
    local e = turn.endPose
    local beside = { x = e.x + d1x * along + l1x * lateral * outer, z = e.z + d1z * along + l1z * lateral * outer,
                     yaw = y1 }
    -- the turn from the old to the new direction: left (yaw grows) when the outer side is the right side
    local turnSign = -outer
    local r = self.unloaderTurningRadius
    local cx, cz = beside.x + turnSign * r * l1x, beside.z + turnSign * r * l1z
    local l0x, l0z = d0z, -d0x
    local wait = { x = cx - turnSign * r * l0x, z = cz - turnSign * r * l0z, yaw = y0 }
    local function clear()
        for _, p in ipairs(turn.points) do
            if (wait.x - p.x) ^ 2 + (wait.z - p.z) ^ 2 < self.cornerClearance ^ 2 then
                return false
            end
        end
        return true
    end
    wait.x, wait.z = wait.x - d0x * self.cornerWaitBack, wait.z - d0z * self.cornerWaitBack
    for _ = 1, 100 do
        if clear() then
            break
        end
        wait.x, wait.z = wait.x - d0x * 0.5, wait.z - d0z * 0.5
    end
    return wait, beside
end

--- own turn: follow the planned path, give way to the chopper
function HarvestTeam:driveOwnTurn(harvesterPose, unloaderPose, harvesterTurning)
    local cmd = self.ownTurn:update(unloaderPose)
    if self.ownTurn:isFinished() then
        self.ownTurn = nil
        return nil
    end
    local dx, dz = harvesterPose.x - unloaderPose.x, harvesterPose.z - unloaderPose.z
    local sign = cmd.moveForwards and 1 or -1
    local ahead = (dx * unloaderPose.dirX + dz * unloaderPose.dirZ) * sign > 0
    -- give way only while the chopper is still turning; when it waits for us, our path keeps clear of it
    if harvesterTurning and ahead and math.sqrt(dx * dx + dz * dz) < self.yieldDistance then
        cmd.speed = 0
    end
    return cmd
end

--- world point -> local coordinates of a vehicle with this pose (left +x, forward +z)
local function toLocal(pose, wx, wz)
    local dx, dz = wx - pose.x, wz - pose.z
    return dx * pose.dirZ - dz * pose.dirX, dx * pose.dirX + dz * pose.dirZ
end

---@param dt number s
---@param harvesterPose table x, z, dirX, dirZ, speed of the chopper
---@param unloaderPose table x, z, dirX, dirZ, speed of the unloader
---@return table harvesterCommand, table unloaderCommand
function HarvestTeam:update(dt, harvesterPose, unloaderPose)
    self.time = self.time + dt
    local harvesterCmd = self.driver:update(dt, harvesterPose)
    local state = self.driver:getState()
    self.finished = self.driver:isFinished() and math.abs(harvesterPose.speed or 0) < 1e-3

    self.track:add(harvesterPose.x, harvesterPose.z)
    local h = {}
    for k, v in pairs(state) do
        h[k] = v
    end
    h.trail = self.track
    if self.isAllowed then
        -- which side is really harvested: ask the field, the course's plan may be wrong (e.g. a chopper on
        -- an inner headland ahead of the one on the outer headland)
        h.freeLeft = self:sideIsHarvested(state, 1)
        h.freeRight = self:sideIsHarvested(state, -1)
    end
    -- a side where another team's chopper drives is not free (its unloader may come there)
    if self.blockLeft then
        h.freeLeft = false
    end
    if self.blockRight then
        h.freeRight = false
    end
    local r = ChopperEscort.compute(h, { x = unloaderPose.x, z = unloaderPose.z, dirX = unloaderPose.dirX,
                                         dirZ = unloaderPose.dirZ }, self.escortParams)
    self.result, self.state = r, state

    if self:isWaiting() then
        return STOP, STOP
    end
    for _, limit in ipairs({ r.harvesterMaxSpeed or false, self.limitSpeed or false }) do
        if limit and harvesterCmd.speed > limit then
            harvesterCmd.speed, harvesterCmd.maxSpeedKmh = limit, limit * 3.6
        end
    end
    if self.limitHold then
        harvesterCmd.speed, harvesterCmd.maxSpeedKmh, harvesterCmd.allowedToDrive = 0, 0, false
    end
    if self.finished then
        return harvesterCmd, STOP
    end
    local turn = state.nextTurn
    if self.ownTurn == nil and state.isTurning and turn and turn.kind == "rowChange"
            and not self.plannedTurns[turn.startS] then
        self.plannedTurns[turn.startS] = true
        self:planOwnTurn(turn, unloaderPose)
    end
    if self.corner == nil and self.ownTurn == nil and turn and turn.kind == "corner" and turn.reverses
            and not self.plannedCorners[turn.startS] and turn.distanceToStart <= self.cornerPrepareDistance then
        self.plannedCorners[turn.startS] = true
        self:planCorner(turn, unloaderPose)
    end
    if self.corner then
        local cmd = self:driveCorner(state, harvesterPose, unloaderPose)
        if cmd then
            if not state.isTurning then
                -- after its turn the chopper waits until the unloader is at its pipe again
                local c = self.corner
                local passed = state.nextTurn == nil or state.nextTurn.startS ~= c.turn.startS
                if c.phase == "in" or passed then
                    harvesterCmd.speed, harvesterCmd.maxSpeedKmh, harvesterCmd.allowedToDrive = 0, 0, false
                end
            end
            return harvesterCmd, cmd
        end
    end
    if self.ownTurn then
        local cmd = self:driveOwnTurn(harvesterPose, unloaderPose, state.isTurning)
        if cmd then
            if not state.isTurning then
                -- a chopper does not harvest without the unloader at its pipe: wait at the start of the row
                harvesterCmd.speed, harvesterCmd.maxSpeedKmh, harvesterCmd.allowedToDrive = 0, 0, false
            end
            return harvesterCmd, cmd
        end
    end
    local lx, lz = toLocal(unloaderPose, r.aimX, r.aimZ)
    if r.moveForwards and lz < 0 then
        -- the target is behind: turn around at full lock toward its side (pure pursuit would barely steer)
        lx, lz = (lx >= 0 and 1 or -1) * 0.9 * self.unloaderTurningRadius, 0
    end
    return harvesterCmd, { localX = lx, localZ = lz, speed = self:curveSpeed(lx, lz, r.speed),
                           moveForwards = r.moveForwards, allowedToDrive = true }
end

--- speed limit for steering to the local point (lx, lz): the curvature of the arc there, at most full lock
--- (a point behind needs a full turn), and no more than unloaderMaxLateralAcceleration on it
function HarvestTeam:curveSpeed(lx, lz, speed)
    local maxCurvature = 1 / self.unloaderTurningRadius
    local d2 = lx * lx + lz * lz
    local curvature = maxCurvature
    if lz > 0 and d2 > 1e-9 then
        curvature = math.min(maxCurvature, math.abs(2 * lx / d2))
    end
    if curvature < 1e-6 then
        return speed
    end
    return math.min(speed, math.sqrt(self.unloaderMaxLateralAcceleration / curvature))
end

--- is the ground beside the chopper (sign 1 = left, -1 = right) harvested where the unloader would drive?
--- Checks the unloader's width at the pipe distance, a little behind and ahead of the chopper.
function HarvestTeam:sideIsHarvested(state, sign)
    local lx, lz = state.dirZ * sign, -state.dirX * sign
    local lateral = (self.escortParams and self.escortParams.pipeLateral) or ChopperEscort.DEFAULTS.pipeLateral
    for _, side in ipairs({ lateral - self.unloaderHalfWidth, lateral + self.unloaderHalfWidth }) do
        for _, along in ipairs(self.freeSideCheckAlong) do
            local x = state.x + lx * side + state.dirX * along
            local z = state.z + lz * side + state.dirZ * along
            if not self.isAllowed(x, z) then
                return false
            end
        end
    end
    return true
end

--- limit from outside the team (FieldCoordinator: the order of the choppers on the headland rings)
---@param maxSpeed number|nil m/s, nil = no limit
---@param hold boolean the chopper must stand still
function HarvestTeam:setHarvesterLimit(maxSpeed, hold)
    self.limitSpeed, self.limitHold = maxSpeed, hold or false
end

--- sides the unloader must not use because another team's chopper drives there (FieldCoordinator)
function HarvestTeam:setBlockedSides(left, right)
    self.blockLeft, self.blockRight = left or false, right or false
end

--- the other teams' choppers ({x, z}, from the FieldCoordinator): the unloader's target after a turn is not
--- beside where one of them drives (FieldCoordinator.sidesTaken)
function HarvestTeam:setOtherHarvesters(others)
    self.others = others
end

--- still waiting for its start delay
function HarvestTeam:isWaiting()
    return self.time < self.startTime
end

function HarvestTeam:isFinished()
    return self.finished
end

--- the last ChopperEscort result (where the unloader should be), nil before the first update
function HarvestTeam:escortResult()
    return self.result
end

--- the chopper's state as of the last update
function HarvestTeam:harvesterState()
    return self.state
end

--- "ownTurn" while the unloader drives its own turn, "corner" while it makes room at a sharp corner, else "escort"
function HarvestTeam:unloaderMode()
    return (self.ownTurn and "ownTurn") or (self.corner and "corner") or "escort"
end

--- the unloader's corner manoeuvre in progress: {phase = "out" | "wait" | "in", wait, beside, path}, nil if none
function HarvestTeam:cornerManoeuvre()
    return self.corner
end

--- the planned own turn (UnloaderTurnPlanner path), nil if none was planned
function HarvestTeam:ownTurnPlan()
    return self.ownTurnPath
end

function HarvestTeam:trail()
    return self.track
end
