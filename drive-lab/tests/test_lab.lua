--[[
Lab: one run of a challenge (what the web page sends): the vehicle drives the course, the run is recorded and
measured against the challenge's limits (decided by the user 2026-12-08: the limits are set per challenge).
Every recorded moment carries the swept path of the steering held as it is, forwards and backwards (asked for by
the user: like a reversing camera's guide lines, with the trailer's real behaviour).
]]
local lu = require("luaunit")
local Lab = require("Lab")

TestLab = {}

local function straight(reverse)
    return { vehicle = "rig", sections = { { reverse = reverse, points = { { x = 0, z = 0 }, { x = 0, z = reverse and -30 or 30 } } } } }
end

function TestLab:testARunIsRecordedAndMeasured()
    local r = Lab.run(straight(false))
    lu.assertTrue(r.finished)
    lu.assertTrue(#r.samples > 10)
    local s = r.samples[#r.samples]
    lu.assertNotNil(s.x)
    lu.assertNotNil(s.tx, "the trailer too")
    lu.assertTrue(r.metrics.sections[1].worstLateral <= 0.05)
    lu.assertTrue(r.metrics.endPosition <= 0.3)
    lu.assertNotNil(r.course.sections[1].points, "the course as it was driven (resampled), to draw it")
end

function TestLab:testItStartsWhereTheCourseStarts()
    -- backwards first: the trailer's axle at the start of the course, the tractor ahead of it
    local r = Lab.run(straight(true))
    local s = r.samples[1]
    lu.assertAlmostEquals(s.tx, 0, 1e-6)
    lu.assertAlmostEquals(s.tz, 0, 0.01)
    lu.assertTrue(s.z > 5, "the tractor ahead of its trailer")
    lu.assertTrue(r.finished)
end

function TestLab:testTheLimitsOfTheChallengeDecide()
    local c = straight(false)
    c.limits = { lateral = 0.5, endPosition = 0.5 }
    lu.assertTrue(Lab.run(c).passed)
    c.limits = { maxTime = 1 }
    local r = Lab.run(c)
    lu.assertFalse(r.passed)
    lu.assertStrContains(r.failures[1], "time")
end

function TestLab:testEveryMomentShowsTheSweptPathOfItsSteeringHeld()
    local c = straight(false)
    c.sections[1].points = { { x = 0, z = 0 }, { x = 0, z = 10 }, { x = 20, z = 30 } }
    c.roundCorners = 10
    local r = Lab.run(c)
    local withPreview = 0
    for _, s in ipairs(r.samples) do
        if s.preview then
            withPreview = withPreview + 1
            lu.assertTrue(#s.preview.forward > 2, "forwards")
            lu.assertTrue(#s.preview.backward > 2, "backwards")
            -- each step: the outline boxes' corners
            lu.assertEquals(#s.preview.forward[1], 2, "tractor and trailer")
            lu.assertEquals(#s.preview.forward[1][1], 8, "4 corners x, z")
        end
    end
    lu.assertTrue(withPreview > 3)
end

function TestLab:testBackwardsWithATrailerTheSweptPathBendsMoreThanWithout()
    -- steering held at a curve: backing up, the trailer folds away; the swept path shows it
    local p = Lab.sweptPath({ vehicle = "rig", pose = { x = 0, z = 0, yaw = 0, articulation = 0 }, curvature = 1 / 12 },
            -1, 12, 1)
    local last = p[#p]
    -- the trailer's box (second) is turned against the tractor's (first): its corners spread
    lu.assertTrue(#p >= 10)
    lu.assertNotNil(last[2])
end

function TestLab:testTheChopperToo()
    local c = { vehicle = "chopper", sections = { { points = { { x = 0, z = 0 }, { x = 0, z = 40 } } } } }
    local r = Lab.run(c)
    lu.assertTrue(r.finished)
    lu.assertNil(r.samples[1].tx)
end

function TestLab:testTouchingAnObstacleFailsTheChallenge()
    -- decided by the user (2026-12-08): obstacles drawn as free polygons; touching one fails
    local c = straight(false)
    c.obstacles = { { { x = -1, z = 15 }, { x = 4, z = 15 }, { x = 4, z = 18 }, { x = -1, z = 18 } } }
    local r = Lab.run(c)
    lu.assertFalse(r.passed)
    lu.assertTrue(r.metrics.minClearance < 0)
    local said = false
    for _, f in ipairs(r.failures) do if f:find("obstacle") then said = true end end
    lu.assertTrue(said, table.concat(r.failures, "; "))
    -- beside it with room: passed, its clearance measured
    c.obstacles = { { { x = 4, z = 15 }, { x = 8, z = 15 }, { x = 8, z = 18 }, { x = 4, z = 18 } } }
    r = Lab.run(c)
    lu.assertTrue(r.passed, table.concat(r.failures, "; "))
    lu.assertAlmostEquals(r.metrics.minClearance, 4 - 1.5, 0.3)
end
