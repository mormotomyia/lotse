--[[
Field path planner (scripts/drive/FieldPathPlanner.lua): the unloader's way across a field over ground it may
drive on (harvested ground, the strip beside the field), never through standing crop.
  flood(start, isDrivable, opts): one Dijkstra flood over a grid; costAt(x, z) in seconds (O(1)), pathTo(x, z).
  plan(startPose, goalPose, isDrivable, opts): a path a tractor (turning radius 6 m, width 3 m) can follow,
  in the point format of UnloaderTurnPlanner / PathFollower.
Poses are world poses {x, z, yaw} with yaw = atan2(dirX, dirZ): facing +z is yaw 0, left is +x.
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/PathFollower", "drive/FieldPathPlanner" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")

local R = 6                 -- turning radius of the unloader
local HALF_WIDTH = 1.5      -- the unloader is 3 m wide
local SPEED = 15 / 3.6      -- default field speed, m/s

------------------------------------------------------------------------------------------------------------------------
-- Worlds
------------------------------------------------------------------------------------------------------------------------

local function always()
    return true
end

--- a field x in [0, width], z in [0, depth] with standing crop except the cut rectangles {x1, z1, x2, z2};
--- outside the field drivable up to `outside` m beyond the edge (strip + road), beyond that nothing
local function field(width, depth, outside, cuts)
    return function(x, z)
        if x < -outside or x > width + outside or z < -outside or z > depth + outside then
            return false
        end
        if x < 0 or x > width or z < 0 or z > depth then
            return true
        end
        for _, c in ipairs(cuts) do
            if x >= c[1] and x <= c[3] and z >= c[2] and z <= c[4] then
                return true
            end
        end
        return false
    end
end

--- the same as a 1 m grid of cut cells, like the simulator (a cell is cut if its centre is in a cut rectangle)
local function rasterField(width, depth, outside, cuts)
    local cut = {}
    for iz = 0, depth - 1 do
        for ix = 0, width - 1 do
            local cx, cz = ix + 0.5, iz + 0.5
            for _, c in ipairs(cuts) do
                if cx >= c[1] and cx <= c[3] and cz >= c[2] and cz <= c[4] then
                    cut[iz * width + ix] = true
                    break
                end
            end
        end
    end
    local floor = math.floor
    return function(x, z)
        if x < 0 or x >= width or z < 0 or z >= depth then
            return x >= -outside and x <= width + outside and z >= -outside and z <= depth + outside
        end
        return cut[floor(z) * width + floor(x)] == true
    end
end

local function bounds(minX, minZ, maxX, maxZ)
    return { minX = minX, minZ = minZ, maxX = maxX, maxZ = maxZ }
end

-- a 100 m x 200 m field, all standing except one land row cut along its whole length: the 7.5 m lane
-- x in [40, 47.5]. Outside the field 12 m are drivable (5 m strip + the road).
local LANE = { 40, 0, 47.5, 200 }
local laneField = field(100, 200, 12, { LANE })
local LANE_BOUNDS = bounds(-12, -12, 112, 212)

------------------------------------------------------------------------------------------------------------------------
-- Assertions
------------------------------------------------------------------------------------------------------------------------

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

local function assertStartsAndEndsAt(path, start, goal)
    local first, last = path[1], path[#path]
    lu.assertAlmostEquals(first.x, start.x, 1e-6)
    lu.assertAlmostEquals(first.z, start.z, 1e-6)
    lu.assertAlmostEquals(angleDiff(first.yaw, start.yaw), 0, 1e-6)
    lu.assertAlmostEquals(last.x, goal.x, 1e-6)
    lu.assertAlmostEquals(last.z, goal.z, 1e-6)
    lu.assertAlmostEquals(angleDiff(last.yaw, goal.yaw), 0, 1e-6)
end

--- every point and its whole width (every 0.25 m across) is drivable
local function assertDrivableWithWidth(path, isDrivable)
    for i, p in ipairs(path) do
        local lx, lz = math.cos(p.yaw), -math.sin(p.yaw)      -- left of the heading
        for off = -HALF_WIDTH, HALF_WIDTH + 1e-9, 0.25 do
            local x, z = p.x + lx * off, p.z + lz * off
            lu.assertTrue(isDrivable(x, z), string.format("point %d (%.2f, %.2f), %.2f m to the side: (%.2f, %.2f) "
                                                          .. "not drivable", i, p.x, p.z, off, x, z))
        end
    end
end

--- the path is continuous, forward only, and never turns tighter than the turning radius
local function assertDrivableCurve(path, step)
    for i, p in ipairs(path) do
        lu.assertTrue(p.forward)
        lu.assertTrue(math.abs(p.curvature) <= 1 / R + 1e-9, "curvature at point " .. i)
        if i > 1 then
            local q = path[i - 1]
            local d = math.sqrt((p.x - q.x) ^ 2 + (p.z - q.z) ^ 2)
            lu.assertTrue(d <= step + 1e-6, "gap of " .. d .. " m at point " .. i)
            -- an arc of radius R with the chord d turns by 2 asin(d / 2R)
            local maxTurn = 2 * math.asin(math.min(1, d / (2 * R)))
            lu.assertTrue(math.abs(angleDiff(p.yaw, q.yaw)) <= maxTurn + 1e-6, "heading jumps at point " .. i)
            -- the heading points along the path
            if d > 1e-3 then
                local chordYaw = math.atan2(p.x - q.x, p.z - q.z)
                lu.assertTrue(math.abs(angleDiff(chordYaw, p.yaw)) < 0.1, "heading not along the path at " .. i)
            end
        end
    end
end

local function assertGoodPath(path, start, goal, isDrivable)
    lu.assertNotNil(path)
    assertStartsAndEndsAt(path, start, goal)
    assertDrivableCurve(path, FieldPathPlanner.DEFAULTS.step)
    assertDrivableWithWidth(path, isDrivable)
end

local function pathLength(path)
    local s = 0
    for i = 2, #path do
        s = s + math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].z - path[i - 1].z) ^ 2)
    end
    return s
