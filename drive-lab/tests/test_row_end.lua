--[[
Lesson 5, the second part: the turn at the end of a row (features/row_end.feature). team.Rows (the mod side) works out
both ways beforehand, team.RowTeam both speeds each frame; Lab.runMany with challenge.field has the standing maize
(world.CropField) and checks on its own what is harvested where, who drives through it and who leaves the field.
]]
local lu = require("luaunit")
local Lab = require("Lab")

local runs = {}
--- the run of a field (once per kind: each takes a few seconds)
local function drive(kind)
    if runs[kind] then return runs[kind] end
    local wide = kind == "wide"
    runs[kind] = Lab.runMany({
        field = { rows = 3, length = 120, width = wide and 10.5 or 7.5, headland = wide and 31.5 or 22.5, strip = 4,
                  litresPerSquareMetre = 10 },
        vehicles = { { name = "H", vehicle = "chopper", headerWidth = wide and 10.5 or 7.5, speed = 10 / 3.6 },
                     { name = "A", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                       beside = { of = "H" } } },
        maxTime = 900 })
    return runs[kind]
end

local function assertPassed(r)
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
end

TestRowEnd = {}

function TestRowEnd:testEveryRowIsHarvestedIntoTheWagon()
    local r = drive("normal")
    assertPassed(r)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
    lu.assertEquals(r.vehicles[2].metrics.beside.lost, 0)
    lu.assertAlmostEquals(r.vehicles[2].metrics.beside.fill, 3 * 120 * 7.5 * 10 / 44500, 0.01)
    -- the harvested side is x > 0 in every row: the unloader is at larger x than the chopper whenever it harvests
    local rows = {}
    for i, s in ipairs(r.vehicles[1].samples) do
        if s.row then
            rows[s.row] = true
            lu.assertTrue(r.vehicles[2].samples[i].x > s.x + 5)
        end
    end
    lu.assertEquals(#rows, 3)
end

function TestRowEnd:testNobodyDrivesThroughStandingMaizeOrTouches()
    local r = drive("normal")
    assertPassed(r)
    lu.assertEquals(r.field.drivenDown, 0)
    lu.assertTrue(r.field.outside <= 4, "out of the field " .. r.field.outside)
    lu.assertEquals(#r.metrics.breaches, 0)
end

function TestRowEnd:testTheChopperTurnsInThreeMoves()
    local r = drive("normal")
    local moves, last = 0, 1
    for _, s in ipairs(r.vehicles[1].samples) do
        lu.assertTrue(s.speed >= -10 / 3.6 - 0.01)
        local d = s.speed < -0.05 and -1 or s.speed > 0.05 and 1 or last
        if d == -1 and last == 1 then moves = moves + 1 end
        last = d
    end
    lu.assertEquals(moves, 2)
end

function TestRowEnd:testTheChopperWaitsBeforeTheMaizeForTheUnloader()
    local r = drive("normal")
    lu.assertTrue(r.vehicles[2].metrics.beside.waited > 1)
end

--- found in a sweep over 72 rigs, fill levels and headlands: the first way round leaves no order, the second one has
--- one in which each waits for the other to get to a place it stands just before
function TestRowEnd:testWhereItIsTightAnotherWayIsTriedAndNobodyWaitsForEver()
    local r = Lab.runMany({
        field = { rows = 4, length = 90, width = 7.5, headland = 22.5, strip = 4, litresPerSquareMetre = 5 },
        vehicles = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = 10 / 3.6 },
                     { name = "A", vehicle = "rig", tractor = "axion960", trailer = "cargos760",
                       beside = { of = "H", fill = 0.35 } } }, maxTime = 600 })
    assertPassed(r)
end

function TestRowEnd:testAWideHeaderOnAWideHeadland()
    local r = drive("wide")
    assertPassed(r)
    lu.assertTrue(r.field.harvested >= 0.995)
    lu.assertEquals(r.vehicles[2].metrics.beside.lost, 0)
    lu.assertEquals(r.field.drivenDown, 0)
    for _, s in ipairs(r.vehicles[2].samples) do lu.assertTrue(s.speed > -0.05, "reversed at " .. s.t) end
end
