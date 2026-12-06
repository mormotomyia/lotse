--[[
FieldCoordinator: the operations lead of a field with several forage harvesters on the headland.
Rule: the harvester on ring k stays behind the harvester on ring k-1 (the next outer ring), by at least
minGap metres measured along the outer harvester's course, so that the inner team (harvester + unloader beside it
in lane k-1) is always behind the whole outer team. The place next to the inner harvester is where the outer course
passes it, followed monotonically along the inner course (no jump at the start/end overlap of the outer ring); an
inner ring that starts next to the closing half of the outer round starts one round earlier (negative). The inner one waits as long as needed, the outer one never waits for the inner one. The
constraint ends when the outer harvester has finished ring k-1 (or left its headland).
]]
local lu = require("luaunit")
for _, f in ipairs({ "CourseGeometry", "HeadlandPlan", "CourseCoverage", "ConflictChecker", "FieldCourse" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/" .. f .. ".lua")
end
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/FieldCoordinator.lua")

local W, R = 7.5, 3.5
local SPEED = 12 / 3.6

local function rectCourses(width, height, nVehicles, nHeadlands, options)
    local courses, err = FieldCourse.generate({
        boundary = { { x = 0, z = 0 }, { x = width, z = 0 }, { x = width, z = height }, { x = 0, z = height } },
        workingWidth = W, headerWidth = W, nVehicles = nVehicles, nHeadlands = nHeadlands, turningRadius = R,
        options = options,
    })
    assert(courses, err)
    return courses
end

--- the courses without their way in from the field edge (section "entry"): they start at their round start, as
--- late as they would get there
local function withoutEntry(courses)
    local out = {}
    for v, c in ipairs(courses) do
        local i, len = 1, 0
        while c.waypoints[i].section == "entry" do
            local a, b = c.waypoints[i], c.waypoints[i + 1]
            len = len + math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
            i = i + 1
        end
        local wps = {}
        for k = i, #c.waypoints do
            table.insert(wps, c.waypoints[k])
        end
        out[v] = { vehicleIndex = v, startDelay = c.startDelay + len, waypoints = wps }
    end
    return out
end

--- copies of single-ring courses with the round driven the other way round (same round start point, same rows),
--- without the way in; a lead-in before the round becomes waiting at the round start for as long as it took
local function reversedHeadlands(courses)
    courses = withoutEntry(courses)
    local out = {}
    for v, c in ipairs(courses) do
        local h = 0
        while c.waypoints[h + 1] and c.waypoints[h + 1].section == "headland" do
            h = h + 1
        end
        local first, leadIn = 1, 0
        while first < h and (c.waypoints[first].x ~= c.waypoints[h].x or c.waypoints[first].z ~= c.waypoints[h].z) do
            local a, b = c.waypoints[first], c.waypoints[first + 1]
            leadIn = leadIn + math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
            first = first + 1
        end
        if first == h then
            first, leadIn = 1, 0        -- not a closed round (it turns off into the cross lane): all of it
        end
        local wps = {}
        for i = h, first, -1 do
            local wp = c.waypoints[i]
            table.insert(wps, { x = wp.x, z = wp.z, section = wp.section, headlandIndex = wp.headlandIndex })
        end
        for i = h + 1, #c.waypoints do
            table.insert(wps, c.waypoints[i])
        end
        out[v] = { vehicleIndex = v, startDelay = c.startDelay + leadIn, waypoints = wps }
    end
    return out
end

--- the headland part of a course as a polyline with arc length: { x = {}, z = {}, s = {}, ring = {}, length }
local function headlandOf(course)
    local p = { x = {}, z = {}, s = {}, ring = {} }
    local len = 0
    -- the way in from the field edge first (no ring), then the headland rounds
    local seenHeadland = false
    for i, wp in ipairs(course.waypoints) do
        if wp.section == "headland" then
            seenHeadland = true
        elseif wp.section ~= "entry" or seenHeadland then
            break
        end
        if i > 1 then
            len = len + math.sqrt((wp.x - p.x[i - 1]) ^ 2 + (wp.z - p.z[i - 1]) ^ 2)
        end
        p.x[i], p.z[i], p.s[i], p.ring[i] = wp.x, wp.z, len, wp.headlandIndex
    end
    p.length = len
    return p
end

--- point at arc length s of a headland polyline, and the ring of the segment it is on
local function pointAt(p, s)
    local n = #p.s
    if s <= 0 then
        return p.x[1], p.z[1], p.ring[1]
    end
    for i = 2, n do
        if p.s[i] >= s then
            local segLen = p.s[i] - p.s[i - 1]
            local t = segLen > 0 and (s - p.s[i - 1]) / segLen or 1
            return p.x[i - 1] + t * (p.x[i] - p.x[i - 1]), p.z[i - 1] + t * (p.z[i] - p.z[i - 1]), p.ring[i]
        end
    end
    return p.x[n], p.z[n], p.ring[n]
end

local function onHeadland(x, z)
    return { x = x, z = z, onHeadland = true }
end

local function assertFree(r)
    lu.assertFalse(r.hold)
    lu.assertNil(r.maxSpeed)
    lu.assertNil(r.gap)
end

-- 300 x 100 m, 3 harvesters, one ring each. Ring k lies (k - 0.5) * W inside the boundary, harvester k drives
-- ring k. FieldCourse drives the rings clockwise seen from above (+x right, +z up): up the left side, along the
-- top toward +x, ... Everybody starts at the bottom left corner (decided by the user): the round of harvester 1
-- at (3.75, 3.75), of harvester 2 at (11.25, 11.25), 7.5 m further up the left side; the outer course passes the
-- inner start right after its own start. The inner harvesters set off later (startDelay).
local TOP = { 100 - 0.5 * W, 100 - 1.5 * W, 100 - 2.5 * W }
local START = { 3.75, 11.25 }      -- the round of harvester k starts at the bottom left corner of ring k
local START_BEHIND = START[1] - START[2]
local P1_TOP150 = (96.25 - START[1]) + (150 - 3.75)     -- progress of harvester 1 at (150, top)

TestFieldCoordinator = {}

function TestFieldCoordinator:setUp()
    -- the ring tests: without the way in from the field edge (see testTheWayInFromTheFieldEdgeIsTheStartOfTheHeadland)
    self.courses = withoutEntry(rectCourses(300, 100, 3, 3))
    self.fc = FieldCoordinator.new(self.courses)
    -- the same rings driven counter-clockwise: every inner start lies ahead of the outer start
    self.reversed = reversedHeadlands(self.courses)
end

-- Every harvester starts outside the field edge and drives in (FieldCourse, section "entry"): the way in counts as
-- the start of its headland. At its first waypoint it is at 0, at its round start at the length of its way in.
function TestFieldCoordinator:testTheWayInFromTheFieldEdgeIsTheStartOfTheHeadland()
    local courses = rectCourses(300, 100, 3, 3)
    local fc = FieldCoordinator.new(courses)
    local states = {}
    for v, c in ipairs(courses) do
        lu.assertEquals(c.waypoints[1].section, "entry")
        states[v] = onHeadland(c.waypoints[1].x, c.waypoints[1].z)
    end
    fc:update(states)
    for v = 1, 3 do
        lu.assertEquals(fc:progress(v), 0)
    end
    local wps, i, len = courses[1].waypoints, 1, 0
    while wps[i].section == "entry" do
        len = len + math.sqrt((wps[i + 1].x - wps[i].x) ^ 2 + (wps[i + 1].z - wps[i].z) ^ 2)
        i = i + 1
    end
    states[1] = onHeadland(wps[i].x, wps[i].z)
    fc:update(states)
    lu.assertAlmostEquals(fc:progress(1), len, 1e-6)
end

function TestFieldCoordinator:testOnTheWayInAHarvesterCountsAsOnItsHeadland()
    -- the state the callers (HarvestOperation, FieldSim) pass on: before the driver has a state, on its way in and
    -- on its rounds it is on its headland, on its rows and when parking not
    lu.assertTrue(FieldCoordinator.isOnHeadland(nil))
    lu.assertTrue(FieldCoordinator.isOnHeadland({ section = "entry" }))
    -- the cross lane comes after the rounds of the innermost one: it has left its headland
    lu.assertFalse(FieldCoordinator.isOnHeadland({ section = "lane" }))
    lu.assertTrue(FieldCoordinator.isOnHeadland({ section = "headland" }))
    lu.assertFalse(FieldCoordinator.isOnHeadland({ section = "row" }))
    lu.assertFalse(FieldCoordinator.isOnHeadland({ section = "park" }))
end

function TestFieldCoordinator:testProgressIsMeasuredAlongTheOwnHeadland()
    self.fc:update({ onHeadland(150, TOP[1]), onHeadland(110, TOP[2]), onHeadland(70, TOP[3]) })
    lu.assertAlmostEquals(self.fc:progress(1), P1_TOP150, 1e-6)
    local rc = FieldCoordinator.new(self.reversed)
    rc:update({ onHeadland(150, TOP[1]), onHeadland(110, TOP[2]), onHeadland(70, TOP[3]) })
    lu.assertAlmostEquals(rc:progress(1), (START[1] - 3.75) + 292.5 + 92.5 + (296.25 - 150), 1e-6)
end

function TestFieldCoordinator:testEveryoneAtTheStartBeforeAnybodyMovedTheInnerOnesHoldUnlessFarBehind()
    -- outside the field the inner ones may set off: their rings start only after their way in (they stop before
    -- their ring if the outer one is not far enough ahead by then); driven the other way round they start ahead
    for _, case in ipairs({ { rectCourses(300, 100, 3, 3), false }, { self.reversed, true } }) do
        local fc = FieldCoordinator.new(case[1])
        local states = {}
        for v, c in ipairs(case[1]) do
            states[v] = onHeadland(c.waypoints[1].x, c.waypoints[1].z)
        end
        local out = fc:update(states)
        assertFree(out[1])
        lu.assertEquals(out[2].hold, case[2])
        lu.assertEquals(out[3].hold, case[2])
        lu.assertEquals(fc:progress(1), 0)
    end
end

function TestFieldCoordinator:testAnInnerStartBehindTheOuterStartCountsAsBehindTheOuterHarvester()
    local states = { onHeadland(3.75, START[1]), onHeadland(11.25, START[2]), onHeadland(18.75, 25.9375) }
    local out = self.fc:update(states)
    lu.assertTrue(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, START_BEHIND, 1e-6)
    -- the outer harvester has driven 22.8 m: the inner one is 29.69 m behind and may start
    states[1] = onHeadland(3.75, 90)
    out = self.fc:update(states)
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, START_BEHIND + 90 - START[1], 1e-6)
    lu.assertAlmostEquals(out[2].maxSpeed, math.sqrt(2 * 1.0 * (START_BEHIND + 90 - START[1] - 25)), 1e-6)
end

function TestFieldCoordinator:testInnerAtTheSamePlaceAsTheOuterHolds()
    local out = self.fc:update({ onHeadland(150, TOP[1]), onHeadland(150, TOP[2]), onHeadland(30, TOP[3]) })
    lu.assertTrue(out[2].hold)
    lu.assertEquals(out[2].maxSpeed, 0)
    lu.assertAlmostEquals(out[2].gap, 0, 1e-6)
end

function TestFieldCoordinator:testInnerTenMetresBehindHolds()
    local out = self.fc:update({ onHeadland(150, TOP[1]), onHeadland(140, TOP[2]), onHeadland(30, TOP[3]) })
    lu.assertTrue(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 10, 1e-6)
end

function TestFieldCoordinator:testInnerFortyMetresBehindIsOnlyLimitedByItsBrakingDistance()
    local out = self.fc:update({ onHeadland(150, TOP[1]), onHeadland(110, TOP[2]), onHeadland(30, TOP[3]) })
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 40, 1e-6)
    -- 15 m left until 25 m behind: stops smoothly with 1 m/s^2, faster than working speed
    lu.assertAlmostEquals(out[2].maxSpeed, math.sqrt(2 * 1.0 * 15), 1e-6)
    lu.assertTrue(out[2].maxSpeed > SPEED)
