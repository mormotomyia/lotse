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
    return Lab.run({ vehicle = t.vehicle or "rig", tractor = t.tractor, trailer = t.trailer, sections = sections,
                     obstacles = t.obstacles, start = { x = t.start.x, z = t.start.z, yaw = t.start.yaw } })
end

---------------------------------------------------------------------------------------------------------------------
-- features/plan_a_way.feature: stand where the goal says, no snaking

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end

--- how often the way changes from a left to a right bend or back (bends sharper than a 100 m radius, every 2 m)
local function bendChanges(sections)
    local changes = 0
    for _, s in ipairs(sections) do
        local pts, res, acc = s.points, { s.points[1] }, 0
        for i = 2, #pts do
            acc = acc + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].z - pts[i - 1].z) ^ 2)
            if acc >= 2 then table.insert(res, pts[i]); acc = 0 end
        end
        local last = 0
        for i = 3, #res do
            local y1 = math.atan2(res[i - 1].x - res[i - 2].x, res[i - 1].z - res[i - 2].z)
            local y2 = math.atan2(res[i].x - res[i - 1].x, res[i].z - res[i - 1].z)
            local d = normalise(y2 - y1)
            local sign = d > 0.02 and 1 or (d < -0.02 and -1 or 0)
            if sign ~= 0 then
                if last ~= 0 and sign ~= last then changes = changes + 1 end
                last = sign
            end
        end
    end
    return changes
end

local function driveToGoal(t, sections)
    return Lab.run({ vehicle = t.vehicle or "rig", tractor = t.tractor, trailer = t.trailer, sections = sections,
                     obstacles = t.obstacles, goal = t.goal, start = { x = t.start.x, z = t.start.z, yaw = t.start.yaw } })
end

local function assertOnTheGoal(run)
    local g = run.metrics.goal
    lu.assertNotNil(g, "goal metrics")
    lu.assertTrue(g.position <= 0.3, string.format("tractor %.2f m from the goal", g.position))
    lu.assertTrue(g.heading <= 2, string.format("tractor %.1f deg off the goal's heading", g.heading))
    lu.assertTrue(g.trailerHeading <= 3, string.format("trailer %.1f deg off the goal's heading", g.trailerHeading))
end

--- the way goes forwards only
local function assertForwards(r)
    for i, s in ipairs(r.sections) do lu.assertFalse(s.reverse, "section " .. i .. " backwards") end
end

--- the search stopped soon (a planner that takes minutes is of no use in the game)
local function assertQuick(r, most)
    lu.assertTrue(r.expansions <= most, string.format("%d steps of the search > %d", r.expansions, most))
end

