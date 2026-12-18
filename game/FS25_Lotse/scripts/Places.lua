--[[
FS25_Lotse - Places
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The map's fields, what stands on them, and where a crop can be unloaded, as order.Places takes them. Nothing is decided
here. drive-lab/tests/test_game_windows.lua.

  Places.fields(farmId) -> { field ... }   those the farm may work on: its own ones, those of farms it works for, and
                                           the one of a contract it has taken; field.area (ha), field.growing (the
                                           name of what grows there, not ripe yet; only when there is nothing to harvest)
  Places.silos(farmId) -> { silo ... }     silos, plants and points of sale the farm may use, and bunker silos that are
                                           open for filling and open at both ends; silo.placeable: the game's object.
                                           A bunker silo: kind "bunker", x, z the middle of its inner area, bunker = what
                                           Lotse.BunkerSilos has of it (area, hitsItself, ...: work.Silos takes it)

A bunker silo closed at one end is not used (the user, 2026-12-15; features/bunker_silo_ends.feature): Lotse.BunkerSilos
says which (team.SiloEnds, by the game's rays).
]]

local Places = {}
Lotse.Places = Places

local CHOPPING = "FORAGEHARVESTER"          -- what the game calls the list of what a chopper makes of each fruit
local THRESHED = "COMBINE"                  -- and the category of what a combine has in its tank
local MOWING = "MOWER"                      -- the list of what the game's mowers make of each fruit
--- what counts as mowing (features/mowing.feature): grass. The game's mowers cut grain to straw as well
local GRASS = { GRASS_WINDROW = true }
--- mown grass on the ground: fresh, or tedded and dried
local LYING = { "GRASS_WINDROW", "DRYGRASS_WINDROW" }

local function nameOfFill(index)
    return index ~= nil and g_fillTypeManager:getFillTypeNameByIndex(index) or nil
end

--- what there is to harvest at a place, or nil and the name of what grows there (nil: nothing)
local function cropAt(state, x, z)
    state:update(x, z)
    local fruit = state.fruitTypeIndex ~= FruitType.UNKNOWN and g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex) or nil
    if fruit == nil then return nil end
    local growth = state.growthState
    local ripe = fruit.minHarvestingGrowthState > 0 and growth >= fruit.minHarvestingGrowthState and growth <= fruit.maxHarvestingGrowthState
    local forage = fruit.minForageGrowthState > 0 and growth >= fruit.minForageGrowthState and growth <= fruit.maxForageGrowthState
    if not ripe and not forage then
        -- (cut, withered: nothing grows there any more)
        local growing = growth > 0 and growth < fruit.minHarvestingGrowthState
        return nil, growing and fruit.fillType.title or nil
    end
    local chops = g_fruitTypeManager:getConverterDataByName(CHOPPING)
    local chopped = chops ~= nil and chops[fruit.index] or nil
    local threshes = ripe and g_fillTypeManager:getIsFillTypeInCategory(fruit.fillType.index, THRESHED)
    -- (the game's mowers take it where it is ripe, Mower.lua:224-228)
    local mows = ripe and g_fruitTypeManager:getConverterDataByName(MOWING) or nil
    local mown = mows ~= nil and mows[fruit.index] ~= nil and nameOfFill(mows[fruit.index].fillTypeIndex) or nil
    return { name = fruit.name, title = fruit.fillType.title, chopped = chopped ~= nil and nameOfFill(chopped.fillTypeIndex) or nil,
             threshed = threshes and fruit.name or nil, mown = GRASS[mown] and mown or nil }
end

--- the mown grass that lies at a place, or nil: what is on the ground in a square of 15 m
local function lyingAt(x, z)
    local h = 7.5
    for _, name in ipairs(LYING) do
        local fill = g_fillTypeManager:getFillTypeIndexByName(name)
        if fill ~= nil and DensityMapHeightUtil.getFillLevelAtArea(fill, x - h, z - h, x + h, z - h, x - h, z + h) > 0 then
            return name
        end
    end
    return nil
end

--- what lies mown on a field: in its middle, otherwise halfway to its corners
local function lyingOf(x, z, points)
    local lying = lyingAt(x, z)
    local step = math.max(1, math.floor(#points / 8))
    for i = 1, #points, step do
        if lying ~= nil then return lying end
        lying = lyingAt((x + points[i].x) / 2, (z + points[i].z) / 2)
    end
    return lying
end

--- what there is to harvest on a field: in its middle, otherwise halfway to its corners (its middle may be cut already);
--- nothing: nil, and what grows there
local function cropOf(state, x, z, points)
    local crop, growing = cropAt(state, x, z)
    local step = math.max(1, math.floor(#points / 8))
    for i = 1, #points, step do
        if crop ~= nil then return crop end
        local grows
        crop, grows = cropAt(state, (x + points[i].x) / 2, (z + points[i].z) / 2)
        growing = growing or grows
    end
    return crop, crop == nil and growing or nil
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
            local crop, growing = cropOf(state, x, z, points)
            out[#out + 1] = { id = field:getId(), name = tostring(field:getId()), x = x, z = z, points = points,
                              crop = crop, growing = growing, area = field:getAreaHa(),
                              lying = lyingOf(x, z, points) }
        end
    end
    return out
end

--- the place and the name of what stands on the map; several things of one placeable: its id with a number
local function silo(placeable, number, takes, bunker)
    local x, _, z = getWorldTranslation(placeable.rootNode)
    if bunker ~= nil then
        -- (several side by side on one placeable: each where its own area is)
        local a = bunker.area
        x, z = (a.wx + a.hx) / 2, (a.wz + a.hz) / 2
    end
    local id = placeable:getUniqueId()
    return { id = number > 1 and id .. "#" .. number or id, name = placeable:getName(), x = x, z = z, placeable = placeable,
             kind = bunker ~= nil and "bunker" or nil, bunker = bunker,
             takes = function(fill) return takes(g_fillTypeManager:getFillTypeIndexByName(fill)) end }
end

function Places.silos(farmId)
    local out, numbers = {}, {}
    local access = g_currentMission.accessHandler
    local function add(placeable, takes, bunker)
        if placeable == nil or placeable:getUniqueId() == nil then return end
        numbers[placeable] = (numbers[placeable] or 0) + 1
        out[#out + 1] = silo(placeable, numbers[placeable], takes, bunker)
    end
    for _, station in pairs(g_currentMission.storageSystem:getUnloadingStations()) do
        if access:canFarmAccess(farmId, station) then
            add(station.owningPlaceable, function(fill) return station.supportedFillTypes ~= nil and station.supportedFillTypes[fill] ~= nil end)
        end
    end
    for _, bunker in ipairs(Lotse.BunkerSilos.all()) do
        if bunker.usable and access:canFarmAccess(farmId, bunker.placeable) then
            local game = bunker.bunkerSilo
            add(bunker.placeable, function(fill) return game.state == BunkerSilo.STATE_FILL and game.acceptedFillTypes[fill] == true end, bunker)
        end
    end
    return out
end
