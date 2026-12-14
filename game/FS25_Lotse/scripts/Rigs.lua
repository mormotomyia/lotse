--[[
FS25_Lotse - Rigs
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The player's vehicles as order.Desk takes them: what each can do (the facts for order.Kinds), why it cannot be driven
(VehicleReader), where it is. Nothing is decided here. drive-lab/tests/test_game_windows.lua.

  Rigs.all(farmId) -> { rig ... }          the vehicles of this farm that drive themselves; not trains, not horses
  Rigs.vehicle(id) -> the game's vehicle   id: its uniqueId, the same after the game has been saved and loaded
  Rigs.enter(id)                           takes the player into it, as the game and AutoDrive do
  Rigs.facts(vehicle) -> facts, names      names: what those things are called that carry the crop
]]

local Rigs = {}
Lotse.Rigs = Rigs

--- how much of this crop it carries and gives off again: what is in the tank of a tractor or a seeder does not count
local function carried(object)
    local out = { chaff = false, grain = false, capacity = 0 }
    if object.spec_fillUnit == nil then return out end
    for i in ipairs(object.spec_fillUnit.fillUnits) do
        local chaff = object:getFillUnitSupportsFillType(i, FillType.CHAFF)
        local grain = object:getFillUnitSupportsFillType(i, FillType.WHEAT)
        if chaff or grain then
            out.chaff, out.grain = out.chaff or chaff, out.grain or grain
            out.capacity = out.capacity + object:getFillUnitCapacity(i)
        end
    end
    return out
end

function Rigs.facts(vehicle)
    local facts, names = { wagons = {} }, {}
    for _, object in ipairs(vehicle.rootVehicle.childVehicles) do
        local combine = object.spec_combine
        if combine ~= nil then
            -- (what it cuts goes through it at once, or it has a tank; no grain in it: it harvests something else)
            local takes = carried(object)
            if combine.isBufferCombine and takes.chaff then
                facts.harvests, facts.capacity = "chop", 0
            elseif not combine.isBufferCombine and takes.grain then
                facts.harvests, facts.capacity = "thresh", object:getFillUnitCapacity(combine.fillUnitIndex)
            end
        elseif object.spec_trailer ~= nil or object.spec_pipe ~= nil then
            local wagon = carried(object)
            wagon.pipe = object.spec_pipe ~= nil
            facts.wagons[#facts.wagons + 1] = wagon
            if object ~= vehicle and (wagon.chaff or wagon.grain) then names[#names + 1] = object:getName() end
        end
    end
    return facts, names
end

--- its name in AutoDrive, if that is there
local function knownAs(vehicle)
    local state = vehicle.ad ~= nil and vehicle.ad.stateModule or nil
    return state ~= nil and state.getName ~= nil and state:getName() or nil
end

local function read(vehicle)
    local Kinds, Troubles = Lotse.require("order.Kinds"), Lotse.require("order.Troubles")
    local facts, names = Rigs.facts(vehicle)
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    local plain = vehicle:getName()
    local rig = { id = vehicle:getUniqueId(), plain = plain, known = knownAs(vehicle), x = x, z = z,
                  machine = table.concat({ plain, unpack(names) }, " + ") }
    local kind = Kinds.of(facts)
    if kind ~= nil then
        rig.kind, rig.capacity = kind.kind, kind.capacity
        -- (a vehicle of some mod the reader does not expect must not break the window)
        local ok, reader, why = pcall(Lotse.VehicleReader.new, vehicle)
        if not ok then why = reader end
        if not ok or reader == nil then rig.trouble = Troubles.of(why) end
    end
    return rig
end

function Rigs.all(farmId)
    local out = {}
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if vehicle.spec_motorized ~= nil and vehicle.spec_drivable ~= nil and vehicle.spec_enterable ~= nil
                and vehicle.spec_locomotive == nil and vehicle:getOwnerFarmId() == farmId
                and vehicle:getUniqueId() ~= nil then
            out[#out + 1] = read(vehicle)
        end
    end
    return out
end

function Rigs.vehicle(id) return g_currentMission.vehicleSystem:getVehicleByUniqueId(id) end

function Rigs.enter(id)
    local vehicle = Rigs.vehicle(id)
    if vehicle ~= nil and g_localPlayer ~= nil then g_localPlayer:requestToEnterVehicle(vehicle) end
end
