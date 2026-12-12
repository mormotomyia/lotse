--[[
Lesson 5, the third part: two unloaders that stay with the chopper, at the end of a row too
(features/two_unloaders.feature). team.Rows works out the ways of all three beforehand, team.RowTeam who may go how
fast; the lab judges as for one (tests/test_row_end.lua).
]]
local lu = require("luaunit")
local Lab = require("Lab")

local runs = {}
--- unloaders: how many
local function drive(unloaders)
    if runs[unloaders] then return runs[unloaders] end
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = 10 / 3.6 } }
    for i = 1, unloaders do
        vehicles[1 + i] = { name = string.sub("AB", i, i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                            beside = { of = "H" } }
    end
    runs[unloaders] = Lab.runMany({
        field = { rows = 3, length = 190, width = 7.5, headland = 22.5, strip = 4, litresPerSquareMetre = 10 },
        vehicles = vehicles, maxTime = 900 })
    return runs[unloaders]
end

local function assertPassed(r)
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
end

TestTwoUnloaders = {}

function TestTwoUnloaders:testBothTurnWithTheChopperAndTheFirstOneFills()
    local r = drive(2)
    assertPassed(r)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
    lu.assertEquals(r.vehicles[2].metrics.beside.lost, 0)
    lu.assertAlmostEquals(r.vehicles[2].metrics.beside.fill, 3 * 190 * 7.5 * 10 / 44500, 0.01)
    lu.assertEquals(r.vehicles[3].metrics.beside.fill, 0)
    local rows = {}
    for i, s in ipairs(r.vehicles[1].samples) do
        local a, b = r.vehicles[2].samples[i], r.vehicles[3].samples[i]
        -- (the middle of a row: both are through the turn)
        if s.row and s.z > 60 and s.z < 130 then
            rows[s.row] = true
            local d = s.row % 2 == 1 and 1 or -1
            lu.assertAlmostEquals(a.x - s.x, 7, 0.5)
            lu.assertAlmostEquals(b.x - s.x, 7, 0.5)
            lu.assertTrue((a.z - b.z) * d > 15 and (a.z - b.z) * d < 40, "behind by " .. (a.z - b.z) * d)
        end
    end
    lu.assertEquals(#rows, 3)
end

function TestTwoUnloaders:testBothDriveRoundTheTurningChopperForwards()
    local r = drive(2)
    for i = 2, 3 do
        for _, s in ipairs(r.vehicles[i].samples) do
            lu.assertTrue(s.speed > -0.05, r.vehicles[i].name .. " reversed at " .. s.t)
        end
    end
    -- round it: further out on the headland than the chopper ever is
    for i = 2, 3 do
        local far, chopper = 0, 0
        for k, s in ipairs(r.vehicles[i].samples) do
            far, chopper = math.max(far, s.z), math.max(chopper, r.vehicles[1].samples[k].z)
        end
        lu.assertTrue(far > chopper, r.vehicles[i].name)
    end
end

function TestTwoUnloaders:testNobodyDrivesThroughStandingMaizeOrTouches()
    local r = drive(2)
    assertPassed(r)
    lu.assertEquals(r.field.drivenDown, 0)
    lu.assertTrue(r.field.outside <= 4, "out of the field " .. r.field.outside)
    lu.assertEquals(#r.metrics.breaches, 0)
end

--- when the chopper has cut the last metre (s)
local function harvested(r)
    local at
    for _, s in ipairs(r.vehicles[1].samples) do if s.row then at = s.t end end
    return at
end

function TestTwoUnloaders:testTheSecondOneCostsTheChopperNoTime()
    lu.assertAlmostEquals(harvested(drive(2)), harvested(drive(1)), 1)
end
