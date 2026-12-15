--[[
Lesson 5, the fifth part: the wagon at the pipe is full, the next one takes over (features/change_wagons.feature).
team.Changes says where (tests/test_changes.lua), team.Rows works out the ways, the full one's off the field too,
team.RowTeam who may go how fast; the lab judges what lands in which wagon and who drives where.
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")
local drive, assertAllInTheWagons, CHOPPER = F.drive, F.assertAllInTheWagons, F.CHOPPER

local function longBed() return drive("bed", 45, 200, "near", { rows = 5 }) end
local function wholeBed() return drive("bed", 45, 170, "near") end
local function spiral() return drive("spiral", 80, 90, "near") end

--- the first moment B gets maize: the sample's index
local function takesOver(r)
    for i, s in ipairs(r.vehicles[3].samples) do if s.pipe.fill > 0 then return i end end
end

--- how full A was when it drove off (it unloads afterwards: silo_trips.feature)
local function leftWith(r)
    local most = 0
    for _, s in ipairs(r.vehicles[2].samples) do most = math.max(most, s.pipe.fill) end
    return most
end

TestChangeWagons = {}

function TestChangeWagons:testInALongRowTheChopperHarvestsOn()
    local r = longBed()
    assertAllInTheWagons(r)
    local at = takesOver(r)
    lu.assertNotNil(at, "the second one never got any")
    local h = r.vehicles[1].samples
    lu.assertNotNil(h[at].row)
    lu.assertTrue(leftWith(r) >= 0.9, "A left " .. leftWith(r) .. " full")
    -- half a minute before and a quarter after: in the same row and at full speed
    for i = at - 150, at + 75 do
        if h[i].row == h[at].row and h[i].cutTo > 10 then
            lu.assertTrue(h[i].speed > 0.97 * CHOPPER, string.format("%.2f m/s at %.1f s", h[i].speed, h[i].t))
        end
    end
    lu.assertEquals(h[at - 20].row, h[at + 20].row)
end

function TestChangeWagons:testTheWholeBedIsInTheWagons()
    assertAllInTheWagons(wholeBed())
end

function TestChangeWagons:testWhereTheSidesAreShortTheyChangeAtACorner()
    local r = spiral()
    assertAllInTheWagons(r)
    local at = takesOver(r)
    lu.assertNotNil(at)
    -- the chopper came round the corner just before
    lu.assertTrue(r.vehicles[1].samples[at].cutTo < 2, "cut to " .. tostring(r.vehicles[1].samples[at].cutTo))
    lu.assertTrue(leftWith(r) >= 0.8)
end

function TestChangeWagons:testTheFullOneDrivesOutOfTheGate()
    for _, side in ipairs({ "near", "far", "left", "right" }) do
        for _, r in ipairs({ drive("bed", 45, 200, side, { rows = 5 }), drive("spiral", 80, 90, side) }) do
            lu.assertEquals(side .. ": " .. table.concat(r.failures, "; "), side .. ": ")
            local s, G = r.vehicles[2].samples, r.field.gate
            local e = s[#s]
            -- the whole rig beyond the gate, on the road
            lu.assertTrue((e.tx - G.x) * math.sin(G.yaw) + (e.tz - G.z) * math.cos(G.yaw) > 5, side)
            lu.assertTrue(math.abs((e.x - G.x) * math.cos(G.yaw) - (e.z - G.z) * math.sin(G.yaw)) < 4, side)
        end
    end
end

function TestChangeWagons:testMoreMaizeThanExpected()
    local r = drive("bed", 45, 250, "near", { rows = 4, expected = 10 / 1.12 })
    assertAllInTheWagons(r)
    lu.assertTrue(leftWith(r) > 0.99)
end

function TestChangeWagons:testNotFullJustBeforeTheEndOfARow()
    local RowTeam, Beside = require("team.RowTeam"), require("team.Beside")
    local capacity, litres, width = 51000, 10, 7.5
    local perMetre = width * litres / capacity
    -- nobody behind the one at the pipe, 12 m before it falls back into its bend at the end of a row of 145 m
    local function crew(fillAtTheEnd)
        local cut = 110
        local row = { maize = 145, length = 145, pass = { width = width }, bendFrom = 125 }
        local c = setmetatable({ rows = { rows = { row, { maize = 100, length = 100, pass = { width = width } } } },
                                 rigs = { { trailerSpec = { load = { capacity = capacity } } } }, models = {}, litres = litres,
                                 fills = { fillAtTheEnd - (145 - cut) * perMetre }, lead = 1, field = { gate = {} } },
                { __index = RowTeam })
        c.models[1] = c.rigs[1]
        function c:alongRow() return 114 end
        function c:toEnd() return 145 - cut end
        return c, cut
    end
    -- (it stops at Beside's fullFill: reckoned just below that, it would be full a few metres before the end of the row)
    local c, cut = crew(Beside.DEFAULTS.fullFill + 0.0005)
    lu.assertTrue(c:isFullNow(1, cut), "full before the end of the row, as it falls back into its bend")
    c, cut = crew(0.98)
    lu.assertFalse(c:isFullNow(1, cut), "it lasts")
end
