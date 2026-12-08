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
  * the chopper does not harvest without an unloader at its pipe at all: without one (unloaderPose nil) it stands;
    with its unloader out of the pipe's reach (inPipeReach: along and to the side) it stands after pipeGapAllowance m.
    Only with the unloader close behind it (needsRoom) it creeps on: there the chopper driving on helps.
    While it stands, an unloader level with its place but out of reach to the side closes in (ChopperEscort closeIn),
    only over isDrivable ground and not near another team's chopper (closeInCommand). ChopperEscort's lag counts that miss to the side as well.
  * several unloaders take turns (FieldLogistics decides who): setUnloader(id) changes the unloader at the pipe and
    drops the old one's manoeuvres; setUnloadLimit slows the chopper down or stops it when the active one is nearly
    full and nobody can take over. The next unloader waits on the chopper's track (standbyTarget, standbyCommand):
    standbyDistance back and at least minUnloaderGap behind the active one.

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
    yieldHold = 1.5,                -- s: the escort works with the strongest steering of the chopper in this time, so
                                    -- yielding (and falling back) is held until it has stopped steering towards the
                                    -- unloader (decided by the user: no change of mode without a real reason)
    waitingClearance = 5,           -- m, the own turn keeps this far from where the chopper waits for it
    waitingStretch = 3,             -- m beyond the end of its turn the chopper may still roll while stopping
    freeSideCheckAlong = { -5, 0, 5 }, -- m along the chopper where its sides are checked on the field
    cornerClearance = 8,            -- m, at a sharp corner the unloader waits this far from the chopper's turn path
    cornerWaitBack = 1,             -- m, straight before the unloader's turn in behind its waiting pose
    cornerPrepareDistance = 15,     -- m before the chopper's corner turn the unloader pulls out
    cornerPathClearance = 6,        -- m, pulling out keeps this far from the chopper's turn path
    -- where the pipe reaches the unloader, in the chopper's frame (m along, m sideways): beside or behind it
    rigOffset = 0,              -- m from the tractor's rear axle back to its trailer's axle (0: no trailer); the pipe
                                -- fills the trailer (decided by the user, 2026-12-07: trailers are simulated)
    pipeBesideAlong = { -9, 4 },
    escortGiveUp = 20,          -- s the chopper waits for its unloader before the escort counts as stalled (the
                                -- driver then plans a way to the pipe)
    pipeBesideLateral = { 4, 12.5 },
    pipeBehindAlong = { -17, -7 },
    pipeBehindLateral = 3.5,
    -- several unloaders
    openingDistance = 25,           -- m a chopper may harvest alone at its start, before any unloader can follow it
    creepSpeed = 0.5,               -- m/s, the chopper creeps on to give an unloader right behind it room
    pipeGapAllowance = 2,           -- m a chopper may harvest without an unloader within reach of its pipe
    besideSlack = 3,                -- m after a corner its place beside the chopper may be further on, to come in forwards
    needsRoomBehind = 20,           -- m: an unloader this close behind the chopper ...
    needsRoomLateral = 10,          -- ... and this close to its line: it creeps on
    pipeLagTolerance = 5,           -- m, the chopper waits while its unloader is further behind its place at the pipe
    catchingUpSpeed = 0.1,          -- m/s, ... and faster than this (it is still coming)
    closeInClearance = 25,          -- m: closing in (ChopperEscort closeIn) only this far from another team's chopper
    standbyDistance = 20,           -- m back on the chopper's track the next unloader waits
    minUnloaderGap = 15,            -- m, the next unloader waits at least this far (on the track) behind the active one
    standbyTrackTolerance = 2.5,    -- m, further off the chopper's track the next unloader needs a planned way to it
    standbyMaxBack = 700,           -- m back on its track an unloader still follows it and catches up (decided by the
                                    -- user: it gets onto the track where it can first and follows it; the whole
                                    -- track the chopper keeps, HarvesterTrail.maxLength)
    standbyMaxSpeed = 20 / 3.6,     -- m/s, catching up on the track
    standbyCatchUpGain = 0.5,       -- 1/s, speed change per m behind its place
    standbyDeceleration = 2.0,      -- m/s^2, catches up only as fast as it can brake to the chopper's speed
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
    self.track = HarvesterTrail.new(params.trail)
    local workingSpeed = (params.driver and params.driver.workingSpeed) or HarvesterDriver.DEFAULTS.workingSpeed
    self.startTime = (course.startDelay or 0) / workingSpeed
    self.time = 0
    self.finished = false
    for key, value in pairs(HarvestTeam.DEFAULTS) do
        self[key] = params[key] or value
    end
    -- the escort closes in to where this team's pipe reaches, with this team's unloader turning radius
    local escort = {}
    for k, v in pairs(params.escort or {}) do
        escort[k] = v
    end
    escort.pipeReachMinLateral = escort.pipeReachMinLateral or self.pipeBesideLateral[1]
    escort.pipeReachMaxLateral = escort.pipeReachMaxLateral or self.pipeBesideLateral[2]
    escort.unloaderTurningRadius = escort.unloaderTurningRadius or self.unloaderTurningRadius
    if self.rigOffset > 0 then
        -- with a trailer the pipe fills the trailer: the tractor drives rigOffset m further ahead
        escort.alongOffset = (escort.alongOffset or ChopperEscort.DEFAULTS.alongOffset) + self.rigOffset
    end
    self.escortParams = escort
    self.isAllowed = params.isAllowed
    self.isDrivable = params.isDrivable or params.isAllowed
    self.trailParams = params.trail
    self.plannedTurns = {}
    self.plannedCorners = {}
    self.unloadFactor, self.unloadHold = 1, false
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
    -- noCloseIn: the chopper is not standing there, it will drive on (measured: "close in" here meant no own turn
    -- was ever planned and the unloader followed the turning chopper at full lock through the crop)
    local h = { x = turn.endPose.x, z = turn.endPose.z, dirX = math.sin(yaw), dirZ = math.cos(yaw), speed = 0,
                noCloseIn = true,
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
        local opts = {
            turningRadius = self.unloaderTurningRadius,
            isAllowed = withWidth(self.isDrivable, self.unloaderHalfWidth),
            isForbidden = function(x, z) return (x - hx) ^ 2 + (z - hz) ^ 2 < clearance * clearance end }
        -- in forwards: its place beside the chopper, or up to besideSlack m further on along the new side (still in
        -- reach of the pipe) if it stands a little off its waiting pose; the first way without backing up
        local path
        for _, ahead in ipairs({ 0, 1, 2, 3 }) do
            if ahead <= self.besideSlack then
                local b = c.beside
                local goal = { x = b.x + math.sin(b.yaw) * ahead, z = b.z + math.cos(b.yaw) * ahead, yaw = b.yaw }
                local p = UnloaderTurnPlanner.plan(poseOf(unloaderPose), goal, opts)
                if p and (path == nil or (path.reverseLength or 0) > 0) then
                    path = p
                end
                if path and (path.reverseLength or 0) == 0 then
                    break
                end
            end
        end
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
---@param unloaderPose table x, z, dirX, dirZ, speed of the unloader at the pipe (nil: none steered by the escort)
---@param activePose table optional: where its active unloader is, whatever it is busy with. Within reach of the pipe
---       the chopper harvests on (only where it is counts, not what its driver does)
---@return table harvesterCommand, table unloaderCommand
function HarvestTeam:update(dt, harvesterPose, unloaderPose, activePose)
    local hc, uc = self:updateTeam(dt, harvesterPose, unloaderPose, activePose)
    if uc ~= nil and uc ~= STOP then
        self:markStalled(dt, hc, uc)
    end
    return hc, uc
end

function HarvestTeam:updateTeam(dt, harvesterPose, unloaderPose, activePose)
    self.time = self.time + dt
    local harvesterCmd = self.driver:update(dt, harvesterPose)
    local state = self.driver:getState()
    self.finished = self.driver:isFinished() and math.abs(harvesterPose.speed or 0) < 1e-3

    self.track:add(harvesterPose.x, harvesterPose.z)
    self.harvesterPose = harvesterPose
    -- decided by the user (2026-12-06): a corner turn is driven to its end without an unloader at the pipe (the
    -- unloader may have left full in it); the next one takes over at the start of the next side
    local inCorner = state.isTurning and state.nextTurn ~= nil and state.nextTurn.kind == "corner"
    if inCorner and state.nextTurn.reverses then
        self.reversingCorner = state.nextTurn.startS
    elseif self.reversingCorner and not state.isTurning
            and (state.nextTurn == nil or state.nextTurn.startS ~= self.reversingCorner) then
        -- through its corner turn (forward, then back): that track is of no use to an unloader (it would follow it
        -- into the chopper), it starts anew on the next side (also when no unloader drove the corner with it)
        self.reversingCorner = nil
        self.track = HarvesterTrail.new(self.trailParams)
    end
    if self.startX == nil then
        self.startX, self.startZ = harvesterPose.x, harvesterPose.z
    end
    if unloaderPose == nil then
        -- nobody at the pipe: the chopper does not harvest, except that it opens its way at the start (nothing is
        -- harvested yet where an unloader could follow it)
        self.state, self.result, self.atPipe = state, nil, false
        local opening = not self.hadUnloader
                and (harvesterPose.x - self.startX) ^ 2 + (harvesterPose.z - self.startZ) ^ 2 < self.openingDistance ^ 2
        local inReach = activePose ~= nil and self:inPipeReach(harvesterPose, activePose)
        self.atPipe = inReach
        if not self:isWaiting() and not opening and not inCorner and not inReach then
            harvesterCmd.speed, harvesterCmd.maxSpeedKmh, harvesterCmd.allowedToDrive = 0, 0, false
        end
        return self:isWaiting() and STOP or harvesterCmd, nil
    end
    self.hadUnloader = true
    local h = {}
    for k, v in pairs(state) do
        h[k] = v
    end
    h.trail = self.track
    h.lastMode = self.escortMode
    -- the strongest steering of the last yieldHold s (turnRateOverride: set by tests that steer the chopper)
    local rate = self.turnRateOverride or state.turnRate or 0
    self.turnHistory = self.turnHistory or {}
    table.insert(self.turnHistory, { t = self.time, rate = rate })
    while self.turnHistory[1] and self.turnHistory[1].t < self.time - self.yieldHold do
        table.remove(self.turnHistory, 1)
    end
    for _, e in ipairs(self.turnHistory) do
        if math.abs(e.rate) > math.abs(rate) then
            rate = e.rate
        end
    end
    h.turnRate = rate
    if self.isAllowed then
        -- which side is really harvested: ask the field, the course's plan may be wrong (e.g. a chopper on
        -- an inner headland ahead of the one on the outer headland)
        h.freeLeft = self:sideIsHarvested(state, 1)
        h.freeRight = self:sideIsHarvested(state, -1)
        h.whyNotLeft = not h.freeLeft and "not harvested" or nil
        h.whyNotRight = not h.freeRight and "not harvested" or nil
    end
    -- decided by the user: the chopper tells its unloader on which side it wants it (its course plans the side, e.g.
    -- outside while circling); if that side is not free the unloader goes behind, never to the other side
    if h.unloaderSide == nil and (state.pipeSide == "left" or state.pipeSide == "right") then
        h.unloaderSide = state.pipeSide
    end
    -- a side where another team's chopper drives is not free (its unloader may come there)
    if self.blockLeft then
        h.freeLeft, h.whyNotLeft = false, self.whyBlockLeft or "another chopper there"
    end
    if self.blockRight then
        h.freeRight, h.whyNotRight = false, self.whyBlockRight or "another chopper there"
    end
    local r = ChopperEscort.compute(h, { x = unloaderPose.x, z = unloaderPose.z, dirX = unloaderPose.dirX,
                                         dirZ = unloaderPose.dirZ, closingIn = self.closingIn }, self.escortParams)
    self.result, self.state = r, state
    self.atPipe = self:inPipeReach(harvesterPose, unloaderPose)
    if r.mode ~= self.escortMode then
        self:event({ kind = "escort", from = self.escortMode, to = r.mode, why = r.reason })
        self.escortMode = r.mode
    end


    if self:isWaiting() then
        return STOP, STOP
    end
    -- in a corner turn only the chopper gap (limitSpeed) counts, not where the unloader is
    for _, limit in ipairs({ not inCorner and r.harvesterMaxSpeed or false, self.limitSpeed or false,
                             not inCorner and self.unloadFactor < 1 and self.unloadFactor * harvesterCmd.speed or false }) do
        if limit and harvesterCmd.speed > limit then
            harvesterCmd.speed, harvesterCmd.maxSpeedKmh = limit, limit * 3.6
        end
    end
    -- a chopper does not harvest without an unloader at its pipe, nor when the dispatcher says so
    if self.limitHold or (self.unloadHold and not inCorner) then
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
    local turnAround = false
    if r.moveForwards and lz < 0 then
        -- the target is behind: turn around at full lock toward its side (pure pursuit would barely steer); this
        -- does not look at the ground or the traffic, so it says so (turnAround: the driver plans a way instead)
        lx, lz = (lx >= 0 and 1 or -1) * 0.9 * self.unloaderTurningRadius, 0
        turnAround = true
    end
    local unloaderCmd = { localX = lx, localZ = lz, speed = self:curveSpeed(lx, lz, r.speed),
                          moveForwards = r.moveForwards, allowedToDrive = true, turnAround = turnAround or nil }
    self.closingIn = nil
    if r.mode == "closeIn" then
        unloaderCmd = self:closeInCommand(unloaderPose, r, unloaderCmd)
    end
    if r.backUpToPlace and self.isDrivable and not self:lineIsDrivable(unloaderPose, r.aimX, r.aimZ) then
        unloaderCmd.speed = 0              -- backing up to its place only over drivable ground (v55: off the field)
    end
    -- a chopper never harvests without an unloader within reach of its pipe (decided by the user; agreed: at most
    -- pipeGapAllowance m, e.g. while its unloader makes room at a corner): after that it stands until one is there,
    -- whatever the unloader is doing. Only an unloader close behind it (too close to get to its place, or swinging
    -- into the lane behind it, which works only while the chopper moves; it does not back up) needs the chopper to
    -- move: then it creeps on.
    if self.atPipe then
        self.withoutPipe = 0
    elseif state.isWorking and not state.isTurning then
        self.withoutPipe = (self.withoutPipe or 0) + math.abs(harvesterPose.speed or 0) * dt
        if self:needsRoom(harvesterPose, unloaderPose) then
            if harvesterCmd.speed > self.creepSpeed then
                harvesterCmd.speed, harvesterCmd.maxSpeedKmh = self.creepSpeed, self.creepSpeed * 3.6
            end
        elseif self.withoutPipe >= self.pipeGapAllowance then
            harvesterCmd.speed, harvesterCmd.maxSpeedKmh, harvesterCmd.allowedToDrive = 0, 0, false
        end
    end
    return harvesterCmd, unloaderCmd
