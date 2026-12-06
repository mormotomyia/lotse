--[[
NarrowPassages: a passage only one unloader wide (the cross lane, a cut between standing crop) is like a single-lane
bridge (decided by the user): in it everybody drives the same way; one coming the other way waits before it until
it is free. Of two that want in, the one with the higher priority goes first, unless the other is already in it.
A stretch (UnloaderNavigator:narrowStretches) has cells = { [key] = {dx, dz} }: the grid cells it covers and the
direction it is driven there.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/NarrowPassages.lua")

--- a stretch along x = 300 from z0 to z1 (driven that way), cells of 4 m
local function stretch(z0, z1)
    local s = { cells = {} }
    local dz = z1 > z0 and 1 or -1
    for z = z0, z1, 4 * dz do
        s.cells[NarrowPassages.key(300, z)] = { dx = 0, dz = dz }
    end
    return s
end

TestNarrowPassages = {}

function TestNarrowPassages:testAFreePassageIsGranted()
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("A", stretch(30, 170), 1))
    lu.assertTrue(p:holds("A"))
end

function TestNarrowPassages:testOneComingTheOtherWayWaits()
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("A", stretch(30, 170), 1))
    lu.assertFalse(p:request("B", stretch(170, 30), 1))
    lu.assertFalse(p:holds("B"))
    p:release("A")
    lu.assertTrue(p:request("B", stretch(170, 30), 1), "free again")
end

function TestNarrowPassages:testTheSameWayOthersMayFollow()
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("A", stretch(30, 170), 1))
    lu.assertTrue(p:request("B", stretch(50, 120), 1))
end

function TestNarrowPassages:testOtherPassagesDoNotCount()
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("A", stretch(30, 100), 1))
    lu.assertTrue(p:request("B", stretch(170, 110), 1))
end

function TestNarrowPassages:testTheHigherPriorityGoesFirstUnlessTheOtherIsAlreadyIn()
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("A", stretch(30, 170), 1))
    lu.assertTrue(p:request("B", stretch(170, 30), 3), "A is not in it yet")
    lu.assertFalse(p:holds("A"))
    lu.assertFalse(p:request("A", stretch(30, 170), 1))
    p:release("B")
    lu.assertTrue(p:request("A", stretch(30, 170), 1))
    p:enter("A")
    lu.assertFalse(p:request("B", stretch(170, 30), 3), "A is in it: it drives through")
end

function TestNarrowPassages:testIsSomebodyInItsPassage()
    local p = NarrowPassages.new()
    p:request("A", stretch(30, 170), 1)
    lu.assertTrue(p:isIn("A", 300, 100))
    lu.assertFalse(p:isIn("A", 300, 190))
    lu.assertFalse(p:isIn("B", 300, 100), "B holds none")
end

function TestNarrowPassages:testOneInItTakesItFromOneComingTheOtherWayNotYetInIt()
    -- decided by the user: the full unloader backs out of a cut, the next one waits before it
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("B", stretch(30, 170), 2))
    lu.assertTrue(p:request("A", stretch(170, 30), 3, true))
    lu.assertFalse(p:holds("B"), "B loses it")
    lu.assertFalse(p:request("B", stretch(30, 170), 2), "and waits")
end

function TestNarrowPassages:testWhoComesTheOtherWayAtAPoint()
    local p = NarrowPassages.new()
    p:request("A", stretch(170, 30), 3, true)
    lu.assertEquals(p:oncoming("B", 300, 100, 0, 1), "A", "B drives north into A coming south")
    lu.assertNil(p:oncoming("B", 300, 100, 0, -1), "the same way")
    lu.assertNil(p:oncoming("B", 300, 190, 0, 1), "not in it")
    lu.assertNil(p:oncoming("A", 300, 100, 0, 1), "its own")
end

function TestNarrowPassages:testOneAlreadyInItIsGrantedAnyway()
    -- it planned its way from inside the passage (e.g. at its chopper in a cut): it cannot wait outside
    local p = NarrowPassages.new()
    lu.assertTrue(p:request("A", stretch(30, 170), 1))
    lu.assertTrue(p:request("B", stretch(170, 30), 1, true))
    lu.assertTrue(p:holds("B"))
end
