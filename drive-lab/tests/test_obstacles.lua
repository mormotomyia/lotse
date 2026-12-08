--[[
Obstacles: free polygons the user draws (decided 2026-12-08). The planner and the run ask how far a point is from the
nearest obstacle (negative inside one) and whether a vehicle's outline keeps a gap to all of them.
]]
local lu = require("luaunit")
local Obstacles = require("world.Obstacles")

local SQUARE = { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 }, { x = 0, z = 10 } }
-- an L: concave
local L = { { x = 20, z = 0 }, { x = 30, z = 0 }, { x = 30, z = 4 }, { x = 24, z = 4 }, { x = 24, z = 10 }, { x = 20, z = 10 } }

TestObstacles = {}

function TestObstacles:testTheDistanceToThePolygonsNegativeInside()
    local o = Obstacles.new({ SQUARE })
    lu.assertAlmostEquals(o:distance(13, 5), 3, 0.3)
    lu.assertAlmostEquals(o:distance(5, -2), 2, 0.3)
    lu.assertTrue(o:distance(5, 5) < 0, "inside")
    lu.assertTrue(o:distance(200, 200) > 5, "far away: free")
end

function TestObstacles:testConcavePolygonsToo()
    local o = Obstacles.new({ L })
    lu.assertTrue(o:distance(27, 7) > 2.5, "in the notch of the L: free")
    lu.assertTrue(o:distance(22, 8) < 0)
    lu.assertTrue(o:distance(28, 2) < 0)
end

function TestObstacles:testAnOutlineKeepsItsGapOrNot()
    local o = Obstacles.new({ SQUARE })
    -- a 3 m wide box facing +z whose side is 1.5 m from the square
    local box = { x = 13, z = 5, yaw = 0, front = 4, rear = 2, width = 3 }
    lu.assertTrue(o:outlineClear({ box }, 1.0))
    lu.assertFalse(o:outlineClear({ box }, 2.0))
    lu.assertAlmostEquals(o:clearance({ box }), 1.5, 0.3)
    -- across a corner of the square
    local over = { x = 10, z = 10, yaw = math.rad(45), front = 2, rear = 2, width = 2 }
    lu.assertTrue(o:clearance({ over }) < 0)
end

function TestObstacles:testWithoutObstaclesEverythingIsFree()
    local o = Obstacles.new({})
    lu.assertTrue(o:outlineClear({ { x = 0, z = 0, yaw = 0, front = 4, rear = 2, width = 3 } }, 1))
end
