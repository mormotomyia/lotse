--[[
ConflictChecker (scripts/course/ConflictChecker.lua): drives all courses at the same constant speed and reports
how close the harvesters get and whether two of them meet head-on on neighbouring tracks.

Model: time is measured in metres driven (speed 1). A course starts after course.startDelay metres, waits at its
first waypoint before that and stays at its last waypoint when done. Between a turnStart and the next turnEnd the
vehicle drives straight (the real turn manoeuvre is longer, see docs/field-course.md).
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/ConflictChecker.lua")

local H = 10.5      -- header width
local OPTS = { headerWidth = H, margin = 1.0 }

--- course along a list of { x, z } corners, with waypoints every 5 m
local function course(points, startDelay)
    local wps = {}
    for i, p in ipairs(points) do
        if i == 1 then
            table.insert(wps, { x = p[1], z = p[2], section = "row" })
        else
            local a = points[i - 1]
            local len = math.sqrt((p[1] - a[1]) ^ 2 + (p[2] - a[2]) ^ 2)
            local n = math.max(1, math.ceil(len / 5))
            for k = 1, n do
                table.insert(wps, { x = a[1] + (p[1] - a[1]) * k / n, z = a[2] + (p[2] - a[2]) * k / n, section = "row" })
            end
        end
    end
    return { waypoints = wps, startDelay = startDelay or 0 }
end

TestCourseConflict = {}

-- position along a course -------------------------------------------------------------------

function TestCourseConflict:testPositionWaitsAtStartThenDrives()
    local c = course({ { 0, 0 }, { 0, 100 } }, 20)
    local p = ConflictChecker.positionAt(c, 10)
    lu.assertAlmostEquals(p.z, 0, 1e-9)
    lu.assertFalse(p.moving)
    lu.assertAlmostEquals(p.hz, 1, 1e-9)
    p = ConflictChecker.positionAt(c, 50)
    lu.assertAlmostEquals(p.z, 30, 1e-9)
    lu.assertTrue(p.moving)
    p = ConflictChecker.positionAt(c, 500)
    lu.assertAlmostEquals(p.z, 100, 1e-9)
    lu.assertFalse(p.moving)
end

function TestCourseConflict:testZeroLengthSegmentKeepsPreviousHeading()
    -- a headland corner is a turnStart and a turnEnd at the same point
    local c = { startDelay = 0, waypoints = {
        { x = 0, z = 0 }, { x = 0, z = 10, turnStart = true }, { x = 0, z = 10, turnEnd = true }, { x = 10, z = 10 } } }
    local p = ConflictChecker.positionAt(c, 9)
    lu.assertAlmostEquals(p.hz, 1, 1e-9)
    p = ConflictChecker.positionAt(c, 15)
    lu.assertAlmostEquals(p.x, 5, 1e-9)
    lu.assertAlmostEquals(p.hx, 1, 1e-9)
    -- a course ending in a corner: when done, the vehicle keeps the heading it arrived with
    local ending = { waypoints = { { x = 0, z = 0 }, { x = 0, z = 10, turnStart = true }, { x = 0, z = 10, turnEnd = true } } }
    p = ConflictChecker.positionAt(ending, 50)
    lu.assertAlmostEquals(p.z, 10, 1e-9)
    lu.assertAlmostEquals(p.hz, 1, 1e-9)
end

-- distances ------------------------------------------------------------------------------------

function TestCourseConflict:testSingleVehicleHasNoConflict()
    local r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 100 } }) }, OPTS)
    lu.assertTrue(r.ok)
    lu.assertEquals(r.minDistance, math.huge)
    lu.assertEquals(#r.headOn, 0)
end

function TestCourseConflict:testSideBySideOnNeighbouringRowsIsTooClose()
    -- same direction, 9 m apart, level with each other: the 10.5 m headers overlap
    local r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 100 } }), course({ { 9, 0 }, { 9, 100 } }) }, OPTS)
    lu.assertFalse(r.ok)
    lu.assertAlmostEquals(r.minDistance, 9, 1e-6)
    lu.assertEquals(r.minPair, { 1, 2 })
    lu.assertEquals(#r.headOn, 0)
end

function TestCourseConflict:testEchelonWithEnoughStaggerIsFine()
    -- the second harvester starts 15 m behind the first one, both drive at once
    local r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 100 } }), course({ { 9, -15 }, { 9, 85 } }) }, OPTS)
    lu.assertTrue(r.ok)
    lu.assertAlmostEquals(r.minDistance, math.sqrt(9 * 9 + 15 * 15), 0.01)
end

