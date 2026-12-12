--[[
Lesson 5, the fourth part: a chopper and its unloaders work through a field in a spiral or a bed
(features/field_pattern.feature). team.Pattern has the order of the passes (tests/test_pattern.lua), team.Rows the ways,
team.RowTeam who may go how fast; the lab judges what is harvested where, who drives where.
]]
local lu = require("luaunit")
local Lab = require("Lab")

local runs = {}
local function drive(field, unloaders)
    local key = field.pattern .. unloaders
    if runs[key] then return runs[key] end
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = 10 / 3.6 } }
    for i = 1, unloaders do
        vehicles[1 + i] = { name = string.sub("AB", i, i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                            beside = { of = "H" } }
    end
    field.width, field.headland, field.strip = 7.5, 22.5, 4
    runs[key] = Lab.runMany({ field = field, vehicles = vehicles, maxTime = 1500 })
    return runs[key]
end
--- twice round 80 m x 90 m; a bed of 45 m x 150 m
local function spiral() return drive({ pattern = "spiral", across = 80, length = 90, rows = 8, litresPerSquareMetre = 5 }, 2) end
local function bed() return drive({ pattern = "bed", across = 45, length = 150, litresPerSquareMetre = 5 }, 2) end

local function assertHarvestedIntoTheWagon(r)
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
    lu.assertEquals(r.vehicles[2].metrics.beside.lost, 0)
    lu.assertEquals(r.field.drivenDown, 0)
    lu.assertTrue(r.field.outside <= 4)
    lu.assertEquals(#r.metrics.breaches, 0)
    -- whenever the chopper harvests the one at the pipe is on its left, the harvested outside
    for i, s in ipairs(r.vehicles[1].samples) do
        if s.row then
            local a = r.vehicles[2].samples[i].pipe
            lu.assertTrue((a.x - s.x) * math.cos(s.yaw) - (a.z - s.z) * math.sin(s.yaw) > 5, "at " .. s.t)
        end
    end
end

local function changes(samples)
    local n, last = 0, 1
    for _, s in ipairs(samples) do
        local d = s.speed < -0.05 and -1 or s.speed > 0.05 and 1 or last
        if d == -1 and last == 1 then n = n + 1 end
        last = d
    end
    return n
end

TestSpiral = {}

function TestSpiral:testASpiralIsHarvestedIntoTheWagon()
    assertHarvestedIntoTheWagon(spiral())
end

function TestSpiral:testTheChopperTakesTheCornerForwardsBackwardsForwards()
    local r = spiral()
    lu.assertEquals(changes(r.vehicles[1].samples), 7)                  -- (once at each of the 7 corners)
    for _, s in ipairs(r.vehicles[1].samples) do lu.assertTrue(s.speed >= -10 / 3.6 - 0.01) end
end

TestBed = {}

function TestBed:testABedIsHarvestedIntoTheWagon()
    assertHarvestedIntoTheWagon(bed())
end

function TestBed:testTheUnloadersTurnForwardsOnly()
    local r = bed()
    for i = 2, 3 do lu.assertEquals(changes(r.vehicles[i].samples), 0, r.vehicles[i].name) end
end
