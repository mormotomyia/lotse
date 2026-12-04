--[[
Unloader turn planner (scripts/harvest/UnloaderTurnPlanner.lua): the unloader's own turn from its pose to a
target pose (position + heading), with its own turning radius, inside an allowed area and outside a
forbidden one. Forward first; reversing only when no forward path fits, and then as little as possible.
Poses are world poses {x, z, yaw} with yaw = atan2(dirX, dirZ): facing +z is yaw 0, left is +x, yaw grows
when turning left. Path points carry x, z, yaw (vehicle heading, also when reversing), curvature and forward.

The land U-turn case: the unloader drove in the lane of row 1 (x = 0) heading +z and reaches the headland at
z = 0. After the chopper's turn its target is in the same lane at z = -2, heading -z.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/Dubins.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/UnloaderTurnPlanner.lua")

local R = 6
local LANE_START = { x = 0, z = 0, yaw = 0 }
local LANE_GOAL = { x = 0, z = -2, yaw = math.pi }

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

--- headland z in [-1, depth], x in [-30, 30], plus the lane x in [-3.75, 3.75] for z < 0
local function landArea(depth)
    return function(x, z)
        if z >= -1 and z <= depth and x >= -30 and x <= 30 then
            return true
        end
        return z < 0 and x >= -3.75 and x <= 3.75
    end
end

local function rectangle(x1, x2, z1, z2)
    return function(x, z)
        return x >= x1 and x <= x2 and z >= z1 and z <= z2
    end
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

local function assertContinuous(path, step)
    for i = 2, #path do
        local d = math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].z - path[i - 1].z) ^ 2)
        lu.assertTrue(d <= step + 1e-6, "gap of " .. d .. " m at point " .. i)
        -- the heading never jumps, not even at a cusp
        lu.assertTrue(math.abs(angleDiff(path[i].yaw, path[i - 1].yaw)) <= step / R + 1e-6)
        lu.assertTrue(math.abs(path[i].curvature) <= 1 / R + 1e-9)
    end
end

local function assertAllInside(path, isAllowed, isForbidden)
    for i, p in ipairs(path) do
        lu.assertTrue(isAllowed(p.x, p.z), string.format("point %d (%.2f, %.2f) not allowed", i, p.x, p.z))
        if isForbidden then
            lu.assertFalse(isForbidden(p.x, p.z), string.format("point %d (%.2f, %.2f) forbidden", i, p.x, p.z))
        end
    end
end

local function anyPoint(path, predicate)
    for _, p in ipairs(path) do
        if predicate(p.x, p.z) then
            return true
        end
    end
    return false
end

local function countReversePoints(path)
    local n = 0
    for _, p in ipairs(path) do
        if not p.forward then
            n = n + 1
        end
    end
    return n
end

TestUnloaderTurnPlanner = {}

function TestUnloaderTurnPlanner:testOpenSpaceForwardPathHasTheShortestDubinsLength()
    local goals = { { x = 14, z = 5, yaw = math.pi / 2 }, { x = -3, z = 20, yaw = 0.3 }, { x = 4, z = -2, yaw = math.pi } }
    for _, goal in ipairs(goals) do
        local start = { x = 1, z = 2, yaw = 0.1 }
        local path = UnloaderTurnPlanner.plan(start, goal, { turningRadius = R })
        local dubins = Dubins.solve({ x = start.z, y = start.x, t = start.yaw }, { x = goal.z, y = goal.x, t = goal.yaw }, R)
        lu.assertNotNil(path)
        lu.assertEquals(path.type, "forward")
        lu.assertAlmostEquals(path.length, Dubins.length(dubins), 1e-6)
        lu.assertEquals(path.reverseLength, 0)
        lu.assertEquals(countReversePoints(path), 0)
        assertStartsAndEndsAt(path, start, goal)
        assertContinuous(path, 0.5)
    end
end

function TestUnloaderTurnPlanner:testStepSetsTheSampleDistance()
    local path = UnloaderTurnPlanner.plan({ x = 0, z = 0, yaw = 0 }, { x = 14, z = 0, yaw = math.pi },
                                          { turningRadius = R, step = 2 })
    assertContinuous(path, 2)
    lu.assertTrue(#path >= path.length / 2)
    lu.assertTrue(#path <= path.length / 2 + 5)
end

function TestUnloaderTurnPlanner:testLandUTurnInADeepHeadlandIsForwardAndStaysInside()
    local isAllowed = landArea(22.5)
    local path = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = isAllowed })
    lu.assertNotNil(path)
    lu.assertEquals(path.type, "forward")
    lu.assertEquals(path.reverseLength, 0)
    lu.assertEquals(countReversePoints(path), 0)
    assertStartsAndEndsAt(path, LANE_START, LANE_GOAL)
    assertContinuous(path, 0.5)
    assertAllInside(path, isAllowed)
end

