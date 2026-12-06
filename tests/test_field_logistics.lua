--[[
FieldLogistics: one pool of unloaders for several choppers on one field, and where idle unloaders wait.

Dispatcher input per update:
  choppers:  array of { id, fillRate (l/s, measured), finished, x, z, dirX, dirZ, speed (m/s) }
  unloaders: array of { id, fill (0..1), capacity (l), available (empty and free; nil = fill <= emptyFill),
             eta (s; a number, a table eta[chopperId] or a function eta(chopperId)),
             inPosition (within reach of the pipe of the chopper it serves), prepTime (optional) }
Output:
  choppers[id]  = { activeId, nextId, speedFactor (0..1), mustWait, secondsToReserve, finished }
  unloaders[id] = { role = "active" | "standby" | "approaching" | "leaving" | "idle", chopperId }

Set the environment variable FIELD_LOGISTICS_REPORT=1 to print the waiting shares of the event simulation.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/UnloaderCoordinator.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/FieldLogistics.lua")

-- 100 l capacity, 1 l/s. With the defaults (yield may double, 10 % reserve) the time until the reserve
-- is reached is (0.9 - fill) * 50 s; a replacement is called when that is <= its eta + 10 s.
local function chopper(id, extra)
    local c = { id = id, fillRate = 1, finished = false, x = 0, z = 0 }
    for k, v in pairs(extra or {}) do
        c[k] = v
    end
    return c
end

local function unloader(id, fill, eta, extra)
    local u = { id = id, fill = fill, capacity = 100, eta = eta }
    for k, v in pairs(extra or {}) do
        u[k] = v
    end
    return u
end

TestFieldLogisticsDispatcher = {}

function TestFieldLogisticsDispatcher:testEveryChopperGetsItsFastestUnloader()
    local fl = FieldLogistics.new()
    local out = fl:update({ chopper("a"), chopper("b") }, {
        unloader("u1", 0, { a = 10, b = 50 }),
        unloader("u2", 0, { a = 20, b = 15 }),
    })
    lu.assertEquals(out.choppers.a.activeId, "u1")
    lu.assertEquals(out.choppers.b.activeId, "u2")
    lu.assertEquals(out.unloaders.u1.role, "active")
    lu.assertEquals(out.unloaders.u1.chopperId, "a")
    lu.assertEquals(out.unloaders.u2.chopperId, "b")
end

function TestFieldLogisticsDispatcher:testEtaMayBeANumberOrAFunction()
    local fl = FieldLogistics.new()
    local out = fl:update({ chopper("a") }, {
        unloader("far", 0, 30),
        unloader("near", 0, function(chopperId) return chopperId == "a" and 5 or 99 end),
    })
    lu.assertEquals(out.choppers.a.activeId, "near")
end

function TestFieldLogisticsDispatcher:testAnUnloaderServesOnlyOneChopper()
    local fl = FieldLogistics.new()
    local list = { unloader("u1", 0, 10) }
    for _ = 1, 3 do
        local out = fl:update({ chopper("a"), chopper("b") }, list)
        local holders = 0
        for _, id in ipairs({ "a", "b" }) do
            local c = out.choppers[id]
            if c.activeId == "u1" or c.nextId == "u1" then
                holders = holders + 1
            end
        end
        lu.assertEquals(holders, 1)
    end
end

function TestFieldLogisticsDispatcher:testAClaimedUnloaderIsNotOfferedToAnotherChopper()
    local fl = FieldLogistics.new()
    -- a takes u1 (its only unloader); b appears later, u1 would be much faster for b
    fl:update({ chopper("a") }, { unloader("u1", 0, { a = 30, b = 1 }) })
    local out = fl:update({ chopper("a"), chopper("b") }, {
        unloader("u1", 0.1, { a = 0, b = 1 }),
        unloader("u2", 0, { a = 5, b = 80 }),
    })
    lu.assertEquals(out.choppers.a.activeId, "u1")
    lu.assertEquals(out.choppers.b.activeId, "u2")
    lu.assertEquals(out.unloaders.u1.chopperId, "a")
end

function TestFieldLogisticsDispatcher:testAThirdUnloaderIsCalledWhenTheSecondWillNotLastAndIsKeptForItsChopper()
    -- decided by the user: if two will not do, the chopper gets a third. a lasts 30 s, u2 (20 s away) is called,
    -- u2 lasts 100 s more: u3 (100 s away, 1.2 * 110 s > 130 s) is called too and waits near a ("reserved")
    local fl = FieldLogistics.new()
    local list = { unloader("u1", 0, 0, { inPosition = true }), unloader("u2", 0, 20), unloader("u3", 0, 100) }
    fl:update({ chopper("a") }, list)
    list[1].fill = 0.7
    local out
    for _ = 1, 5 do
        out = fl:update({ chopper("a") }, list)
    end
    lu.assertEquals(out.unloaders.u2.role, "approaching")
    lu.assertEquals(out.unloaders.u3.role, "reserved")
    lu.assertEquals(out.unloaders.u3.chopperId, "a")
    -- another chopper appearing does not get it
    out = fl:update({ chopper("a"), chopper("b") }, list)
    lu.assertEquals(out.unloaders.u3.chopperId, "a")
    lu.assertNil(out.choppers.b.activeId)
end

-- a's active unloader reaches its reserve first, so a may pick first; b takes the next best.
function TestFieldLogisticsDispatcher:testTheMoreUrgentChopperGetsTheBestUnloader()
    local fl = FieldLogistics.new()
    local function frame(fillA, fillB, poolAvailable)
        return fl:update({ chopper("b"), chopper("a") }, {   -- b first: the input order must not decide
            unloader("A", fillA, { a = 0, b = 100 }),
            unloader("B", fillB, { a = 100, b = 0 }),
            unloader("x", 0, 10, { available = poolAvailable }),
            unloader("y", 0, 30, { available = poolAvailable }),
        })
    end
    local out = frame(0, 0, false)
    lu.assertEquals(out.choppers.a.activeId, "A")
    lu.assertEquals(out.choppers.b.activeId, "B")
    -- a lasts (1 - 0.8) * 100 = 20 s, b 40 s; x (1.2 * (10 s + 10 s) = 24 s) is due for both, y (48 s) for b
    out = frame(0.8, 0.6, true)
    lu.assertTrue(out.choppers.a.secondsToReserve < out.choppers.b.secondsToReserve)
    lu.assertEquals(out.choppers.a.nextId, "x")
    lu.assertEquals(out.choppers.b.nextId, "y")
    lu.assertEquals(out.unloaders.x.role, "approaching")
    lu.assertEquals(out.unloaders.x.chopperId, "a")
    lu.assertEquals(out.unloaders.y.chopperId, "b")
end

function TestFieldLogisticsDispatcher:testUrgencyAlsoWinsTheOtherWayRound()
    local fl = FieldLogistics.new()
    local function frame(fillA, fillB, poolAvailable)
        return fl:update({ chopper("a"), chopper("b") }, {
            unloader("A", fillA, { a = 0, b = 100 }),
            unloader("B", fillB, { a = 100, b = 0 }),
            unloader("x", 0, 10, { available = poolAvailable }),
            unloader("y", 0, 30, { available = poolAvailable }),
        })
    end
    frame(0, 0, false)
    local out = frame(0.6, 0.8, true)
    lu.assertEquals(out.choppers.b.nextId, "x")
    lu.assertEquals(out.choppers.a.nextId, "y")
end

function TestFieldLogisticsDispatcher:testAChopperWithoutUnloaderIsTheMostUrgent()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("A", 0, 0), unloader("x", 0, 10, { available = false }) })
    -- a is due (0.9 - 0.8) * 50 = 5 s; b has nobody at all and takes x first
    local out = fl:update({ chopper("a"), chopper("b") }, { unloader("A", 0.8, 0), unloader("x", 0, 10) })
    lu.assertEquals(out.choppers.b.activeId, "x")
    lu.assertNil(out.choppers.a.nextId)
