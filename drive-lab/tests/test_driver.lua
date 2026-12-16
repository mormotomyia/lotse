--[[
Driver: drives a course as exactly as the vehicle allows (decided by the user 2026-12-08: "you must be able to drive
it perfectly"). Forwards the vehicle's reference point (tractor: the middle of its rear axle; chopper: the middle of
its front axle) follows the course; backwards with a trailer the trailer's axle follows the course, steered by the
articulation as a driver does it. At a cusp it stops and changes direction. Closed loop with the lab's vehicles.
]]
local lu = require("luaunit")
local Vehicles = require("sim.Vehicles")
local Course = require("drive.Course")
local Driver = require("drive.Driver")

local DT = 0.05

--- drives the course; per section the worst distance of the point that should be on it, the worst articulation
local function run(vehicle, course, seconds, opts)
    local d = Driver.new(vehicle, course, opts)
    local worst, worstArt, maxSpeed, t = {}, 0, 0, 0
    local hints = {}        -- where on each section it was: a course may come back over itself
    while t < (seconds or 300) and not d:isFinished() do
        local state = { pose = vehicle:pose(), trailer = vehicle.trailerPose and vehicle:trailerPose() or nil }
        local cmd = d:update(DT, state)
        vehicle:step(DT, cmd)
        t = t + DT
        local i = d:sectionIndex()
        local sec = course.sections[i]
        if sec then
            local p = (sec.reverse and vehicle.trailerPose) and vehicle:trailerPose() or vehicle:pose()
            local q = Course.project(sec, p.x, p.z, hints[i] or 1)
            hints[i] = q.index
            -- only once it is on its way along the section (not the very start of a cusp, not before its start)
            if q.s > 1 and q.s < sec.length - 0.5 then
                worst[i] = math.max(worst[i] or 0, math.abs(q.lateral))
            end
        end
        if vehicle.articulation then worstArt = math.max(worstArt, math.abs(vehicle:articulation())) end
        maxSpeed = math.max(maxSpeed, math.abs(vehicle.speed))
    end
    return { finished = d:isFinished(), worst = worst, art = math.deg(worstArt), time = t, maxSpeed = maxSpeed }
end

local function arc(cx, cz, r, a0, a1, step)
    local pts = {}
    local n = math.ceil(math.abs(a1 - a0) / math.rad(step or 2))
    for k = 0, n do
        local a = a0 + (a1 - a0) * k / n
        table.insert(pts, { x = cx + r * math.sin(a), z = cz + r * math.cos(a) })
    end
    return pts
end

TestDriver = {}

function TestDriver:testAWayThatComesBackOverItsOwnStart()
    -- as a planned way may do: north, round a loop, back south right over where it started (asked for by the user's run
    -- 2026-12-08: the driver must follow the way from its start, not jump to its end)
    local Dubins = require("plan.Dubins")
    local pts = { { x = 0, z = 0 }, { x = 0, z = 5 } }
    local path = Dubins.solve({ x = 0, y = 5, t = math.pi / 2 }, { x = 0, y = 10, t = -math.pi / 2 }, 12)
    for i, q in ipairs(Dubins.sampleMany(path, 0.5)) do
        if i > 1 then table.insert(pts, { x = q.x, z = q.y }) end
    end
    table.insert(pts, { x = 0, z = -15 })
    local rig = Vehicles.rig({ x = 0, z = -0.5, yaw = 0 })    -- stopped a little short, as after a cusp
    local c = Course.new({ { points = pts } })
    local r = run(rig, c)
    lu.assertTrue(r.finished)
    lu.assertTrue(r.worst[1] <= 0.5, string.format("%.2f m", r.worst[1]))
    lu.assertTrue(r.art < 50, string.format("articulation %.0f deg", r.art))
    lu.assertAlmostEquals(rig.z, -15, 0.3, "stops at the end")
end

function TestDriver:testStraightOnTheLine()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local c = Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 60 } } } })
    local r = run(rig, c)
    lu.assertTrue(r.finished)
    lu.assertTrue(r.worst[1] <= 0.05, string.format("%.2f m", r.worst[1]))
    lu.assertAlmostEquals(rig.z, 60, 0.3, "stops at the end")
