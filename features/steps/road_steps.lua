-- Step definitions for the road scenarios of field_logistics.feature: route choice over the whole road network
-- (RoadNetwork) on the simulated roads around the field (tests/sim/Roads.lua).
-- The way across the field is a simple placeholder until the field planner exists: a straight line over the fully
-- harvested field and the strip at FIELD_SPEED; getting onto / off the far lane crosses the near lane, which costs
-- CROSSING_TIME on top of the longer way.
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/road/RoadNetwork.lua")
dofile(ROOT .. "/tests/sim/Roads.lua")

local FIELD_SPEED = 15 / 3.6        -- m/s over harvested ground and the strip
local CROSSING_TIME = 2             -- s extra for crossing the near lane

local function roads(world)
    if not world.roads then
        local l = world.logistics or {}
        world.roads = SimRoads.ring(l.fieldWidth or 600, l.fieldHeight or 200,
                                    { strip = l.roadDistance or 5, siloDistance = l.siloDistance or 2000 })
        -- the whole field is harvested (placeholder for the field state)
        world.isHarvested = function() return true end
    end
    return world.roads
end

--- seconds between the point (x, z) on the field and the road node: straight over field and strip, nil if the
--- node is not beside the strip
local function fieldCostFor(r, x, z)
    local net = r.network
    return function(node)
        if not r.isRingNode[node] then return nil end
        local p = net:getNode(node)
        local dx, dz = p.x - x, p.z - z
        local t = math.sqrt(dx * dx + dz * dz) / FIELD_SPEED
        if not r.isNearLane[node] then t = t + CROSSING_TIME end
        return t
    end
end

local function direction(route)
    local a, b = route[1], route[2]
    local len = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    return (b.x - a.x) / len, (b.z - a.z) / len
end

--- a choice: the overall best and the best restricted to each ring lane
local function choose(r, choice, fieldCost, endpoint)
    local net = r.network
    local res = {}
    res.node, res.total, res.field = choice(net, endpoint, fieldCost, r.ringNodes)
    res.near = { choice(net, endpoint, fieldCost, r.lanes.ringNear) }
    res.far = { choice(net, endpoint, fieldCost, r.lanes.ringFar) }
    return res
end

local function entryChoice(net, target, fieldCost, candidates)
    return net:bestEntry(target, fieldCost, candidates)
end

local function exitChoice(net, source, fieldCost, candidates)
    return net:bestExit(source, fieldCost, candidates)
end

--- brute force: the smallest road + field time over all ring nodes
local function bruteForce(r, road, fieldCost)
    local best, bestNode = math.huge, nil
    for _, n in ipairs(r.ringNodes) do
        local f = fieldCost(n)
        if f and f + road[n] < best then best, bestNode = f + road[n], n end
    end
    return best, bestNode
end

local function farSidePoint(r)
    local f = r.field
    -- top right: the silo road leaves the bottom side at x = 150
    return f.x1 - 50, f.z1 - 5
end

-- to the silo ----------------------------------------------------------------------------------------------

Steps:define("^a full unloader on the far side of the field from the silo road$", function(world)
    local r = roads(world)
    local x, z = farSidePoint(r)
    lu.assertTrue(z > (r.field.z0 + r.field.z1) / 2 and r.siloZ < r.field.z0, "far from the silo road")
    world.unloader = { x = x, z = z }
end)

Steps:define("^it plans its way to the silo$", function(world)
    local r, u = roads(world), world.unloader
    world.fieldCost = fieldCostFor(r, u.x, u.z)
    world.choice = choose(r, entryChoice, world.fieldCost, r.siloBays)
    world.road = r.network:costsTo(r.siloBays)
    world.route = r.network:route(world.choice.node, r.siloBays)
    lu.assertNotNil(world.choice.node)
    lu.assertNotNil(world.route)
end)

Steps:define("^it compares entering the road in both directions, also across the near lane$", function(world)
    local r, c = world.roads, world.choice
    lu.assertNotNil(c.near[1], "no way via the near lane")
    lu.assertNotNil(c.far[1], "no way via the far lane (across the near lane)")
    lu.assertAlmostEquals(c.total, math.min(c.near[2], c.far[2]), 1e-9)
    -- the two lanes lead away in opposite directions
    local nx, nz = direction(r.network:route(c.near[1], r.siloBays))
    local fx, fz = direction(r.network:route(c.far[1], r.siloBays))
    lu.assertTrue(nx * fx + nz * fz < 0, "both options go the same way")
    -- here the far lane wins: across the near lane is faster than the nearest road point
    lu.assertFalse(r.isNearLane[c.node] or false, "expected the way across the near lane")
end)