--- reverse parking as a driver does it: forwards past the bay, then a short way back into it (asked for 2026-12-08:
--- reversing only as far as needed)
local function assertParksLikeADriver(r)
    lu.assertTrue(r.sections[#r.sections].reverse, "it ends backwards")
    lu.assertTrue(#r.sections >= 2 and not r.sections[#r.sections - 1].reverse, "forwards before it backs in")
    local back = 0
    for _, s in ipairs(r.sections) do
        if s.reverse then
            for i = 2, #s.points do
                back = back + math.sqrt((s.points[i].x - s.points[i - 1].x) ^ 2 + (s.points[i].z - s.points[i - 1].z) ^ 2)
            end
        end
    end
    lu.assertTrue(back <= 40, string.format("%.1f m backwards", back))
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
    assertForwards(r)
    assertQuick(r, 500)
    local run = drive(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
    lu.assertTrue(run.metrics.endPosition < 1.5, string.format("%.2f m from the goal", run.metrics.endPosition))
end

function TestPlanner:testInALane26mWideItTurnsRoundForwards()
    -- the rig (10 m radius) just fits round in a lane 26 m wide
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = -15, yaw = math.pi }, gap = 0.5,
                obstacles = { rect(-38, -60, -13, 60), rect(13, -60, 38, 60) } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    assertForwards(r)
    assertQuick(r, 1000)
    local run = driveToGoal(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
    assertOnTheGoal(run)
end

function TestPlanner:testFacingAWallItBacksUpFirst()
    -- a wall right ahead, the goal behind: no room to turn round forwards; it must back up first
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = -40, yaw = math.pi }, gap = 0.5,
                obstacles = { rect(-40, 6, 40, 10) } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local backs = false
    for _, s in ipairs(r.sections) do if s.reverse then backs = true end end
    lu.assertTrue(backs, "a reversing move")
    assertQuick(r, 1000)
    local run = driveToGoal(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertFalse(run.metrics.jackknifed)
    assertOnTheGoal(run)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
end

function TestPlanner:testThroughTheWaypointsInTheirOrder()
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 80, yaw = 0 },
                waypoints = { { x = 20, z = 40 } } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    assertQuick(r, 500)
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

-- Scenario: A planner plans with the real vehicle's numbers (game_link.feature)
function TestPlanner:testAVehicleByItsNumbers()
    local Vehicles = require("sim.Vehicles")
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 20, z = 30, yaw = 1 }, tractor = "fendt1050", trailer = "cargos750" }
    local named = Planner.plan(t)
    t.tractor, t.trailer = Vehicles.TRACTORS.fendt1050, Vehicles.TRAILERS.cargos750
    lu.assertEquals(Planner.plan(t), named)
    -- a chopper's: its way past a wall is further out with a wider header
    local function past(width)
        local r = Planner.plan({ vehicle = "chopper", chopper = { headerWidth = width }, start = { x = 0, z = 0, yaw = 0 },
                                 goal = { x = 0, z = 60, yaw = 0 }, obstacles = { rect(-1, 28, 1, 32) } })
        local most = 0
        for _, sec in ipairs(r.sections) do for _, p in ipairs(sec.points) do most = math.max(most, math.abs(p.x)) end end
        return most
    end
    lu.assertTrue(past(12) > past(6) + 2)
end

function TestPlanner:testTheRigStandsOnTheGoalStraight()
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 25, z = 60, yaw = 0 } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local run = driveToGoal(t, r.sections)
    lu.assertTrue(run.finished)
    assertOnTheGoal(run)
end

