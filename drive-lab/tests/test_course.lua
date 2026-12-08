--[[
Course: what the user draws (decided 2026-12-08: the user draws a course, the vehicle drives it perfectly).
A course is a list of sections, each a polyline driven in one direction (forwards or backwards); where two sections
meet the vehicle stops and changes direction (a cusp). The course is resampled every `spacing` m with its heading
(the direction of travel) and curvature (> 0 left, in the direction of travel). Sharp corners of a drawn polyline can
be rounded with a radius (`roundCorners`): no vehicle drives a sharp corner.
]]
local lu = require("luaunit")
local Course = require("drive.Course")

TestCourse = {}

function TestCourse:testAStraightSectionHasItsHeadingAndNoCurvature()
    local c = Course.new({ { reverse = false, points = { { x = 0, z = 0 }, { x = 0, z = 10 } } } })
    lu.assertEquals(#c.sections, 1)
    local pts = c.sections[1].points
    lu.assertAlmostEquals(pts[#pts].s, 10, 1e-9)
    for _, p in ipairs(pts) do
        lu.assertAlmostEquals(p.yaw, 0, 1e-9)
        lu.assertAlmostEquals(p.curvature, 0, 1e-9)
    end
    lu.assertAlmostEquals(c.length, 10, 1e-9)
end

function TestCourse:testOnACircleTheCurvatureIsOneOverItsRadius()
    local pts = {}
    for i = 0, 90 do
        local a = math.rad(i)
        table.insert(pts, { x = 20 - 20 * math.cos(a), z = 20 * math.sin(a) })    -- a left turn from facing +z
    end
    local c = Course.new({ { points = pts } })
    local mid = c.sections[1].points[math.floor(#c.sections[1].points / 2)]
    lu.assertAlmostEquals(mid.curvature, 1 / 20, 0.002)
end

function TestCourse:testBackwardsTheHeadingIsTheDirectionOfTravel()
    -- backing up from (0, 10) to (0, 0): it travels -z, the vehicle faces +z
    local c = Course.new({ { reverse = true, points = { { x = 0, z = 10 }, { x = 0, z = 0 } } } })
    local p = c.sections[1].points[1]
    lu.assertAlmostEquals(p.yaw, math.pi, 1e-9, "travel direction")
    lu.assertTrue(c.sections[1].reverse)
end

function TestCourse:testSectionsMeetAtACusp()
    local c = Course.new({
        { reverse = false, points = { { x = 0, z = 0 }, { x = 0, z = 10 } } },
        { reverse = true, points = { { x = 0, z = 10 }, { x = 5, z = 5 } } },
    })
    lu.assertEquals(#c.sections, 2)
    lu.assertAlmostEquals(c.sections[2].points[1].x, 0, 1e-9)
    lu.assertAlmostEquals(c.sections[2].points[1].z, 10, 1e-9)
    lu.assertAlmostEquals(c.length, 10 + math.sqrt(50), 1e-9)
end

function TestCourse:testSharpCornersAreRoundedWithTheGivenRadius()
    local c = Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 30 }, { x = 30, z = 30 } } } },
            { roundCorners = 10 })
    local maxK = 0
    for _, p in ipairs(c.sections[1].points) do
        maxK = math.max(maxK, math.abs(p.curvature))
    end
    lu.assertAlmostEquals(maxK, 1 / 10, 0.01, "a right turn of radius 10")
    -- the rounded corner cuts the corner point
    local near = math.huge
    for _, p in ipairs(c.sections[1].points) do
        near = math.min(near, math.sqrt(p.x ^ 2 + (p.z - 30) ^ 2))
    end
    lu.assertTrue(near > 2, "it does not go through the sharp corner")
end

function TestCourse:testTheNearestPointAndTheSignedDistance()
    local c = Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 20 } } } })
    local sec = c.sections[1]
    local q = Course.project(sec, 2, 7)
    lu.assertAlmostEquals(q.s, 7, 1e-9)
    lu.assertAlmostEquals(q.lateral, 2, 1e-9, "facing +z the left is +x: 2 m left of the course")
    lu.assertAlmostEquals(Course.project(sec, -1, 5).lateral, -1, 1e-9)
end
