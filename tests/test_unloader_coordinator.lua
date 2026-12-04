--[[
Which unloader serves a forage harvester, and when is the next one called?

Input per update:
  harvester: { fillRate = litres/s going into the active unloader (measured, see FillRateEstimator) }
  unloaders: array of { id, fill (0..1), capacity (same unit as fillRate * s), eta (s to reach the
             harvester, nil = unknown), inPosition (true = behind the harvester, within reach of the pipe),
             prepTime (optional, s to catch up and settle in; default params.prepTime) }
Output:
  roles[id] = "active" | "approaching" | "standby" | "leaving" | "idle"
  harvesterSpeedFactor = 0..1 (1 full speed, 0 stop)
  harvesterMustWait = (harvesterSpeedFactor == 0)

When the replacement is called (whichever comes first):
  * the active unloader reaches params.callAtFill (nil = off, 0 = always come along at once)
  * assuming the yield doubles (yieldSafetyFactor), the time until only `reserve` is left is no longer
    than the replacement's eta + prepTime
  * without a known fill rate: at fallbackCallFill
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/UnloaderCoordinator.lua")

local P = UnloaderCoordinator.DEFAULTS

local function unloader(id, fill, eta, inPosition)
    return { id = id, fill = fill, capacity = 100, eta = eta, inPosition = inPosition or false }
end

-- 100 units capacity, 1 unit/s. With the defaults (yield may double, 10 % reserve) the time until the
-- reserve is reached is (0.9 - fill) * 100 / 2 = (0.9 - fill) * 50 s.
local H = { fillRate = 1 }

TestUnloaderCoordinator = {}

function TestUnloaderCoordinator:testDefaults()
    lu.assertEquals(P.reserve, 0.10)
    lu.assertEquals(P.yieldSafetyFactor, 2)
    lu.assertEquals(P.prepTime, 10)
    lu.assertEquals(P.handoverFill, 0.98)
    lu.assertNil(P.callAtFill)
end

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
    -- "far" needs 120 s + 10 s, longer than the 45 s until "near" reaches the reserve: it starts at once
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
    lu.assertEquals(out.harvesterSpeedFactor, 0)
end

---------------------------------------------------------------------------
-- when the replacement is called
---------------------------------------------------------------------------
function TestUnloaderCoordinator:testNextIsNotCalledTooEarly()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 10) })
    -- (90 % - 45 %) * 50 = 22.5 s to the reserve; b needs 10 s + 10 s: not yet
    local out = c:update(H, { unloader("a", 0.45, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.b, "idle")
end

function TestUnloaderCoordinator:testNextIsCalledWhenTheYieldCouldDoubleBeforeItArrives()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 10) })
    -- (90 % - 55 %) * 50 = 17.5 s to the reserve; b needs 10 s + 10 s: go
    local out = c:update(H, { unloader("a", 0.55, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.a, "active")
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testYieldSafetyFactorCanBeSet()
    local c = UnloaderCoordinator.new({ yieldSafetyFactor = 1 })
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 10) })
    -- at the measured yield: (90 % - 55 %) * 100 = 35 s, b needs 20 s: not yet
    local out = c:update(H, { unloader("a", 0.55, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.b, "idle")
    out = c:update(H, { unloader("a", 0.75, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testReserveCanBeSet()
    local c = UnloaderCoordinator.new({ yieldSafetyFactor = 1, prepTime = 0, reserve = 0 })
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 10) })
    -- no reserve: 15 s until full, b needs 10 s
    local out = c:update(H, { unloader("a", 0.85, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.b, "idle")
    -- default 10 % reserve: 5 s until the reserve, b needs 10 s
    c = UnloaderCoordinator.new({ yieldSafetyFactor = 1, prepTime = 0 })
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 10) })
    out = c:update(H, { unloader("a", 0.85, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testPrepTimeCallsEarlier()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 10) })
    -- 35 s to the reserve, b needs 10 s + 10 s: not yet
    local out = c:update(H, { unloader("a", 0.2, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.b, "idle")
    c = UnloaderCoordinator.new({ prepTime = 30 })
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 10) })
    out = c:update(H, { unloader("a", 0.2, 0, true), unloader("b", 0, 10) })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testPrepTimeOfTheUnloaderOverridesTheDefault()
    local c = UnloaderCoordinator.new()
    local b = unloader("b", 0, 10)
    b.prepTime = 30
    c:update(H, { unloader("a", 0, 0, true), b })
    local out = c:update(H, { unloader("a", 0.2, 0, true), b })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testCallsTheFastestReplacement()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    -- 35 s to the reserve: "slow" (60 s + 10 s) would already be late, "quick" (20 s + 10 s) not due yet,
    -- but the plan is built for the fastest one, so nobody is called yet
    local out = c:update(H, { unloader("a", 0.2, 0, true), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    lu.assertEquals(out.roles.quick, "idle")
    lu.assertEquals(out.roles.slow, "idle")
    out = c:update(H, { unloader("a", 0.5, 0, true), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    lu.assertEquals(out.roles.quick, "approaching")
    lu.assertEquals(out.roles.slow, "idle")
end

function TestUnloaderCoordinator:testCallAtFillIsTheLatestFillToCall()
    local c = UnloaderCoordinator.new({ callAtFill = 0.5 })
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 1) })
    -- b needs only 1 s + 10 s, the yield rule alone would wait until 68 %
    local out = c:update(H, { unloader("a", 0.49, 0, true), unloader("b", 0, 1) })
    lu.assertEquals(out.roles.b, "idle")
    out = c:update(H, { unloader("a", 0.5, 0, true), unloader("b", 0, 1) })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testCallAtFillZeroBringsTheSecondAlongAtOnce()
    local c = UnloaderCoordinator.new({ callAtFill = 0 })
    local out = c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 1) })
    lu.assertEquals(out.roles.a, "active")
    lu.assertEquals(out.roles.b, "approaching")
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

