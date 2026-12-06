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

function TestCourseMulti:testLastRowsSideBySideAreRefused()
    -- without the stagger the two headers on the last rows where two lands meet would touch: the generator never
    -- returns such a plan (one after the other it may still find one)
    local courses, err = FieldCourse.generate({ boundary = FIELDS.rectangle, workingWidth = W, headerWidth = H,
                                                nVehicles = 2, nHeadlands = 1, turningRadius = R,
                                                options = { pairGap = 0, ringGap = 0 } })
    if courses then
        lu.assertTrue(ConflictChecker.check(courses, { headerWidth = H, margin = MARGIN }).ok)
    else
        lu.assertStrContains(err, "conflicts")
    end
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

function TestCourseMulti:testOuterLandsStartAtTheHeadlandAndAreWorkedTowardTheMiddle()
    -- land 1 from the first row up, the last land from the last row down; lands in between open in their own middle
    for n = 2, 4 do
        local courses = generate("rectangle", n, 1)
        local maxRow = 0
        for _, c in ipairs(courses) do
            for _, r in ipairs(rowOrder(c)) do maxRow = math.max(maxRow, r) end
        end
        local first, last = rowOrder(courses[1]), rowOrder(courses[n])
        lu.assertEquals(first[1], 1)
        lu.assertEquals(last[1], maxRow)
        for i = 2, #first do
            lu.assertEquals(first[i] - first[i - 1], 1, n .. " vehicles, vehicle 1")
        end
        for i = 2, #last do
            lu.assertEquals(last[i] - last[i - 1], -1, n .. " vehicles, vehicle " .. n)
        end
        for v = 2, n - 1 do
            local rows, own = rowOrder(courses[v]), {}
            for _, r in ipairs(rows) do own[r] = true end
            lu.assertTrue(own[rows[1] - 1] and own[rows[1] + 1], n .. " vehicles, vehicle " .. v .. " opens in its middle")
        end
    end
end

--- per row of the course: how many of its waypoints have no harvested side
local function withoutHarvestedSide(course)
    local count = {}
    for _, wp in ipairs(course.waypoints) do
        if wp.section == "row" then
            count[wp.rowIndex] = (count[wp.rowIndex] or 0) + (wp.harvestedSide and 0 or 1)
        end
    end
    return count
end