end

function TestDriver:testStartingBesideTheCourseItGetsOntoItWithoutOvershooting()
    local rig = Vehicles.rig({ x = 1.5, z = 0, yaw = 0 })
    local c = Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 80 } } } })
    local d = Driver.new(rig, c)
    local crossed, overshoot = false, 0
    for _ = 1, 30 / DT do
        rig:step(DT, d:update(DT, { pose = rig:pose(), trailer = rig:trailerPose() }))
        if rig.x < 0 then crossed = true; overshoot = math.max(overshoot, -rig.x) end
    end
    lu.assertTrue(math.abs(rig.x) < 0.1, string.format("on the course after 30 s: %.2f m", rig.x))
    lu.assertTrue(overshoot < 0.3, string.format("overshoot %.2f m", overshoot))
end

function TestDriver:testRoundACircleItStaysOnTheCourse()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = math.rad(90) })
    -- a left turn of radius 20 from facing +x: centre at (0, -20)... facing +x the left is -z
    local c = Course.new({ { points = arc(0, -20, 20, 0, math.rad(180)) } })
    lu.assertAlmostEquals(c.sections[1].points[1].yaw, math.rad(90), 0.05)
    local r = run(rig, c)
    lu.assertTrue(r.finished)
    lu.assertTrue(r.worst[1] <= 0.15, string.format("%.2f m off the circle", r.worst[1]))
end

function TestDriver:testAnSCurve()
    local pts = arc(15, 0, 15, math.rad(-90), math.rad(0))         -- from (0, 0) facing +z, right turn
    for _, p in ipairs(arc(15, 30, 15, math.rad(180), math.rad(90))) do table.insert(pts, p) end   -- then left
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local c = Course.new({ { points = pts } })
    local r = run(rig, c)
    lu.assertTrue(r.finished)
    lu.assertTrue(r.worst[1] <= 0.3, string.format("%.2f m", r.worst[1]))
end

function TestDriver:testBackingUpStraightTheTrailerStaysOnTheLine()
    local rig = Vehicles.rig({ x = 0, z = 7.5, yaw = 0 })          -- the trailer's axle at (0, 0)
    local c = Course.new({ { reverse = true, points = { { x = 0, z = 0 }, { x = 0, z = -30 } } } })
    local r = run(rig, c)
    lu.assertTrue(r.finished)
    lu.assertTrue(r.worst[1] <= 0.2, string.format("trailer %.2f m off", r.worst[1]))
    lu.assertTrue(r.art <= 15, string.format("articulation %.0f deg", r.art))
    lu.assertAlmostEquals(rig:trailerPose().z, -30, 0.5)
    lu.assertTrue(r.maxSpeed <= 10 / 3.6 + 1e-6, "backing up at most 10 km/h")
end

function TestDriver:testBackingUpRoundABendTheTrailerFollowsIt()
    -- the trailer backs from (0, 0) travelling -z round a right bend of radius 15 (in its direction of travel)
    local rig = Vehicles.rig({ x = 0, z = 7.5, yaw = 0 })
    local pts = arc(-15, 0, 15, math.rad(90), math.rad(180))         -- from (0, 0) going -z, bending to -x
    table.insert(pts, { x = -25, z = -15 })
    local c = Course.new({ { reverse = true, points = pts } })
    local r = run(rig, c)
    lu.assertTrue(r.finished)
    lu.assertFalse(rig:isJackknifed())
    lu.assertTrue(r.worst[1] <= 0.5, string.format("trailer %.2f m off the bend", r.worst[1]))
end

function TestDriver:testForwardsThenBackAtACusp()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local c = Course.new({
        { points = { { x = 0, z = 0 }, { x = 0, z = 30 } } },
        { reverse = true, points = { { x = 0, z = 30 - 7.5 }, { x = 0, z = 5 } } },   -- the trailer backs
    })
    local r = run(rig, c)
    lu.assertTrue(r.finished)
    lu.assertTrue(r.worst[1] <= 0.1 and r.worst[2] <= 0.2,
            string.format("%.2f / %.2f m", r.worst[1] or -1, r.worst[2] or -1))
    lu.assertAlmostEquals(rig:trailerPose().z, 5, 0.5)
