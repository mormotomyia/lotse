--[[ order.Order and order.Names: what the player puts together (features/orders.feature) ]]
local lu = require("luaunit")
local Order, Names = require("order.Order"), require("order.Names")

local chopper = { id = 1, kind = "chopper" }
local combine = { id = 2, kind = "combine" }
local wagon1, wagon2 = { id = 3, kind = "loaderWagon", capacity = 44500 }, { id = 4, kind = "loaderWagon", capacity = 50000 }
local auger1, auger2 = { id = 5, kind = "augerWagon", capacity = 34000 }, { id = 6, kind = "augerWagon", capacity = 92000 }
local truck = { id = 7, kind = "tipper", capacity = 60000 }
local mower, rake = { id = 8, kind = "mower" }, { id = 9, kind = "rake" }

local function order(work, ...)
    local o = Order.new({ field = 12, work = work })
    for _, rig in ipairs({ ... }) do o:add(rig) end
    return o
end

TestOrder = {}

function TestOrder:testARigGetsItsRoleByWhatItIs()
    local o = order("chop", chopper, wagon1, truck)
    lu.assertEquals({ o:roleOf(1), o:roleOf(3), o:roleOf(7) }, { "harvest", "haul", "haul" })
    o = order("thresh", combine, auger1, truck)
    lu.assertEquals({ o:roleOf(2), o:roleOf(5), o:roleOf(7) }, { "harvest", "transfer", "haul" })
end

function TestOrder:testWhatDoesNotFitHasNoRole()
    local o = order("chop", combine, auger1)
    lu.assertNil(o:roleOf(2))
    lu.assertNil(o:roleOf(5))
    lu.assertNil(order("thresh", chopper):roleOf(1))
    -- (a wagon for chopped maize does not take grain)
    lu.assertNil(order("thresh", wagon1):roleOf(3))
end

-- Scenario: A mower and a rake get their roles by what they are
function TestOrder:testMowingRoles()
    local o = order("mow", mower, rake)
    lu.assertEquals({ o:roleOf(8), o:roleOf(9) }, { "mow", "rake" })
end

-- Scenario: What does not fit has no role
function TestOrder:testWhatDoesNotFitMowingHasNoRole()
    local o = order("mow", chopper, wagon1, truck)
    lu.assertNil(o:roleOf(1))
    lu.assertNil(o:roleOf(3))
    lu.assertNil(o:roleOf(7))
    lu.assertNil(order("chop", mower):roleOf(8))
    lu.assertNil(order("thresh", rake):roleOf(9))
end

-- Scenario: No mower, no start
function TestOrder:testMowingStartsWithAMowerOrARake()
    lu.assertEquals({ order("mow", chopper):start() }, { false, "noMower" })
    -- (whether a rake alone is enough depends on the field: order.Desk knows it)
    lu.assertTrue(order("mow", rake):start())
    lu.assertTrue(order("mow", mower):start())
end

function TestOrder:testTheBiggerAugerWagonStandsAtTheEdge()
    local o = order("thresh", combine, auger2, auger1)
    lu.assertEquals({ o:roleOf(6), o:roleOf(5) }, { "edge", "transfer" })
    o:remove(5)
    lu.assertEquals(o:roleOf(6), "transfer", "alone it drives to the combine")
end

function TestOrder:testWhatARigWouldDoBeforeItIsIn()
    local o = order("chop", chopper)
    lu.assertEquals(o:wouldDo(wagon1), "haul")
    lu.assertNil(o:wouldDo(combine))
    lu.assertNil(o:roleOf(3), "asking does not put it in")
    -- the bigger one would go to the edge, and only then
    o = order("thresh", combine, auger1)
    lu.assertEquals(o:wouldDo(auger2), "edge")
    lu.assertEquals(o:roleOf(5), "transfer")
end

