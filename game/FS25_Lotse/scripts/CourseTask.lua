--[[
FS25_Lotse - CourseTask
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What a helper of the game does for this mod: drive along a course. First the vehicle and its tools are made ready for
driving (folded, lifted), as before the game's own drives (AITaskDriveTo); then drive.Driver drives. The game updates
it every frame, on the server only. drive-lab/tests/test_game_code.lua.

It does not look at anything around it: no traffic, no obstacles. If it does not get on for BLOCKED seconds the job
ends with the game's message for that.
]]

LotseCourseTask = {}
local LotseCourseTask_mt = Class(LotseCourseTask, AITask)

LotseCourseTask.READY = 20          -- s it may take to get ready
LotseCourseTask.BLOCKED = 10        -- s without getting on though it wants to
LotseCourseTask.MOVES = 0.1         -- m/s: slower than this it does not get on

function LotseCourseTask.new(isServer, job, customMt)
    return AITask.new(isServer, job, customMt or LotseCourseTask_mt)
end

--- course: a drive.Course; options: what drive.Driver takes (speed (m/s), ...)
function LotseCourseTask:setCourse(vehicle, course, options)
    self.vehicle, self.course, self.options = vehicle, course, options
end

function LotseCourseTask:start()
    LotseCourseTask:superClass().start(self)
    self.driver, self.reader, self.waited, self.stood = nil, nil, 0, 0
    if self.isServer then self.vehicle:prepareForAIDriving() end
end

function LotseCourseTask:giveUp(message)
    g_currentMission.aiSystem:stopJob(self.job, message)
end

--- is it ready to drive; it then is read anew (a folded tool is another size)
function LotseCourseTask:getReady(dt)
    local ready, who = self.vehicle:getIsAIReadyToDrive()
    if ready then
        local reader, why = Lotse.VehicleReader.new(self.vehicle)
        if reader == nil then
            Logging.warning("FS25_Lotse: cannot drive %s: %s", self.vehicle:getName(), why)
            self:giveUp(AIMessageErrorUnknown.new())
            return
        end
        self.reader = reader
        self.driver = Lotse.require("drive.Driver").new(reader.model, self.course, self.options)
    elseif not self.vehicle:getIsAIPreparingToDrive() then
        self.waited = self.waited + dt / 1000
        if self.waited > LotseCourseTask.READY then
            self:giveUp(AIMessageErrorCouldNotPrepare.new(who or self.vehicle))
        end
    end
end

function LotseCourseTask:update(dt)
    if not self.isServer or not self.isRunning then return end
    if self.driver == nil then
        self:getReady(dt)
        return
    end
    if not self.reader:isSame() then
        self:giveUp(AIMessageErrorUnknown.new())
        return
    end
    local state = self.reader:update()
    local command = self.driver:update(dt / 1000, state)
    if self.driver:isFinished() then
        self.isFinished = true
        return
    end
    Lotse.Controls.apply(self.reader, dt, command)

    if math.abs(command.speed) > LotseCourseTask.MOVES and math.abs(state.pose.speed) < LotseCourseTask.MOVES then
        self.stood = self.stood + dt / 1000
        if self.stood > LotseCourseTask.BLOCKED then self:giveUp(AIMessageErrorBlockedByObject.new()) end
    else
        self.stood = 0
    end
end

function LotseCourseTask:stop(wasJobStopped)
    LotseCourseTask:superClass().stop(self, wasJobStopped)
    if self.isServer then
        Lotse.Controls.release(self.vehicle)
        self.driver, self.reader = nil, nil
    end
end
