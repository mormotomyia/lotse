--[[
ApproachStrategies: where a called unloader drives to reach its chopper, and how it follows the chopper from there
(decided by the user: several strategies, compared by the loss of the simulated run, tests/sim/Loss.lua).
  behindChopper  to a place 12..45 m behind where the chopper is now (the old way)
  trailEntry     onto the chopper's remembered track (HarvesterTrail) where it gets onto it first, or onto its course
                 ahead where the chopper will have passed; then along the remembered track
  courseEntry    onto the chopper's planned course (driven or ahead), the point from which it is behind the chopper
                 soonest (way there + catching up on the course); then along the course (it forgets nothing)
  intercept      onto the course ahead where the chopper has just passed when it gets there; then along the course
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/HarvesterDriver",
                     "drive/PathFollower", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam", "harvest/NarrowPassages", "harvest/ParkingLot",
                     "harvest/ApproachStrategies", "harvest/UnloaderDriver" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Courses.lua")

local function pose(x, z, speed, dirX, dirZ)
    return { x = x, z = z, dirX = dirX or 0, dirZ = dirZ or 1, speed = speed or 0 }
end

local function fakeNav()
    local nav = { asked = {} }
    function nav:tripTo(from, goal)
        table.insert(self.asked, { from = from, goal = goal })
        local leg = { calls = 0 }
        function leg:update() self.calls = self.calls + 1; return { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true } end
        function leg:isFinished() return self.calls >= 2 end
        return { leg }
    end
    function nav:eta(from, goal)
        return math.sqrt((goal.x - from.x) ^ 2 + (goal.z - from.z) ^ 2) / 4
    end
    return nav
end

--- a chopper on a straight course up x = 0 (400 m), driven to z = zEnd at 3 m/s; `trail` its remembered track
local function team(zEnd, trail)
    local t = HarvestTeam.new(SimCourses.straight(400, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
    if trail then t.track = trail end
    for z = 0, zEnd, 0.5 do
        t:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    return t
end

TestApproachStrategies = {}

function TestApproachStrategies:testThereAreFourAndTheDriverUsesTheOneItIsGiven()
    for _, name in ipairs({ "behindChopper", "trailEntry", "courseEntry", "intercept" }) do
        lu.assertNotNil(ApproachStrategies[name], name)
        lu.assertEquals(UnloaderDriver.new("A", { approach = name }).approach, ApproachStrategies[name])
    end
    lu.assertEquals(UnloaderDriver.new("A").approach, ApproachStrategies[UnloaderDriver.DEFAULTS.approach])
end

function TestApproachStrategies:testBehindChopperGoesToAPlaceBehindWhereTheChopperIsNow()
    local nav, d, tm = fakeNav(), UnloaderDriver.new("B", { approach = "behindChopper" }), team(200)
    d:update({ pose = pose(-30, 60, 0, 1, 0), role = "active", team = tm, nav = nav, fill = 0, traffic = {},
               waitingSpot = function() return nil end })
    lu.assertAlmostEquals(nav.asked[1].goal.z, 200 - UnloaderDriver.DEFAULTS.pipeApproachBacks[1], 1)
end

function TestApproachStrategies:testCourseEntryTakesThePointFromWhichItIsBehindTheChopperSoonest()
    -- from (-30, 60): getting onto the course at z = 60 means catching up 128 m on the course; at z = 150 (ahead,
    -- where the chopper has passed by then?) not yet: it chooses by "behind the chopper soonest"
    local nav, d, tm = fakeNav(), UnloaderDriver.new("B", { approach = "courseEntry" }), team(200)
    d:update({ pose = pose(-30, 60, 0, 1, 0), role = "active", team = tm, nav = nav, fill = 0, traffic = {},
               waitingSpot = function() return nil end })
    local g = nav.asked[1].goal
    lu.assertAlmostEquals(g.x, 0, 0.5)
    lu.assertTrue(g.z > 60 and g.z <= 200 - UnloaderDriver.DEFAULTS.pipeApproachBacks[1] + 1, "z " .. g.z)
end

function TestApproachStrategies:testCourseEntryFollowsTheCourseWhereTheRememberedTrackIsGone()
    -- measured (v24): the remembered track was cut at the chopper's corner turn; the unloader that had got onto it
    -- there was not "on the track" any more and drove off over the road. The course forgets nothing.
    local tm = team(300, HarvesterTrail.new({ maxLength = 50 }))
    lu.assertNil(tm:standbyCommand(pose(0, 150, 3), nil), "the remembered track does not reach back 150 m")
    local cmd = ApproachStrategies.courseEntry.follow(UnloaderDriver.new("B"), tm, pose(0, 150, 3), nil, nil)
    lu.assertNotNil(cmd)
    lu.assertTrue(cmd.speed > 3, string.format("catches up: %.1f m/s", cmd.speed))
    lu.assertTrue(cmd.moveForwards)
    lu.assertTrue(ApproachStrategies.courseEntry.facesAlong(UnloaderDriver.new("B"), tm, pose(0, 150, 3)))
    lu.assertFalse(ApproachStrategies.courseEntry.facesAlong(UnloaderDriver.new("B"), tm, pose(0, 150, 3, 0, -1)))
    lu.assertNil(ApproachStrategies.courseEntry.follow(UnloaderDriver.new("B"), tm, pose(10, 150, 3), nil, nil),
            "beside the course: not on it")
end

function TestApproachStrategies:testInterceptGetsOntoTheCourseWhereTheChopperHasJustPassed()
    local nav, d, tm = fakeNav(), UnloaderDriver.new("B", { approach = "intercept" }), team(80)
    local p = pose(-30, 150, 0, 0, -1)
    d:update({ pose = p, role = "active", team = tm, nav = nav, fill = 0, traffic = {},
               waitingSpot = function() return nil end })
    local g = nav.asked[1].goal
    lu.assertTrue(g.z > 80, "ahead of the chopper now: z " .. g.z)
    -- when it gets there, the chopper is about its place ahead of it (pipeApproachBacks[1])
    local arrive = nav:eta(p, g)
    local chopperZ = 80 + 3 * arrive
    lu.assertTrue(chopperZ - g.z >= UnloaderDriver.DEFAULTS.pipeApproachBacks[1] - 0.5, "passed: " .. (chopperZ - g.z))
    lu.assertTrue(chopperZ - g.z <= UnloaderDriver.DEFAULTS.pipeApproachBacks[1] + 15, "just passed: " .. (chopperZ - g.z))
end

-- meetAhead (decided by the user: the target is where the chopper will be, not where it is now) ----------------

function TestApproachStrategies:testMeetAheadWaitsBesideTheCourseWhereTheChopperWillBe()
    -- the place beside its pipe (harvested side) where the chopper will be a little after the unloader gets there
    local nav, d, tm = fakeNav(), UnloaderDriver.new("B", { approach = "meetAhead" }), team(80)
    local p = pose(-40, 150, 0, 0, -1)
    d:update({ pose = p, role = "active", team = tm, nav = nav, fill = 0, traffic = {},
               waitingSpot = function() return nil end })
    local g = nav.asked[#nav.asked].goal
    -- facing +z the pipe side "right" is -x: pipeLateral to the right of the course
    lu.assertAlmostEquals(g.x, -ChopperEscort.DEFAULTS.pipeLateral, 0.5)
    lu.assertTrue(g.z > 80, "ahead of the chopper: z " .. g.z)
    -- it gets there before the chopper (with meetLead to spare)
    local arrive = nav:eta(p, g)
    lu.assertTrue(80 + 3 * arrive + UnloaderDriver.DEFAULTS.meetLead <= g.z + 1e-6, "in time")
    lu.assertTrue(nav.asked[#nav.asked].goal.meet ~= false)
end

function TestApproachStrategies:testCloseBeforeItsTurnTheMeetingPointIsAfterTheTurn()
    -- measured (v60): called 50 m before the chopper's corner, it found no meeting point before the turn, drove to a
    -- place behind where the chopper was, the chopper came towards it after its turn, it drove past it to that place
    -- and back over the road (decided by the user, 2026-12-07: never to a place the chopper has left)
    local nav, d = fakeNav(), UnloaderDriver.new("B", { approach = "meetAhead" })
    local tm = HarvestTeam.new(SimCourses.twoRows(200, 7.5, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
    for z = 0, 185, 0.5 do
        tm:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    d:update({ pose = pose(-20, 100, 0), role = "active", team = tm, nav = nav, fill = 0, traffic = {},
               waitingSpot = function() return nil end })
    local g = d.legs.goal
    lu.assertTrue(g.meet == true, "a meeting point")
    lu.assertTrue(g.z < 200 - UnloaderDriver.DEFAULTS.meetTurnMargin, "on the next row after the turn: z " .. g.z)
    -- on the next row (back along -z at x = -7.5) the pipe is on the other hand: toward the harvested row 1
    lu.assertAlmostEquals(g.x, -7.5 + ChopperEscort.DEFAULTS.pipeLateral, 0.6)
end

function TestApproachStrategies:testAtTheMeetingPointItWaitsForTheChopperAndThenTakesOver()
    local nav, d, tm = fakeNav(), UnloaderDriver.new("B", { approach = "meetAhead" }), team(80)
    local escort = { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true }
    local c = { pose = pose(-40, 150, 0, 0, -1), role = "active", team = tm, nav = nav, fill = 0, traffic = {},
                escortCommand = escort, waitingSpot = function() return nil end }
    d:update(c)
    local g = nav.asked[#nav.asked].goal
    c.pose = pose(g.x, g.z, 0, 0, 1)                              -- arrived, facing the chopper's way
    for _ = 1, 3 do d:update(c) end                                -- its way ends there
    local cmd = d:update(c)
    lu.assertEquals(cmd.speed, 0, "waits for the chopper")
    lu.assertNotEquals(d:getState(), "escort")
    -- the chopper comes up level with it: it takes over at the pipe
    for z = 80.5, g.z + 1, 0.5 do
        tm:update(0.05, pose(0, z, 3), nil)
    end
    lu.assertIs(d:update(c), escort)
    lu.assertEquals(d:getState(), "escort")
end

function TestApproachStrategies:testOnTheFirstRoundItComesBesideTheStandingChopperOnTheStrip()
    -- the user (2026-12-07, v66 at 7:20): on the first round the unloader belongs beside the chopper on the strip
    -- outside the field; measured (v70): with the chopper standing after its corner it planned to a place behind it,
    -- off the strip, found no way and stood for 58 minutes
    local course = SimCourses.straight(400, 2, "right")
    for _, wp in ipairs(course.waypoints) do wp.harvestedSide = false end
    local tm = HarvestTeam.new(course, { driver = { workingSpeed = 3, turnSpeed = 2 },
                                         isAllowed = function() return false end,
                                         isDrivable = function(x) return x < -1 end })
    for z = 0, 80, 0.5 do
        tm:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    tm:update(0.05, pose(0, 80, 0), nil)                          -- it stands
    local nav, d = fakeNav(), UnloaderDriver.new("B")
    d:update({ pose = pose(-7, 40, 0), role = "active", team = tm, nav = nav, fill = 0, traffic = {},
               waitingSpot = function() return nil end })
    local g = d.legs and d.legs.goal
    lu.assertNotNil(g, "a place to go to")
    lu.assertTrue(g.x < -5, string.format("beside it on the strip: x %.1f", g.x))
    lu.assertTrue(math.abs(g.z - 80) < 10, string.format("level with it: z %.1f", g.z))
end

function TestApproachStrategies:testTheFreeSideCountsOverTheWayAheadNotOnlyWhereTheChopperIs()
    -- measured (v76): at a corner the inner side was harvested just where the chopper stood (the corner), crop a few
    -- metres on; the unloader planned to that side, found no way, and stood for 58 minutes
    local course = SimCourses.straight(400, 2, "right")
    for _, wp in ipairs(course.waypoints) do wp.harvestedSide = false end
    local tm = HarvestTeam.new(course, { driver = { workingSpeed = 3, turnSpeed = 2 },
                                         isAllowed = function() return false end,
                                         -- -x: the strip all along; +x: drivable only up to z 87
                                         isDrivable = function(x, z) return x < -1 or (x > 1 and z < 87) end })
    for z = 0, 80, 0.5 do
        tm:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    local path = tm.driver:getPath()
    local s = tm.driver:getProgress()
    local x, z, i = DrivePath.pointAt(path, s)
    lu.assertEquals(ApproachStrategies.drivableSide(tm, path, s, x, z, i), -1, "the strip side (-x), drivable ahead too")
end
