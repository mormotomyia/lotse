--[[
Drive path (scripts/drive/DrivePath.lua): the course waypoints with the headland turns inserted at runtime,
plus progress tracking (closest point ahead) and lookahead sampling.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/Dubins.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/TurnPlanner.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/DrivePath.lua")
dofile(ROOT .. "/tests/sim/Courses.lua")

local R = 5

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

TestDrivePath = {}

-- building ---------------------------------------------------------------------

function TestDrivePath:testStraightCourseIsCopied()
    local path = DrivePath.build(SimCourses.straight(20, 5), R)
    lu.assertEquals(#path.points, 5)
    lu.assertAlmostEquals(path.length, 20, 1e-9)
    lu.assertAlmostEquals(path.points[3].s, 10, 1e-9)
    lu.assertEquals(path.points[3].courseIndex, 3)
    lu.assertAlmostEquals(path.points[3].yaw, 0, 1e-9)
    lu.assertEquals(path.points[3].curvature, 0)
    lu.assertEquals(#path.turns, 0)
end

function TestDrivePath:testDuplicatePointsAreSkipped()
    local course = SimCourses.straight(10, 5)
    table.insert(course.waypoints, 2, { x = 0, z = 0, section = "row", harvestedSide = "right" })
    local path = DrivePath.build(course, R)
    lu.assertEquals(#path.points, 3)
    lu.assertAlmostEquals(path.length, 10, 1e-9)
end

function TestDrivePath:testTurnIsInsertedBetweenTurnStartAndTurnEnd()
    local course = SimCourses.twoRows(20, 14, "left")
    local path = DrivePath.build(course, R)
    lu.assertEquals(#path.turns, 1)
    local turn = path.turns[1]
    lu.assertEquals(turn.type, "uTurn")
    lu.assertEquals(turn.direction, "left")
    local first, last = path.points[turn.startIndex], path.points[turn.endIndex]
    lu.assertTrue(first.turnStart)
    lu.assertTrue(last.turnEnd)
    lu.assertEquals(first.courseIndex, 5)
    lu.assertEquals(last.courseIndex, 6)
    lu.assertAlmostEquals(last.x, 14, 1e-6)
    lu.assertAlmostEquals(last.z, 20, 1e-6)
    lu.assertAlmostEquals(path.length, 20 + math.pi * R + 4 + 20, 0.02)   -- chords are a bit shorter than arcs
    for i = turn.startIndex, turn.endIndex - 1 do
        lu.assertTrue(path.points[i].inTurn)
        lu.assertEquals(path.points[i].courseIndex, 5)
    end
    lu.assertFalse(path.points[turn.endIndex].inTurn)
    lu.assertFalse(path.points[turn.startIndex - 1].inTurn)
end

function TestDrivePath:testPointsBetweenTurnStartAndTurnEndAreReplaced()
    local course = SimCourses.twoRows(20, 14, "left")
    table.insert(course.waypoints, 6, { x = 7, z = 30, section = "headland" })
    local path = DrivePath.build(course, R)
    for _, p in ipairs(path.points) do
        lu.assertNotEquals(p.courseIndex, 6)
    end
    lu.assertEquals(path.points[path.turns[1].endIndex].courseIndex, 7)
end

function TestDrivePath:testTurnUsesTheRowHeadings()
    local path = DrivePath.build(SimCourses.twoRows(20, 14, "right"), R)
    local turn = path.turns[1]
    lu.assertEquals(turn.direction, "right")
    lu.assertAlmostEquals(angleDiff(path.points[turn.startIndex].yaw, 0), 0, 0.06)
    lu.assertAlmostEquals(angleDiff(path.points[turn.endIndex].yaw, math.pi), 0, 1e-6)
end

function TestDrivePath:testTurnParametersArePassedOn()
    local path = DrivePath.build(SimCourses.twoRows(20, 14, "left"), R, { turnExitStraight = 4, turnStep = 0.25 })
    local turn = path.turns[1]
    lu.assertAlmostEquals(turn.depth, R + 4, 0.05)
    local before = path.points[turn.endIndex - 1]
    lu.assertAlmostEquals(before.x, 14, 1e-6)
    lu.assertAlmostEquals(before.z, 20.25, 1e-6)
end

function TestDrivePath:testCloseRowGetsABulb()
    local path = DrivePath.build(SimCourses.twoRows(20, 6, "left"), R)
    lu.assertEquals(path.turns[1].type, "bulb")
end

function TestDrivePath:testCurvatureIsSignedLeftPositive()
    local path = DrivePath.build(SimCourses.twoRows(20, 14, "left"), R)
    local turn = path.turns[1]
    local mid = path.points[turn.startIndex + 3]
    lu.assertAlmostEquals(mid.curvature, 1 / R, 0.01)
    path = DrivePath.build(SimCourses.twoRows(20, 14, "right"), R)
    mid = path.points[path.turns[1].startIndex + 3]
    lu.assertAlmostEquals(mid.curvature, -1 / R, 0.01)
end

function TestDrivePath:testTurnStartWithoutTurnEndIsIgnored()
    local course = SimCourses.straight(20, 5)
    course.waypoints[3].turnStart = true
    local path = DrivePath.build(course, R)
    lu.assertEquals(#path.turns, 0)
    lu.assertEquals(#path.points, 5)
end

function TestDrivePath:testTurnStartAsFirstWaypointIsIgnored()
    -- no row before it, so no heading to start the turn from
    local course = SimCourses.twoRows(20, 14, "left")
    local wps = { course.waypoints[5], course.waypoints[6], course.waypoints[7] }
    local path = DrivePath.build({ waypoints = wps }, R)
    lu.assertEquals(#path.turns, 0)
    lu.assertEquals(#path.points, 3)
end

function TestDrivePath:testTurnEndAsLastWaypointAssumesAHalfTurn()
    -- no next waypoint to take the row direction from: assume the next row runs back parallel
    local course = SimCourses.twoRows(20, 14, "left")
    local wps = {}
    for i = 1, 6 do
        wps[i] = course.waypoints[i]
    end
    local path = DrivePath.build({ waypoints = wps }, R)
    lu.assertEquals(#path.turns, 1)
    lu.assertEquals(path.turns[1].type, "uTurn")
    local last = path.points[#path.points]
    lu.assertAlmostEquals(last.x, 14, 1e-6)
    lu.assertAlmostEquals(last.z, 20, 1e-6)
end

function TestDrivePath:testNextTurnStart()
    local path = DrivePath.build(SimCourses.twoRows(20, 14, "left"), R)
    lu.assertAlmostEquals(DrivePath.nextTurnStartS(path, 1), 20, 1e-9)
    lu.assertAlmostEquals(DrivePath.nextTurnStartS(path, 4), 20, 1e-9)
    lu.assertNil(DrivePath.nextTurnStartS(path, path.turns[1].startIndex))   -- no further turn
end

-- turn kinds and turn data ------------------------------------------------------

local function turnPose(x, z, yawDeg)
    return { x = x, z = z, yaw = math.rad(yawDeg) }
end

--- headland corner: along +z to (0, 40), turnStart and turnEnd both there, then along +x (a left corner)
local function cornerCourse()
    local wps = {}
    for z = 0, 40, 5 do
        table.insert(wps, { x = 0, z = z, section = "headland", headlandIndex = 1, harvestedSide = "right" })
    end
    wps[#wps].turnStart = true
    for x = 0, 40, 5 do
        table.insert(wps, { x = x, z = 40, section = "headland", headlandIndex = 1, turnEnd = x == 0 or nil })
    end
    return { vehicleIndex = 1, nVehicles = 1, workingWidth = 9, strategy = "single", waypoints = wps }
end

function TestDrivePath:testRowChangeIsAHalfTurnToAnOffsetLine()
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 20, 0), turnPose(14, 20, 180)), "rowChange")
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 20, 0), turnPose(-4, 20, -180)), "rowChange")   -- close row
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 20, 0), turnPose(9, 24, 165)), "rowChange")     -- not quite parallel
end

function TestDrivePath:testCornerIsAHeadingChangeOnTheSpot()
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 40, 0), turnPose(0, 40, 90)), "corner")
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 40, 0), turnPose(0.3, 40, -120)), "corner")
end

