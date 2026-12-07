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

--- a 4 m grass shoulder beside the road (decided by the user, 2026-12-07: room to manoeuvre and reverse with a
--- trailer): outside the ring road and on both sides of the silo road; inside the ring the strip is the field side
function TestSimRoads:testAShoulderOutsideTheRingRoad()
    local r = ring()
    lu.assertEquals(r.shoulder, 4)
    -- the outer road edge is 5 + 2 * 3.5 = 12 m outside the field edge on the straights
    for _, p in ipairs({ { 300, -12.5 }, { 300, -15.9 }, { W + 13, 100 }, { 300, H + 14 }, { -14, 100 } }) do
        lu.assertTrue(r.isShoulder(p[1], p[2]), string.format("(%.1f, %.1f) is a shoulder", p[1], p[2]))
    end
    for _, p in ipairs({ { 300, 100 }, { 300, -2 }, { 300, -6.75 }, { 300, -11.5 }, { 300, -16.5 }, { -17, 100 } }) do
        lu.assertFalse(r.isShoulder(p[1], p[2]), string.format("(%.1f, %.1f) is no shoulder", p[1], p[2]))
    end
end

--- at a corner the shoulder follows the rounded road: the outer road edge has the radius 9 + 3.5 + 1.75 = 14.25 m
--- round the corner's centre, 2.25 m inside the field corner
function TestSimRoads:testAtACornerTheShoulderFollowsTheRoad()
    local r = ring()
    local c, s = 2.25, math.sqrt(0.5)
    lu.assertTrue(r.isShoulder(c - 16 * s, c - 16 * s))
    lu.assertTrue(r.isShoulder(W - c + 15 * s, H - c + 15 * s))
    lu.assertFalse(r.isShoulder(c - 13 * s, c - 13 * s), "the far lane")
    lu.assertFalse(r.isShoulder(c - 19 * s, c - 19 * s), "beyond the shoulder")
end

function TestSimRoads:testAShoulderOnBothSidesOfTheSiloRoad()
    local r = ring()
    -- the silo road's lanes are 150 +- 1.75, its edges 150 +- 3.5
    for _, z in ipairs({ -30, -500, -2011 }) do
        lu.assertTrue(r.isShoulder(155, z), "east of the silo road at z = " .. z)
        lu.assertTrue(r.isShoulder(145, z), "west of the silo road at z = " .. z)
        lu.assertFalse(r.isShoulder(151, z), "on the lane to the silo at z = " .. z)
        lu.assertFalse(r.isShoulder(149, z), "on the lane back at z = " .. z)
        lu.assertFalse(r.isShoulder(158, z), "beyond the shoulder at z = " .. z)
        lu.assertFalse(r.isShoulder(142, z), "beyond the shoulder at z = " .. z)
    end
end

--- where the silo road meets the ring the turns are road, not shoulder; the grass between them is shoulder
function TestSimRoads:testAtTheJunctionTheTurnsAreNoShoulder()
    local r = ring()
    -- the right turn from the far lane into the silo road: round (159.75, -18.25) with radius 8
    local a = math.rad(135)
    lu.assertFalse(r.isShoulder(159.75 + 8 * math.cos(a), -18.25 + 8 * math.sin(a)))
    -- the right turn from the silo road onto the far lane: round (140.25, -18.25) with radius 8
    a = math.rad(45)
    lu.assertFalse(r.isShoulder(140.25 + 8 * math.cos(a), -18.25 + 8 * math.sin(a)))
    -- the mouth of the silo road between the turns
    lu.assertFalse(r.isShoulder(150, -14))
    -- grass inside the right turns
    lu.assertTrue(r.isShoulder(156, -15))
    lu.assertTrue(r.isShoulder(144, -15.5))
end

function TestSimRoads:testTheShoulderWidthCanBeChosen()
    local wide = SimRoads.ring(300, 100, { shoulder = 6, siloDistance = 100 })
    lu.assertEquals(wide.shoulder, 6)
    lu.assertTrue(wide.isShoulder(60, -17.5))
    lu.assertTrue(wide.isShoulder(150 + 9, -50))
    local none = SimRoads.ring(300, 100, { shoulder = 0, siloDistance = 100 })
    lu.assertFalse(none.isShoulder(60, -12.5))
    lu.assertFalse(none.isShoulder(155, -50))
end

function TestSimRoads:testTheRingNodesAreListedForTheFieldSide()
    local r = ring()
    lu.assertEquals(#r.ringNodes, #r.lanes.ringNear + #r.lanes.ringFar)
    lu.assertTrue(r.isNearLane[r.lanes.ringNear[1]])
    lu.assertFalse(r.isNearLane[r.lanes.ringFar[1]] or false)
    lu.assertTrue(r.network:getNodeCount() > 3000)
end