end

function TestDriver:testTheChopperFollowsACircleWithItsFrontAxle()
    local h = Vehicles.chopper({ x = 0, z = 0, yaw = math.rad(90) })
    local c = Course.new({ { points = arc(0, -25, 25, 0, math.rad(180)) } })
    local r = run(h, c)
    lu.assertTrue(r.finished)
    lu.assertTrue(r.worst[1] <= 0.15, string.format("%.2f m", r.worst[1]))
end

--- drives a one-section course at `speed` with frames of dt s -> the worst distance off the course between s = from and to
local function worstBetween(vehicle, course, dt, speed, from, to)
    local d = Driver.new(vehicle, course, { speed = speed })
    local sec, worst, t, hint = course.sections[1], 0, 0, 1
    while t < 120 and not d:isFinished() do
        vehicle:step(dt, d:update(dt, { pose = vehicle:pose() }))
        t = t + dt
        local q = Course.project(sec, vehicle.x, vehicle.z, hint, 8)
        hint = q.index
        if q.s >= from and q.s <= to then worst = math.max(worst, math.abs(q.lateral)) end
    end
    return worst
end

--- a bend hardly wider than the chopper's tightest (8.2 m, it turns 8 m): it steers by the course's heading where it is, not
--- by the piece between two of its points, whose heading jumps at every point: by that it wanted more than its steering has
--- every other moment and less in between, turned too little on the whole and drifted out, at a higher frame rate further
--- (0.07 m at 20 frames a second, 0.09 at 60; features/crew_in_game.feature, a field with nothing cut)
function TestDriver:testTheChopperHoldsABendAsTightAsItTurnsAtAnyFrameRate()
    local pts = {}
    for _, p in ipairs(arc(8.2, 0, 8.2, math.rad(-90), math.rad(90), 1)) do pts[#pts + 1] = p end
    local c = Course.new({ { points = pts } })
    for _, fps in ipairs({ 20, 30, 60, 144 }) do
        -- (it sets off steered for the bend, as it stands at a corner before it goes round)
        local h = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
        h.steering = math.atan(h.wheelbase / 8.2)
        local worst = worstBetween(h, c, 1 / fps, 2, 0, c.length - 1)
        lu.assertTrue(worst <= 0.02, string.format("%d frames a second: %.3f m off the bend", fps, worst))
    end
end

--- a section with lead = 0 (the chopper's bend through the maize, team.Rows): it steers for the curvature where it is, not
--- 0.5 s ahead: the course's curvature changes over 3 m there (the circle through its points 1.5 m each way), slowly enough for
--- its steering; steering ahead it came out of the bend under-turned and 0.2 m beyond its line, its header off its strip
function TestDriver:testOutOfABendWithNoLeadTheChopperIsOnItsLine()
    local pts = { { x = 0, z = -0.5 } }
    for _, p in ipairs(arc(8.2, 0, 8.2, math.rad(-90), 0, 1)) do pts[#pts + 1] = p end
    pts[#pts + 1] = { x = 40, z = 8.2 }
    local c = Course.new({ { points = pts } })
    c.sections[1].lead = 0
    local along = 0.5 + 8.2 * math.pi / 2
    for _, fps in ipairs({ 20, 30, 60, 144 }) do
        local h = Vehicles.chopper({ x = 0, z = -0.5, yaw = 0 })
        local worst = worstBetween(h, c, 1 / fps, 2, along, c.length - 1)
        lu.assertTrue(worst <= 0.05, string.format("%d frames a second: %.3f m off its line out of the bend", fps, worst))
    end
end

function TestDriver:testItSlowsDownForCurvesAndForTheEnd()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = math.rad(90) })
    local c = Course.new({ { points = arc(0, -10, 10, 0, math.rad(180)) } })
    local r = run(rig, c, 300, { speed = 8, lateralAcceleration = 1.0 })
    lu.assertTrue(r.maxSpeed <= math.sqrt(1.0 * 10) + 0.3, string.format("%.1f m/s on a 10 m circle", r.maxSpeed))
end

---------------------------------------------------------------------------------------------------------------------
-- features/trailers.feature: the user's tractors with his Cargos (the extreme case: a poor articulation limit, long
-- wagons). Backing up, the driver aims below the vehicle's own joint limit.

local RIGS = {
    { tractor = "fendt1050", trailer = "cargos750" },
    { tractor = "fendt1050", trailer = "cargos760" },
    { tractor = "axion960", trailer = "cargos760" },
}

--- the rig with its trailer's axle (pivot) at (0, 0), facing +z
local function realRig(r)
    local probe = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, r)
    return Vehicles.rig({ x = 0, z = probe.hitchOffset + probe.drawbarLength, yaw = 0 }, r)
