--[[
UnloaderNavigator: the unloaders' ways across the field and on the road (features/field_logistics.feature).
Field 600 m x 200 m, fully harvested; road around it 5 m from the edge, silo 2000 m away (tests/sim/Roads.lua).
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/PathFollower", "drive/FieldPathPlanner", "road/RoadNetwork",
                     "road/RoadDriver", "harvest/UnloaderNavigator" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Roads.lua")

local W, H = 600, 200
local roads

local function outside(x, z)
    return math.max(-x, x - W, -z, z - H, 0)
end

local function nav()
    roads = roads or SimRoads.ring(W, H)
    return UnloaderNavigator.new({
        network = roads.network, siloTargets = roads.siloBays, candidates = roads.ringNodes,
        isNearLane = roads.isNearLane,
        isDrivable = function(x, z) return outside(x, z) <= 12 end,
        bounds = { minX = -13, minZ = -13, maxX = W + 13, maxZ = H + 13 },
    })
end

local function lastPoint(leg)
    local pts = leg.path or leg.route
    return pts[#pts]
end

TestUnloaderNavigator = {}

function TestUnloaderNavigator:testToTheSiloAcrossTheFieldThenOnTheRoad()
    local n = nav()
    local legs = n:tripToSilo({ x = 450, z = 150, yaw = 0 })
    lu.assertNotNil(legs)
    lu.assertEquals(#legs, 2)
    lu.assertEquals(legs[1].kind, "field")
    lu.assertEquals(legs[2].kind, "road")
    local e, b = lastPoint(legs[2]), roads.network:getNode(roads.siloBays[1])
    lu.assertAlmostEquals(e.x, b.x, 1e-6)
    lu.assertAlmostEquals(e.z, b.z, 1e-6)
    -- the field leg ends where the road leg starts
    local f, r = lastPoint(legs[1]), legs[2].route[1]
    lu.assertTrue(math.sqrt((f.x - r.x) ^ 2 + (f.z - r.z) ^ 2) < 1)
end

function TestUnloaderNavigator:testTheSiloBaysAreUsedInTurn()
    local n = nav()
    local a = n:tripToSilo({ x = 300, z = 20, yaw = 0 })
    local b = n:tripToSilo({ x = 300, z = 20, yaw = 0 })
    lu.assertNotEquals(lastPoint(a[2]).x, lastPoint(b[2]).x)
end

function TestUnloaderNavigator:testFromTheSiloOnTheRoadThenAcrossTheField()
    local n = nav()
    local bay = n:nodePose(roads.siloBays[1])
    local goal = { x = 500, z = 100, yaw = 0 }
    local legs = n:tripTo({ x = bay.x, z = bay.z, yaw = bay.yaw }, goal)
    lu.assertNotNil(legs)
    lu.assertEquals(legs[1].kind, "road")
    lu.assertEquals(legs[2].kind, "field")
    local e = lastPoint(legs[2])
    lu.assertTrue(math.sqrt((e.x - goal.x) ^ 2 + (e.z - goal.z) ^ 2) < 1)
end

function TestUnloaderNavigator:testOnTheFieldOnlyAcrossTheField()
    local legs = nav():tripTo({ x = 100, z = 100, yaw = 0 }, { x = 150, z = 150, yaw = 0 })
    lu.assertEquals(#legs, 1)
    lu.assertEquals(legs[1].kind, "field")
end

function TestUnloaderNavigator:testItKeepsClearOfObstacles()
    local n = nav()
    n:setObstacles({ { x = 125, z = 125, r = 6 } })
    local legs = n:tripTo({ x = 100, z = 100, yaw = math.pi / 4 }, { x = 150, z = 150, yaw = math.pi / 4 })
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue((p.x - 125) ^ 2 + (p.z - 125) ^ 2 >= 36 - 1e-6)
    end
end

function TestUnloaderNavigator:testOnlyWhereItMayDrive()
    local n = nav()
    local legs = n:tripToSilo({ x = 450, z = 150, yaw = 0 })
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue(outside(p.x, p.z) <= 12)
    end
end

function TestUnloaderNavigator:testFullBehindTheChopperItTurnsRoundOntoTheLaneTowardsTheSilo()
    -- outer headland ring along the top edge cut up to x = 382 (the chopper is there), crop ahead and inside;
    -- the unloader faces +x, the near lane runs -x (towards the silo road): it turns round in strip and road
    local n = nav()
    local function drivable(x, z)
        return outside(x, z) > 0 and outside(x, z) <= 12 or (z >= 192.5 and x <= 382)
    end
    n.isDrivable = drivable
    local legs = n:tripToSilo({ x = 369, z = 196.2, yaw = math.pi / 2 })
    lu.assertNotNil(legs)
    for _, p in ipairs(legs[1].path) do
        lu.assertTrue(drivable(p.x, p.z), string.format("(%.1f, %.1f) not drivable", p.x, p.z))
    end
    -- onto the near lane (it leads towards the silo road), not around the whole field on the far lane
    lu.assertTrue(roads.isNearLane[legs[2].route[1].node])
end

function TestUnloaderNavigator:testToAChopperFarAlongTheHeadlandNotRoundTheWholeField()
    -- the bottom headland is harvested (z <= 22.5), the rest of the field still stands; the unloader in the
    -- headland near the east end faces -x, its chopper's track is 330 m further west
    local n = nav()
    n.isDrivable = function(x, z)
        return outside(x, z) > 0 and outside(x, z) <= 12 or z <= 22.5
    end
    n.isOnFieldOrStrip = function(x, z) return outside(x, z) <= 5 end
    n:setObstacles({ { x = 575, z = -8, r = 4 } })      -- something on the road right below it
    local a = math.atan2(-0.984, -0.181)
    local legs = n:tripTo({ x = 583, z = 18.7, yaw = a }, { x = 254.8, z = 18.8, yaw = -math.pi / 2 })
    lu.assertNotNil(legs)
    -- straight across the headland takes about 330 m / fieldSpeed = 79 s: no way it takes may be slower
    local time = 0
    for _, leg in ipairs(legs) do
        local pts = leg.path or leg.route
        local speed = leg.kind == "road" and n.roadSpeed or n.fieldSpeed
        for i = 2, #pts do
            time = time + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].z - pts[i - 1].z) ^ 2) / speed
            lu.assertTrue(pts[i].z < 30, string.format("(%.0f, %.0f): round the field", pts[i].x, pts[i].z))
        end
    end
    lu.assertTrue(time < 85, string.format("%.0f s", time))
end

function TestUnloaderNavigator:testEtaGrowsWithTheDistance()
    local n = nav()
    lu.assertTrue(n:eta({ x = 0, z = 0 }, { x = 100, z = 0 }) < n:eta({ x = 0, z = 0 }, { x = 300, z = 0 }))
end