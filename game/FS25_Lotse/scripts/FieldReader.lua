--[[
FS25_Lotse - FieldReader
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A field of the game as work.FieldShape needs it. drive-lab/tests/test_game_field.lua.

  Lotse.FieldReader.list(farmId) -> { { id, name, ha, x, z, owned } ... }: the map's fields
  Lotse.FieldReader.at(x, z) -> the id of the field there, or nil
  Lotse.FieldReader.map(id, header, chopper { x, z }) -> map (what FieldShape.of takes), or nil, why
     header: the chopper's header (its Cutter), for what it can harvest and how much of it comes into the wagon
  Lotse.FieldReader.grass(id, mower, from { x, z }) -> map as work.Mowing takes it, or nil, why (features/mowing.feature)
     mower: Lotse.Machines.mower's (its tools: what each mows, Mower's fruitTypeConverters); stands: grass ready to mow there

What is read: the polygon the map has for the field (Courseplay: CpFieldUtil.getFieldPolygon; a field enlarged by ploughing is
bigger than that: not seen); the crop by FSDensityMapUtil.getFruitTypeIndexAtWorldPos, one place at a time; whatever stands beside
the field by overlapBox: buildings, trees, fences, poles (not: water, ditches, slopes).
]]

local FieldReader = {}
Lotse.FieldReader = FieldReader

local HIGH = 1.2            -- m: half the height of the boxes it looks with beside the field, from 0.4 m above the ground on
local ABOVE = 0.4

local function fieldOf(id)
    for _, field in pairs(g_fieldManager:getFields()) do
        if field:getId() == id then return field end
    end
    return nil
end

local function pointsOf(field)
    local flat, points = field:getDensityMapPolygon():getVerticesList(), {}
    for i = 1, #flat - 1, 2 do points[#points + 1] = { x = flat[i], z = flat[i + 1] } end
    return points
end

function FieldReader.list(farmId)
    local out = {}
    for _, field in pairs(g_fieldManager:getFields()) do
        out[#out + 1] = { id = field:getId(), name = field.name or tostring(field:getId()), ha = field.areaHa, x = field.posX, z = field.posZ,
                          owned = g_farmlandManager:getIsOwnedByFarmAtWorldPosition(farmId, field.posX, field.posZ) }
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

function FieldReader.at(x, z)
    local farmland = g_farmlandManager:getFarmlandAtWorldPosition(x, z)
    local field = farmland ~= nil and farmland:getField() or nil
    return field ~= nil and field:getId() or nil
end

--- asks the engine what is in a box; its callback comes before overlapBox returns
local Looker = { hits = 0 }
function Looker:found()
    self.hits = self.hits + 1
    return false
end

local function isFree(x, z, yaw, long, deep)
    local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) + ABOVE + HIGH
    Looker.hits = 0
    overlapBox(x, y, z, 0, yaw, 0, deep / 2, HIGH, long / 2, "found", Looker,
               CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.TREE, false, false, true, true)
    return Looker.hits == 0
end

--- the crop that grows on the field, where most of it is: its index and growth, looked up at some places
local function cropOf(points)
    local x, z, n = 0, 0, #points
    for _, p in ipairs(points) do x, z = x + p.x / n, z + p.z / n end
    for part = 0, 0.8, 0.2 do
        for _, p in ipairs(points) do
            local fruit, growth = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x + (p.x - x) * part, z + (p.z - z) * part)
            local desc = fruit ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fruit) or nil
            if desc ~= nil and growth ~= nil and growth > 0 and not desc:getIsCut(growth) then return desc, growth end
            if part == 0 then break end
        end
    end
    return nil
end

function FieldReader.grass(id, mower, from)
    local field = fieldOf(id)
    if field == nil then return nil, "there is no such field" end
    local points = pointsOf(field)
    if #points < 3 then return nil, "the map has no outline for this field" end
    local desc, growth = cropOf(points)
    if desc == nil then return nil, "nothing grows on the field" end
    local mows = false
    for _, t in ipairs(mower.tools) do
        local spec = t.object.spec_mower
        mows = mows or (spec ~= nil and spec.fruitTypeConverters[desc.index] ~= nil)
    end
    if not mows then return nil, "the mower does not mow what grows there" end
    -- (the game's mowers take it where it is ready to harvest, Mower.lua:224-228)
    local least, most = desc.minHarvestingGrowthState, desc.maxHarvestingGrowthState
    if growth < least or growth > most then return nil, "the grass is not ready to mow" end
    local index = desc.index
    return {
        points = points, from = { x = from.x, z = from.z }, isFree = isFree,
        stands = function(x, z)
            local fruit, state = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
            return fruit == index and state ~= nil and state >= least and state <= most
        end,
    }
end

function FieldReader.map(id, header, chopper, width)
    local field = fieldOf(id)
    if field == nil then return nil, "there is no such field" end
    local points = pointsOf(field)
    if #points < 3 then return nil, "the map has no outline for this field" end
    local desc, growth = cropOf(points)
    if desc == nil then return nil, "nothing grows on the field" end
    local cutter = header.spec_cutter
    local takes = false
    for _, index in ipairs(cutter.fruitTypeIndices) do takes = takes or index == desc.index end
    if not takes then return nil, "the header does not harvest what grows there" end
    local from = cutter.allowsForageGrowthState and desc.minForageGrowthState > 0 and desc.minForageGrowthState or desc.minHarvestingGrowthState
    if growth < from or growth > desc.maxHarvestingGrowthState then return nil, "the crop is not ripe" end
    local converter = cutter.fruitTypeConverters[desc.index]
    local index = desc.index
    return {
        points = points, width = width, from = { x = chopper.x, z = chopper.z },
        stands = function(x, z)
            local fruit, state = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
            return fruit == index and state ~= nil and state > 0 and not desc:getIsCut(state)
        end,
        isFree = isFree,
        -- (how well it was fertilized is not known: work.FieldWork learns how much really comes)
        litres = desc.literPerSqm * (converter ~= nil and converter.conversionFactor or 1),
        fillType = converter ~= nil and converter.fillTypeIndex or g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(index),
    }
end