end

TestDriverRealRigs = {}

for _, r in ipairs(RIGS) do
    local suffix = "_" .. r.tractor .. "_" .. r.trailer

    TestDriverRealRigs["testBackingUpStraight" .. suffix] = function()
        local rig = realRig(r)
        local c = Course.new({ { reverse = true, points = { { x = 0, z = 0 }, { x = 0, z = -30 } } } })
        local res = run(rig, c)
        lu.assertTrue(res.finished)
        lu.assertFalse(rig:isJackknifed())
        lu.assertTrue(res.worst[1] <= 0.2, string.format("trailer %.2f m off", res.worst[1]))
        lu.assertTrue(res.art <= 15, string.format("articulation %.0f deg", res.art))
        lu.assertAlmostEquals(rig:trailerPose().z, -30, 0.5)
    end

    TestDriverRealRigs["testBackingUpRoundAnR15Bend" .. suffix] = function()
        local rig = realRig(r)
        local pts = arc(-15, 0, 15, math.rad(90), math.rad(180))
        table.insert(pts, { x = -25, z = -15 })
        local c = Course.new({ { reverse = true, points = pts } })
        local res = run(rig, c)
        lu.assertTrue(res.finished)
        lu.assertFalse(rig:isJackknifed(), string.format("jackknifed at %.0f deg", res.art))
        lu.assertTrue(math.rad(res.art) < rig.maxArticulation - math.rad(5),
                string.format("articulation %.0f deg, the joint's limit %.0f deg", res.art, math.deg(rig.maxArticulation)))
        lu.assertTrue(res.worst[1] <= 0.5, string.format("trailer %.2f m off the bend", res.worst[1]))
    end
end

function TestDriverRealRigs:testBackingTooTightABendItStaysBelowTheJointsLimit()
    -- a wagon whose joint allows only 35 degrees (only other data): round a bend too tight for it the driver folds
    -- the rig no further than its own limit allows, it does not jackknife
    for _, limit in ipairs({ 35, 45 }) do
        local rig = realRig({ tractor = "axion960", trailer = "cargos760", maxArticulation = math.rad(limit) })
        local pts = arc(-10, 0, 10, math.rad(90), math.rad(180))
        table.insert(pts, { x = -20, z = -10 })
        local res = run(rig, Course.new({ { reverse = true, points = pts } }))
        lu.assertFalse(rig:isJackknifed(), string.format("limit %d deg: jackknifed", limit))
        lu.assertTrue(res.finished)
        lu.assertTrue(res.art <= limit - 4, string.format("articulation %.1f deg, the limit %d deg", res.art, limit))
    end
end

---------------------------------------------------------------------------------------------------------------------
-- features/following.feature: Traffic gives each driver a speed cap (rule A); the driver keeps to it

TestDriverSpeedCap = {}

