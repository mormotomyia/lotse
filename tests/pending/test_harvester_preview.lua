--[[
What the harvester tells its unloader about the next metres (HarvesterPreview).
A track is { length, points = { {s, freeLeft, freeRight, curvature, inTurn, isTurnStart}, ... } } sorted by s.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ChopperEscort.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/HarvesterPreview.lua")

local P = HarvesterPreview.DEFAULTS

--- straight track of `length` m, one point per metre, left free; `changes(s, point)` may edit points
local function track(length, changes)
    local t = { length = length, points = {} }
    for s = 0, length do
        local p = { s = s, freeLeft = true, freeRight = false, curvature = 0, inTurn = false }
        if changes then
            changes(s, p)
        end
        table.insert(t.points, p)
    end
    return t
end

local function find(events, eventType)
    for _, e in ipairs(events) do
        if e.type == eventType then
            return e
        end
    end
end

TestHarvesterPreview = {}

-- how far ahead -------------------------------------------------------------------------

function TestHarvesterPreview:testLooksAtLeastTheMinimumAhead()
    lu.assertAlmostEquals(HarvesterPreview.distance(0, { harvesterLength = 1, unloaderLength = 1 }), P.minDistance, 1e-9)
end

function TestHarvesterPreview:testLooksAheadOverTheWholeCombination()
    local v = 10 / 3.6
    local gap = ChopperEscort.behindGap(v)
    lu.assertAlmostEquals(HarvesterPreview.distance(v, { harvesterLength = 9, unloaderLength = 16 }), 9 + gap + 16, 1e-9)
end

function TestHarvesterPreview:testLooksAheadSeveralSecondsWhenFast()
    local v = 30 / 3.6
    lu.assertAlmostEquals(HarvesterPreview.distance(v), v * P.previewTime, 1e-9)
end

-- what is ahead --------------------------------------------------------------------------

function TestHarvesterPreview:testNothingAheadMeansNoEvents()
    lu.assertEquals(#HarvesterPreview.scan(track(100), 10, 30), 0)
end

function TestHarvesterPreview:testHeadlandAhead()
    local t = track(100, function(s, p)
        p.isTurnStart = s == 40
    end)
    local e = find(HarvesterPreview.scan(t, 25, 30), "headland")
    lu.assertNotNil(e)
    lu.assertAlmostEquals(e.distance, 15, 1e-9)
end

function TestHarvesterPreview:testHeadlandBeyondTheWindowIsNotReported()
    local t = track(100, function(s, p)
        p.isTurnStart = s == 80
    end)
    lu.assertNil(find(HarvesterPreview.scan(t, 25, 30), "headland"))
end

function TestHarvesterPreview:testFreeSideEnds()
    local t = track(100, function(s, p)
        p.freeLeft = s < 40
    end)
    local e = find(HarvesterPreview.scan(t, 25, 30), "freeSideEnds")
    lu.assertEquals(e.side, "left")
    lu.assertAlmostEquals(e.distance, 15, 1e-9)
end

function TestHarvesterPreview:testFreeSideStarts()
    local t = track(100, function(s, p)
        p.freeRight = s >= 45
    end)
    local e = find(HarvesterPreview.scan(t, 25, 30), "freeSideStarts")
    lu.assertEquals(e.side, "right")
    lu.assertAlmostEquals(e.distance, 20, 1e-9)
end

function TestHarvesterPreview:testCurveAhead()
    local t = track(100, function(s, p)
        p.curvature = (s >= 40 and s <= 50) and 0.05 or 0
    end)
    local e = find(HarvesterPreview.scan(t, 25, 30), "curve")
    lu.assertEquals(e.direction, "left")
    lu.assertAlmostEquals(e.distance, 15, 1e-9)
    lu.assertAlmostEquals(e.curvature, 0.05, 1e-9)
end

function TestHarvesterPreview:testGentleBendIsNoCurve()
    local t = track(100, function(_, p)
        p.curvature = P.curveCurvature / 2
    end)
    lu.assertNil(find(HarvesterPreview.scan(t, 25, 30), "curve"))
end

function TestHarvesterPreview:testATurnManeuverIsNoCurve()
    local t = track(100, function(s, p)
        p.inTurn = s >= 40
        p.curvature = s >= 40 and -0.2 or 0
    end)
    lu.assertNil(find(HarvesterPreview.scan(t, 25, 30), "curve"))
end

function TestHarvesterPreview:testEndAhead()
    local e = find(HarvesterPreview.scan(track(50), 40, 30), "end")
    lu.assertAlmostEquals(e.distance, 10, 1e-9)
end

-- from the driver's path and the course -----------------------------------------------------

function TestHarvesterPreview:testTrackFromPathAndCourse()
    local course = { waypoints = { { x = 0, z = 0, harvestedSide = "left" }, { x = 0, z = 10, harvestedSide = "right" },
                                   { x = 0, z = 20, harvestedSide = "both" }, { x = 0, z = 30 } } }
    local path = { length = 30, points = {
        { s = 0, courseIndex = 1, curvature = 0, inTurn = false },
        { s = 10, courseIndex = 2, curvature = 0, inTurn = false, isTurnStart = true },
        { s = 20, courseIndex = 3, curvature = 0.1, inTurn = true },
        { s = 30, courseIndex = 4, curvature = 0, inTurn = false } } }
    local t = HarvesterPreview.trackFromPath(path, course)
    lu.assertEquals(t.length, 30)
    lu.assertEquals({ t.points[1].freeLeft, t.points[1].freeRight }, { true, false })
    lu.assertEquals({ t.points[2].freeLeft, t.points[2].freeRight }, { false, true })
    lu.assertEquals({ t.points[3].freeLeft, t.points[3].freeRight }, { true, true })
    lu.assertEquals({ t.points[4].freeLeft, t.points[4].freeRight }, { false, false })
    lu.assertTrue(t.points[2].isTurnStart)
    lu.assertTrue(t.points[3].inTurn)
    lu.assertAlmostEquals(t.points[3].curvature, 0.1, 1e-9)
end

-- only news is sent ---------------------------------------------------------------------------

function TestHarvesterPreview:testFirstUpdateIsAlwaysSent()
    local news = HarvesterPreview.new()
    lu.assertNotNil(news:update(track(100), 10, 30))
end

function TestHarvesterPreview:testNothingChangesNothingIsSent()
    local news = HarvesterPreview.new()
    local t = track(200)
    news:update(t, 10, 30)
    lu.assertNil(news:update(t, 11, 30))
    lu.assertNil(news:update(t, 30, 30))
end

function TestHarvesterPreview:testTheSameEventComingCloserIsNoNews()
    local news = HarvesterPreview.new()
    local t = track(200, function(s, p)
        p.isTurnStart = s == 50
    end)
    news:update(t, 25, 30)
    lu.assertNil(news:update(t, 30, 30))
end

function TestHarvesterPreview:testANewEventInViewIsNews()
    local news = HarvesterPreview.new()
    local t = track(200, function(s, p)
        p.isTurnStart = s == 50
    end)
    news:update(t, 10, 30)
    local message = news:update(t, 25, 30)
    lu.assertNotNil(message)
    lu.assertAlmostEquals(find(message, "headland").distance, 25, 1e-9)
end

function TestHarvesterPreview:testCurrentEventsAreAlwaysAvailable()
    local news = HarvesterPreview.new()
    local t = track(200, function(s, p)
        p.isTurnStart = s == 50
    end)
    news:update(t, 25, 30)
    news:update(t, 30, 30)
    lu.assertAlmostEquals(find(news:current(), "headland").distance, 20, 1e-9)
end
