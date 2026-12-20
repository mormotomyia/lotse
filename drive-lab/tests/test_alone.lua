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

--- a place to join has become none while it is still in the track before the gate of a field by a road: it waits there
function TestAlone:testItWaitsInTheTrackBeforeTheGate()
    local lane = require("team.Round").DEFAULTS.roadLane
    for _, road in ipairs({ 30, 24, 19 }) do
        local c = crew(50)
        c.field = { across = 130, length = 130, width = 7.5, headland = 0, strip = 4, pattern = "spiral", gate = { x = -64, z = -4, yaw = math.pi, road = road } }
        c.pool, c.called.stale = {}, true
        c.rigDrivers = { [2] = { sectionIndex = function() return 1 end, isFinished = function() return false end, s = 1 } }
        c.ways = { [2] = { course = { sections = { { length = 100 } } } } }
        local function at(on, aside)
            c.rigs[2]:place({ x = -64 - (aside or lane), z = -4 - on, yaw = 0 })
            return Alone.speed(c, 1, 50)
        end
        lu.assertEquals(at(road - 0.5), 0, "at the end of the track, " .. road)
        lu.assertTrue(at(6) > 1, "in the gate it drives on")
        lu.assertTrue(at(-5) > 1, "and just inside of it")
    end
end

--- on the headland's first round nobody is sent round behind the crew who is not round before it comes to the gate again
function TestAlone:testHowLongUntilTheyAreRound()
    local function row(length, round, maize) return { length = length, pass = { round = round, maize = maize } } end
    local c = { chopperWay = { speed = 2.5 }, rows = { rows = { row(60, 1), row(100, 1), row(120, 1), row(115, 1), row(110, 1, 30), row(90, 2) } } }
    local turn = Alone.DEFAULTS.turnTakes
    lu.assertAlmostEquals(Alone.roundIn(c, 1, 10), (50 + 100 + 120 + 115) / 2.5 + 4 * turn, 1e-6)
    lu.assertAlmostEquals(Alone.roundIn(c, 4, 100), 15 / 2.5 + turn, 1e-6)
    lu.assertEquals(Alone.roundIn(c, 5, 20), math.huge, "they are there")
end

--- who has to wait at the gate keeps off the way of the one that has it, not only out of the circle round the gate
function TestAlone:testItKeepsOffTheWayOfTheOneAtTheGate()
    local function way(x0, z0, yaw, length)
        local points = {}
        for i = 0, length do points[i + 1] = { x = x0 + math.sin(yaw) * i, z = z0 + math.cos(yaw) * i, s = i, yaw = yaw } end
        return { course = { sections = { { points = points } } } }
    end
    local function metres(other)
        local c = setmetatable({ rigs = { rig(), rig() }, rigDrivers = { { index = 1, hint = 1 }, { index = 1, hint = 1 } },
                                 ways = { way(0, 100, math.pi, 100), other } }, { __index = RowTeam })
        return c:metresToWayOf(1, 2, RowTeam.DEFAULTS.gateWay)
    end
    local front = rig().tractorFront
    -- (it comes down towards z = 0; the other one crosses at z = 70, or comes towards it, or drives the same way)
    lu.assertAlmostEquals(metres(way(-20, 70, math.pi / 2, 60)), 30 - 3.6 - front, 2)
    lu.assertEquals(metres(way(0, 45, 0, 60)), 0, "head-on: it is on that way already")
    lu.assertNil(metres(way(0, 90, math.pi, 60)), "the same way")
    lu.assertNil(metres(way(30, 100, math.pi, 60)), "beside it")
end

