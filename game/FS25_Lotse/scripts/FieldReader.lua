--[[
FS25_Lotse - FieldReader
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A field of the game as work.FieldShape needs it. drive-lab/tests/test_game_field.lua.

  Lotse.FieldReader.look(farmId)      the fields may have changed: looks at the ground of the whole map anew, unless it has just
                                      done so (features/field_ground.feature). It takes many frames: until then the fields are
                                      the ones of the last time
  Lotse.FieldReader.update(dt) -> true: the fields are there anew    each frame (s)
  Lotse.FieldReader.fields() -> the fields where the farm may work (work.FieldGround.survey's), or nil: not known yet
  Lotse.FieldReader.version           another number whenever the fields are there anew
  Lotse.FieldReader.forget()          the map goes
  Lotse.FieldReader.at(x, z) -> the id of the field there, or nil; where the farm may not work: the map's number of it
  Lotse.FieldReader.map(field, header, chopper { x, z }) -> map (what FieldShape.of takes), or nil, why
     field: one of fields(); header: the chopper's header (its Cutter), for what it can harvest and how much of it comes into the wagon
  Lotse.FieldReader.grass(field, mower, from { x, z }) -> map as work.Mowing takes it, or nil, why (features/mowing.feature)
     mower: Lotse.Machines.mower's (its tools: what each mows, Mower's fruitTypeConverters); stands: grass ready to mow there

  Lotse.FieldReader.isFree(x, z, yaw, long, deep) -> does nothing stand there: a box `long` m along yaw, `deep` m across

What is read: where field ground is, by FSDensityMapUtil.getFieldDataAtWorldPosition (the outlines the map has, Field.lua, never
change, whatever is ploughed: they only give the fields their numbers); the crop by FSDensityMapUtil.getFruitTypeIndexAtWorldPos,
one place at a time; whatever stands beside the field by overlapBox: buildings, trees, fences, poles (not: water, ditches, slopes).
]]

local FieldReader = {}
Lotse.FieldReader = FieldReader

local HIGH = 1.2            -- m: half the height of the boxes it looks with beside the field, from 0.4 m above the ground on
local ABOVE = 0.4

local FRESH = 10            -- s: so long what was seen of the ground holds, then it is looked at anew when somebody asks
-- units of team.Thinking a frame (one place looked at is one): the first time nobody can work before it is done; later it is
-- done beside everything else
local FIRST, LATER = 1600, 400

local known, job, age, farm = nil, nil, 0, nil
FieldReader.version = 0

local function isGround(x, z)
    return (FSDensityMapUtil.getFieldDataAtWorldPosition(x, 0, z)) == true
end

--- field ground where the farm may work: its land, that of farms it works for, and the field of a contract it has taken. Asked once
--- for each farmland: who owns it, and a contract, count for all of it
local function groundOf(farmId)
    local may = {}
    return function(x, z)
        if not isGround(x, z) then return false end
        local land = g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
        if may[land] == nil then
            may[land] = g_farmlandManager:getCanAccessLandAtWorldPosition(farmId, x, z)
                    or g_missionManager:getIsMissionWorkAllowed(farmId, x, z, nil, nil)
        end
        return may[land]
    end
end

--- the fields as the map was made, for their numbers
local function mapFields()
    local out = {}
    for _, field in pairs(g_fieldManager:getFields()) do
        local points = {}
        for i, node in ipairs(field:getPolygonPoints()) do
            local x, _, z = getWorldTranslation(node)
            points[i] = { x = x, z = z }
        end
        if #points >= 3 then out[#out + 1] = { id = field:getId(), points = points } end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

function FieldReader.look(farmId)
    if farmId ~= farm then FieldReader.forget() end
    if job ~= nil or known ~= nil and age < FRESH then return end
    farm = farmId
    local q = { size = g_currentMission.terrainSize, isGround = groundOf(farmId), mapFields = mapFields() }
    local most = known == nil and FIRST or LATER
    job = { thinking = Lotse.require("team.Thinking").new({ most = most, perSecond = most * 60 }) }
    job.work = Lotse.require("work.FieldGround").start(job.thinking, q)
end

function FieldReader.update(dt)
    age = age + dt
    if job == nil then return false end
    job.thinking:run(dt)
    if not job.work.done then return false end
    known, job, age = job.work.result[1], nil, 0
    FieldReader.version = FieldReader.version + 1
    return true
end

function FieldReader.fields() return known end

function FieldReader.forget() known, job, age, farm = nil, nil, 0, nil end

function FieldReader.at(x, z)
    if known == nil then return nil end
    local mine = Lotse.require("work.FieldGround").at(known, x, z)
    if mine ~= nil then return mine.id end
    local farmland = isGround(x, z) and g_farmlandManager:getFarmlandAtWorldPosition(x, z) or nil
    local field = farmland ~= nil and farmland:getField() or nil
    -- (his own ground, ploughed since it was looked at: not known yet)
    if field == nil or groundOf(farm)(x, z) then return nil end
    return tostring(field:getId())
end

--- asks the engine what is in a box; its callback comes before overlapBox returns
local Looker = { hits = 0 }
function Looker:found()
    self.hits = self.hits + 1
    return false
end

function FieldReader.isFree(x, z, yaw, long, deep)
    local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) + ABOVE + HIGH
    Looker.hits = 0
    overlapBox(x, y, z, 0, yaw, 0, deep / 2, HIGH, long / 2, "found", Looker,
               CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.TREE, false, false, true, true)
    return Looker.hits == 0
end
local isFree = FieldReader.isFree

--- the crop that grows on the field, where most of it is: its index and growth, looked up at some places of it, from the one near
--- its middle on
local function cropOf(field)
    local x, z = field.x, field.z
    local distance = Lotse.require("order.Places").distance
    for part = 0, 0.8, 0.2 do
        for _, p in ipairs(field.points) do
            local px, pz = x + (p.x - x) * part, z + (p.z - z) * part
            -- (of a field with a corner missing, not what grows there)
            if distance(field, px, pz) == 0 then
                local fruit, growth = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(px, pz)
                local desc = fruit ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fruit) or nil
                if desc ~= nil and growth ~= nil and growth > 0 and not desc:getIsCut(growth) then return desc, growth end
            end
            if part == 0 then break end
        end
    end
    return nil
end

function FieldReader.grass(field, mower, from)
    local points = field.points
    if #points < 3 then return nil, "the map has no outline for this field" end
    local desc, growth = cropOf(field)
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

function FieldReader.map(field, header, chopper, width)
    local points = field.points
    if #points < 3 then return nil, "the map has no outline for this field" end
    local desc, growth = cropOf(field)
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
