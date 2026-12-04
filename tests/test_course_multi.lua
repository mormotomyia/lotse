--[[
Several harvesters on one field (FieldCourse, strategy "lands"), checked with ConflictChecker and
CourseCoverage:
  * no head-on encounter on neighbouring tracks and never closer than headerWidth + margin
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
    lu.assertTrue(r.minDistance >= H + MARGIN,
            string.format("%s: min distance %.1f m (vehicles %s at t=%s)", what, r.minDistance,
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

function TestCourseMulti:testReversingOneLandIsANaiveSplitAndIsDetected()
    -- vehicle 2 works its land from the far side: both harvesters end up on the two rows at the land border
    local courses = generate("rectangle", 2, 0)
    local wps, reversed = courses[2].waypoints, {}
    for i = #wps, 1, -1 do
        local wp = {}
        for k, v in pairs(wps[i]) do
            wp[k] = v
        end
        wp.turnStart, wp.turnEnd = wps[i].turnEnd, wps[i].turnStart
        table.insert(reversed, wp)
    end
    courses[2].waypoints = reversed
    local r = ConflictChecker.check(courses, { headerWidth = H, margin = MARGIN })
    lu.assertFalse(r.ok)
    lu.assertTrue(r.minDistance < H + MARGIN)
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

function TestCourseMulti:testAllLandsAreWorkedInTheSameDirection()
    local courses = generate("rectangle", 3, 0)
    for _, c in ipairs(courses) do
        local last = 0
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "row" then
                lu.assertTrue(wp.rowIndex >= last)
                last = wp.rowIndex
            end
        end
    end
end

function TestCourseMulti:testFirstRowOfALaterLandIsAnOpeningCut()
    -- the land border is harvested by the neighbour only at the very end: nothing is harvested beside it yet
    local courses = generate("rectangle", 3, 1)
    for v = 2, 3 do
        local first
        for _, wp in ipairs(courses[v].waypoints) do
            if wp.section == "row" then
                first = first or wp.rowIndex
                if wp.rowIndex == first then
                    lu.assertNil(wp.harvestedSide, "vehicle " .. v)
                end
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

function TestCourseMulti:testEverybodyLeavesTheHeadlandAtTheSameMoment()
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
    for v = 2, 4 do
        lu.assertAlmostEquals(reach[v], reach[1], 1e-6)
    end
end

-- limits ----------------------------------------------------------------------------------------------------------

function TestCourseMulti:testFieldTooNarrowForTheNumberOfHarvesters()
    local courses, err = FieldCourse.generate({ boundary = rect(60, 300), workingWidth = W, headerWidth = H,
                                                nVehicles = 4, nHeadlands = 0, turningRadius = R, rowAngle = math.pi / 2 })
    lu.assertNil(courses)
    lu.assertStrContains(err, "too narrow")
end