end

local function milliseconds(f, runs)
    local t0 = os.clock()
    for _ = 1, runs do
        f()
    end
    return (os.clock() - t0) * 1000 / runs
end

------------------------------------------------------------------------------------------------------------------------
-- Flood
------------------------------------------------------------------------------------------------------------------------

TestFieldPathPlannerFlood = {}

function TestFieldPathPlannerFlood:testCostIsDrivingTimeAtTheFieldSpeed()
    local flood = FieldPathPlanner.flood({ x = 0, z = 0 }, always, { bounds = bounds(-10, -10, 110, 10) })
    lu.assertAlmostEquals(flood:costAt(0, 0), 0, 1e-9)
    lu.assertAlmostEquals(flood:costAt(10, 0), 10 / SPEED, 1e-6)
    lu.assertAlmostEquals(flood:costAt(100, 0), 100 / SPEED, 1e-6)
    -- between grid nodes: the nearest reached node plus the straight rest
    lu.assertAlmostEquals(flood:costAt(51, 0), 51 / SPEED, 1e-6)
end

function TestFieldPathPlannerFlood:testCostGrowsWithDistance()
    local flood = FieldPathPlanner.flood({ x = 0, z = 0 }, always, { bounds = bounds(-60, -60, 60, 60) })
    local last = -1
    for d = 0, 50, 5 do
        local c = flood:costAt(d * 0.6, d * 0.8)        -- a ray at an odd angle
        lu.assertTrue(c > last - 1e-9, "cost falls at " .. d)
        -- an 8-neighbour grid overestimates the straight line by at most 8 %
        lu.assertTrue(c >= d / SPEED - 1e-6)
        lu.assertTrue(c <= (1.09 * d + 0.5) / SPEED, string.format("%.2f s for %d m", c, d))
        last = c
    end