end

function TestFieldCoordinator:testInnerAheadOfTheOuterHolds()
    local out = self.fc:update({ onHeadland(150, TOP[1]), onHeadland(200, TOP[2]), onHeadland(30, TOP[3]) })
    lu.assertTrue(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, -50, 1e-6)
end

function TestFieldCoordinator:testInnerSlowsDownSmoothlyBeforeTheAllowedPoint()
    local fc = FieldCoordinator.new(self.courses, { minGap = 25, deceleration = 0.5 })
    local out = fc:update({ onHeadland(150, TOP[1]), onHeadland(120, TOP[2]), onHeadland(30, TOP[3]) })
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].maxSpeed, math.sqrt(2 * 0.5 * 5), 1e-6)
end

function TestFieldCoordinator:testMinGapIsAParameter()
    local fc = FieldCoordinator.new(self.courses, { minGap = 5 })
    local out = fc:update({ onHeadland(150, TOP[1]), onHeadland(140, TOP[2]), onHeadland(30, TOP[3]) })
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].maxSpeed, math.sqrt(2 * 1.0 * 5), 1e-6)
end

function TestFieldCoordinator:testTheOuterHarvesterIsNeverConstrained()
    -- the inner ones even ahead of it
    local out = self.fc:update({ onHeadland(150, TOP[1]), onHeadland(200, TOP[2]), onHeadland(250, TOP[3]) })
    assertFree(out[1])
    lu.assertTrue(out[2].hold)
    lu.assertTrue(out[3].hold)
