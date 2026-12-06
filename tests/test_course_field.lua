--[[
FieldCourse (scripts/course/FieldCourse.lua): field course for 1 to 4 harvesters, in the format of
docs/course-format.md. This file covers the shape of a single course; test_course_multi.lua covers several
harvesters on one field.

Conventions (GIANTS): a vehicle facing +z has its left side at +x.
]]
local lu = require("luaunit")
for _, f in ipairs({ "CourseGeometry", "HeadlandPlan", "CourseCoverage", "ConflictChecker", "FieldCourse" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/" .. f .. ".lua")
end

local function rect(w, h)
    return { { x = 0, z = 0 }, { x = w, z = 0 }, { x = w, z = h }, { x = 0, z = h } }
end

local function params(overrides)
    local p = { boundary = rect(100, 60), workingWidth = 6, headerWidth = 7, nVehicles = 1, nHeadlands = 0,
                turningRadius = 6 }
    for k, v in pairs(overrides or {}) do
        p[k] = v
    end
    return p
end

local function generate(overrides)
    local courses, err = FieldCourse.generate(params(overrides))
    lu.assertNil(err)
    return courses
end

--- "left" if (px, pz) lies to the left of a vehicle at wp heading (hx, hz), else "right"
local function sideOf(wp, hx, hz, px, pz)
    local lx, lz = hz, -hx
    return ((px - wp.x) * lx + (pz - wp.z) * lz) > 0 and "left" or "right"
end

--- heading at waypoint i: toward the next one, at turnStart / the end from the previous one
local function headingAt(wps, i)
    local a, b = wps[i], wps[i + 1]
    if b == nil or wps[i].turnStart or (math.abs(b.x - a.x) + math.abs(b.z - a.z)) < 1e-9 then
        a, b = wps[i - 1], wps[i]
    end
    local len = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    return (b.x - a.x) / len, (b.z - a.z) / len
end

local function rowsOf(course)
    local rows, order = {}, {}
    for _, wp in ipairs(course.waypoints) do
        if wp.section == "row" then
            if rows[wp.rowIndex] == nil then
                rows[wp.rowIndex] = {}
                table.insert(order, wp.rowIndex)
            end
            table.insert(rows[wp.rowIndex], wp)
        end
    end
    return rows, order
end

local function distanceToBoundary(poly, x, z)
    return CourseGeometry.nearestOnPolygon(poly, x, z).dist
end

TestCourseField = {}

-- input checks ------------------------------------------------------------------------------------

function TestCourseField:testRejectsInvalidInput()
    local bad = {
        { nVehicles = 5 }, { nVehicles = 0 }, { nVehicles = 1.5 }, { workingWidth = 0 }, { headerWidth = 5 },
        { nHeadlands = -1 }, { nHeadlands = 1.5 }, { turningRadius = -1 }, { boundary = { { x = 0, z = 0 }, { x = 1, z = 0 } } },
    }
    for _, o in ipairs(bad) do
        local courses, err = FieldCourse.generate(params(o))
        lu.assertNil(courses)
        lu.assertIsString(err)
    end
end

function TestCourseField:testSeveralHarvestersNeedHeadersNarrowerThanTwoRows()
    -- lands are kept apart by at least two rows: 2 x 6 m must leave room for a 11.5 m header + 1 m margin
    local courses, err = FieldCourse.generate(params({ nVehicles = 2, headerWidth = 11.5 }))
    lu.assertNil(courses)
    lu.assertStrContains(err, "headerWidth")
    -- (with a headland: without one the second of the pair waits at the field edge right beside the first one's row,
    -- too close to a header almost twice as wide as a row)
    -- (a header almost twice as wide as a row: not refused for its width; side by side at the corner they may not
    -- find a plan without conflicts)
    local _, err10 = FieldCourse.generate(params({ nVehicles = 2, headerWidth = 10.5, nHeadlands = 1 }))
    lu.assertFalse(err10 ~= nil and err10:find("headerWidth") ~= nil)
    lu.assertNotNil(FieldCourse.generate(params({ nVehicles = 1, headerWidth = 11.5 })))
end

function TestCourseField:testHeaderWidthDefaultsToWorkingWidth()
    local p = params()
    p.headerWidth = nil
    lu.assertNotNil(FieldCourse.generate(p))
end

-- course format -------------------------------------------------------------------------------------

function TestCourseField:testCourseFields()
    local c = generate()[1]
    lu.assertEquals(c.vehicleIndex, 1)
    lu.assertEquals(c.nVehicles, 1)
    lu.assertEquals(c.workingWidth, 6)
    lu.assertEquals(c.headerWidth, 7)
    lu.assertEquals(c.strategy, "lands")
    lu.assertEquals(c.startDelay, 0)
    lu.assertTrue(#c.waypoints > 0)
end

function TestCourseField:testWaypointsAtMost5mApartExceptAcrossTurns()
    for _, nh in ipairs({ 0, 2 }) do
        local wps = generate({ nHeadlands = nh })[1].waypoints
        for i = 1, #wps - 1 do
            if not wps[i].turnStart then
                local d = math.sqrt((wps[i + 1].x - wps[i].x) ^ 2 + (wps[i + 1].z - wps[i].z) ^ 2)
                lu.assertTrue(d <= 5 + 1e-6, "gap " .. d .. " at " .. i)
            else
                lu.assertTrue(wps[i + 1].turnEnd, "turnStart must be followed by turnEnd at " .. i)
            end
        end
    end
end

function TestCourseField:testFirstAndLastWaypointHaveNoTurnFlags()
    local wps = generate({ nHeadlands = 1 })[1].waypoints
    lu.assertNil(wps[1].turnEnd)
    lu.assertNil(wps[#wps].turnStart)
end

-- rows ------------------------------------------------------------------------------------------------

function TestCourseField:testRowsWithoutHeadlandAlongLongestEdge()
    local rows, order = rowsOf(generate()[1])
    lu.assertEquals(#order, 10)                     -- 60 m / 6 m
    local zs = {}
    for i, idx in ipairs(order) do
        lu.assertEquals(idx, i)                     -- worked in order 1, 2, 3, ...
        local r = rows[idx]
        for _, wp in ipairs(r) do
            lu.assertAlmostEquals(wp.z, r[1].z, 1e-6)
        end
        lu.assertAlmostEquals(math.abs(r[#r].x - r[1].x), 100, 1e-6)
        table.insert(zs, r[1].z)
    end
    table.sort(zs)
    for i, z in ipairs(zs) do
        lu.assertAlmostEquals(z, 3 + (i - 1) * 6, 1e-6)
    end
end

function TestCourseField:testRowsAlternateDirectionAndAreNeighbours()
    local rows, order = rowsOf(generate()[1])
    for i = 2, #order do
        local a, b = rows[order[i - 1]], rows[order[i]]
        local da = a[#a].x - a[1].x
        local db = b[#b].x - b[1].x
        lu.assertTrue(da * db < 0)
        lu.assertAlmostEquals(math.abs(b[1].z - a[1].z), 6, 1e-6)
        lu.assertTrue(a[#a].turnStart)
        lu.assertTrue(b[1].turnEnd)
    end
end

function TestCourseField:testRowAngleParameter()
    local rows, order = rowsOf(generate({ rowAngle = math.pi / 2 })[1])
    lu.assertEquals(#order, 17)                     -- ceil(100 / 6), the last one overlaps
    local r = rows[order[1]]
    lu.assertAlmostEquals(r[1].x, r[#r].x, 1e-6)
    lu.assertAlmostEquals(math.abs(r[#r].z - r[1].z), 60, 1e-6)
end

function TestCourseField:testRowsAreSpreadEvenlyWhenTheWidthIsNoMultipleOfTheWorkingWidth()
    -- 100 m across, 6 m working width: 17 rows, 100 / 17 m apart, each overlapping its neighbour a little
    local rows, order = rowsOf(generate({ rowAngle = math.pi / 2 })[1])
    local xs = {}
    for _, idx in ipairs(order) do
        table.insert(xs, rows[idx][1].x)
    end
    table.sort(xs)
    lu.assertAlmostEquals(xs[1], 100 / 17 / 2, 1e-6)
    for i = 2, #xs do
        lu.assertAlmostEquals(xs[i] - xs[i - 1], 100 / 17, 1e-6)
    end
end

function TestCourseField:testRowsAreClippedToTheInnermostHeadland()
    local rows, order = rowsOf(generate({ nHeadlands = 2 })[1])
    lu.assertEquals(#order, 6)                      -- (60 - 4 * 6) / 6
    for _, idx in ipairs(order) do
        local r = rows[idx]
        lu.assertAlmostEquals(math.min(r[1].x, r[#r].x), 12, 1e-6)
        lu.assertAlmostEquals(math.max(r[1].x, r[#r].x), 88, 1e-6)
        lu.assertTrue(r[1].z > 12 and r[1].z < 48)
    end
end

-- headland ---------------------------------------------------------------------------------------------

function TestCourseField:testHeadlandRoundsComeFirstFromOutsideIn()
    local c = generate({ nHeadlands = 2 })[1]
    local seenRow, lastHeadland = false, 0
    for _, wp in ipairs(c.waypoints) do
        if wp.section == "row" or wp.section == "park" or wp.section == "connect" then
            -- (connect: after its rounds on along its harvested round to its first row)
            seenRow = true
        elseif wp.section == "entry" then
            lu.assertEquals(lastHeadland, 0, "the way in from the field edge comes first")
        else
            lu.assertEquals(wp.section, "headland")
            lu.assertFalse(seenRow)
            lu.assertTrue(wp.headlandIndex >= lastHeadland)
            lastHeadland = wp.headlandIndex
        end
    end
    lu.assertEquals(lastHeadland, 2)
end

function TestCourseField:testHeadlandRoundsAreOnTheirOffset()
    local p = params({ nHeadlands = 2 })
    local wps = generate({ nHeadlands = 2 })[1].waypoints
    local onRing, total = 0, 0
    for _, wp in ipairs(wps) do
        if wp.section == "headland" then
            total = total + 1
            local d = distanceToBoundary(p.boundary, wp.x, wp.z)
            lu.assertTrue(d <= (wp.headlandIndex - 0.5) * 6 + 1e-6)
            lu.assertTrue(d >= (wp.headlandIndex - 1.5) * 6 - 1e-6)
            if math.abs(d - (wp.headlandIndex - 0.5) * 6) < 1e-6 then
                onRing = onRing + 1
            end
        end
    end
    lu.assertTrue(onRing / total > 0.9)
end

function TestCourseField:testHeadlandCornersAreTurnsAtOnePoint()
    local wps = generate({ nHeadlands = 2 })[1].waypoints
    local corners = 0
    for i = 1, #wps - 1 do
        local a, b = wps[i], wps[i + 1]
        if a.section == "headland" and b.section == "headland" and a.turnStart then
            lu.assertTrue(b.turnEnd)
            lu.assertAlmostEquals(a.x, b.x, 1e-9)
            lu.assertAlmostEquals(a.z, b.z, 1e-9)
            corners = corners + 1
        end
    end
    -- (the first corner is where it starts: it drives in in line with its first side)
    lu.assertEquals(corners, 7)
end

function TestCourseField:testNoCornerTurnsWhenTheVehicleCanTurnOnTheSpot()
    local wps = generate({ nHeadlands = 1, turningRadius = 0 })[1].waypoints
    for i = 1, #wps - 1 do
        if wps[i].section == "headland" and wps[i + 1].section == "headland" then
            lu.assertNil(wps[i].turnStart)
        end
    end
end

function TestCourseField:testHeadlandEndsWithATurnIntoTheFirstRow()
    local wps = generate({ nHeadlands = 1 })[1].waypoints
    for i = 1, #wps - 1 do
        if (wps[i].section == "headland" or wps[i].section == "connect") and wps[i + 1].section == "row" then
            lu.assertTrue(wps[i].turnStart)
            lu.assertTrue(wps[i + 1].turnEnd)
            return
        end
    end
    lu.fail("no headland to row transition")
end

-- harvestedSide -------------------------------------------------------------------------------------------

function TestCourseField:testOpeningRowHasNoHarvestedSide()
    local rows, order = rowsOf(generate()[1])
    for _, wp in ipairs(rows[order[1]]) do
        lu.assertNil(wp.harvestedSide)
    end
end

function TestCourseField:testRowsHaveTheirPreviousRowOnTheHarvestedSide()
    for _, angle in ipairs({ 0, math.pi / 2, 0.3 }) do
        local c = generate({ rowAngle = angle })[1]
        local rows, order = rowsOf(c)
        local checked = 0
        for i = 2, #order do
            local prevRow = rows[order[i - 1]]
            local p1, p2 = prevRow[1], prevRow[#prevRow]
            local len = math.sqrt((p2.x - p1.x) ^ 2 + (p2.z - p1.z) ^ 2)
            local wps = rows[order[i]]
            for k, wp in ipairs(wps) do
                -- only where the previous row runs beside this waypoint (angled rows end at different places)
                local t = ((wp.x - p1.x) * (p2.x - p1.x) + (wp.z - p1.z) * (p2.z - p1.z)) / len
                if t > 1 and t < len - 1 then
                    local ci
                    for j, w in ipairs(c.waypoints) do
                        if w == wp then
                            ci = j
                        end
                    end
                    local hx, hz = headingAt(c.waypoints, ci)
                    lu.assertEquals(wp.harvestedSide, sideOf(wp, hx, hz, p1.x, p1.z),
                            string.format("angle %.2f row %d wp %d", angle, order[i], k))
                    checked = checked + 1
                end
            end
        end
        lu.assertTrue(checked > 100)
    end
end

function TestCourseField:testFirstRowAfterHeadlandHasTheHeadlandOnTheHarvestedSide()
    local c = generate({ nHeadlands = 1 })[1]
    local rows, order = rowsOf(c)
    local second = rows[order[2]][1]
    for _, wp in ipairs(rows[order[1]]) do
        lu.assertNotNil(wp.harvestedSide)
    end
    -- harvested side points away from the second row
    local first = rows[order[1]]
    local hx, hz = first[2].x - first[1].x, first[2].z - first[1].z
    lu.assertNotEquals(first[1].harvestedSide, sideOf(first[1], hx, hz, second.x, second.z))
end

function TestCourseField:testOutermostHeadlandHasNoHarvestedSide()
    local wps = generate({ nHeadlands = 2 })[1].waypoints
    for _, wp in ipairs(wps) do
        if wp.section == "headland" and wp.headlandIndex == 1 then
            lu.assertNil(wp.harvestedSide)
        end
    end
end

function TestCourseField:testSecondHeadlandHasTheOuterRoundOnTheHarvestedSide()
    local p = params({ nHeadlands = 2 })
    local wps = generate({ nHeadlands = 2 })[1].waypoints
    local checked = 0
    for i, wp in ipairs(wps) do
        local d = distanceToBoundary(p.boundary, wp.x, wp.z)
        -- on the second round, away from its start (where the transition from round 1 cuts across)
        if wp.section == "headland" and wp.headlandIndex == 2 and math.abs(d - 9) < 1e-6 and i > 40
                and not wp.turnStart and not wp.turnEnd then
            local hx, hz = headingAt(wps, i)
            local n = CourseGeometry.nearestOnPolygon(p.boundary, wp.x, wp.z)
            lu.assertEquals(wp.harvestedSide, sideOf(wp, hx, hz, n.x, n.z), "wp " .. i)
            checked = checked + 1
        end
    end
    lu.assertTrue(checked > 20)
end

-- splitting the rows into lands, opened in pairs (FieldCourse.planLands) ------------------------------------------

local function shape(plan)
    local out = {}
    for i, l in ipairs(plan) do
        out[i] = { l.first, l.last, l.firstRow, l.step }
    end
    return out
end

function TestCourseField:testOneLandStartsAtTheEdge()
    lu.assertEquals(shape(FieldCourse.planLands({ 5 }, 1, 1)), { { 1, 1, 1, 1 } })
    lu.assertEquals(shape(FieldCourse.planLands({ 10, 10, 10 }, 1, 1)), { { 1, 3, 1, 1 } })
end

function TestCourseField:testTwoLandsAreOpenedTogetherAtTheirBorderAndWorkedApart()
    -- land 1 from the border down to the low edge, land 2 from the border up to the high edge
    local plan = FieldCourse.planLands({ 10, 10, 10, 10 }, 2, 2, 40)
    lu.assertEquals(shape(plan), { { 1, 2, 2, -1 }, { 3, 4, 3, 1 } })
    -- the second chopper of the pair enters its first row pairGap m after the first
    lu.assertEquals(plan[1].start, 0)
    lu.assertEquals(plan[2].start, 40)
end

function TestCourseField:testWithAnOddNumberTheLastLandStartsAtTheHighEdge()
    local plan = FieldCourse.planLands({ 10, 10, 10, 10, 10, 10, 10, 10, 10 }, 3, 2, 40)
    lu.assertEquals(plan[1].firstRow, plan[1].last)
    lu.assertEquals(plan[1].step, -1)
    lu.assertEquals(plan[2].firstRow, plan[2].first)
    lu.assertEquals(plan[2].step, 1)
    lu.assertEquals(plan[3].firstRow, 9)
    lu.assertEquals(plan[3].step, -1)
end

function TestCourseField:testNoLandStartsBeforeTheLandBeforeIt()
    -- the harvester on the next inner ring must not catch up with the second of a pair on the headland; the second
    -- of a pair starts at least pairGap after the first
    for n = 3, 4 do
        local plan = FieldCourse.planLands({ 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10 }, n, 2, 40)
        lu.assertEquals(plan[1].start, 0)
        for k = 2, n do
            lu.assertTrue(plan[k].start >= plan[k - 1].start, "land " .. k)
            if k % 2 == 0 then
                lu.assertTrue(plan[k].start >= plan[k - 1].start + 40, "land " .. k)
            end
        end
    end
end

function TestCourseField:testFourLandsAreTwoPairs()
    local plan = FieldCourse.planLands({ 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10 }, 4, 2, 40)
    local steps = {}
    for i, l in ipairs(plan) do
        steps[i] = l.step
        lu.assertEquals(l.firstRow, l.step == 1 and l.first or l.last)
    end
    lu.assertEquals(steps, { -1, 1, -1, 1 })
end

local function finishOf(costs, l)
    local sum = l.start
    for r = l.first, l.last do sum = sum + costs[r] end
    return sum
end

-- Every land starts as soon as its harvester is there (decided by the user: nobody waits for the others outside),
-- only the second of a pair at least pairGap after the first, and no land before the land before it. A harvester
-- that arrives later (e.g. it cut the cross lane) or has more to do at the end of its land (the rest of the headland
-- the cross lane left) gets fewer rows: the split still gives the earliest end of the whole field.
local function sizesOf(plan)
    local s = {}
    for k, l in ipairs(plan) do
        s[k] = l.last - l.first + 1
    end
    return s
end

function TestCourseField:testALandStartsWhenItsHarvesterArrives()
    local costs = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100 }
    local plan = FieldCourse.planLands(costs, 3, 2, 40, { arrival = { 0, 0, 300 } })
    lu.assertEquals(plan[1].start, 0)
    lu.assertEquals(plan[2].start, 40)
    lu.assertTrue(plan[3].start >= 300)
end

function TestCourseField:testAHarvesterThatArrivesLaterGetsFewerRows()
    local costs = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100 }
    local early = sizesOf(FieldCourse.planLands(costs, 3, 2, 40))
    local late = sizesOf(FieldCourse.planLands(costs, 3, 2, 40, { arrival = { 0, 0, 300 } }))
    lu.assertTrue(late[3] < early[3], string.format("%d rows instead of %d", late[3], early[3]))
end

function TestCourseField:testMoreToDoAtTheEndOfALandCountsForTheSplit()
    local costs = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100 }
    local early = sizesOf(FieldCourse.planLands(costs, 3, 2, 40))
    local plan = FieldCourse.planLands(costs, 3, 2, 40, { extra = { 300, 0, 0 } })
    lu.assertTrue(sizesOf(plan)[1] < early[1])
    lu.assertEquals(plan[1].finish, plan[1].start + plan[1].work + 300)
end

function TestCourseField:testTheSplitWithTheEarliestEndIsChosen()
    -- 12 rows of 100 m, 3 harvesters: 4/4/4. Lands 2 and 3 would enter their neighbouring last rows at the same
    -- moment, the same way: one of them starts pairGap later and follows the other (end after 480 m of work, not
    -- 500 m with 5/3/4)
    local costs = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100 }
    local plan = FieldCourse.planLands(costs, 3, 2, 40)
    lu.assertEquals({ plan[1].last - plan[1].first + 1, plan[2].last - plan[2].first + 1,
                      plan[3].last - plan[3].first + 1 }, { 4, 4, 4 })
    local latest = 0
    for _, l in ipairs(plan) do
        lu.assertEquals(l.finish, finishOf(costs, l))
        latest = math.max(latest, l.finish)
    end
    lu.assertEquals(latest, 480)
end

function TestCourseField:testWhereTwoLandsMeetTheLastRowsAreDrivenOneBehindTheOtherOrOneAfterTheOther()
    -- every split chosen: if the two last rows at the border are harvested at the same time, both go the same way
    -- (rows alternate, the first row of every land goes the same way) and one enters pairGap or more after the other
    local sets = {}
    for m = 8, 30 do
        local uniform, varied = {}, {}
        for i = 1, m do
            uniform[i] = 100
            varied[i] = 80 + (i * 37) % 50
        end
        table.insert(sets, uniform)
        table.insert(sets, varied)
    end
    for _, costs in ipairs(sets) do
        for n = 3, 4 do
            local plan = FieldCourse.planLands(costs, n, 2, 40)
            local a, b = plan[2], plan[3]
            lu.assertEquals(b.first, a.last + 1)
            local ea, eb = a.finish - costs[a.last], b.finish - costs[b.first]
            if a.finish > eb and b.finish > ea then
                lu.assertEquals((a.last - a.first) % 2, (b.last - b.first) % 2, "the same way")
                lu.assertTrue(math.abs(ea - eb) >= 40 - 1e-6, string.format("%d rows, %d lands: %.0f m apart",
                        #costs, n, math.abs(ea - eb)))
            end
        end
    end
end

function TestCourseField:testPlanLandsKeepsAMinimumNumberOfRows()
    local lands, reason = FieldCourse.planLands({ 10, 10, 10 }, 2, 2)
    lu.assertNil(lands)
    lu.assertEquals(reason, "rows")
end
-- shapes ---------------------------------------------------------------------------------------------------

function TestCourseField:testDenseBoundaryLikeTheGameDelivers()
    -- every metre a point on a 100 x 60 rectangle
    local poly = {}
    for x = 0, 99 do table.insert(poly, { x = x, z = 0 }) end
    for z = 0, 59 do table.insert(poly, { x = 100, z = z }) end
    for x = 100, 1, -1 do table.insert(poly, { x = x, z = 60 }) end
    for z = 60, 1, -1 do table.insert(poly, { x = 0, z = z }) end
    local _, order = rowsOf(generate({ boundary = poly, nHeadlands = 1 })[1])
    lu.assertEquals(#order, 8)
end

--- L whose upper arm (inside the headland: 76 m) is not a multiple of the working width (12 m)
local NARROW_ARM = { { x = 0, z = 0 }, { x = 200, z = 0 }, { x = 200, z = 100 }, { x = 100, z = 100 },
                     { x = 100, z = 300 }, { x = 0, z = 300 } }

function TestCourseField:testRowsReachIntoTheHeadlandSoNoStripIsLeftInANarrowArm()
    local p = params({ boundary = NARROW_ARM, workingWidth = 12, headerWidth = 13, nHeadlands = 1, rowAngle = math.pi / 2 })
    local courses = assert(FieldCourse.generate(p))
    local g = CourseCoverage.new(NARROW_ARM, 3)
    CourseCoverage.addCourse(g, courses[1])
    local s = CourseCoverage.stats(g)
    lu.assertTrue(s.largestGap <= 12 * 12, "largest gap " .. s.largestGap)
end

function TestCourseField:testWithoutHeadlandRowsStayInsideTheField()
    local p = params({ boundary = NARROW_ARM, workingWidth = 12, headerWidth = 13, nHeadlands = 0, rowAngle = math.pi / 2 })
    local courses = assert(FieldCourse.generate(p))
    -- apart from the way in from outside the field edge
    for _, wp in ipairs(courses[1].waypoints) do
        if wp.section ~= "entry" then
            lu.assertTrue(CourseGeometry.isInside(NARROW_ARM, wp.x, wp.z) or distanceToBoundary(NARROW_ARM, wp.x, wp.z) < 1e-6)
        end
    end
end

function TestCourseField:testRowsCuttingTheFieldTwiceAreNotSupportedYet()
    local u = { { x = 0, z = 0 }, { x = 300, z = 0 }, { x = 300, z = 200 }, { x = 200, z = 200 }, { x = 200, z = 60 },
                { x = 100, z = 60 }, { x = 100, z = 200 }, { x = 0, z = 200 } }
    local courses, err = FieldCourse.generate(params({ boundary = u, rowAngle = 0 }))
    lu.assertNil(courses)
    lu.assertStrContains(err, "more than once")
end

function TestCourseField:testTooManyHeadlandsForTheField()
    local courses, err = FieldCourse.generate(params({ nHeadlands = 6 }))
    lu.assertNil(courses)
    lu.assertStrContains(err, "too small")
end