Steps:define("^it takes the way with the shortest driving time$", function(world)
    local r, c = world.roads, world.choice
    local best = bruteForce(r, world.road, world.fieldCost)
    lu.assertAlmostEquals(c.total, best, 1e-9)
    local nearest = r.network:findNearestNode(world.unloader.x, world.unloader.z)
    local viaNearest = world.fieldCost(nearest) + world.road[nearest]
    lu.assertTrue(c.total < viaNearest, string.format("%.1f s, via the nearest road point %.1f s", c.total,
            viaNearest))
    lu.assertEquals(world.route[1].node, c.node)
    local last = world.route[#world.route].node
    lu.assertTrue(last == r.siloBays[1] or last == r.siloBays[2], "the route ends in a silo bay")
end)

Steps:define("^its way across the field to the road only crosses harvested ground$", function(world)
    local r, u = world.roads, world.unloader
    local p = r.network:getNode(world.choice.node)
    local f = r.field
    local len = math.sqrt((p.x - u.x) ^ 2 + (p.z - u.z) ^ 2)
    local n = math.ceil(len / 0.5)
    for i = 0, n do
        local x, z = u.x + (p.x - u.x) * i / n, u.z + (p.z - u.z) * i / n
        if x >= f.x0 and x <= f.x1 and z >= f.z0 and z <= f.z1 then
            lu.assertTrue(world.isHarvested(x, z), string.format("crop at (%.1f, %.1f)", x, z))
        end
    end
end)

-- back to the chopper --------------------------------------------------------------------------------------

Steps:define("^an empty unloader at the silo$", function(world)
    local r = roads(world)
    world.source = r.siloBays[1]
end)

Steps:define("^it is called to a chopper on the far side of the field$", function(world)
    local r = roads(world)
    local x, z = farSidePoint(r)
    world.chopper = { x = x, z = z }
    world.fieldCost = fieldCostFor(r, x, z)            -- from a road node to the chopper
    world.choice = choose(r, exitChoice, world.fieldCost, world.source)
    world.road = r.network:costsFrom(world.source)
    world.route = r.network:route(world.source, world.choice.node)
    lu.assertNotNil(world.choice.node)
    lu.assertNotNil(world.route)
end)

Steps:define("^it takes the way with the shortest driving time to the chopper$", function(world)
    local r, c = world.roads, world.choice
    lu.assertNotNil(c.near[1])
    lu.assertNotNil(c.far[1])
    lu.assertAlmostEquals(c.total, math.min(c.near[2], c.far[2]), 1e-9)
    local best = bruteForce(r, world.road, world.fieldCost)
    lu.assertAlmostEquals(c.total, best, 1e-9)
    lu.assertEquals(world.route[1].node, world.source)
    lu.assertEquals(world.route[#world.route].node, c.node)
end)

Steps:define("^it leaves the road where its way to the chopper is shortest$", function(world)
    local r, c = world.roads, world.choice
    for _, n in ipairs(r.ringNodes) do
        lu.assertTrue(c.total <= world.road[n] + world.fieldCost(n) + 1e-9)
    end
    local nearest = r.network:findNearestNode(world.chopper.x, world.chopper.z)
    lu.assertTrue(c.total <= world.road[nearest] + world.fieldCost(nearest) + 1e-9)
    lu.assertTrue(c.field < 30, string.format("%.1f s across the field", c.field))
end)

-- cost -----------------------------------------------------------------------------------------------------

Steps:define("^the distances from every road point to the silo and back are computed once$", function(world)
    local r = roads(world)
    local net = r.network
    local runs = net.dijkstraRuns
    local to, from = net:costsTo(r.siloBays), net:costsFrom(r.siloBays)
    lu.assertEquals(net.dijkstraRuns, runs + 2)
    for id = 1, net:getNodeCount() do
        lu.assertTrue(to[id] < math.huge and from[id] < math.huge, "road point " .. id .. " is cut off")
    end
    -- choices for unloaders all over the field compute nothing again
    for x = 25, r.field.x1, 50 do
        for z = 25, r.field.z1, 50 do
            local fc = fieldCostFor(r, x, z)
            net:bestEntry(r.siloBays, fc)
            net:bestExit(r.siloBays, fc)
        end
    end
    lu.assertEquals(net.dijkstraRuns, runs + 2)
    lu.assertIs(net:costsTo(r.siloBays), to)
    lu.assertIs(net:costsFrom(r.siloBays), from)
end)

Steps:define("^choosing the way of one unloader takes less than (%d+) millisecond$", function(world, ms)
    local r = roads(world)
    local net = r.network
    net:costsTo(r.siloBays)
    local costs = {}
    for x = 25, r.field.x1, 50 do
        for z = 25, r.field.z1, 50 do
            table.insert(costs, fieldCostFor(r, x, z))
        end
    end
    local reps = 2000
    local t0 = os.clock()
    for i = 1, reps do
        net:bestEntry(r.siloBays, costs[i % #costs + 1])        -- over all road points, not only the ring
    end
    local perChoice = (os.clock() - t0) / reps * 1000
    lu.assertTrue(perChoice < tonumber(ms), string.format("%.3f ms over %d road points", perChoice,
            net:getNodeCount()))
end)