function TestPlanner:testTheUsersRun()
    local t = { start = { x = -35.5, z = -49.4, yaw = -math.rad(15) }, goal = { x = 19, z = 29.9, yaw = 0 }, gap = 1,
                waypoints = { { x = 13.5, z = -18.9 } },
                obstacles = { rect(-16.2, -17.6, -3.8, 21.1) } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local near = math.huge
    for _, s in ipairs(r.sections) do
        for _, p in ipairs(s.points) do near = math.min(near, math.sqrt((p.x - 13.5) ^ 2 + (p.z + 18.9) ^ 2)) end
    end
    lu.assertTrue(near <= 2, string.format("%.1f m from the waypoint", near))
    local run = driveToGoal(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
    assertOnTheGoal(run)
    local n = bendChanges(r.sections)
    lu.assertTrue(n <= 3, string.format("%d changes of bend", n))
end

function TestPlanner:testNoDetoursInTheOpen()
    local t = { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 30, z = 90, yaw = 0 }, waypoints = { { x = 30, z = 40 } } }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    local n = bendChanges(r.sections)
    lu.assertTrue(n <= 2, string.format("%d changes of bend", n))
    lu.assertTrue(r.length <= 1.1 * 100 + 10, string.format("%.1f m", r.length))
end

-- reverse parking (stage 1 of the user's scenarios, 2026-12-08): a bay 5 m wide off a road, the goal facing out of it
-- (the chopper backs in only with its body: its header, 7.5 m wide, stays out on the road)
local function bay()
    return { rect(-25, -32, -2.5, -6), rect(2.5, -32, 25, -6), rect(-2.5, -34, 2.5, -32) }
end

function TestPlanner:testTheRigBacksIntoABay()
    local t = { start = { x = -40, z = 0, yaw = math.pi / 2 }, goal = { x = 0, z = -10, yaw = 0 }, gap = 0.5,
                obstacles = bay() }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    assertParksLikeADriver(r)
    assertQuick(r, 1000)
    local run = driveToGoal(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertFalse(run.metrics.jackknifed)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
    assertOnTheGoal(run)
end

function TestPlanner:testTheChopperBacksIntoABay()
    local t = { vehicle = "chopper", start = { x = -40, z = 0, yaw = math.pi / 2 }, goal = { x = 0, z = -4, yaw = 0 },
                gap = 0.5, obstacles = bay() }
    local r = plan(t)
    lu.assertNotNil(r.sections, r.reason)
    assertParksLikeADriver(r)
    assertQuick(r, 1000)
    local run = driveToGoal(t, r.sections)
    lu.assertTrue(run.finished)
    lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
    assertOnTheGoal(run)
end

---------------------------------------------------------------------------------------------------------------------
-- features/trailers.feature: the user's tractors with his Cargos (the extreme case, the user 2026-12-08: a poor
-- articulation limit and strong self-steering; what it handles, any easier wagon is). The planner and the driver
-- take their limits from the vehicle: the planned way, driven, keeps clear of its joint's limit.

local RIGS = {
    { tractor = "fendt1050", trailer = "cargos750" },
    { tractor = "fendt1050", trailer = "cargos760" },
    { tractor = "axion960", trailer = "cargos760" },
}

local SCENARIOS = {
    Wall = function()
        return { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 70, yaw = 0 }, gap = 1,
                 obstacles = { rect(-12, 30, 12, 36) } }
    end,
    Lane26m = function()
        -- turning round in a lane 26 m wide: forwards if its radius allows, else backing up on the way
        return { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = -15, yaw = math.pi }, gap = 0.5,
                 obstacles = { rect(-38, -60, -13, 60), rect(13, -60, 38, 60) } }
    end,
    Bay = function()
        return { start = { x = -40, z = 0, yaw = math.pi / 2 }, goal = { x = 0, z = -10, yaw = 0 }, gap = 0.5,
                 obstacles = bay() }
    end,
    UsersRun = function()
        return { start = { x = -35.5, z = -49.4, yaw = -math.rad(15) }, goal = { x = 19, z = 29.9, yaw = 0 }, gap = 1,
                 waypoints = { { x = 13.5, z = -18.9 } }, obstacles = { rect(-16.2, -17.6, -3.8, 21.1) } }
    end,
}

TestPlannerRealRigs = {}

for name, scenario in pairs(SCENARIOS) do
    for _, rig in ipairs(RIGS) do
        TestPlannerRealRigs["test" .. name .. "_" .. rig.tractor .. "_" .. rig.trailer] = function()
            local t = scenario()
            t.tractor, t.trailer = rig.tractor, rig.trailer
            local r = plan(t)
            lu.assertNotNil(r.sections, r.reason)
            assertQuick(r, 1500)
            if name == "Bay" then assertParksLikeADriver(r) end
            local run = driveToGoal(t, r.sections)
            lu.assertFalse(run.metrics.jackknifed, "jackknifed")
            lu.assertTrue(run.finished)
            lu.assertTrue(run.metrics.minClearance > 0, string.format("clearance %.2f m", run.metrics.minClearance))
            assertOnTheGoal(run)
        end
    end
end

