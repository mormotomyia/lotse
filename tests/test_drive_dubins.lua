--[[
Dubins curves (scripts/drive/Dubins.lua), copied from Courseplay and adapted: no Courseplay classes, one
global table Dubins, and sampling always ends exactly at the goal.
The first version of this file pinned the copied code (word, length, segment parameters, sampling) with
stand-ins for the Courseplay classes; the same numbers are checked here against the adapted API.
Dubins works in a mathematical frame: x, y, heading t counter-clockwise from +x, "L" = turning left.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/Dubins.lua")

local function solve(x0, y0, t0, x1, y1, t1, rho, types)
    return Dubins.solve({ x = x0, y = y0, t = t0 }, { x = x1, y = y1, t = t1 }, rho, types)
end

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

TestDriveDubins = {}

function TestDriveDubins:testUTurnWithStraightIsLSL()
    -- facing +x, goal 2*rho + 4 to the left facing back: quarter circle, 4 m straight, quarter circle
    local path = solve(0, 0, 0, 0, 2 * 5 + 4, math.pi, 5)
    lu.assertEquals(path.type, "LSL")
    lu.assertAlmostEquals(Dubins.length(path), math.pi * 5 + 4, 1e-9)
    lu.assertAlmostEquals(path.param[1], math.pi / 2, 1e-9)
    lu.assertAlmostEquals(path.param[2], 4 / 5, 1e-9)
    lu.assertAlmostEquals(path.param[3], math.pi / 2, 1e-9)
end

function TestDriveDubins:testRightUTurnIsRSR()
    local path = solve(0, 0, 0, 0, -14, math.pi, 5)
    lu.assertEquals(path.type, "RSR")
    lu.assertAlmostEquals(Dubins.length(path), math.pi * 5 + 4, 1e-9)
end

function TestDriveDubins:testCloseRowIsABulbRLR()
    -- next row only 4 m away with rho = 5: swing out right, big left loop, back right
    local path = solve(0, 0, 0, 0, 4, math.pi, 5)
    lu.assertEquals(path.type, "RLR")
    lu.assertAlmostEquals(Dubins.length(path), 31.615939871632, 1e-9)   -- value of the original code
end

function TestDriveDubins:testWordsOfTheOriginalCode()
    lu.assertEquals(solve(0, 0, 0, 3, -6, math.pi, 5).type, "LRL")
    lu.assertEquals(solve(0, 0, 0, 20, 5, 1.0, 5).type, "LSL")
    lu.assertEquals(solve(0, 0, 0, -4, 2, -2.0, 5).type, "RLR")
end

function TestDriveDubins:testSampledPathEndsExactlyAtTheGoal()
    local goals = { { 0, 14, math.pi }, { 0, 4, math.pi }, { 3, -6, math.pi }, { 20, 5, 1.0 }, { -4, 2, -2.0 } }
    for _, g in ipairs(goals) do
        local points = Dubins.sampleMany(solve(0, 0, 0, g[1], g[2], g[3], 5), 1)
        local last = points[#points]
        lu.assertAlmostEquals(last.x, g[1], 1e-6)
        lu.assertAlmostEquals(last.y, g[2], 1e-6)
        lu.assertAlmostEquals(angleDiff(last.t, g[3]), 0, 1e-6)
        lu.assertAlmostEquals(points[1].x, 0, 1e-9)
        lu.assertAlmostEquals(points[1].y, 0, 1e-9)
    end
end

function TestDriveDubins:testSamplesAreAtMostOneStepApart()
    local points = Dubins.sampleMany(solve(0, 0, 0, 0, 14, math.pi, 5), 1)
    for i = 2, #points do
        local d = math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].y - points[i - 1].y) ^ 2)
        lu.assertTrue(d <= 1 + 1e-9)
        lu.assertTrue(d >= 0.9)
    end
end

function TestDriveDubins:testSampleOutsideThePathIsNil()
    local path = solve(0, 0, 0, 0, 14, math.pi, 5)
    lu.assertNil(Dubins.sample(path, -1))
    lu.assertNil(Dubins.sample(path, Dubins.length(path) + 1))
end

function TestDriveDubins:testSamplesHaveTheSegmentCurvature()
    -- LSL with rho 5: +1/5 on the arcs, 0 on the straight
    local path = solve(0, 0, 0, 0, 14, math.pi, 5)
    lu.assertAlmostEquals(Dubins.sample(path, 1).curvature, 0.2, 1e-9)
    lu.assertAlmostEquals(Dubins.sample(path, 5 * math.pi / 2 + 2).curvature, 0, 1e-9)
    path = solve(0, 0, 0, 0, -14, math.pi, 5)
    lu.assertAlmostEquals(Dubins.sample(path, 1).curvature, -0.2, 1e-9)
end

function TestDriveDubins:testRestrictedPathTypes()
    local path = solve(0, 0, 0, 0, 4, math.pi, 5, { Dubins.PathType.LSL })
    lu.assertEquals(path.type, "LSL")
end

function TestDriveDubins:testNoRadiusNoSolution()
    lu.assertNil(solve(0, 0, 0, 0, 4, math.pi, 0))
end

function TestDriveDubins:testDefinesNoOtherGlobals()
    lu.assertNil(rawget(_G, "dubins_LSL"))
    lu.assertNil(rawget(_G, "DubinsSolver"))
end
