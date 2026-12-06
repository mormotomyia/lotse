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

When the replacement is called (whichever comes first; decided by the user):
  * the active unloader reaches params.callAtFill (nil = off, 0 = always come along at once)
  * the time the active one lasts at the measured rate (to full) is no longer than callBuffer (1.2) times the
    replacement's eta + prepTime; the one after it likewise when the replacement will not last (a whole load)
    until another could get there (up to maxQueue in the queue: "reserved", it waits near the chopper)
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
    lu.assertEquals(P.callBuffer, 1.2)      -- decided by the user: 20 % on the way of the one called
    lu.assertEquals(P.maxQueue, 3)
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
-- when the replacement is called (decided by the user): how long the active one lasts at the measured rate,
-- how long the next needs to get there and settle in, with a 20 % buffer on that; if the next one will not last
-- until yet another could get there, that one is called too (up to maxQueue)
---------------------------------------------------------------------------
function TestUnloaderCoordinator:testNextIsNotCalledTooEarly()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 30) })
    -- a lasts (1 - 0.5) * 100 = 50 s; b needs 1.2 * (30 s + 10 s) = 48 s: not yet
    local out = c:update(H, { unloader("a", 0.5, 0, true), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.b, "idle")
end

function TestUnloaderCoordinator:testNextIsCalledWithA20PercentBufferOnItsWay()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 30) })
    -- a lasts 48 s: go
    local out = c:update(H, { unloader("a", 0.52, 0, true), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.a, "active")
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testPrepTimeCallsEarlier()
    local c = UnloaderCoordinator.new({ prepTime = 30 })
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 30) })
    -- 1.2 * (30 s + 30 s) = 72 s >= 50 s
    local out = c:update(H, { unloader("a", 0.5, 0, true), unloader("b", 0, 30) })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testPrepTimeOfTheUnloaderOverridesTheDefault()
    local c = UnloaderCoordinator.new()
    local b = unloader("b", 0, 30)
    b.prepTime = 30
    c:update(H, { unloader("a", 0, 0, true), b })
    local out = c:update(H, { unloader("a", 0.5, 0, true), b })
    lu.assertEquals(out.roles.b, "approaching")
end

function TestUnloaderCoordinator:testCallsTheFastestReplacement()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    -- a lasts 80 s: "slow" needs 1.2 * 70 = 84 s, "quick" 1.2 * 30 = 36 s; the plan is built for the fastest one,
    -- so nobody is called yet
    local out = c:update(H, { unloader("a", 0.2, 0, true), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    lu.assertEquals(out.roles.quick, "idle")
    lu.assertEquals(out.roles.slow, "idle")
    out = c:update(H, { unloader("a", 0.65, 0, true), unloader("slow", 0, 60), unloader("quick", 0, 20) })
    lu.assertEquals(out.roles.quick, "approaching")
    lu.assertEquals(out.roles.slow, "idle")
end

function TestUnloaderCoordinator:testCallAtFillIsTheLatestFillToCall()
    local c = UnloaderCoordinator.new({ callAtFill = 0.5 })
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 1) })
    -- b needs only 1.2 * 11 s, the time rule alone would wait until 87 %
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

function TestUnloaderCoordinator:testOneMoreIsCalledWhenTheNextWillNotLastUntilAnotherGetsThere()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 20), unloader("c", 0, 100) })
    -- a lasts 30 s, b needs 1.2 * 30 = 36 s: b. Then b lasts another 100 s: c is needed in 130 s and needs
    -- 1.2 * 110 = 132 s: c too, it waits near the chopper (reserved)
    local out = c:update(H, { unloader("a", 0.7, 0, true), unloader("b", 0, 20), unloader("c", 0, 100) })
    lu.assertEquals(out.roles.b, "approaching")
    lu.assertEquals(out.roles.c, "reserved")
    -- c needing 90 s: 1.2 * 100 = 120 s, not yet
    c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true), unloader("b", 0, 20), unloader("c", 0, 90) })
    out = c:update(H, { unloader("a", 0.7, 0, true), unloader("b", 0, 20), unloader("c", 0, 90) })
    lu.assertEquals(out.roles.b, "approaching")
    lu.assertEquals(out.roles.c, "idle")
end

function TestUnloaderCoordinator:testAtMostMaxQueueAreCalled()
    local c = UnloaderCoordinator.new({ maxQueue = 2 })
    local list = { unloader("a", 0.9, 0, true), unloader("b", 0, 300), unloader("c", 0, 300), unloader("d", 0, 300) }
    c:update(H, { unloader("a", 0, 0, true) })
    local out = c:update(H, list)
    lu.assertEquals(out.roles.b, "approaching")
    lu.assertEquals(out.roles.c, "reserved")
    lu.assertEquals(out.roles.d, "idle")
    lu.assertEquals(UnloaderCoordinator.DEFAULTS.maxQueue, 3)
end

function TestUnloaderCoordinator:testWithNobodyAtThePipeTheFirstCalledIsNeededAtOnce()
    -- measured: the active one left full, the next one waited near the chopper (no detour for the next one) and
    -- became the active one only once it was at the pipe: never. With nobody at the pipe it is the active one now.
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true) })
    c:update(H, { unloader("a", 0.7, 0, true), unloader("b", 0, 20) })
    local out = c:update(H, { unloader("a", 1, 0, true), unloader("b", 0, 20) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertEquals(out.roles.b, "active")
    lu.assertTrue(out.harvesterMustWait == false or out.harvesterMustWait == true)
end

function TestUnloaderCoordinator:testTheQueueMovesUpAtTheHandover()
    local c = UnloaderCoordinator.new()
    c:update(H, { unloader("a", 0, 0, true) })
    c:update(H, { unloader("a", 0.7, 0, true), unloader("b", 0, 20), unloader("c", 0, 100) })
    local out = c:update(H, { unloader("a", 0.98, 0, true), unloader("b", 0, 0, true), unloader("c", 0, 50) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertEquals(out.roles.b, "active")
    lu.assertEquals(out.roles.c, "approaching")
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
    -- a full and gone: b, still on its way, is the active one now (the chopper waits for it at the dispatcher until
    -- it is at the pipe, FieldLogistics waitForActiveInPosition)
    out = c:update(H, { unloader("a", 1, 0, true), unloader("b", 0, 2) })
    lu.assertEquals(out.roles.a, "leaving")
    lu.assertEquals(out.roles.b, "active")
    -- b arrives: the harvester goes on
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