end

function TestFieldPathPlannerFlood:testSpeedOption()
    local flood = FieldPathPlanner.flood({ x = 0, z = 0 }, always, { bounds = bounds(-10, -10, 110, 10), speed = 5 })
    lu.assertAlmostEquals(flood:costAt(100, 0), 20, 1e-6)
end

function TestFieldPathPlannerFlood:testUnreachableAndOutsideIsNil()
    -- two harvested pieces of a field without any connection: standing crop between them, nothing outside
    local isDrivable = field(40, 100, 0, { { 0, 0, 40, 40 }, { 0, 60, 40, 100 } })
    local flood = FieldPathPlanner.flood({ x = 20, z = 10 }, isDrivable, { bounds = bounds(0, 0, 40, 100) })
    lu.assertNotNil(flood:costAt(20, 30))
    lu.assertNil(flood:costAt(20, 80), "the other piece")
    lu.assertNil(flood:costAt(20, 50), "in the crop")
    lu.assertNil(flood:costAt(20, 200), "outside the bounds")
    lu.assertNil(flood:pathTo(20, 80))
end

function TestFieldPathPlannerFlood:testGoesAroundStandingCrop()
    -- a block of crop between start and target: the cost is the way around it
    local isDrivable = function(x, z)
        return not (x >= -20 and x <= 20 and z >= 40 and z <= 60)
    end
    local flood = FieldPathPlanner.flood({ x = 0, z = 0 }, isDrivable, { bounds = bounds(-60, -20, 60, 120) })
    local around = 2 * math.sqrt(21.5 ^ 2 + 40 ^ 2) + 20      -- at least the vehicle's half width beside the block
    lu.assertTrue(flood:costAt(0, 100) >= around / SPEED, string.format("%.1f s", flood:costAt(0, 100)))
    lu.assertTrue(flood:costAt(0, 100) <= 1.15 * around / SPEED, string.format("%.1f s", flood:costAt(0, 100)))
end

function TestFieldPathPlannerFlood:testAGapNarrowerThanTheVehicleIsClosed()
    -- a crop wall across the whole area with a 2 m gap: the 3 m wide unloader does not fit through it
    local function wall(gap)
        return function(x, z)
            return not (z >= 50 and z <= 52 and (x < 0 or x > gap))
        end
    end
    local b = bounds(-20, 0, 20, 100)
    lu.assertNil(FieldPathPlanner.flood({ x = 0, z = 10 }, wall(2), { bounds = b }):costAt(0, 80))
    lu.assertNotNil(FieldPathPlanner.flood({ x = 0, z = 10 }, wall(6), { bounds = b }):costAt(0, 80))
end

function TestFieldPathPlannerFlood:testFollowsANarrowLane()
    local flood = FieldPathPlanner.flood({ x = 43.75, z = 10 }, laneField, { bounds = LANE_BOUNDS })
    local c = flood:costAt(43.75, 190)
    lu.assertNotNil(c)
    lu.assertTrue(c <= 182 / SPEED, string.format("%.1f s", c))
    -- the grid path keeps the vehicle's width inside the lane
    local path = flood:pathTo(43.75, 190)
    for i = 2, #path - 1 do
        local p = path[i]
        lu.assertTrue(p.x >= 40 + HALF_WIDTH and p.x <= 47.5 - HALF_WIDTH, string.format("x = %.2f", p.x))
    end
end

