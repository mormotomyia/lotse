--[[
Lesson 5: the chopper cuts the headland itself (features/headland.feature), as one sees it from outside: where everyone
is, how full the wagons are, what is cut. team.Headland, team.Pattern, team.Rows and team.RowTeam decide; the lab judges.
A field with nothing cut (roundsCut = 0): across x length is all of its maize, 4 m of grass round it, the gate in the middle
of a side; beyond the grass open ground (openAround m) with a field road that leads to the gate's road (decided by the
user on 2026-12-15: a field is open to the outside nearly everywhere).
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")
local Lab = require("Lab")
local Headland = require("team.Headland")
local Vehicles = require("sim.Vehicles")

local WIDTH, STRIP, OPEN = 7.5, 4, 20

--- the gate in the middle of a side, at the outer edge of the grass, facing out (the field's frame: x1 = WIDTH / 2)
local function gateAt(across, length, side)
    local x1 = WIDTH / 2
    local x0, mx, mz = x1 - across, x1 - across / 2, length / 2
    if side == "near" then return { x = mx, z = -STRIP, yaw = math.pi } end
    if side == "far" then return { x = mx, z = length + STRIP, yaw = 0 } end
    if side == "left" then return { x = x1 + STRIP, z = mz, yaw = math.pi / 2 } end
    return { x = x0 - STRIP, z = mz, yaw = -math.pi / 2 }
end

local runs = {}
--- one whole field from nothing cut. more: unloaders (2), tractor, trailer, pattern ("spiral"), open (m of open ground
--- round it; false: none), maxTime
local function whole(across, length, side, more)
    more = more or {}
    local key = { across, length, side }
    for _, k in ipairs({ "unloaders", "tractor", "trailer", "pattern", "open" }) do key[#key + 1] = k .. tostring(more[k]) end
    key = table.concat(key, " ")
    if runs[key] then return runs[key] end
    local field = { pattern = more.pattern or "spiral", across = across, length = length, width = WIDTH, strip = STRIP,
                    roundsCut = 0, litresPerSquareMetre = 10, unload = 20, gate = gateAt(across, length, side),
                    openAround = more.open ~= false and (more.open or OPEN) or nil }
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = WIDTH, speed = F.CHOPPER } }
    for i = 1, more.unloaders or 2 do
        vehicles[1 + i] = { name = string.char(64 + i), vehicle = "rig", tractor = more.tractor or "fendt1050",
                            trailer = more.trailer or "cargos750", beside = { of = "H" } }
    end
    runs[key] = Lab.runMany({ field = field, vehicles = vehicles, maxTime = more.maxTime or 9000 }, { stuckTime = 120 })
    return runs[key]
end

local function named(r, name) for _, v in ipairs(r.vehicles) do if v.name == name then return v end end end
local function unloaders(r)
    local out = {}
    for _, v in ipairs(r.vehicles) do if v.metrics.beside then out[#out + 1] = v end end
    return out
end
local function roundOf(r, row) return row and r.field.passes[row] and r.field.passes[row].round end

--- all of it in the wagons, nobody in the maize, touched, breaking rule A, or off the field where he may not be
local function assertClean(r, name) F.assertAllInTheWagons(r, name) end

local function assertNoUnloaderReverses(r)
    for _, v in ipairs(unloaders(r)) do
        for _, s in ipairs(v.samples) do
            lu.assertTrue(s.speed > -0.01, string.format("%s reverses at t=%.1f", v.name, s.t))
        end
    end
end

--- how far a place is beyond the outer edge of the grass (< 0: on the field or the grass)
local function beyondEdge(r, x, z)
    local E = r.field.outer
    local out = STRIP
    return math.max(E.x0 - out - x, x - E.x1 - out, E.z0 - out - z, z - E.z1 - out)
end
--- is a place on the gate's road or in the gate
local function atTheGate(r, x, z)
    local G = r.field.gate
    local dx, dz = x - G.x, z - G.z
    local aside = dx * math.cos(G.yaw) - dz * math.sin(G.yaw)
    return math.abs(aside) < 12
end

--- the samples at which unloader v is beyond the edge of the field, not at the gate
local function overTheEdge(r, v)
    local out = {}
    for i, s in ipairs(v.samples) do
        if beyondEdge(r, s.x, s.z) > 3 and not atTheGate(r, s.x, s.z) then out[#out + 1] = i end
    end
    return out
end

TestHeadland = {}

-- Scenario: As wide as the rigs need to turn
function TestHeadland:testAsManyRoundsAsTheRigsNeed()
    -- (worked out here, not known from before: team.Headland keeps what it found)
    Headland.forget()
    local field = { width = WIDTH, strip = STRIP }
    local function chopper(p) return Vehicles.chopper(p, { headerWidth = WIDTH }) end
    local function rounds(tractor, trailer)
        return Headland.rounds(field, chopper, { function(p) return Vehicles.rig(p, { tractor = tractor, trailer = trailer }) end })
    end
    lu.assertEquals(rounds("fendt1050", "cargos750"), 3)
    lu.assertEquals(rounds("axion960", "cargos750"), 4)
    lu.assertEquals(rounds("fendt1050", "cargos760"), 4)
    lu.assertEquals(rounds("axion960", "cargos760"), 4)
end

-- Scenario: The crew sets off soon
--- what was worked out is kept for the rest of the game: rigs made alike again (in the game each one's tractor is a table of
--- its own) get the same answer at once, two of them in one crew are worked out once; another rig, header or strip anew
function TestHeadland:testTheRoundsAreKept()
    local Thinking = require("team.Thinking")
    Headland.forget()
    --- rounds, and the units of team.Thinking it took
    local function rounds(rigs, width, strip)
        local makes = {}
        for i, r in ipairs(rigs) do
            -- (the tractor's numbers in a table of its own, as the game has them)
            local tractor = {}
            for k, v in pairs(Vehicles.TRACTORS[r[1]]) do tractor[k] = v end
            makes[i] = function(p) return Vehicles.rig(p, { tractor = tractor, trailer = r[2] }) end
        end
        local thinking = Thinking.new()
        local job = thinking:start(function()
            return Headland.rounds({ width = width or WIDTH, strip = strip or STRIP },
                    function(p) return Vehicles.chopper(p, { headerWidth = width or WIDTH }) end, makes)
        end)
        while not job.done do thinking:run(1 / 60) end
        return job.result[1], job.units
    end
    local fendt, axion = { "fendt1050", "cargos750" }, { "axion960", "cargos750" }
    local n, first = rounds({ fendt, fendt })
    lu.assertEquals(n, 3)
    local _, one = rounds({ fendt })
    lu.assertEquals(one, 0)
    Headland.forget()
    _, one = rounds({ fendt })
    lu.assertEquals(first, one)
    -- another rig, another header, another strip: worked out
    for _, again in ipairs({ { { axion }, nil, nil, 4 }, { { fendt }, 9, nil }, { { fendt }, nil, 6 } }) do
        local m, units = rounds(again[1], again[2], again[3])
        if again[4] then lu.assertEquals(m, again[4]) end
        lu.assertTrue(units > 1000, units)
        local m2, units2 = rounds(again[1], again[2], again[3])
        lu.assertEquals({ m2, units2 }, { m, 0 })
    end
end

-- Scenario: In by the gate
function TestHeadland:testInByTheGate()
    local r = whole(120, 130, "left")
    assertClean(r)
    local H, G = named(r, "H"), r.field.gate
    -- the chopper sets off at the gate, in a bend onto the outermost lane, and cuts from there on
    local first = H.samples[1]
    lu.assertTrue(math.sqrt((first.x - G.x) ^ 2 + (first.z - G.z) ^ 2) < 25, "the chopper begins at " .. first.x .. ", " .. first.z)
    local cutting
    for _, s in ipairs(H.samples) do
        if s.row == 1 and (s.cutTo or 0) > 25 then cutting = s; break end
    end
    lu.assertNotNil(cutting, "the chopper never cut the first row")
    lu.assertTrue(math.abs(math.cos(cutting.yaw - (G.yaw - math.pi / 2))) > 0.99, "not along the gate's side")
    -- its unloaders come in after it, through the gate
    for _, v in ipairs(unloaders(r)) do
        local s = v.samples[1]
        lu.assertTrue(beyondEdge(r, s.x, s.z) < 1 or atTheGate(r, s.x, s.z), v.name .. " begins off the field")
    end
end

-- Scenario: A whole field from nothing cut
function TestHeadland:testAWholeField()
    for _, f in ipairs({ { 120, 130, "left" }, { 120, 130, "near" }, { 120, 200, "left" }, { 120, 200, "near" } }) do
        local r = whole(f[1], f[2], f[3])
        assertClean(r, table.concat(f, " "))
        assertNoUnloaderReverses(r)
        lu.assertEquals(r.field.rounds, 3)
    end
end

-- Scenario: Other rigs
function TestHeadland:testOtherRigs()
    local r = whole(120, 130, "left", { tractor = "axion960", trailer = "cargos760" })
    assertClean(r)
    assertNoUnloaderReverses(r)
    lu.assertEquals(r.field.rounds, 4)
end

-- Scenario: The bed after the headland
function TestHeadland:testTheBedAfterTheHeadland()
    local r = whole(120, 200, "left", { pattern = "bed" })
    assertClean(r)
    for _, p in ipairs(r.field.passes) do
        if p.round > r.field.rounds then lu.assertTrue(math.abs(math.sin(p.yaw)) < 0.1, "a pass across the field") end
    end
end

-- Scenario: Behind the chopper in the first round, beside it from the second one on
function TestHeadland:testBehindThenBeside()
    local r = whole(120, 130, "left")
    local H = named(r, "H")
    local seen = { 0, 0 }
    for i, h in ipairs(H.samples) do
        local round = roundOf(r, h.row)
        -- (from the second row on: into the first one it comes in by the gate, testInByTheGate)
        if round and round <= 2 and h.row > 1 and (h.cutTo or 0) > 30 and h.speed > 0.5 then
            local fx, fz = math.sin(h.yaw), math.cos(h.yaw)
            for _, v in ipairs(unloaders(r)) do
                local s = v.samples[i]
                if s.pipe and s.pipe.job == "pipe" and s.pipe.reached then
                    local dx, dz = s.x - h.x, s.z - h.z
                    local along, left = dx * fx + dz * fz, dx * fz - dz * fx
                    if round == 1 then
                        -- (behind it; before a corner out on the grass beside its way, features/headland.feature)
                        lu.assertTrue(along < -H.dims.bodyRear and math.abs(left) < H.dims.headerWidth / 2 + 3,
                                string.format("%s not behind the chopper at t=%.1f (%.1f along, %.1f aside)", v.name, h.t, along, left))
                    else
                        -- (on the harvested side: the maize is on the chopper's right)
                        lu.assertTrue(left > 4 and math.abs(along) < 8,
                                string.format("%s not beside the chopper at t=%.1f (%.1f along, %.1f aside)", v.name, h.t, along, left))
                    end
                    seen[round] = seen[round] + 1
                end
            end
        end
    end
    lu.assertTrue(seen[1] > 0 and seen[2] > 0, "seen " .. seen[1] .. ", " .. seen[2])
end

-- Scenario: The corner with no room behind it
function TestHeadland:testTheCorner()
    local r = whole(120, 130, "left")
    local H = named(r, "H")
    local rounds = r.field.rounds
    -- in the headland's rounds the chopper backs up once at each corner, about 9 m, and never stands long there
    local backs, from, stood, standsFrom, lastRow = {}, nil, 0, nil, nil
    for i, h in ipairs(H.samples) do
        -- (between two rows the chopper's samples have no row: the last one it harvested in)
        lastRow = h.row or lastRow
        local round = roundOf(r, lastRow)
        if h.speed < -0.05 and not from then from = h end
        if h.speed >= -0.05 and from then
            local m = math.sqrt((h.x - from.x) ^ 2 + (h.z - from.z) ^ 2)
            backs[#backs + 1] = { m = m, round = round, t = from.t }
            from = nil
        end
        if round and round <= rounds and math.abs(h.speed) < 0.02 then
            standsFrom = standsFrom or h.t
            stood = math.max(stood, h.t - standsFrom)
        else
            standsFrom = nil
        end
        -- the one at the pipe stands while the chopper backs up (in the headland)
        if from and round and round <= rounds then
            for _, v in ipairs(unloaders(r)) do
                local s = v.samples[i]
                if s.pipe and s.pipe.job == "pipe" then lu.assertTrue(math.abs(s.speed) < 0.3, v.name .. " moves at t=" .. h.t) end
            end
        end
    end
    local inHeadland = 0
    for _, b in ipairs(backs) do
        if b.round and b.round <= rounds then
            inHeadland = inHeadland + 1
            lu.assertTrue(b.m > 6 and b.m < 13, string.format("backs up %.1f m at t=%.1f", b.m, b.t))
        end
    end
    -- (4 corners a round; the first round's last side leads on over cut ground)
    lu.assertTrue(inHeadland >= 4 * rounds - 1 and inHeadland <= 4 * rounds + 1, "backs up " .. inHeadland .. " times")
    lu.assertTrue(stood < 12, string.format("the chopper stands %.1f s on the headland", stood))
end

-- Scenario: Full in the first round
function TestHeadland:testFullInTheFirstRound()
    local r = whole(200, 300, "left", { maxTime = 9000 })
    assertClean(r)
    assertNoUnloaderReverses(r)
    -- the first full one leaves over the edge during the first round
    local H, left = named(r, "H"), nil
    for _, v in ipairs(unloaders(r)) do
        local over = overTheEdge(r, v)
        if over[1] and roundOf(r, H.samples[over[1]].row) == 1 then left = v end
    end
    lu.assertNotNil(left, "nobody left over the edge in the first round")
end

-- Scenario: More than the wagons hold in the first round
function TestHeadland:testMoreThanTheWagonsHoldInTheFirstRound()
    -- (120 x 200: the first round is some 48000 l, a Cargos 750 holds 44500)
    local r = whole(120, 200, "left", { unloaders = 1 })
    assertClean(r)
    assertNoUnloaderReverses(r)
    local A, H = named(r, "A"), named(r, "H")
    local over = overTheEdge(r, A)
    lu.assertTrue(#over > 0, "A never left over the edge")
    lu.assertEquals(roundOf(r, H.samples[over[1]].row), 1)
end

-- Scenario: No way off round the corner inside on the second round
function TestHeadland:testOutOverTheEdgeOnTheSecondRound()
    for _, f in ipairs({ { 160, 220, "far", "fendt930", "cargos760" }, { 230, 180, "left", "axion960", "cargos760" } }) do
        local r = whole(f[1], f[2], f[3], { tractor = f[4], trailer = f[5] })
        assertClean(r, table.concat(f, " "))
        assertNoUnloaderReverses(r)
        local H, seen = named(r, "H"), false
        for _, v in ipairs(unloaders(r)) do
            for _, i in ipairs(overTheEdge(r, v)) do if roundOf(r, H.samples[i].row) == 2 then seen = true end end
        end
        lu.assertTrue(seen, table.concat(f, " ") .. ": nobody left over the edge on the second round")
    end
end

-- Scenario: Nearly full before a corner through the maize
function TestHeadland:testNearlyFullChangesBeforeTheCorner()
    local r = whole(160, 220, "near", { tractor = "axion960", trailer = "cargos760" })
    assertClean(r)
    assertNoUnloaderReverses(r)
end

-- Scenario: One unloader, and three
function TestHeadland:testOneUnloaderAndThree()
    local one, two, three = whole(120, 130, "left", { unloaders = 1 }), whole(120, 130, "left"), whole(120, 130, "left", { unloaders = 3 })
    assertClean(one, "one")
    assertClean(three, "three")
    -- with one the chopper waits for it; the third one comes only when it is needed: no later than with two
    lu.assertTrue(one.time > two.time, string.format("one %.0f s, two %.0f s", one.time, two.time))
    lu.assertTrue(three.time <= two.time + 30, string.format("three %.0f s, two %.0f s", three.time, two.time))
end

-- Scenario: Three unloaders on bigger fields
function TestHeadland:testThreeUnloadersOnBiggerFields()
    for _, f in ipairs({ { 120, 200, "left" }, { 200, 300, "left" } }) do
        local r = whole(f[1], f[2], f[3], { unloaders = 3 })
        assertClean(r, table.concat(f, " ") .. " 3")
        assertNoUnloaderReverses(r)
    end
end

-- Scenario: One that comes back waits outside the gate while the crew comes by
function TestHeadland:testOneThatComesWaitsOutsideTheGate()
    local r = whole(230, 180, "near", { tractor = "axion960", trailer = "cargos750" })
    assertClean(r)
    assertNoUnloaderReverses(r)
end

-- Scenario: A field by a road
function TestHeadland:testByARoad()
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = WIDTH, speed = F.CHOPPER } }
    for i = 1, 2 do
        vehicles[1 + i] = { name = string.char(64 + i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", beside = { of = "H" } }
    end
    local field = { pattern = "spiral", across = 120, length = 130, width = WIDTH, strip = STRIP, roundsCut = 0,
                    litresPerSquareMetre = 10, unload = 60, silo = "Silage-1", at = { x = 1056.25, z = -1464.5, yaw = 0 } }
    local r = Lab.runMany({ network = "networks/savegame3-snapshot.xml", field = field, vehicles = vehicles, maxTime = 9000 },
            { stuckTime = 240 })
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
    lu.assertEquals(r.field.drivenDown, 0)
    lu.assertEquals(#r.metrics.breaches, 0)
    -- the second one came by road from the silo: it was not on the field at the start
    local B, G = named(r, "B"), r.field.gate
    local s = B.samples[1]
    lu.assertTrue(math.sqrt((s.x - G.x) ^ 2 + (s.z - G.z) ^ 2) > 30, "B begins at the gate")
end

--- a field by the road of the network, with open ground round it (OPEN m), the gate where the mod finds it
local function byRoad(across, length, unloaders, z, x)
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = WIDTH, speed = F.CHOPPER } }
    for i = 1, unloaders do
        vehicles[1 + i] = { name = string.char(64 + i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", beside = { of = "H" } }
    end
    local field = { pattern = "spiral", across = across, length = length, width = WIDTH, strip = STRIP, roundsCut = 0,
                    litresPerSquareMetre = 10, unload = 60, silo = "Silage-1", at = { x = x or 1056.25, z = z or -1512, yaw = 0 },
                    openAround = OPEN }
    return Lab.runMany({ network = "networks/savegame3-snapshot.xml", field = field, vehicles = vehicles, maxTime = 9000 },
            { stuckTime = 240 })
end

-- Scenario: Open ground round a field by a road
function TestHeadland:testOpenGroundByARoad()
    for _, f in ipairs({ { 120, 200, 1 }, { 230, 180, 2 } }) do
        local r = byRoad(f[1], f[2], f[3])
        local name = table.concat(f, " ")
        lu.assertEquals(name .. ": " .. table.concat(r.failures, "; "), name .. ": ")
        lu.assertTrue(r.finished, name)
        lu.assertTrue(r.field.harvested >= 0.995, name .. ": harvested " .. r.field.harvested)
        local over = false
        for _, trip in ipairs(r.trips) do if trip.exit then over = true end end
        lu.assertTrue(over, name .. ": nobody left over the edge")
    end
end

-- Scenario: Three unloaders by a road with open ground round the field
function TestHeadland:testThreeUnloadersByARoad()
    local r = byRoad(120, 200, 3)
    local breaches = {}
    for _, b in ipairs(r.metrics.breaches) do
        breaches[#breaches + 1] = string.format("%s at %.0f s: %.2f m < %.2f m behind %s", b.vehicle, b.t, b.gap, b.required, tostring(b.ahead))
    end
    lu.assertEquals(table.concat(breaches, "; "), "")
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
end

-- Scenario: A field over a road is no field by a road
function TestHeadland:testAFieldOverARoad()
    -- (200 x 300 there: a road of the network runs through it; 60 m further on none does)
    local ok, why = pcall(byRoad, 200, 300, 2)
    lu.assertFalse(ok)
    lu.assertStrContains(tostring(why), "the field lies over the road network")
    local r = byRoad(200, 300, 2, -1572, 1116.25)
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.field.harvested >= 0.995)
end

-- Scenario: Out over the edge to the road beside the field
function TestHeadland:testOutOverTheEdgeToTheRoad()
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = WIDTH, speed = F.CHOPPER } }
    for i = 1, 2 do
        vehicles[1 + i] = { name = string.char(64 + i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", beside = { of = "H" } }
    end
    -- (the road of the network runs along its far side only)
    local field = { pattern = "spiral", across = 120, length = 200, width = WIDTH, strip = STRIP, roundsCut = 0,
                    litresPerSquareMetre = 10, unload = 60, silo = "Silage-1", at = { x = 1056.25, z = -1512, yaw = 0 } }
    local r = Lab.runMany({ network = "networks/savegame3-snapshot.xml", field = field, vehicles = vehicles, maxTime = 9000 },
            { stuckTime = 240 })
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
    -- somebody went onto the road elsewhere than by the gate
    local elsewhere = false
    for _, trip in ipairs(r.trips) do if trip.exit then elsewhere = true end end
    lu.assertTrue(elsewhere, "nobody left the field but by the gate")
end
