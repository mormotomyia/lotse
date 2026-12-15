--[[
FS25_Lotse - CrewJob
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A job of the game's helpers for one rig of a crew (CrewTask): hired and paid like any other, the vehicle cannot be driven
by the player meanwhile; dismissed by him, the rig is paused in its order (Crew). Only started by the mod (Lotse.crews), it
is not offered in the game's menu.
]]

LotseCrewJob = {}
local LotseCrewJob_mt = Class(LotseCrewJob, AIJob)

LotseCrewJob.NAME = "LOTSE_CREW"
LotseCrewJob.START_ERROR_LIMIT_REACHED = 1
LotseCrewJob.START_ERROR_VEHICLE_DELETED = 2
LotseCrewJob.START_ERROR_NO_PERMISSION = 3
LotseCrewJob.START_ERROR_VEHICLE_IN_USE = 4
LotseCrewJob.START_ERROR_NO_RIG = 5
LotseCrewJob.WHY = {
    [LotseCrewJob.START_ERROR_LIMIT_REACHED] = "as many helpers as the game allows are at work",
    [LotseCrewJob.START_ERROR_VEHICLE_DELETED] = "the vehicle is gone",
    [LotseCrewJob.START_ERROR_NO_PERMISSION] = "no permission to hire helpers",
    [LotseCrewJob.START_ERROR_VEHICLE_IN_USE] = "somebody else uses the vehicle",
}

function LotseCrewJob.new(isServer, customMt)
    local self = AIJob.new(isServer, customMt or LotseCrewJob_mt)
    self.crewTask = LotseCrewTask.new(isServer, self)
    self:addTask(self.crewTask)
    self.vehicleParameter = AIParameterVehicle.new()
    self:addNamedParameter("vehicle", self.vehicleParameter)
    return self
end

function LotseCrewJob:setRig(vehicle, rig)
    self.vehicleParameter:setVehicle(vehicle)
    self.crewTask:setRig(vehicle, rig)
    self.rig = rig
end

function LotseCrewJob:applyCurrentState(vehicle, mission, farmId, isDirectStart)
    LotseCrewJob:superClass().applyCurrentState(self, vehicle, mission, farmId, isDirectStart)
    self.vehicleParameter:setVehicle(vehicle)
end

function LotseCrewJob:getIsAvailableForVehicle()
    return false
end

function LotseCrewJob:validate()
    return self.rig ~= nil, nil
end

function LotseCrewJob:canStartWork()
    if self.rig == nil then return false, AIMessageErrorUnknown.new() end
    return true, nil
end

function LotseCrewJob:getIsStartable(connection)
    if self.rig == nil then return false, LotseCrewJob.START_ERROR_NO_RIG end
    if g_currentMission.aiSystem:getAILimitedReached() then return false, LotseCrewJob.START_ERROR_LIMIT_REACHED end
    local vehicle = self.vehicleParameter:getVehicle()
    if vehicle == nil then return false, LotseCrewJob.START_ERROR_VEHICLE_DELETED end
    if not g_currentMission:getHasPlayerPermission("hireAssistant", connection, vehicle:getOwnerFarmId()) then
        return false, LotseCrewJob.START_ERROR_NO_PERMISSION
    end
    if vehicle:getIsInUse(connection) then return false, LotseCrewJob.START_ERROR_VEHICLE_IN_USE end
    return true, AIJob.START_SUCCESS
end

function LotseCrewJob:start(farmId)
    LotseCrewJob:superClass().start(self, farmId)
    local vehicle = self.vehicleParameter:getVehicle()
    if vehicle ~= nil then vehicle:aiJobStarted(self, self.helperIndex, farmId) end
end

function LotseCrewJob:stop(aiMessage)
    local vehicle = self.vehicleParameter:getVehicle()
    if vehicle ~= nil then vehicle:aiJobFinished() end
    LotseCrewJob:superClass().stop(self, aiMessage)
    if self.rig ~= nil and Lotse.crewGame ~= nil then Lotse.crewGame.dismissed(self.rig) end
end
