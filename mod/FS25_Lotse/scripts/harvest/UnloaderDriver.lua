--[[
FS25_Lotse - UnloaderDriver
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What one unloader of the pool does, following the role FieldLogistics gives it. Pure logic, no engine calls:
tests/test_unloader_driver.lua describes the behaviour.

States:
  waiting     stands at its waiting spot beside the field
  toWaiting   drives to its waiting spot (field, or road and field)
  approaching drives to its chopper: to its place behind it on the chopper's track (HarvestTeam.standbyTarget)
  following   on the chopper's track, keeps its place behind it (HarvestTeam.standbyCommand): the next unloader
  escort      at the pipe: the command comes from HarvestTeam (ChopperEscort, own turns, corners)
  toSilo      full (or its chopper finished): drives to the silo, across the field to the road and on the road
  unloading   stands in the silo bay until it is empty
  empty       just unloaded, waits for its next role

Roles (FieldLogistics): idle -> waiting spot; approaching/standby -> its place behind the chopper; active -> at the
pipe once it is on the chopper's track (until then the chopper waits for it); leaving -> silo.
The ways come from a navigator (UnloaderNavigator in the game and the simulation):
  nav:tripToSilo(fromPose) -> legs, nav:tripTo(fromPose, goalPose) -> legs, nav:eta(fromPose, goalPose) -> s
A leg has update(pose, traffic) -> command and isFinished(). nil: no way now, it tries again after replanDelay.
On the field it stops for a vehicle right ahead of it (traffic); on the road the RoadDriver keeps the gap.
]]

UnloaderDriver = {}
UnloaderDriver.__index = UnloaderDriver

UnloaderDriver.DEFAULTS = {
    emptyFill = 0.05,           -- at or below this it counts as empty (as FieldLogistics)
    replanDelay = 2.0,          -- s before trying again when there was no way
    replanSteps = 40,           -- updates (at 20 Hz: 2 s)
    yieldDistance = 12,         -- m, on the field it stops for a vehicle this close ahead of it
    yieldHalfWidth = 3.5,       -- m, ... that is this close to its driving line
    pipeApproachBacks = { 12, 20, 30, 45 },     -- m back on the chopper's track the unloader for the pipe drives to
    standbyApproachBacks = { 20, 30, 45, 60 },  -- ... and the next one (at least minUnloaderGap behind the active)
}

local STOP = { localX = 0, localZ = 1, speed = 0, allowedToDrive = false, moveForwards = true }

function UnloaderDriver.new(id, params)
    local self = setmetatable({}, UnloaderDriver)
    self.id = id
    for k, v in pairs(UnloaderDriver.DEFAULTS) do
        self[k] = (params and params[k] ~= nil) and params[k] or v
    end
    self.state = "waiting"
    self.legs, self.leg = nil, nil
    self.retry = 0
    self.atWaitingSpot = false
    return self
end

function UnloaderDriver:getState()
    return self.state
end

--- empty and not on a job: FieldLogistics may give it to a chopper
function UnloaderDriver:isAvailable()
    return self.fill ~= nil and self.fill <= self.emptyFill
            and (self.state == "waiting" or self.state == "toWaiting" or self.state == "empty")
end

--- at its chopper's pipe (the chopper harvests with it)
function UnloaderDriver:isAtChopper()
    return self.state == "escort"
end

--- in its place behind `team`'s chopper (FieldLogistics: inPosition of the next unloader)
function UnloaderDriver:isInPositionFor(team)
    if self.state == "escort" then
        return true
    end
    return self.state == "following" and self.inPlace == true
end

--- the waiting spot it drives to or stands at, nil if none
function UnloaderDriver:waitingSpot()
    return self.spot
end

function UnloaderDriver:startTrip(legs, state)
    self.legs, self.legIndex = legs, 1
    self.state = state
    if legs == nil then
        self.retry = self.replanSteps
    end
end

--- drives the current trip; returns the command and whether the trip is done
function UnloaderDriver:driveTrip(pose, traffic)
    local legs = self.legs
    while legs and legs[self.legIndex] and legs[self.legIndex]:isFinished() do
        self.legIndex = self.legIndex + 1
    end
    if legs == nil or legs[self.legIndex] == nil then
        return STOP, legs ~= nil
    end
    local leg = legs[self.legIndex]
    local cmd = leg:update(pose, traffic)
    if leg.kind ~= "road" then
        cmd = self:yieldOnField(cmd, pose, traffic)
    end
    return cmd, false
end