end

function TestFieldLogisticsDispatcher:testEveryChopperGetsAnUnloaderBeforeAnyGetsASecond()
    local fl = FieldLogistics.new()
    -- lasts 100 s <= 1.2 * (80 s + 10 s): alone, a chopper would call its replacement at once
    local out = fl:update({ chopper("a"), chopper("b"), chopper("c") }, {
        unloader("u1", 0, 80), unloader("u2", 0, 80), unloader("u3", 0, 80), unloader("u4", 0, 80),
    })
    local nexts = 0
    for _, id in ipairs({ "a", "b", "c" }) do
        lu.assertNotNil(out.choppers[id].activeId)
        if out.choppers[id].nextId then
            nexts = nexts + 1
        end
    end
    lu.assertEquals(nexts, 1)
end

function TestFieldLogisticsDispatcher:testLoadedOrBusyUnloadersAreNotSent()
    local fl = FieldLogistics.new()
    local out = fl:update({ chopper("a") }, {
        unloader("loaded", 0.5, 1),
        unloader("busy", 0, 1, { available = false }),
        unloader("loadedButFlaggedFree", 0.5, 1, { available = true }),
        unloader("empty", 0, 50),
    })
    lu.assertEquals(out.choppers.a.activeId, "empty")
    lu.assertEquals(out.unloaders.loaded.role, "idle")
    lu.assertEquals(out.unloaders.busy.role, "idle")
    lu.assertEquals(out.unloaders.loadedButFlaggedFree.role, "idle")
    lu.assertNil(out.unloaders.busy.chopperId)
end

function TestFieldLogisticsDispatcher:testAFullUnloaderLeavesAndIsBackInThePoolWhenEmpty()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("u", 0, 0) })
    local out = fl:update({ chopper("a") }, { unloader("u", 1, 0) })
    lu.assertEquals(out.unloaders.u.role, "leaving")
    lu.assertEquals(out.unloaders.u.chopperId, "a")
    lu.assertNil(out.choppers.a.activeId)
    lu.assertTrue(out.choppers.a.mustWait)
    -- driving to the silo, unloading: not available
    out = fl:update({ chopper("a") }, { unloader("u", 0.3, 200, { available = false }) })
    lu.assertEquals(out.unloaders.u.role, "leaving")
    out = fl:update({ chopper("a") }, { unloader("u", 0, 200, { available = false }) })
    lu.assertEquals(out.unloaders.u.role, "leaving")
    -- empty and on its way back: available again
    out = fl:update({ chopper("a") }, { unloader("u", 0, 150, { available = true }) })
    lu.assertEquals(out.unloaders.u.role, "active")
    lu.assertEquals(out.choppers.a.activeId, "u")
end

function TestFieldLogisticsDispatcher:testAReturningUnloaderGoesToWhicheverChopperNeedsOne()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a"), chopper("b") }, {
        unloader("A", 0, { a = 0, b = 100 }),
        unloader("B", 0, { a = 100, b = 0 }),
    })
    -- A is full and leaves; b's unloader is still half empty
    fl:update({ chopper("a"), chopper("b") }, {
        unloader("A", 1, { a = 0, b = 100 }),
        unloader("B", 0.5, { a = 100, b = 0 }),
    })
    local out = fl:update({ chopper("a"), chopper("b") }, {
        unloader("A", 0, { a = 60, b = 60 }, { available = true }),
        unloader("B", 0.6, { a = 100, b = 0 }),
    })
    lu.assertEquals(out.choppers.a.activeId, "A")
end

