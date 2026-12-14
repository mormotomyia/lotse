--[[
FS25_Lotse - CourseJob
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A job of the game's helpers: one vehicle drives one course (CourseTask). To the game it is a helper like any other: it
is hired and paid, the vehicle shows him and cannot be driven by the player meanwhile, he can be dismissed. It is only
started by the mod (Lotse.drive): without a course it is not offered anywhere. The course stays on the server; other
players only see whose vehicle drives.
]]

LotseCourseJob = {}
local LotseCourseJob_mt = Class(LotseCourseJob, AIJob)

LotseCourseJob.NAME = "LOTSE_COURSE"
LotseCourseJob.START_ERROR_LIMIT_REACHED = 1
LotseCourseJob.START_ERROR_VEHICLE_DELETED = 2
LotseCourseJob.START_ERROR_NO_PERMISSION = 3
LotseCourseJob.START_ERROR_VEHICLE_IN_USE = 4
LotseCourseJob.START_ERROR_NO_COURSE = 5

function LotseCourseJob.new(isServer, customMt)
    local self = AIJob.new(isServer, customMt or LotseCourseJob_mt)
    self.courseTask = LotseCourseTask.new(isServer, self)
    self:addTask(self.courseTask)
    self.vehicleParameter = AIParameterVehicle.new()
    self:addNamedParameter("vehicle", self.vehicleParameter)
    return self
end

function LotseCourseJob:setCourse(vehicle, course, options)
    self.vehicleParameter:setVehicle(vehicle)
    self.courseTask:setCourse(vehicle, course, options)
    self.hasCourse = true
end

function LotseCourseJob:applyCurrentState(vehicle, mission, farmId, isDirectStart)
    LotseCourseJob:superClass().applyCurrentState(self, vehicle, mission, farmId, isDirectStart)
    self.vehicleParameter:setVehicle(vehicle)
end

--- (the game's menu asks: a course cannot be given there)
function LotseCourseJob:getIsAvailableForVehicle()
    return false
end

function LotseCourseJob:validate()
    return self.hasCourse == true, nil
end

function LotseCourseJob:canStartWork()
    if not self.hasCourse then return false, AIMessageErrorUnknown.new() end
    return true, nil
end

function LotseCourseJob:getIsStartable(connection)
    if not self.hasCourse then return false, LotseCourseJob.START_ERROR_NO_COURSE end
    if g_currentMission.aiSystem:getAILimitedReached() then return false, LotseCourseJob.START_ERROR_LIMIT_REACHED end
    local vehicle = self.vehicleParameter:getVehicle()
    if vehicle == nil then return false, LotseCourseJob.START_ERROR_VEHICLE_DELETED end
    if not g_currentMission:getHasPlayerPermission("hireAssistant", connection, vehicle:getOwnerFarmId()) then
        return false, LotseCourseJob.START_ERROR_NO_PERMISSION
    end
    if vehicle:getIsInUse(connection) then return false, LotseCourseJob.START_ERROR_VEHICLE_IN_USE end
    return true, AIJob.START_SUCCESS
end

function LotseCourseJob:start(farmId)
    LotseCourseJob:superClass().start(self, farmId)
    local vehicle = self.vehicleParameter:getVehicle()
    if vehicle ~= nil then vehicle:aiJobStarted(self, self.helperIndex, farmId) end
end

function LotseCourseJob:stop(aiMessage)
    local vehicle = self.vehicleParameter:getVehicle()
    if vehicle ~= nil then vehicle:aiJobFinished() end
    LotseCourseJob:superClass().stop(self, aiMessage)
end