end

function TestFieldCoordinator:testOuterHasLeftTheHeadlandReleasesTheInner()
    local out = self.fc:update({ { x = 150, z = 50, onHeadland = false }, onHeadland(150, TOP[2]),
                                 onHeadland(100, TOP[3]) })
    assertFree(out[1])
    assertFree(out[2])
    -- ring 3 still has to stay behind ring 2
    lu.assertNotNil(out[3].maxSpeed)
    lu.assertAlmostEquals(out[3].gap, 50, 1e-6)
end

function TestFieldCoordinator:testInnerOnItsRowsIsNotConstrained()
    local c1 = self.courses[1].waypoints[1]
    local out = self.fc:update({ onHeadland(c1.x, c1.z), { x = 100, z = 50, onHeadland = false },
                                 { x = 200, z = 50, onHeadland = false } })
    assertFree(out[2])
    assertFree(out[3])
end

function TestFieldCoordinator:testThreeRingsChained()
    -- ring 2 is 30 m behind ring 1, ring 3 at the same place as ring 2: only ring 3 holds
    local out = self.fc:update({ onHeadland(150, TOP[1]), onHeadland(120, TOP[2]), onHeadland(120, TOP[3]) })
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 30, 1e-6)
    lu.assertTrue(out[3].hold)
    lu.assertAlmostEquals(out[3].gap, 0, 1e-6)
    -- ring 3 is 40 m behind ring 2 (but 70 m behind ring 1): the gap counts to the next outer ring only.
    -- (new coordinator: progress is only tracked forward)
    out = FieldCoordinator.new(self.courses):update({ onHeadland(150, TOP[1]), onHeadland(120, TOP[2]),
                                                      onHeadland(80, TOP[3]) })
    lu.assertFalse(out[3].hold)
    lu.assertAlmostEquals(out[3].gap, 40, 1e-6)
end

function TestFieldCoordinator:testOuterRingDoneReleasesTheInnerOneOnItsNextRoundToo()
    -- 2 harvesters, 4 rings: harvester 1 drives rings 1 and 3, harvester 2 rings 2 and 4. Harvester 2 has finished
    -- ring 2 and is on ring 4: harvester 1 on ring 3 is free, harvester 2 has to stay behind it
    local fc = FieldCoordinator.new(withoutEntry(rectCourses(300, 100, 2, 4)))
    local out = fc:update({ onHeadland(150, 100 - 2.5 * W), onHeadland(150, 100 - 3.5 * W) })
    assertFree(out[1])
    lu.assertTrue(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 0, 1e-6)
