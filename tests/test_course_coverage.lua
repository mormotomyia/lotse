--[[
CourseCoverage (scripts/course/CourseCoverage.lua): a grid over the field that records, per cell, when it is
harvested first (time in metres driven, like ConflictChecker) and by how many different passes.

Swath rules:
  * a working segment connects two waypoints with section "headland" or "row"; its swath is workingWidth wide
  * nothing is harvested between a turnStart and the next turnEnd, nor on "connect" sections
  * at a headland corner or headland end (turnStart / turnEnd) the swath reaches workingWidth / 2 further,
    like the header driving into the corner
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/CourseGeometry.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/CourseCoverage.lua")

local C = CourseCoverage

local function rect(w, h)
    return { { x = 0, z = 0 }, { x = w, z = 0 }, { x = w, z = h }, { x = 0, z = h } }
end

local function wp(x, z, extra)
    local p = { x = x, z = z, section = "row", rowIndex = 1 }
    for k, v in pairs(extra or {}) do
        p[k] = v
    end
    return p
end

local function rowCourse(xs, length, delay)
    -- up/down rows at the given x, each from z = 0 to length (alternating)
    local wps = {}
    for i, x in ipairs(xs) do
        local z0, z1 = 0, length
        if i % 2 == 0 then
            z0, z1 = length, 0
        end
        table.insert(wps, wp(x, z0, { rowIndex = i, turnEnd = i > 1 or nil }))
        table.insert(wps, wp(x, z1, { rowIndex = i, turnStart = i < #xs or nil }))
    end
    return { workingWidth = 9, startDelay = delay or 0, waypoints = wps }
end

TestCourseCoverage = {}

function TestCourseCoverage:testRowSwathAndTime()
    local g = C.new(rect(9, 100), 1)
    C.addCourse(g, rowCourse({ 4.5 }, 100))
    lu.assertAlmostEquals(C.harvestTime(g, 4.5, 40.5), 40.5, 1e-9)
    lu.assertAlmostEquals(C.harvestTime(g, 0.5, 40.5), 40.5, 1e-9)   -- edge of the swath, same time
    lu.assertNil(C.harvestTime(g, 9.6, 40.5))                       -- outside the grid
end

function TestCourseCoverage:testHarvestInfoNamesThePassThatCutFirst()
    local g = C.new(rect(36, 100), 1)
    local c = rowCourse({ 4.5, 13.5 }, 100)
    local courseNo = C.addCourse(g, c)
    lu.assertEquals(courseNo, 1)
    local t, pass = C.harvestInfo(g, 13.5, 90.5)
    lu.assertAlmostEquals(t, 100 + 9 + 9.5, 1e-9)      -- row 1, the turn (9 m), then 9.5 m down row 2
    lu.assertEquals(pass, C.passKey(1, c.waypoints[3]))
    lu.assertNotEquals(pass, C.passKey(1, c.waypoints[1]))
    lu.assertNil(C.harvestInfo(g, 30.5, 50.5))
end

function TestCourseCoverage:testStartDelayShiftsTimes()
    local g = C.new(rect(9, 100), 1)
    C.addCourse(g, rowCourse({ 4.5 }, 100, 30))
    lu.assertAlmostEquals(C.harvestTime(g, 4.5, 10.5), 40.5, 1e-9)
end

function TestCourseCoverage:testEarliestTimeWins()
    local g = C.new(rect(9, 100), 1)
    C.addCourse(g, rowCourse({ 4.5 }, 100, 500))
    C.addCourse(g, rowCourse({ 4.5 }, 100, 0))
    lu.assertAlmostEquals(C.harvestTime(g, 4.5, 10.5), 10.5, 1e-9)
end

function TestCourseCoverage:testNothingHarvestedDuringTurnOrConnect()
    local g = C.new(rect(60, 120), 1)
    local c = { workingWidth = 9, waypoints = {
        wp(4.5, 0), wp(4.5, 100, { turnStart = true }), wp(40.5, 100, { turnEnd = true, rowIndex = 2 }),
        wp(40.5, 50, { rowIndex = 2 }), wp(40.5, 50, { section = "connect" }), wp(40.5, 10, { section = "connect" }) } }
    C.addCourse(g, c)
    lu.assertNil(C.harvestTime(g, 22.5, 100.5))      -- between the rows, along the turn
    lu.assertNil(C.harvestTime(g, 40.5, 30.5))       -- on the connect section
    lu.assertNotNil(C.harvestTime(g, 40.5, 70.5))
end

function TestCourseCoverage:testHeadlandCornerIsCoveredUpToTheBoundary()
    local g = C.new(rect(100, 100), 1)
    -- a corner at (4.5, 4.5), swath 9 m: the header reaches the field corner (0, 0)
    local c = { workingWidth = 9, waypoints = {
        { x = 50, z = 4.5, section = "headland", headlandIndex = 1 },
        { x = 4.5, z = 4.5, section = "headland", headlandIndex = 1, turnStart = true },
        { x = 4.5, z = 4.5, section = "headland", headlandIndex = 1, turnEnd = true },
        { x = 4.5, z = 50, section = "headland", headlandIndex = 1 } } }
    C.addCourse(g, c)
    lu.assertNotNil(C.harvestTime(g, 0.5, 0.5))
    local s = C.stats(g)
    lu.assertEquals(s.doubleFraction, 0)      -- both edges of one headland pass are one pass
end

function TestCourseCoverage:testStatsFullCoverage()
    local g = C.new(rect(36, 100), 1)
    C.addCourse(g, rowCourse({ 4.5, 13.5, 22.5, 31.5 }, 100))
    local s = C.stats(g)
    lu.assertAlmostEquals(s.fieldArea, 3600, 1e-6)
    lu.assertAlmostEquals(s.coveredFraction, 1, 1e-9)
    lu.assertAlmostEquals(s.doubleFraction, 0, 1e-9)
    lu.assertAlmostEquals(s.largestGap, 0, 1e-9)
end

function TestCourseCoverage:testStatsFindsAMissingRow()
    local g = C.new(rect(36, 100), 1)
    C.addCourse(g, rowCourse({ 4.5, 22.5, 31.5 }, 100))
    local s = C.stats(g)
    lu.assertAlmostEquals(s.coveredFraction, 0.75, 1e-9)
    lu.assertAlmostEquals(s.largestGap, 900, 1e-6)
end

function TestCourseCoverage:testStatsCountsDoubleCoverage()
    local g = C.new(rect(36, 100), 1)
    C.addCourse(g, rowCourse({ 4.5, 13.5, 22.5, 31.5 }, 100))
    C.addCourse(g, rowCourse({ 4.5 }, 100))
    lu.assertAlmostEquals(C.stats(g).doubleFraction, 0.25, 1e-9)
end