function TestPlannerRealRigs:testItsLimitsComeFromTheVehicle()
    local Vehicles = require("sim.Vehicles")
    local Driver = require("drive.Driver")
    for _, rig in ipairs({ { tractor = "simple", trailer = "simple" }, RIGS[1], RIGS[2], RIGS[3] }) do
        local name = rig.tractor .. "+" .. rig.trailer
        local L = Planner.limits(rig)
        local v = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, rig)
        -- it plans below the joint's limit, and below what the driver aims at most
        lu.assertTrue(L.maxArticulation <= v.maxArticulation - math.rad(5) + 1e-9, name)
        lu.assertTrue(L.maxArticulation <= Driver.aimLimit(v) + 1e-9, name)
        lu.assertTrue(L.rigRadius >= v.minTurningRadius - 1e-9, name)
        -- round and round on its forwards radius, as fast as the driver drives, the trailer settles below the limit
        v.assumedSpeed = Driver.DEFAULTS.speed * 3.6
        for _ = 1, 2000 do v:step(0.05, { curvature = 1 / L.rigRadius, speed = Driver.DEFAULTS.speed }) end
        local settled = math.abs(v:articulation())
        lu.assertTrue(settled <= L.maxArticulation - math.rad(4),
                string.format("%s: %.1f deg on R %.1f m, plans to %.1f deg", name, math.deg(settled), L.rigRadius,
                        math.deg(L.maxArticulation)))
        -- ... and not much below it: the radius is as tight as that allows
        lu.assertTrue(settled >= L.maxArticulation - math.rad(6), string.format("%s: %.1f deg", name, math.deg(settled)))
        -- backwards its trailer's radius holds it at most there too
        lu.assertTrue(L.trailerRadius > v.drawbarLength, name)
    end
end

---------------------------------------------------------------------------------------------------------------------
-- in time slices (a game frame never waits for a plan): Planner.start, job:step, Planner.plan's tick

local SLICED = {
    -- each kind of work: round a wall; turning where there is little room (searched a second time); backing in (the
    -- rig: its trailer's way); through a waypoint, smoothed; the chopper; no way
    wall = SCENARIOS.Wall,
    lane = SCENARIOS.Lane26m,
    bay = SCENARIOS.Bay,
    usersRun = SCENARIOS.UsersRun,
    chopperBay = function()
        return { vehicle = "chopper", start = { x = -40, z = 0, yaw = math.pi / 2 }, goal = { x = 0, z = -4, yaw = 0 },
                 gap = 0.5, obstacles = bay() }
    end,
    noWay = function()
        return { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 40, yaw = 0 }, maxExpansions = 400,
                 obstacles = { rect(-20, 20, 20, 25), rect(-20, 55, 20, 60), rect(-20, 20, -15, 60), rect(15, 20, 20, 60) } }
    end,
    startBlocked = function()
        return { start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 40, yaw = 0 }, obstacles = { rect(-1, -1, 1, 1) } }
    end,
}

--- steps the job to its end, `units` a slice -> its result, the slices it took, the most units one of them used
local function finish(job, units)
    local slices, most = 0, 0
    repeat
        local done = job:step(units)
        slices, most = slices + 1, math.max(most, job.lastUnits)
        lu.assertTrue(slices < 1e6, "it never ends")
    until done
    return job.result, slices, most
end

TestPlannerSlices = {}

-- Scenario: A way planned in small slices is the way planned in one go
function TestPlannerSlices:testInSlicesItPlansTheSameWay()
    for name, scenario in pairs(SLICED) do
        local whole = Planner.plan(scenario())
        local sliced, slices = finish(Planner.start(scenario()), 200)
        lu.assertEquals(sliced, whole, name)
        lu.assertTrue(name == "startBlocked" or slices > 10, name .. ": " .. slices .. " slices")
    end
end

-- Scenario: A slice does no more than it may
function TestPlannerSlices:testASliceKeepsItsUnits()
    for _, units in ipairs({ 100, 1000 }) do
        local job = Planner.start(SLICED.usersRun())
        local _, slices, most = finish(job, units)
        -- (it stops at the first hand-over past them)
        lu.assertTrue(most < units + Planner.MOST_AT_ONCE, string.format("%.0f units in a slice of %d", most, units))
        lu.assertTrue(slices >= job.units / (units + Planner.MOST_AT_ONCE))
    end
end