function TestCourseConflict:testHeadOnOnNeighbouringRowsIsDetected()
    local r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 100 } }), course({ { 9, 100 }, { 9, 0 } }) }, OPTS)
    lu.assertFalse(r.ok)
    lu.assertEquals(#r.headOn, 1)
    lu.assertEquals(r.headOn[1].a, 1)
    lu.assertEquals(r.headOn[1].b, 2)
    lu.assertAlmostEquals(r.headOn[1].lateral, 9, 1e-6)
end

function TestCourseConflict:testOppositeDirectionsFarApartIsNoHeadOn()
    local r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 100 } }), course({ { 40, 100 }, { 40, 0 } }) }, OPTS)
    lu.assertTrue(r.ok)
    lu.assertEquals(#r.headOn, 0)
    lu.assertAlmostEquals(r.minDistance, 40, 1e-6)
end

function TestCourseConflict:testDrivingAwayFromEachOtherIsNoHeadOn()
    -- opposite headings but back to back
    local r = ConflictChecker.check({ course({ { 0, 60 }, { 0, 100 } }), course({ { 9, 40 }, { 9, 0 } }) }, OPTS)
    lu.assertEquals(#r.headOn, 0)
end

function TestCourseConflict:testTurningTowardsEachOtherAtTheRowEndsIsNoHeadOn()
    -- two lands meeting: at the same row end one turns down to its next row, the other up to its next row; the
    -- straight lines that stand for the turns face each other 34 m apart, but they stay 20 m apart
    local function turning(z0, z1)
        local c = course({ { 200, z0 }, { 278, z0 } })
        c.waypoints[#c.waypoints].turnStart = true
        table.insert(c.waypoints, { x = 278, z = z1, section = "row", turnEnd = true })
        for x = 273, 200, -5 do
            table.insert(c.waypoints, { x = x, z = z1, section = "row" })
        end
        return c
    end
    local r = ConflictChecker.check({ turning(60, 53), turning(26, 33) }, OPTS)
    lu.assertEquals(#r.headOn, 0)
    lu.assertTrue(r.ok)
end

function TestCourseConflict:testParkedVehiclesNeedOnlyRoomForTheirFoldedHeaders()
    -- two choppers drive out to the field edge 6 m apart, the header folded: 3.3 m wide each, 1 m between them
    local function parking(x)
        local c = course({ { x, 0 }, { x, 30 } })
        for _, wp in ipairs(c.waypoints) do
            wp.section = "park"
        end
        return c
    end
    local r = ConflictChecker.check({ parking(0), parking(6) }, OPTS)
    lu.assertTrue(r.ok)
    -- harvesting there they would need a header width and the margin between their tracks
    r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 30 } }), course({ { 6, 0 }, { 6, 30 } }) }, OPTS)
    lu.assertFalse(r.ok)
    -- a parked one next to a harvesting one: half a header, half a folded one and the margin (7.9 m)
    local passing = course({ { 8, -40 }, { 8, 40 } })
    lu.assertTrue(ConflictChecker.check({ parking(0), passing }, OPTS).ok)
    passing = course({ { 7.5, -40 }, { 7.5, 40 } })
    lu.assertFalse(ConflictChecker.check({ parking(0), passing }, OPTS).ok)
end

function TestCourseConflict:testDoneItHasItsHeaderFolded()
    -- also where there is no room to drive to a parking place (no headland: the last row ends at the field edge)
    local c = course({ { 0, 0 }, { 0, 30 } })
    lu.assertFalse(ConflictChecker.positionAt(c, 10).parked)
    lu.assertTrue(ConflictChecker.positionAt(c, 40).parked)
end

function TestCourseConflict:testWaitingOutsideTheFieldBeforeDrivingInItHasItsHeaderFolded()
    -- a course that begins with its way in from the field edge (section "entry"): until it sets off it stands there
    -- with its header folded; driving in it cuts, header down
    local c = course({ { 0, 0 }, { 0, 30 } }, 20)
    c.waypoints[1].section = "entry"
    lu.assertTrue(ConflictChecker.positionAt(c, 10).parked)
    lu.assertFalse(ConflictChecker.positionAt(c, 30).parked)
end

function TestCourseConflict:testWaitingVehicleIsAnObstacle()
    -- vehicle 2 waits at (3, 50) while vehicle 1 drives past
    local r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 100 } }), course({ { 3, 50 }, { 3, 60 } }, 500) }, OPTS)
    lu.assertFalse(r.ok)
    lu.assertAlmostEquals(r.minDistance, 3, 1e-6)
end

-- the checker finds the problem of a naive split --------------------------------------------------

--- 4 rows, 9 m apart: vehicle 1 takes rows 1 and 2 from the left, vehicle 2 rows 4 and 3 from the right,
--- each one up and down. Both start at once, so on rows 2 and 3 they meet head-on.
function TestCourseConflict:testNaiveSplitIsDetected()
    local v1 = course({ { 4.5, 0 }, { 4.5, 200 }, { 13.5, 200 }, { 13.5, 0 } })
    local v2 = course({ { 31.5, 200 }, { 31.5, 0 }, { 22.5, 0 }, { 22.5, 200 } })
    local r = ConflictChecker.check({ v1, v2 }, OPTS)
    lu.assertFalse(r.ok)
    lu.assertTrue(#r.headOn >= 1)
    lu.assertAlmostEquals(r.headOn[1].lateral, 9, 1e-6)
    lu.assertTrue(r.minDistance < H + OPTS.margin)
end

function TestCourseConflict:testHeadOnEncounterIsReportedOnce()
    -- a long head-on stretch is one encounter, not one per time step
    local r = ConflictChecker.check({ course({ { 0, 0 }, { 0, 400 } }), course({ { 9, 400 }, { 9, 0 } }) }, OPTS)
    lu.assertEquals(#r.headOn, 1)
end
