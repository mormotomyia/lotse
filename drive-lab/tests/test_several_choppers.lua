--[[
Lesson 5, the last part: several choppers on one field, a bed each, and one pool of unloaders
(features/several_choppers.feature). team.Ends has its own tests (tests/test_ends.lua); here the lab judges whole fields.
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")

local function two() return F.severalChoppers(2, 120, 200, "near", 5) end
local function three() return F.severalChoppers(3, 200, 600, "near", 9) end

TestSeveralChoppers = {}

function TestSeveralChoppers:testTwoChoppersABedEach() F.assertAllInTheWagons(two(), "two") end

function TestSeveralChoppers:testThreeChoppersOnABigField() F.assertAllInTheWagons(three(), "three") end

--- by chopper: at each sample in which row it cuts, nil while it turns
local function rowsOf(r)
    local out = {}
    for _, v in ipairs(r.vehicles) do
        if v.vehicle == "chopper" then
            local rows = {}
            for i, s in ipairs(v.samples) do rows[i] = s.row or false end
            out[#out + 1] = rows
        end
    end
    return out
end

function TestSeveralChoppers:testInTheStripOneAfterTheOther()
    for name, r in pairs({ two = two(), three = three() }) do
        local rows = rowsOf(r)
        for c = 1, #rows - 1 do
            -- the strip between bed c and c + 1: the first one's even rows, the second one's odd ones; up to its third round
            for i = 1, math.min(#rows[c], #rows[c + 1]) do
                local a, b = rows[c][i], rows[c + 1][i]
                if a and b and a % 2 == 0 and b % 2 == 1 and (a <= 2 or b <= 3) then
                    error(string.format("%s: chopper %d in row %d, chopper %d in row %d at once", name, c, a, c + 1, b))
                end
            end
        end
    end
end

function TestSeveralChoppers:testOnePool()
    -- whom each unloader loads from over the run: the chopper nearest to where its pipe turns
    local r = three()
    local choppers, shared = {}, 0
    for _, v in ipairs(r.vehicles) do if v.vehicle == "chopper" then choppers[#choppers + 1] = v.samples end end
    for _, v in ipairs(r.vehicles) do
        if v.vehicle ~= "chopper" then
            local whom = {}
            for i, s in ipairs(v.samples) do
                if s.pipe.reached and s.pipe.px then
                    for c, samples in ipairs(choppers) do
                        local h = samples[i]
                        if h and (h.x - s.pipe.px) ^ 2 + (h.z - s.pipe.pz) ^ 2 < 1 then whom[c] = true end
                    end
                end
            end
            local n = 0
            for _ in pairs(whom) do n = n + 1 end
            if n > 1 then shared = shared + 1 end
        end
    end
    lu.assertTrue(shared >= 3, shared .. " unloaders worked for more than one chopper")
end

function TestSeveralChoppers:testOffAtTheEndOfABedClearOfTheChopper()
    local Lab = require("Lab")
    local field = { beds = 3, across = 200, length = 300, width = 7.5, headland = 22.5, strip = 4, litresPerSquareMetre = 10,
                    expected = 10 / 1.08, unload = 90 }
    field.gate = F.gateAt(field, "near")
    local vehicles = {}
    for c = 1, 3 do vehicles[c] = { name = "H" .. c, vehicle = "chopper", headerWidth = 7.5, speed = F.CHOPPER, bed = c } end
    for i = 1, 7 do
        vehicles[3 + i] = { name = string.char(64 + i), vehicle = "rig", tractor = "fendt930", trailer = "cargos750",
                            beside = { of = "H" .. ((i - 1) % 3 + 1) } }
    end
    local r = Lab.runMany({ field = field, vehicles = vehicles, maxTime = 9000 }, { compact = true, sampleEvery = 5 })
    F.assertAllInTheWagons(r, "field 51")
end

function TestSeveralChoppers:testDoneItIsInNobodysWay()
    local r = two()
    for _, v in ipairs(r.vehicles) do
        local e = v.samples[#v.samples]
        if v.vehicle == "chopper" then
            lu.assertTrue(e.z > 20 and e.z < 180, "it stands at z " .. e.z)
        else
            -- (beyond the gate, where they unload)
            local G = r.field.gate
            lu.assertTrue((e.x - G.x) * math.sin(G.yaw) + (e.z - G.z) * math.cos(G.yaw) > 70, v.name .. " is not in the yard")
        end
    end
end
