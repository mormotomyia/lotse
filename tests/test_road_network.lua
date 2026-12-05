--[[
RoadNetwork: directed road graph (lanes), driving-time costs, cached Dijkstra, route choice over the whole network.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/road/RoadNetwork.lua")

local LIMIT = 40 / 3.6

--- straight polyline from (x0, z0) to (x1, z1) with points every `step` m
local function line(x0, z0, x1, z1, step)
    local len = math.sqrt((x1 - x0) ^ 2 + (z1 - z0) ^ 2)
    local n = math.max(1, math.ceil(len / (step or 2)))
    local pts = {}
    for i = 0, n do
        table.insert(pts, { x = x0 + (x1 - x0) * i / n, z = z0 + (z1 - z0) * i / n })
    end
    return pts
end

--- two-lane straight road along x from x = 0 to `length`, right-hand traffic: lane "east" at z = +1.75 runs +x,
--- lane "west" at z = -1.75 runs -x (GIANTS: facing +z the left side is +x, so facing +x the right side is +z)
local function twoLanes(net, length)
    local east = net:addLane(line(0, 1.75, length, 1.75))
    local west = net:addLane(line(length, -1.75, 0, -1.75))
    return east, west
end

TestRoadNetwork = {}

function TestRoadNetwork:testNodesHaveCoordinates()
    local net = RoadNetwork.new()
    local a = net:addNode(1, 2)
    local b = net:addNode(3, 4)
    lu.assertEquals(net:getNodeCount(), 2)
    lu.assertEquals(net:getNode(a).x, 1)
    lu.assertEquals(net:getNode(b).z, 4)
end

function TestRoadNetwork:testAStraightEdgeCostsItsLengthAtTheSpeedLimit()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local a, b = net:addNode(0, 0), net:addNode(30, 40)
    net:addEdge(a, b)
    local e = net:getEdge(a, b)
    lu.assertAlmostEquals(e.length, 50, 1e-9)
    lu.assertAlmostEquals(e.speed, 10, 1e-9)
    lu.assertAlmostEquals(e.time, 5, 1e-9)
    lu.assertNil(net:getEdge(b, a), "edges are directed")
end

function TestRoadNetwork:testAnEdgeMayHaveItsOwnSpeedLimit()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local a, b = net:addNode(0, 0), net:addNode(20, 0)
    net:addEdge(a, b, { speedLimit = 4 })
    lu.assertAlmostEquals(net:getEdge(a, b).time, 5, 1e-9)
end

function TestRoadNetwork:testALaneConnectsItsPointsInOrderAndReusesGivenNodes()
    local net = RoadNetwork.new()
    local start = net:addNode(0, 0)
    local ids = net:addLane({ start, { x = 2, z = 0 }, { x = 4, z = 0 } })
    lu.assertEquals(#ids, 3)
    lu.assertEquals(ids[1], start)
    lu.assertEquals(net:getNodeCount(), 3)
    lu.assertNotNil(net:getEdge(ids[1], ids[2]))
    lu.assertNotNil(net:getEdge(ids[2], ids[3]))
    lu.assertNil(net:getEdge(ids[3], ids[1]))
end

function TestRoadNetwork:testAClosedLaneIsALoop()
    local net = RoadNetwork.new()
    local ids = net:addLane({ { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 }, { x = 0, z = 10 } },
                           { closed = true })
    lu.assertEquals(#ids, 4)
    lu.assertNotNil(net:getEdge(ids[4], ids[1]))
end

function TestRoadNetwork:testInCurvesTheSpeedIsLimitedByTheLateralAcceleration()
    local net = RoadNetwork.new({ speedLimit = LIMIT, lateralAcceleration = 2 })
    local r, pts = 10, {}
    for a = 0, math.pi / 2 + 1e-9, 0.2 do             -- 2 m spacing on a 10 m radius
        table.insert(pts, { x = r * math.cos(a), z = r * math.sin(a) })
    end
    local ids = net:addLane(pts)
    local e = net:getEdge(ids[3], ids[4])
    lu.assertAlmostEquals(e.speed, math.sqrt(2 * r), 0.2)          -- v = sqrt(aLat * r)
    local straight = net:addLane(line(100, 0, 140, 0))
    lu.assertAlmostEquals(net:getEdge(straight[2], straight[3]).speed, LIMIT, 1e-9)
end

function TestRoadNetwork:testCostsToGiveTheFastestTimeFromEveryNode()
    local net = RoadNetwork.new({ speedLimit = 10 })
    -- a -> b -> d is 20 m slow (2 m/s), a -> c -> d is 40 m fast (10 m/s)
    local a, b, c, d = net:addNode(0, 0), net:addNode(10, 0), net:addNode(0, 20), net:addNode(20, 0)
    net:addEdge(a, b, { speedLimit = 2 })
    net:addEdge(b, d, { speedLimit = 2 })
    net:addEdge(a, c)
    net:addEdge(c, d)
    local t = net:costsTo(d)
    lu.assertAlmostEquals(t[d], 0, 1e-9)
    lu.assertAlmostEquals(t[b], 5, 1e-9)
    local viaC = net:getEdge(a, c).time + net:getEdge(c, d).time
    lu.assertAlmostEquals(t[a], viaC, 1e-9)
    lu.assertTrue(viaC < 10)
    lu.assertEquals(net:costsFrom(d)[a], math.huge, "nothing leaves d")
end

function TestRoadNetwork:testCostsAreComputedOncePerTarget()
    local net = RoadNetwork.new()
    local east = twoLanes(net, 100)
    local runs = net.dijkstraRuns
    local t1 = net:costsTo(east[#east])
    local t2 = net:costsTo(east[#east])
    lu.assertIs(t1, t2)
    lu.assertEquals(net.dijkstraRuns, runs + 1)
    net:costsFrom(east[1])
    net:costsFrom(east[1])
    lu.assertEquals(net.dijkstraRuns, runs + 2)
end

function TestRoadNetwork:testChangingTheNetworkDropsTheCachedCosts()
    local net = RoadNetwork.new()
    local a, b = net:addNode(0, 0), net:addNode(10, 0)
    lu.assertEquals(net:costsTo(b)[a], math.huge)
    net:addEdge(a, b)
    lu.assertTrue(net:costsTo(b)[a] < math.huge)
end

function TestRoadNetwork:testATargetMayBeSeveralNodesAndTheNearestCounts()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local ids = net:addLane(line(0, 0, 100, 0, 10))       -- 11 nodes, 10 m apart
    local t = net:costsTo({ ids[5], ids[11] })
    lu.assertAlmostEquals(t[ids[1]], 4, 1e-9)
    lu.assertAlmostEquals(t[ids[6]], 5, 1e-9)
    lu.assertIs(net:costsTo({ ids[11], ids[5] }), t, "the same set in another order is the same target")
end

function TestRoadNetwork:testCostsFromAreTheTimesFromTheSource()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local ids = net:addLane(line(0, 0, 100, 0, 10))
    local t = net:costsFrom(ids[3])
    lu.assertAlmostEquals(t[ids[11]], 8, 1e-9)
    lu.assertEquals(t[ids[1]], math.huge)
end

function TestRoadNetwork:testRouteFollowsTheLanesToTheTarget()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local a, b, c, d = net:addNode(0, 0), net:addNode(10, 0), net:addNode(0, 20), net:addNode(20, 0)
    net:addEdge(a, b, { speedLimit = 2 })
    net:addEdge(b, d, { speedLimit = 2 })
    net:addEdge(a, c)
    net:addEdge(c, d)
    local r = net:route(a, d)
    lu.assertEquals(#r, 3)
    lu.assertEquals({ r[1].node, r[2].node, r[3].node }, { a, c, d })
    lu.assertEquals(r[2].x, 0)
    lu.assertEquals(r[2].z, 20)
    lu.assertNil(net:route(d, a))
end

function TestRoadNetwork:testRoutePointsCarryTheSpeedOfTheSlowerAdjacentEdge()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local a, b, c = net:addNode(0, 0), net:addNode(10, 0), net:addNode(20, 0)
    net:addEdge(a, b)
    net:addEdge(b, c, { speedLimit = 3 })
    local r = net:route(a, c)
    lu.assertAlmostEquals(r[1].maxSpeed, 10, 1e-9)
    lu.assertAlmostEquals(r[2].maxSpeed, 3, 1e-9)
    lu.assertAlmostEquals(r[3].maxSpeed, 3, 1e-9)
end

function TestRoadNetwork:testRouteToSeveralTargetsEndsAtTheNearest()
    local net = RoadNetwork.new()
    local ids = net:addLane(line(0, 0, 100, 0, 10))
    local r = net:route(ids[1], { ids[11], ids[4] })
    lu.assertEquals(r[#r].node, ids[4])
end

function TestRoadNetwork:testNearestNode()
    local net = RoadNetwork.new()
    local ids = net:addLane(line(0, 0, 100, 0, 10))
    local n, d = net:findNearestNode(31, 4)
    lu.assertEquals(n, ids[4])
    lu.assertAlmostEquals(d, math.sqrt(17), 1e-9)
end

--- The unloader at (50, -20) is beside a two-lane road that leads to a target at its east end (x = 100). Entering at
--- the nearest road point (the west lane, x = 50) means driving the wrong way to the turn-around at x = 0: the best
--- entry is on the east lane, across the west lane.
function TestRoadNetwork:testBestEntryComparesEveryNodeInBothDirections()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local east, west = twoLanes(net, 100)
    -- the west lane leads back to the east lane at x = 0 (a turn-around)
    net:addEdge(west[#west], east[1])
    local target = east[#east]
    local fieldSpeed = 2
    local function fieldCost(node)
        local p = net:getNode(node)
        return math.sqrt((p.x - 50) ^ 2 + (p.z + 20) ^ 2) / fieldSpeed
    end
    local node, total, fieldTime = net:bestEntry(target, fieldCost)
    -- brute force
    local best, bestNode = math.huge, nil
    local t = net:costsTo(target)
    for n = 1, net:getNodeCount() do
        local c = fieldCost(n) + t[n]
        if c < best then best, bestNode = c, n end
    end
    lu.assertEquals(node, bestNode)
    lu.assertAlmostEquals(total, best, 1e-9)
    lu.assertAlmostEquals(fieldTime, fieldCost(node), 1e-9)
    lu.assertAlmostEquals(net:getNode(node).z, 1.75, 1e-9, "enters the far (east) lane")
    local nearest = net:findNearestNode(50, -20)
    lu.assertAlmostEquals(net:getNode(nearest).z, -1.75, 1e-9)
    lu.assertTrue(total < fieldCost(nearest) + t[nearest])
end

function TestRoadNetwork:testBestEntrySkipsUnreachableNodesAndCandidatesLimitTheSearch()
    local net = RoadNetwork.new()
    local east = twoLanes(net, 100)
    local target = east[#east]
    local function onlyEast(node)
        if net:getNode(node).z > 0 then return 1 end
        return nil
    end
    local node, total = net:bestEntry(target, onlyEast)
    lu.assertEquals(node, target)
    lu.assertAlmostEquals(total, 1, 1e-9)
    local n2 = net:bestEntry(target, onlyEast, { east[1], east[2] })
    lu.assertEquals(n2, east[2])
    lu.assertNil(net:bestEntry(target, function() return nil end))
end

function TestRoadNetwork:testBestExitLeavesTheRoadWhereTheWayToTheGoalIsShortest()
    local net = RoadNetwork.new({ speedLimit = 10 })
    local east = twoLanes(net, 100)
    local source = east[1]
    -- the goal is at (60, -30): leaving early means a long way over the field at 2 m/s
    local function fieldCost(node)
        local p = net:getNode(node)
        return math.sqrt((p.x - 60) ^ 2 + (p.z + 30) ^ 2) / 2
    end
    local node, total, fieldTime = net:bestExit(source, fieldCost)
    local t = net:costsFrom(source)
    local best = math.huge
    for n = 1, net:getNodeCount() do
        best = math.min(best, t[n] + fieldCost(n))
    end
    lu.assertAlmostEquals(total, best, 1e-9)
    lu.assertAlmostEquals(fieldTime, fieldCost(node), 1e-9)
    lu.assertTrue(net:getNode(node).x < 60, "leaves before passing the goal, the road is faster")
end

--- One route choice over about 2000 nodes, with the costs already cached, takes less than 1 ms.
function TestRoadNetwork:testOneChoiceOver2000NodesTakesLessThanAMillisecond()
    local net = RoadNetwork.new()
    local east, west = twoLanes(net, 2000)                -- 2 x 1001 nodes
    net:addEdge(west[#west], east[1])
    lu.assertTrue(net:getNodeCount() >= 2000)
    local target = east[#east]
    net:costsTo(target)
    local ux, uz = 900, 30
    local function fieldCost(node)
        local p = net:getNode(node)
        local dx, dz = p.x - ux, p.z - uz
        return math.sqrt(dx * dx + dz * dz) / 4.17
    end
    local reps = 500
    local t0 = os.clock()
    for _ = 1, reps do
        net:bestEntry(target, fieldCost)
    end
    local ms = (os.clock() - t0) / reps * 1000
    lu.assertTrue(ms < 1, string.format("%.3f ms per choice", ms))
end
