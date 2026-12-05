--[[
RoadDriver: drives a road route (e.g. from RoadNetwork:route) with pure pursuit. Speed: road limit, curve limit of
the route points, braking to the route end, and at least minGap to the vehicle ahead on the same lane.
Commands are in the format of HarvesterDriver.update / PathFollower (localX/localZ vehicle-local, left +x).
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/road/RoadDriver.lua")
dofile(ROOT .. "/tests/sim/Vehicle.lua")

local P = RoadDriver.DEFAULTS
local V = 40 / 3.6

--- straight route along +z from z0 to z1 at x, points every 2 m
local function straight(z0, z1, x, maxSpeed)
    local pts = {}
    for z = z0, z1, 2 do
        table.insert(pts, { x = x or 0, z = z, maxSpeed = maxSpeed or V })
    end
    return pts
end

--- along +z to (0, 50), a quarter circle of radius r turning right (towards -x) and on along -x for `after` m
local function withCorner(r, after)
    local pts = straight(0, 48)
    local vc = math.sqrt(2 * r)
    local n = math.ceil(r * math.pi / 2 / 2)
    for i = 0, n do
        local a = i / n * math.pi / 2
        table.insert(pts, { x = -r + r * math.cos(a), z = 50 + r * math.sin(a), maxSpeed = vc })
    end
    for d = 2, after, 2 do
        table.insert(pts, { x = -r - d, z = 50 + r, maxSpeed = V })
    end
    return pts
end

local function pose(x, z, yaw, speed)
    return { x = x, z = z, dirX = math.sin(yaw or 0), dirZ = math.cos(yaw or 0), speed = speed or 0 }
end

local function vehicle(x, z, yaw, speed)
    local p = pose(x, z, yaw, speed)
    return { x = p.x, z = p.z, dirX = p.dirX, dirZ = p.dirZ, speed = p.speed }
end

TestRoadDriver = {}

function TestRoadDriver:testAimsAheadAtTheRoadSpeed()
    local d = RoadDriver.new(straight(0, 500))
    local cmd = d:update(pose(0, 10, 0, 0), {})
    lu.assertTrue(cmd.allowedToDrive)
    lu.assertTrue(cmd.moveForwards)
    lu.assertAlmostEquals(cmd.localX, 0, 1e-9)
    lu.assertAlmostEquals(cmd.localZ, P.minLookahead, 0.01)
    lu.assertAlmostEquals(cmd.speed, V, 1e-9)
end

function TestRoadDriver:testTheLookaheadGrowsWithTheSpeed()
    local d = RoadDriver.new(straight(0, 500))
    local slow = d:update(pose(0, 10, 0, 0), {})
    local fast = d:update(pose(0, 10, 0, V), {})
    lu.assertTrue(fast.localZ > slow.localZ + 2)
end

function TestRoadDriver:testSteersBackToTheRouteFromTheSide()
    local d = RoadDriver.new(straight(0, 500))
    local cmd = d:update(pose(1, 10), {})         -- 1 m left of the route (+x): steer right
    lu.assertTrue(cmd.localX < 0)
end

function TestRoadDriver:testNeverFasterThanItsOwnLimit()
    local d = RoadDriver.new(straight(0, 500), { maxSpeed = 5 })
    lu.assertAlmostEquals(d:update(pose(0, 10), {}).speed, 5, 1e-9)
end

function TestRoadDriver:testBrakesInTimeForASlowerPartOfTheRoute()
    local pts = straight(0, 98)
    for _, p in ipairs(straight(100, 300, 0, 3)) do table.insert(pts, p) end
    lu.assertAlmostEquals(RoadDriver.new(pts):update(pose(0, 20), {}).speed, V, 1e-9)
    local cmd = RoadDriver.new(pts):update(pose(0, 80), {})   -- 20 m before the slow part
    lu.assertAlmostEquals(cmd.speed, math.sqrt(3 ^ 2 + 2 * P.deceleration * 20), 0.05)
    lu.assertAlmostEquals(RoadDriver.new(pts):update(pose(0, 150), {}).speed, 3, 1e-9)
end

function TestRoadDriver:testBrakesToAStopAtTheRouteEnd()
    local d = RoadDriver.new(straight(0, 100))
    local cmd = d:update(pose(0, 90), {})
    lu.assertAlmostEquals(cmd.speed, math.sqrt(2 * P.deceleration * 10), 0.05)
    lu.assertAlmostEquals(d:getDistanceToEnd(), 10, 1e-6)
    lu.assertFalse(d:isFinished())
    cmd = d:update(pose(0, 99.8), {})
    lu.assertTrue(d:isFinished())
    lu.assertFalse(cmd.allowedToDrive)
    lu.assertEquals(cmd.speed, 0)
end

function TestRoadDriver:testKeepsTheGapToAStandingVehicleAhead()
    local d = RoadDriver.new(straight(0, 500))
    local cmd = d:update(pose(0, 20), { vehicle(0, 50, 0, 0) })
    lu.assertAlmostEquals(d:getGap(), 30, 1e-6)
    lu.assertAlmostEquals(cmd.speed, math.sqrt(2 * P.deceleration * (30 - P.minGap - P.gapMargin)), 0.05)
    cmd = d:update(pose(0, 36), { vehicle(0, 50, 0, 0) })
    lu.assertEquals(cmd.speed, 0)
    lu.assertFalse(cmd.allowedToDrive)
end

function TestRoadDriver:testFollowsAMovingVehicleAtItsSpeed()
    local d = RoadDriver.new(straight(0, 500))
    local cmd = d:update(pose(0, 20, 0, 8), { vehicle(0, 20 + P.minGap + P.gapMargin, 0, 8) })
    lu.assertAlmostEquals(cmd.speed, 8, 0.05)
end

function TestRoadDriver:testIgnoresOncomingVehiclesOnTheOtherLane()
    local d = RoadDriver.new(straight(0, 500))
    -- right-hand traffic: facing +z the oncoming lane is on the left, at +x
    local cmd = d:update(pose(0, 20), { vehicle(3.5, 30, math.pi, 10) })
    lu.assertNil(d:getGap())
    lu.assertAlmostEquals(cmd.speed, V, 1e-9)
end

function TestRoadDriver:testIgnoresAnOncomingVehicleEvenOnItsOwnLane()
    -- head-on on the same lane is not a vehicle to follow (crossing traffic is a matter of reservations, M5)
    local d = RoadDriver.new(straight(0, 500))
    d:update(pose(0, 20), { vehicle(0, 60, math.pi, 10) })
    lu.assertNil(d:getGap())
end

function TestRoadDriver:testIgnoresVehiclesBesideTheLaneAndBehind()
    local d = RoadDriver.new(straight(0, 500))
    d:update(pose(0, 20), { vehicle(-3.5, 30, 0, 0), vehicle(0, 10, 0, 0) })
    lu.assertNil(d:getGap())
end

function TestRoadDriver:testAVehicleTurnedMoreThan30DegreesIsNotOnTheLane()
    local d = RoadDriver.new(straight(0, 500))
    d:update(pose(0, 20), { vehicle(0, 40, math.rad(45), 0) })
    lu.assertNil(d:getGap())
    d:update(pose(0, 20), { vehicle(0, 40, math.rad(25), 0) })
    lu.assertAlmostEquals(d:getGap(), 20, 1e-6)
end

function TestRoadDriver:testTheGapIsMeasuredAlongTheRoute()
    local pts = withCorner(10, 100)
    local d = RoadDriver.new(pts)
    -- the other vehicle is 20 m after the corner, heading -x
    local other = vehicle(-30, 60, -math.pi / 2, 0)
    d:update(pose(0, 40), { other })
    local along = 10 + 10 * math.pi / 2 + 20
    lu.assertAlmostEquals(d:getGap(), along, 0.3)
end

local function offRoute(pts, x, z)
    local best = math.huge
    for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        local ex, ez = b.x - a.x, b.z - a.z
        local t = math.max(0, math.min(1, ((x - a.x) * ex + (z - a.z) * ez) / (ex * ex + ez * ez)))
        best = math.min(best, math.sqrt((a.x + t * ex - x) ^ 2 + (a.z + t * ez - z) ^ 2))
    end
    return best
end

local function tractor(x, z, yaw)
    return SimVehicle.new({ x = x, z = z, yaw = yaw or 0, maxSpeed = 12, wheelbase = 3,
                            maxSteeringAngle = math.rad(35), steeringRate = 1.0 })
end

--- closed loop: a tractor drives the route at road speed through a 9 m corner and stops at the end
function TestRoadDriver:testDrivesARouteWithACornerAndStopsAtTheEnd()
    local pts = withCorner(9, 150)
    local v = tractor(0, 0)
    local d = RoadDriver.new(pts)
    local maxOff, maxSpeed, cornerSpeed = 0, 0, 0
    for _ = 1, 20 * 120 do
        local cmd = d:update(v:getPose(), {})
        v:step(0.05, cmd)
        maxOff = math.max(maxOff, offRoute(pts, v.x, v.z))
        maxSpeed = math.max(maxSpeed, v.speed)
        if v.z > 50 and v.x > -9 then cornerSpeed = math.max(cornerSpeed, v.speed) end
        if d:isFinished() and math.abs(v.speed) < 0.01 then break end
    end
    lu.assertTrue(d:isFinished(), "did not reach the end")
    lu.assertTrue(maxSpeed > V - 0.2, string.format("top speed %.1f m/s", maxSpeed))
    lu.assertTrue(cornerSpeed <= math.sqrt(2 * 9) + 0.3, string.format("%.1f m/s in the corner", cornerSpeed))
    lu.assertTrue(maxOff < 1.0, string.format("%.2f m off the route", maxOff))
    local e = pts[#pts]
    lu.assertTrue(math.sqrt((v.x - e.x) ^ 2 + (v.z - e.z) ^ 2) < 1.0, "stops at the end")
end

--- closed loop on the simulated roads: from the ring around the field (left turn across the oncoming lane) to a
--- silo bay 2000 m away; an oncoming tractor on the other lane does not slow it down
function TestRoadDriver:testDrivesFromTheRingToASiloBay()
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/road/RoadNetwork.lua")
    dofile(ROOT .. "/tests/sim/Roads.lua")
    local r = SimRoads.ring(600, 200)
    local net = r.network
    local start = net:findNearestNode(100, -6.75)
    local route = net:route(start, r.siloBays)
    local planned = net:costsTo(r.siloBays)[start]
    local v = tractor(route[1].x, route[1].z, math.pi / 2)        -- facing +x on the near lane
    local oncoming = { x = 148.25, z = -1000, dirX = 0, dirZ = 1, speed = V }
    local d = RoadDriver.new(route)
    local maxOff, t, slowed = 0, 0, false
    while t < 400 do
        local p = v:getPose()
        local cmd = d:update(p, { oncoming })
        if d:isFinished() and math.abs(v.speed) < 0.01 then break end
        v:step(0.05, cmd)
        t = t + 0.05
        oncoming.z = oncoming.z + V * 0.05
        if math.abs(v.z - oncoming.z) < 50 and cmd.speed < V - 0.01 then slowed = true end
        maxOff = math.max(maxOff, offRoute(route, v.x, v.z))
    end
    lu.assertTrue(d:isFinished(), "did not reach the bay")
    local bay = net:getNode(route[#route].node)
    lu.assertTrue(math.sqrt((v.x - bay.x) ^ 2 + (v.z - bay.z) ^ 2) < 1.0, "stops in the bay")
    lu.assertTrue(maxOff < 1.0, string.format("%.2f m off the route", maxOff))
    lu.assertFalse(slowed, "slowed down for the oncoming tractor")
    lu.assertTrue(t < planned * 1.15, string.format("%.0f s, planned %.0f s", t, planned))
end

--- closed loop: two tractors on the same route; the one ahead stops at the end, the one behind never comes
--- closer than minGap and does not stop on the way before it has to
function TestRoadDriver:testAFollowerNeverComesCloserThanTheMinimumGap()
    local pts = straight(0, 400)
    local lead, follow = tractor(0, 30), tractor(0, 0)
    local dl, df = RoadDriver.new(pts), RoadDriver.new(pts)
    local minDist = math.huge
    for _ = 1, 20 * 120 do
        local pl, pf = lead:getPose(), follow:getPose()
        local cl = dl:update(pl, { pf })
        local cf = df:update(pf, { pl })
        lead:step(0.05, cl)
        follow:step(0.05, cf)
        minDist = math.min(minDist, math.sqrt((lead.x - follow.x) ^ 2 + (lead.z - follow.z) ^ 2))
    end
    lu.assertTrue(dl:isFinished())
    lu.assertTrue(minDist >= P.minGap, string.format("came within %.2f m", minDist))
    lu.assertTrue(lead.z - follow.z < P.minGap + P.gapMargin + 1.5, "closes up behind the standing one")
    lu.assertTrue(math.abs(follow.speed) < 0.01)
end