--- on the field: stop for a vehicle right ahead in the driving direction
function UnloaderDriver:yieldOnField(cmd, pose, traffic)
    if cmd.speed <= 0 or traffic == nil then
        return cmd
    end
    local sign = cmd.moveForwards == false and -1 or 1
    local fx, fz = (pose.dirX or 0) * sign, (pose.dirZ or 1) * sign
    for _, o in ipairs(traffic) do
        local dx, dz = o.x - pose.x, o.z - pose.z
        local ahead = dx * fx + dz * fz
        local side = math.abs(dx * fz - dz * fx)
        if ahead > 0 and ahead < self.yieldDistance and side < self.yieldHalfWidth then
            local c = {}
            for k, v in pairs(cmd) do c[k] = v end
            c.speed = 0
            return c
        end
    end
    return cmd
end

--- the way to a place on the chopper's track: the first of these places a way is found to. The one for the
--- pipe comes close behind the chopper (escort brings it to the pipe), the next one waits further back.
function UnloaderDriver:tripToTrack(nav, pose, team, activePose, forThePipe)
    local backs = forThePipe and self.pipeApproachBacks or self.standbyApproachBacks
    local found = false
    for _, back in ipairs(backs) do
        local t = team and team:standbyTarget(activePose, back)
        if t then
            found = true
            local legs = nav:tripTo(pose, { x = t.x, z = t.z, yaw = t.yaw })
            if legs then
                return legs
            end
        end
    end
    return nil, found
end

---@param c table pose, fill, role, team (HarvestTeam of its chopper), activePose (its chopper's active unloader),
---       escortCommand (HarvestTeam's command for the unloader at the pipe), nav, traffic ({x, z, ...} of the other
---       vehicles), waitingSpot() -> {x, z, yaw}
---@return table command
function UnloaderDriver:update(c)
    self.fill = c.fill
    local pose, role, nav = c.pose, c.role, c.nav
    if self.retry > 0 then
        self.retry = self.retry - 1
    end

    -- full, or its chopper is done: to the silo, unload there
    if role == "leaving" then
        if self.state == "unloading" then
            if self.fill <= self.emptyFill then
                self.state = "empty"
                return STOP
            end
            return STOP
        end
        if self.state == "empty" then
            return STOP
        end
        if self.state ~= "toSilo" or (self.legs == nil and self.retry == 0) then
            self.spot = nil
            self:startTrip(nav:tripToSilo(pose), "toSilo")
        end
        local cmd, done = self:driveTrip(pose, c.traffic)
        if done then
            self.state = "unloading"
            return STOP
        end
        return cmd
    end
    if self.state == "unloading" then
        if self.fill > self.emptyFill then
            return STOP
        end
        self.state = "empty"
    end

    if role == "active" or role == "approaching" or role == "standby" then
        self.spot = nil
        local team = c.team
        if role == "active" and (self.state == "following" or self.state == "escort") then
            self.state = "escort"
            return c.escortCommand or STOP
        end
        do
            -- on the chopper's track: keep the place behind it
            -- on the track (for the next one: and the track is long enough for its place)
            local cmd = team and (role == "active" or team:standbyTarget(c.activePose))
                    and team:standbyCommand(pose, c.activePose)
            if cmd then
                if role == "active" then
                    self.state = "escort"
                    return c.escortCommand or STOP
                end
                self.state = "following"
                local t = team:standbyTarget(c.activePose)
                local back = t and team:trail():distanceBack(pose.x, pose.z, math.huge)
                self.inPlace = back ~= nil and math.abs(back - t.back) <= 8
                return cmd
            end
        end
        if self.state ~= "approaching" or (self.legs == nil and self.retry == 0) then
            self:startTrip(self:tripToTrack(nav, pose, team, c.activePose, role == "active"), "approaching")
        end
        self.inPlace = false
        local cmd, done = self:driveTrip(pose, c.traffic)
        if done then
            self.legs = nil              -- arrived but not on the track (it moved on): plan again
        end
        return cmd
    end

    -- idle: wait beside the field
    if self.state == "waiting" and self.spot then
        return STOP
    end
    if self.state ~= "toWaiting" or (self.legs == nil and self.retry == 0) then
        local spot = c.waitingSpot and c.waitingSpot(self)
        if spot == nil then
            self.state = "waiting"
            return STOP
        end
        self.spot = spot
        self:startTrip(nav:tripTo(pose, spot), "toWaiting")
    end
    local cmd, done = self:driveTrip(pose, c.traffic)
    if done then
        self.state = "waiting"
        return STOP
    end
    return cmd
end

--- estimated time to reach `goal` (for FieldLogistics), from where it is or will be
function UnloaderDriver:eta(nav, pose, goal)
    return nav:eta(pose, goal)
end