end

function TestFieldCoordinator:testOuterProgressIsTrackedMonotonicallyAcrossItsStartPoint()
    -- the outer harvester drives a whole round; at the end it is back at its start point, but its progress is
    -- the full ring, not 0
    local p = headlandOf(self.courses[1])
    for s = 0, p.length, 2 do
        local x, z = pointAt(p, s)
        self.fc:update({ onHeadland(x, z) })
    end
    local x, z = pointAt(p, p.length)
    self.fc:update({ onHeadland(x, z) })
    lu.assertAlmostEquals(self.fc:progress(1), p.length, 1e-6)
end

function TestFieldCoordinator:testMissingStatesAreUnconstrained()
    local out = self.fc:update({ onHeadland(150, TOP[1]) })
    assertFree(out[1])
    assertFree(out[2])
    assertFree(out[3])
end

-- contested sides: a side of chopper v is blocked for its unloader if another chopper is on that side within
-- contestLateral (19 m: two unloaders beside their choppers at 7 m and 5 m apart, the agreed hard limit;
-- perpendicular to v's heading, > 0) and contestAlong (50 m, |along v's heading|).
-- GIANTS: facing +z, left is +x.
local function onRows(x, z, dirX, dirZ)
    return { x = x, z = z, dirX = dirX, dirZ = dirZ, onHeadland = false }
end

local function assertSides(r, left, right)
    lu.assertEquals(r.blockLeft, left)
    lu.assertEquals(r.blockRight, right)
end

function TestFieldCoordinator:testOncomingChopperOnTheLeftBlocksTheLeftSideOfBoth()
    -- v faces +z, w 14 m to its left (+x) faces -z: for w, v is on its left as well
    local out = self.fc:update({ onRows(100, 50, 0, 1), onRows(114, 60, 0, -1) })
    assertSides(out[1], true, false)
    assertSides(out[2], true, false)
    assertSides(out[3], false, false)
end

function TestFieldCoordinator:testChopperOnTheRightBlocksTheRightSide()
    local out = self.fc:update({ onRows(100, 50, 0, 1), onRows(86, 50, 0, 1) })
    assertSides(out[1], false, true)
    assertSides(out[2], true, false)
end

function TestFieldCoordinator:testBothSidesBlocked()
    local out = self.fc:update({ onRows(100, 50, 0, 1), onRows(110, 30, 0, 1), onRows(85, 70, 0, -1) })
    assertSides(out[1], true, true)
end

function TestFieldCoordinator:testAheadAndBehindLimits()
    for _, case in ipairs({ { 49, true }, { 51, false }, { -49, true }, { -51, false } }) do
        local out = FieldCoordinator.new(self.courses):update({ onRows(100, 50, 0, 1),
                                                                onRows(110, 50 + case[1], 0, 1) })
        assertSides(out[1], case[2], false)
    end
end

function TestFieldCoordinator:testLateralLimit()
    for _, case in ipairs({ { 18, true }, { 20, false } }) do
        local out = FieldCoordinator.new(self.courses):update({ onRows(100, 50, 0, 1),
                                                                onRows(100 + case[1], 50, 0, 1) })
        assertSides(out[1], case[2], false)
    end
    -- straight ahead blocks no side
    local out = FieldCoordinator.new(self.courses):update({ onRows(100, 50, 0, 1), onRows(100, 70, 0, 1) })
    assertSides(out[1], false, false)
end

function TestFieldCoordinator:testLimitsAreParametersAndHeadingNeedNotBeNormalised()
    -- heading along +x (left is -z), not normalised; w 20 m to the left, 30 m ahead
    local fc = FieldCoordinator.new(self.courses, { contestLateral = 15, contestAlong = 50 })
    local out = fc:update({ onRows(100, 50, 3, 0), onRows(130, 30, 1, 0) })
    assertSides(out[1], false, false)
    fc = FieldCoordinator.new(self.courses, { contestLateral = 25, contestAlong = 25 })
    out = fc:update({ onRows(100, 50, 3, 0), onRows(130, 30, 1, 0) })
    assertSides(out[1], false, false)
    fc = FieldCoordinator.new(self.courses, { contestLateral = 25, contestAlong = 35 })
    out = fc:update({ onRows(100, 50, 3, 0), onRows(130, 30, 1, 0) })
    assertSides(out[1], true, false)
end

function TestFieldCoordinator:testWithoutHeadingNothingIsBlockedForTheChopperButItStillBlocksOthers()
    local out = self.fc:update({ { x = 100, z = 50, onHeadland = false }, onRows(114, 50, 0, 1) })
    assertSides(out[1], false, false)
    assertSides(out[2], false, true)
end

function TestFieldCoordinator:testAChopperOnTheHeadlandBlocksAsWell()
    -- harvester 1 on the top of ring 1 facing +x (left is -z), harvester 2 on a row 15 m below facing -x (left is +z)
    local out = self.fc:update({ { x = 150, z = TOP[1], dirX = 1, dirZ = 0, onHeadland = true },
                                 onRows(150, TOP[1] - 15, -1, 0) })
    assertSides(out[1], true, false)
    assertSides(out[2], true, false)
