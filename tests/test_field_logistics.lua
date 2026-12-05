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
    -- a: (0.9 - 0.8) * 50 = 5 s to its reserve, b: 20 s; x (10 s + 10 s) is due for both
    out = frame(0.8, 0.5, true)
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
    local out = frame(0.5, 0.8, true)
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
    -- 45 s to the reserve <= 40 s + 10 s: alone, a chopper would call its replacement at once
    local out = fl:update({ chopper("a"), chopper("b"), chopper("c") }, {
        unloader("u1", 0, 40), unloader("u2", 0, 40), unloader("u3", 0, 40), unloader("u4", 0, 40),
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
    local out = fl:update({ chopper("a") }, { unloader("u1", 0.4, 0), unloader("u2", 0, 30) })
    lu.assertEquals(out.choppers.a.nextId, "u2")
    out = fl:update({ chopper("a", { finished = true }), chopper("b") }, {
        unloader("u1", 0.4, { a = 0, b = 90 }),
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
    fl:update(twoChoppers(), ownUnloaders(0.2, 0.6))
    local calls = fl:predictCalls(twoChoppers(), ownUnloaders(0.2, 0.6), { eta = 5, prepTime = 10 })
    lu.assertEquals(#calls, 2)
    -- b: (0.9 - 0.6) * 50 = 15 s to its reserve, minus 5 s + 10 s: calls now and is met 5 s later
    lu.assertEquals(calls[1].chopperId, "b")
    lu.assertAlmostEquals(calls[1].time, 0, 1e-9)
    lu.assertAlmostEquals(calls[1].meetTime, 5, 1e-9)
    lu.assertAlmostEquals(calls[1].x, 105, 1e-9)
    lu.assertAlmostEquals(calls[1].z, 0, 1e-9)
    -- a: 35 s - 15 s = 20 s; met after 25 s, 50 m further on
    lu.assertEquals(calls[2].chopperId, "a")
    lu.assertAlmostEquals(calls[2].time, 20, 1e-9)
    lu.assertAlmostEquals(calls[2].x, 0, 1e-9)
    lu.assertAlmostEquals(calls[2].z, 50, 1e-9)
    lu.assertEquals(fl:nextCaller(twoChoppers(), ownUnloaders(0.2, 0.6), { eta = 5, prepTime = 10 }).chopperId, "b")
end

function TestFieldLogisticsPrediction:testDefaultEtaAndPrepTime()
    local fl = FieldLogistics.new()
    local choppers = { chopper("a") }
    fl:update(choppers, { unloader("A", 0, 0) })
    -- 45 s to the reserve; an unloader from the waiting spot is assumed to need 30 s, plus 10 s to settle in
    local call = fl:nextCaller(choppers, { unloader("A", 0, 0) })
    lu.assertEquals(FieldLogistics.PREDICTION_DEFAULTS.eta, 30)
    lu.assertAlmostEquals(call.time, 5, 1e-9)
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
    local out = fl:update(choppers, { unloader("A", 0.5, 0), unloader("N", 0, 30) })
    lu.assertEquals(out.choppers.a.nextId, "N")
    -- handover at 98 %: 48 s; then N fills from empty: 0.9 * 100 / 2 = 45 s to its reserve; minus 5 s + 10 s
    local call = fl:nextCaller(choppers, { unloader("A", 0.5, 0), unloader("N", 0, 30) }, { eta = 5, prepTime = 10 })
    lu.assertAlmostEquals(call.time, 78, 1e-9)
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
