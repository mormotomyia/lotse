--[[
Several harvesters on one field (FieldCourse, strategy "lands"), checked with ConflictChecker and
CourseCoverage:
  * no head-on encounter on neighbouring tracks and always at least margin between them (headers; a parked
    harvester has its header folded)
  * the courses together cover the field, without big gaps and without harvesting large areas twice
]]
local lu = require("luaunit")
for _, f in ipairs({ "CourseGeometry", "HeadlandPlan", "CourseCoverage", "ConflictChecker", "FieldCourse" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/" .. f .. ".lua")
end

local W, H, R, MARGIN = 9, 10.5, 6, 1.0

local function rect(w, h)
    return { { x = 0, z = 0 }, { x = w, z = 0 }, { x = w, z = h }, { x = 0, z = h } }
end

local function rotate(poly, angle)
    local c, s = math.cos(angle), math.sin(angle)
    local out = {}
    for _, p in ipairs(poly) do
        table.insert(out, { x = 500 + p.x * c - p.z * s, z = -200 + p.x * s + p.z * c })
    end
    return out
end

local function circle(r, n)
    local out = {}
    for i = 1, n do
        local a = 2 * math.pi * (i - 1) / n
        table.insert(out, { x = r * math.cos(a), z = r * math.sin(a) })
    end
    return out
end

local FIELDS = {
    rectangle = rect(400, 250),
    -- L with the short arm up on the left, and mirrored with the short arm up on the right
    lLeft = { { x = 0, z = 0 }, { x = 300, z = 0 }, { x = 300, z = 120 }, { x = 120, z = 120 }, { x = 120, z = 300 }, { x = 0, z = 300 } },
    lRight = { { x = 0, z = 0 }, { x = 300, z = 0 }, { x = 300, z = 300 }, { x = 180, z = 300 }, { x = 180, z = 120 }, { x = 0, z = 120 } },
    rotated = rotate(rect(300, 150), math.rad(30)),
    convex = { { x = 0, z = 0 }, { x = 250, z = -20 }, { x = 320, z = 100 }, { x = 260, z = 230 }, { x = 60, z = 250 }, { x = -30, z = 120 } },
    -- dense outline like the game delivers, rows of very different length
    round = circle(150, 64),
}

local function generate(field, n, nHeadlands, extra)
    local p = { boundary = FIELDS[field], workingWidth = W, headerWidth = H, nVehicles = n, nHeadlands = nHeadlands,
                turningRadius = R }
    for k, v in pairs(extra or {}) do
        p[k] = v
    end
    local courses, err = FieldCourse.generate(p)
    lu.assertNil(err, field)
    lu.assertEquals(#courses, n)
    return courses
end

local function describe(field, n, nh)
    return string.format("%s, %d vehicles, %d headlands", field, n, nh)
end

local function assertNoConflict(courses, what)
    local r = ConflictChecker.check(courses, { headerWidth = H, margin = MARGIN })
    lu.assertEquals(#r.headOn, 0, what .. ": head-on encounter")
    lu.assertTrue(r.minClearance >= MARGIN,
            string.format("%s: min clearance %.1f m, distance %.1f m (vehicles %s at t=%s)", what, r.minClearance,
                    r.minDistance,
                    r.minPair and table.concat(r.minPair, "/") or "-", tostring(r.minTime)))
    lu.assertTrue(r.ok, what)
end

local function assertCovers(courses, field, what)
    local g = CourseCoverage.new(FIELDS[field], W / 4)
    for _, c in ipairs(courses) do
        CourseCoverage.addCourse(g, c)
    end
    local s = CourseCoverage.stats(g)
    lu.assertTrue(s.coveredFraction >= 0.98, string.format("%s: covered %.3f", what, s.coveredFraction))
    lu.assertTrue(s.largestGap <= W * W, string.format("%s: largest gap %.0f m2", what, s.largestGap))
    lu.assertTrue(s.doubleFraction <= 0.05, string.format("%s: double %.3f", what, s.doubleFraction))
end

TestCourseMulti = {}

-- the main requirement: no harvesters meeting head-on, headers never overlapping ------------------------------

function TestCourseMulti:testNoConflictOnRectangleAndLShapes()
    for _, field in ipairs({ "rectangle", "lLeft", "lRight" }) do
        for n = 1, 4 do
            for _, nh in ipairs({ 0, 1, 2 }) do
                assertNoConflict(generate(field, n, nh), describe(field, n, nh))
            end
        end
    end
end

function TestCourseMulti:testNoConflictOnRotatedAndConvexFields()
    for _, field in ipairs({ "rotated", "convex", "round" }) do
        for _, n in ipairs({ 2, 3 }) do
            assertNoConflict(generate(field, n, 1), describe(field, n, 1))
        end
    end
end

function TestCourseMulti:testNoConflictWithRowsAcrossTheLongEdge()
    for n = 2, 4 do
        assertNoConflict(generate("lLeft", n, 1, { rowAngle = math.pi / 2 }), describe("lLeft across", n, 1))
        assertNoConflict(generate("rectangle", n, 1, { rowAngle = 0.4 }), describe("rectangle angled", n, 1))
    end
end

function TestCourseMulti:testAPairOpenedSideBySideIsRefused()
    -- without the stagger the two headers of a pair would touch on neighbouring rows: no plan is conflict-free
    local courses, err = FieldCourse.generate({ boundary = FIELDS.rectangle, workingWidth = W, headerWidth = H,
                                                nVehicles = 2, nHeadlands = 1, turningRadius = R,
                                                options = { pairGap = 0 } })
    lu.assertNil(courses)
    lu.assertStrContains(err, "conflicts")
end
-- coverage --------------------------------------------------------------------------------------------------------

function TestCourseMulti:testCoursesCoverTheField()
    for _, field in ipairs({ "rectangle", "lLeft", "lRight" }) do
        for n = 1, 4 do
            for _, nh in ipairs({ 0, 1, 2 }) do
                assertCovers(generate(field, n, nh), field, describe(field, n, nh))
            end
        end
    end
    for _, field in ipairs({ "rotated", "convex", "round" }) do
        assertCovers(generate(field, 2, 1), field, describe(field, 2, 1))
    end
end

-- lands -------------------------------------------------------------------------------------------------------------

function TestCourseMulti:testEveryRowBelongsToExactlyOneHarvesterInAdjacentBlocks()
    for n = 1, 4 do
        local courses = generate("lLeft", n, 1)
        local owner, all = {}, {}
        for v, c in ipairs(courses) do
            local minRow, maxRow, rows = math.huge, -math.huge, {}
            for _, wp in ipairs(c.waypoints) do
                if wp.section == "row" then
                    lu.assertTrue(owner[wp.rowIndex] == nil or owner[wp.rowIndex] == v)
                    owner[wp.rowIndex] = v
                    rows[wp.rowIndex] = true
                    minRow, maxRow = math.min(minRow, wp.rowIndex), math.max(maxRow, wp.rowIndex)
                end
            end
            for i = minRow, maxRow do
                lu.assertTrue(rows[i], "land of vehicle " .. v .. " has a hole at row " .. i)
                table.insert(all, i)
            end
        end
        table.sort(all)
        for i, r in ipairs(all) do
            lu.assertEquals(r, i)
        end
    end
end

--- the row indices a vehicle harvests, in order
local function rowOrder(course)
    local out = {}
    for _, wp in ipairs(course.waypoints) do
        if wp.section == "row" and wp.rowIndex ~= out[#out] then
            table.insert(out, wp.rowIndex)
        end
    end
    return out
end

function TestCourseMulti:testLandsAreWorkedAwayFromTheirPairBorder()
    -- lands 1+2 and 3+4 are pairs: the first of a pair works down from the border, the second up
    local courses = generate("rectangle", 4, 1)
    for v, c in ipairs(courses) do
        local rows = rowOrder(c)
        local step = v % 2 == 1 and -1 or 1
        for i = 2, #rows do
            lu.assertEquals(rows[i] - rows[i - 1], step, "vehicle " .. v)
        end
    end
    lu.assertEquals(rowOrder(courses[2])[1], rowOrder(courses[1])[1] + 1)
    lu.assertEquals(rowOrder(courses[4])[1], rowOrder(courses[3])[1] + 1)
end

function TestCourseMulti:testWithThreeTheLastLandStartsAtTheEdge()
    local courses = generate("rectangle", 3, 1)
    local last = rowOrder(courses[3])
    local maxRow = 0
    for _, c in ipairs(courses) do
        for _, r in ipairs(rowOrder(c)) do maxRow = math.max(maxRow, r) end
    end
    lu.assertEquals(last[1], maxRow)
    lu.assertEquals(last[2], maxRow - 1)
end
function TestCourseMulti:testThePairOpensWithADoubleCut()
    -- the first of the pair cuts through standing crop (nothing harvested beside it); the second, in the row
    -- beside it, has the first one's row on its harvested side
    local courses = generate("rectangle", 2, 1)
    local first1, first2 = rowOrder(courses[1])[1], rowOrder(courses[2])[1]
    lu.assertEquals(first2, first1 + 1)
    local function sides(course, row)
        local count, n = {}, 0
        for _, wp in ipairs(course.waypoints) do
            if wp.section == "row" and wp.rowIndex == row then
                count[wp.harvestedSide or "none"] = (count[wp.harvestedSide or "none"] or 0) + 1
                n = n + 1
            end
        end
        return count, n
    end
    local c1, n1 = sides(courses[1], first1)
    lu.assertTrue((c1.none or 0) >= n1 - 2, "first of the pair")
    local c2, n2 = sides(courses[2], first2)
    lu.assertTrue((c2.none or 0) <= 2, "second of the pair")
end
function TestCourseMulti:testWhenDoneEveryHarvesterDrivesStraightOnToTheFieldEdgeAndParks()
    -- 600 x 200 m, 3 harvesters: off the end of its last row straight on to parkInset m inside the field edge,
    -- with the harvested side of its last row (where its unloader stays)
    local courses = assert(FieldCourse.generate({ boundary = rect(600, 200), workingWidth = 7.5, headerWidth = 7.5,
                                                  nVehicles = 3, nHeadlands = 3, turningRadius = 3.5 }))
    for v, c in ipairs(courses) do
        local wps = c.waypoints
        local i = #wps
        while wps[i].section == "park" do
            i = i - 1
        end
        local lastRow, park = wps[i], wps[#wps]
        lu.assertEquals(lastRow.section, "row", "vehicle " .. v)
        lu.assertTrue(#wps - i >= 2, "vehicle " .. v .. " drives to the edge")
        -- in line with the last row
        local ax, az = wps[i - 1].x, wps[i - 1].z
        local dx, dz = lastRow.x - ax, lastRow.z - az
        local len = math.sqrt(dx * dx + dz * dz)
        local across = ((park.x - ax) * dz - (park.z - az) * dx) / len
        lu.assertAlmostEquals(across, 0, 1e-6)
        lu.assertTrue(((park.x - lastRow.x) * dx + (park.z - lastRow.z) * dz) > 0)
        -- parkInset m inside the edge
        local inside = math.min(park.x, 600 - park.x, park.z, 200 - park.z)
        lu.assertAlmostEquals(inside, FieldCourse.DEFAULTS.parkInset, 1e-6)
        for j = i + 1, #wps do
            lu.assertEquals(wps[j].harvestedSide, lastRow.harvestedSide)
        end
    end
end
function TestCourseMulti:testTheHarvestedSideAtTheEndsOfARowIsThatOfTheRow()
    -- on a rectangle every row has the same harvested side from end to end: the headland beyond the row ends
    -- does not count
    local courses = assert(FieldCourse.generate({ boundary = rect(600, 200), workingWidth = 7.5, headerWidth = 7.5,
                                                  nVehicles = 3, nHeadlands = 3, turningRadius = 3.5 }))
    for v, c in ipairs(courses) do
        local byRow = {}
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "row" then
                byRow[wp.rowIndex] = byRow[wp.rowIndex] or {}
                table.insert(byRow[wp.rowIndex], wp)
            end
        end
        for row, wps in pairs(byRow) do
            local mid = wps[math.floor(#wps / 2)].harvestedSide
            for _, k in ipairs({ 1, #wps }) do
                lu.assertEquals(wps[k].harvestedSide, mid, string.format("vehicle %d row %d waypoint %d", v, row, k))
            end
        end
    end
end

function TestCourseMulti:testLastRowAtTheLandBorderHasBothSidesHarvested()
    -- land 2 cut its first row at the start, so beside land 1's last row both sides are free:
    -- harvestedSide is then the preferred side (default left, the combine's pipe side)
    for _, side in ipairs({ "left", "right" }) do
        local courses = generate("rectangle", 2, 1, { options = { preferredSide = side } })
        local wps, lastRow = courses[1].waypoints, nil
        for _, wp in ipairs(wps) do
            if wp.section == "row" then
                lastRow = wp.rowIndex
            end
        end
        local checked = 0
        for i, wp in ipairs(wps) do
            if wp.rowIndex == lastRow and i > 1 and i < #wps then
                lu.assertEquals(wp.harvestedSide, side)
                checked = checked + 1
            end
        end
        lu.assertTrue(checked > 10)
    end
end

function TestCourseMulti:testOptionsOverrideDefaults()
    local wps = generate("rectangle", 1, 1, { options = { waypointDistance = 2 } })[1].waypoints
    for i = 1, #wps - 1 do
        if not wps[i].turnStart then
            lu.assertTrue(math.sqrt((wps[i + 1].x - wps[i].x) ^ 2 + (wps[i + 1].z - wps[i].z) ^ 2) <= 2 + 1e-6)
        end
    end
end

function TestCourseMulti:testCourseHeader()
    local courses = generate("rectangle", 3, 1)
    for v, c in ipairs(courses) do
        lu.assertEquals(c.vehicleIndex, v)
        lu.assertEquals(c.nVehicles, 3)
        lu.assertEquals(c.strategy, "lands")
        lu.assertTrue(c.startDelay >= 0)
    end
end

-- headland --------------------------------------------------------------------------------------------------------

function TestCourseMulti:testHeadlandsRoundedUpAndDealtRoundRobin()
    local courses = generate("rectangle", 3, 1)        -- 1 headland, 3 vehicles: 3 headlands, one each
    for v, c in ipairs(courses) do
        local seen, count = {}, 0
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "headland" and not seen[wp.headlandIndex] then
                seen[wp.headlandIndex] = true
                count = count + 1
            end
        end
        lu.assertEquals(count, 1)
        lu.assertTrue(seen[v])
    end
end

function TestCourseMulti:testAllHarvestersDriveTheHeadlandInTheSameDirection()
    local courses = generate("lLeft", 4, 4)
    local sign
    for _, c in ipairs(courses) do
        local ring = {}
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "headland" then
                table.insert(ring, wp)
            end
        end
        local s = CourseGeometry.signedArea(ring) > 0
        if sign == nil then
            sign = s
        end
        lu.assertEquals(s, sign)
    end
end

function TestCourseMulti:testHeadlandEndsStraightBehindTheFirstRow()
    -- so all harvesters leave the headland on the side where their rows start, in formation
    for _, field in ipairs({ "rectangle", "lLeft", "lRight" }) do
        for _, c in ipairs(generate(field, 4, 2)) do
            local wps = c.waypoints
            for i = 2, #wps - 1 do
                if wps[i - 1].section == "headland" and wps[i].section == "row" then
                    local a, b, h = wps[i], wps[i + 1], wps[i - 1]
                    local rx, rz = b.x - a.x, b.z - a.z
                    local len = math.sqrt(rx * rx + rz * rz)
                    rx, rz = rx / len, rz / len
                    local dx, dz = a.x - h.x, a.z - h.z
                    lu.assertAlmostEquals(rx * dz - rz * dx, 0, 1e-6, field .. " vehicle " .. c.vehicleIndex)
                    lu.assertTrue(rx * dx + rz * dz > 0)
                end
            end
        end
    end
end

function TestCourseMulti:testTheSecondOfAPairEntersItsFirstRowPairGapLater()
    local courses = generate("rectangle", 4, 2)
    local reach = {}
    for v, c in ipairs(courses) do
        local t = c.startDelay
        for i, wp in ipairs(c.waypoints) do
            if i > 1 then
                local p = c.waypoints[i - 1]
                t = t + math.sqrt((wp.x - p.x) ^ 2 + (wp.z - p.z) ^ 2)
            end
            if wp.section == "row" then
                reach[v] = t
                break
            end
        end
    end
    -- and nobody enters its land before the one on the next outer ring (it would be level with it on the headland)
    local gap = FieldCourse.DEFAULTS.pairGap
    lu.assertAlmostEquals(reach[2], reach[1] + gap, 1e-6)
    lu.assertAlmostEquals(reach[4], reach[3] + gap, 1e-6)
    lu.assertTrue(reach[3] >= reach[2] - 1e-6)
end
-- limits ----------------------------------------------------------------------------------------------------------

function TestCourseMulti:testFieldTooNarrowForTheNumberOfHarvesters()
    local courses, err = FieldCourse.generate({ boundary = rect(60, 300), workingWidth = W, headerWidth = H,
                                                nVehicles = 4, nHeadlands = 0, turningRadius = R, rowAngle = math.pi / 2 })
    lu.assertNil(courses)
    lu.assertStrContains(err, "too narrow")
end