--- by a road of the network a full one leaves over the edge where it can get to the silo from; at last by the gate's own track
function TestAlone:testWhereOneLeavesOverTheEdge()
    local function exits(road, open, list)
        local rows = setmetatable({ D = Rows.DEFAULTS, field = { gate = { x = 0, z = 0, yaw = 0, road = road }, openAround = open, exits = list } }, { __index = Rows })
        local out = {}
        for i, e in ipairs(rows:exitsFrom(0, 0)) do out[i] = e.isGate and "gate" or e.gate.x end
        return out, rows:isOpen()
    end
    local near, far = { gate = { x = 50, z = 0 } }, { gate = { x = 90, z = 0 } }
    lu.assertEquals(exits(30, 20, { far, near }), { 50, 90, "gate" })
    lu.assertEquals(exits(30, 20, { far, { gate = near.gate, closed = true } }), { 90, "gate" }, "from the nearer one nobody gets to the silo")
    lu.assertEquals(exits(19, 20, { near }), { 50 }, "the track is too short")
    lu.assertEquals({ exits(19, 20, {}) }, { {}, false })
    lu.assertEquals({ exits(30, nil, {}) }, { {}, false }, "no open ground")
end

--- a full one leaves over the edge where there is no gate: one that comes in keeps off its way, unless it is on it already
function TestAlone:testOneThatComesInKeepsOffTheWayOutOverTheEdge()
    local function way(x0, z0, yaw, length)
        local points = {}
        for i = 0, length do points[i + 1] = { x = x0 + math.sin(yaw) * i, z = z0 + math.cos(yaw) * i, s = i, yaw = yaw } end
        return { course = { sections = { { points = points } } } }
    end
    --- the full one drives up along x = 0 from z = 0; the other one comes from (x, 30) towards it
    local function waits(x, exit, trip)
        local c = setmetatable({ rigs = { rig(), rig() }, rigDrivers = { { index = 1, hint = 1 }, { index = 1, hint = 1 } }, state = { "leaving", "coming" },
                                 rows = { units = { { exit = exit }, {} } }, pool = { trips = { trip = { trip } } },
                                 ways = { way(0, 0, 0, 80), way(x, 30, -math.pi / 2, 80) } }, { __index = RowTeam })
        local out = {}
        c:keepClearOfExits(function(k, room) out[k] = math.floor(room) end)
        return out
    end
    local front = rig().tractorFront
    local far = waits(40, {})
    lu.assertNil(far[1])
    lu.assertAlmostEquals(far[2], 40 - 3.6 - front, 2)
    lu.assertAlmostEquals(waits(2, {})[1], 30 - 3.6 - front, 2, "it is on that way: the full one waits")
    lu.assertNil(waits(2, {})[2])
    lu.assertAlmostEquals(waits(40, nil, { exit = {} })[2], 40 - 3.6 - front, 2, "on the road piece beyond the edge too")
    lu.assertEquals(waits(40, nil, { exit = {}, silo = 12 }), {}, "long gone")
    lu.assertEquals(waits(40), {}, "by the gate: there one at a time drives")
end

--- the track out crosses the one in where somebody waits: not by the gate then, if there is another way
function TestAlone:testNotByTheGateWhileTheTrackIsTaken()
    local function taken(q)
        local team = setmetatable({ field = { gate = { x = 0, z = 0, yaw = 0, road = 30, outCrosses = q.crosses } }, state = { "leaving", q.state or "road" },
                                    rigs = { { x = 50, z = -50 }, require("team.Round").waits({ x = 0, z = q.at or 0, yaw = 0, road = 30 }) } }, { __index = RowTeam })
        local rows = setmetatable({ D = Rows.DEFAULTS, field = { gate = team.field.gate, openAround = 20, exits = q.exits or { { gate = { x = 50, z = 0 } } } },
                                    waitsInTrack = function(k) return team:waitsInTrack(k) end }, { __index = Rows })
        return rows:isTrackTaken(1)
    end
    lu.assertTrue(taken({ crosses = true }))
    lu.assertFalse(taken({ crosses = nil }), "the tracks do not cross")
    lu.assertFalse(taken({ crosses = true, state = "yard" }))
    lu.assertFalse(taken({ crosses = true, at = 60 }), "it is further off on the road")
    lu.assertFalse(taken({ crosses = true, exits = {} }), "there is no other way")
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
