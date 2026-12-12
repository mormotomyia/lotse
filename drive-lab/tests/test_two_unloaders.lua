--[[
Lesson 5, the third part: two unloaders take turns row by row (features/two_unloaders.feature). team.Rows works out the
ways of all three beforehand, team.RowTeam who may go how fast; the lab judges as for one (tests/test_row_end.lua).
]]
local lu = require("luaunit")
local Lab = require("Lab")

local runs = {}
--- unloaders: how many; hold: the second one held up { from, to } (s)
local function drive(unloaders, hold)
    local key = unloaders .. (hold and "held" or "")
    if runs[key] then return runs[key] end
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = 10 / 3.6 } }
    for i = 1, unloaders do
        vehicles[1 + i] = { name = string.sub("AB", i, i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                            beside = { of = "H" } }
    end
    if hold then vehicles[2].hold = hold end
    runs[key] = Lab.runMany({
        field = { rows = 4, length = 120, width = 7.5, headland = 22.5, strip = 4, litresPerSquareMetre = 10 },
        vehicles = vehicles, maxTime = 900 })
    return runs[key]
end

local function assertPassed(r)
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
end

--- the samples' numbers at which the chopper comes out of rows 1, 2, ...
local function rowEnds(r)
    local out = {}
    local h = r.vehicles[1].samples
    for i = 2, #h do
        if h[i - 1].row and not h[i].row then out[#out + 1] = i end
    end
    return out
end

TestTwoUnloaders = {}

function TestTwoUnloaders:testTheyTakeTurnsAndEveryRowIsHarvestedIntoAWagon()
    local r = drive(2)
    assertPassed(r)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
    for i = 2, 3 do
        lu.assertEquals(r.vehicles[i].metrics.beside.lost, 0)
        lu.assertAlmostEquals(r.vehicles[i].metrics.beside.fill, 2 * 120 * 7.5 * 10 / 44500, 0.01)
    end
    -- whose wagon fills in which row
    local by = {}
    for i, s in ipairs(r.vehicles[1].samples) do
        for k = 2, 3 do
            local v = r.vehicles[k].samples
            if s.row and i > 1 and v[i].pipe.fill > v[i - 1].pipe.fill then
                by[s.row] = by[s.row] or k
                lu.assertEquals(by[s.row], k)
            end
        end
    end
    lu.assertEquals(by, { 2, 3, 2, 3 })
end

function TestTwoUnloaders:testNobodyDrivesThroughStandingMaizeOrTouches()
    local r = drive(2)
    assertPassed(r)
    lu.assertEquals(r.field.drivenDown, 0)
    lu.assertTrue(r.field.outside <= 4, "out of the field " .. r.field.outside)
    lu.assertEquals(#r.metrics.breaches, 0)
end

function TestTwoUnloaders:testTheNextOneWaitsBeforeTheChopperComes()
    local r = drive(2)
    local ends = rowEnds(r)
    lu.assertEquals(#ends, 4)
    for k = 1, 3 do
        local v = r.vehicles[k % 2 == 1 and 3 or 2].samples
        local s, h = v[ends[k] - 5], r.vehicles[1].samples[ends[k] - 5]     -- (1 s before)
        lu.assertAlmostEquals(s.speed, 0, 0.05)
        lu.assertTrue(s.z > 120 or s.z < 0, "on the headland")
        -- the chopper goes on out of the row along z and turns towards -x: the next one is beside where it goes
        lu.assertTrue(math.abs(s.z - h.z) > 12, "out of the chopper's turn")
        for i = ends[k], #v do
            if r.vehicles[1].samples[i].row then break end
            lu.assertTrue(v[i].speed > -0.05, "backwards at " .. v[i].t)
        end
    end
end

--- how long the chopper stands between two rows (s, the mean)
local function standing(r)
    local n = 0
    local ends = rowEnds(r)
    for i, s in ipairs(r.vehicles[1].samples) do
        if i > ends[1] and i < ends[4] and not s.row and math.abs(s.speed) < 0.05 then n = n + 1 end
    end
    return n * 0.2 / 3
end

function TestTwoUnloaders:testTheChopperWaitsMuchLessThanWithOne()
    local one, two = standing(drive(1)), standing(drive(2))
    lu.assertTrue(two < one / 2, string.format("%.1f s with two, %.1f s with one", two, one))
end

function TestTwoUnloaders:testTheNextOneComesLate()
    -- the first one on its way back to its place at the near end
    local free = drive(2)
    local leaves = free.vehicles[1].samples[rowEnds(free)[1]].t
    local r = drive(2, { from = leaves + 20, to = leaves + 80 })
    assertPassed(r)
    lu.assertTrue(r.time > free.time + 10)
    lu.assertTrue(r.time < free.time + 70)
end