end

--- the chopper waits for its unloader and the escort (or the corner / own turn manoeuvre) does not bring it there:
--- it cannot get to its place by itself, the driver plans a way there after a while (unloaderCmd.stalled)
function HarvestTeam:markStalled(dt, harvesterCmd, unloaderCmd)
    if harvesterCmd == nil or unloaderCmd == nil then
        return
    end
    local stands = harvesterCmd.allowedToDrive == false or (harvesterCmd.speed or 0) <= 0
    if not self.atPipe and stands then
        self.pipeWait = (self.pipeWait or 0) + dt
    else
        self.pipeWait = 0
    end
    -- also when it keeps it moving without bringing it there (measured, v62: back and forth for 50 min; v75: the
    -- corner manoeuvre steered it into the chopper's side)
    if not self.atPipe and stands and ((unloaderCmd.speed or 0) < 0.1 or self.pipeWait >= self.escortGiveUp) then
        unloaderCmd.stalled = true
    end
end

--- is the arc the unloader drives forwards to (wx, wz) (pure pursuit: tangent to its heading) drivable ground?
--- false if the point is not ahead of it
local function arcIsDrivable(unloaderPose, wx, wz, drivable)
    local lx, lz = toLocal(unloaderPose, wx, wz)
    if lz <= 0 then
        return false
    end
    local d2 = lx * lx + lz * lz
    local k = 2 * lx / d2
    local length = math.abs(k) < 1e-6 and math.sqrt(d2) or 2 * math.asin(math.min(1, math.sqrt(d2) * math.abs(k) / 2)) / math.abs(k)
    local n = math.max(1, math.ceil(length))
    for i = 0, n do
        local s = length * i / n
        local px, pz = 0, s
        if math.abs(k) >= 1e-6 then
            px, pz = (1 - math.cos(k * s)) / k, math.sin(k * s) / k
        end
        -- local (left, forward) to world
        local x = unloaderPose.x + px * unloaderPose.dirZ + pz * unloaderPose.dirX
        local z = unloaderPose.z - px * unloaderPose.dirX + pz * unloaderPose.dirZ
        if not drivable(x, z) then
            return false
        end
    end
    return true
end

--- is the straight line from the unloader to (wx, wz) drivable ground?
local function lineIsDrivable(unloaderPose, wx, wz, drivable)
    local length = math.sqrt((wx - unloaderPose.x) ^ 2 + (wz - unloaderPose.z) ^ 2)
    local n = math.max(1, math.ceil(length))
    for i = 0, n do
        local t = i / n
        if not drivable(unloaderPose.x + (wx - unloaderPose.x) * t, unloaderPose.z + (wz - unloaderPose.z) * t) then
            return false
        end
    end
    return true
end

--- closing in (ChopperEscort closeIn) only over drivable ground (isDrivable, with the unloader's width): where it
--- would back up onto ground that is not drivable it swings in forwards at once, if that arc is drivable; else it
--- keeps the escort's way without closing in (approachAimX/Z, approachSpeed), as before there was closeIn. So it
--- does within closeInClearance of another team's chopper (its unloader may pass there; measured: 2.3 m apart).
--- Remembers what it did (closingIn: "forwards", "backwards"; ChopperEscort goes on with it).
--- can the unloader drive straight from its pose to (wx, wz) over drivable ground, all its width?
function HarvestTeam:lineIsDrivable(unloaderPose, wx, wz)
    return lineIsDrivable(unloaderPose, wx, wz, withWidth(self.isDrivable, self.unloaderHalfWidth))
end

function HarvestTeam:closeInCommand(unloaderPose, r, cmd)
    local drivable = self.isDrivable and withWidth(self.isDrivable, self.unloaderHalfWidth)
    local crowded = false
    for _, o in ipairs(self.others or {}) do
        if o.x and o.z and (o.x - unloaderPose.x) ^ 2 + (o.z - unloaderPose.z) ^ 2 < self.closeInClearance ^ 2 then
            crowded = true
        end
    end
    if crowded then
        drivable = function() return false end
    end
    if drivable == nil or (r.moveForwards and arcIsDrivable(unloaderPose, r.aimX, r.aimZ, drivable))
            or (not r.moveForwards and lineIsDrivable(unloaderPose, r.aimX, r.aimZ, drivable)) then
        self.closingIn = r.moveForwards and "forwards" or "backwards"
        return cmd
    end
    if not r.moveForwards and r.swingInX and arcIsDrivable(unloaderPose, r.swingInX, r.swingInZ, drivable) then
        local lx, lz = toLocal(unloaderPose, r.swingInX, r.swingInZ)
        self.closingIn = "forwards"
        return { localX = lx, localZ = lz, speed = self:curveSpeed(lx, lz, r.speed), moveForwards = true,
                 allowedToDrive = true }
    end
    local lx, lz = toLocal(unloaderPose, r.approachAimX, r.approachAimZ)
    if lz < 0 then
        -- the target is behind: turn around at full lock toward its side (as in update)
        lx, lz = (lx >= 0 and 1 or -1) * 0.9 * self.unloaderTurningRadius, 0
    end
    return { localX = lx, localZ = lz, speed = self:curveSpeed(lx, lz, r.approachSpeed), moveForwards = true,
             allowedToDrive = true }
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
            -- drivable ground is a free side, harvested or not: on the first round the strip outside the field
            -- (the user, 2026-12-07: there the unloader belongs beside the chopper, not behind it)
            if not (self.isDrivable or self.isAllowed)(x, z) then
                return false
            end
        end
    end
    return true
end

--- can the pipe reach the unloader (beside the chopper on either side, or behind it in its lane)?
function HarvestTeam:inPipeReach(harvesterPose, unloaderPose)
    -- with a trailer the pipe fills the trailer: where it is (else rigOffset m behind the tractor)
    local p = unloaderPose.trailer
    if p == nil and self.rigOffset > 0 then
        local fx, fz = unloaderPose.dirX or 0, unloaderPose.dirZ or 1
        p = { x = unloaderPose.x - fx * self.rigOffset, z = unloaderPose.z - fz * self.rigOffset }
    end
    p = p or unloaderPose
    local dx, dz = p.x - harvesterPose.x, p.z - harvesterPose.z
    local along = dx * harvesterPose.dirX + dz * harvesterPose.dirZ
    local lateral = math.abs(dx * harvesterPose.dirZ - dz * harvesterPose.dirX)
    local a, l = self.pipeBesideAlong, self.pipeBesideLateral
    if along >= a[1] and along <= a[2] and lateral >= l[1] and lateral <= l[2] then
        return true
    end
    -- behind it the pipe reaches over the tractor to its trailer (pipeBehindAlong is for the tractor)
    a = self.pipeBehindAlong
    local shift = p ~= unloaderPose and self.rigOffset or 0
    return along >= a[1] - shift and along <= a[2] - shift and lateral <= self.pipeBehindLateral
end

--- does the unloader need the chopper to move on to get to its place? Close behind it (needsRoomBehind m back,
--- needsRoomLateral m to the side)
function HarvestTeam:needsRoom(harvesterPose, unloaderPose)
    if self:tooCloseBehind(harvesterPose, unloaderPose) then
        return true
    end
    local dx, dz = unloaderPose.x - harvesterPose.x, unloaderPose.z - harvesterPose.z
    local along = dx * harvesterPose.dirX + dz * harvesterPose.dirZ
    return along < 0 and along > -self.needsRoomBehind
            and self:lateralOffset(harvesterPose, unloaderPose) <= self.needsRoomLateral
end

--- is the unloader right behind the chopper (not yet beside it), closer than the pipe reaches behind?
function HarvestTeam:tooCloseBehind(harvesterPose, unloaderPose)
    local dx, dz = unloaderPose.x - harvesterPose.x, unloaderPose.z - harvesterPose.z
    local along = dx * harvesterPose.dirX + dz * harvesterPose.dirZ
    return along < 0 and along > self.pipeBehindAlong[2]
            and self:lateralOffset(harvesterPose, unloaderPose) < self.pipeBesideLateral[1]
end

--- how far the unloader is to the side of the chopper's heading line (m, always positive)
function HarvestTeam:lateralOffset(harvesterPose, unloaderPose)
    local dx, dz = unloaderPose.x - harvesterPose.x, unloaderPose.z - harvesterPose.z
    return math.abs(dx * harvesterPose.dirZ - dz * harvesterPose.dirX)
end

--- was the unloader within reach of the pipe at the last update? (false without an unloader)
function HarvestTeam:unloaderAtPipe()
    return self.atPipe or false
end

--- the unloader at the pipe changes (several unloaders take turns): the old one's manoeuvres are dropped,
--- the new one plans its own turns and corners
--- an entry for the event log (onEvent, set by the caller): every change of the unloader's mode with its reason
function HarvestTeam:event(e)
    if self.onEvent then
        self.onEvent(e)
    end
end

function HarvestTeam:setUnloader(id)
    if id == self.unloaderKey then
        return
    end
    self.unloaderKey = id
    self.ownTurn, self.ownTurnPath, self.corner = nil, nil, nil
    self.plannedTurns, self.plannedCorners = {}, {}
end

function HarvestTeam:unloaderId()
    return self.unloaderKey
end

--- limit from the dispatcher (FieldLogistics): the active unloader is nearly full
---@param speedFactor number 0..1 of the chopper's own speed
---@param mustWait boolean nobody can take the crop: stop
function HarvestTeam:setUnloadLimit(speedFactor, mustWait)
    self.unloadFactor, self.unloadHold = speedFactor or 1, mustWait or false
end

--- where the next unloader waits: on the chopper's track, standbyDistance back, and at least minUnloaderGap
--- (along the track) behind the active unloader. While the track is not that long yet (just started, or anew after
--- a corner turn): straight back behind it, up to the trail's maxExtension and only over isDrivable ground; else nil.
---@param activePose table|nil the active unloader {x, z}
---@param back number|nil m back on the track instead of standbyDistance (still behind the active one)
---@return table|nil {x, z, yaw, back (m along the track)}
function HarvestTeam:standbyTarget(activePose, back)
    back = back or self.standbyDistance
    if activePose then
        local activeBack = self.track:distanceBack(activePose.x, activePose.z, math.huge)
        if activeBack then
            back = math.max(back, activeBack + self.minUnloaderGap)
        end
    end
    local length = self.track:length()
    if length < back then
        -- a short track (just started, or anew after a corner turn): straight back behind its oldest point, as
        -- far as the track counts as extended (HarvesterTrail.maxExtension) and only over drivable ground
        local extra = back - length
        if self.isDrivable == nil or extra > self.track.maxExtension then
            return nil
        end
        local ox, oz, dx, dz
        if length >= 0.5 then
            ox, oz, dx, dz = self.track:pointBack(length)
        elseif self.harvesterPose and self.harvesterPose.dirX then
            -- no track yet (it stands right after its turn): straight behind the chopper as it stands
            local p = self.harvesterPose
            ox, oz, dx, dz = p.x, p.z, p.dirX, p.dirZ
        else
            return nil
        end
        for s = 0, extra, 1 do
            for _, side in ipairs({ -self.unloaderHalfWidth, 0, self.unloaderHalfWidth }) do
                if not self.isDrivable(ox - dx * s + dz * side, oz - dz * s - dx * side) then
                    return nil
                end
            end
        end
        return { x = ox - dx * extra, z = oz - dz * extra, yaw = math.atan2(dx, dz), back = back }
    end
    local x, z, dx, dz = self.track:pointBack(back)
    return { x = x, z = z, yaw = math.atan2(dx, dz), back = back }
end

--- the next unloader drives along the chopper's track to its place (standbyTarget) and keeps it.
--- nil if it is not on the track (it needs a planned way there first).
---@param unloaderPose table the next unloader {x, z, dirX, dirZ, speed}
---@param activePose table|nil the active unloader {x, z}
---@param keepBack number|nil m back on the track to keep instead of standbyDistance (the one for the pipe: close behind)
---@return table|nil command
function HarvestTeam:standbyCommand(unloaderPose, activePose, keepBack)
    -- only the last stretch of its track: elsewhere on it (e.g. the round before) it is not behind the chopper
    local back, off = self.track:distanceBack(unloaderPose.x, unloaderPose.z, self.standbyMaxBack)
    if back == nil or off > self.standbyTrackTolerance then
        return nil
    end
    local target = self:standbyTarget(activePose, keepBack)
    if target == nil then
        return STOP                         -- on the track, but the chopper has not driven far enough yet
    end
    local state = self.state or {}
    if state.isReversing or (state.isTurning and state.nextTurn and state.nextTurn.reverses) then
        return STOP                         -- the chopper backs up in its corner turn: wait
    end
    local err = back - target.back          -- positive: behind its place
    local closing = math.min(self.standbyCatchUpGain * math.abs(err), math.sqrt(2 * self.standbyDeceleration * math.abs(err)))
    local speed = math.abs(state.speed or 0) + (err >= 0 and closing or -closing)
    speed = math.max(0, math.min(self.standbyMaxSpeed, speed))
    -- steer along the track ahead of it (its place only limits the speed: aiming no further than its place
    -- would leave nothing to steer by once it is there)
    local ax, az = self.track:pursuitPoint(unloaderPose.x, unloaderPose.z, ChopperEscort.DEFAULTS.trailLookahead, 0, math.huge)
    local lx, lz = toLocal(unloaderPose, ax, az)
    if lz <= 0 then
        lx, lz = 0, 1
    end
    return { localX = lx, localZ = lz, speed = self:curveSpeed(lx, lz, speed), moveForwards = true, allowedToDrive = true }
end

--- the closest point of the chopper's planned course driven so far (standbyMaxBack back), facing the unloader's way
local function closestDriven(team, pose)
    local drv = team.driver
    local path, s0 = drv:getPath(), drv:getProgress()
    if path == nil or s0 == nil then
        return nil
    end
    local fromS = math.max(0, s0 - team.standbyMaxBack)
    local _, _, fromIndex = DrivePath.pointAt(path, fromS)
    local c = DrivePath.findClosest(path, pose.x, pose.z, pose.dirX, pose.dirZ, fromIndex, s0 - fromS + 1)
    if c.s > s0 + 1 then
        return nil
    end
    return c, path, s0
end

--- like standbyCommand, but along the chopper's planned course instead of its remembered track (which forgets
--- everything before a corner turn; ApproachStrategies courseEntry and intercept): nil if it is not on the course
function HarvestTeam:courseCommand(unloaderPose, activePose, keepBack)
    local c, path, s0 = closestDriven(self, unloaderPose)
    if c == nil or c.distance > self.standbyTrackTolerance then
        return nil
    end
    local target = self:standbyTarget(activePose, keepBack)
    if target == nil then
        return STOP
    end
    local state = self.state or {}
    if state.isReversing or (state.isTurning and state.nextTurn and state.nextTurn.reverses) then
        return STOP                         -- the chopper backs up in its corner turn: wait
    end
    local err = (s0 - c.s) - target.back    -- positive: behind its place
    local closing = math.min(self.standbyCatchUpGain * math.abs(err), math.sqrt(2 * self.standbyDeceleration * math.abs(err)))
    local speed = math.abs(state.speed or 0) + (err >= 0 and closing or -closing)
    speed = math.max(0, math.min(self.standbyMaxSpeed, speed))
    local ax, az = DrivePath.pointAt(path, math.min(c.s + ChopperEscort.DEFAULTS.trailLookahead, s0), c.index)
    local lx, lz = toLocal(unloaderPose, ax, az)
    if lz <= 0 then
        lx, lz = 0, 1
    end
    return { localX = lx, localZ = lz, speed = self:curveSpeed(lx, lz, speed), moveForwards = true, allowedToDrive = true }
end

--- does the unloader face the way the chopper drove at the closest point of its course driven so far?
function HarvestTeam:facesAlongCourse(pose, cos)
    local c, path = closestDriven(self, pose)
    if c == nil then
        return false
    end
    local a, b = path.points[c.index], path.points[c.index + 1] or path.points[c.index]
    local dx, dz = b.x - a.x, b.z - a.z
    local l = math.sqrt(dx * dx + dz * dz)
    if l < 1e-9 then
        return false
    end
    return (dx * (pose.dirX or 0) + dz * (pose.dirZ or 1)) / l >= (cos or 0.7)
end

--- limit from outside the team (FieldCoordinator: the order of the choppers on the headland rings)
---@param maxSpeed number|nil m/s, nil = no limit
---@param hold boolean the chopper must stand still
function HarvestTeam:setHarvesterLimit(maxSpeed, hold)
    self.limitSpeed, self.limitHold = maxSpeed, hold or false
end

--- sides the unloader must not use because another team's chopper drives there (FieldCoordinator)
---@param whyLeft string|nil why the left side is blocked (default: another chopper there), for the event log
function HarvestTeam:setBlockedSides(left, right, whyLeft, whyRight)
    self.blockLeft, self.blockRight = left or false, right or false
    self.whyBlockLeft, self.whyBlockRight = whyLeft, whyRight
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

--- where the chopper is (its pose as of the last update, nil before)
function HarvestTeam:chopperPose()
    return self.harvesterPose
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
