--[[
Planner: a drivable way from a start to a goal (each with its heading) around the obstacles, through the user's
waypoints in their order (decided by the user 2026-12-08: automatic, the user's waypoints steer it; reversing when
needed, forwards preferred; a gap to the obstacles per challenge). The way is made of the vehicle's own moves: forwards
with the rig's turning radius, backwards with the trailer steered as the driver does it. It comes out as course
sections the driver drives.
]]
local lu = require("luaunit")
local Planner = require("plan.Planner")
local Obstacles = require("world.Obstacles")
local Lab = require("Lab")

local function rect(x0, z0, x1, z1)
    return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } }
end

local function plan(t)
    t.vehicle = t.vehicle or "rig"
    t.obstacles = t.obstacles or {}
    return Planner.plan(t)
end

--- drives the planned way and checks it (Lab with the same obstacles)
local function drive(t, sections)
    return Lab.run({ vehicle = t.vehicle or "rig", sections = sections, obstacles = t.obstacles,
                     start = { x = t.start.x, z = t.start.z, yaw = t.start.yaw } })
end

TestPlanner = {}

function TestPlanner:testInTheOpenStraightOn()
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 40, yaw = 0 } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    lu.assertEquals(#r.sections, 1)
    lu.assertFalse(r.sections[1].reverse)
    lu.assertTrue(r.length < 45, string.format("%.1f m", r.length))
end

function TestPlanner:testRoundAWallAndTheRigDrivesIt()
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 70, yaw = 0 }, gap = 1,
                obstacles = { rect(-12, 30, 12, 36) } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local run = drive(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
    lu.assertTrue(run.metrics.endPosition < 1.5, string.format("%.2f m from the goal", run.metrics.endPosition))
end

function TestPlanner:testInALaneTooNarrowToTurnItBacksUp()
    -- a lane 26 m wide: the rig (10 m radius, 17 m long with its trailer) cannot turn round forwards; it must reverse
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = -15, yaw = math.pi }, gap = 0.5,
                obstacles = { rect(-38, -60, -13, 60), rect(13, -60, 38, 60) } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local backs = false
    for _, s in ipairs(r.sections) do if s.reverse then backs = true end end
    lu.assertTrue(backs, "a reversing move")
    local run = drive(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertFalse(run.metrics.jackknifed)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
end

function TestPlanner:testThroughTheWaypointsInTheirOrder()
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 80, yaw = 0 },
                waypoints = { { x = 20, z = 40 } } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local near = math.huge
    for _, s in ipairs(r.sections) do
        for _, p in ipairs(s.points) do near = math.min(near, math.sqrt((p.x - 20) ^ 2 + (p.z - 40) ^ 2)) end
    end
    lu.assertTrue(near <= 2, string.format("%.1f m from the waypoint", near))
end

function TestPlanner:testNoWayIsSaid()
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 40, yaw = 0 },
                -- the goal walled in all round
                obstacles = { rect(-20, 20, 20, 25), rect(-20, 55, 20, 60), rect(-20, 20, -15, 60), rect(15, 20, 20, 60) },
                maxExpansions = 3000 }
    local r = plan(t)
    lu.assertNil(r.sections)
    lu.assertNotNil(r.reason)
end

function TestPlanner:testTheChopperToo()
    local t = { vehicle = "chopper", start = { x = 0, z = 0, yaw = 0 }, goal = { x = 30, z = 30, yaw = math.pi / 2 } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local run = drive(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertTrue(run.metrics.endPosition < 1.5)
end