function TestDrivePath:testOtherTurns()
    -- headland end into the first row: 90 degrees, but the end is somewhere else
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 40, 0), turnPose(20, 60, 90)), "other")
    -- a hairpin on the spot is no corner, and no row change either
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 40, 0), turnPose(0, 40, 170)), "other")
    -- half turn back onto the same line
    lu.assertEquals(DrivePath.turnKind(turnPose(0, 40, 0), turnPose(0, 30, 180)), "other")
end

function TestDrivePath:testTurnKnowsItsKindPosesAndDistances()
    local path = DrivePath.build(SimCourses.twoRows(20, 14, "left"), R)
    local turn = path.turns[1]
    lu.assertEquals(turn.kind, "rowChange")
    lu.assertEquals(turn.courseStartIndex, 5)
    lu.assertEquals(turn.courseEndIndex, 6)
    lu.assertAlmostEquals(turn.startPose.x, 0, 1e-9)
    lu.assertAlmostEquals(turn.startPose.z, 20, 1e-9)
    lu.assertAlmostEquals(turn.startPose.yaw, 0, 1e-9)
    lu.assertAlmostEquals(turn.endPose.x, 14, 1e-9)
    lu.assertAlmostEquals(turn.endPose.z, 20, 1e-9)
    lu.assertAlmostEquals(angleDiff(turn.endPose.yaw, math.pi), 0, 1e-9)
    lu.assertAlmostEquals(turn.startS, 20, 1e-9)
    lu.assertAlmostEquals(turn.startS, path.points[turn.startIndex].s, 1e-9)
    lu.assertAlmostEquals(turn.endS, path.points[turn.endIndex].s, 1e-9)