function TestOrder:testARigIsInOnlyOnce()
    local o = order("chop", wagon1, wagon1)
    lu.assertEquals(#o.rigs, 1)
    lu.assertTrue(o:remove(3))
    lu.assertFalse(o:remove(3))
    lu.assertEquals(#o.rigs, 0)
end

function TestOrder:testWithoutAHarvesterItCannotStart()
    local o = order("chop", wagon1, wagon2)
    lu.assertEquals({ o:start() }, { false, "noHarvester" })
    lu.assertEquals(o.state, "ready")
    -- the wrong one is none either
    o:add(combine)
    lu.assertEquals({ o:start() }, { false, "noHarvester" })
    o:add(chopper)
    lu.assertTrue(o:start())
    lu.assertEquals(o.state, "running")
end

local function running()
    local o = order("chop", chopper, wagon1, wagon2)
    o:start()
    return o
end

function TestOrder:testAPausedUnloaderIsReplacedAfterAWhile()
    local o = running()
    lu.assertTrue(o:pause(3))
    for _ = 1, 29 do lu.assertEquals(o:update(1), {}) end
    lu.assertFalse(o:isReplaced(3))
    o:update(0.5)
    lu.assertEquals(o:update(0.6), { 3 }, "said once, when it happens")
    lu.assertEquals(o:update(1), {})
    lu.assertTrue(o:isReplaced(3))
    lu.assertEquals(o:roleOf(3), "haul", "it is still in the order")
    -- let go on it is one of those to come next
    lu.assertEquals(o:goOn(3), "next")
    lu.assertFalse(o:isPaused(3))
    lu.assertFalse(o:isReplaced(3))
end

function TestOrder:testReplacedAtOnce()
    local o = running()
    o:pause(3)
    lu.assertTrue(o:replaceNow(3))
    lu.assertEquals(o:update(0.05), { 3 })
    lu.assertFalse(o:replaceNow(3), "only once")
    lu.assertFalse(o:replaceNow(4), "only a paused one")
end

--- whoever drives could not have it replaced (no silo, say): it keeps its place, paused; time does not replace it again, a
--- press does try again
function TestOrder:testNotReplacedItKeepsItsPlace()
    local o = running()
    o:pause(3)
    lu.assertEquals(o:update(31), { 3 })
    o:keep(3)
    lu.assertTrue(o:isPaused(3))
    lu.assertFalse(o:isReplaced(3))
    lu.assertTrue(o:isKept(3))
    lu.assertEquals(o:update(60), {}, "not by time again")
    lu.assertFalse(o:isReplaced(3))
    lu.assertTrue(o:replaceNow(3))
    lu.assertEquals(o:update(0.05), { 3 }, "pressed: once more")
    lu.assertEquals(o:goOn(3), "next")
    lu.assertFalse(o:isKept(3))
end

function TestOrder:testLetGoOnInTimeItGoesOnWhereItWas()
    local o = running()
    o:pause(3)
    o:update(20)
    lu.assertEquals(o:goOn(3), "asBefore")
    -- the next pause begins anew
    o:pause(3)
    lu.assertEquals(o:update(20), {})
end

function TestOrder:testOnlyUnloadersOfARunningOrderCanBePausedSoFar()
    local o = running()
    lu.assertEquals({ o:pause(1) }, { false, "notThisRole" })
    lu.assertEquals({ o:pause(99) }, { false, "notInOrder" })
    lu.assertEquals({ order("chop", chopper, wagon1):pause(3) }, { false, "notRunning" })
end

function TestOrder:testAHopperHaulsGrainOnly()
    local hopper = { id = 8, kind = "hopper", capacity = 20000 }
    lu.assertEquals(order("thresh", combine):wouldDo(hopper), "haul")
    lu.assertNil(order("chop", chopper):wouldDo(hopper))
end

function TestOrder:testStoppedItIsAsBeforeItStarted()
    local o = running()
    o:pause(3)
    o:stop()
    lu.assertEquals(o.state, "ready")
    lu.assertFalse(o:isPaused(3))
    lu.assertEquals(#o.rigs, 3)
    lu.assertTrue(o:start())
end

function TestOrder:testTheWorkIsChangedOnlyBeforeItStarts()
    local o = order("chop", combine, truck)
    o:setWork("thresh")
    lu.assertEquals(o:roleOf(2), "harvest")
    o:start()
    o:setWork("chop")
    lu.assertEquals(o.work, "thresh")
end

TestNames = {}

function TestNames:testEachRigHasANameOfItsOwn()
    local names = Names.new({ chopper = "Chopper", loaderWagon = "Unloader", tipper = "Unloader" })
    lu.assertEquals({ names:of(chopper), names:of(wagon1), names:of(wagon2), names:of(truck) },
            { "Chopper 1", "Unloader 1", "Unloader 2", "Unloader 3" })
    lu.assertEquals(names:of(wagon1), "Unloader 1", "it keeps it")
end

function TestNames:testThePlayerChangesIt()
    local names = Names.new({ loaderWagon = "Unloader" })
    names:of(wagon1)
    lu.assertTrue(names:set(wagon1, "  The green one "))
    lu.assertEquals(names:of(wagon1), "The green one")
    lu.assertFalse(names:set(wagon1, "   "), "not without a name")
    lu.assertEquals(names:of(wagon1), "The green one")
    -- one that is taken is not given out again
    names:set(wagon1, "Unloader 1")
    lu.assertEquals(names:of(wagon2), "Unloader 2")
end

function TestNames:testANameItHadElsewhere()
    local names = Names.new({ loaderWagon = "Unloader" })
    -- (AutoDrive keeps one for each vehicle: the machine's own one unless the player has changed it)
    lu.assertEquals(names:of({ id = 8, kind = "loaderWagon", machine = "1050 Vario", known = "1050 Vario" }), "Unloader 1")
    lu.assertEquals(names:of({ id = 9, kind = "loaderWagon", machine = "1050 Vario", known = "Max" }), "Max")
end


function TestNames:testTheyAreKept()
    local names = Names.new({ loaderWagon = "Unloader" })
    names:of(wagon1)
    names:set(wagon2, "Max")
    local again = Names.new({ loaderWagon = "Unloader" }, names.given)
    lu.assertEquals({ again:of(wagon2), again:of(wagon1) }, { "Max", "Unloader 1" })
end