end

function TestFieldCoordinator:testWhereTwoLandsMeetOnTheRealField()
    -- where two lands meet their rows may be driven one behind the other: harvester 1 on the row of its land at the
    -- border, harvester 2 on the neighbouring row of its land, both toward +x in the middle of the field, 6.875 m
    -- apart: both block the side toward each other
    local function rowsOf(course)
        local z = {}
        for _, wp in ipairs(course.waypoints) do
            if wp.section == "row" then
                z[wp.rowIndex] = wp.z
            end
        end
        return z
    end
    local rows1, rows2 = rowsOf(self.courses[1]), rowsOf(self.courses[2])
    local z1, z2
    for r, z in pairs(rows1) do
        if not z1 and (rows2[r - 1] or rows2[r + 1]) then
            z1, z2 = z, rows2[r - 1] or rows2[r + 1]
        end
    end
    local s1, s2 = onRows(150, z1, 1, 0), onRows(150, z2, 1, 0)
    lu.assertAlmostEquals(math.abs(s1.z - s2.z), 6.875, 1e-6)
    s2.x = s2.x - 40 * s2.dirX              -- pairGap behind
    local out = self.fc:update({ s1, s2 })
    local function towardOther(st, other)
        local lx, lz = st.dirZ, -st.dirX
        return (other.x - st.x) * lx + (other.z - st.z) * lz > 0
    end
    local left1 = towardOther(s1, s2)
    assertSides(out[1], left1, not left1)
    local left2 = towardOther(s2, s1)
    assertSides(out[2], left2, not left2)
end

-- Where two lands meet, the two rows at the border are driven one behind the other (the same way) or one after the
-- other, never towards each other (decided by the user). The plan only estimates the timing; on the field the
-- coordinator makes sure: a chopper whose next row lies beside a row another chopper is driving (or turning into)
-- the other way stops at the end of its row until that one has left it.

--- per row of a course: first and last waypoint, and the row driven after it
local function rowInfo(course)
    local first, last, order = {}, {}, {}
    for _, wp in ipairs(course.waypoints) do
        if wp.section == "row" then
            if first[wp.rowIndex] == nil then
                table.insert(order, wp.rowIndex)
            end
            first[wp.rowIndex] = first[wp.rowIndex] or wp
            last[wp.rowIndex] = wp
        end
    end
    local nextRow = {}
    for i = 1, #order - 1 do
        nextRow[order[i]] = order[i + 1]
    end
    return first, last, order, nextRow
end

--- a chopper on row r of course c, `back` m before the end of the row, heading along it
local function onRow(c, r, back, turning)
    local first, last = rowInfo(c)
    local a, b = first[r], last[r]
    local len = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    local dx, dz = (b.x - a.x) / len, (b.z - a.z) / len
    return { x = b.x - dx * back, z = b.z - dz * back, dirX = dx, dirZ = dz, onHeadland = false, rowIndex = r,
             isTurning = turning or false }
end

--- the border of the lands of courses 1 and 2: the row of course 2 before its border row, its border row, and the
--- neighbouring row of course 1
local function border(courses)
    local _, _, order2, next2 = rowInfo(courses[2])
    local _, _, order1 = rowInfo(courses[1])
    local own1 = {}
    for _, r in ipairs(order1) do
        own1[r] = true
    end
    for _, r in ipairs(order2) do
        local nr = next2[r]
        if nr and (own1[nr - 1] or own1[nr + 1]) then
            return r, nr, own1[nr - 1] and nr - 1 or nr + 1
        end
    end
end

function TestFieldCoordinator:testAChopperWaitsAtTheEndOfItsRowBeforeTheBorderRowWhileTheNeighbourComesTowardsIt()
    local courses = withoutEntry(rectCourses(600, 200, 2, 2))
    local before, row, other = border(courses)
    lu.assertNotNil(before)
    local first1, last1 = rowInfo(courses[1])
    local first2, last2 = rowInfo(courses[2])
    -- the two border rows go opposite ways (or this test means nothing)
    local d1x = last1[other].x - first1[other].x
    local d2x = last2[row].x - first2[row].x
    lu.assertTrue(d1x * d2x < 0)
    local fc = FieldCoordinator.new(courses)
    -- chopper 1 on its border row, chopper 2 20 m before the end of the row before its border row: it slows down to
    -- stop at the end
    local out = fc:update({ onRow(courses[1], other, 300), onRow(courses[2], before, 20) })
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].maxSpeed, math.sqrt(2 * FieldCoordinator.DEFAULTS.deceleration * 20), 0.5)
    lu.assertNil(out[1].maxSpeed)
    -- at the end it stands
    out = fc:update({ onRow(courses[1], other, 200), onRow(courses[2], before, 0) })
    lu.assertTrue(out[2].hold)
    -- also while chopper 1 is still turning into its border row
    local _, _, _, next1 = rowInfo(courses[1])
    local prev1
    for r, nr in pairs(next1) do
        if nr == other then
            prev1 = r
        end
    end
    out = fc:update({ onRow(courses[1], prev1, 0, true), onRow(courses[2], before, 0) })
    lu.assertTrue(out[2].hold)
    -- once chopper 1 has left its row (parking: no row), chopper 2 goes on
    local gone = onRow(courses[1], other, 0)
    gone.rowIndex = nil
    out = fc:update({ gone, onRow(courses[2], before, 0) })
    lu.assertFalse(out[2].hold)
    lu.assertNil(out[2].maxSpeed)
