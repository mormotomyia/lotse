--[[
Which unloader serves a forage harvester, and when is the next one called?

Input per update:
  harvester: { fillRate = m^3/s or litres/s going into the active unloader }
  unloaders: array of { id, fill (0..1), capacity (same unit as fillRate * s), eta (s to reach the
             harvester, nil = unknown), inPosition (true = waiting behind the harvester, ready to take over) }
Output:
  roles[id] = "active" | "approaching" | "standby" | "leaving" | "idle"
  harvesterMustWait = true when nobody can take the crop
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/UnloaderCoordinator.lua")

local P = UnloaderCoordinator.DEFAULTS

local function unloader(id, fill, eta, inPosition)
    return { id = id, fill = fill, capacity = 100, eta = eta, inPosition = inPosition or false }
end

-- 100 units capacity, 1 unit/s: an empty unloader is full after 100 s
local H = { fillRate = 1 }

TestUnloaderCoordinator = {}

function TestUnloaderCoordinator:testFirstEmptyUnloaderBecomesActive()
    local c = UnloaderCoordinator.new()
    local out = c:update(H, { unloader("a", 0, 30) })
    lu.assertEquals(out.roles.a, "active")
    lu.assertFalse(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testPicksTheFastestNotTheFirst()
    local c = UnloaderCoordinator.new()
    local out = c:update(H, { unloader("far", 0, 120), unloader("near", 0, 15) })
    lu.assertEquals(out.roles.near, "active")
    -- "far" needs 120 s, longer than the 100 s until "near" is full: it is the replacement and starts at once
    lu.assertEquals(out.roles.far, "approaching")
end

function TestUnloaderCoordinator:testIgnoresUnloadersThatAreNotEmpty()
    local c = UnloaderCoordinator.new()
    local out = c:update(H, { unloader("loaded", 0.5, 5), unloader("empty", 0, 50) })
    lu.assertEquals(out.roles.empty, "active")
    lu.assertEquals(out.roles.loaded, "idle")
end

function TestUnloaderCoordinator:testUnknownEtaOnlyWhenNothingElse()
    local c = UnloaderCoordinator.new()
    local out = c:update(H, { unloader("unknown", 0, nil), unloader("known", 0, 200) })
    lu.assertEquals(out.roles.known, "active")
    c = UnloaderCoordinator.new()
    out = c:update(H, { unloader("unknown", 0, nil) })
    lu.assertEquals(out.roles.unknown, "active")
end

function TestUnloaderCoordinator:testNoUnloaderMeansHarvesterWaits()
    local c = UnloaderCoordinator.new()
    local out = c:update(H, {})
    lu.assertTrue(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testNextIsNotCalledTooEarly()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30) })
    -- a has 50 s left until full; b needs 30 s + buffer: not yet
    local out = c:update(H, { unloader("a", 0.5, 0), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.b, "idle")
end

function TestUnloaderCoordinator:testNextIsCalledSoItArrivesWhenActiveIsFull()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30) })
    -- a has 30 s left; b needs 30 s (+ buffer): call it now
    local out = c:update(H, { unloader("a", 0.7, 0), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.a, "active")
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testCallsTheFastestReplacement()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    local out = c:update(H, { unloader("a", 0.6, 0), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    -- 40 s left: "slow" (60 s) would already be late, "quick" (20 s) not due yet,
    -- but the plan is built for the fastest one, so nobody is called yet
    lu.assertEquals(out.roles.quick, "idle")
    out = c:update(H, { unloader("a", 0.78, 0), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    lu.assertEquals(out.roles.quick, "approaching")
    lu.assertEquals(out.roles.slow, "idle")
end

function TestUnloaderCoordinator:testArrivedReplacementWaitsInStandby()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30) })
    c:update(H, { unloader("a", 0.75, 0), unloader("b", 0, 30) })
    local out = c:update(H, { unloader("a", 0.9, 0), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.b, "standby")
    lu.assertEquals(out.roles.a, "active")
end

function TestUnloaderCoordinator:testHandoverWhenActiveIsFull()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30) })
    c:update(H, { unloader("a", 0.75, 0), unloader("b", 0, 30) })
    c:update(H, { unloader("a", 0.9, 0), unloader("b", 0, 0, true) })
    local out = c:update(H, { unloader("a", P.fullFill, 0), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertEquals(out.roles.b, "active")
    lu.assertFalse(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testFullWithoutReplacementStopsHarvester()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10) })
    local out = c:update(H, { unloader("a", P.fullFill, 0) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertTrue(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testLeavingUnloaderIsAvailableAgainWhenEmpty()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10) })
    c:update(H, { unloader("a", P.fullFill, 0) })
    local out = c:update(H, { unloader("a", 0.5, 100) })    -- still unloading somewhere
    lu.assertEquals(out.roles.a, "leaving")
    out = c:update(H, { unloader("a", 0, 100) })             -- empty again
    lu.assertEquals(out.roles.a, "active")
    lu.assertFalse(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testWithoutFillRateCallsAtFallbackFill()
    local c = UnloaderCoordinator.new()
    local noRate = { fillRate = 0 }
    c:update(noRate, { unloader("a", 0, 10), unloader("b", 0, 30) })
    local out = c:update(noRate, { unloader("a", P.fallbackCallFill - 0.01, 0), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.b, "idle")
    out = c:update(noRate, { unloader("a", P.fallbackCallFill, 0), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testVanishedUnloaderIsForgotten()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 20) })
    local out = c:update(H, { unloader("b", 0, 20) })        -- a was sold / switched to another job
    lu.assertEquals(out.roles.b, "active")
    lu.assertNil(out.roles.a)
end

function TestUnloaderCoordinator:testOnlyOneReplacementIsCalled()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30), unloader("c", 0, 31) })
    local out = c:update(H, { unloader("a", 0.8, 0), unloader("b", 0, 30), unloader("c", 0, 31) })
    lu.assertEquals(out.roles.b, "approaching")
    lu.assertEquals(out.roles.c, "idle")
end