function TestFieldPathPlannerFlood:testPathToRunsFromTheStartToTheTarget()
    local isDrivable = function(x, z)
        return not (x >= -20 and x <= 20 and z >= 40 and z <= 60)
    end
    local flood = FieldPathPlanner.flood({ x = 0.3, z = 0.4 }, isDrivable, { bounds = bounds(-60, -20, 60, 120) })
    local path = flood:pathTo(1.1, 100.2)
    lu.assertAlmostEquals(path[1].x, 0.3, 1e-9)
    lu.assertAlmostEquals(path[1].z, 0.4, 1e-9)
    lu.assertAlmostEquals(path[#path].x, 1.1, 1e-9)
    lu.assertAlmostEquals(path[#path].z, 100.2, 1e-9)
    for i = 2, #path do
        local d = math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].z - path[i - 1].z) ^ 2)
        lu.assertTrue(d <= 2 * 2 * math.sqrt(2) + 1e-6)     -- the first and last hop: up to 2 cells diagonal
        lu.assertTrue(isDrivable(path[i].x, path[i].z))
    end
end

-- the feature's field, 600 m x 200 m, as a 1 m grid like the simulator: part of the headland, one land and a few
-- lanes harvested, standing crop elsewhere; 10 m outside the field drivable (strip and road)
local BIG_CUTS = {
    { 0, 0, 320, 15 }, { 0, 0, 15, 200 },                         -- headland, partly
    { 15, 15, 135, 200 },                                          -- a land
    { 150, 15, 157.5, 200 }, { 300, 15, 307.5, 120 }, { 420, 15, 427.5, 200 },   -- lanes
}
local bigField
local BIG_BOUNDS = bounds(-10, -10, 610, 210)

local function getBigField()
    bigField = bigField or rasterField(600, 200, 10, BIG_CUTS)
    return bigField
end

function TestFieldPathPlannerFlood:testFloodOverTheWholeFieldTakesAFewMilliseconds()
    local isDrivable = getBigField()
    local flood
    local ms = milliseconds(function()
        flood = FieldPathPlanner.flood({ x = 153.75, z = 100 }, isDrivable, { bounds = BIG_BOUNDS })
    end, 10)
    print(string.format("\n  flood 620 m x 220 m, %d nodes (2 m), %d reached: %.1f ms", flood.nodes, flood.settled, ms))
    lu.assertNotNil(flood:costAt(-5, 100), "the strip beside the field")
    lu.assertNotNil(flood:costAt(423.75, 100), "another lane, over the strip")
    lu.assertNil(flood:costAt(250, 100), "standing crop")
    lu.assertTrue(ms < 20, string.format("%.1f ms", ms))
end

function TestFieldPathPlannerFlood:testStartInTheCropReachesNothing()
    local flood = FieldPathPlanner.flood({ x = 20, z = 50 }, laneField, { bounds = LANE_BOUNDS })
    lu.assertNil(flood:costAt(43.75, 100))
    lu.assertEquals(flood.reason, "start not drivable")
end

------------------------------------------------------------------------------------------------------------------------
-- Plan
------------------------------------------------------------------------------------------------------------------------

TestFieldPathPlannerPlan = {}

function TestFieldPathPlannerPlan:testOpenFieldStraight()
    local start, goal = { x = 0, z = 0, yaw = 0 }, { x = 0, z = 100, yaw = 0 }
    local path = FieldPathPlanner.plan(start, goal, always, { bounds = bounds(-50, -20, 50, 120) })
    assertGoodPath(path, start, goal, always)
    for _, p in ipairs(path) do
        lu.assertAlmostEquals(p.x, 0, 1e-6)
    end
    lu.assertAlmostEquals(path.length, 100, 1e-6)
    lu.assertAlmostEquals(pathLength(path), 100, 1e-6)
end

function TestFieldPathPlannerPlan:testPointFormatForThePathFollower()
    local start, goal = { x = 0, z = 0, yaw = 0 }, { x = 20, z = 60, yaw = math.pi / 2 }
    local path = FieldPathPlanner.plan(start, goal, always, { bounds = bounds(-50, -20, 80, 120), speed = 5 })
    assertGoodPath(path, start, goal, always)
    for _, p in ipairs(path) do
        lu.assertTrue(p.forward)
        lu.assertEquals(p.maxSpeed, 5)
    end
    lu.assertAlmostEquals(path.length, pathLength(path), 0.01)
    lu.assertAlmostEquals(path.time, path.length / 5, 1e-6)
end

function TestFieldPathPlannerPlan:testDrivesAroundABlockOfStandingCrop()
    local isDrivable = function(x, z)
        return not (x >= -20 and x <= 20 and z >= 40 and z <= 60)
    end
    local start, goal = { x = 0, z = 0, yaw = 0 }, { x = 0, z = 100, yaw = 0 }
    local path, reason = FieldPathPlanner.plan(start, goal, isDrivable, { bounds = bounds(-60, -20, 60, 120) })
    lu.assertNotNil(path, reason)
    assertGoodPath(path, start, goal, isDrivable)
    lu.assertTrue(path.length < 140, string.format("%.1f m", path.length))
end

function TestFieldPathPlannerPlan:testUnreachableGoal()
    local isDrivable = field(40, 100, 0, { { 0, 0, 40, 40 }, { 0, 60, 40, 100 } })
    local path, reason = FieldPathPlanner.plan({ x = 20, z = 10, yaw = 0 }, { x = 20, z = 80, yaw = 0 }, isDrivable,
                                               { bounds = bounds(0, 0, 40, 100) })
    lu.assertNil(path)
    lu.assertEquals(reason, "unreachable")
end

function TestFieldPathPlannerPlan:testStartOrGoalInStandingCrop()
    local b = { bounds = LANE_BOUNDS }
    local inLane, inCrop = { x = 43.75, z = 100, yaw = 0 }, { x = 20, z = 100, yaw = 0 }
    local path, reason = FieldPathPlanner.plan(inLane, inCrop, laneField, b)
    lu.assertNil(path)
    lu.assertEquals(reason, "goal not drivable")
    path, reason = FieldPathPlanner.plan(inCrop, inLane, laneField, b)
    lu.assertNil(path)
    lu.assertEquals(reason, "start not drivable")
    -- the vehicle's width counts: 1 m from the crop is not enough for a 3 m wide unloader
    path, reason = FieldPathPlanner.plan({ x = 41, z = 100, yaw = 0 }, inLane, laneField, b)
    lu.assertEquals(reason, "start not drivable")
end

function TestFieldPathPlannerPlan:testFollowsANarrowLane()
    local start, goal = { x = 43.75, z = 10, yaw = 0 }, { x = 43.75, z = 190, yaw = 0 }
    local path = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS })
    assertGoodPath(path, start, goal, laneField)