function TestFieldLogisticsDispatcher:testWithoutAnyAvailableUnloaderTheChopperWaits()
    local fl = FieldLogistics.new()
    local out = fl:update({ chopper("a") }, {
        unloader("u1", 0.7, 300, { available = false }),
        unloader("u2", 1, 300, { available = false }),
    })
    lu.assertNil(out.choppers.a.activeId)
    lu.assertEquals(out.choppers.a.speedFactor, 0)
    lu.assertTrue(out.choppers.a.mustWait)
    out = fl:update({ chopper("a") }, {})
    lu.assertTrue(out.choppers.a.mustWait)
end

function TestFieldLogisticsDispatcher:testWithoutReplacementTheChopperSlowsDownFrom98Percent()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("u", 0, 0) })
    local out = fl:update({ chopper("a") }, { unloader("u", 0.97, 0) })
    lu.assertEquals(out.choppers.a.speedFactor, 1)
    out = fl:update({ chopper("a") }, { unloader("u", 0.99, 0) })
    lu.assertAlmostEquals(out.choppers.a.speedFactor, 0.5, 1e-9)
    lu.assertFalse(out.choppers.a.mustWait)
end

-- Slowing down in proportion to the free room, the fill only approaches 100 % exponentially: the chopper would
-- crawl for minutes and the full unloader would never leave. Close to full counts as full.
function TestFieldLogisticsDispatcher:testAlmostFullCountsAsFull()
    lu.assertEquals(FieldLogistics.DEFAULTS.fullFill, 0.999)
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("u", 0, 0) })
    local out = fl:update({ chopper("a") }, { unloader("u", 0.9989, 0) })
    lu.assertEquals(out.unloaders.u.role, "active")
    lu.assertTrue(out.choppers.a.speedFactor > 0)
    out = fl:update({ chopper("a") }, { unloader("u", 0.999, 0) })
    lu.assertEquals(out.unloaders.u.role, "leaving")
    lu.assertEquals(out.choppers.a.speedFactor, 0)
    lu.assertTrue(out.choppers.a.mustWait)
end

function TestFieldLogisticsDispatcher:testHandoverToTheStandbyUnloader()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("A", 0, 0), unloader("B", 0, 50) })
    local out = fl:update({ chopper("a") }, { unloader("A", 0.5, 0), unloader("B", 0, 20) })
    lu.assertEquals(out.unloaders.B.role, "approaching")
    lu.assertEquals(out.unloaders.B.chopperId, "a")
    out = fl:update({ chopper("a") }, { unloader("A", 0.9, 0), unloader("B", 0, 0, { inPosition = true }) })
    lu.assertEquals(out.unloaders.B.role, "standby")
    out = fl:update({ chopper("a") }, { unloader("A", 0.98, 0), unloader("B", 0, 0, { inPosition = true }) })
    lu.assertEquals(out.unloaders.A.role, "leaving")
    lu.assertEquals(out.unloaders.B.role, "active")
    lu.assertEquals(out.choppers.a.speedFactor, 1)
end

function TestFieldLogisticsDispatcher:testTheChopperWaitsUntilItsActiveUnloaderIsAtThePipe()
    local fl = FieldLogistics.new()
    local out = fl:update({ chopper("a") }, { unloader("u", 0, 40, { inPosition = false }) })
    lu.assertEquals(out.choppers.a.activeId, "u")
    lu.assertEquals(out.choppers.a.speedFactor, 0)
    lu.assertTrue(out.choppers.a.mustWait)
    out = fl:update({ chopper("a") }, { unloader("u", 0, 0, { inPosition = true }) })
    lu.assertEquals(out.choppers.a.speedFactor, 1)
    -- without inPosition information the active unloader counts as at the pipe
    out = fl:update({ chopper("a") }, { unloader("u", 0.1, 0) })
    lu.assertEquals(out.choppers.a.speedFactor, 1)
end

function TestFieldLogisticsDispatcher:testInPositionForAnotherChopperDoesNotCount()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a"), chopper("b") }, {
        unloader("A", 0, { a = 0, b = 100 }),
        unloader("B", 0, { a = 100, b = 0 }),
    })
    -- x stands behind b, not called by anyone; a's unloader is at its handover fill
    local out = fl:update({ chopper("a"), chopper("b") }, {
        unloader("A", 0.98, { a = 0, b = 100 }),
        unloader("B", 0.1, { a = 100, b = 0 }),
        unloader("x", 0, { a = 100, b = 0 }, { inPosition = { a = false, b = true } }),
    })
    lu.assertEquals(out.unloaders.A.role, "active")      -- no replacement at a's pipe: a stays until full
end

function TestFieldLogisticsDispatcher:testAFinishedChopperReleasesItsUnloaders()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("u1", 0, 0), unloader("u2", 0, 30) })
    local out = fl:update({ chopper("a") }, { unloader("u1", 0.6, 0), unloader("u2", 0, 30) })
    lu.assertEquals(out.choppers.a.nextId, "u2")
    out = fl:update({ chopper("a", { finished = true }), chopper("b") }, {
        unloader("u1", 0.6, { a = 0, b = 90 }),
        unloader("u2", 0, { a = 20, b = 40 }),
    })
    lu.assertTrue(out.choppers.a.finished)
    lu.assertNil(out.choppers.a.activeId)
    lu.assertNil(out.choppers.a.nextId)
    lu.assertFalse(out.choppers.a.mustWait)
    lu.assertEquals(out.unloaders.u1.role, "leaving")       -- partly loaded: off to the silo
    lu.assertEquals(out.unloaders.u1.chopperId, "a")
    lu.assertEquals(out.choppers.b.activeId, "u2")          -- the empty one serves the next chopper
end

function TestFieldLogisticsDispatcher:testAnEmptyUnloaderOfAFinishedChopperIsIdle()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("u1", 0, 0) })
    local out = fl:update({ chopper("a", { finished = true }) }, { unloader("u1", 0.01, 0) })
    lu.assertEquals(out.unloaders.u1.role, "idle")
    lu.assertNil(out.unloaders.u1.chopperId)