function TestPlannerSlices:testTheWorkIsTheSameHoweverItIsSliced()
    local a, b = Planner.start(SLICED.bay()), Planner.start(SLICED.bay())
    finish(a, 100)
    finish(b, 5000)
    lu.assertTrue(a.units > 0)
    lu.assertAlmostEquals(a.units, b.units, 1e-6 * a.units)
end

--- a piece of the work that forgets to hand on shows here, whatever it says it took: the steps of the Lua machine
--- between two hand-overs are counted (no timing: the same on every machine)
function TestPlannerSlices:testNothingRunsOnWithoutHandingOn()
    local every, most, where = 500, 0, nil
    for name, scenario in pairs(SLICED) do
        local since = 0
        jit.off()
        jit.flush()
        debug.sethook(function() since = since + every end, "", every)
        local ok, why = pcall(Planner.plan, scenario(), function()
            if since > most then most, where = since, name end
            since = 0
        end)
        debug.sethook()
        jit.on()
        lu.assertTrue(ok, tostring(why))
        if since > most then most, where = since, name end
    end
    lu.assertTrue(most <= 150000, string.format("%s: %d steps of the Lua machine at once", tostring(where), most))
end

function TestPlannerSlices:testASliceCanBeGivenTimeInstead()
    local now, asked = 0, 0
    local job = Planner.start(SLICED.wall(), { clock = function() now, asked = now + 0.0001, asked + 1 return now end })
    local slices = 0
    repeat
        asked = 0
        local done = job:step(nil, 0.001)
        slices = slices + 1
        -- 1 ms, each look at the clock 0.1 ms later: it looks at most 10 times after it began
        lu.assertTrue(asked <= 12, asked .. " looks at the clock")
    until done
    lu.assertTrue(slices > 5)
    lu.assertEquals(job.result, Planner.plan(SLICED.wall()))
end

-- Scenario: A plan nobody needs any more is dropped
function TestPlannerSlices:testAJobCanBeAbandoned()
    local dropped, kept = Planner.start(SLICED.bay()), Planner.start(SLICED.usersRun())
    for _ = 1, 20 do
        lu.assertFalse(dropped:step(200))
        lu.assertFalse(kept:step(200))
    end
    dropped:abandon()
    lu.assertTrue(dropped.done)
    local units = dropped.units
    lu.assertTrue(dropped:step(200))            -- nothing more to do
    lu.assertEquals(dropped.units, units)
    lu.assertNil(dropped.result)
    -- the others do not notice
    lu.assertEquals((finish(kept, 200)), Planner.plan(SLICED.usersRun()))
end

function TestPlannerSlices:testSeveralPlansAtOnceDoNotMix()
    local jobs = {}
    for name, scenario in pairs(SLICED) do jobs[name] = Planner.start(scenario()) end
    local left = true
    while left do
        left = false
        for _, job in pairs(jobs) do if not job:step(60) then left = true end end
    end
    for name, job in pairs(jobs) do lu.assertEquals(job.result, Planner.plan(SLICED[name]()), name) end
end

--- a planner of its own (team.Rows) hands the time on itself: plan's second argument
function TestPlannerSlices:testItsTickMayYield()
    local co = coroutine.create(function()
        return Planner.plan(SLICED.bay(), function(units) coroutine.yield(units) end)
    end)
    local units, ok, value = 0, nil, nil
    while true do
        ok, value = coroutine.resume(co)
        lu.assertTrue(ok, tostring(value))
        if coroutine.status(co) == "dead" then break end
        units = units + value
    end
    lu.assertTrue(units > 1000)
    lu.assertEquals(value, Planner.plan(SLICED.bay()))
end

function TestPlannerSlices:testAnErrorComesOutOfTheStep()
    local job = Planner.start({ trailer = "no such trailer", start = { x = 0, z = 0 }, goal = { x = 0, z = 40 } })
    lu.assertErrorMsgContains("no such trailer", function() finish(job, 1000) end)
end