end

function TestFieldPathPlannerPlan:testFollowsANarrowLaneFromItsSide()
    -- starting off the lane's centre line and heading slightly askew
    local start, goal = { x = 42, z = 10, yaw = 0.05 }, { x = 45.5, z = 190, yaw = 0 }
    local path, reason = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS })
    lu.assertNotNil(path, reason)
    assertGoodPath(path, start, goal, laneField)
end

--- typical: the unloader is full, leaves its lane at the field edge and turns onto the strip along the edge
function TestFieldPathPlannerPlan:testLeavesTheFieldFromALaneOntoTheStrip()
    local start = { x = 43.75, z = 150, yaw = 0 }
    for _, goal in ipairs({ { x = 70, z = 202.5, yaw = math.pi / 2 }, { x = 20, z = 202.5, yaw = -math.pi / 2 } }) do
        local path, reason = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS })
        lu.assertNotNil(path, reason)
        assertGoodPath(path, start, goal, laneField)
        lu.assertTrue(path.length < 52.5 + 26.25 + 15, string.format("%.1f m", path.length))
    end
end

--- and the way back: from the strip into the lane, down to the chopper
function TestFieldPathPlannerPlan:testComesBackFromTheStripIntoALane()
    local start, goal = { x = 70, z = 202.5, yaw = -math.pi / 2 }, { x = 43.75, z = 150, yaw = math.pi }
    local path, reason = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS })
    lu.assertNotNil(path, reason)
    assertGoodPath(path, start, goal, laneField)
end