end

function TestFieldLogisticsDispatcher:testAVanishedChopperReleasesItsUnloaders()
    local fl = FieldLogistics.new()
    fl:update({ chopper("a") }, { unloader("u1", 0, 0) })
    local out = fl:update({ chopper("b") }, { unloader("u1", 0, 5) })
    lu.assertEquals(out.choppers.b.activeId, "u1")
    lu.assertNil(out.choppers.a)
end

---------------------------------------------------------------------------
-- choosing the next unloader without all-pairs work (decided by the user): only ready unloaders count, in a
-- cheap order (straight line to the chopper); the first one that arrives in time is taken, else the 37 % rule;
-- the choice is kept; at most etaBudget real ETA calls per update
---------------------------------------------------------------------------
TestFieldLogisticsChoice = {}

--- an eta function that counts its calls in calls[id]
local function countingEta(calls, id, value)
    return function(chopperId)
        calls[id] = (calls[id] or 0) + 1
        return type(value) == "table" and value[chopperId] or value
    end
end

local function placed(id, fill, eta, x, z, extra)
    local u = unloader(id, fill, eta, extra)
    u.x, u.z = x, z
    return u
end

function TestFieldLogisticsChoice:testDefaults()
    lu.assertEquals(FieldLogistics.DEFAULTS.etaBudget, 2)
    lu.assertEquals(FieldLogistics.DEFAULTS.choiceShare, 0.37)
    lu.assertEquals(FieldLogistics.DEFAULTS.etaRefreshUpdates, 100)
end

function TestFieldLogisticsChoice:testNothingIsComputedForUnloadersThatAreNotReady()
    local fl, calls = FieldLogistics.new(), {}
    local function list(fillA)
        return {
            placed("A", fillA, countingEta(calls, "A", 5), 0, 0),
            placed("full", 1, countingEta(calls, "full", 5), 0, 0),
            placed("busy", 0, countingEta(calls, "busy", 5), 0, 0, { available = false }),
            placed("ready", 0, countingEta(calls, "ready", 500), 0, 0),
        }
    end
    fl:update({ chopper("a") }, { placed("A", 0, countingEta(calls, "A", 5), 0, 0) })
    calls.A = nil
    for _ = 1, 20 do
        fl:update({ chopper("a") }, list(0.3))
    end
    lu.assertNil(calls.A, "active")
    lu.assertNil(calls.full, "full")
    lu.assertNil(calls.busy, "on the road / busy")
    lu.assertTrue((calls.ready or 0) >= 1)
end

function TestFieldLogisticsChoice:testTheFirstOneThatArrivesInTimeIsTakenNotTheBest()
    -- a lasts (1 - 0.5) * 100 = 50 s; in time: 1.2 * (eta + 10 s) <= 50 s; called once 1.2 * (8 s + 10 s) = 21.6 s
    -- is all it lasts
    local fl, calls = FieldLogistics.new(), {}
    local function frame(fill)
        return fl:update({ chopper("a", { x = 0, z = 0 }) }, {
            placed("A", fill, 0, 0, 0),
            placed("near", 0, countingEta(calls, "near", 8), 50, 0),     -- nearer by air, arrives in time
            placed("fast", 0, countingEta(calls, "fast", 2), 300, 0),    -- faster, but farther by air
        })
    end
    frame(0)
    calls.near, calls.fast = nil, nil
    local out = frame(0.5)
    lu.assertNil(out.choppers.a.nextId, "chosen, not called yet")
    out = frame(0.79)                                               -- lasts 21 s: due now
    lu.assertEquals(out.choppers.a.nextId, "near")
    lu.assertNil(calls.fast, "no need to look any further")
end

function TestFieldLogisticsChoice:testWithoutOneInTimeThe37PercentRuleChooses()
    -- a chopper without any unloader needs one now: nobody is in time. 5 in the order of the straight line:
    -- look at the first 2 (ceil(0.37 * 5)) without choosing, then take the next one better than all of them
    local fl, calls = FieldLogistics.new({ etaBudget = 10 }), {}
    local etas = { 50, 30, 40, 20, 60 }
    local list = {}
    for i, e in ipairs(etas) do
        list[i] = placed("u" .. i, 0, countingEta(calls, "u" .. i, e), i * 10, 0)
    end
    local out = fl:update({ chopper("a", { x = 0, z = 0 }) }, list)
    lu.assertEquals(out.choppers.a.activeId, "u4")
    lu.assertNil(calls.u5, "the fifth is never looked at")
end

function TestFieldLogisticsChoice:testIfNoneIsBetterTheBestSeenIsTaken()
    local fl = FieldLogistics.new({ etaBudget = 10 })
    local list = {}
    for i, e in ipairs({ 30, 10, 40, 50, 60 }) do
        list[i] = placed("u" .. i, 0, e, i * 10, 0)
    end
    lu.assertEquals(fl:update({ chopper("a", { x = 0, z = 0 }) }, list).choppers.a.activeId, "u2")
end

function TestFieldLogisticsChoice:testAtMostTheBudgetOfEtaCallsPerUpdate()
    local fl, calls = FieldLogistics.new(), {}
    local list = {}
    for i = 1, 6 do
        list[i] = placed("u" .. i, 0, countingEta(calls, "u" .. i, 100 - i), i * 10, 0)
    end
    local out, updates = nil, 0
    repeat
        local before = 0
        for _, n in pairs(calls) do before = before + n end
        out = fl:update({ chopper("a", { x = 0, z = 0 }) }, list)
        local after = 0
        for _, n in pairs(calls) do after = after + n end
        lu.assertTrue(after - before <= 2, string.format("%d eta calls in one update", after - before))
        updates = updates + 1
    until out.choppers.a.activeId or updates > 10
    lu.assertNotNil(out.choppers.a.activeId)