end

function TestFieldCoordinator:testNoWaitingForAChopperOnTheBorderRowGoingTheSameWay()
    local courses = withoutEntry(rectCourses(600, 200, 2, 2))
    local before, row, other = border(courses)
    local fc = FieldCoordinator.new(courses)
    local st1 = onRow(courses[1], other, 300)
    -- turned round: as if it drove its border row the same way as chopper 2 will
    st1.dirX, st1.dirZ = -st1.dirX, -st1.dirZ
    local out = fc:update({ st1, onRow(courses[2], before, 0) })
    lu.assertFalse(out[2].hold)
    lu.assertNil(out[2].maxSpeed)
    lu.assertNotNil(row)
end

-- two hand-made square rings: the outer one starts at (0, 40) and runs up the left side (400 m). The inner one
-- (320 m) starts at (10, innerStartZ) and ends there after its round.
local function squareCourses(innerStartZ)
    innerStartZ = innerStartZ or 60
    local function course(v, ring, points)
        local wps = {}
        for _, pt in ipairs(points) do
            table.insert(wps, { x = pt[1], z = pt[2], section = "headland", headlandIndex = ring })
        end
        table.insert(wps, { x = 50, z = 50, section = "row", rowIndex = v })
        return { vehicleIndex = v, waypoints = wps, startDelay = 0 }
    end
    return {
        course(1, 1, { { 0, 40 }, { 0, 100 }, { 100, 100 }, { 100, 0 }, { 0, 0 }, { 0, 40 } }),
        course(2, 2, { { 10, innerStartZ }, { 10, 90 }, { 90, 90 }, { 90, 10 }, { 10, 10 }, { 10, innerStartZ } }),
    }
end

function TestFieldCoordinator:testTheInnerStartIsMappedToTheOuterCourseNextToIt()
    local fc = FieldCoordinator.new(squareCourses())
    local out = fc:update({ onHeadland(0, 70), onHeadland(10, 60) })
    lu.assertTrue(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 30 - 20, 1e-6)
    out = fc:update({ onHeadland(0, 95), onHeadland(10, 60) })
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 55 - 20, 1e-6)
end

function TestFieldCoordinator:testAnInnerStartBehindTheOuterStartIsUnwrappedContinuously()
    -- the inner one starts 10 m behind the outer start: -10 m on the outer course, then on across the outer start
    -- point without a jump
    local fc = FieldCoordinator.new(squareCourses(30))
    local out = fc:update({ onHeadland(0, 40), onHeadland(10, 30) })
    lu.assertTrue(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 10, 1e-6)
    for z = 30, 50 do
        out = fc:update({ onHeadland(0, 80), onHeadland(10, z) })
        lu.assertAlmostEquals(out[2].gap, 40 - (z - 40), 1e-6)
    end
end

function TestFieldCoordinator:testTheRingStartEndOverlapDoesNotMakeTheGapJump()
    -- at the end of its round the inner one passes the outer start point (0, 40): next to it the outer course
    -- is both at 5 m and at the end of its round. The inner one came from behind, so it is at the end, ahead of
    -- the outer harvester, which is 5 m before the end of its round
    local fc = FieldCoordinator.new(squareCourses())
    local out
    for z = 20, 45 do
        out = fc:update({ onHeadland(0, 35), onHeadland(10, z) })
        lu.assertTrue(out[2].hold)
        lu.assertTrue(out[2].gap <= 15 + 1e-6)
    end
    lu.assertAlmostEquals(out[2].gap, -5, 1e-6)
    -- a fresh coordinator sees the same: the mapping does not depend on the history of the updates
    fc = FieldCoordinator.new(squareCourses())
    out = fc:update({ onHeadland(0, 35), onHeadland(10, 45) })
    lu.assertAlmostEquals(out[2].gap, -5, 1e-6)
end

function TestFieldCoordinator:testOuterFinishedItsRoundStillKeepsTheInnerBackUntilItHasCrossed()
    -- at the end of its ring the outer one crosses the inner ring (to its next ring or its rows): the inner one
    -- keeps minGap to that end until the outer one is minGap past it or has left its headland
    local fc = FieldCoordinator.new(squareCourses())
    fc:update({ onHeadland(0, 35), onHeadland(10, 30) })
    local out = fc:update({ onHeadland(0, 40), onHeadland(10, 30) })
    lu.assertAlmostEquals(fc:progress(1), 400, 1e-6)
    lu.assertTrue(out[2].hold, "next to the end of the outer ring")
    out = fc:update({ { x = 50, z = 50, onHeadland = false }, onHeadland(10, 30) })
    assertFree(out[2])
end