function TestCourseMulti:testEveryRowHasAHarvestedSideExceptTheOpeningCutOfAMiddleLand()
    -- planned timing (harvestedSide): the headland or the row before beside every row; without the cross lane (it
    -- leaves the rest of the innermost round beside the last land's first row for the very end)
    for _, case in ipairs({ { 300, 150, 2 }, { 600, 200, 2 }, { 900, 300, 2 }, { 600, 200, 3 }, { 900, 300, 4 } }) do
        local fw, fh, n = case[1], case[2], case[3]
        local courses = assert(FieldCourse.generate({ boundary = rect(fw, fh), workingWidth = 7.5, headerWidth = 7.5,
                                                      nVehicles = n, nHeadlands = 3, turningRadius = 3.5,
                                                      options = { crossLane = false } }))
        for v, c in ipairs(courses) do
            local opening = v > 1 and v < n and rowOrder(c)[1]
            for row, k in pairs(withoutHarvestedSide(c)) do
                if row ~= opening then
                    lu.assertTrue(k <= 1, string.format("%dx%d, %d vehicles: vehicle %d row %d, %d waypoints", fw, fh,
                            n, v, row, k))
                end
            end
        end
    end
end
function TestCourseMulti:testAMiddleLandGoesRoundItsOpeningCutTowardThePreferredSide()
    -- bed-wise the unloader always rides on the side toward the opening cut; the bed turns toward preferredSide (the
    -- pipe side), so that is where the unloader rides (measured in FieldSim: turning the other way round, the unloader
    -- of 600 x 200 m with 3 choppers got stuck in its first turn)
    for _, side in ipairs({ "left", "right" }) do
        for _, case in ipairs({ { 600, 200, 3 }, { 600, 300, 4 }, { 400, 250, 3 } }) do
            local courses = assert(FieldCourse.generate({ boundary = rect(case[1], case[2]), workingWidth = 7.5,
                                                          headerWidth = 7.5, nVehicles = case[3], nHeadlands = 3,
                                                          turningRadius = 3.5, options = { preferredSide = side } }))
            for v = 2, case[3] - 1 do
                local first, second
                for _, wp in ipairs(courses[v].waypoints) do
                    if wp.section == "row" then
                        if first == nil then
                            first = { wp }
                        elseif wp.rowIndex == first[1].rowIndex then
                            first[2] = wp
                        elseif second == nil then
                            second = wp
                        end
                    end
                end
                local a, b = first[1], first[2]
                local lx, lz = CourseGeometry.leftOf(b.x - a.x, b.z - a.z)
                local onLeft = (second.x - a.x) * lx + (second.z - a.z) * lz > 0
                lu.assertEquals(onLeft and "left" or "right", side,
                        string.format("%dx%d, %d vehicles, vehicle %d", case[1], case[2], case[3], v))
            end
        end
    end
end

function TestCourseMulti:testNoTurnFromARowAcrossTheField()
    -- a turn out of a row stays at that end of the row (also to the rest of the innermost round the cross lane left:
    -- that is reached along the round); rows run along x here
    for _, case in ipairs({ { 600, 200, 3 }, { 900, 300, 4 }, { 600, 300, 4 } }) do
        local courses = assert(FieldCourse.generate({ boundary = rect(case[1], case[2]), workingWidth = 7.5,
                                                      headerWidth = 7.5, nVehicles = case[3], nHeadlands = 3,
                                                      turningRadius = 3.5 }))
        for v, c in ipairs(courses) do
            local wps = c.waypoints
            for i = 1, #wps - 1 do
                if wps[i].turnStart and wps[i].section == "row" then
                    lu.assertTrue(math.abs(wps[i + 1].x - wps[i].x) <= 30, string.format("%dx%d, %d vehicles: vehicle %d at %d",
                            case[1], case[2], case[3], v, i))
                end
            end
        end
    end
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
        -- (the land beside the rest of the innermost round the cross lane left cuts that rest as its last pass)
        lu.assertTrue(lastRow.section == "row" or lastRow.section == "headland", "vehicle " .. v)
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
-- Nobody starts in the middle of the field: every harvester starts beside it, in the strip between field and road,
-- and drives in from there (section "entry") to its first headland round, or with no headland to its first row.
-- Who has to wait for the others (startDelay) waits there, outside the field.
function TestCourseMulti:testEveryHarvesterStartsBesideTheFieldAndDrivesIn()
    for _, case in ipairs({ { 1, 1 }, { 2, 2 }, { 3, 3 }, { 4, 4 }, { 3, 0 } }) do
        local n, nh = case[1], case[2]
        local courses = assert(FieldCourse.generate({ boundary = rect(600, 200), workingWidth = 7.5, headerWidth = 7.5,
                                                      nVehicles = n, nHeadlands = nh, turningRadius = 3.5 }))
        for v, c in ipairs(courses) do
            local what = string.format("%d vehicles, %d headlands, vehicle %d", n, nh, v)
            local s = c.waypoints[1]
            local out = math.max(-s.x, s.x - 600, -s.z, s.z - 200)
            lu.assertAlmostEquals(out, FieldCourse.DEFAULTS.startOutside, 1e-6, what)
            local i = 1
            local entry = i
            while c.waypoints[i].section == "entry" do
                i = i + 1
            end
            lu.assertTrue(i >= entry + 1, what .. ": drives in")
            lu.assertEquals(c.waypoints[i].section, nh > 0 and "headland" or "row", what)
        end
    end
end

-- The cross lane (decided by the user): with more than 2 harvesters the innermost one drives its headland round so
-- that it ends in the middle of one long side, turns off there into the field and cuts a lane across the rows (one
-- working width, section "lane") to its round on the other side; from there along its harvested round to the start
-- of its land (section "connect"). Nobody waits for it outside the field longer than for its rounds. The rows of
-- the others run straight through the lane. Without a headland there is no round to turn off from: no lane.
local function sectionsOf(c)
    local seq = {}
    for _, wp in ipairs(c.waypoints) do
        if seq[#seq] ~= wp.section then
            table.insert(seq, wp.section)
        end
    end
    return seq
end

function TestCourseMulti:testWithMoreThanTwoHarvestersTheInnermostTurnsOffItsRoundIntoACrossLane()
    for _, case in ipairs({ { 600, 200, 3, 3 }, { 600, 300, 4, 4 }, { 900, 300, 4, 4 }, { 600, 300, 3, 6 } }) do
        local fw, fh, n, nh = case[1], case[2], case[3], case[4]
        local what = string.format("%dx%d, %d vehicles, %d headlands", fw, fh, n, nh)
        local courses = assert(FieldCourse.generate({ boundary = rect(fw, fh), workingWidth = 7.5, headerWidth = 7.5,
                                                      nVehicles = n, nHeadlands = nh, turningRadius = 3.5 }))
        for v = 1, n - 1 do
            for _, wp in ipairs(courses[v].waypoints) do
                lu.assertNotEquals(wp.section, "lane", what)
            end
        end
        local seq = sectionsOf(courses[n])
        -- (more rounds than vehicles: its rounds are one headland section)
        lu.assertEquals({ seq[1], seq[2], seq[3] }, { "entry", "headland", "lane" }, what)
        lu.assertTrue(seq[4] == "connect" or seq[4] == "row", what)
        -- across the rows (along z here) in the middle, from its innermost round on one side to the other
        local ring = (nh - 0.5) * 7.5
        local first, last
        for _, wp in ipairs(courses[n].waypoints) do
            if wp.section == "lane" then
                lu.assertAlmostEquals(wp.x, fw / 2, 1e-6, what)
                first, last = first or wp, wp
            end
        end
        lu.assertAlmostEquals(math.min(first.z, last.z), ring, 0.5, what)
        lu.assertAlmostEquals(math.max(first.z, last.z), fh - ring, 0.5, what)
        -- its round ends where the lane starts
        local i = 1
        while courses[n].waypoints[i + 1].section ~= "lane" do
            i = i + 1
        end
        local e = courses[n].waypoints[i]
        lu.assertEquals(e.section, "headland", what)
        lu.assertTrue(math.abs(e.x - first.x) < 1 and math.abs(e.z - first.z) < 1, what .. ": the lane starts at the end of its round")
    end
end

function TestCourseMulti:testWithoutAHeadlandThereIsNoCrossLane()
    local courses = assert(FieldCourse.generate({ boundary = rect(600, 200), workingWidth = 7.5, headerWidth = 7.5,
                                                  nVehicles = 3, nHeadlands = 0, turningRadius = 3.5 }))
    for _, c in ipairs(courses) do
        for _, wp in ipairs(c.waypoints) do
            lu.assertNotEquals(wp.section, "lane")
        end
    end
end

function TestCourseMulti:testNobodyWaitsOutsideLongerBecauseOfTheCrossLane()
    -- measured with the lane cut first and the way round outside: the others waited up to 572 m (3 minutes). One
    -- after the other from the same corner the inner ones wait anyway (their rounds are shorter): the cross lane
    -- adds nothing to that (at most pairGap where the split changes)
    local function delays(lane)
        local courses = assert(FieldCourse.generate({ boundary = rect(600, 300), workingWidth = 7.5, headerWidth = 7.5,
                                                      nVehicles = 4, nHeadlands = 4, turningRadius = 3.5,
                                                      options = { crossLane = lane } }))
        local d = {}
        for v, c in ipairs(courses) do
            d[v] = c.startDelay
        end
        return d
    end
    local with, without = delays(true), delays(false)
    for v = 1, 4 do
        lu.assertTrue(with[v] <= without[v] + FieldCourse.DEFAULTS.pairGap + 1e-6,
                string.format("vehicle %d waits %.0f m, without the lane %.0f m", v, with[v], without[v]))
    end
end

function TestCourseMulti:testTwoHarvestersCutNoCrossLane()
    local courses = assert(FieldCourse.generate({ boundary = rect(600, 200), workingWidth = 7.5, headerWidth = 7.5,
                                                  nVehicles = 2, nHeadlands = 2, turningRadius = 3.5 }))
    for _, c in ipairs(courses) do
        for _, wp in ipairs(c.waypoints) do
            lu.assertNotEquals(wp.section, "lane")
        end
    end
end

-- an unloader is full after about 400 m (2 minutes at 12 km/h): the lane is there before anybody has harvested
-- that much of its land
function TestCourseMulti:testTheCrossLaneIsCutBeforeAnUnloaderInALandIsFull()
    local courses = assert(FieldCourse.generate({ boundary = rect(600, 300), workingWidth = 7.5, headerWidth = 7.5,
                                                  nVehicles = 4, nHeadlands = 4, turningRadius = 3.5 }))
    local function timeTo(c, pred)
        local t = c.startDelay
        for i, wp in ipairs(c.waypoints) do
            if i > 1 then
                t = t + math.sqrt((wp.x - c.waypoints[i - 1].x) ^ 2 + (wp.z - c.waypoints[i - 1].z) ^ 2)
            end
            if pred(i, wp) then
                return t
            end
        end
    end
    local lane = courses[4]
    local laneDone = timeTo(lane, function(i, wp) return wp.section == "lane" and lane.waypoints[i + 1].section ~= "lane" end)
    for v, c in ipairs(courses) do
        local land = timeTo(c, function(_, wp) return wp.section == "row" end)
        lu.assertTrue(laneDone < land + 400, string.format("lane done at %.0f m, vehicle %d on its land at %.0f m", laneDone, v, land))
    end
end

-- Decided by the user: everybody starts at the same corner, side by side, each in line with its own headland round
-- (outside the field), and drives straight in, one after the other, the outer one first; after its round it drives
-- on along its harvested round to behind its first row (section "connect")
function TestCourseMulti:testAllStartAtTheSameCornerSideBySideAndDriveStraightIn()
    for _, case in ipairs({ { 600, 300, 4, 4 }, { 600, 200, 3, 3 } }) do
        local fw, fh, n, nh = case[1], case[2], case[3], case[4]
        local what = string.format("%dx%d, %d vehicles", fw, fh, n)
        local courses = assert(FieldCourse.generate({ boundary = rect(fw, fh), workingWidth = 7.5, headerWidth = 7.5,
                                                      nVehicles = n, nHeadlands = nh, turningRadius = 3.5 }))
        local corner
        for v, c in ipairs(courses) do
            local s = c.waypoints[1]
            -- in line with its round: the first ring of v lies (v - 0.5) working widths inside the edge
            local ring = (v - 0.5) * 7.5
            local onLeft, onRight = math.abs(s.x - ring) < 1e-6, math.abs(s.x - (fw - ring)) < 1e-6
            local onBottom, onTop = math.abs(s.z - ring) < 1e-6, math.abs(s.z - (fh - ring)) < 1e-6
            lu.assertTrue(onLeft or onRight or onBottom or onTop, what .. string.format(": vehicle %d at (%.1f, %.1f)", v, s.x, s.z))
            -- all at the same corner
            local cx, cz = s.x < fw / 2 and 0 or fw, s.z < fh / 2 and 0 or fh
            corner = corner or { cx, cz }
            lu.assertEquals({ cx, cz }, corner, what .. ": vehicle " .. v)
            -- straight in: every entry waypoint on one line with the first headland waypoint
            local i = 1
            while c.waypoints[i].section == "entry" do
                i = i + 1
            end
            local h = c.waypoints[i]
            for k = 1, i do
                local p = c.waypoints[k]
                local cross = (p.x - s.x) * (h.z - s.z) - (p.z - s.z) * (h.x - s.x)
                lu.assertAlmostEquals(cross, 0, 1e-6, what .. ": vehicle " .. v .. " entry straight")
            end
        end
    end
end

function TestCourseMulti:testTheHarvestedSideAtTheEndsOfARowIsThatOfTheRow()
    -- on a rectangle every row has the same harvested side from end to end: the headland beyond the row ends
    -- does not count (without the cross lane: the rest of the innermost round it leaves is beside a row on one half)
    local courses = assert(FieldCourse.generate({ boundary = rect(600, 200), workingWidth = 7.5, headerWidth = 7.5,
                                                  nVehicles = 3, nHeadlands = 3, turningRadius = 3.5,
                                                  options = { crossLane = false } }))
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

function TestCourseMulti:testWhereTwoLandsMeetTheLaterLastRowHasBothSidesHarvested()
    -- the two last rows at the border of 2 lands: the one entered later has the other one's row (cut ahead of it or
    -- before it) and its own row before beside it: harvestedSide is then the preferred side (default left, the
    -- combine's pipe side)
    for _, side in ipairs({ "left", "right" }) do
        local courses = generate("rectangle", 2, 1, { options = { preferredSide = side } })
        local later, enter
        for v, c in ipairs(courses) do
            local rows = rowOrder(c)
            local t = c.startDelay
            for i, wp in ipairs(c.waypoints) do
                if i > 1 then
                    t = t + math.sqrt((wp.x - c.waypoints[i - 1].x) ^ 2 + (wp.z - c.waypoints[i - 1].z) ^ 2)
                end
                if wp.section == "row" and wp.rowIndex == rows[#rows] then
                    if enter == nil or t > enter then
                        later, enter = v, t
                    end
                    break
                end
            end
        end
        local wps = courses[later].waypoints
        local rows = rowOrder(courses[later])
        local checked = 0
        for i, wp in ipairs(wps) do
            if wp.section == "row" and wp.rowIndex == rows[#rows] and not wp.turnEnd and not wp.turnStart then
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

function TestCourseMulti:testNobodyEntersItsLandBeforeTheOneOnTheNextOuterRing()
    -- it would be level with it on the headland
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
        lu.assertTrue(reach[v] >= reach[v - 1] - 1e-6, "vehicle " .. v)
    end
end
-- limits ----------------------------------------------------------------------------------------------------------

function TestCourseMulti:testFieldTooNarrowForTheNumberOfHarvesters()
    local courses, err = FieldCourse.generate({ boundary = rect(60, 300), workingWidth = W, headerWidth = H,
                                                nVehicles = 4, nHeadlands = 0, turningRadius = R, rowAngle = math.pi / 2 })
    lu.assertNil(courses)
    lu.assertStrContains(err, "too narrow")
end