function TestDriverSpeedCap:testItDrivesNoFasterThanTheCapAndStopsForACapOfZero()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local c = Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 300 } } } })
    local d = Driver.new(rig, c, { speed = 5 })
    local t, prev, hardest = 0, 0, 0
    while t < 40 do
        local cap = t >= 10 and (t < 20 and 2 or 0) or nil
        local cmd = d:update(DT, { pose = rig:pose(), trailer = rig:trailerPose(), speedCap = cap })
        if cap then
            lu.assertTrue(cmd.speed <= cap + 1e-9, string.format("t=%.2f: %.2f m/s > cap %.2f", t, cmd.speed, cap))
        end
        rig:step(DT, cmd)
        hardest = math.max(hardest, (prev - rig.speed) / DT)
        prev = rig.speed
        t = t + DT
        if t > 9.9 and t < 10 then lu.assertAlmostEquals(rig.speed, 5, 0.05) end
        if t > 18 and t < 20 then lu.assertAlmostEquals(rig.speed, 2, 0.01) end
    end
    lu.assertTrue(rig.speed < 0.01, "a cap of 0 stops it")
    lu.assertFalse(d:isFinished(), "standing on the way, not at its end")
    lu.assertTrue(hardest <= rig.deceleration + 1e-6, "never beyond the vehicle's deceleration")
end

function TestDriverSpeedCap:testWithoutACapNothingChanges()
    local function drive(cap)
        local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
        local c = Course.new({ { points = arc(0, -20, 20, 0, math.rad(180)) } })
        local d = Driver.new(rig, c, { speed = 4 })
        for _ = 1, 400 do
            rig:step(DT, d:update(DT, { pose = rig:pose(), trailer = rig:trailerPose(), speedCap = cap }))
        end
        return rig.x, rig.z
    end
    local x1, z1 = drive(nil)
    local x2, z2 = drive(100)
    lu.assertAlmostEquals(x1, x2, 1e-9)
    lu.assertAlmostEquals(z1, z2, 1e-9)
end

function TestDriverSpeedCap:testTheSpeedProfileIsPrecomputedAndAsBefore()
    -- per frame only constant work (the user, 2026-12-08: 50 vehicles at once): the speed for curves and the end of
    -- the section comes from a profile worked out once per section; it is the same as looking over every point ahead
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local pts = arc(0, -15, 15, 0, math.rad(150))
    for i = 1, 40 do table.insert(pts, { x = pts[#pts].x + 1, z = pts[#pts].z }) end
    local c = Course.new({ { points = pts } })
    local d = Driver.new(rig, c, { speed = 6, lateralAcceleration = 1.2, deceleration = 1.0 })
    local sec = c.sections[1]
    local function reference(s, vMax)
        local v = vMax
        for _, p in ipairs(sec.points) do
            if p.s >= s and math.abs(p.curvature) > 1e-6 then
                v = math.min(v, math.sqrt(1.2 / math.abs(p.curvature) + 2 * 1.0 * (p.s - s)))
            end
        end
        local remaining = math.max(0, sec.length - s - d.endTolerance)
        v = math.min(v, math.sqrt(2 * 1.0 * remaining))
        return math.max(v, remaining > 0.5 and d.creepSpeed or 0)
    end
    for s = 0, sec.length, 0.37 do
        lu.assertAlmostEquals(d:speedAt(sec, s, 6), reference(s, 6), 1e-6)
    end
end

function TestDriverSpeedCap:testTheProfilesOfANewCourseCanBeWorkedOutBeforehand()
    -- a course it will drive (a tour's leg, planned beforehand): its profiles worked out beforehand too (tick: once
    -- per point, a planner in time slices may yield there), so the frame that starts it does not; they are the same
    -- as worked out on the way
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local first = Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 50 } } } })
    local pts = arc(0, -15, 15, 0, math.rad(150))
    local nextLeg = Course.new({ { points = pts }, { reverse = true, points = { pts[#pts], { x = pts[#pts].x - 20,
                                                                                   z = pts[#pts].z } } } })
    local d = Driver.new(rig, first, { speed = 6, reverseSpeed = 2 })
    local fresh = Driver.new(rig, nextLeg, { speed = 6, reverseSpeed = 2 })
    d:update(DT, { pose = rig:pose(), trailer = rig:trailerPose() })      -- (driving its first leg)
    lu.assertNotNil(d.profiles[first.sections[1]])
    local ticks = 0
    d:prepareProfiles(nextLeg, function() ticks = ticks + 1 end)
    lu.assertTrue(ticks >= #nextLeg.sections[1].points, "ticks once per point: " .. ticks)
    d:setCourse(nextLeg)
    local worked = 0
    local profileOf = Driver.profileOf
    for i, sec in ipairs(nextLeg.sections) do
        local vMax = sec.reverse and 2 or 6
        lu.assertEquals(d:profileOf(sec, vMax), fresh:profileOf(sec, vMax), "section " .. i)
    end
    -- nothing left to work out when it drives the new leg
    d.profileOf = function(self, sec, vMax)
        if not (self.profiles and self.profiles[sec] and self.profiles[sec][vMax]) then worked = worked + 1 end
        return profileOf(self, sec, vMax)
    end
    d:update(DT, { pose = rig:pose(), trailer = rig:trailerPose() })
    lu.assertEquals(worked, 0)
    -- the old course's profiles are let go
    lu.assertNil(d.profiles[first.sections[1]])
end

function TestDriver:testAWayThatHasBecomeShorterWhereItStands()
    -- its way is cut off where it stands and goes on otherwise: it drives on from there
    local Driver, Course, Vehicles = require("drive.Driver"), require("drive.Course"), require("sim.Vehicles")
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local driver = Driver.new(rig, Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 200 } } } }), { speed = 5 })
    for _ = 1, 400 do rig:step(0.05, driver:update(0.05, { pose = rig:pose(), trailer = rig:trailerPose() })) end
    while rig.speed > 0.01 do rig:step(0.05, driver:update(0.05, { pose = rig:pose(), trailer = rig:trailerPose(), speedCap = 0 })) end
    driver:extend(Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = rig.z } } },
                               { points = { { x = 0, z = rig.z }, { x = 0, z = rig.z + 60 } } } }))
    for _ = 1, 600 do rig:step(0.05, driver:update(0.05, { pose = rig:pose(), trailer = rig:trailerPose() })) end
    lu.assertTrue(driver:isFinished())
    lu.assertTrue(math.abs(rig.x) < 0.2)
