--[[
Right of way on the road network (lesson 3, features/right_of_way.feature).

The network side: junction areas (merges, splits and lanes that cross, clustered), each with its approaches, their
rank (the ring of a roundabout 3, a traffic-system road 2, a recorded path 1), their stop lines, the paths through
the area and, per pair of paths, the priority (decided by the user 2026-12-08 and 2026-12-10):
  1. the ring of a roundabout first;
  2. road (AutoDrive flag 2) before yard path;
  3. equal rank: right before left;
  4. a left-turner yields to oncoming traffic; when both opposing vehicles turn left, the first to arrive goes.
Two placements of the stop lines (the comparison the user asked for, 2026-12-10):
  "area"   before the junction area (the area clusters merges, splits and lanes that cross);
  "merge"  today's: before every merge, on the branch (inside a crossing).

Fixtures from network.ADBuild (x east, z south): the 4-way crossing (arms S, W, N, E, lanes 4 m apart, each inbound
lane splits 12 m from the centre into right, straight on and left), the T-junction (S, W, E), the yard path joining a
road; and the roundabout of lesson 2 (network.ADRoundabout).
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local ADBuild = require("network.ADBuild")
local ADRoundabout = require("network.ADRoundabout")

local function crossing(arms)
    local g = ADBuild.crossing(arms and { arms = arms } or nil)
    AD.prepare(g)
    return g
end

local function prepared(g)
    AD.prepare(g)
    return g
end

--- the area whose nodes include node id
local function areaOf(areas, id)
    for _, a in ipairs(areas) do
        if a.nodeSet[id] then return a end
    end
end

--- the approach of an area whose entry edge starts at a node of the inbound lane of arm k
local function approachFrom(g, area, k)
    local split = g.arm[k].split.id
    for i, ap in ipairs(area.approaches) do
        if ap.entry == split then return ap, i end
    end
end

--- the path of an area from arm `from` to arm `to` (crossing fixture)
local function pathOf(g, area, from, to)
    local _, ai = approachFrom(g, area, from)
    local merge = g.arm[to].merge.id
    for _, p in ipairs(area.paths) do
        if p.approach == ai and p.nodes[#p.nodes] == merge then return p end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- rings and lanes that cross

TestRightOfWayNetwork = {}

function TestRightOfWayNetwork:testTheRoundaboutHasOneRingAndTheCrossingNone()
    local g = prepared(ADRoundabout.build())
    local rings = AD.rings(g)
    lu.assertEquals(#rings, 1)
    lu.assertAlmostEquals(rings[1].radius, 20, 0.5)
    lu.assertTrue(#rings[1].nodes > 40)
    -- every ring node 20 m from the centre
    for _, id in ipairs(rings[1].nodes) do
        local n = g.byId[id]
        lu.assertAlmostEquals(math.sqrt(n.x * n.x + n.z * n.z), 20, 0.01)
    end
    lu.assertEquals(#AD.rings(crossing()), 0)
end

function TestRightOfWayNetwork:testLanesThatCrossWithoutANodeAreFound()
    local g = crossing()
    local cs = AD.crossings(g)
    -- the straight branches cross each other (4 x 2 x 2 / 2 = 8 crossing points between the straights, each crossing
    -- of two straights once) and the left arcs cross the straights and each other
    lu.assertTrue(#cs >= 8, "crossings: " .. #cs)
    for _, c in ipairs(cs) do
        lu.assertNotEquals(c.a[1], c.b[1])
        lu.assertNotEquals(c.a[1], c.b[2])
        lu.assertNotEquals(c.a[2], c.b[1])
        lu.assertNotEquals(c.a[2], c.b[2])
        lu.assertTrue(math.abs(c.x) < 12.01 and math.abs(c.z) < 12.01, "inside the crossing")
    end
    lu.assertEquals(#AD.crossings(prepared(ADBuild.yard())), 0)
end

---------------------------------------------------------------------------------------------------------------------
-- junction areas

function TestRightOfWayNetwork:testTheFourWayCrossingIsOneAreaWithFourEqualApproaches()
    local g = crossing()
    local areas = AD.junctionAreas(g, { mode = "area" })
    lu.assertEquals(#areas, 1)
    local a = areas[1]
    lu.assertEquals(#a.approaches, 4)
    for _, ap in ipairs(a.approaches) do
        lu.assertEquals(ap.rank, 2, "flag 2: the traffic system")
        lu.assertFalse(ap.priority)
        lu.assertNotNil(ap.stop)
    end
    -- 4 approaches x 3 ways each
    lu.assertEquals(#a.paths, 12)
    lu.assertNotNil(a.polygon)
    lu.assertTrue(#a.polygon >= 3)
end

function TestRightOfWayNetwork:testTheTJunctionIsOneAreaWithThreeApproaches()
    local g = crossing({ "S", "W", "E" })
    local areas = AD.junctionAreas(g, { mode = "area" })
    lu.assertEquals(#areas, 1)
    lu.assertEquals(#areas[1].approaches, 3)
    lu.assertEquals(#areas[1].paths, 6)
end

function TestRightOfWayNetwork:testTheRoundaboutHasOneAreaPerEntryAndTheRingHasPriority()
    local g = prepared(ADRoundabout.build())
    local areas = AD.junctionAreas(g, { mode = "area" })
    lu.assertEquals(#areas, 4)
    for _, a in ipairs(areas) do
        lu.assertEquals(#a.approaches, 2)
        local ring, entry
        for _, ap in ipairs(a.approaches) do
            if ap.rank == 3 then ring = ap else entry = ap end
        end
        lu.assertNotNil(ring, "the ring's approach")
        lu.assertTrue(ring.priority)
        lu.assertNil(ring.stop, "no stop line on the ring")
        lu.assertFalse(entry.priority)
        lu.assertNotNil(entry.stop)
        -- the entry's stop line clear of the ring (its middle line 20 m round the centre)
        local r = math.sqrt(entry.stop.x ^ 2 + entry.stop.z ^ 2)
        lu.assertTrue(r - 20 >= 3.4, "clear of the ring: " .. r)
    end
end

function TestRightOfWayNetwork:testARoadGoesBeforeAYardPath()
    local g = prepared(ADBuild.yard())
    local areas = AD.junctionAreas(g, { mode = "area" })
    lu.assertEquals(#areas, 1)
    local road, yard
    for _, ap in ipairs(areas[1].approaches) do
        if ap.rank == 2 then road = ap else yard = ap end
    end
    lu.assertTrue(road.priority)
    lu.assertNil(road.stop)
    lu.assertEquals(yard.rank, 1)
    lu.assertFalse(yard.priority)
    lu.assertTrue(yard.stop.z > 3.4, "the yard's stop line clear of the road: " .. yard.stop.z)
end

---------------------------------------------------------------------------------------------------------------------
-- stop lines: (a) before the area, (b) today's, before the merges

function TestRightOfWayNetwork:testAreaStopLinesLieBeforeTheSplitClearOfEveryOtherLane()
    local g = crossing()
    local a = AD.junctionAreas(g, { mode = "area" })[1]
    for _, k in ipairs({ "S", "W", "N", "E" }) do
        local ap = approachFrom(g, a, k)
        lu.assertNotNil(ap, k)
        local split = g.arm[k].split
        -- on the inbound lane, at or before the split (12 m from the centre)
        lu.assertTrue(ap.stop.dist >= 0, k .. ": before the split")
        local r = math.max(math.abs(ap.stop.x), math.abs(ap.stop.z))
        lu.assertTrue(r >= 12 - 1e-6, k .. ": outside the crossing, " .. r)
        lu.assertAlmostEquals(math.sqrt((ap.stop.x - split.x) ^ 2 + (ap.stop.z - split.z) ^ 2), ap.stop.dist, 0.01)
    end
end

function TestRightOfWayNetwork:testMergeModeKeepsTodaysStopLinesInsideTheCrossing()
    local g = crossing()
    local areas = AD.junctionAreas(g, { mode = "merge" })
    lu.assertEquals(#areas, 4)
    local n = 0
    for _, a in ipairs(areas) do
        lu.assertEquals(#a.approaches, 3)
        for _, ap in ipairs(a.approaches) do
            n = n + 1
            local r = math.max(math.abs(ap.stop.x), math.abs(ap.stop.z))
            lu.assertTrue(r < 12, "inside the crossing: " .. r)
        end
    end
    lu.assertEquals(n, #g.stopLines)
end

---------------------------------------------------------------------------------------------------------------------
-- priority and conflicts between paths, computed once

function TestRightOfWayNetwork:testRightBeforeLeftAtEqualRoads()
    local g = crossing()
    local a = AD.junctionAreas(g, { mode = "area" })[1]
    -- from S going straight on (north) and from E going straight on (west): E comes from S's right
    local sn, ew = pathOf(g, a, "S", "N"), pathOf(g, a, "E", "W")
    lu.assertEquals(AD.pathPriority(a, sn, ew), -1, "E first")
    lu.assertEquals(AD.pathPriority(a, ew, sn), 1)
    -- from W straight on: S comes from W's right
    local we = pathOf(g, a, "W", "E")
    lu.assertEquals(AD.pathPriority(a, sn, we), 1, "S first")
end

function TestRightOfWayNetwork:testALeftTurnerYieldsToOncomingTraffic()
    local g = crossing()
    local a = AD.junctionAreas(g, { mode = "area" })[1]
    local sLeft, nStraight, nLeft = pathOf(g, a, "S", "W"), pathOf(g, a, "N", "S"), pathOf(g, a, "N", "E")
    lu.assertEquals(sLeft.turn, "left")
    lu.assertEquals(nStraight.turn, "straight")
    lu.assertEquals(pathOf(g, a, "S", "E").turn, "right")
    lu.assertEquals(AD.pathPriority(a, sLeft, nStraight), -1, "the oncoming one first")
    lu.assertEquals(AD.pathPriority(a, nStraight, sLeft), 1)
    lu.assertEquals(AD.pathPriority(a, sLeft, nLeft), 0, "both left: the first to arrive")
end

function TestRightOfWayNetwork:testOpposingLeftTurnersPassEachOtherAndCrossingWaysConflict()
    local g = crossing()
    local a = AD.junctionAreas(g, { mode = "area" })[1]
    local D = 4.9            -- two rigs' corridors (2 x (2.9 / 2 + 0.5)) and 1 m
    lu.assertNil(AD.conflictBox(a, pathOf(g, a, "S", "W"), pathOf(g, a, "N", "E"), D), "5.9 m apart")
    local box = AD.conflictBox(a, pathOf(g, a, "S", "N"), pathOf(g, a, "W", "E"), D)
    lu.assertNotNil(box)
    lu.assertFalse(box.shared)
    -- on S's way: round the W lane (z = 2, 14 m after S's split at z = 12) with D each side
    lu.assertAlmostEquals(box.a0, 10 - D, 0.5)   -- (sampled every 0.5 m)
    -- through when its trailer is through too: 0.85 m to the hitch, 7.56 m on to the Cargos 760's pivot
    lu.assertAlmostEquals(box.a1, 10 + D + 0.85 + 7.56, 0.5)
    local shared = AD.conflictBox(a, pathOf(g, a, "S", "W"), pathOf(g, a, "E", "W"), D)
    lu.assertNotNil(shared)
    lu.assertTrue(shared.shared, "both go on in the lane to the west")
    lu.assertAlmostEquals(shared.a1, pathOf(g, a, "S", "W").length, 1e-6)
    -- oncoming lanes 4 m apart are no conflict
    lu.assertNil(AD.conflictBox(a, pathOf(g, a, "S", "N"), pathOf(g, a, "N", "S"), D))
    -- the same approach: a queue, no conflict
    lu.assertNil(AD.conflictBox(a, pathOf(g, a, "S", "N"), pathOf(g, a, "S", "W"), D))
end

function TestRightOfWayNetwork:testTheRingGoesFirst()
    local g = prepared(ADRoundabout.build())
    for _, a in ipairs(AD.junctionAreas(g, { mode = "area" })) do
        local ringPath, entryPath
        for _, p in ipairs(a.paths) do
            if a.approaches[p.approach].rank == 3 then ringPath = p else entryPath = p end
        end
        lu.assertEquals(AD.pathPriority(a, ringPath, entryPath), 1)
        lu.assertEquals(AD.pathPriority(a, entryPath, ringPath), -1)
        local box = AD.conflictBox(a, entryPath, ringPath, 4.9)
        lu.assertTrue(box.shared)
    end
end

function TestRightOfWayNetwork:testAreasAreComputedOncePerMode()
    local g = crossing()
    lu.assertIs(AD.junctionAreas(g, { mode = "area" }), AD.junctionAreas(g, { mode = "area" }))
    lu.assertNotIs(AD.junctionAreas(g, { mode = "area" }), AD.junctionAreas(g, { mode = "merge" }))
    -- the lookups Traffic uses: an approach by its entry edge, the paths by approach and exit
    local areas = AD.junctionAreas(g, { mode = "area" })
    local a = areas[1]
    local ap = a.approaches[1]
    local hit = areas.byApproachEdge[ap.edge[1] * AD.KEY + ap.edge[2]]
    lu.assertIs(hit.area, a)
    lu.assertEquals(hit.approach, 1)
end

---------------------------------------------------------------------------------------------------------------------
-- the comparison (the user, 2026-12-10): stop lines (a) before the junction area or (b) today's, inside the crossing
-- before the merges; the 4-way crossing (networks/kreuzung.xml), the user's rigs, rule D and the priority in both.
-- The challenges challenges/l3-7-kreuzung-<n>-<a|b>.json (tools/make_network_scenarios.lua).

local Json = require("Json")
local Lab = require("Lab")

local function challenge(name)
    local f = assert(io.open(LAB .. "/challenges/" .. name .. ".json", "rb"))
    local c = Json.decode(f:read("*a"))
    f:close()
    return c
end

--- the run of a comparison challenge and its numbers: deadlock (nobody moves for 60 s), breaches of rule A, touching
local function compare(name)
    local c = challenge(name)
    local r = Lab.runMany(c, { stuckTime = 60 })
    local touched = 0
    for _, f in ipairs(r.failures) do
        if f:find("touched", 1, true) then touched = touched + 1 end
    end
    local arrived = 0
    for _, v in ipairs(r.vehicles) do
        if v.finished then arrived = arrived + 1 end
    end
    return { r = r, c = c, deadlock = r.stuck or arrived < #r.vehicles, breaches = #r.metrics.breaches,
             touched = touched, time = r.time }
end

local function assertClean(name, n)
    lu.assertFalse(n.deadlock, name .. ": deadlock")
    lu.assertEquals(n.breaches, 0, name .. ": rule A " .. table.concat(n.r.failures, "; "))
    lu.assertEquals(n.touched, 0, name .. ": touching")
    lu.assertTrue(n.r.passed, name .. ": " .. table.concat(n.r.failures, "; "))
    lu.assertNil(n.c.open, name .. " is solved: not open")
end

TestRightOfWayComparison = {}

function TestRightOfWayComparison:testTheFilesSayWhereTheStopLinesAre()
    for k = 1, 4 do
        lu.assertEquals(challenge("l3-7-kreuzung-" .. k .. "-a").junctionMode, "area")
        lu.assertEquals(challenge("l3-7-kreuzung-" .. k .. "-b").junctionMode, "merge")
        local c = challenge("l3-7-kreuzung-" .. k .. "-a")
        lu.assertEquals(c.network, "networks/kreuzung.xml")
        for _, v in ipairs(c.vehicles) do
            lu.assertNotNil(v.route, v.name .. ": its route")
            lu.assertEquals(v.tractor == "fendt1050" or v.tractor == "axion960", true)
        end
    end
end

function TestRightOfWayComparison:testOneTwoOpposingLeftTurnersPassEachOtherInBoth()
    local a, b = compare("l3-7-kreuzung-1-a"), compare("l3-7-kreuzung-1-b")
    assertClean("1-a", a)
    assertClean("1-b", b)
    -- they do not wait for each other: 5.9 m between their ways, two rigs need 4.9 m
    for _, n in ipairs({ a, b }) do
        for _, v in ipairs(n.r.vehicles) do
            lu.assertNil(v.junctions[1].waitFrom, v.name .. " waited")
        end
    end
end

function TestRightOfWayComparison:testTwoWithCrossTrafficOnlyBeforeTheAreaWorks()
    assertClean("2-a", compare("l3-7-kreuzung-2-a"))
    -- (b): the left-turners wait on their arcs, across the lanes of the cross traffic: a deadlock (or, since the
    -- oncoming rule of lesson 4, they go and their trailers touch the cross traffic waiting inside the crossing)
    local b = compare("l3-7-kreuzung-2-b")
    lu.assertTrue(b.deadlock or b.touched > 0 or b.breaches > 0, "2-b breaks the rules")
    lu.assertNotNil(b.c.open)
end

function TestRightOfWayComparison:testThreeAllFourDirectionsOnlyBeforeTheAreaIsSafe()
    local a = compare("l3-7-kreuzung-3-a")
    assertClean("3-a", a)
    local b = compare("l3-7-kreuzung-3-b")
    lu.assertTrue(b.breaches > 0 or b.touched > 0 or b.deadlock, "3-b breaks the rules")
    lu.assertNotNil(b.c.open)
end

function TestRightOfWayComparison:testFourAQueueOfLeftTurnersOnlyBeforeTheAreaWorks()
    local a = compare("l3-7-kreuzung-4-a")
    assertClean("4-a", a)
    -- the left-turners yield to the oncoming straight traffic: the first oncoming one goes through first
    local times = {}
    for _, v in ipairs(a.r.vehicles) do times[v.name] = v.junctions[1].wentAt end
    lu.assertTrue(times.G1 < times.L1, "G1 before L1")
    local b = compare("l3-7-kreuzung-4-b")
    lu.assertTrue(b.deadlock, "4-b deadlocks")
    lu.assertTrue(b.touched > 0 or b.breaches > 0, "4-b: L1 and G1 meet in the middle")
end

---------------------------------------------------------------------------------------------------------------------
-- the scenarios of the feature (challenges/l3-1 .. l3-6b, tools/make_network_scenarios.lua), each run as the page
-- would run it; their Then-lines

local function run(name, opts)
    local c = challenge(name)
    local r = Lab.runMany(c, opts)
    local by = {}
    for i, v in ipairs(r.vehicles) do
        v.index = i
        by[v.name] = v
    end
    return r, by, c
end

local function assertPassed(name, r)
    lu.assertTrue(r.passed, name .. ": " .. table.concat(r.failures, "; "))
    for _, v in ipairs(r.vehicles) do lu.assertTrue(v.finished, name .. ": " .. v.name .. " arrived") end
end

--- every moment a vehicle waits at a junction its front is not past the stop line
local function assertWaitsBeforeTheLine(name, r)
    for _, v in ipairs(r.vehicles) do
        for _, s in ipairs(v.samples) do
            if s.junction == "wait" then
                lu.assertTrue(s.toLine >= -0.3, string.format("%s: %s waits %.2f m past its line at t=%.1f", name,
                        v.name, -s.toLine, s.t))
            end
        end
    end
end

--- no one with priority (the ring, the road) ever brakes for one coming in: while it passes the area after the
--- other went, the other is never the reason for its cap below its speed, nor is anyone it yields to
local function assertPriorityNeverBrakes(name, r)
    for _, e in ipairs(r.vehicles) do
        for _, P in ipairs(e.junctions or {}) do
            if not P.priority and P.wentAt then
                for _, o in ipairs(r.vehicles) do
                    for _, Q in ipairs(o.junctions or {}) do
                        if o ~= e and Q.priority and Q.area == P.area and Q.leftAt and Q.leftAt > P.wentAt then
                            for _, s in ipairs(o.samples) do
                                if s.t >= P.wentAt and s.t <= Q.leftAt then
                                    local braked = s.ahead == e.index and s.cap ~= nil and s.cap < s.speed - 0.3
                                    lu.assertFalse(braked, string.format("%s: %s brakes for %s at t=%.1f", name,
                                            o.name, e.name, s.t))
                                end
                            end
                        end
                    end
                end
            end
        end
        for _, s in ipairs(e.samples) do
            if s.junction == "priority" then
                lu.assertNil(s.yieldTo, string.format("%s: %s with priority yields at t=%.1f", name, e.name, s.t))
            end
        end
    end
end

TestRightOfWayScenarios = {}

function TestRightOfWayScenarios:testEightInTheRoundaboutAllStartingAtOnce()
    -- Scenario: Eight vehicles in the roundabout, all starting at once
    local r, by, c = run("l3-1-kreisverkehr")
    lu.assertEquals(#c.vehicles, 8)
    lu.assertEquals(c.network, "networks/roundabout.xml")
    -- Then all of them leave at their exit and arrive
    assertPassed("l3-1", r)
    -- And no vehicle in the ring ever brakes for one entering
    assertPriorityNeverBrakes("l3-1", r)
    assertWaitsBeforeTheLine("l3-1", r)
    -- And rule A holds for everyone, no one touches anyone (passed: no breach, no touching)
    lu.assertTrue(r.metrics.minGapMargin >= 0)
end

function TestRightOfWayScenarios:testTheModsTimePerFrameInTheRoundabout()
    local best
    for _ = 1, 2 do
        local m = Lab.runMany(challenge("l3-1-kreisverkehr"), { timing = true, judge = "light" }).metrics.modTime
        if best == nil or m.perFrame < best.perFrame then best = m end
    end
    print(string.format("\n  l3-1 (8 vehicles on the roundabout): %.3f ms per frame, %.1f checks per frame",
            best.perFrame, best.checksPerFrame))
    lu.assertTrue(best.perFrame <= 0.3, string.format("%.3f ms per frame", best.perFrame))
end

function TestRightOfWayScenarios:testTheRingGoesFirstEvenIfTheOneEnteringWouldBeThereFirst()
    local r, by, c = run("l3-2-ring-zuerst")
    assertPassed("l3-2", r)
    local E, R = by.E, by.R
    local P = E.junctions[1]
    -- the one entering would be there first: alone it goes in before the one in the ring reaches the merge
    local alone = Lab.runMany({ vehicles = { c.vehicles[2] }, network = c.network })
    local Q
    for _, q in ipairs(R.junctions) do
        if q.area == P.area then Q = q end
    end
    lu.assertNotNil(Q, "R passes E's entry")
    lu.assertTrue(alone.vehicles[1].junctions[1].wentAt < Q.leftAt, "E alone would be first")
    -- Then the one at the entry waits at its stop line and goes in behind the one in the ring
    lu.assertNotNil(P.waitFrom, "E waited")
    lu.assertTrue(P.wentAt >= Q.leftAt - 0.5, string.format("E went at %.1f, R left at %.1f", P.wentAt, Q.leftAt))
    assertWaitsBeforeTheLine("l3-2", r)
    assertPriorityNeverBrakes("l3-2", r)
end

function TestRightOfWayScenarios:testTwoWhoseWaysDoNotMeetInTimeGoAtOnce()
    local r, by = run("l3-3-beide-zugleich")
    assertPassed("l3-3", r)
    local a, b = by.A.junctions[1], by.B.junctions[1]
    -- When both reach their stop lines together, then both go without waiting for each other
    lu.assertTrue(math.abs(a.arrivedAt - b.arrivedAt) < 1)
    lu.assertNil(a.waitFrom, "A waited")
    lu.assertNil(b.waitFrom, "B waited")
    lu.assertTrue(math.abs(a.wentAt - b.wentAt) < 1)
end

function TestRightOfWayScenarios:testNoEnteringAFullRoundabout()
    local r, by, c = run("l3-4-kreisel-voll")
    assertPassed("l3-4", r)
    local A, X = by.A, by.X
    local P = A.junctions[1]
    -- Then it waits at its entry's stop line instead of entering and standing in the ring
    lu.assertNotNil(P.waitFrom)
    lu.assertTrue(P.waitFrom < c.vehicles[1].startDelay, "it waits while X stands")
    lu.assertTrue(P.wentAt >= c.vehicles[1].startDelay, "it goes once X drives off")
    lu.assertTrue(table.concat(P.waitedFor, ","):find(tostring(X.index)) ~= nil, "it waits for X")
    assertWaitsBeforeTheLine("l3-4", r)
end

function TestRightOfWayScenarios:testWhoeverWaitsItselfIsNoReasonToWait()
    local r, by = run("l3-5-wer-wartet")
    assertPassed("l3-5", r)
    local A, W = by.A.junctions[1], by.W.junctions[1]
    -- Given a vehicle at a stop line held up by another (A, turning left, waits for the oncoming N1, N2)
    lu.assertNotNil(A.waitFrom)
    -- Then no one with lower or equal priority waits for it: W (A would go first) goes while A waits
    lu.assertTrue(W.wentAt > A.waitFrom and W.wentAt < A.wentAt, "W goes while A waits")
    for _, id in ipairs(W.waitedFor) do lu.assertNotEquals(id, by.A.index, "W waited for A") end
    assertWaitsBeforeTheLine("l3-5", r)
end

function TestRightOfWayScenarios:testRoadBeforeYardPath()
    local r, by = run("l3-6-hofweg")
    assertPassed("l3-6", r)
    local H, S = by.H.junctions[1], by.S.junctions[1]
    lu.assertTrue(S.priority, "the road has no stop line")
    lu.assertFalse(H.priority)
    -- Then the one from the yard path waits until the road is free to its safe point
    lu.assertNotNil(H.waitFrom, "H waited")
    lu.assertTrue(H.wentAt >= S.leftAt - 0.5, "H goes in behind S")
    assertWaitsBeforeTheLine("l3-6", r)
    assertPriorityNeverBrakes("l3-6", r)
end

function TestRightOfWayScenarios:testRightBeforeLeftAtEqualRoads()
    local r, by = run("l3-6b-rechts-vor-links")
    assertPassed("l3-6b", r)
    local A, B = by.A.junctions[1], by.B.junctions[1]
    lu.assertTrue(math.abs(A.arrivedAt - B.arrivedAt) < 1, "at the same time")
    -- Then the one from the right goes first
    lu.assertTrue(B.wentAt < A.wentAt)
    lu.assertNotNil(A.waitFrom, "A waited")
    lu.assertNil(B.waitFrom, "B did not")
    assertWaitsBeforeTheLine("l3-6b", r)
end
