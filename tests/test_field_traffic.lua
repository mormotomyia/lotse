--[[
FieldTraffic: one place hands out the room on the field (decided by the user, 2026-12-06), in one order of priority
(chopper > full unloader to the silo > unloader at the pipe > called unloader > unloader going to park). A vehicle
only drives into room it got; one that stands in the way of a higher one gets out of its way; vehicles that wait for
each other in a circle: the lowest priority gets out of the way. features/field_traffic.feature has the behaviour.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/PathFollower.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/FieldTraffic.lua")

local R = FieldTraffic.RANK

local function pose(x, z, dirX, dirZ, speed)
    return { x = x, z = z, dirX = dirX, dirZ = dirZ, speed = speed or 0 }
end

--- a command to drive straight ahead (or back) at `speed`
local function ahead(speed, back)
    return { localX = 0, localZ = back and -5 or 5, speed = speed, moveForwards = not back, allowedToDrive = true }
end

local STOP = { localX = 0, localZ = 1, speed = 0, moveForwards = true, allowedToDrive = false }

local function unloader(id, rank, p, cmd)
    return { id = id, kind = "unloader", rank = rank, pose = p, cmd = cmd or STOP }
end

local function chopper(id, p, cmd)
    return { id = id, kind = "chopper", rank = R.chopper, pose = p, cmd = cmd or STOP }
end

--- the vehicle's trail: it came `length` m straight from the direction (dx, dz) (points every m, oldest first)
local function cameFrom(t, id, x, z, dx, dz, length)
    for s = length, 0, -1 do
        t:remember(id, x + dx * s, z + dz * s)
    end
end

TestFieldTraffic = {}

function TestFieldTraffic:testBoxesOverlapWithTheGap()
    local a = { x = 0, z = 0, fx = 0, fz = 1, front = 2, rear = 2, half = 1 }
    local b = { x = 2.5, z = 0, fx = 0, fz = 1, front = 2, rear = 2, half = 1 }
    lu.assertFalse(FieldTraffic.overlap(a, b, 0), "0.5 m apart")
    lu.assertTrue(FieldTraffic.overlap(a, b, 1), "closer than the gap of 1 m")
    local turned = { x = 0, z = 3.5, fx = 1, fz = 0, front = 2, rear = 2, half = 1 }
    lu.assertFalse(FieldTraffic.overlap(a, turned, 0.4))
    lu.assertTrue(FieldTraffic.overlap(a, turned, 0.6))
end

function TestFieldTraffic:testAnUnloaderIsItsTractorAndItsWagonOnItsOwnTrack()
    local t = FieldTraffic.new()
    -- it came from the south and turned east at 0, 0
    cameFrom(t, "A", 0, 0, 0, -1, 20)
    t:remember("A", 1, 0)
    t:remember("A", 2, 0)
    local body = t:body(unloader("A", R.called, pose(2, 0, 1, 0)))
    lu.assertEquals(#body, 2)
    lu.assertAlmostEquals(body[1].x, 2, 1e-9, "the tractor at its pose")
    lu.assertAlmostEquals(body[1].fx, 1, 1e-9)
    -- the wagon's middle 7 m back along the track: 2 m east, then 5 m south
    lu.assertAlmostEquals(body[2].x, 0, 1e-6)
    lu.assertAlmostEquals(body[2].z, -5, 1e-6)
    lu.assertAlmostEquals(body[2].fz, 1, 1e-6, "facing the way it drove there")
end

function TestFieldTraffic:testWithoutATrackTheWagonIsStraightBehind()
    local t = FieldTraffic.new()
    local body = t:body(unloader("A", R.called, pose(0, 0, 1, 0)))
    lu.assertAlmostEquals(body[2].x, -7, 1e-9)
    lu.assertAlmostEquals(body[2].z, 0, 1e-9)
end

function TestFieldTraffic:testAChopperIsItsBodyAndItsHeader()
    local t = FieldTraffic.new()
    local body = t:body(chopper("H1", pose(0, 0, 0, 1)))
    lu.assertEquals(#body, 2)
    local header = body[2]
    lu.assertAlmostEquals(header.half, 3.75, 1e-9)
    lu.assertTrue(header.front + header.z > 6, "the header reaches 6.2 m ahead")
end

function TestFieldTraffic:testTheSweepCoversItsStoppingDistanceAlongItsArc()
    local t = FieldTraffic.new()
    local v = unloader("A", R.called, pose(0, 0, 0, 1, 4), ahead(4))
    local poses = t:sweep(v)
    local last = poses[#poses]
    local dec, extra = FieldTraffic.DEFAULTS.deceleration, FieldTraffic.DEFAULTS.lookExtra
    lu.assertAlmostEquals(last.d, 16 / (2 * dec) + extra, FieldTraffic.DEFAULTS.step)
    lu.assertAlmostEquals(last.x, 0, 1e-9, "straight ahead")
    -- a target to the left: the arc bends left (+x)
    local left = t:sweep(unloader("A", R.called, pose(0, 0, 0, 1, 4), { localX = 3, localZ = 5, speed = 4,
                                                                       moveForwards = true }))
    lu.assertTrue(left[#left].x > 0.5)
    -- standing and not wanting to drive: no sweep
    lu.assertEquals(#t:sweep(unloader("A", R.called, pose(0, 0, 0, 1), STOP)), 0)
end

function TestFieldTraffic:testTheSweepFollowsAPathAhead()
    local t = FieldTraffic.new()
    local path = {}
    for i = 0, 10 do table.insert(path, { x = i, z = 0 }) end
    for i = 1, 10 do table.insert(path, { x = 10, z = i }) end
    local v = unloader("A", R.called, pose(8, 0, 1, 0, 3), ahead(3))
    v.path, v.pathIndex = path, 9
    local poses = t:sweep(v)
    local last = poses[#poses]
    lu.assertAlmostEquals(last.x, 10, 0.01, "round the corner of its path")
    lu.assertTrue(last.z > 0.5)
end

function TestFieldTraffic:testAloneItDrivesAsItWants()
    local t = FieldTraffic.new()
    local out = t:update(0.05, { unloader("A", R.called, pose(0, 0, 0, 1, 3), ahead(3)) })
    lu.assertEquals(out.A.cmd.speed, 3)
    lu.assertNil(out.A.waitsFor)
end

function TestFieldTraffic:testItStopsBeforeAVehicleStandingInItsWay()
    local t = FieldTraffic.new()
    local out = t:update(0.05, {
        unloader("A", R.called, pose(0, 0, 0, 1, 3), ahead(3)),
        chopper("H1", pose(0, 9, 1, 0)),
    })
    lu.assertEquals(out.H1.cmd, STOP, "the chopper stands as it wants")
    lu.assertTrue(out.A.cmd.speed < 3, "it slows down to stop before the chopper")
    lu.assertEquals(out.A.waitsFor, "H1")
    -- right in front of it: it stands
    out = t:update(0.05, {
        unloader("A", R.called, pose(0, 3, 0, 1, 0), ahead(3)),
        chopper("H1", pose(0, 9, 1, 0)),
    })
    lu.assertEquals(out.A.cmd.allowedToDrive, false)
    lu.assertEquals(out.A.cmd.speed, 0)
end

function TestFieldTraffic:testTheHigherPriorityGetsTheRoomFirst()
    local t = FieldTraffic.new()
    -- both 8 m before the crossing at 0, 0: A from the west, B from the south
    local a = unloader("A", R.toSilo, pose(-8, 0, 1, 0, 3), ahead(3))
    local b = unloader("B", R.pipe, pose(0, -8, 0, 1, 3), ahead(3))
    local out = t:update(0.05, { b, a })
    lu.assertEquals(out.A.cmd.speed, 3)
    lu.assertNil(out.A.waitsFor)
    lu.assertTrue(out.B.cmd.speed < 3, "B leaves the crossing to A")
    lu.assertEquals(out.B.waitsFor, "A")
end

function TestFieldTraffic:testOnTheRoadTheRoadDriverKeepsTheGap()
    local t = FieldTraffic.new()
    -- two on the two lanes of a road, 3.5 m apart: the field rules do not apply between them
    local a = unloader("A", R.toSilo, pose(0, 0, 1, 0, 8), ahead(8))
    local b = unloader("B", R.called, pose(30, 3.5, -1, 0, 8), ahead(8))
    a.onRoad, b.onRoad = true, true
    local out = t:update(0.05, { a, b })
    lu.assertEquals(out.A.cmd.speed, 8)
    lu.assertEquals(out.B.cmd.speed, 8)
end

function TestFieldTraffic:testALowerOneStandingInTheWayGetsOutOfItBackAlongItsTrack()
    local t = FieldTraffic.new()
    cameFrom(t, "B", 0, 0, 0, 1, 30)           -- B came 30 m from the north, stands across A's way facing south
    local events = {}
    t.onEvent = function(id, e) table.insert(events, { id = id, e = e }) end
    local a = unloader("A", R.toSilo, pose(-7, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0))
    local out
    for _ = 1, 40 do                            -- 2 s: A stands for B longer than settleTime
        out = t:update(0.05, { a, b })
    end
    lu.assertEquals(out.A.waitsFor, "B")
    lu.assertTrue(t:isClearing("B"), "B was told to get out of A's way")
    lu.assertEquals(out.B.cmd.moveForwards, false, "back along its track")
    lu.assertTrue(out.B.cmd.allowedToDrive)
    local said = false
    for _, ev in ipairs(events) do
        if ev.id == "B" and ev.e.kind == "makeWay" then said = true end
    end
    lu.assertTrue(said, "it says so in the event log")
end

function TestFieldTraffic:testAHigherOneStandingInTheWayIsNotMoved()
    local t = FieldTraffic.new()
    cameFrom(t, "B", 0, 0, 0, 1, 30)
    local a = unloader("A", R.park, pose(-7, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.toSilo, pose(0, 0, 0, -1, 0))
    local out
    for _ = 1, 60 do
        out = t:update(0.05, { a, b })
    end
    lu.assertFalse(t:isClearing("B"))
    lu.assertEquals(out.A.waitsFor, "B")
    lu.assertEquals(out.A.replanAround, "B", "A must find another way round B")
end

function TestFieldTraffic:testQueuingBehindAMovingOneMovesNobody()
    local t = FieldTraffic.new()
    local a = unloader("A", R.called, pose(0, 0, 1, 0, 2), ahead(2))
    local b = unloader("B", R.park, pose(-17, 0, 1, 0, 3), ahead(3))
    for _ = 1, 60 do
        t:update(0.05, { a, b })
    end
    lu.assertFalse(t:isClearing("A"))
    lu.assertFalse(t:isClearing("B"))
end

function TestFieldTraffic:testFaceToFaceTheLowerOneGetsOutOfTheWay()
    local t = FieldTraffic.new()
    cameFrom(t, "A", 0, 0, -1, 0, 40)
    cameFrom(t, "B", 10, 0, 1, 0, 80)
    local a = unloader("A", R.toSilo, pose(0, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.called, pose(10, 0, -1, 0, 0), ahead(3))
    local out
    for _ = 1, 40 do
        out = t:update(0.05, { a, b })
    end
    lu.assertTrue(t:isClearing("B"), "B, the lower, gets out of the way")
    lu.assertFalse(t:isClearing("A"))
    lu.assertEquals(out.B.cmd.moveForwards, false)
end

function TestFieldTraffic:testAChopperWaitingForItsUnloaderClosesACircle()
    local t = FieldTraffic.new()
    -- H1 waits for its unloader A (not at the pipe); A stands for B; B (lower than A) stands, waiting for nothing
    cameFrom(t, "B", 0, 0, 0, 1, 30)
    local h = chopper("H1", pose(0, 40, 0, 1, 0))
    h.waitsFor = "A"
    local a = unloader("A", R.pipe, pose(-7, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0))
    for _ = 1, 40 do
        t:update(0.05, { h, a, b })
    end
    lu.assertTrue(t:isClearing("B"))
end

function TestFieldTraffic:testOneThatMadeWayWaitsUntilTheOtherHasPassedThenItIsReleased()
    local t = FieldTraffic.new()
    cameFrom(t, "B", 0, 0, 0, 1, 30)
    local released = false
    local a = unloader("A", R.toSilo, pose(-7, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0))
    -- a closed loop with straight moves: each moves as its command says
    local function move(v, cmd, dt)
        local s = (cmd.allowedToDrive == false) and 0 or cmd.speed
        local sign = cmd.moveForwards == false and -1 or 1
        v.pose = pose(v.pose.x + v.pose.dirX * s * sign * dt, v.pose.z + v.pose.dirZ * s * sign * dt,
                      v.pose.dirX, v.pose.dirZ, s * sign)
    end
    for _ = 1, 30 / 0.05 do
        local out = t:update(0.05, { a, b })
        if out.B.released then released = true end
        move(a, out.A.cmd, 0.05)
        move(b, out.B.cmd, 0.05)
        if a.pose.x > 40 then
            a.cmd = STOP                         -- arrived
        end
    end
    lu.assertTrue(a.pose.x > 40, "A drove past")
    lu.assertTrue(released, "afterwards B is released (its driver plans again)")
    lu.assertFalse(t:isClearing("B"))
end

function TestFieldTraffic:testNoWayOutIsSaidAndTheOtherOnePlansRoundIt()
    local t = FieldTraffic.new()
    -- B stands across A's way with no track behind it and no ground it may drive on
    t.isDrivable = function() return false end
    local events = {}
    t.onEvent = function(id, e) table.insert(events, { id = id, e = e }) end
    local a = unloader("A", R.toSilo, pose(-7, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0))
    local out
    for _ = 1, 40 do
        out = t:update(0.05, { a, b })
    end
    lu.assertFalse(t:isClearing("B"))
    lu.assertEquals(out.A.replanAround, "B")
    local said = false
    for _, ev in ipairs(events) do
        if ev.id == "B" and ev.e.kind == "noWayOut" then said = true end
    end
    lu.assertTrue(said)
end

function TestFieldTraffic:testAChopperWaitingForItsUnloaderToComeMovesNobody()
    -- the chopper waits for its unloader to come (measured: the unloader was told to make way for its own chopper
    -- every frame, was released at once because the chopper did not want to drive, and planned anew 10000 times)
    local t = FieldTraffic.new()
    cameFrom(t, "A", 0, 0, 0, 1, 30)
    local h = chopper("H1", pose(0, 40, 0, 1, 0))
    h.waitsFor = "A"
    local a = unloader("A", R.pipe, pose(0, 0, 0, -1, 0))
    for _ = 1, 60 do
        t:update(0.05, { h, a })
    end
    lu.assertFalse(t:isClearing("A"))
end

function TestFieldTraffic:testNobodyMakesWayForOneThatDoesNotWantToDrive()
    local t = FieldTraffic.new()
    cameFrom(t, "B", 0, 0, 0, 1, 30)
    -- A stands for B (it wanted to drive), then it no longer wants to: B is not asked to make way
    local a = unloader("A", R.toSilo, pose(-7, 0, 1, 0, 0), STOP)
    a.waitsFor = "B"
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0))
    for _ = 1, 60 do
        t:update(0.05, { a, b })
    end
    lu.assertFalse(t:isClearing("B"))
end

function TestFieldTraffic:testOneStandingBehindAChopperThatWaitsForItsUnloaderPlansRoundTheChopper()
    -- measured (v53): the full unloader stood behind its chopper, which waited for its next unloader to come, which
    -- could not come because the full one stood in its place: nobody was asked to do anything for 50 minutes
    local t = FieldTraffic.new()
    local h = chopper("H1", pose(0, 0, -1, 0, 0))
    h.waitsFor = "C"
    local a = unloader("A", R.toSilo, pose(10, 0, -1, 0, 0), ahead(3))
    local c = unloader("C", R.pipe, pose(200, 0, -1, 0, 4), ahead(4))
    local out
    for _ = 1, 40 do
        out = t:update(0.05, { h, a, c })
    end
    lu.assertEquals(out.A.waitsFor, "H1")
    lu.assertEquals(out.A.replanAround, "H1", "the chopper stands for its own reasons: A finds another way")
end

function TestFieldTraffic:testACircleThroughAChopperWaitingForItsUnloaderTheUnloaderFindsAnotherWay()
    -- measured (v57): H1 stood for H2's outline, H2 waited for its unloader A2 to come, A2 stood for H1's outline.
    -- Choppers never make way, and A2 cannot be asked to make way for its own chopper: A2 finds another way round H1
    local t = FieldTraffic.new()
    local h1 = chopper("H1", pose(0, 0, 1, 0, 0), ahead(3))
    local h2 = chopper("H2", pose(10.5, 0, 0, 1, 0))
    h2.waitsFor = "A2"
    local a2 = unloader("A2", R.pipe, pose(-10, 0, 1, 0, 0), ahead(3))
    local out
    for _ = 1, 40 do
        out = t:update(0.05, { h1, h2, a2 })
    end
    lu.assertEquals(out.H1.waitsFor, "H2")
    lu.assertEquals(out.H1.cmd.speed, 0, "H1 stands for H2")
    lu.assertEquals(out.A2.waitsFor, "H1")
    lu.assertEquals(out.A2.replanAround, "H1")
end

function TestFieldTraffic:testAChopperWithItsHeaderFoldedIsOnlyItsBody()
    -- decided by the user: a finished chopper parks at the field edge with its header folded (measured, v59: the
    -- other chopper waited for ever beside the parked one's unfolded 7.5 m header)
    local t = FieldTraffic.new()
    local h = chopper("H1", pose(0, 0, 0, 1))
    h.headerFolded = true
    local body = t:body(h)
    lu.assertEquals(#body, 1)
    lu.assertAlmostEquals(body[1].half, FieldTraffic.DEFAULTS.chopper.half, 1e-9)
end

function TestFieldTraffic:testBesideAParkedOneTheSmallerParkingGapCounts()
    -- measured (v63): bays 4.5 m apart; one turning into its bay beside a parked one came closer than 1 m and stood
    -- on the road for 40 minutes, all the full ones behind it
    local t = FieldTraffic.new()
    local a = unloader("A", R.park, pose(0, -10, 0, 1, 4), ahead(4))
    local b = unloader("B", R.park, pose(3.7, 10, 0, 1, 0))
    b.parked = true
    local out = t:update(0.05, { a, b })
    lu.assertEquals(out.A.cmd.speed, 4, "0.7 m beside a parked one is fine")
    b.parked = false
    out = t:update(0.05, { a, b })
    lu.assertTrue(out.A.cmd.speed < 4, "beside a moving one the full gap")
end

function TestFieldTraffic:testOneInTheWayOfAHigherOneMakesWayEvenIfItWaitsItself()
    -- measured (v63): a full one (to the silo) stood behind one going to park, which waited for a parked one: the
    -- full ones queued on the road for 40 minutes
    local t = FieldTraffic.new()
    cameFrom(t, "B", 0, 0, 0, 1, 30)
    local a = unloader("A", R.toSilo, pose(-7, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0), ahead(3))
    local c = unloader("C", R.park, pose(0, -20, 0, -1, 0))
    for _ = 1, 40 do
        t:update(0.05, { a, b, c })
    end
    lu.assertTrue(t:isClearing("B"), "B makes way for the full A")
end

function TestFieldTraffic:testOneThatCannotGetOutOfTheWayGivesUpAndTheOtherFindsAnotherWay()
    -- measured (v64): the one making way stood for a chopper on its way out for 90 s and was asked again and again
    local t = FieldTraffic.new()
    cameFrom(t, "B", 0, 0, 0, 1, 30)
    local events = {}
    t.onEvent = function(id, e) table.insert(events, { id = id, e = e }) end
    local a = unloader("A", R.toSilo, pose(-7, 0, 1, 0, 0), ahead(3))
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0))
    for _ = 1, 30 do
        t:update(0.05, { a, b })
    end
    lu.assertTrue(t:isClearing("B"))
    -- a chopper now stands right behind it, on its way out
    local h = chopper("H1", pose(0, 16, 1, 0, 0))
    local out
    for _ = 1, (FieldTraffic.DEFAULTS.escapeStuck + 1) / 0.05 do
        out = t:update(0.05, { a, b, h })
    end
    lu.assertFalse(t:isClearing("B"), "it gives up")
    lu.assertEquals(out.A.replanAround, "B", "A finds another way round B")
    local said = false
    for _, ev in ipairs(events) do
        if ev.id == "B" and ev.e.kind == "noWayOut" then said = true end
    end
    lu.assertTrue(said)
end

function TestFieldTraffic:testTheSweepAlongAPathReachesItsWholeStoppingRoom()
    -- measured: on a path with points 1 m apart the sweep stopped at the first point, short of its stopping room,
    -- and the vehicle drove into what stood 1.5 m further on
    local t = FieldTraffic.new()
    local path = {}
    for z = 0, 10 do table.insert(path, { x = 0, z = z }) end
    local v = unloader("A", R.called, pose(0, 0, 0, 1, 3), ahead(3))
    v.path, v.pathIndex = path, 1
    local poses = t:sweep(v)
    lu.assertAlmostEquals(poses[#poses].d, t:stoppingRoom(v), 1e-6)
    lu.assertAlmostEquals(poses[#poses].z, t:stoppingRoom(v), 1e-6)
end

function TestFieldTraffic:testWithATrailerTheWagonIsWhereTheTrailerIs()
    -- decided by the user (2026-12-07): trailers are simulated; the game and the sim give the trailer's pose
    local t = FieldTraffic.new()
    local v = unloader("A", R.called, pose(0, 0, 0, 1))
    v.trailerPose = { x = -3, z = -7, dirX = math.sin(math.rad(30)), dirZ = math.cos(math.rad(30)) }
    local body = t:body(v)
    lu.assertAlmostEquals(body[2].x, -3, 1e-9)
    lu.assertAlmostEquals(body[2].z, -7, 1e-9)
    lu.assertAlmostEquals(body[2].front, FieldTraffic.DEFAULTS.unloader.trailerFront, 1e-9)
end

function TestFieldTraffic:testWithATrailerItMakesWayBackingUpOnlyStraightAndALittle()
    -- decided by the user (2026-12-07): trailers are simulated; backing up along a bent track jackknifes the trailer
    local t = FieldTraffic.new()
    -- B came from the west and turned south onto A's way: its track bends 2 m behind it
    for x = -30, -2 do t:remember("B", x, 2) end
    t:remember("B", -1, 1.5)
    t:remember("B", 0, 0)
    local a = unloader("A", R.toSilo, pose(0, -9, 0, 1, 0), ahead(3))
    local b = unloader("B", R.park, pose(0, 0, 0, -1, 0))
    b.trailerPose = { x = -6, z = 2, dirX = 1, dirZ = 0 }
    local out
    for _ = 1, 40 do
        out = t:update(0.05, { a, b })
    end
    local c = t.clearings.B
    -- straight back it would have to go along all of A's way: no way out, A plans round it
    lu.assertNil(c, "not back along its bent track")
    lu.assertEquals(out.A.replanAround, "B")
    if c then
        local first = c.path[1]
        for _, p in ipairs(c.path) do
            if p.forward == false then
                lu.assertAlmostEquals(p.x, first.x, 0.01, "backing up only straight")
            end
        end
    end
end
