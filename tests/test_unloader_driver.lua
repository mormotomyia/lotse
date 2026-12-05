--[[
UnloaderDriver: what one unloader of the pool does, depending on the role FieldLogistics gives it:
wait beside the field, come to its chopper, wait behind it on its track, unload at the pipe, drive to the silo,
unload there and come back. The ways (field and road) come from a navigator, the escort from HarvestTeam.
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/HarvesterDriver",
                     "drive/PathFollower", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam", "harvest/UnloaderDriver" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Courses.lua")

local function pose(x, z, speed)
    return { x = x, z = z, dirX = 0, dirZ = 1, speed = speed or 0 }
end

--- a leg that drives `n` updates at 3 m/s and is then finished
local function fakeLeg(n, name)
    local leg = { n = n, name = name, calls = 0 }
    function leg:update()
        self.calls = self.calls + 1
        return { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true, leg = self.name }
    end
    function leg:isFinished()
        return self.calls >= self.n
    end
    return leg
end

--- navigator that records what was asked
local function fakeNav()
    local nav = { asked = {} }
    function nav:tripToSilo(from)
        table.insert(self.asked, { what = "silo", from = from })
        return { fakeLeg(2, "field"), fakeLeg(2, "road") }
    end
    function nav:tripTo(from, goal)
        table.insert(self.asked, { what = "to", from = from, goal = goal })
        return { fakeLeg(2, "toGoal") }
    end
    function nav:eta(from, goal)
        return math.sqrt((goal.x - from.x) ^ 2 + (goal.z - from.z) ^ 2) / 4
    end
    return nav
end

--- a chopper that has driven 80 m up x = 0 with its unloader beside it
local function teamDrivenTo(zEnd)
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
    for z = 0, zEnd, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    return team
end

local function ctx(t)
    t.fill = t.fill or 0
    t.traffic = t.traffic or {}
    t.waitingSpot = t.waitingSpot or function() return { x = -2.5, z = 100, yaw = 0 } end
    return t
end

TestUnloaderDriver = {}

function TestUnloaderDriver:testAnIdleUnloaderGoesToItsWaitingSpotAndStaysThere()
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    local cmd = d:update(ctx({ pose = pose(50, -20), role = "idle", nav = nav }))
    lu.assertEquals(d:getState(), "toWaiting")
    lu.assertEquals(nav.asked[1].what, "to")
    lu.assertEquals(nav.asked[1].goal.z, 100)
    lu.assertTrue(cmd.speed > 0)
    d:update(ctx({ pose = pose(50, -20), role = "idle", nav = nav }))
    cmd = d:update(ctx({ pose = pose(50, -20), role = "idle", nav = nav }))
    lu.assertEquals(d:getState(), "waiting")
    lu.assertEquals(cmd.speed, 0)
    d:update(ctx({ pose = pose(50, -20), role = "idle", nav = nav }))
    lu.assertEquals(#nav.asked, 1, "a waiting unloader does not plan again")
end

function TestUnloaderDriver:testAFullUnloaderDrivesToTheSiloAndUnloadsThere()
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(-7, 78), role = "leaving", fill = 1, nav = nav })
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "toSilo")
    lu.assertEquals(cmd.leg, "field")
    d:update(c)
    lu.assertEquals(d:update(c).leg, "road")
    d:update(c)
    cmd = d:update(c)
    lu.assertEquals(d:getState(), "unloading")
    lu.assertEquals(cmd.speed, 0)
    lu.assertFalse(d:isAvailable())
    -- unloaded: back in the pool
    c.fill = 0
    d:update(c)
    lu.assertTrue(d:isAvailable())
end

function TestUnloaderDriver:testAnEmptyUnloaderAtTheSiloGoesToWaitBesideTheField()
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, -2000), role = "leaving", fill = 1, nav = nav })
    for _ = 1, 5 do d:update(c) end
    c.fill, c.role = 0, "idle"
    d:update(c)
    lu.assertEquals(d:getState(), "toWaiting")
    lu.assertEquals(nav.asked[#nav.asked].goal.z, 100)
end

function TestUnloaderDriver:testTheNextUnloaderComesToItsPlaceBehindTheChopper()
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    local c = ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav })
    d:update(c)
    lu.assertEquals(d:getState(), "approaching")
    local goal = nav.asked[1].goal
    lu.assertAlmostEquals(goal.x, 0, 1e-6)
    lu.assertAlmostEquals(goal.z, 80 - HarvestTeam.DEFAULTS.standbyDistance, 0.5)
end

function TestUnloaderDriver:testOnTheChoppersTrackTheNextUnloaderFollowsIt()
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    local c = ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav })
    d:update(c)
    c.pose = pose(0, 50, 3)              -- arrived on the track
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "following")
    lu.assertTrue(cmd.speed > 3)
    lu.assertTrue(d:isInPositionFor(team) == false, "30 m back, its place is 20 m back")
    c.pose = pose(0, 60, 3)
    d:update(c)
    lu.assertTrue(d:isInPositionFor(team))
end

function TestUnloaderDriver:testTheActiveUnloaderFromTheTrackGoesToThePipe()
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    local c = ctx({ pose = pose(0, 60, 3), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav })
    d:update(c)
    lu.assertEquals(d:getState(), "following")
    c.role, c.escortCommand = "active", { localX = 1, localZ = 5, speed = 5, moveForwards = true, allowedToDrive = true }
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "escort")
    lu.assertIs(cmd, c.escortCommand)
    lu.assertTrue(d:isAtChopper())
end

function TestUnloaderDriver:testAnActiveUnloaderFarAwayFirstComesToTheChopper()
    local nav, d, team = fakeNav(), UnloaderDriver.new("A"), teamDrivenTo(80)
    local c = ctx({ pose = pose(-10, 0), role = "active", team = team, nav = nav,
                    escortCommand = { localX = 0, localZ = 5, speed = 9, moveForwards = true, allowedToDrive = true } })
    d:update(c)
    lu.assertEquals(d:getState(), "approaching")
    lu.assertFalse(d:isAtChopper(), "the chopper waits until it has come")
end

function TestUnloaderDriver:testOnTheFieldItStopsForAVehicleRightAheadOfIt()
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav, traffic = { { x = 0, z = 8 } } })
    local cmd = d:update(c)
    lu.assertEquals(cmd.speed, 0)
    c.traffic = { { x = 0, z = -8 } }      -- behind it: no matter
    lu.assertTrue(d:update(c).speed > 0)
end

function TestUnloaderDriver:testTheChopperFinishedTheUnloaderLeavesWithWhatItHas()
    local nav, d, team = fakeNav(), UnloaderDriver.new("A"), teamDrivenTo(80)
    local c = ctx({ pose = pose(0, 60, 3), role = "active", team = team, nav = nav, fill = 0.4,
                    escortCommand = { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true } })
    d:update(c)
    c.role = "leaving"
    d:update(c)
    lu.assertEquals(d:getState(), "toSilo")
end