end

-- Scenario: An empty unloader still on the field at the end of an order
function TestDriver:testAWayOnFromWhereItWasFinishedIsDrivenFromItsStart()
    -- (an unloader beside its chopper is finished where it stands when the chopper is at its end; its way off the field then
    -- goes on from there: south, round, and back north 25 m beside where it came. It must not take up its old place on the
    -- new section: it drove in circles there, notes/status.md 2026-12-15)
    local Dubins = require("plan.Dubins")
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = math.pi }, { tractor = "fendt1050", trailer = "cargos750" })
    local driver = Driver.new(rig, Course.new({ { points = { { x = 0, z = 400 }, { x = 0, z = 0 } } } }), { speed = 5 })
    for _ = 1, 20 do rig:step(DT, driver:update(DT, { pose = rig:pose(), trailer = rig:trailerPose(), speedCap = 0 })) end
    driver:finish()
    lu.assertTrue(driver:isFinished())
    local pts = { { x = 0, z = 0 }, { x = 0, z = -20 } }
    local path = Dubins.solve({ x = 0, y = -20, t = -math.pi / 2 }, { x = -25, y = -20, t = math.pi / 2 }, 12.5)
    for i, q in ipairs(Dubins.sampleMany(path, 0.5)) do if i > 1 then pts[#pts + 1] = { x = q.x, z = q.y } end end
    pts[#pts + 1] = { x = -25, z = 80 }
    driver:extend(Course.new({ { points = { { x = 0, z = 400 }, { x = 0, z = 0 } } }, { points = pts } }))
    lu.assertFalse(driver:isFinished())
    local t = 0
    while t < 120 and not driver:isFinished() do
        rig:step(DT, driver:update(DT, { pose = rig:pose(), trailer = rig:trailerPose() }))
        t = t + DT
    end
    lu.assertTrue(driver:isFinished(), string.format("at %.1f, %.1f after %.0f s", rig.x, rig.z, t))
    lu.assertAlmostEquals(rig.x, -25, 0.5)
    lu.assertAlmostEquals(rig.z, 80, 1)
end
