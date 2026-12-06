--[[
SimLoss: the loss of a simulated run (decided by the user, 2026-12-05), so that every run can be judged by one number
and every penalty can be found in the animation. Measured by the simulation only, the mod decides nothing here.
  wait       a chopper stands for want of an unloader at its pipe although it has called one and an unloader is free:
             duration^2 per episode (s^2)
  miss       an unloader arrives at the end of its way to its chopper and is not in its place: (the distance it drives
             after that until it is in its place)^2 (m^2)
  cross      an unloader drives over a point of another vehicle's way that the other one would reach within the next
             crossHorizon s (a chopper: its next crossCourse m of course): 1 per crossing
  collision  the outlines of two vehicles overlap: collisionPenalty per collision
]]
local lu = require("luaunit")
dofile(ROOT .. "/tests/sim/Loss.lua")

TestLoss = {}

function TestLoss:testDefaults()
    local d = SimLoss.DEFAULTS
    lu.assertEquals(d.crossHorizon, 30)
    lu.assertEquals(d.crossCourse, 200)
    lu.assertEquals(d.collisionPenalty, 1000)
end

function TestLoss:testAChopperWaitingWhileAnUnloaderIsFreeCostsTheSquareOfTheWait()
    local l = SimLoss.new()
    for i = 1, 100 do
        l:chopperWaiting(i * 0.1, "H1", true, true, 0.1)            -- 10 s
    end
    l:chopperWaiting(10.1, "H1", false, true, 0.1)                   -- ends
    lu.assertAlmostEquals(l.parts.wait, 100, 1e-6)
    lu.assertEquals(#l.events, 1)
    local e = l.events[1]
    lu.assertEquals({ e.kind, e.id }, { "wait", "H1" })
    lu.assertAlmostEquals(e.t, 0.1, 1e-9)
    lu.assertAlmostEquals(e.duration, 10, 1e-6)
end

function TestLoss:testWaitingWithoutAFreeUnloaderCostsNothing()
    local l = SimLoss.new()
    for i = 1, 100 do
        l:chopperWaiting(i * 0.1, "H1", true, false, 0.1)
    end
    l:finish(10)
    lu.assertEquals(l.parts.wait, 0)
end

function TestLoss:testAnOpenWaitIsCountedAtTheEnd()
    local l = SimLoss.new()
    for i = 1, 50 do
        l:chopperWaiting(i * 0.1, "H2", true, true, 0.1)
    end
    l:finish(5)
    lu.assertAlmostEquals(l.parts.wait, 25, 1e-6)
    lu.assertTrue(l.events[1].open)
end

function TestLoss:testMissingTheTargetCostsTheSquareOfTheWayAfterwards()
    local l = SimLoss.new()
    l:arrived(100, "A1", 10, 20)
    l:moved("A1", 6)
    l:moved("A1", 4)
    l:inPlace(110, "A1")
    lu.assertAlmostEquals(l.parts.miss, 100, 1e-9)
    lu.assertEquals({ l.events[1].kind, l.events[1].id, l.events[1].distance }, { "miss", "A1", 10 })
    -- arriving in its place: nothing
    l:arrived(200, "A2", 0, 0)
    l:inPlace(200, "A2")
    lu.assertAlmostEquals(l.parts.miss, 100, 1e-9)
    lu.assertEquals(#l.events, 1)
end

function TestLoss:testOneCrossingCountsOnceWhileItIsOnTheOthersWay()
    local l = SimLoss.new()
    l:onWayOf(10, "A1", "H2", true, 5, 5)
    l:onWayOf(10.5, "A1", "H2", true, 5, 6)
    l:onWayOf(11, "A1", "H2", false)
    lu.assertEquals(l.parts.cross, 1)
    l:onWayOf(20, "A1", "H2", true, 9, 9)                          -- again later: a second crossing
    lu.assertEquals(l.parts.cross, 2)
    lu.assertEquals({ l.events[1].kind, l.events[1].id, l.events[1].other }, { "cross", "A1", "H2" })
end

function TestLoss:testACollisionCostsThePenaltyOncePerContact()
    local l = SimLoss.new()
    l:touching(5, "A1", "A2", true, 1, 1)
    l:touching(5.1, "A1", "A2", true, 1, 1)
    lu.assertEquals(l.parts.collision, SimLoss.DEFAULTS.collisionPenalty)
    l:touching(6, "A1", "A2", false)
    l:touching(7, "A2", "A1", true, 1, 1)                           -- the same pair, the other way round
    lu.assertEquals(l.parts.collision, 2 * SimLoss.DEFAULTS.collisionPenalty)
end

function TestLoss:testTheTotalIsTheSumOfItsParts()
    local l = SimLoss.new()
    l:onWayOf(1, "A1", "A2", true, 0, 0)
    l:touching(2, "A1", "A2", true, 0, 0)
    lu.assertEquals(l:total(), 1 + SimLoss.DEFAULTS.collisionPenalty)
end

function TestLoss:testOutlinesOverlap()
    -- rectangles {x, z, yaw, front, rear, width}
    local a = { x = 0, z = 0, yaw = 0, front = 4, rear = 12, width = 3 }
    lu.assertTrue(SimLoss.overlap(a, { x = 2, z = 0, yaw = 0, front = 4, rear = 12, width = 3 }))
    lu.assertFalse(SimLoss.overlap(a, { x = 3.1, z = 0, yaw = 0, front = 4, rear = 12, width = 3 }))
    lu.assertTrue(SimLoss.overlap(a, { x = 0, z = 5, yaw = math.pi / 2, front = 4, rear = 4, width = 3 }))
    lu.assertFalse(SimLoss.overlap(a, { x = 0, z = 9, yaw = math.pi / 2, front = 4, rear = 4, width = 3 }))
end

-- the whole loss (decided by the user, 2026-12-05: aligned with every problem the user named, stricter if in doubt)

function TestLoss:testEveryKindHasItsCost()
    local c = SimLoss.COST
    lu.assertEquals(c.called(10), 100)                  -- called, but standing and not in its place: s^2
    -- in standing crop over the whole run (decided by the user): the 15th second costs as much as driving once round
    -- the field (cropDetour s of driving: 1 per s); after that every further second twice the one before: nothing is
    -- forbidden, it only becomes too expensive (a soft preference of the loss)
    lu.assertEquals(SimLoss.DEFAULTS.cropLimit, 15)
    local l = SimLoss.new({ cropDetour = 67 })
    lu.assertAlmostEquals(l:cropCost(15) - l:cropCost(14), 67, 1e-9)
    lu.assertTrue(l:cropCost(1) < 1, "once in a while a short drive through it is cheap")
    lu.assertTrue(l:cropCost(15.001) - l:cropCost(15) < 1, "no jump at 15 s")
    local function second(n) return l:cropCost(n) - l:cropCost(n - 1) end
    lu.assertAlmostEquals(second(17) / second(16), 2, 1e-9, "each further second twice the one before")
    lu.assertTrue(second(16) > 67 and second(16) < 3 * 67)
    lu.assertTrue(second(25) > 500 * 67, "prohibitively expensive")
    lu.assertEquals(c.road(2), 80)                      -- standing on the road: 10 s^3
    lu.assertEquals(c.wrongWay(2), 80)                  -- against the direction of a lane: 10 s^3
    lu.assertEquals(c.lane(2), 80)                      -- same lane closer than 15 m: 10 s^3
    lu.assertEquals(c.notInBay(7), 7)                   -- not called and not in its bay: 1 per s
    lu.assertEquals(c.side(5), 5)                       -- beside the chopper on the side it did not ask for: 1 per s
    lu.assertEquals(c.gap(2), 0)                        -- harvesting without an unloader at the pipe: up to 2 m is agreed
    lu.assertEquals(c.gap(3), 27)                       -- beyond that the whole stretch: m^3
    lu.assertEquals(SimLoss.DEFAULTS.narrowTurnPenalty, 1000)
    lu.assertEquals(SimLoss.DEFAULTS.loopPenalty, 100)
    lu.assertEquals(SimLoss.DEFAULTS.exitPenalty, 500)
    lu.assertEquals(SimLoss.DEFAULTS.unfinishedPenalty, 1e6)
end

function TestLoss:testAnEpisodeCostsWhenItEnds()
    local l = SimLoss.new()
    for i = 1, 20 do l:span("road", "A1", "A1", true, i * 0.1, 0.1, 5, 5) end        -- 2 s
    l:span("road", "A1", "A1", false, 2.1)
    lu.assertAlmostEquals(l.parts.road, 80, 1e-6)
    lu.assertEquals({ l.events[1].kind, l.events[1].id }, { "road", "A1" })
    lu.assertAlmostEquals(l.events[1].amount, 2, 1e-9)
end

function TestLoss:testStandingCropIsOneLossOverTheWholeRun()
    -- decided by the user: five drives through the crop of 2 s each are 10 s, and those cost (not five times 2 s):
    -- else driving through the crop again and again would be the cheaper way
    local l = SimLoss.new({ cropDetour = 67 })
    for k = 1, 5 do
        local id = k % 2 == 0 and "A1" or "A2"
        for i = 1, 20 do l:span("crop", id, id, true, k * 100 + i * 0.1, 0.1, k, k) end
        l:span("crop", id, id, false, k * 100 + 2.1)
    end
    lu.assertEquals(l.parts.crop, 0, "nothing per drive")
    lu.assertEquals(#l.events, 5, "every drive is listed, to jump to")
    l:finish(1000, true)
    lu.assertAlmostEquals(l.parts.crop, l:cropCost(10), 1e-9)
    lu.assertAlmostEquals(l:cropCost(10), 67 / (15 ^ 3 - 14 ^ 3) * 10 ^ 3, 1e-9)
end

function TestLoss:testEveryFurtherLaneChangeWithoutReasonCostsTwiceAsMuch()
    local l = SimLoss.new()
    l:laneChange(100, "A1")
    l:laneChange(105, "A1")
    l:laneChange(108, "A1")
    lu.assertEquals(l.parts.flap, 10 + 20 + 40)
    l:laneChange(108, "A2")                               -- another unloader starts at 10
    lu.assertEquals(l.parts.flap, 80)
    l:laneChange(200, "A1")                               -- 60 s calm: back to 10
    lu.assertEquals(l.parts.flap, 90)
end

function TestLoss:testFlatPenalties()
    local l = SimLoss.new()
    l:flat("narrowTurn", "A1", 5, 1, 2)
    l:flat("loop", "A2", 6, 1, 2)
    l:flat("exit", "A3", 7, 1, 2)
    lu.assertEquals(l.parts.narrowTurn, 1000)
    lu.assertEquals(l.parts.loop, 100)
    lu.assertEquals(l.parts.exit, 500)
end

function TestLoss:testTheTimeOfTheRunAndAnUnfinishedField()
    local l = SimLoss.new()
    l:finish(1800, true)
    lu.assertEquals(l.parts.time, 1800)
    local m = SimLoss.new()
    m:finish(3600, false)
    lu.assertEquals(m.parts.time, 3600 + 1e6)
end
