--[[
SimRoads (test helper): the road network around a field, with a two-lane road to a silo.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/road/RoadNetwork.lua")
dofile(ROOT .. "/tests/sim/Roads.lua")

local W, H = 600, 200

local roads = nil
local function ring()
    roads = roads or SimRoads.ring(W, H)
    return roads
end

local function nodeXZ(r, id)
    local n = r.network:getNode(id)
    return n.x, n.z
end

--- for every edge of a lane: the unit direction and the edge's midpoint
local function eachEdge(r, ids, closed, fn)
    local last = closed and #ids or #ids - 1
    for i = 1, last do
        local ax, az = nodeXZ(r, ids[i])
        local bx, bz = nodeXZ(r, ids[i % #ids + 1])
        local len = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
        fn((bx - ax) / len, (bz - az) / len, (ax + bx) / 2, (az + bz) / 2, len)
    end
end

--- distance of (x, z) outside the field rectangle (0 inside)
local function outside(x, z)
    local dx = math.max(0 - x, 0, x - W)
    local dz = math.max(0 - z, 0, z - H)
    return math.sqrt(dx * dx + dz * dz)
end

TestSimRoads = {}

function TestSimRoads:testTheFieldAndTheLaneCentres()
    local r = ring()
    lu.assertEquals(r.field, { x0 = 0, z0 = 0, x1 = W, z1 = H })
    lu.assertEquals(r.strip, 5)
    lu.assertEquals(r.laneWidth, 3.5)
    lu.assertEquals(r.nearLaneOffset, 6.75)
    lu.assertEquals(r.farLaneOffset, 10.25)
end

function TestSimRoads:testOnTheStraightsTheLanesAreAtTheirOffsetsFromTheFieldEdge()
    local r = ring()
    for _, lane in ipairs({ { r.lanes.ringNear, 6.75 }, { r.lanes.ringFar, 10.25 } }) do
        local found = 0
        for _, id in ipairs(lane[1]) do
            local x, z = nodeXZ(r, id)
            if x > 20 and x < W - 20 and z < 0 then
                lu.assertAlmostEquals(z, -lane[2], 1e-9)
                found = found + 1
            elseif z > 20 and z < H - 20 and x > W then
                lu.assertAlmostEquals(x, W + lane[2], 1e-9)
                found = found + 1
            end
            lu.assertTrue(outside(x, z) >= lane[2] - 1.5, "a corner cuts into the strip")
        end
        lu.assertTrue(found > 300)
    end
end

--- right-hand traffic: the oncoming lane is on the driver's left, so on the near lane the field is on the right
--- (GIANTS: facing (dirX, dirZ) the right side is (-dirZ, dirX))
function TestSimRoads:testRightHandTraffic()
    local r = ring()
    local cx, cz = W / 2, H / 2
    eachEdge(r, r.lanes.ringNear, true, function(dx, dz, mx, mz)
        lu.assertTrue((-dz) * (cx - mx) + dx * (cz - mz) > 0, "near lane: the field is on the right")
    end)
    eachEdge(r, r.lanes.ringFar, true, function(dx, dz, mx, mz)
        lu.assertTrue((-dz) * (cx - mx) + dx * (cz - mz) < 0, "far lane: the field is on the left")
    end)
    -- the silo road: towards the silo (-z) on the lane at larger x, which is on the right facing -z
    local outX = nodeXZ(r, r.lanes.siloOut[1])
    local inX = nodeXZ(r, r.lanes.siloIn[1])
    lu.assertAlmostEquals(outX, 150 + 1.75, 1e-9)
    lu.assertAlmostEquals(inX, 150 - 1.75, 1e-9)
end

function TestSimRoads:testRoundedCornersAndNodesAbout2mApart()
    local r = ring()
    for _, lane in ipairs({ r.lanes.ringNear, r.lanes.ringFar }) do
        local prevX, prevZ
        eachEdge(r, lane, true, function(dx, dz, _, _, len)
            lu.assertTrue(len > 0.5 and len <= 2.5, string.format("edge of %.2f m", len))
            if prevX then
                local angle = math.abs(math.atan2(prevX * dz - prevZ * dx, prevX * dx + prevZ * dz))
                lu.assertTrue(angle / len <= 1 / 8 + 0.01, string.format("radius %.1f m", len / angle))
            end
            prevX, prevZ = dx, dz
        end)
    end
end

function TestSimRoads:testTheSiloRoadIsStraightAndLongAndTheSiloHasTwoBaysSideBySide()
    local r = ring()
    local out = r.lanes.siloOut
    local x1, z1 = nodeXZ(r, out[1])
    local x2, z2 = nodeXZ(r, out[#out])
    lu.assertEquals(x1, x2)
    lu.assertTrue(z1 < -12 and z1 > -25, "starts at the ring")
    lu.assertAlmostEquals(z2, -12 - 2000, 1e-9)
    lu.assertEquals(#r.siloBays, 2)
    local ax, az = nodeXZ(r, r.siloBays[1])
    local bx, bz = nodeXZ(r, r.siloBays[2])
    lu.assertEquals(az, bz)
    lu.assertTrue(math.abs(ax - bx) >= 6, "bays side by side")
    lu.assertTrue(az < z2, "beyond the end of the silo road")
end

function TestSimRoads:testTheSiloDistanceAndTheRoadPositionCanBeChosen()
    local r = SimRoads.ring(300, 100, { siloDistance = 500, siloX = 80 })
    local x, z = nodeXZ(r, r.lanes.siloOut[#r.lanes.siloOut])
    lu.assertAlmostEquals(x, 81.75, 1e-9)
    lu.assertAlmostEquals(z, -512, 1e-9)
end

function TestSimRoads:testEveryRoadPointLeadsToTheSiloAndBack()
    local r = ring()
    local net = r.network
    local to = net:costsTo(r.siloBays)
    local from = net:costsFrom(r.siloBays)
    for id = 1, net:getNodeCount() do
        lu.assertTrue(to[id] < math.huge, "no way to the silo from node " .. id)
        lu.assertTrue(from[id] < math.huge, "no way from the silo to node " .. id)
    end
end

--- all turns at the junction: from both ring lanes onto the silo road and back onto both, without going round
function TestSimRoads:testTheJunctionAllowsAllTurns()
    local r = ring()
    local net = r.network
    local function viaTime(from, to)
        return net:costsTo(to)[from]
    end
    local out1 = r.lanes.siloOut[1]
    for _, lane in ipairs({ r.lanes.ringNear, r.lanes.ringFar }) do
        -- the lane's node closest to the junction from which it leads onto the silo road
        local best = math.huge
        for _, id in ipairs(lane) do
            local x, z = nodeXZ(r, id)
            if z < 0 and math.abs(x - 150) < 30 then
                best = math.min(best, viaTime(id, out1))
            end
        end
        lu.assertTrue(best < 10, string.format("%.1f s onto the silo road", best))
    end
    local in1 = r.lanes.siloIn[#r.lanes.siloIn]
    for _, lane in ipairs({ r.lanes.ringNear, r.lanes.ringFar }) do
        local best = math.huge
        for _, id in ipairs(lane) do
            local x, z = nodeXZ(r, id)
            if z < 0 and math.abs(x - 150) < 30 then
                best = math.min(best, viaTime(in1, id))
            end
        end
        lu.assertTrue(best < 10, string.format("%.1f s from the silo road", best))
    end
end

--- after unloading in a bay the way back uses the other lane of the silo road
function TestSimRoads:testFromTheBaysTheWayBackIsOnTheOtherLane()
    local r = ring()
    local route = r.network:route(r.siloBays[1], r.lanes.ringNear[1])
    local onIn, onOut = false, false
    for _, p in ipairs(route) do
        if p.z < -100 and p.z > -1900 then
            if math.abs(p.x - 148.25) < 1e-6 then onIn = true end
            if math.abs(p.x - 151.75) < 1e-6 then onOut = true end
        end
    end
    lu.assertTrue(onIn)
    lu.assertFalse(onOut)
end

function TestSimRoads:testTheRingNodesAreListedForTheFieldSide()
    local r = ring()
    lu.assertEquals(#r.ringNodes, #r.lanes.ringNear + #r.lanes.ringFar)
    lu.assertTrue(r.isNearLane[r.lanes.ringNear[1]])
    lu.assertFalse(r.isNearLane[r.lanes.ringFar[1]] or false)
    lu.assertTrue(r.network:getNodeCount() > 3000)
end