end

--- a bend of `deg` degrees to the left at (0, 40) with turnStart and turnEnd there, sides 40 m long
local function bendCourse(deg)
    local wps = {}
    for z = 0, 40, 5 do
        table.insert(wps, { x = 0, z = z, section = "headland", headlandIndex = 1, harvestedSide = "right" })
    end
    wps[#wps].turnStart = true
    local yaw = math.rad(deg)
    for d = 0, 40, 5 do
        table.insert(wps, { x = d * math.sin(yaw), z = 40 + d * math.cos(yaw), section = "headland",
                            headlandIndex = 1, turnEnd = d == 0 or nil })
    end
    return { vehicleIndex = 1, nVehicles = 1, workingWidth = 9, strategy = "single", waypoints = wps }
end

function TestDrivePath:testHeadlandCornerIsAThreePointTurn()
    local path = DrivePath.build(cornerCourse(), R)
    lu.assertEquals(#path.turns, 1)
    local turn = path.turns[1]
    lu.assertEquals(turn.kind, "corner")
    lu.assertEquals(turn.type, "threePoint")
    lu.assertTrue(turn.reverses)
    lu.assertAlmostEquals(turn.startPose.x, 0, 1e-9)
    lu.assertAlmostEquals(turn.startPose.z, 40, 1e-9)
    lu.assertAlmostEquals(turn.startPose.yaw, 0, 1e-9)
    -- the manoeuvre ends on the next side's line (z = 40), R before the corner, facing along it
    lu.assertAlmostEquals(turn.endPose.x, -R, 1e-6)
    lu.assertAlmostEquals(turn.endPose.z, 40, 1e-6)
    lu.assertAlmostEquals(turn.endPose.yaw, math.pi / 2, 1e-9)
    local last = path.points[turn.endIndex]
    lu.assertAlmostEquals(last.x, -R, 1e-6)
    lu.assertAlmostEquals(last.z, 40, 1e-6)
    lu.assertFalse(last.inTurn)
    -- then forwards along the next side through the corner point (the turnEnd waypoint)
    local after = path.points[turn.endIndex + 1]
    lu.assertAlmostEquals(after.x, 0, 1e-9)
    lu.assertAlmostEquals(after.z, 40, 1e-9)
    lu.assertTrue(after.turnEnd)
    lu.assertEquals(turn.courseEndIndex, 10)
end

function TestDrivePath:testCornerPointsKnowTheirDrivingDirection()
    local path = DrivePath.build(cornerCourse(), R)
    local turn = path.turns[1]
    local pts = path.points
    lu.assertTrue(turn.cuspIndex > turn.startIndex and turn.cuspIndex < turn.endIndex)
    lu.assertAlmostEquals(turn.cuspS, pts[turn.cuspIndex].s, 1e-9)
    for i = 1, turn.cuspIndex do
        lu.assertTrue(pts[i].forward)
    end
    for i = turn.cuspIndex + 1, turn.endIndex do
        lu.assertFalse(pts[i].forward)
        lu.assertTrue(i == turn.endIndex or pts[i].inTurn)
    end
    for i = turn.endIndex + 1, #pts do
        lu.assertTrue(pts[i].forward)
    end
    -- the cusp is R + overshoot past the corner (9 m header: R > 4.5)
    lu.assertAlmostEquals(pts[turn.cuspIndex].z, 40 + R + TurnPlanner.DEFAULTS.cornerOvershoot, 1e-6)
end

function TestDrivePath:testYawIsTheVehicleHeadingAlsoWhenReversing()
    local path = DrivePath.build(cornerCourse(), R)
    local turn = path.turns[1]
    local pts = path.points
    lu.assertAlmostEquals(pts[turn.cuspIndex].yaw, 0, 1e-6)          -- facing +z at the cusp
    lu.assertAlmostEquals(pts[turn.cuspIndex + 1].yaw, 0, 0.06)      -- and still while backing out (chord)
    lu.assertAlmostEquals(angleDiff(pts[turn.endIndex].yaw, math.pi / 2), 0, 1e-6)
    -- backing into a left corner steers right: negative curvature on the arc
    local mid = pts[math.floor((turn.cuspIndex + turn.endIndex) / 2) + 1]
    lu.assertAlmostEquals(mid.curvature, -1 / R, 0.02)
    lu.assertAlmostEquals(pts[turn.cuspIndex].curvature, 0, 1e-6)
end

function TestDrivePath:testRowChangesStayForwardOnly()
    local path = DrivePath.build(SimCourses.twoRows(20, 6, "left"), R)
    lu.assertFalse(path.turns[1].reverses)
    lu.assertNil(path.turns[1].cuspIndex)
    for _, p in ipairs(path.points) do
        lu.assertTrue(p.forward)
    end
end

function TestDrivePath:testGentleBendIsFollowedWithoutAManoeuvre()
    local course = bendCourse(30)
    local path = DrivePath.build(course, R)
    lu.assertEquals(#path.turns, 1)
    local turn = path.turns[1]
    lu.assertEquals(turn.kind, "corner")
    lu.assertEquals(turn.type, "follow")
    lu.assertFalse(turn.reverses)
    lu.assertEquals(turn.startIndex, turn.endIndex)
    lu.assertEquals(#path.points, #course.waypoints - 1)          -- the corner point is there once
    for _, p in ipairs(path.points) do
        lu.assertTrue(p.forward)
        lu.assertFalse(p.inTurn)
    end
    lu.assertAlmostEquals(path.points[turn.startIndex].z, 40, 1e-9)
    lu.assertAlmostEquals(turn.endPose.yaw, math.rad(30), 1e-9)
end

function TestDrivePath:testCornerParametersArePassedOn()
    local path = DrivePath.build(bendCourse(30), R, { cornerMinReverseAngle = math.rad(20), cornerOvershoot = 0 })
    local turn = path.turns[1]
    lu.assertTrue(turn.reverses)
    lu.assertAlmostEquals(path.turns[1].depth, R * math.tan(math.rad(15)), 1e-6)
end

-- progress tracking -------------------------------------------------------------

function TestDrivePath:testClosestPointOnASegment()
    local path = DrivePath.build(SimCourses.straight(20, 5), R)
    local c = DrivePath.findClosest(path, 0.5, 7, 0, 1, 1, 30)
    lu.assertEquals(c.index, 2)
    lu.assertAlmostEquals(c.s, 7, 1e-9)
    lu.assertAlmostEquals(c.lateral, 0.5, 1e-9)    -- facing +z, +x is left
    c = DrivePath.findClosest(path, -0.5, 7, 0, 1, 1, 30)
    lu.assertAlmostEquals(c.lateral, -0.5, 1e-9)
end

function TestDrivePath:testProgressNeverGoesBack()
    local path = DrivePath.build(SimCourses.straight(20, 5), R)
    local c = DrivePath.findClosest(path, 0, 3, 0, 1, 3, 30)
    lu.assertEquals(c.index, 3)
    lu.assertAlmostEquals(c.s, 10, 1e-9)
end

function TestDrivePath:testOvershootAndSkippedWaypointsAreFound()
    local path = DrivePath.build(SimCourses.straight(40, 2), R)
    -- vehicle 1.5 m off the line, already 11 waypoints further than the last known one
    local c = DrivePath.findClosest(path, 1.5, 23, 0, 1, 1, 30)
    lu.assertAlmostEquals(c.s, 23, 1e-9)
end

function TestDrivePath:testSearchIsLimitedAhead()
    local path = DrivePath.build(SimCourses.straight(100, 5), R)
    local c = DrivePath.findClosest(path, 0, 80, 0, 1, 1, 30)
    lu.assertTrue(c.s <= 35 + 1e-9)
end

function TestDrivePath:testRowGoingTheOtherWayIsNotTaken()
    -- at the end of row 1, row 2 is close but runs the other way
    local path = DrivePath.build(SimCourses.twoRows(20, 6, "left"), R)
    local c = DrivePath.findClosest(path, 5, 11, 0, 1, 1, math.huge)
    lu.assertTrue(c.s < 20)
    lu.assertEquals(path.points[c.index].courseIndex, 3)
end

function TestDrivePath:testWithoutHeadingTheNearestWins()
    local path = DrivePath.build(SimCourses.twoRows(20, 6, "left"), R)
    local c = DrivePath.findClosest(path, 5, 11, nil, nil, 1, math.huge)
    lu.assertTrue(c.s > 20)
end

function TestDrivePath:testOnlyWrongHeadingsAvailableStillGivesAResult()
    local path = DrivePath.build(SimCourses.straight(20, 5), R)
    local c = DrivePath.findClosest(path, 0, 10, 0, -1, 1, 30)
    lu.assertAlmostEquals(c.s, 10, 1e-9)
end

function TestDrivePath:testBeyondTheEndClampsToTheEnd()
    local path = DrivePath.build(SimCourses.straight(20, 5), R)
    local c = DrivePath.findClosest(path, 0, 25, 0, 1, 1, 30)
    lu.assertAlmostEquals(c.s, 20, 1e-9)
    lu.assertEquals(c.index, 4)
end

-- lookahead sampling --------------------------------------------------------------

function TestDrivePath:testPointAtInterpolates()
    local path = DrivePath.build(SimCourses.twoRows(20, 14, "left"), R)
    local x, z, index = DrivePath.pointAt(path, 12.5)
    lu.assertAlmostEquals(x, 0, 1e-9)
    lu.assertAlmostEquals(z, 12.5, 1e-9)
    lu.assertEquals(index, 3)
end

function TestDrivePath:testPointAtExtendsBeyondTheEnd()
    local path = DrivePath.build(SimCourses.straight(20, 5), R)
    local x, z = DrivePath.pointAt(path, 23)
    lu.assertAlmostEquals(x, 0, 1e-9)
    lu.assertAlmostEquals(z, 23, 1e-9)
end

function TestDrivePath:testPointAtBeforeTheStartIsTheStart()
    local path = DrivePath.build(SimCourses.straight(20, 5), R)
    local x, z = DrivePath.pointAt(path, -3)
    lu.assertAlmostEquals(z, 0, 1e-9)
end

function TestDrivePath:testSearchFromTheMiddleOfALongPathIsFast()
    -- pointAt uses a start index hint so that it does not scan the whole path
    local path = DrivePath.build(SimCourses.straight(1000, 1), R)
    local x, z, index = DrivePath.pointAt(path, 950.5, 940)
    lu.assertAlmostEquals(z, 950.5, 1e-9)
    lu.assertEquals(index, 951)
end