--- facing the wrong end of the lane: no room to turn in it, so out at the other end and round the field
function TestFieldPathPlannerPlan:testLeavesALaneForwardWhenItFacesTheOtherWay()
    local start, goal = { x = 43.75, z = 20, yaw = math.pi }, { x = 80, z = 205, yaw = math.pi / 2 }
    local path, reason = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS })
    lu.assertNotNil(path, reason)
    assertGoodPath(path, start, goal, laneField)
    local minZ = math.huge
    for _, p in ipairs(path) do
        minZ = math.min(minZ, p.z)
    end
    lu.assertTrue(minZ < 0, "left the lane at its lower end")
end

function TestFieldPathPlannerPlan:testUsesAGivenFlood()
    -- one flood per trip: its costs chose the goal, plan reuses it for the way there
    local start, goal = { x = 43.75, z = 150, yaw = 0 }, { x = 70, z = 202.5, yaw = math.pi / 2 }
    local flood = FieldPathPlanner.flood(start, laneField, { bounds = LANE_BOUNDS })
    local path, reason = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS, flood = flood })
    lu.assertNotNil(path, reason)
    assertGoodPath(path, start, goal, laneField)
    lu.assertIs(path.flood, flood)
end

function TestFieldPathPlannerPlan:testPlanOnTheWholeFieldTakesAFewMilliseconds()
    local isDrivable = getBigField()
    local cases = {
        { "lane to the strip", { x = 153.75, z = 100, yaw = 0 }, { x = 200, z = 205, yaw = math.pi / 2 } },
        { "lane to another lane", { x = 153.75, z = 100, yaw = 0 }, { x = 423.75, z = 100, yaw = math.pi } },
        { "harvested land to the strip", { x = 75, z = 100, yaw = 0 }, { x = 300, z = -5, yaw = math.pi / 2 } },
    }
    for _, c in ipairs(cases) do
        local path, reason
        local ms = milliseconds(function()
            path, reason = FieldPathPlanner.plan(c[2], c[3], isDrivable, { bounds = BIG_BOUNDS })
        end, 5)
        lu.assertNotNil(path, c[1] .. ": " .. tostring(reason))
        assertGoodPath(path, c[2], c[3], isDrivable)
        print(string.format("\n  plan %s: %.0f m, %d Dubins pieces, %d checks: %.1f ms", c[1], path.length, path.hops,
                            path.checks, ms))
        lu.assertTrue(ms < 30, string.format("%s: %.1f ms", c[1], ms))
    end
end

------------------------------------------------------------------------------------------------------------------------
-- Closed loop: SimVehicle + PathFollower drive a planned path
------------------------------------------------------------------------------------------------------------------------

--- drives the path with the unloader (turning radius 6 m) at the field speed; returns the vehicle, whether the
--- follower finished, how far the vehicle's sides were outside drivable ground at most (m), and the largest
--- distance to the path
local function drive(path, isDrivable, start)
    local v = SimVehicle.new({ x = start.x, z = start.z, yaw = start.yaw, wheelbase = 3,
                               maxSteeringAngle = math.atan(3 / R), maxSpeed = 40 / 3.6 })
    local f = PathFollower.new(path, { speed = SPEED })
    local maxOutside, maxOff = 0, 0
    for _ = 1, 4000 do
        local cmd = f:update(v:getPose())
        if f:isFinished() then
            break
        end
        v:step(0.05, cmd)
        -- how far the vehicle's side sticks out: the largest lateral offset (every 0.1 m) still drivable
        local lx, lz = math.cos(v.yaw), -math.sin(v.yaw)
        for side = -1, 1, 2 do
            local inside = -1
            for off = 0, HALF_WIDTH + 1e-9, 0.1 do
                if not isDrivable(v.x + lx * off * side, v.z + lz * off * side) then
                    break
                end
                inside = off
            end
            maxOutside = math.max(maxOutside, HALF_WIDTH - inside)
        end
        local best = math.huge
        for _, q in ipairs(path) do
            best = math.min(best, (q.x - v.x) ^ 2 + (q.z - v.z) ^ 2)
        end
        maxOff = math.max(maxOff, math.sqrt(best))
    end
    return v, f:isFinished(), maxOutside, maxOff