function TestFieldCoordinator:testTheOuterCrossingTheInnerRingToItsNextRingIsWaitedFor()
    -- measured (v30, with bodies): harvester 1 finished ring 1 at the corner and crossed ring 2 to its ring 3; the
    -- constraint of harvester 2 ended when ring 1 was done, harvester 2 drove on into the crossing and both stood
    -- for each other for the rest of the run. The gap holds until the outer one is minGap past the end of its ring.
    local fc = FieldCoordinator.new(withoutEntry(rectCourses(300, 100, 2, 4)))
    local p1, p2 = headlandOf(withoutEntry(rectCourses(300, 100, 2, 4))[1]),
                   headlandOf(withoutEntry(rectCourses(300, 100, 2, 4))[2])
    local s1, s2, dt, closest = 640, 553, 0.25, math.huge      -- harvester 2 about 42 m behind
    for _ = 1, 4000 do
        local x1, z1 = pointAt(p1, s1)
        local x2, z2 = pointAt(p2, s2)
        local out = fc:update({ onHeadland(x1, z1), onHeadland(x2, z2) })
        closest = math.min(closest, math.sqrt((x1 - x2) ^ 2 + (z1 - z2) ^ 2))
        s1 = s1 + SPEED * dt
        if not out[2].hold then
            s2 = s2 + math.min(SPEED, out[2].maxSpeed or SPEED) * dt
        end
        if s1 > 900 then
            break
        end
    end
    lu.assertTrue(closest >= FieldCoordinator.DEFAULTS.minGap - W,
            string.format("harvester 2 came within %.1f m of harvester 1", closest))
end

function TestFieldCoordinator:testCornerJumpOfTheProjectionIsHandledByTheAllowedPoint()
    -- inner on its left side, 2 m before its corner (10, 90). The outer course next to the inner corner jumps
    -- from (0, 90) to (10, 100), i.e. from 50 m to 70 m. Outer at 75 m: allowed up to 50 m on the outer course,
    -- which is the inner corner itself, 2 m ahead (not 2 m + the jump)
    local fc = FieldCoordinator.new(squareCourses())
    local out = fc:update({ onHeadland(15, 100), onHeadland(10, 88) })
    lu.assertFalse(out[2].hold)
    lu.assertAlmostEquals(out[2].gap, 75 - 48, 1e-6)
    lu.assertAlmostEquals(out[2].maxSpeed, math.sqrt(2 * 1.0 * 2), 1e-6)
end

-- closed loop: kinematic points drive along their headland polylines at working speed, after their startDelay,
-- obeying hold / maxSpeed. Checks the rule independently of the coordinator, with a brute-force place: the
-- nearest point of the outer ring, counted one round earlier if the inner one enters the ring next to the
-- closing half of the outer round, and from there followed by continuity (not by a forward path follower).
local function ownerOfRing(polys)
    local owner = {}
    for v, p in ipairs(polys) do
        for _, k in ipairs(p.ring) do
            owner[k] = v
        end
    end
    return owner
end

--- ring k on polyline p: samples every 0.5 m { x, z, s }, ringEnd, roundStart (s where the closed round starts,
--- after a transition from an earlier ring), roundLength
local function ringInfo(p, k)
    local info = { samples = {} }
    local last
    for i = 2, #p.s do
        if p.ring[i] == k and p.ring[i - 1] == k then
            local segLen = p.s[i] - p.s[i - 1]
            local n = math.max(1, math.ceil(segLen / 0.5))
            for j = 0, n do
                local t = j / n
                table.insert(info.samples, { x = p.x[i - 1] + t * (p.x[i] - p.x[i - 1]),
                                             z = p.z[i - 1] + t * (p.z[i] - p.z[i - 1]), s = p.s[i - 1] + t * segLen })
            end
            info.ringEnd, last = p.s[i], i
        end
    end
    for i = 1, last do
        if p.ring[i] == k and math.abs(p.x[i] - p.x[last]) < 1e-6 and math.abs(p.z[i] - p.z[last]) < 1e-6 then
            info.roundStart = p.s[i]
            break
        end
    end
    -- (the innermost round of the one that cuts the cross lane ends after about 3/4: not closed)
    info.roundStart = info.roundStart or info.samples[1].s
    info.roundLength = info.ringEnd - info.roundStart
    return info
end

--- the place on the outer ring next to (x, z), unwrapped: first time by the half-round criterion, then the nearest
--- sample whose unwrapped value is within [prev - 1, prev + 40]. A tie (at a corner of the inner ring, within
--- 1 cm) goes to the earlier place.
local function placeOf(info, x, z, prev)
    local function eachCandidate(f)
        for _, q in ipairs(info.samples) do
            for b = 0, 1 do
                local u = q.s - b * info.roundLength
                local ok
                if prev == nil then
                    ok = (b == 0) == (q.s - info.roundStart <= info.roundLength / 2)
                else
                    ok = u >= prev - 1 and u <= prev + 40
                end
                if ok then
                    f(u, math.sqrt((q.x - x) ^ 2 + (q.z - z) ^ 2))
                end
            end
        end
    end
    local dMin, best = math.huge, math.huge
    eachCandidate(function(_, d) dMin = math.min(dMin, d) end)
    eachCandidate(function(u, d)
        if d <= dMin + 0.01 then
            best = math.min(best, u)
        end
    end)
    return best
end