end

function TestFieldLogisticsChoice:testTheChoiceIsKeptAndOnlyItsEtaIsRefreshedNowAndThen()
    -- a has an active unloader at 10 %: nobody is due yet; the choice is made once and kept
    local fl, calls = FieldLogistics.new(), {}
    local list = { placed("A", 0.1, 0, 0, 0), placed("x", 0, countingEta(calls, "x", 100), 10, 0),
                   placed("y", 0, countingEta(calls, "y", 100), 20, 0) }
    fl:update({ chopper("a", { x = 0, z = 0 }) }, { placed("A", 0, 0, 0, 0) })
    for _ = 1, 200 do
        fl:update({ chopper("a", { x = 0, z = 0 }) }, list)
    end
    local total = (calls.x or 0) + (calls.y or 0)
    lu.assertTrue(total <= 2 + 200 / FieldLogistics.DEFAULTS.etaRefreshUpdates + 1, total .. " eta calls in 200 updates")
end

function TestFieldLogisticsChoice:testTwoChoppersDoNotChooseTheSameOne()
    local fl = FieldLogistics.new()
    local out
    for _ = 1, 3 do
        out = fl:update({ chopper("a", { x = 0, z = 0 }), chopper("b", { x = 5, z = 0 }) },
                { placed("u1", 0, 10, 1, 0), placed("u2", 0, 10, 100, 0) })
    end
    lu.assertNotNil(out.choppers.a.activeId)
    lu.assertNotNil(out.choppers.b.activeId)
    lu.assertNotEquals(out.choppers.a.activeId, out.choppers.b.activeId)
end

---------------------------------------------------------------------------
-- waiting spots
---------------------------------------------------------------------------
-- 600 m by 200 m, counter-clockwise; the road is 5 m outside the edge
local FIELD = { { x = 0, z = 0 }, { x = 600, z = 0 }, { x = 600, z = 200 }, { x = 0, z = 200 } }

local function reversed(poly)
    local r = {}
    for i = #poly, 1, -1 do
        table.insert(r, poly[i])
    end
    return r
end

local function distanceToSegment(px, pz, a, b)
    local ex, ez = b.x - a.x, b.z - a.z
    local t = math.max(0, math.min(1, ((px - a.x) * ex + (pz - a.z) * ez) / (ex * ex + ez * ez)))
    return math.sqrt((a.x + t * ex - px) ^ 2 + (a.z + t * ez - pz) ^ 2)
end

