--[[
Lesson 5, the sixth part: the full one unloads and comes back (features/silo_trips.feature). team.Round works out the
ways (tests/test_round.lua), team.RowTeam when and where to; the lab judges what lands in which wagon and who drives where.
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")
local drive, assertAllInTheWagons = F.drive, F.assertAllInTheWagons

local function spiral(side, more) return drive("spiral", 120, 130, side or "near", more, 2500) end
local function bed(side, more) return drive("bed", 45, 260, side or "near", more, 2500) end

--- the sample at which a wagon is empty again for the n-th time, and the next one at which it gets maize
local function trip(samples, n)
    local had, empty = false, nil
    for i, s in ipairs(samples) do
        if empty then
            if s.pipe.fill > 0 then return empty, i end
        elseif s.pipe.fill > 0 then
            had = true
        elseif had then
            n, had = (n or 1) - 1, false
            if n == 0 then empty = i end
        end
    end
    return empty
end

local function distance(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

TestSiloTrips = {}

function TestSiloTrips:testTheFullOneComesBackEmpty()
    local r = bed()
    assertAllInTheWagons(r)
    local empty, again = trip(r.vehicles[2].samples)
    lu.assertNotNil(empty, "A never unloaded")
    lu.assertNotNil(again, "A never took over again")
    -- when it takes over the other one is at least 80 % full
    lu.assertTrue(r.vehicles[3].samples[again].pipe.fill > 0.8, r.vehicles[3].samples[again].pipe.fill)
end

function TestSiloTrips:testItWaitsWhereTheCrewWillComeBy()
    local r = spiral()
    local a, b, h = r.vehicles[2].samples, r.vehicles[3].samples, r.vehicles[1].samples
    local empty = trip(a)
    lu.assertNotNil(empty, "A never unloaded")
    local near, row, corners, last = nil, nil, 0, nil
    for i = empty, #a do
        if h[i].row and h[i].row ~= last then
            if last then corners = corners + 1 end
            last = h[i].row
        end
        if distance(a[i], b[i]) < 25 then near, row = i, last; break end
    end
    lu.assertNotNil(near, "A never came up behind B")
    lu.assertNotNil(row)
    lu.assertTrue(corners <= 3, corners .. " corners until it was there")
    -- it stood there waiting: not longer behind the crew than one corner
    local stood = false
    for i = empty + 50, near + 100 do if a[i] and math.abs(a[i].speed) < 0.05 then stood = true end end
    lu.assertTrue(stood, "it never waited for the crew")
end

function TestSiloTrips:testNotNeededItStaysInTheYard()
    -- a field of not quite two wagons
    local r = drive("bed", 45, 170, "near")
    assertAllInTheWagons(r)
    local a = r.vehicles[2]
    lu.assertEquals(a.metrics.beside.trips, 1)
    lu.assertEquals(a.metrics.beside.fill, 0)
    local e, G = a.samples[#a.samples], r.field.gate
    lu.assertTrue((e.x - G.x) * math.sin(G.yaw) + (e.z - G.z) * math.cos(G.yaw) > 70)
end

function TestSiloTrips:testAFieldOfMoreThanTwoWagons()
    assertAllInTheWagons(spiral())
end

function TestSiloTrips:testABedOfMoreThanTwoWagons()
    assertAllInTheWagons(bed())
end

function TestSiloTrips:testTheNextOneIsNotBackYet()
    -- (on the bed it is back in time after 200 s: it sets off before the chopper stands, team.Alone)
    for name, r in pairs({ bed = bed("near", { unload = 320 }), spiral = spiral("near", { unload = 200 }) }) do
        assertAllInTheWagons(r, name)
        -- B is full and gone while A is not back: it is off at once, the chopper stands
        local b = r.vehicles[3].samples
        local full
        for i, s in ipairs(b) do if s.pipe.fill > 0.95 then full = i end; if full and s.pipe.fill < 0.5 then break end end
        lu.assertNotNil(full, name)
        local waited = 0
        for i = 2, 3 do waited = waited + r.vehicles[i].metrics.beside.waited end
        lu.assertTrue(waited > 20, name .. " waited " .. waited)
    end
end

function TestSiloTrips:testThePlacesAreWorkedOutAgain()
    assertAllInTheWagons(bed("near", { expected = 10 / 1.11 }), "bed")
    assertAllInTheWagons(spiral("near", { expected = 10 / 1.11 }), "spiral")
    assertAllInTheWagons(spiral("near", { expected = 10 / 0.9 }), "less than reckoned with")
end

function TestSiloTrips:testOneUnloaderAlone()
    assertAllInTheWagons(bed("near", { unloaders = 1 }), "bed")
    assertAllInTheWagons(spiral("near", { unloaders = 1 }), "spiral")
end

function TestSiloTrips:testTheGateOnAnySide()
    for _, side in ipairs({ "near", "far", "left", "right" }) do
        assertAllInTheWagons(bed(side), "bed " .. side)
        assertAllInTheWagons(spiral(side), "spiral " .. side)
    end
end

function TestSiloTrips:testOneOutAndOneInAtTheSameTime()
    -- long unloading, so the chopper is out of wagons and they meet; three of them
    assertAllInTheWagons(drive("bed", 90, 300, "near", { unload = 120 }, 4000), "two")
    assertAllInTheWagons(drive("bed", 90, 300, "near", { unload = 120, unloaders = 3 }, 4000), "three")
end

function TestSiloTrips:testARoundedSampleKeepsTheFieldAndThePipe()
    local Lab = require("Lab")
    local s = Lab.compactSample({ t = 1, x = 2, z = 3, yaw = 0, speed = 1, row = 4, cutTo = 12.3456,
                                  gap = 7.123, requiredGap = 8.456, ahead = 2,
                                  pipe = { x = 1.2345, z = 2, px = 3, pz = 4, fill = 0.12345, reached = true, job = "pipe" } })
    lu.assertEquals({ s.gap, s.requiredGap, s.ahead }, { 7.12, 8.46, 2 })
    lu.assertEquals(s.row, 4)
    lu.assertEquals(s.cutTo, 12.35)
    lu.assertEquals(s.pipe, { x = 1.23, z = 2, px = 3, pz = 4, fill = 0.1235, reached = true, job = "pipe" })
end