--- @return table { finish = {t per harvester}, planned = {t per harvester}, minReportedGap, minCheckedGap, minGap }
local function closedLoop(courses, params)
    local minGap = (params and params.minGap) or FieldCoordinator.DEFAULTS.minGap
    local decel = (params and params.deceleration) or FieldCoordinator.DEFAULTS.deceleration
    local fc = FieldCoordinator.new(courses, params)
    local polys, s, finish = {}, {}, {}
    for v, c in ipairs(courses) do
        polys[v] = headlandOf(c)
        s[v] = 0
    end
    local owner = ownerOfRing(polys)
    local infos = {}
    for k, v in pairs(owner) do
        infos[k] = ringInfo(polys[v], k)
    end
    local result = { minReportedGap = math.huge, minCheckedGap = math.huge, finish = finish, planned = {} }
    local dt, t, moved, places = 0.2, 0, {}, {}
    while t < 20000 do
        local states, done = {}, true
        for v = 1, #courses do
            local x, z = pointAt(polys[v], s[v])
            states[v] = { x = x, z = z, onHeadland = s[v] < polys[v].length }
            done = done and not states[v].onHeadland
        end
        if done then
            break
        end
        local out = fc:update(states)
        for v = 1, #courses do
            local _, _, k = pointAt(polys[v], s[v])
            local u = k and owner[k - 1]        -- on the way in from the field edge: no ring yet
            if states[v].onHeadland and u and u ~= v then
                places[v] = places[v] or {}
                places[v][k] = placeOf(infos[k - 1], states[v].x, states[v].z, places[v][k])
            end
            -- where it has driven to (not where it had to stand: its start, the start of its next ring)
            if states[v].onHeadland and moved[v] then
                if out[v].gap then
                    result.minReportedGap = math.min(result.minReportedGap, out[v].gap)
                end
                if u and u ~= v and s[u] < infos[k - 1].ringEnd then
                    result.minCheckedGap = math.min(result.minCheckedGap, s[u] - places[v][k])
                end
            end
        end
        for v, c in ipairs(courses) do
            if states[v].onHeadland and t >= c.startDelay / SPEED then
                local speed = SPEED
                if out[v].hold then
                    speed = 0
                elseif out[v].maxSpeed then
                    speed = math.min(speed, out[v].maxSpeed)
                end
                local step = speed * dt
                if out[v].maxSpeed then
                    -- braking to the allowed point, without the overshoot of a time step
                    step = math.min(step, out[v].maxSpeed ^ 2 / (2 * decel))
                end
                local before = s[v]
                s[v] = math.min(polys[v].length, s[v] + step)
                moved[v] = s[v] > before
                if s[v] >= polys[v].length then
                    finish[v] = t + dt
                end
            end
        end
        t = t + dt
    end
    for v, c in ipairs(courses) do
        result.planned[v] = (c.startDelay + polys[v].length) / SPEED
    end
    result.minGap = minGap
    return result
end

local function assertClosedLoop(r, nVehicles, maxExtraTime)
    for v = 1, nVehicles do
        lu.assertNotNil(r.finish[v], "harvester " .. v .. " never finished its headland")
        local extra = r.finish[v] - r.planned[v]
        lu.assertTrue(extra < maxExtraTime, "harvester " .. v .. " finishes " .. extra .. " s late")
    end
    lu.assertTrue(r.minReportedGap >= r.minGap - 0.1, "reported gap " .. r.minReportedGap)
    lu.assertTrue(r.minCheckedGap >= r.minGap - 0.6, "checked gap " .. r.minCheckedGap)
    return r
end

function TestFieldCoordinator:testClosedLoopSmallFieldRingsAreDrivenTogether()
    assertClosedLoop(closedLoop(rectCourses(300, 100, 3, 3)), 3, 5)
    -- driven the other way round the inner start lies ahead of the outer start: the shorter inner ring catches up
    assertClosedLoop(closedLoop(self.reversed), 3, 60)
end

function TestFieldCoordinator:testClosedLoopBigFieldRingsAreDrivenTogether()
    local courses = rectCourses(600, 200, 3, 3)
    assertClosedLoop(closedLoop(courses), 3, 5)
    -- (the other way round with whole rounds: the innermost one's turning off into the cross lane is not the point)
    assertClosedLoop(closedLoop(reversedHeadlands(rectCourses(600, 200, 3, 3, { crossLane = false }))), 3, 60)
end

function TestFieldCoordinator:testClosedLoopTwoRoundsPerHarvester()
    -- 2 harvesters, 4 rings: harvester 1 drives rings 1 and 3, harvester 2 rings 2 and 4. On ring 3, harvester 1
    -- is the inner one and stays behind harvester 2 on ring 2
    assertClosedLoop(closedLoop(rectCourses(300, 100, 2, 4)), 2, 5)
end

-- for experiments outside the test run (e.g. waiting times of other fields): dofile this file, then
-- sides taken at any pose (the unloader's target after a turn) --------------------------------------------------------

function TestFieldCoordinator:testSidesTakenAtAPose()
    local others = { { x = 0, z = 0 }, { x = -14, z = 10 } }
    -- facing +z at the origin: left is +x; the second chopper is 14 m to the right, 10 m ahead
    local left, right = FieldCoordinator.sidesTaken(0, 0, 0, 1, others)
    lu.assertFalse(left)
    lu.assertTrue(right)
    left, right = FieldCoordinator.sidesTaken(0, 0, 0, 1, { { x = 14, z = -60 } })
    lu.assertFalse(left)
    lu.assertFalse(right)
    left, right = FieldCoordinator.sidesTaken(0, 0, 0, 1, { { x = 20, z = 0 } }, { contestLateral = 10 })
    lu.assertFalse(left)
end
-- FieldCoordinatorTest.closedLoop(courses) returns finish and planned times per harvester
FieldCoordinatorTest = { closedLoop = closedLoop, rectCourses = rectCourses, reversedHeadlands = reversedHeadlands }