end

TestFieldPathPlannerClosedLoop = {}

function TestFieldPathPlannerClosedLoop:testDrivesOutOfALaneOntoTheStripOnDrivableGround()
    local start = { x = 43.75, z = 150, yaw = 0 }
    for _, goal in ipairs({ { x = 70, z = 202.5, yaw = math.pi / 2 }, { x = 20, z = 202.5, yaw = -math.pi / 2 } }) do
        local path = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS })
        lu.assertNotNil(path)
        local v, finished, maxOutside, maxOff = drive(path, laneField, start)
        print(string.format("\n  lane -> strip (%.0f, %.1f): %.2f m outside, %.2f m off the path", goal.x, goal.z,
                            maxOutside, maxOff))
        lu.assertTrue(finished, "did not reach the end")
        lu.assertTrue(maxOutside < 0.5, string.format("%.2f m outside the drivable ground", maxOutside))
        lu.assertTrue(math.sqrt((v.x - goal.x) ^ 2 + (v.z - goal.z) ^ 2) < 1.5)
        lu.assertTrue(math.cos(v.yaw - goal.yaw) > 0.95, "ends facing along the edge")
    end
end

function TestFieldPathPlannerClosedLoop:testDrivesFromTheStripIntoALaneOnDrivableGround()
    local start, goal = { x = 70, z = 202.5, yaw = -math.pi / 2 }, { x = 43.75, z = 150, yaw = math.pi }
    local path = FieldPathPlanner.plan(start, goal, laneField, { bounds = LANE_BOUNDS })
    lu.assertNotNil(path)
    local v, finished, maxOutside, maxOff = drive(path, laneField, start)
    print(string.format("\n  strip -> lane: %.2f m outside, %.2f m off the path", maxOutside, maxOff))
    lu.assertTrue(finished, "did not reach the end")
    lu.assertTrue(maxOutside < 0.5, string.format("%.2f m outside the drivable ground", maxOutside))
    lu.assertTrue(math.cos(v.yaw - goal.yaw) > 0.95, "ends facing down the lane")
end

function TestFieldPathPlannerPlan:testBoundsDefaultToStartAndGoalPlusPadding()
    local isDrivable = function(x, z)
        return not (x >= -20 and x <= 20 and z >= 40 and z <= 60)
    end
    local start, goal = { x = 0, z = 0, yaw = 0 }, { x = 0, z = 100, yaw = 0 }
    local path = FieldPathPlanner.plan(start, goal, isDrivable)            -- 30 m around them: room beside the block
    assertGoodPath(path, start, goal, isDrivable)
    local path2, reason = FieldPathPlanner.plan(start, goal, isDrivable, { padding = 10 })
    lu.assertNil(path2)
    lu.assertEquals(reason, "unreachable")
end

function TestFieldPathPlannerPlan:testGivesUpAfterMaxChecks()
    local isDrivable = function(x, z)
        return not (x >= -20 and x <= 20 and z >= 40 and z <= 60)
    end
    local path, reason = FieldPathPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = 0, z = 100, yaw = 0 }, isDrivable,
                                               { maxChecks = 3 })
    lu.assertNil(path)
    lu.assertEquals(reason, "too many checks")
end

function TestFieldPathPlannerFlood:testKeepsNoSampleLatticeAfterTheFlood()
    local flood = FieldPathPlanner.flood({ x = 0, z = 0 }, always, { bounds = bounds(-10, -10, 110, 10) })
    lu.assertNil(flood.grid.isClear, "the drivability samples are only needed while flooding")
    lu.assertAlmostEquals(flood:costAt(100, 0), 100 / SPEED, 1e-6)
end