function TestUnloaderCoordinator:testOnlyOneReplacementIsCalled()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30), unloader("c", 0, 31) })
    local out = c:update(H, { unloader("a", 0.8, 0), unloader("b", 0, 30), unloader("c", 0, 31) })
    lu.assertEquals(out.roles.b, "approaching")
    lu.assertEquals(out.roles.c, "idle")
end

---------------------------------------------------------------------------
-- waiting and handover
---------------------------------------------------------------------------
function TestUnloaderCoordinator:testArrivedReplacementWaitsInStandby()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30) })
    c:update(H, { unloader("a", 0.75, 0), unloader("b", 0, 30) })
    local out = c:update(H, { unloader("a", 0.9, 0), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.b, "standby")
    lu.assertEquals(out.roles.a, "active")
    out = c:update(H, { unloader("a", 0.97, 0), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.b, "standby")
    lu.assertEquals(out.roles.a, "active")
end

function TestUnloaderCoordinator:testHandoverAtHandoverFillWhenNextIsInPosition()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 30) })
    c:update(H, { unloader("a", 0.75, 0), unloader("b", 0, 30) })
    c:update(H, { unloader("a", 0.9, 0), unloader("b", 0, 0, true) })
    local out = c:update(H, { unloader("a", P.handoverFill, 0), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertEquals(out.roles.b, "active")
    lu.assertFalse(out.harvesterMustWait)
    lu.assertEquals(out.harvesterSpeedFactor, 1)
end

function TestUnloaderCoordinator:testUncalledUnloaderInPositionTakesOverInTheSameUpdate()
    local c = UnloaderCoordinator.new()
    -- b waits behind the harvester but was not needed yet (45 s to the reserve, b needs 0 s + 10 s)
    local out = c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.b, "idle")
    out = c:update(H, { unloader("a", P.handoverFill, 0, true), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertEquals(out.roles.b, "active")
end

function TestUnloaderCoordinator:testWithoutReplacementInPositionActiveStaysUntilFull()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 30) })
    local out = c:update(H, { unloader("a", 0.75, 0, true), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.b, "approaching")
    out = c:update(H, { unloader("a", 0.99, 0, true), unloader("b", 0, 5) })
    lu.assertEquals(out.roles.a, "active")
    lu.assertEquals(out.roles.b, "approaching")
    out = c:update(H, { unloader("a", 1, 0, true), unloader("b", 0, 2) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertEquals(out.roles.b, "approaching")
    lu.assertTrue(out.harvesterMustWait)
    -- b arrives: it takes over and the harvester goes on
    out = c:update(H, { unloader("a", 1, 50), unloader("b", 0, 0, true) })
    lu.assertEquals(out.roles.b, "active")
    lu.assertEquals(out.harvesterSpeedFactor, 1)
end

function TestUnloaderCoordinator:testFullWithoutReplacementStopsHarvester()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10) })
    local out = c:update(H, { unloader("a", 0.99, 0) })
    lu.assertEquals(out.roles.a, "active")
    out = c:update(H, { unloader("a", 1, 0) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertTrue(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testLeavingUnloaderIsAvailableAgainWhenEmpty()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10) })
    c:update(H, { unloader("a", 1, 0) })
    local out = c:update(H, { unloader("a", 0.5, 100) })    -- still unloading somewhere
    lu.assertEquals(out.roles.a, "leaving")
    out = c:update(H, { unloader("a", 0, 100) })             -- empty again
    lu.assertEquals(out.roles.a, "active")
    lu.assertFalse(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testVanishedUnloaderIsForgotten()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 10), unloader("b", 0, 20) })
    local out = c:update(H, { unloader("b", 0, 20) })        -- a was sold / switched to another job
    lu.assertEquals(out.roles.b, "active")
    lu.assertNil(out.roles.a)
end

---------------------------------------------------------------------------
-- harvester speed
---------------------------------------------------------------------------
function TestUnloaderCoordinator:testHarvesterAtFullSpeedNormally()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true) })
    local out = c:update(H, { unloader("a", 0.5, 0, true) })
    lu.assertEquals(out.harvesterSpeedFactor, 1)
    lu.assertFalse(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testWithoutReplacementSlowDownFrom98To100Percent()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true) })
    lu.assertEquals(c:update(H, { unloader("a", 0.97, 0, true) }).harvesterSpeedFactor, 1)
    lu.assertEquals(c:update(H, { unloader("a", 0.98, 0, true) }).harvesterSpeedFactor, 1)
    local out = c:update(H, { unloader("a", 0.99, 0, true) })
    lu.assertAlmostEquals(out.harvesterSpeedFactor, 0.5, 1e-9)
    lu.assertFalse(out.harvesterMustWait)
    out = c:update(H, { unloader("a", 1, 0, true) })
    lu.assertEquals(out.harvesterSpeedFactor, 0)
    lu.assertTrue(out.harvesterMustWait)
end

function TestUnloaderCoordinator:testApproachingReplacementDoesNotPreventSlowingDown()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 60) })
    local out = c:update(H, { unloader("a", 0.99, 0, true), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.b, "approaching")
    lu.assertAlmostEquals(out.harvesterSpeedFactor, 0.5, 1e-9)
end
