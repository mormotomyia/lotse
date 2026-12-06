--[[
Polygon and frame helpers for the field course generator (scripts/course/CourseGeometry.lua).

Conventions (GIANTS): x and z in metres, a vehicle facing +z has its left side at +x.
The row frame: u along the rows, w across them; w grows toward the left of the row direction.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/CourseGeometry.lua")

local G = CourseGeometry

local function rect(w, h)
    return { { x = 0, z = 0 }, { x = w, z = 0 }, { x = w, z = h }, { x = 0, z = h } }
end

TestCourseGeometry = {}

-- orientation and inside test -------------------------------------------------

function TestCourseGeometry:testSignedAreaSignDependsOnOrientation()
    local r = rect(10, 20)
    lu.assertAlmostEquals(G.signedArea(r), 200, 1e-9)
    local reversed = { r[4], r[3], r[2], r[1] }
    lu.assertAlmostEquals(G.signedArea(reversed), -200, 1e-9)
end

function TestCourseGeometry:testIsInside()
    local r = rect(10, 20)
    lu.assertTrue(G.isInside(r, 5, 5))
    lu.assertFalse(G.isInside(r, -1, 5))
    lu.assertFalse(G.isInside(r, 5, 21))
end

function TestCourseGeometry:testIsInsideConcave()
    -- L: 0..20 x 0..10 plus 0..10 x 10..20
    local l = { { x = 0, z = 0 }, { x = 20, z = 0 }, { x = 20, z = 10 }, { x = 10, z = 10 }, { x = 10, z = 20 }, { x = 0, z = 20 } }
    lu.assertTrue(G.isInside(l, 5, 15))
    lu.assertTrue(G.isInside(l, 15, 5))
    lu.assertFalse(G.isInside(l, 15, 15))
end

-- GIANTS left -----------------------------------------------------------------

function TestCourseGeometry:testLeftOfFacingPlusZIsPlusX()
    local lx, lz = G.leftOf(0, 1)
    lu.assertEquals({ lx, lz }, { 1, 0 })
    lx, lz = G.leftOf(1, 0)
    lu.assertEquals({ lx, lz }, { 0, -1 })
end

-- simplify ------------------------------------------------------------------

function TestCourseGeometry:testSimplifyRemovesCollinearAndDuplicatePoints()
    local poly = { { x = 0, z = 0 }, { x = 5, z = 0 }, { x = 5.0001, z = 0 }, { x = 10, z = 0.001 }, { x = 10, z = 10 },
                   { x = 0, z = 10 }, { x = 0, z = 5 } }
    local s = G.simplify(poly)
    lu.assertEquals(#s, 4)
    lu.assertAlmostEquals(math.abs(G.signedArea(s)), 100, 0.1)
end

function TestCourseGeometry:testSimplifyKeepsASmallBumpOnALongEdge()
    -- 0.5 m out on a 400 m edge is a direction change of only 0.3 degrees, but it is field area
    local poly = { { x = 0, z = 0 }, { x = 200, z = -0.5 }, { x = 400, z = 0 }, { x = 400, z = 100 }, { x = 0, z = 100 } }
    lu.assertEquals(#G.simplify(poly), 5)
end

function TestCourseGeometry:testSimplifyDropsClosingDuplicate()
    local poly = rect(10, 10)
    table.insert(poly, { x = 0, z = 0 })
    lu.assertEquals(#G.simplify(poly), 4)
end

-- offset ----------------------------------------------------------------------

function TestCourseGeometry:testOffsetInwardShrinksRectangleBothOrientations()
    for _, r in ipairs({ rect(100, 50), { { x = 0, z = 50 }, { x = 100, z = 50 }, { x = 100, z = 0 }, { x = 0, z = 0 } } }) do
        local o = assert(G.offsetInward(r, 5))
        lu.assertEquals(#o, 4)
        lu.assertAlmostEquals(math.abs(G.signedArea(o)), 90 * 40, 1e-6)
        for _, p in ipairs(o) do
            lu.assertTrue(p.x > 4.99 and p.x < 95.01 and p.z > 4.99 and p.z < 45.01)
        end
    end
end

function TestCourseGeometry:testANegativeOffsetGrowsThePolygon()
    -- outside the field: the way round the field edge
    for _, r in ipairs({ rect(100, 50), { { x = 0, z = 50 }, { x = 100, z = 50 }, { x = 100, z = 0 }, { x = 0, z = 0 } } }) do
        local o = assert(G.offsetInward(r, -3))
        lu.assertEquals(#o, 4)
        lu.assertAlmostEquals(math.abs(G.signedArea(o)), 106 * 56, 1e-6)
    end
end

function TestCourseGeometry:testOffsetZeroReturnsCopy()
    local r = rect(10, 10)
    local o = G.offsetInward(r, 0)
    lu.assertEquals(#o, 4)
    lu.assertNotIs(o, r)
end

function TestCourseGeometry:testOffsetConcaveL()
    local l = { { x = 0, z = 0 }, { x = 200, z = 0 }, { x = 200, z = 80 }, { x = 80, z = 80 }, { x = 80, z = 200 }, { x = 0, z = 200 } }
    local o = assert(G.offsetInward(l, 10))
    lu.assertEquals(#o, 6)
    -- area of the L shrunk by 10 m: (180 x 60) + (60 x 120)
    lu.assertAlmostEquals(math.abs(G.signedArea(o)), 180 * 60 + 60 * 120, 1e-6)
    -- the reflex corner moved from (80, 80) to (70, 70)
    lu.assertTrue(G.isInside(o, 69, 69))
    lu.assertFalse(G.isInside(o, 71, 71))
end

function TestCourseGeometry:testOffsetTooFarFails()
    local o, err = G.offsetInward(rect(20, 20), 11)
    lu.assertNil(o)
    lu.assertStrContains(err, "too small")
end

-- frame -------------------------------------------------------------------------

function TestCourseGeometry:testFrameRoundTrip()
    local f = G.frame(0.7)
    local u, w = G.toFrame(f, 12, -3)
    local x, z = G.fromFrame(f, u, w)
    lu.assertAlmostEquals(x, 12, 1e-9)
    lu.assertAlmostEquals(z, -3, 1e-9)
end

function TestCourseGeometry:testFrameWIsLeftOfRowDirection()
    -- rows along +z: left is +x, so w grows with x
    local f = G.frame(math.pi / 2)
    local u, w = G.toFrame(f, 3, 7)
    lu.assertAlmostEquals(u, 7, 1e-9)
    lu.assertAlmostEquals(w, 3, 1e-9)
end

function TestCourseGeometry:testLongestEdgeAngle()
    local poly = { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 50 }, { x = 0, z = 50 } }
    local a = G.longestEdgeAngle(poly)
    lu.assertAlmostEquals(math.abs(math.cos(a)), 0, 1e-9)
    lu.assertAlmostEquals(math.abs(math.sin(a)), 1, 1e-9)
end

-- line clipping -------------------------------------------------------------------

function TestCourseGeometry:testLineIntervalsInRectangle()
    local f = G.frame(0)          -- rows along +x, w = -z
    local iv = G.lineIntervals(rect(100, 50), f, -20)
    lu.assertEquals(#iv, 1)
    lu.assertAlmostEquals(iv[1][1], 0, 1e-9)
    lu.assertAlmostEquals(iv[1][2], 100, 1e-9)
end

function TestCourseGeometry:testLineIntervalsTwoPiecesInU()
    local u = { { x = 0, z = 0 }, { x = 30, z = 0 }, { x = 30, z = 30 }, { x = 20, z = 30 }, { x = 20, z = 10 },
                { x = 10, z = 10 }, { x = 10, z = 30 }, { x = 0, z = 30 } }
    local iv = G.lineIntervals(u, G.frame(0), -20)
    lu.assertEquals(#iv, 2)
    lu.assertAlmostEquals(iv[1][2], 10, 1e-9)
    lu.assertAlmostEquals(iv[2][1], 20, 1e-9)
end

function TestCourseGeometry:testLineHitsGiveEdgeAndPosition()
    -- rows along +x (w = -z): the line z = 20 crosses the left edge (edge 4) and the right edge (edge 2)
    local hits = G.lineHits(rect(100, 50), G.frame(0), -20)
    lu.assertEquals(#hits, 2)
    lu.assertAlmostEquals(hits[1].u, 0, 1e-9)
    lu.assertEquals(hits[1].edge, 4)
    lu.assertAlmostEquals(hits[1].t, 0.6, 1e-9)         -- edge 4 runs from (0, 50) down to (0, 0)
    lu.assertAlmostEquals(hits[1].x, 0, 1e-9)
    lu.assertAlmostEquals(hits[1].z, 20, 1e-9)
    lu.assertAlmostEquals(hits[2].u, 100, 1e-9)
    lu.assertEquals(hits[2].edge, 2)
end

function TestCourseGeometry:testLineIntervalsMiss()
    lu.assertEquals(#G.lineIntervals(rect(100, 50), G.frame(0), 10), 0)
end

-- nearest point, densify, deflection -----------------------------------------------

function TestCourseGeometry:testNearestOnPolygon()
    local n = G.nearestOnPolygon(rect(100, 50), 30, 3)
    lu.assertAlmostEquals(n.x, 30, 1e-9)
    lu.assertAlmostEquals(n.z, 0, 1e-9)
    lu.assertEquals(n.edge, 1)
    lu.assertAlmostEquals(n.t, 0.3, 1e-9)
    lu.assertAlmostEquals(n.dist, 3, 1e-9)
end

function TestCourseGeometry:testDensifyKeepsStepsBelowMaximum()
    local pts = G.densify(0, 0, 12, 0, 5)
    lu.assertEquals(#pts, 3)
    lu.assertAlmostEquals(pts[1].x, 4, 1e-9)
    lu.assertAlmostEquals(pts[3].x, 12, 1e-9)
end

function TestCourseGeometry:testDensifyZeroLength()
    lu.assertEquals(#G.densify(1, 1, 1, 1, 5), 0)
end

function TestCourseGeometry:testDeflection()
    lu.assertAlmostEquals(G.deflection(0, 0, 10, 0, 20, 0), 0, 1e-9)
    lu.assertAlmostEquals(G.deflection(0, 0, 10, 0, 10, 10), math.pi / 2, 1e-9)
    lu.assertAlmostEquals(G.deflection(0, 0, 10, 0, 10, -10), math.pi / 2, 1e-9)
end
