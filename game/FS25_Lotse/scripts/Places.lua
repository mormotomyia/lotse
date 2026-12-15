--[[
FS25_Lotse - Places
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The map's fields, what stands on them, and where a crop can be unloaded, as order.Places takes them. Nothing is decided
here. drive-lab/tests/test_game_windows.lua.

  Places.fields(farmId) -> { field ... }   those the farm may work on: its own ones, those of farms it works for, and
                                           the one of a contract it has taken
  Places.silos(farmId) -> { silo ... }     silos, plants and points of sale the farm may use, and bunker silos that are
                                           open for filling and open at both ends; silo.placeable: the game's object

A bunker silo closed at one end is not used (the user, 2026-12-15; features/bunker_silo_ends.feature): team.SiloEnds
says which, by two rays along the silo's middle that the game casts here (as Courseplay does). The same few lines are in
the branch bunker-silo (scripts/BunkerSilos.lua, with what the driving needs of a bunker silo): the merge makes it one,
Places then asks Lotse.BunkerSilos.
]]

local Places = {}
Lotse.Places = Places

--- a ray of team.SiloEnds as the game casts it: did it hit the bunker silo's own placeable. The game calls back for each
--- hit, nearest first: true goes on to the next one (a vehicle in the silo does not hide its end wall), false stops
local Ray = {}
Ray.__index = Ray

function Ray:onHit(hitObjectId)
    if g_currentMission:getNodeObject(hitObjectId) == self.placeable then
        self.hit = true
        return false
    end
    return true
end

--- hitsItself(ray) of team.SiloEnds for a placeable: raycastAll from the ray's start, its height above the ground there
local function hitsItself(placeable)
    return function(ray)
        local y = getTerrainHeightAtWorldPos(g_terrainNode, ray.x, 0, ray.z) + ray.height
        local probe = setmetatable({ placeable = placeable, hit = false }, Ray)
        raycastAll(ray.x, y, ray.z, ray.dx, 0, ray.dz, ray.length, "onHit", probe)
        return probe.hit
    end
end

local CHOPPING = "FORAGEHARVESTER"          -- what the game calls the list of what a chopper makes of each fruit
local THRESHED = "COMBINE"                  -- and the category of what a combine has in its tank

local function nameOfFill(index)
    return index ~= nil and g_fillTypeManager:getFillTypeNameByIndex(index) or nil
end

--- what there is to harvest at a place, or nil
local function cropAt(state, x, z)
    state:update(x, z)
    local fruit = state.fruitTypeIndex ~= FruitType.UNKNOWN and g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex) or nil
    if fruit == nil then return nil end
    local growth = state.growthState
    local ripe = fruit.minHarvestingGrowthState > 0 and growth >= fruit.minHarvestingGrowthState and growth <= fruit.maxHarvestingGrowthState
    local forage = fruit.minForageGrowthState > 0 and growth >= fruit.minForageGrowthState and growth <= fruit.maxForageGrowthState
    if not ripe and not forage then return nil end
    local chops = g_fruitTypeManager:getConverterDataByName(CHOPPING)
    local chopped = chops ~= nil and chops[fruit.index] or nil
    local threshes = ripe and g_fillTypeManager:getIsFillTypeInCategory(fruit.fillType.index, THRESHED)
    return { name = fruit.name, title = fruit.fillType.title, chopped = chopped ~= nil and nameOfFill(chopped.fillTypeIndex) or nil,
             threshed = threshes and fruit.name or nil }
end

--- what there is to harvest on a field: in its middle, otherwise halfway to its corners (its middle may be cut already)
local function cropOf(state, x, z, points)
    local crop = cropAt(state, x, z)
    local step = math.max(1, math.floor(#points / 8))
    for i = 1, #points, step do
        if crop ~= nil then return crop end
        crop = cropAt(state, (x + points[i].x) / 2, (z + points[i].z) / 2)
    end
    return crop
end

function Places.fields(farmId)
    local out, state = {}, FieldState.new()
    for _, field in pairs(g_fieldManager:getFields()) do
        local x, z = field:getCenterOfFieldWorldPosition()
        if g_farmlandManager:getCanAccessLandAtWorldPosition(farmId, x, z)
                or g_missionManager:getIsMissionWorkAllowed(farmId, x, z, nil, nil) then
            local points = {}
            for i, node in ipairs(field:getPolygonPoints()) do
                local px, _, pz = getWorldTranslation(node)
                points[i] = { x = px, z = pz }
            end
            out[#out + 1] = { id = field:getId(), name = tostring(field:getId()), x = x, z = z, points = points,
                              crop = cropOf(state, x, z, points) }
        end
    end
    return out
end

--- the place and the name of what stands on the map; several things of one placeable: its id with a number
local function silo(placeable, number, takes)
    local x, _, z = getWorldTranslation(placeable.rootNode)
    local id = placeable:getUniqueId()
    return { id = number > 1 and id .. "#" .. number or id, name = placeable:getName(), x = x, z = z, placeable = placeable,
             takes = function(fill) return takes(g_fillTypeManager:getFillTypeIndexByName(fill)) end }
end

function Places.silos(farmId)
    local out, numbers = {}, {}
    local access = g_currentMission.accessHandler
    local function add(placeable, takes)
        if placeable == nil or placeable:getUniqueId() == nil then return end
        numbers[placeable] = (numbers[placeable] or 0) + 1
        out[#out + 1] = silo(placeable, numbers[placeable], takes)
    end
    for _, station in pairs(g_currentMission.storageSystem:getUnloadingStations()) do
        if access:canFarmAccess(farmId, station) then
            add(station.owningPlaceable, function(fill) return station.supportedFillTypes ~= nil and station.supportedFillTypes[fill] ~= nil end)
        end
    end
    local SiloEnds = Lotse.require("team.SiloEnds")
    for _, placeable in ipairs(g_currentMission.placeableSystem:getBunkerSilos()) do
        if access:canFarmAccess(farmId, placeable) then
            local one, several = placeable.spec_bunkerSilo, placeable.spec_multiBunkerSilo
            for _, bunker in ipairs(several ~= nil and several.bunkerSilos or one ~= nil and { one.bunkerSilo } or {}) do
                if SiloEnds.usable(bunker.bunkerSiloArea.inner, hitsItself(placeable)) then
                    add(placeable, function(fill)
                        return bunker.state == BunkerSilo.STATE_FILL and bunker.acceptedFillTypes[fill] == true
                    end)
                end
            end
        end
    end
    return out
end
