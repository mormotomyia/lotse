--[[
FS25_Lotse - Crew
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What only the game can do for the crews (work.Crews, Lotse.crews): find a rig, read it and its machines, hire a helper of the
game for it (LotseCrewJob), and let it go again. Nothing is decided here. drive-lab/tests/test_game_crew.lua.

  Lotse.Crew.new() -> game, as work.Crews.new takes it (rig, field, network, seenFrom, hire, pauses, letGo, read, apply)
  Lotse.Crew.vehicleOf(id) -> the vehicle whose unique id that is, or nil
  Lotse.Crew.machines         Lotse.Machines (the check of the game puts what its scripts cannot run in its place)

A rig: { id, name, vehicle (VehicleReader's model), make, state, reads, speed, command, wants, game = { vehicle, reader,
machine, order, fillType, job } }. Its helper (LotseCrewTask) applies rig.command every frame; read and apply here do the rest:
the machines (Lotse.Machines), and at a bunker silo the tipping (rig.wants.tip: Lotse.BunkerSilos.tip and stop).
]]

local Crew = {}
Lotse.Crew = Crew
Crew.machines = Lotse.Machines

local STAND = { curvature = 0, speed = 0 }
Crew.STAND = STAND

--- (the same as the windows': a rig's id is the vehicle's unique id, Lotse.Rigs)
function Crew.vehicleOf(id) return Lotse.Rigs.vehicle(id) end

function Crew.new()
    local game, rigs = {}, {}

    function game.rig(id, order)
        local vehicle = Crew.vehicleOf(id)
        if vehicle == nil then return nil, "it is not there any more" end
        local reader, why = Lotse.VehicleReader.new(vehicle)
        if reader == nil then return nil, why end
        local fillType = order.fill ~= nil and g_fillTypeManager:getFillTypeIndexByName(order.fill) or nil
        local machine
        if reader.model.kind == "chopper" then
            machine, why = Crew.machines.chopper(vehicle)
        else
            machine, why = Crew.machines.wagon(vehicle, fillType)
        end
        if machine == nil then return nil, why end
        local rig = { id = id, name = vehicle:getName(), vehicle = reader.model, state = reader:update(), reads = {}, speed = machine.speed,
                      make = function(pose) return reader:make(pose) end,
                      game = { vehicle = vehicle, reader = reader, machine = machine, order = order, fillType = fillType } }
        if machine.read ~= nil then machine:read(rig.reads) end
        rigs[id] = rig
        return rig
    end

    function game.field(order, chopper)
        local machine, model = chopper.game.machine, chopper.vehicle
        return Lotse.FieldReader.map(order.field.id, machine.header, { x = model.x, z = model.z }, model.headerWidth)
    end

    function game.network() return Lotse.Network.graph() end

    function game.seenFrom(order, at)
        for _, rig in pairs(rigs) do
            if rig.game.order == order then rig.game.reader:seenFrom(at) end
        end
    end

    function game.hire(rig)
        local vehicle, manager = rig.game.vehicle, g_currentMission.aiJobTypeManager
        if rig.game.job ~= nil then return true end
        if not vehicle:getCanStartAIVehicle() then return false, "the game lets no helper drive it now" end
        local job = manager:createJob(manager:getJobTypeIndexByName(LotseCrewJob.NAME))
        job:setRig(vehicle, rig)
        local startable, state = job:getIsStartable(nil)
        if not startable then return false, LotseCrewJob.WHY[state] or "the game does not start it" end
        rig.game.job = job
        g_currentMission.aiSystem:startJob(job, vehicle:getOwnerFarmId())
        return true
    end

    --- its helper goes; called by us (letting) or because the player has sent it away
    local function dismiss(rig)
        local job = rig.game.job
        if job == nil then return end
        rig.game.job, rig.game.letting = nil, true
        g_currentMission.aiSystem:stopJob(job, AIMessageSuccessFinishedJob.new())
        rig.game.letting = nil
    end

    function game.pauses(rig)
        dismiss(rig)
        rig.game.machine:rest()
    end

    function game.letGo(id)
        local rig = rigs[id]
        if rig == nil then return end
        dismiss(rig)
        rig.game.machine:rest()
        rigs[id] = nil
    end

    function game.read(rig)
        rig.state = rig.game.reader:update()
        rig.game.machine:read(rig.reads)
    end

    function game.apply(rig, dt)
        local machine, wants = rig.game.machine, rig.wants or {}
        if rig.game.reader.model.kind == "chopper" then
            machine:work(wants, rig.game.fillType)
        elseif wants.tip ~= nil then
            -- a bunker silo: it tips to the ground while it drives, as the player's key does (Lotse.BunkerSilos); where the game
            -- does not let it, it says why
            if wants.tip then
                local ok, why = Lotse.BunkerSilos.tip(machine.object)
                if not ok then rig.trouble, rig.game.tipWhy = why, why
                elseif rig.game.tipWhy ~= nil then
                    if rig.trouble == rig.game.tipWhy then rig.trouble = nil end
                    rig.game.tipWhy = nil
                end
            else
                Lotse.BunkerSilos.stop(machine.object)
            end
        else
            machine:work(wants, dt * 1000)
        end
    end

    --- the player has sent its helper away (LotseCrewJob:stop): to the crew it is paused
    function game.dismissed(rig)
        if rig.game.letting or rig.game.job == nil then return end
        rig.game.job = nil
        if Lotse.crews ~= nil then Lotse.crews.pause(rig.game.order, rig.id) end
    end

    return game
end