function TestUnloaderTurnPlanner:testShallowHeadlandNeedsReversingButAsLittleAsPossible()
    local isAllowed = landArea(8)
    local path = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = isAllowed })
    lu.assertNotNil(path)
    lu.assertEquals(path.type, "reversing")
    lu.assertTrue(path.reverseLength > 0)
    -- a 3-point turn needs about R * pi / 3 (6.3 m) of reversing here
    lu.assertTrue(path.reverseLength <= R * math.pi / 3 + 1e-6, "reverseLength " .. path.reverseLength)
    lu.assertTrue(path.reverseLength < 2 * R * math.pi)
    lu.assertTrue(countReversePoints(path) > 0)
    assertStartsAndEndsAt(path, LANE_START, LANE_GOAL)
    assertContinuous(path, 0.5)
    assertAllInside(path, isAllowed)
    lu.assertTrue(path.checks <= UnloaderTurnPlanner.DEFAULTS.maxChecks)
end

function TestUnloaderTurnPlanner:testReverseLengthIsTheLengthOfTheReversePoints()
    local path = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = landArea(8) })
    local reverse, total = 0, 0
    for i = 2, #path do
        local d = math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].z - path[i - 1].z) ^ 2)
        total = total + d
        if not path[i].forward then
            reverse = reverse + d
        end
    end
    lu.assertAlmostEquals(reverse, path.reverseLength, 0.05)
    lu.assertAlmostEquals(total, path.length, 0.05 * path.length)
end

function TestUnloaderTurnPlanner:testReversePointsCarryTheReverseSpeedLimit()
    local path = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = landArea(8) })
    for _, p in ipairs(path) do
        if not p.forward then
            lu.assertAlmostEquals(p.maxSpeed, 10 / 3.6, 1e-9)
        else
            lu.assertNil(p.maxSpeed)
        end
    end
    path = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL,
                                    { turningRadius = R, isAllowed = landArea(8), maxReverseSpeed = 1.5 })
    lu.assertEquals(path.maxReverseSpeed, 1.5)
    for _, p in ipairs(path) do
        if not p.forward then
            lu.assertEquals(p.maxSpeed, 1.5)
        end
    end
end

function TestUnloaderTurnPlanner:testForbiddenSideMakesItTurnTheOtherWay()
    local isAllowed = landArea(22.5)
    local isForbidden = rectangle(6, 15, 0, 22.5)
    local free = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = isAllowed })
    lu.assertTrue(anyPoint(free, isForbidden))  -- precondition: the free turn's loop swings out to +x
    local path = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL,
                                          { turningRadius = R, isAllowed = isAllowed, isForbidden = isForbidden })
    lu.assertNotNil(path)
    lu.assertEquals(path.type, "forward")
    lu.assertAlmostEquals(path.length, free.length, 1e-6)   -- the mirrored turn
    assertStartsAndEndsAt(path, LANE_START, LANE_GOAL)
    assertAllInside(path, isAllowed, isForbidden)
end

function TestUnloaderTurnPlanner:testForbiddenMiddleOfTheHeadlandIsAvoided()
    local isAllowed = landArea(22.5)
    local isForbidden = rectangle(-8, 8, 9, 22.5)
    local free = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = isAllowed })
    lu.assertTrue(anyPoint(free, isForbidden))
    local path = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL,
                                          { turningRadius = R, isAllowed = isAllowed, isForbidden = isForbidden })
    lu.assertNotNil(path)
    assertStartsAndEndsAt(path, LANE_START, LANE_GOAL)
    assertContinuous(path, 0.5)
    assertAllInside(path, isAllowed, isForbidden)
end

function TestUnloaderTurnPlanner:testTooNarrowForAnyTurnReturnsNil()
    -- only a 4 m wide corridor, turning radius 6: neither a forward turn nor a 3-point turn fits
    local corridor = function(x, z)
        return x >= -2 and x <= 2
    end
    local path, reason = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = corridor })
    lu.assertNil(path)
    lu.assertEquals(reason, "no path")
end

function TestUnloaderTurnPlanner:testGoalInForbiddenAreaReturnsNil()
    local path, reason = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL,
                                                  { turningRadius = R, isForbidden = rectangle(-1, 1, -3, -1) })
    lu.assertNil(path)
    lu.assertEquals(reason, "goal not allowed")
end

function TestUnloaderTurnPlanner:testMissingTurningRadiusReturnsNil()
    local path, reason = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, {})
    lu.assertNil(path)
    lu.assertEquals(reason, "no turning radius")
end

function TestUnloaderTurnPlanner:testIsDeterministic()
    local a = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = landArea(8) })
    local b = UnloaderTurnPlanner.plan(LANE_START, LANE_GOAL, { turningRadius = R, isAllowed = landArea(8) })
    lu.assertEquals(a.word, b.word)
    lu.assertEquals(#a, #b)
    lu.assertEquals(a.length, b.length)
end

function TestUnloaderTurnPlanner:testStartDeepInTheLaneNeedsALongerStraightFirst()
    -- the unloader is still 20 m down its lane; the default straights after the start (0, R) end in the lane
    local start, goal = { x = 0, z = -20, yaw = 0 }, { x = 0, z = -2, yaw = math.pi }
    local opts = { turningRadius = 6, isAllowed = landArea(22.5) }
    lu.assertNil(UnloaderTurnPlanner.plan(start, goal, opts))
    opts.startExtensions = { 20, 26 }
    local path = UnloaderTurnPlanner.plan(start, goal, opts)
    lu.assertNotNil(path)
    lu.assertEquals(path.type, "forward")
    assertAllInside(path, opts.isAllowed)
end
