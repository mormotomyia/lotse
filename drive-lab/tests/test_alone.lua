--[[ team.Alone and team.RowTeam, with crews that are only moved by hand here (features/crew_or_alone.feature) ]]
local lu = require("luaunit")
local Alone, RowTeam, Rows = require("team.Alone"), require("team.RowTeam"), require("team.Rows")
local Vehicles = require("sim.Vehicles")

local function rig() return Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }) end

--- a crew in a row of 400 m, cut to `cut`: unloader 1 at the pipe, 2 comes up 25 m behind it
local function crew(cut, bendFrom)
    local row = { length = 400, enters = { 0, 100 }, lanes = {}, rigSections = {}, pass = { width = 7.5 }, bendFrom = bendFrom }
    local c = { rows = { rows = { row }, units = { {}, {} } }, rigs = { rig(), rig() }, models = { rig(), rig() }, looks = {},
                fills = { 0.96, 0 }, litres = 10, lead = 1, beside = true, chopper = { speed = 0 }, planned = { true },
                called = { k = 2, row = 1, along = 100 }, joined = nil }
    function c:alongRow(k) return k == 1 and cut or cut - 25 end
    function c:joins(k) self.joined = k end
    return c
end

TestAlone = {}

function TestAlone:testItDoesNotJoinOnceTheFirstOneIsInItsBend()
    local c = crew(390, 395)
    Alone.update(c, 1, 390, true, 0.05)
    lu.assertEquals(c.joined, 2, "before the bend it does")
    c = crew(390, 385)
    Alone.update(c, 1, 390, true, 0.05)
    lu.assertNil(c.joined)
end

function TestAlone:testItComesToTheStandingChopperInstead()
    -- it was to join them in the next row; the one at the pipe was full before the end of this one
    local c = crew(370)
    c.called.row, c.called.again, c.time = 2, 1, 0
    c.rigDrivers = { [2] = { isFinished = function() return true end } }
    Alone.update(c, 1, 370, true, 0.05)
    lu.assertFalse(c.called.stale, "somebody is at the pipe: they will come by")
    c.lead = nil
    Alone.update(c, 1, 370, true, 0.05)
    lu.assertTrue(c.called.stale)
end

function TestAlone:testWhoWaitsForItsCrewHoldsNobodyUp()
    local c = setmetatable({ called = { k = 2 }, lead = 1, state = { "crew", "coming", "leaving" }, pool = { speeds = { 0, 0, 0 } } },
            { __index = RowTeam })
    lu.assertTrue(c:waitsOnPurpose(2))
    lu.assertFalse(c:waitsOnPurpose(1))
    lu.assertFalse(c:waitsOnPurpose(3))
    c.pool.speeds[2] = 3
    lu.assertFalse(c:waitsOnPurpose(2))
end

function TestAlone:testTheTurnToARowFarAwayTakesLonger()
    -- (measured in the lab: 38 to 45 m away 19 to 22 s, 60 m 26 s, 83 m 34 s)
    local v = 10 / 3.6
    lu.assertEquals(Alone.turnTakes({ uNext = 38 }, v), Alone.DEFAULTS.turnTakes)
    lu.assertAlmostEquals(Alone.turnTakes({ uNext = 60 }, v), 26, 1.5)
    lu.assertAlmostEquals(Alone.turnTakes({ uNext = -83 }, v), 34, 1.5)
    -- (round a corner, and after the last row)
    lu.assertEquals(Alone.turnTakes({}, v), Alone.DEFAULTS.turnTakes)
end

function TestAlone:testItIsNotSentToTheVeryEndOfARow()
    local last = Alone.lastPlaceIn({ ends = {}, rows = { D = Rows.DEFAULTS } }, { length = 400 })
    -- it comes onto the lane there, drives on until it stands straight, all of it before the end (team.Ends: 12 m, and 5 m of it)
    lu.assertTrue(last + Alone.DEFAULTS.straightens + 2 <= 400 - 17, last)
    lu.assertTrue(last + Alone.DEFAULTS.straightens + 2 <= 400 - Rows.DEFAULTS.stopsBefore, last)
end