local function distanceToBoundary(poly, px, pz)
    local best = math.huge
    for i = 1, #poly do
        best = math.min(best, distanceToSegment(px, pz, poly[i], poly[i % #poly + 1]))
    end
    return best
end

local function isInside(poly, px, pz)
    local inside = false
    local j = #poly
    for i = 1, #poly do
        local a, b = poly[i], poly[j]
        if (a.z > pz) ~= (b.z > pz) and px < (b.x - a.x) * (pz - a.z) / (b.z - a.z) + a.x then
            inside = not inside
        end
        j = i
    end
    return inside
end

local function spot(preferred, taken, boundary, extra)
    local params = { boundary = boundary or FIELD, preferred = preferred, taken = taken or {} }
    for k, v in pairs(extra or {}) do
        params[k] = v
    end
    return FieldLogistics.waitingSpot(params)
end

TestFieldLogisticsWaitingSpot = {}

function TestFieldLogisticsWaitingSpot:testDefaults()
    lu.assertEquals(FieldLogistics.WAITING_DEFAULTS.stripWidth, 5)
    lu.assertEquals(FieldLogistics.WAITING_DEFAULTS.minSpacing, 15)
end

function TestFieldLogisticsWaitingSpot:testInTheMiddleOfTheStripParallelToTheEdge()
    local s = spot({ x = 300, z = -40 })
    lu.assertAlmostEquals(s.x, 300, 1e-9)
    lu.assertAlmostEquals(s.z, -2.5, 1e-9)
    lu.assertAlmostEquals(math.abs(s.yaw), math.pi / 2, 1e-9)     -- along the x axis
end

function TestFieldLogisticsWaitingSpot:testOnTheOutsideOfTheEdgeEvenForAPointInTheField()
    local s = spot({ x = 300, z = 10 })
    lu.assertAlmostEquals(s.x, 300, 1e-9)
    lu.assertAlmostEquals(s.z, -2.5, 1e-9)
end

function TestFieldLogisticsWaitingSpot:testTheOrientationOfThePolygonDoesNotMatter()
    local s = spot({ x = 300, z = 10 }, {}, reversed(FIELD))
    lu.assertAlmostEquals(s.x, 300, 1e-9)
    lu.assertAlmostEquals(s.z, -2.5, 1e-9)
    s = spot({ x = 590, z = 120 }, {}, reversed(FIELD))
    lu.assertAlmostEquals(s.x, 602.5, 1e-9)
    lu.assertAlmostEquals(s.z, 120, 1e-9)
    lu.assertAlmostEquals(math.sin(s.yaw), 0, 1e-9)                -- along the z axis
end

function TestFieldLogisticsWaitingSpot:testStripWidthCanBeSet()
    local s = spot({ x = 300, z = -40 }, {}, nil, { stripWidth = 8 })
    lu.assertAlmostEquals(s.z, -4, 1e-9)
end

function TestFieldLogisticsWaitingSpot:testKeepsTheSpacingToTakenSpots()
    local s = spot({ x = 302, z = -2.5 }, { { x = 300, z = -2.5 } })
    lu.assertAlmostEquals(s.x, 315, 1e-9)
    lu.assertAlmostEquals(s.z, -2.5, 1e-9)
    s = spot({ x = 305, z = -2.5 }, { { x = 300, z = -2.5 }, { x = 315, z = -2.5 } })
    lu.assertAlmostEquals(s.x, 285, 1e-9)
    s = spot({ x = 305, z = -2.5 }, { { x = 300, z = -2.5 } }, nil, { minSpacing = 30 })
    lu.assertAlmostEquals(s.x, 330, 1e-9)
end

function TestFieldLogisticsWaitingSpot:testATakenSpotBesideTheStripAlsoCounts()
    -- 9 m away across the strip: the free stretch starts at sqrt(15^2 - 9^2) = 12 m
    local s = spot({ x = 300, z = -2.5 }, { { x = 300, z = -11.5 } })
    lu.assertAlmostEquals(math.abs(s.x - 300), 12, 1e-9)
end

function TestFieldLogisticsWaitingSpot:testFacesTowardsThePreferredPoint()
    local s = spot({ x = 305, z = -2.5 }, { { x = 300, z = -2.5 } })    -- at 315, the point is behind
    lu.assertAlmostEquals(s.yaw, -math.pi / 2, 1e-9)
    s = spot({ x = 295, z = -2.5 }, { { x = 300, z = -2.5 } })          -- at 285
    lu.assertAlmostEquals(s.x, 285, 1e-9)
    lu.assertAlmostEquals(s.yaw, math.pi / 2, 1e-9)
end

function TestFieldLogisticsWaitingSpot:testTheNearestEdgeWins()
    local s = spot({ x = 640, z = 100 })
    lu.assertAlmostEquals(s.x, 602.5, 1e-9)
    lu.assertAlmostEquals(s.z, 100, 1e-9)
    s = spot({ x = 100, z = 190 })
    lu.assertAlmostEquals(s.x, 100, 1e-9)
    lu.assertAlmostEquals(s.z, 202.5, 1e-9)
end

function TestFieldLogisticsWaitingSpot:testAtAnOuterCornerTheSpotStaysBesideAnEdge()
    local s = spot({ x = -20, z = -20 })
    local onSouth = math.abs(s.x) < 1e-9 and math.abs(s.z + 2.5) < 1e-9
    local onWest = math.abs(s.x + 2.5) < 1e-9 and math.abs(s.z) < 1e-9
    lu.assertTrue(onSouth or onWest)
end

-- L-shaped field; the notch has an inner corner at (50, 50)
local L_FIELD = {
    { x = 0, z = 0 }, { x = 100, z = 0 }, { x = 100, z = 50 }, { x = 50, z = 50 }, { x = 50, z = 100 }, { x = 0, z = 100 },
}

function TestFieldLogisticsWaitingSpot:testInAnInnerCornerTheSpotKeepsHalfTheStripToBothEdges()
    local s = spot({ x = 51, z = 51 }, {}, L_FIELD)
    lu.assertAlmostEquals(s.x, 52.5, 1e-6)
    lu.assertAlmostEquals(s.z, 52.5, 1e-6)
end

function TestFieldLogisticsWaitingSpot:testEverySpotIsInTheStripForAnyPreferredPoint()
    local triangle = { { x = 0, z = 0 }, { x = 100, z = 0 }, { x = 30, z = 15 } }   -- very sharp corners
    for _, poly in ipairs({ FIELD, L_FIELD, reversed(L_FIELD), triangle }) do
        for px = -40, 640, 37 do
            for pz = -40, 240, 23 do
                local s = spot({ x = px, z = pz }, { { x = 50, z = -2.5 } }, poly)
                lu.assertNotNil(s)
                lu.assertFalse(isInside(poly, s.x, s.z))
                lu.assertAlmostEquals(distanceToBoundary(poly, s.x, s.z), 2.5, 1e-6)
                lu.assertTrue(math.sqrt((s.x - 50) ^ 2 + (s.z + 2.5) ^ 2) >= 15 - 1e-9)
            end
        end
    end
end

function TestFieldLogisticsWaitingSpot:testNoFreeSpotGivesNil()
    local small = { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 }, { x = 0, z = 10 } }
    lu.assertNil(spot({ x = 5, z = -5 }, { { x = 5, z = 5 } }, small))
end

---------------------------------------------------------------------------
-- waiting on the harvested headland
---------------------------------------------------------------------------
TestFieldLogisticsHeadlandSpot = {}

--- the headland (depth m along every edge) is harvested where `cleared(x, z)` says so
local function headlandSpot(preferred, extra)
    local params = { boundary = FIELD, preferred = preferred, taken = {}, depth = 22.5,
                     isCleared = function() return true end }
    for k, v in pairs(extra or {}) do
        params[k] = v
    end
    return FieldLogistics.headlandWaitingSpot(params)
end

function TestFieldLogisticsHeadlandSpot:testDefaults()
    local d = FieldLogistics.HEADLAND_DEFAULTS
    lu.assertEquals(d.inset, 6)
    lu.assertEquals(d.minSpacing, 20)
    lu.assertEquals(d.length, 16)
end

function TestFieldLogisticsHeadlandSpot:testOnTheHeadlandInsideTheEdgeParallelToIt()
    local s = headlandSpot({ x = 300, z = -40 })
    lu.assertAlmostEquals(s.x, 300, 1e-9)
    lu.assertAlmostEquals(s.z, 6, 1e-9)                              -- inset 6 m: a lane stays free outside it
    lu.assertAlmostEquals(math.abs(s.yaw), math.pi / 2, 1e-9)
    lu.assertTrue(s.onHeadland)
    s = headlandSpot({ x = 590, z = 120 }, { boundary = reversed(FIELD), inset = 8 })
    lu.assertAlmostEquals(s.x, 592, 1e-9)
    lu.assertAlmostEquals(s.z, 120, 1e-9)
    lu.assertAlmostEquals(math.sin(s.yaw), 0, 1e-9)
end

function TestFieldLogisticsHeadlandSpot:testOnlyWhereTheWholeHeadlandAroundItIsHarvested()
    -- the bottom headland is harvested from x = 200 on, only 10 m deep from x = 400 on
    local function cleared(x, z)
        return x >= 200 and (x < 400 or z < 10)
    end
    local s = headlandSpot({ x = 100, z = -10 }, { isCleared = cleared })
    lu.assertAlmostEquals(s.z, 6, 1e-9)
    lu.assertTrue(s.x >= 200 + 8 - 1e-9, "its whole length on harvested ground")
    lu.assertTrue(s.x <= 400 - 8 + 1e-9, "beside it the headland is harvested over its whole depth")
    lu.assertNil(headlandSpot({ x = 100, z = -10 }, { isCleared = function() return false end }))
end

function TestFieldLogisticsHeadlandSpot:testKeepsTheSpacingToTakenSpots()
    local s = headlandSpot({ x = 300, z = 0 }, { taken = { { x = 300, z = 6 } } })
    lu.assertAlmostEquals(math.abs(s.x - 300), 20, 2.5)
    lu.assertTrue(math.abs(s.x - 300) >= 20 - 1e-9)
    lu.assertAlmostEquals(s.z, 6, 1e-9)
end

function TestFieldLogisticsHeadlandSpot:testStaysOutOfTheCorners()
    local s = headlandSpot({ x = -20, z = -20 })
    -- the corner squares of the headland are where the headland turns are
    local fromWest, fromSouth = s.x, s.z
    lu.assertTrue(math.min(fromWest, fromSouth) <= 6 + 1e-9)
    lu.assertTrue(math.max(fromWest, fromSouth) >= 22.5 + 8 - 1e-9)
end

function TestFieldLogisticsHeadlandSpot:testKeepsAwayFromWorkingChoppers()
    local s = headlandSpot({ x = 300, z = 0 }, { avoid = { { x = 300, z = 26, r = 30 } } })
    lu.assertTrue(math.sqrt((s.x - 300) ^ 2 + (s.z - 26) ^ 2) >= 30 - 1e-9)
end

function TestFieldLogisticsHeadlandSpot:testFacesTowardsThePreferredPoint()
    local s = headlandSpot({ x = 300, z = 0 }, { taken = { { x = 300, z = 6 } } })
    local towards = (300 - s.x) * math.sin(s.yaw) > 0
    lu.assertTrue(towards)
end

---------------------------------------------------------------------------
-- who calls next, and where
---------------------------------------------------------------------------
TestFieldLogisticsPrediction = {}

local function twoChoppers()
    return {
        chopper("a", { x = 0, z = 0, dirX = 0, dirZ = 1, speed = 2 }),
        chopper("b", { x = 100, z = 0, dirX = 1, dirZ = 0, speed = 1 }),
    }
end

local function ownUnloaders(fillA, fillB)
    return { unloader("A", fillA, { a = 0, b = 100 }), unloader("B", fillB, { a = 100, b = 0 }) }
end

function TestFieldLogisticsPrediction:testTheChopperWhoseUnloaderReachesItsReserveFirstCallsFirst()
    local fl = FieldLogistics.new()
    fl:update(twoChoppers(), ownUnloaders(0, 0))
    fl:update(twoChoppers(), ownUnloaders(0.42, 0.82))
    local calls = fl:predictCalls(twoChoppers(), ownUnloaders(0.42, 0.82), { eta = 5, prepTime = 10 })
    lu.assertEquals(#calls, 2)
    -- b lasts (1 - 0.82) * 100 = 18 s, called 1.2 * (5 s + 10 s) = 18 s before: now, met 5 s later
    lu.assertEquals(calls[1].chopperId, "b")
    lu.assertAlmostEquals(calls[1].time, 0, 1e-9)
    lu.assertAlmostEquals(calls[1].meetTime, 5, 1e-9)
    lu.assertAlmostEquals(calls[1].x, 105, 1e-9)
    lu.assertAlmostEquals(calls[1].z, 0, 1e-9)
    -- a: 58 s - 18 s = 40 s; met after 45 s, 90 m further on
    lu.assertEquals(calls[2].chopperId, "a")
    lu.assertAlmostEquals(calls[2].time, 40, 1e-9)
    lu.assertAlmostEquals(calls[2].x, 0, 1e-9)
    lu.assertAlmostEquals(calls[2].z, 90, 1e-9)
    lu.assertEquals(fl:nextCaller(twoChoppers(), ownUnloaders(0.42, 0.82), { eta = 5, prepTime = 10 }).chopperId, "b")
end

function TestFieldLogisticsPrediction:testDefaultEtaAndPrepTime()
    local fl = FieldLogistics.new()
    local choppers = { chopper("a") }
    fl:update(choppers, { unloader("A", 0, 0) })
    -- A lasts 100 s; an unloader from the waiting spot is assumed to need 30 s, plus 10 s to settle in, and is
    -- called 1.2 times that before
    local call = fl:nextCaller(choppers, { unloader("A", 0, 0) })
    lu.assertEquals(FieldLogistics.PREDICTION_DEFAULTS.eta, 30)
    lu.assertAlmostEquals(call.time, 52, 1e-9)
end

function TestFieldLogisticsPrediction:testAChopperWithoutUnloaderCallsNow()
    local fl = FieldLogistics.new()
    local call = fl:nextCaller({ chopper("a", { x = 7, z = 8 }) }, {}, { eta = 5 })
    lu.assertEquals(call.chopperId, "a")
    lu.assertEquals(call.time, 0)
    lu.assertAlmostEquals(call.x, 7, 1e-9)       -- no heading or speed given: it stays where it is
    lu.assertAlmostEquals(call.z, 8, 1e-9)
end

function TestFieldLogisticsPrediction:testWithAReplacementOnItsWayTheCallAfterThatCounts()
    local fl = FieldLogistics.new()
    local choppers = { chopper("a") }
    fl:update(choppers, { unloader("A", 0, 0), unloader("N", 0, 30) })
    local out = fl:update(choppers, { unloader("A", 0.6, 0), unloader("N", 0, 30) })
    lu.assertEquals(out.choppers.a.nextId, "N")
    -- A lasts 40 s, then N a whole load, 100 s: the one after N is needed in 140 s and called 1.2 * (5 s + 10 s)
    -- before
    local call = fl:nextCaller(choppers, { unloader("A", 0.6, 0), unloader("N", 0, 30) }, { eta = 5, prepTime = 10 })
    lu.assertAlmostEquals(call.time, 122, 1e-9)
end

function TestFieldLogisticsPrediction:testCallAtFillCanMakeTheCallEarlier()
    local fl = FieldLogistics.new({ callAtFill = 0.25 })
    local choppers = { chopper("a") }
    fl:update(choppers, { unloader("A", 0, 0) })
    -- by the yield rule 45 s - 15 s = 30 s, but at 1 l/s the 25 % are reached after 25 s
    local call = fl:nextCaller(choppers, { unloader("A", 0, 0) }, { eta = 5, prepTime = 10 })
    lu.assertAlmostEquals(call.time, 25, 1e-9)
end

function TestFieldLogisticsPrediction:testUnknownRateComesLastAndFinishedChoppersNotAtAll()
    local fl = FieldLogistics.new()
    local choppers = { chopper("a", { fillRate = 0 }), chopper("b"), chopper("c", { finished = true }) }
    local list = { unloader("A", 0, { a = 0, b = 100 }), unloader("B", 0, { a = 100, b = 0 }) }
    fl:update(choppers, list)
    local calls = fl:predictCalls(choppers, list)
    lu.assertEquals(#calls, 2)
    lu.assertEquals(calls[1].chopperId, "b")
    lu.assertEquals(calls[2].chopperId, "a")
    lu.assertEquals(calls[2].time, math.huge)
end

---------------------------------------------------------------------------
-- event simulation: how often do 3 choppers wait with 6, 9 or 15 unloaders?
-- 100 l/s per chopper, an unloader is full after 120 s at the pipe (12000 l). A full unloader is away for
-- roundTrip seconds (to the silo, unloading, back to a waiting spot), then empty and available; from there it
-- needs 60 s to any chopper. The chopper harvests only while its active unloader is at the pipe.
---------------------------------------------------------------------------
local function eventSimulation(nUnloaders, roundTrip, duration)
    local RATE, CAPACITY, ETA = 100, 12000, 60
    local choppers = {}
    for i = 1, 3 do
        choppers[i] = { id = "c" .. i, fillRate = RATE, finished = false, x = 0, z = 0 }
    end
    local units, byId = {}, {}
    for i = 1, nUnloaders do
        units[i] = { id = "u" .. i, fill = 0, state = "waiting", timer = 0 }
        byId[units[i].id] = units[i]
    end
    local fl = FieldLogistics.new()
    local lost, stopped, total = 0, 0, 0
    for _ = 1, duration do
        local list = {}
        for i, s in ipairs(units) do
            local eta = math.huge
            if s.state == "waiting" then
                eta = ETA
            elseif s.state == "driving" or s.state == "atChopper" then
                local own, left = s.chopperId, s.state == "driving" and s.timer or 0
                eta = function(c) return c == own and left or math.huge end
            end
            list[i] = { id = s.id, fill = s.fill, capacity = CAPACITY, available = s.state == "waiting", eta = eta,
                        inPosition = s.state == "atChopper" }
        end
        local out = fl:update(choppers, list)
        for _, s in ipairs(units) do
            local r = out.unloaders[s.id]
            if r.role == "active" or r.role == "approaching" or r.role == "standby" then
                if s.state == "waiting" then
                    s.state, s.chopperId, s.timer = "driving", r.chopperId, ETA
                end
                assert(s.chopperId == r.chopperId, "an unloader changed its chopper")
            elseif r.role == "leaving" then
                if s.state == "driving" or s.state == "atChopper" then
                    s.state, s.timer = "away", roundTrip
                end
            else
                assert(s.state == "waiting" or s.state == "away", "a claimed unloader was dropped")
            end
        end
        for _, c in ipairs(choppers) do
            local o = out.choppers[c.id]
            local a = o.activeId and byId[o.activeId]
            local speed = (a and a.state == "atChopper") and o.speedFactor or 0
            if a then
                a.fill = math.min(1, a.fill + RATE * speed / CAPACITY)
            end
            lost = lost + (1 - speed)
            stopped = stopped + (speed == 0 and 1 or 0)
            total = total + 1
        end
        for _, s in ipairs(units) do
            if s.state == "driving" or s.state == "away" then
                s.timer = s.timer - 1
                if s.timer <= 0 and s.state == "driving" then
                    s.state = "atChopper"
                elseif s.timer <= 0 then
                    s.state, s.fill, s.chopperId = "waiting", 0, nil
                end
            end
        end
    end
    return lost / total, stopped / total
end

TestFieldLogisticsEventSimulation = {}

function TestFieldLogisticsEventSimulation:testWaitingShareWith6And9And15Unloaders()
    local duration, roundTrip = 4 * 3600, 390
    local shares = {}
    for _, n in ipairs({ 6, 9, 15 }) do
        local lostShare, stoppedShare = eventSimulation(n, roundTrip, duration)
        shares[n] = lostShare
        if os.getenv("FIELD_LOGISTICS_REPORT") then
            print(string.format("\n%2d unloaders, round trip %d s: choppers lose %.1f %% of the time (stopped %.1f %%)",
                n, roundTrip, 100 * lostShare, 100 * stoppedShare))
        end
    end
    lu.assertTrue(shares[15] < 0.05)
    lu.assertTrue(shares[9] > 0.2)
    lu.assertTrue(shares[6] > shares[9])
end
