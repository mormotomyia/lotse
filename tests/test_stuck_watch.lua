--[[
StuckWatch: a vehicle that wants to drive and does not move is stuck (decided by the user: "sobald die stuck sind,
sind sie nie wieder unstuck ... die Häcksler müssen ansagen, hier geht nichts"). It says so, with the vehicle in its
way, and the one of the two with the lower priority makes way (agreed: the lower priority gives way completely;
chopper > full to the silo > called > going to park). Two choppers: announced, nobody backs off.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/StuckWatch.lua")

local function v(key, x, z, wants, rank, dirX, dirZ)
    return { key = key, pose = { x = x, z = z, dirX = dirX or 0, dirZ = dirZ or 1 }, wants = wants, rank = rank }
end

--- runs `seconds` of updates of 0.05 s with the same vehicles; all announcements
local function run(w, seconds, vehicles)
    local all = {}
    for _ = 1, math.floor(seconds / 0.05 + 0.5) do
        for _, r in ipairs(w:update(0.05, vehicles)) do
            table.insert(all, r)
        end
    end
    return all
end

TestStuckWatch = {}

function TestStuckWatch:testWantingToDriveAndNotMovingForStuckTimeIsStuck()
    local w = StuckWatch.new()
    local vehicles = { v("H1", 0, 0, true, StuckWatch.CHOPPER), v("A5", 0, 8, true, 2) }
    lu.assertEquals(#run(w, StuckWatch.DEFAULTS.stuckTime - 0.2, vehicles), 0, "not yet")
    local r = run(w, 0.4, vehicles)
    lu.assertTrue(#r >= 1)
    lu.assertEquals(r[1].stuck, "H1")
    lu.assertEquals(r[1].blocker, "A5", "the one in its way")
    lu.assertEquals(r[1].yielder, "A5", "the unloader makes way for the chopper")
    lu.assertNotNil(r[1].why)
end

function TestStuckWatch:testStandingOnPurposeOrMovingIsNotStuck()
    local w = StuckWatch.new()
    lu.assertEquals(#run(w, 10, { v("H1", 0, 0, false, StuckWatch.CHOPPER), v("A5", 0, 8, false, 2) }), 0)
    -- moving: a new place every update
    local h = v("H1", 0, 0, true, StuckWatch.CHOPPER)
    for i = 1, 200 do
        h.pose.z = i * 0.1
        lu.assertEquals(#w:update(0.05, { h, v("A5", 0, 50, false, 2) }), 0)
    end
end

function TestStuckWatch:testTheBlockerIsTheNearestOneInTheWayItWantsToDrive()
    local w = StuckWatch.new()
    -- B is nearer but behind it, C is ahead
    local r = run(w, 3.5, { v("A", 0, 0, true, 2), v("B", 0, -6, false, 1), v("C", 0, 9, false, 1) })
    lu.assertEquals(r[1].blocker, "C")
    lu.assertEquals(r[1].yielder, "C", "lower priority")
end

function TestStuckWatch:testTheLowerPriorityMakesWayEvenIfItIsTheStuckOne()
    local w = StuckWatch.new()
    local r = run(w, 3.5, { v("A1", 0, 0, true, 2), v("H2", 0, 9, false, StuckWatch.CHOPPER) })
    lu.assertEquals(r[1].stuck, "A1")
    lu.assertEquals(r[1].blocker, "H2")
    lu.assertEquals(r[1].yielder, "A1", "an unloader never pushes a chopper away")
    -- equal priority: the greater id
    w = StuckWatch.new()
    r = run(w, 3.5, { v("A1", 0, 0, true, 2), v("A2", 0, 9, true, 2, 0, -1) })
    lu.assertEquals(r[1].yielder, "A2")
end

function TestStuckWatch:testTwoChoppersAreAnnouncedButNobodyBacksOff()
    local w = StuckWatch.new()
    local r = run(w, 3.5, { v("H1", 0, 0, true, StuckWatch.CHOPPER), v("H2", 0, 9, true, StuckWatch.CHOPPER, 0, -1) })
    lu.assertTrue(#r >= 1)
    lu.assertNil(r[1].yielder)
end

function TestStuckWatch:testNobodyNearIsAnnouncedWithoutABlocker()
    local w = StuckWatch.new()
    local r = run(w, 3.5, { v("A1", 0, 0, true, 2), v("A2", 0, 80, false, 2) })
    lu.assertEquals(#r, 1)
    lu.assertNil(r[1].blocker)
    lu.assertNil(r[1].yielder)
end

function TestStuckWatch:testItIsSaidAgainOnlyAfterAnotherStuckTime()
    local w = StuckWatch.new()
    local r = run(w, 2 * StuckWatch.DEFAULTS.stuckTime + 0.2, { v("H1", 0, 0, true, StuckWatch.CHOPPER), v("A5", 0, 8, false, 2) })
    lu.assertEquals(#r, 2)
end
