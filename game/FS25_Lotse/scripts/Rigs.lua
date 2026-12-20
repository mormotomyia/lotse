--[[
FS25_Lotse - Rigs
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The player's vehicles as order.Desk takes them: what each can do (the facts for order.Kinds), why it cannot be driven
(VehicleReader), where it is. Nothing is decided here. drive-lab/tests/test_game_windows.lua.

  Rigs.all(farmId) -> { rig ... }          the vehicles of this farm that drive themselves; not trains, not horses
  Rigs.vehicle(id) -> the game's vehicle   id: its uniqueId, the same after the game has been saved and loaded
  Rigs.enter(id)                           takes the player into it, as the game and AutoDrive do
  Rigs.asker(vehicle) -> connection or nil   who asks the game to let a helper drive it (a job's getIsStartable): the player
                                           at this computer, if he sits in it. Otherwise the game takes him for somebody else
  Rigs.facts(vehicle) -> facts, names      names: what those things are called that carry the crop, mow or rake
  Rigs.perLiter() -> { [fill type] = t }   how heavy a litre of each fill type is (order.Loads)
]]

local Rigs = {}
Lotse.Rigs = Rigs

--- the name of a fill type, nil for none
local function fillName(index)
    if index == nil or index == FillType.UNKNOWN then return nil end
    return g_fillTypeManager:getFillTypeNameByIndex(index)
end

--- what is in this fill unit now, and what was in it last (order.Loads): into out
local function filling(object, i, out)
    local level = object:getFillUnitFillLevel(i) or 0
    out.filled = out.filled + level
    if level > 0 then out.fill = out.fill or fillName(object:getFillUnitFillType(i)) end
    out.lastFill = out.lastFill or fillName(object:getFillUnitLastValidFillType(i))
end

--- how much of this crop it carries and gives off again: what is in the tank of a tractor or a seeder does not count
local function carried(object)
    local out = { chaff = false, grain = false, capacity = 0, filled = 0 }
    if object.spec_fillUnit == nil then return out end
    for i in ipairs(object.spec_fillUnit.fillUnits) do
        local chaff = object:getFillUnitSupportsFillType(i, FillType.CHAFF)
        local grain = object:getFillUnitSupportsFillType(i, FillType.WHEAT)
        if chaff or grain then
            out.chaff, out.grain = out.chaff or chaff, out.grain or grain
            out.capacity = out.capacity + object:getFillUnitCapacity(i)
            filling(object, i, out)
        end
    end
    return out
end

function Rigs.facts(vehicle)
    local facts, names = { wagons = {}, emptyMass = 0 }, {}
    for _, object in ipairs(vehicle.rootVehicle.childVehicles) do
        facts.emptyMass = facts.emptyMass + object:getDefaultMass()
        local combine = object.spec_combine
        if combine ~= nil then
            -- (what it cuts goes through it at once, or it has a tank; no grain in it: it harvests something else)
            local takes = carried(object)
            if combine.isBufferCombine and takes.chaff then
                facts.harvests, facts.capacity = "chop", 0
            elseif not combine.isBufferCombine and takes.grain then
                facts.harvests, facts.capacity = "thresh", object:getFillUnitCapacity(combine.fillUnitIndex)
                facts.tank = { filled = 0 }
                filling(object, combine.fillUnitIndex, facts.tank)
            end
        elseif object.spec_trailer ~= nil or object.spec_pipe ~= nil then
            local wagon = carried(object)
            wagon.pipe = object.spec_pipe ~= nil
            facts.wagons[#facts.wagons + 1] = wagon
            if object ~= vehicle and (wagon.chaff or wagon.grain) then names[#names + 1] = object:getName() end
        end
        -- (a mower or a rake hung on it, or it is one: a self-propelled mower; features/mowing.feature)
        if object.spec_mower ~= nil or object.spec_windrower ~= nil then
            facts.mows = facts.mows or object.spec_mower ~= nil
            facts.rakes = facts.rakes or object.spec_windrower ~= nil
            if object ~= vehicle then names[#names + 1] = object:getName() end
        end
    end
    return facts, names
end

--- what is in the rig (order.Loads): of the harvester's tank, else of its wagons of the kind it is
local function contents(facts)
    if facts.tank then return facts.tank end
    local out = { filled = 0 }
    for _, w in ipairs(facts.wagons) do
        if w.chaff or w.grain then
            out.filled = out.filled + w.filled
            out.fill, out.lastFill = out.fill or w.fill, out.lastFill or w.lastFill
        end
    end
    return out
end

--- the motor's peak power (kW), as the game works it out from its torque curve; nil: a motor the game does not know
local function power(vehicle)
    local motor = vehicle.spec_motorized ~= nil and vehicle.spec_motorized.motor or nil
    local kw = motor ~= nil and motor.peakMotorPower or nil
    return type(kw) == "number" and kw > 0 and kw or nil
end

function Rigs.perLiter()
    local out = {}
    for _, fill in ipairs(g_fillTypeManager:getFillTypes()) do out[fill.name] = fill.massPerLiter end
    return out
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
        local inside = contents(facts)
        rig.filled, rig.fill, rig.lastFill = inside.filled, inside.fill, inside.lastFill
        rig.emptyMass, rig.kw = facts.emptyMass > 0 and facts.emptyMass or nil, power(vehicle)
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

function Rigs.asker(vehicle)
    if vehicle.getIsEntered ~= nil and vehicle:getIsEntered() then return vehicle:getOwnerConnection() end
    return nil
end

function Rigs.enter(id)
    local vehicle = Rigs.vehicle(id)
    if vehicle ~= nil and g_localPlayer ~= nil then g_localPlayer:requestToEnterVehicle(vehicle) end
end
