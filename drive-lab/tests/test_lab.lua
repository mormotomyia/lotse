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
            lu.assertEquals(#s.preview.forward[1], 3, "tractor, trailer, drawbar")
            lu.assertEquals(#s.preview.forward[1][1], 8, "4 corners x, z")
            lu.assertNotNil(s.preview.backwardJackknifes, "whether the backwards preview ends jackknifing")
        end
    end
    lu.assertTrue(withPreview > 3)
end

function TestLab:testBackwardsWithATrailerTheSweptPathBendsMoreThanWithout()
    -- steering held at a curve: backing up, the trailer folds away; the swept path shows it
    local p = Lab.sweptPath({ vehicle = "rig", pose = { x = 0, z = 0, yaw = 0, articulation = 0 }, curvature = 1 / 12 },
            -1, 12, 1)
    local last = p[#p]
    -- the trailer's box (second) turns away against the tractor's (first), soon so far that it would jackknife
    lu.assertTrue(#p >= 3)
    local a, b = last[1], last[2]
    local ya = math.atan2(a[1] - a[7], a[2] - a[8])
    local yb = math.atan2(b[1] - b[7], b[2] - b[8])
    lu.assertTrue(math.abs(math.atan2(math.sin(ya - yb), math.cos(ya - yb))) > math.rad(30))
end

function TestLab:testTheSweptPathEndsWhereTheRigWouldJackknife()
    -- backing with the steering held, the trailer folds further and further; beyond jackknifing a real rig stops (the
    -- user saw the preview swing the trailer round through the tractor, 2026-12-08)
    local p = Lab.sweptPath({ vehicle = "rig", pose = { x = 0, z = 0, yaw = 0, articulation = math.rad(45) },
                              curvature = 0 }, -1, 15, 1)
    lu.assertTrue(p.jackknifed, "it says so")
    lu.assertTrue(#p < 15, string.format("%d steps", #p))
    -- every step shown: the trailer's box turned at most 60 degrees against the tractor's
    for _, step in ipairs(p) do
        local a, b = step[1], step[2]
        local ya = math.atan2(a[1] - a[7], a[2] - a[8])    -- front left corner minus rear left corner
        local yb = math.atan2(b[1] - b[7], b[2] - b[8])
        local d = math.abs(math.atan2(math.sin(ya - yb), math.cos(ya - yb)))
        lu.assertTrue(d <= math.rad(60) + 1e-6, string.format("%.0f deg", math.deg(d)))
    end
    local ok = Lab.sweptPath({ vehicle = "rig", pose = { x = 0, z = 0, yaw = 0, articulation = 0 }, curvature = 0 },
            -1, 15, 1)
    lu.assertFalse(ok.jackknifed == true)
    lu.assertEquals(#ok, 15)
end

function TestLab:testEveryMomentShowsTheSteeringAngle()
    -- asked for by the user (2026-12-08): "I need to know what the wheel orientation is"
    local c = { vehicle = "rig", sections = { { points = {} } } }
    for a = 0, 180, 5 do
        table.insert(c.sections[1].points, { x = 20 - 20 * math.cos(math.rad(a)), z = 20 * math.sin(math.rad(a)) })
    end
    local r = Lab.run(c)
    local mid = r.samples[math.floor(#r.samples / 2)]
    lu.assertNotNil(mid.steering)
    -- a circle of 20 m round: the front wheels turned atan(wheelbase / 20), to the left (+x of +z: left)
    lu.assertAlmostEquals(mid.steering, math.atan(3 / 20), math.rad(2))
    local ch = Lab.run({ vehicle = "chopper", sections = c.sections })
    lu.assertNotNil(ch.samples[math.floor(#ch.samples / 2)].steering, "the chopper's rear wheels")
end

function TestLab:testAChallengeNamesItsTrailer()
    -- the user's Claas Cargos 750 (2026-12-08): its axles and their angles go to the page
    local c = straight(false)
    c.trailer = "cargos750"
    c.sections[1].points = { { x = 0, z = 0 }, { x = 0, z = 10 }, { x = 20, z = 30 } }
    c.roundCorners = 12
    local r = Lab.run(c)
    lu.assertTrue(r.finished)
    lu.assertEquals(#r.dims.trailerAxles, 2, "where its axles are")
    lu.assertAlmostEquals(r.dims.drawbarLength, (6.206 ^ 2 + 7.734 ^ 2) / (6.206 + 7.734), 1e-9)
    local turned = false
    for _, smp in ipairs(r.samples) do
        lu.assertEquals(#smp.axles, 2)
        if math.abs(smp.axles[2]) > math.rad(2) then turned = true end
    end
    lu.assertTrue(turned, "its rear axle steers in the bend")
    -- backwards first: the tractor ahead of the trailer's pivot
    local b = straight(true)
    b.trailer = "cargos760"
    local rb = Lab.run(b)
    lu.assertAlmostEquals(rb.samples[1].z - rb.samples[1].tz, 1.5 + rb.dims.drawbarLength, 0.01)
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

---------------------------------------------------------------------------------------------------------------------
-- several vehicles at once (stage 2, features/following.feature): Lab.runMany moves them all in the same time steps,
-- records each as Lab.run does and checks rule A on its own

TestLabMany = {}

local function twoOnAStraight()
    return { vehicles = {
        { name = "A", vehicle = "rig", sections = { { points = { { x = 0, z = 0 }, { x = 0, z = 60 } } } }, speed = 3 },
        { name = "B", vehicle = "chopper", sections = { { points = { { x = 0, z = -30 }, { x = 0, z = 30 } } } },
          speed = 4, startDelay = 2 } }, maxTime = 120 }
end

function TestLabMany:testEveryVehicleIsRecordedAtTheSameMoments()
    local r = Lab.runMany(twoOnAStraight())
    lu.assertTrue(r.passed, table.concat(r.failures, "; "))
    lu.assertTrue(r.finished)
    lu.assertEquals(#r.vehicles, 2)
    local a, b = r.vehicles[1], r.vehicles[2]
    lu.assertEquals(a.name, "A")
    lu.assertEquals(b.vehicle, "chopper")
    lu.assertEquals(#a.samples, #b.samples)
    for i, s in ipairs(a.samples) do
        lu.assertEquals(s.t, b.samples[i].t)
    end
    lu.assertNotNil(a.samples[1].tx, "the trailer")
    lu.assertNotNil(b.dims.headerWidth)
    lu.assertNotNil(a.course.sections[1].points)
    lu.assertNotNil(b.metrics.minGapMargin)
    lu.assertNotNil(r.metrics.minGapMargin)
    -- B's samples: gap, the gap rule A asks, who is ahead, its level
    local s = b.samples[1]
    lu.assertEquals(s.ahead, 1)
    lu.assertAlmostEquals(s.requiredGap, 5, 1e-9, "standing")
    lu.assertAlmostEquals(s.gap, (0 - 13) - (-30 + 4), 0.15)
    lu.assertNotNil(s.level)
    lu.assertNil(a.samples[1].gap, "nobody ahead of A")
    -- B waited for its startDelay
    for _, q in ipairs(b.samples) do
        if q.t < 2 then lu.assertEquals(q.speed, 0) end
    end
end

function TestLabMany:testTouchingAnotherVehicleFails()
    local c = twoOnAStraight()
    c.vehicles[2].sections[1].points = { { x = 0, z = -14 }, { x = 0, z = 40 } }   -- its header in A's trailer
    local r = Lab.runMany(c, { traffic = false })
    lu.assertFalse(r.passed)
    lu.assertStrContains(table.concat(r.failures, "; "), "vehicle B touched A at t=")
end

function TestLabMany:testTheCommandLineRunsSeveralVehicles()
    local Json = require("Json")
    local path = os.tmpname()
    if package.config:sub(1, 1) == "\\" and path:sub(1, 1) == "\\" then
        path = (os.getenv("TEMP") or ".") .. path
    end
    local f = assert(io.open(path, "wb"))
    f:write(Json.encode(twoOnAStraight()))
    f:close()
    local exe = (os.getenv("LOCALAPPDATA") or "") .. "/Programs/LuaJIT/bin/luajit.exe"
    local probe = io.open(exe, "rb")
    if probe then probe:close() else exe = "luajit" end
    local cmd = '"' .. exe .. '" "' .. LAB .. '/run.lua" "' .. path .. '"'
    if package.config:sub(1, 1) == "\\" then cmd = '"' .. cmd .. '"' end
    local pipe = io.popen(cmd)
    local out = pipe:read("*a")
    pipe:close()
    os.remove(path)
    local r = Json.decode(out)
    lu.assertNil(r.error, r.error)
    lu.assertEquals(#r.vehicles, 2)
    lu.assertTrue(#r.vehicles[2].course.sections[1].points > 10)
    lu.assertEquals(r.vehicles[2].samples[1].ahead, 1)
    lu.assertNotNil(r.metrics.minGapMargin)
    lu.assertNotNil(r.metrics.breaches)
end

---------------------------------------------------------------------------------------------------------------------
-- deadlocks (the user, 2026-12-12: long waits at a crossing everyone wants through are no fault of the driving; a
-- limit like "no one waits 2 minutes" was made up, not one of the user's rules). A deadlock is a circle of waits,
-- or a vehicle that stands on its way until the end; long stands are only reported.

TestLabDeadlocks = {}

local function stand(vehicle, from, to, waitsFor, still)
    return { vehicle = vehicle, from = from, to = to, waitsForName = waitsFor, still = still or false }
end

function TestLabDeadlocks:testALongWaitForSomeoneWhoDrivesOnIsNoDeadlock()
    local d, long = Lab.findDeadlocks({ stand("A", 100, 300, "B"), stand("B", 120, 140, "C") }, 1200)
    lu.assertEquals(#d, 0)
    lu.assertEquals(#long, 1, "reported as a long stand")
end

function TestLabDeadlocks:testACircleOfWaitsIsADeadlock()
    local d = Lab.findDeadlocks({ stand("A", 100, 400, "B"), stand("B", 110, 420, "C"), stand("C", 105, 410, "A") }, 1200)
    lu.assertEquals(#d, 3, "all three of the circle")
end

function TestLabDeadlocks:testStandingUntilTheEndIsADeadlock()
    local d = Lab.findDeadlocks({ stand("A", 900, 1200, "B", true) }, 1200)
    lu.assertEquals(#d, 1)
end

function TestLabDeadlocks:testAShortStandAtTheEndIsNot()
    local d = Lab.findDeadlocks({ stand("A", 1150, 1200, "B", true) }, 1200)
    lu.assertEquals(#d, 0, "it has only just stopped")
end

function TestLabDeadlocks:testACircleThatResolvesSoonIsNoDeadlock()
    -- the silo corridor 2026-12-12: G 15 and G 17 waited for each other 68 s, then it resolved (G 15 stood 122 s)
    local d = Lab.findDeadlocks({ stand("G 15", 147, 270, "G 17"), stand("G 17", 186, 255, "G 15") }, 400)
    lu.assertEquals(#d, 0)
end
