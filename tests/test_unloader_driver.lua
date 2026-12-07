--[[
UnloaderDriver: what one unloader of the pool does, depending on the role FieldLogistics gives it:
wait beside the field, come to its chopper, wait behind it on its track, unload at the pipe, drive to the silo,
unload there and come back. The ways (field and road) come from a navigator, the escort from HarvestTeam.
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/HarvesterDriver",
                     "drive/PathFollower", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam", "harvest/NarrowPassages", "harvest/ParkingLot",
                     "harvest/ApproachStrategies", "harvest/UnloaderDriver" }) do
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

-- tests of following on the chopper's track behind it: the behindChopper approach (the default since 2026-12-07 is
-- meetAhead, decided by the user: the next one waits at the handover point ahead of the chopper)
BEHIND = { approach = "behindChopper" }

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

function TestUnloaderDriver:testAReservedUnloaderStaysInItsBay()
    -- decided by the user: every unloader that is not called parks in its own bay, also one reserved for a chopper
    -- (called further ahead); it leaves the bay only when it is called
    local nav, d = fakeNav(), UnloaderDriver.new("C")
    local spots = 0
    local function spotFn(driver)
        spots = spots + 1
        return { x = -2.5, z = 100, yaw = 0, bay = true }
    end
    d:update(ctx({ pose = pose(-2.5, 100), role = "idle", nav = nav, waitingSpot = spotFn }))
    d.state = "waiting"
    d.chopperId = "h1"
    d:update(ctx({ pose = pose(-2.5, 100), role = "reserved", nav = nav, waitingSpot = spotFn }))
    lu.assertEquals(spots, 1, "no new spot")
    lu.assertEquals(d:getState(), "waiting")
end

function TestUnloaderDriver:testTheNextOneDoesNotTakeADetourItWaitsNearTheChopper()
    -- decided by the user: rather wait on harvested ground near the chopper than take a long way round; the one
    -- needed at the pipe now takes it
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    function nav:tripTo(from, goal)
        table.insert(self.asked, { what = "to", from = from, goal = goal })
        local legs = { fakeLeg(2, goal.x == 50 and "toSpot" or "detour") }
        legs.detour = goal.x ~= 50
        return legs
    end
    local spotFn = function() return { x = 50, z = 50, yaw = 0 } end
    local cmd = d:update(ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78),
                               nav = nav, waitingSpot = spotFn }))
    lu.assertEquals(cmd.leg, "toSpot")
    d = UnloaderDriver.new("C")
    cmd = d:update(ctx({ pose = pose(-10, 0), role = "active", team = team, activePose = pose(-7, 78), nav = nav,
                         waitingSpot = spotFn }))
    lu.assertEquals(cmd.leg, "detour")
end

function TestUnloaderDriver:testTheNextUnloaderComesOntoTheChoppersTrackWhereItIsNearest()
    -- decided by the user: onto the chopper's track where it can get onto it first (here at its start), not to its
    -- place behind the chopper (which moves on): it follows the track to its place from there
    local nav, d, team = fakeNav(), UnloaderDriver.new("B", { approach = "trailEntry" }), teamDrivenTo(80)
    local c = ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav })
    d:update(c)
    lu.assertEquals(d:getState(), "approaching")
    local goal = nav.asked[1].goal
    lu.assertAlmostEquals(goal.x, 0, 1e-6)
    lu.assertTrue(goal.z <= UnloaderDriver.DEFAULTS.entryStep / 2 + 0.5, "z " .. goal.z)
end

function TestUnloaderDriver:testAPlaceBehindTheChopperOnlyReachedRoundTheFieldIsTheLastChoice()
    -- measured: 25 m from its place behind the chopper it drove round the whole field; the next place further back
    -- was reachable directly. A way round the field (the navigator marks it) is taken only if no place has another
    local nav, d, team = fakeNav(), UnloaderDriver.new("B", { approach = "trailEntry" }), teamDrivenTo(80)
    function nav:tripTo(from, goal)
        table.insert(self.asked, { what = "to", from = from, goal = goal })
        local legs = { fakeLeg(2, "toGoal") }
        legs.roundsTheField = #self.asked == 1
        return legs
    end
    d:update(ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav }))
    lu.assertEquals(#nav.asked, 2)
    lu.assertTrue(nav.asked[2].goal.z > nav.asked[1].goal.z, "the next nearest point of the track")
    -- every place only round the field: the first of them
    nav, d = fakeNav(), UnloaderDriver.new("C", { approach = "trailEntry" })
    function nav:tripTo(from, goal)
        table.insert(self.asked, { what = "to", from = from, goal = goal })
        local legs = { fakeLeg(2, "to" .. #self.asked) }
        legs.roundsTheField = true
        return legs
    end
    local cmd = d:update(ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav }))
    lu.assertEquals(cmd.leg, "to1")
end

function TestUnloaderDriver:testItDoesNotPlanToPlacesItCannotReach()
    -- planning costs frame time: a place the flood from where it is does not reach is not tried
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    nav.reachable = function() return false end
    d:update(ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav }))
    for _, a in ipairs(nav.asked) do
        lu.assertEquals(a.goal.z, 100, "only to its waiting spot")
    end
    nav.reachable = function(_, from, goal) return goal.z > 40 end
    nav.asked, d = {}, UnloaderDriver.new("C")
    d:update(ctx({ pose = pose(-10, 0), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav }))
    lu.assertEquals(#nav.asked, 1)
    lu.assertTrue(nav.asked[1].goal.z > 40)
end

function TestUnloaderDriver:testWithoutAWayToItsChopperItWaitsAtAWaitingSpotNotOnTheRoad()
    -- measured: called while on the road, its chopper still enclosed by standing crop: it stood on the road 111 s
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    nav.reachable = function() return false end
    local c = ctx({ pose = pose(-10, 0, 5), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav })
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "approaching")
    lu.assertEquals(#nav.asked, 1)
    lu.assertEquals(nav.asked[1].goal.z, 100, "to its waiting spot")
    lu.assertTrue(cmd.speed > 0)
end

function TestUnloaderDriver:testOnTheChoppersTrackTheNextUnloaderFollowsIt()
    local nav, d, team = fakeNav(), UnloaderDriver.new("B", BEHIND), teamDrivenTo(80)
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

function TestUnloaderDriver:testOnTheTrackButFacingTheWrongWayItDoesNotFollow()
    -- measured: an unloader crossed the chopper's track in a loop of its way there, took it for its place and
    -- drove straight on into the standing crop
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    local c = ctx({ pose = { x = 0, z = 50, dirX = 0, dirZ = -1, speed = 3 }, role = "approaching", team = team,
                    activePose = pose(-7, 78), nav = nav })
    d:update(c)
    lu.assertEquals(d:getState(), "approaching")
    c.role = "active"
    d:update(c)
    lu.assertEquals(d:getState(), "approaching", "not to the pipe either")
    c.pose = { x = 0.5, z = 52, dirX = 0.2, dirZ = 0.98, speed = 3 }      -- within escortLeash of the chopper
    d:update(c)
    lu.assertEquals(d:getState(), "escort")
end

function TestUnloaderDriver:testTheActiveUnloaderFromTheTrackGoesToThePipe()
    local nav, d, team = fakeNav(), UnloaderDriver.new("B", BEHIND), teamDrivenTo(80)
    local c = ctx({ pose = pose(0, 60, 3), role = "approaching", team = team, activePose = pose(-7, 78), nav = nav })
    d:update(c)
    lu.assertEquals(d:getState(), "following")
    c.role, c.escortCommand = "active", { localX = 1, localZ = 5, speed = 5, moveForwards = true, allowedToDrive = true }
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "escort")
    lu.assertIs(cmd, c.escortCommand)
    lu.assertTrue(d:isAtChopper())
end

--- a chopper that drove up x = 0 to z = 80, turned (radius 4) into the next row at x = 8 and drove down it to z = 70
local function teamAfterRowChange()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
    local poses = {}
    for z = 0, 80, 0.5 do table.insert(poses, { x = 0, z = z, dirX = 0, dirZ = 1 }) end
    for a = 0, 180, 5 do
        local r = math.rad(a)
        table.insert(poses, { x = 4 - 4 * math.cos(r), z = 80 + 4 * math.sin(r), dirX = math.sin(r), dirZ = math.cos(r) })
    end
    for z = 80, 70, -0.5 do table.insert(poses, { x = 8, z = z, dirX = 0, dirZ = -1 }) end
    for _, p in ipairs(poses) do
        p.speed = 3
        team.track:add(p.x, p.z)
    end
    return team
end

function TestUnloaderDriver:testOnTheTrackInFrontOfTheChopperItFollowsTheTrackBeforeTakingOverThePipe()
    -- measured: the chopper had turned into its next row; its next unloader came along the row before, so it was on
    -- the chopper's track but in front of the chopper; called to the pipe it took over at once, the escort waited for
    -- the chopper to pass it and the chopper waited for an unloader at its pipe: both stood for 31 minutes
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamAfterRowChange()
    local escort = { localX = 0, localZ = 5, speed = 0, moveForwards = true, allowedToDrive = true }
    local c = ctx({ pose = { x = 0, z = 40, dirX = 0, dirZ = 1, speed = 3 }, role = "active", team = team, nav = nav,
                    escortCommand = escort })
    local cmd = d:update(c)
    lu.assertNotEquals(d:getState(), "escort")
    lu.assertTrue(cmd.speed > 0, "it drives on along the track")
    lu.assertTrue(cmd.localZ > 0)
    -- through the turn, behind the chopper in its row: now it takes over
    c.pose = { x = 8, z = 84, dirX = 0, dirZ = -1, speed = 3 }
    lu.assertIs(d:update(c), escort)
    lu.assertEquals(d:getState(), "escort")
end

function TestUnloaderDriver:testCalledToThePipeAtItsPlaceButCrookedItCreepsOnAlongTheTrack()
    -- measured (300 x 150, v41): out of the chopper's turn its unloader stood at its place 12.5 m behind the
    -- standing chopper, still 60 degrees off the track: not behind it (heading), so no escort; at its place, so no
    -- speed; the chopper waited for it for 42 minutes
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    for _ = 1, 20 do
        team:update(0.05, pose(0, 80, 0), pose(0, 60, 0))      -- the chopper stands, waiting for it
    end
    d.state = "following"
    local crooked = { x = 0, z = 67.5, dirX = math.sin(math.rad(60)), dirZ = math.cos(math.rad(60)), speed = 0 }
    local c = ctx({ pose = crooked, role = "active", team = team, nav = nav,
                    escortCommand = { localX = 0, localZ = 5, speed = 0, moveForwards = true, allowedToDrive = true } })
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "following")
    lu.assertTrue(cmd.speed >= UnloaderDriver.DEFAULTS.pipeCreepSpeed, "it creeps on along the track")
    -- but not closer than pipeCreepMin to the chopper
    lu.assertEquals(UnloaderDriver.DEFAULTS.pipeCreepMin, 9)
    c.pose = { x = 0, z = 72, dirX = crooked.dirX, dirZ = crooked.dirZ, speed = 0 }
    lu.assertTrue(d:update(c).speed < UnloaderDriver.DEFAULTS.pipeCreepSpeed)
end

function TestUnloaderDriver:testArrivedBehindTheChopperWithoutATrackItTakesOverThePipe()
    -- measured (300 x 150, v48): right after its corner turn the chopper stood with a track one point long; its
    -- unloader arrived at its place 12 m behind it, was not "on the track", planned anew and drove in circles
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 },
                                                                          isAllowed = function() return true end })
    -- it faces south; its track is 4 cm long, the last bit of its reversing (as measured): no direction to go by
    local south = function(x, z) return { x = x, z = z, dirX = 0, dirZ = -1, speed = 0 } end
    team:update(0.05, south(0, 5), nil)
    for _ = 1, 10 do
        team:update(0.05, south(0, 5.04), nil)
    end
    local nav, d = fakeNav(), UnloaderDriver.new("B")
    local legs = { fakeLeg(1, "toPlace") }
    legs.goal = team:standbyTarget(nil, 12)
    d.state, d.legs, d.legIndex = "approaching", legs, 1
    local escort = { localX = 0, localZ = 5, speed = 1, moveForwards = true, allowedToDrive = true }
    local c = ctx({ pose = south(0, 17), role = "active", team = team, nav = nav, escortCommand = escort })
    d:update(c)                                 -- drives its last bit
    local cmd = d:update(c)                     -- arrived
    lu.assertEquals(d:getState(), "escort")
    lu.assertIs(cmd, escort)
end

function TestUnloaderDriver:testTheNextUnloaderCalledToThePipeInFrontOfTheChopperFollowsTheTrackFirst()
    -- the same when it waited as the next one (following) and is called to the pipe there
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamAfterRowChange()
    local escort = { localX = 0, localZ = 5, speed = 0, moveForwards = true, allowedToDrive = true }
    d.state = "following"
    local c = ctx({ pose = { x = 0, z = 40, dirX = 0, dirZ = 1, speed = 3 }, role = "active", team = team, nav = nav,
                    escortCommand = escort })
    local cmd = d:update(c)
    lu.assertNotEquals(d:getState(), "escort")
    lu.assertTrue(cmd.speed > 0)
end

--- a field leg straight up x = 0 from z = 0 to 100 (points every 2 m), narrow from z = 40 to 80; it is at index `at`
local function narrowLeg(at)
    local path = {}
    for z = 0, 100, 2 do table.insert(path, { x = 0, z = z, yaw = 0 }) end
    local cells = {}
    for z = 40, 80, 2 do cells[NarrowPassages.key(0, z)] = { dx = 0, dz = 1 } end
    local leg = { kind = "field", path = path, index = at, narrow = { { from = 21, to = 41, cells = cells } } }
    function leg:getIndex() return self.index end
    function leg:update() return { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true } end
    function leg:isFinished() return false end
    return leg
end

function TestUnloaderDriver:testBeforeANarrowPassageInUseTheOtherWayItWaits()
    -- decided by the user: a passage only one unloader wide is like a single-lane bridge
    lu.assertEquals(UnloaderDriver.DEFAULTS.passageAsk, 40)
    lu.assertEquals(UnloaderDriver.DEFAULTS.passageWait, 20)     -- the one coming out has room to turn
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    local passages = NarrowPassages.new()
    local other = {}
    for z = 80, 40, -2 do other[NarrowPassages.key(0, z)] = { dx = 0, dz = -1 } end
    lu.assertTrue(passages:request("B", { cells = other }, 5))
    d.state, d.legs, d.legIndex = "toWaiting", { narrowLeg(1) }, 1     -- 80 m before it: drives on
    local c = ctx({ pose = pose(0, 0, 3), role = "idle", nav = nav, passages = passages })
    lu.assertTrue(d:update(c).speed > 0)
    d.legs[1].index = 8                                                -- 26 m before it: may still come closer
    c.pose = pose(0, 14, 3)
    lu.assertTrue(d:update(c).speed > 0)
    d.legs[1].index = 12                                               -- 18 m before it: waits
    c.pose = pose(0, 22, 3)
    lu.assertEquals(d:update(c).speed, 0)
    lu.assertFalse(passages:holds("A"))
    passages:release("B")                                              -- free: in it goes
    lu.assertTrue(d:update(c).speed > 0)
    lu.assertTrue(passages:holds("A"))
    d.legs[1].index = 30                                               -- in it
    c.pose = pose(0, 58, 3)
    d:update(c)
    lu.assertFalse(passages:request("B", { cells = other }, 9), "in it: it drives through")
    -- planning anew while in it (e.g. giving way): it keeps it
    d:startTrip({ narrowLeg(30) }, "toWaiting")
    lu.assertTrue(passages:holds("A"), "replanned in it")
    d.legs[1].index = 45                                               -- through: free again
    c.pose = pose(0, 88, 3)
    d:update(c)
    lu.assertFalse(passages:holds("A"))
end

function TestUnloaderDriver:testOnTheChoppersTrackItWaitsBeforeACutTheFullOneBacksOutOf()
    -- decided by the user (2026-12-06): the full unloader backs out of the cut, the next one waits before it;
    -- one already in the cut backs out first (it cannot wait in it). A holds the cut x = 0, z 40 .. 76, coming south.
    local nav, d, team = fakeNav(), UnloaderDriver.new("B", BEHIND), teamDrivenTo(80)
    local passages = NarrowPassages.new()
    local cells = {}
    for z = 76, 40, -2 do cells[NarrowPassages.key(0, z)] = { dx = 0, dz = -1 } end
    passages:request("A", { cells = cells }, 3, true)
    local escort = { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true }
    d.state = "escort"
    local c = ctx({ pose = pose(0, 55, 0), role = "active", team = team, activePose = pose(0, 55), nav = nav,
                    escortCommand = escort, passages = passages })
    local cmd = d:update(c)
    lu.assertFalse(cmd.moveForwards, "in the cut: it backs out")
    lu.assertTrue(cmd.speed > 0)
    c.pose = pose(0, 30, -1)                    -- out, but the cut 10 m ahead: on until passageWait before it
    cmd = d:update(c)
    lu.assertFalse(cmd.moveForwards)
    lu.assertTrue(cmd.speed > 0)
    c.pose = pose(0, 18, -1)                    -- 22 m before it: waits there
    cmd = d:update(c)
    lu.assertEquals(cmd.speed, 0)
    -- the next one coming along the track stops passageWait before it
    local e = UnloaderDriver.new("C", BEHIND)
    e.state = "following"
    local c2 = ctx({ pose = pose(0, 22, 3), role = "approaching", team = team, activePose = pose(0, 18), nav = nav,
                     passages = passages })
    lu.assertEquals(e:update(c2).speed, 0, "18 m before the cut")
    passages:release("A")                       -- A is out: on they go
    lu.assertTrue(d:update(c).speed > 0)
end

function TestUnloaderDriver:testLeavingItsBayItDrivesTheWayOutOfTheCarParkFirst()
    -- decided by the user: forwards out of the bay, along the aisle, at the end of the lot round to the road; the way
    -- on starts where that ends
    local lot = ParkingLot.new({ origin = { x = 0, z = 0 }, along = { x = 1, z = 0 }, inward = { x = 0, z = -1 }, bays = 3 })
    local b = lot:bays()[2]
    local stop = { x = b.x + math.sin(b.yaw) * 4, z = b.z + math.cos(b.yaw) * 4, yaw = b.yaw, bay = true }
    stop.exit = lot:exitPath(b, stop, 6)
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    d.state, d.spot = "waiting", stop
    local here = { x = stop.x, z = stop.z, dirX = math.sin(b.yaw), dirZ = math.cos(b.yaw), speed = 0 }
    d:update(ctx({ pose = here, role = "idle", nav = nav }))
    d:update(ctx({ pose = here, role = "leaving", fill = 1, nav = nav }))
    lu.assertEquals(d:getState(), "toSilo")
    lu.assertIs(d.legs[1].path, stop.exit, "first the way out of the car park")
    local e = stop.exit[#stop.exit]
    lu.assertAlmostEquals(nav.asked[1].from.x, e.x, 1e-9, "the way to the silo from the end of it")
    lu.assertAlmostEquals(nav.asked[1].from.z, e.z, 1e-9)
end

function TestUnloaderDriver:testLeavingItsBayItKeepsTheTargetOfItsWay()
    -- measured (v65): out of the car park its way had no target any more, so it never noticed its target went stale
    -- and never waited at its handover point
    local lot = ParkingLot.new({ origin = { x = 0, z = 0 }, along = { x = 1, z = 0 }, inward = { x = 0, z = -1 }, bays = 3 })
    local b = lot:bays()[2]
    local stop = { x = b.x + math.sin(b.yaw) * 4, z = b.z + math.cos(b.yaw) * 4, yaw = b.yaw, bay = true }
    stop.exit = lot:exitPath(b, stop, 6)
    local nav, d, team = fakeNav(), UnloaderDriver.new("A"), teamDrivenTo(80)
    d.state, d.spot = "waiting", stop
    local here = { x = stop.x, z = stop.z, dirX = math.sin(b.yaw), dirZ = math.cos(b.yaw), speed = 0 }
    d:update(ctx({ pose = here, role = "idle", nav = nav }))
    d:update(ctx({ pose = here, role = "active", team = team, nav = nav }))
    lu.assertEquals(d:getState(), "approaching")
    lu.assertIs(d.legs[1].path, stop.exit, "first the way out of the car park")
    lu.assertNotNil(d.legs.goal, "the target of its way")
end

function TestUnloaderDriver:testAtAStandingChopperItMakesRoomBehindItForAnotherUnloader()
    -- measured: the inner chopper's unloader stood beside it on the outer chopper's track while the inner chopper
    -- waited for the outer one, and the outer one's next unloader could not get past it
    lu.assertEquals(UnloaderDriver.DEFAULTS.makeRoomBack, 25)
    local nav, d, team = fakeNav(), UnloaderDriver.new("A"), teamDrivenTo(80)
    function nav:reverseTo(from, goal)
        table.insert(self.asked, { what = "reverse", from = from, goal = goal })
        local leg = fakeLeg(3, "reverse")
        local update = leg.update
        function leg:update()
            local c = update(self)
            c.moveForwards = false
            return c
        end
        return leg
    end
    local escort = { localX = 0, localZ = 5, speed = 0, moveForwards = true, allowedToDrive = true }
    local c = ctx({ pose = pose(-7, 78), role = "active", team = team, nav = nav, escortCommand = escort })
    d.state = "escort"
    lu.assertIs(d:update(c), escort)
    c.makeRoom = true
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "makingRoom")
    lu.assertFalse(cmd.moveForwards)
    lu.assertEquals(nav.asked[1].what, "reverse")
    lu.assertAlmostEquals(nav.asked[1].goal.x, 0, 1e-6)
    lu.assertAlmostEquals(nav.asked[1].goal.z, 80 - 25, 0.5)
    lu.assertFalse(d:isInPositionFor(team), "the chopper waits for it")
    for _ = 1, 5 do d:update(c) end
    lu.assertEquals(d:update(c).speed, 0, "it waits behind the chopper")
    c.makeRoom = false
    lu.assertIs(d:update(c), escort, "back to the pipe")
    lu.assertEquals(d:getState(), "escort")
end

function TestUnloaderDriver:testItGivesUpMakingRoomIfSomebodyIsInTheWayBehindIt()
    local nav, d, team = fakeNav(), UnloaderDriver.new("A"), teamDrivenTo(80)
    function nav:reverseTo()
        local path = {}
        for s = 0, 25, 0.5 do
            table.insert(path, { x = -7 + 7 * s / 25, z = 78 - s, forward = false })
        end
        local leg = PathFollower.new(path, { speed = 1.5 })
        leg.kind, leg.path = "field", path
        return leg
    end
    local escort = { localX = 0, localZ = 5, speed = 0, moveForwards = true, allowedToDrive = true }
    local c = ctx({ pose = { x = -7, z = 78, dirX = 0, dirZ = 1, speed = 0 }, role = "active", team = team, nav = nav,
                    escortCommand = escort, makeRoom = true,
                    traffic = { { id = "N", x = -5, z = 70, speed = 0 } } })     -- its own next one, behind it
    d.state = "escort"
    for _ = 1, 70 do d:update(c) end
    lu.assertEquals(d:getState(), "escort", "after a few seconds it stays at the pipe")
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

--- a field leg along a straight line from (x0, z0) in the direction (dx, dz), `len` m long (a real PathFollower)
local function lineLeg(x0, z0, dx, dz, len)
    local l = math.sqrt(dx * dx + dz * dz)
    local path = {}
    for s = 0, len, 0.5 do
        table.insert(path, { x = x0 + dx / l * s, z = z0 + dz / l * s, forward = true })
    end
    local leg = PathFollower.new(path, { speed = 4 })
    leg.kind = "field"
    return leg
end

--- navigator whose ways are field legs from lineLeg; records the obstacles it was given for every plan
local function lineNav(dx, dz, noWay)
    local nav = { asked = {}, obstacles = {} }
    function nav:setObstacles(o)
        self.obstacles = o or {}
    end
    local function record(what, from, goal)
        local copy = {}
        for i, o in ipairs(nav.obstacles) do copy[i] = o end
        table.insert(nav.asked, { what = what, from = from, goal = goal, obstacles = copy })
    end
    function nav:tripToSilo(from)
        record("silo", from)
        if noWay and noWay() then return nil end
        return { lineLeg(from.x, from.z, dx, dz, 60) }
    end
    function nav:tripTo(from, goal)
        record("to", from, goal)
        if noWay and noWay() then return nil end
        return { lineLeg(from.x, from.z, dx, dz, 60) }
    end
    function nav:eta() return 10 end
    return nav
end

--- runs `n` updates of 0.05 s with the context c; returns the last command
local function run(d, c, n)
    local cmd
    for _ = 1, n do
        cmd = d:update(c)
    end
    return cmd
end

function TestUnloaderDriver:testTrafficDefaults()
    local p = UnloaderDriver.DEFAULTS
    lu.assertEquals(p.yieldClearance, 5)       -- m, unloader to unloader (agreed hard limit)
    lu.assertEquals(p.patience, 3)             -- s standing for another one before it gives way
    lu.assertEquals(p.avoidRadius, 3.5)        -- m, the one it gives way to is kept this clear of when planning
    lu.assertEquals(p.backOffDistance, 6)      -- m it backs off when there is no way round
end

function TestUnloaderDriver:testItDrivesOnWhenItsWayPassesAStandingVehicleFarEnough()
    -- it still faces north, its way turns north-east: the vehicle 10 m ahead is 7 m off its way
    local nav, d = lineNav(1, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "B", x = 0, z = 10, speed = 0 } } })
    lu.assertTrue(d:update(c).speed > 0)
    lu.assertNil(d:blockedBy())
end

function TestUnloaderDriver:testItDoesNotStandForAVehicleItsWayLeadsAwayFrom()
    -- measured (300 x 150, v40): in the chopper's corner turn its unloader was within the chopper's clearance already;
    -- every way started there, so it stood for the chopper for good (and the chopper waited for it)
    local nav, d = lineNav(-1, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "c1", x = 3, z = 1, speed = 0, clearance = 8.5, radius = 7 } } })
    lu.assertTrue(d:update(c).speed > 0)
    lu.assertNil(d:blockedBy())
end

function TestUnloaderDriver:testItStopsBeforeItsFrontWouldReachAChopper()
    -- its pose (rear axle) keeps the clearance, but its tractor's front (yieldFront ahead of it) would come within
    -- the chopper's circle (radius): measured (v46), the front hit the standing chopper's rear
    lu.assertEquals(UnloaderDriver.DEFAULTS.yieldFront, 4)
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "c1", x = 0, z = 21, speed = 0, clearance = 8.5, radius = 7 } } })
    lu.assertEquals(d:update(c).speed, 0, "12 m on, its front is 5 m from the chopper's middle")
    lu.assertEquals(d:blockedBy(), "c1")
    -- unloaders (no radius) only by their pose, as before
    local e = UnloaderDriver.new("B")
    local c2 = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = lineNav(0, 1),
                     traffic = { { id = "C", x = 0, z = 18, speed = 0 } } })
    lu.assertTrue(e:update(c2).speed > 0)
end

function TestUnloaderDriver:testItStopsForAVehicleCloseToItsWayAhead()
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "B", x = 2, z = 9, speed = 0 } } })
    lu.assertEquals(d:update(c).speed, 0)
    lu.assertEquals(d:blockedBy(), "B")
    c.traffic = { { id = "B", x = 6, z = 9, speed = 0 } }        -- 6 m beside its way: it passes
    lu.assertTrue(d:update(c).speed > 0)
    c.traffic = { { id = "B", x = 1, z = -6, speed = 0 } }       -- behind it
    lu.assertTrue(d:update(c).speed > 0)
end

function TestUnloaderDriver:testItQueuesBehindAMovingVehicle()
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "B", x = 0, z = 8, speed = 2, dirX = 0, dirZ = 1 } } })
    lu.assertEquals(run(d, c, 200).speed, 0, "10 s behind a moving one")
    lu.assertEquals(#nav.asked, 1, "it does not plan round a moving one")
end

function TestUnloaderDriver:testAfterAFewSecondsItDrivesRoundAStandingVehicle()
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "B", x = 1, z = 9, speed = 0 } } })
    run(d, c, 50)                                               -- 2.5 s
    lu.assertEquals(#nav.asked, 1)
    run(d, c, 15)                                               -- 3.25 s
    lu.assertEquals(#nav.asked, 2, "it plans again")
    local o = nav.asked[2].obstacles[1]
    lu.assertNotNil(o, "round the standing one")
    lu.assertEquals({ o.x, o.z }, { 1, 9 })
    lu.assertTrue(o.r <= UnloaderDriver.DEFAULTS.avoidRadius)
    lu.assertTrue(math.sqrt(1 + 81) - o.r >= 2, "its own place stays outside the circle")
end

function TestUnloaderDriver:testAVehicleMayAskForMoreRoom()
    -- a chopper is longer than an unloader: its entry asks for more clearance and a bigger circle round it
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "c1", x = 5.5, z = 12, speed = 0, clearance = 6, radius = 5 } } })
    lu.assertEquals(d:update(c).speed, 0)
    run(d, c, 70)
    lu.assertEquals(nav.asked[2].obstacles[1].r, 5)
end

function TestUnloaderDriver:testItForgetsAPlaceToAvoidOnceThatVehicleHasMovedOn()
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "B", x = 1, z = 9, speed = 0 } } })
    run(d, c, 65)
    lu.assertEquals(#nav.asked[2].obstacles, 1)
    c.traffic = { { id = "B", x = 2.5, z = 12.5, speed = 0 } }   -- B moved on (and stands in the way again)
    run(d, c, 65)
    lu.assertEquals(#nav.asked, 3)
    lu.assertEquals(#nav.asked[3].obstacles, 1, "only where B is now")
    lu.assertEquals(nav.asked[3].obstacles[1].z, 12.5)
end

function TestUnloaderDriver:testInAHeadOnStandoffTheFullUnloaderHasPriority()
    local navA, full = lineNav(0, 1), UnloaderDriver.new("A")
    local navB, empty = lineNav(0, -1), UnloaderDriver.new("B")
    local cA = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = navA })
    local cB = ctx({ pose = { x = 0, z = 9, dirX = 0, dirZ = -1, speed = 0 }, role = "idle", nav = navB,
                     waitingSpot = function() return { x = 0, z = -100, yaw = math.pi } end })
    for _ = 1, 70 do                                            -- 3.5 s, both see each other
        cA.traffic = { { id = "B", x = 0, z = 9, speed = 0, blockedBy = empty:blockedBy(), priority = empty:priority() } }
        cB.traffic = { { id = "A", x = 0, z = 0, speed = 0, blockedBy = full:blockedBy(), priority = full:priority() } }
        full:update(cA)
        empty:update(cB)
    end
    lu.assertTrue(full:priority() > empty:priority())
    lu.assertEquals(#navA.asked, 1, "the full one waits")
    lu.assertEquals(#navB.asked, 2, "the empty one gives way")
    lu.assertEquals(navB.asked[2].obstacles[1].z, 0)
end

function TestUnloaderDriver:testInAStandoffTheOneWithPriorityAlsoGivesWayIfTheOtherCannot()
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "B", x = 0, z = 9, speed = 0, blockedBy = "A", priority = 1 } } })
    run(d, c, 70)
    lu.assertEquals(#nav.asked, 1)
    run(d, c, 60)                                               -- 6.5 s
    lu.assertEquals(#nav.asked, 2)
end

function TestUnloaderDriver:testWithoutAWayRoundItBacksOffALittle()
    local noWay = false
    local nav, d = lineNav(0, 1, function() return noWay end), UnloaderDriver.new("B")
    nav.isDrivable = function() return true end
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav,
                    traffic = { { id = "A", x = 0, z = 8, speed = 0, blockedBy = "B", priority = 3 } } })
    run(d, c, 2)
    noWay = true
    local cmd = run(d, c, 62)
    lu.assertFalse(cmd.moveForwards, "it reverses")
    lu.assertTrue(cmd.speed > 0)
    -- backed off far enough: it stops reversing and plans again
    c.pose = pose(0, -UnloaderDriver.DEFAULTS.backOffDistance - 0.1)
    local asked = #nav.asked
    noWay = false
    c.traffic = {}
    cmd = d:update(c)
    lu.assertTrue(cmd.moveForwards ~= false)
    lu.assertTrue(#nav.asked > asked)
end

function TestUnloaderDriver:testItDoesNotBackOffIntoAnotherVehicleOrOffTheDrivableGround()
    local nav, d = lineNav(0, 1, function() return true end), UnloaderDriver.new("B")
    nav.isDrivable = function(x, z) return z > -3 end
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav,
                    traffic = { { id = "A", x = 0, z = 8, speed = 0, blockedBy = "B", priority = 3 } } })
    local cmd = run(d, c, 80)
    lu.assertEquals(cmd.speed, 0)
    nav.isDrivable = function() return true end
    c.traffic = { { id = "A", x = 0, z = 8, speed = 0, blockedBy = "B", priority = 3 }, { id = "C", x = 0, z = -6, speed = 0 } }
    cmd = run(d, c, 80)
    lu.assertEquals(cmd.speed, 0)
end

function TestUnloaderDriver:testItNeverBacksOffOntoTheRoad()
    -- measured: one gave way to a parked unloader at the car park and backed off onto the near lane, where it stood
    -- for 46 minutes (agreed: nobody stands on the road)
    local nav, d = lineNav(0, 1, function() return true end), UnloaderDriver.new("B")
    nav.isDrivable = function() return true end
    nav.isOnFieldOrStrip = function(x, z) return z > -3 end          -- behind it the road
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav,
                    traffic = { { id = "A", x = 0, z = 8, speed = 0, blockedBy = "B", priority = 3 } } })
    local cmd = run(d, c, 80)
    lu.assertEquals(cmd.speed, 0)
    lu.assertNil(d.backOff)
end

function TestUnloaderDriver:testOneThatGivesWayKeepsMakingRoomWhileTheOtherStandsForIt()
    local noWay = false
    local nav, d = lineNav(0, 1, function() return noWay end), UnloaderDriver.new("B")
    nav.isDrivable = function() return true end
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav,
                    traffic = { { id = "A", x = 0, z = 8, speed = 0, blockedBy = "B", priority = 3 } } })
    run(d, c, 2)
    noWay = true
    run(d, c, 60)
    lu.assertEquals(d:trafficInfo().givingWayTo, "A")
    lu.assertFalse(d:update(c).moveForwards)
    -- backed off; A still stands for it: it backs off again at once
    c.pose = pose(0, -UnloaderDriver.DEFAULTS.backOffDistance - 0.1)
    c.traffic[1].z = 2
    local cmd = d:update(c)
    lu.assertFalse(cmd.moveForwards)
    lu.assertTrue(cmd.speed > 0)
    -- A no longer stands for it: it does not back off any further
    c.pose = pose(0, -2 * UnloaderDriver.DEFAULTS.backOffDistance - 0.2)
    c.traffic[1].blockedBy = nil
    cmd = d:update(c)
    lu.assertTrue(cmd.moveForwards ~= false or cmd.speed == 0)
end

function TestUnloaderDriver:testItWaitsForOneThatMakesRoomForIt()
    local nav, d = lineNav(0, 1), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav,
                    traffic = { { id = "B", x = 0, z = 9, speed = 0, priority = 1, givingWayTo = "A" } } })
    run(d, c, 200)                                              -- 10 s
    lu.assertEquals(#nav.asked, 1, "it does not plan round the one making room for it")
    run(d, c, 420)                                              -- 31 s: it does not wait for ever
    lu.assertTrue(#nav.asked > 1)
end

function TestUnloaderDriver:testAFullUnloaderWithoutAWayOutFollowsTheChoppersTrack()
    -- in a cut it cannot turn round: it follows to the end of the row, then leaves (field_logistics.feature)
    local nav, d, team = lineNav(0, 1, function() return true end), UnloaderDriver.new("A"), teamDrivenTo(80)
    local c = ctx({ pose = pose(0, 40, 0), role = "leaving", fill = 1, team = team, activePose = pose(-7, 78), nav = nav })
    local cmd = d:update(c)
    lu.assertEquals(d:getState(), "toSilo")
    lu.assertTrue(cmd.speed > 0, "it follows the track")
    lu.assertTrue(cmd.moveForwards)
    run(d, c, 45)
    lu.assertTrue(#nav.asked >= 2, "it keeps looking for a way out")
end

function TestUnloaderDriver:testWithoutAWayItTriesAgainLessAndLessOften()
    -- planning costs frame time: 2 s, 4 s, 8 s, then every 10 s
    lu.assertEquals(UnloaderDriver.DEFAULTS.maxReplanSteps, 200)
    local noWay = true
    local nav, d = lineNav(0, 1, function() return noWay end), UnloaderDriver.new("A")
    local c = ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav })
    run(d, c, 600)                                              -- 30 s
    lu.assertTrue(#nav.asked <= 6, #nav.asked .. " plans in 30 s")
    lu.assertTrue(#nav.asked >= 4)
    noWay = false
    run(d, c, 200)
    lu.assertNotNil(d.legs, "found a way again")
end

function TestUnloaderDriver:testTooCloseToPlanRoundItItBacksOffFirst()
    -- measured: an escort drove right up to an unloader queuing for it (1 m apart); planning round it is not
    -- possible from there, so the one that gives way backs off first
    local nav, d = lineNav(0, 1), UnloaderDriver.new("B")
    nav.isDrivable = function() return true end
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav,
                    traffic = { { id = "A", x = 0.3, z = 1.1, speed = 0, blockedBy = "B", priority = 3 } } })
    local cmd
    for _ = 1, 64 do cmd = d:update(c) end
    lu.assertFalse(cmd.moveForwards, "it backs off")
    lu.assertEquals(d:trafficInfo().givingWayTo, "A")
end

function TestUnloaderDriver:testThePriorityFollowsWhatItIsDoing()
    local d = UnloaderDriver.new("A")
    d.state = "toSilo"
    local toSilo = d:priority()
    d.state = "approaching"
    local approaching = d:priority()
    d.state = "toWaiting"
    local toWaiting = d:priority()
    lu.assertTrue(toSilo > approaching and approaching > toWaiting)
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

function TestUnloaderDriver:testEveryChangeOfStateIsLoggedWithItsReason()
    -- decided by the user: every change of mode has a named reason, in an event log
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    local events = {}
    d.onEvent = function(e) table.insert(events, e) end
    local c = ctx({ pose = pose(-7, 78), role = "leaving", fill = 1, nav = nav })
    d:update(c)
    lu.assertEquals(#events, 1)
    lu.assertEquals({ events[1].kind, events[1].from, events[1].to }, { "state", "waiting", "toSilo" })
    lu.assertStrContains(events[1].why, "full")
    d:update(c)
    lu.assertEquals(#events, 1, "no change, no entry")
    for _ = 1, 5 do d:update(c) end
    lu.assertEquals(events[#events].to, "unloading")
    lu.assertStrContains(events[#events].why, "at the silo")
    for _, e in ipairs(events) do
        lu.assertTrue(e.why ~= nil and e.why ~= "", "a reason for " .. tostring(e.to))
    end
end

function TestUnloaderDriver:testOnTheChoppersTrackItDropsTheWayItCameBy()
    -- seen: an unloader at its chopper's pipe still had its way to the car park; the animation showed that as its
    -- target. A way it no longer drives is dropped.
    local nav, d, team = fakeNav(), UnloaderDriver.new("B", BEHIND), teamDrivenTo(80)
    local c = ctx({ pose = pose(-10, 0), role = "idle", nav = nav })
    d:update(c)
    lu.assertNotNil(d.legs, "on its way to its waiting place")
    c.role, c.team, c.activePose = "approaching", team, pose(-7, 78)
    c.pose = pose(0, 50, 3)
    d:update(c)
    lu.assertEquals(d:getState(), "following")
    lu.assertNil(d.legs)
    c.role = "active"
    c.escortCommand = { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true }
    d.legs = { fakeLeg(5, "old") }
    d:update(c)
    lu.assertEquals(d:getState(), "escort")
    lu.assertNil(d.legs)
end

function TestUnloaderDriver:testOnItsWayToWaitItStopsAtTheEndOfItsWay()
    -- measured: unloaders reached their bay at 4 m/s and came to rest 1.8 m beyond it; the last leg of the way to a
    -- place where it waits brakes to stand there (PathFollower stopAtEnd), the other trips run on into what follows
    local stops = {}
    local function stoppingLeg(name)
        local leg = fakeLeg(2, name)
        function leg:setStopAtEnd(on) stops[name] = on end
        return leg
    end
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    function nav:tripTo() return { stoppingLeg("first"), stoppingLeg("last") } end
    function nav:tripToSilo() return { stoppingLeg("toRoad"), stoppingLeg("road") } end
    d:update(ctx({ pose = pose(50, -20), role = "idle", nav = nav }))
    lu.assertEquals(d:getState(), "toWaiting")
    lu.assertTrue(stops.last)
    lu.assertNil(stops.first)
    d = UnloaderDriver.new("B")
    d:update(ctx({ pose = pose(50, -20), role = "leaving", fill = 1, nav = nav }))
    lu.assertNil(stops.road, "to the silo: the silo bay is no place it stops for long")
end

function TestUnloaderDriver:testItDrivesToWhereItCanGetOntoTheChoppersTrackNearest()
    -- decided by the user: not to where the chopper is now (by the time it is there the chopper has moved on and the
    -- target is wrong), but onto the track the chopper has driven, where it can get onto it first; that point stays
    -- where it is. From there it follows the track and catches up.
    lu.assertEquals(UnloaderDriver.DEFAULTS.entryStep, 10)
    local nav, d, team = fakeNav(), UnloaderDriver.new("B", { approach = "trailEntry" }), teamDrivenTo(200)
    local c = ctx({ pose = { x = -30, z = 60, dirX = 1, dirZ = 0, speed = 0 }, role = "active", team = team, nav = nav })
    d:update(c)
    lu.assertEquals(d:getState(), "approaching")
    local goal = nav.asked[1].goal
    lu.assertAlmostEquals(goal.x, 0, 0.5)
    lu.assertTrue(math.abs(goal.z - 60) <= UnloaderDriver.DEFAULTS.entryStep / 2 + 0.5, "z " .. goal.z)
    lu.assertAlmostEquals(goal.yaw, 0, 1e-6, "facing the way the chopper drove")
end

function TestUnloaderDriver:testItMayGetOntoTheChoppersCourseAheadWhereTheChopperWillHavePassed()
    -- decided by the user: the point it gets onto may also lie on the chopper's course ahead, where the chopper will
    -- at least have been by the time it gets there (counted with half the chopper's speed), the earliest such point
    local nav, d = fakeNav(), UnloaderDriver.new("B", { approach = "trailEntry" })
    local team = HarvestTeam.new(SimCourses.straight(400, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
    for z = 0, 80, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    local c = ctx({ pose = { x = -30, z = 150, dirX = 0, dirZ = -1, speed = 0 }, role = "active", team = team, nav = nav })
    d:update(c)
    local goal = nav.asked[1].goal
    lu.assertAlmostEquals(goal.x, 0, 0.5)
    lu.assertTrue(goal.z > 80 and goal.z < 120, "on the course ahead of the chopper, z " .. goal.z)
    -- the chopper has passed it (with half its speed) before the unloader gets there
    local eta = nav:eta(c.pose, goal)
    lu.assertTrue(goal.z + UnloaderDriver.DEFAULTS.pipeApproachBacks[1] <= 80 + 0.5 * 3 * eta + 1e-6)
end

function TestUnloaderDriver:testWhileTheChopperStandsOnlyItsTrackCounts()
    local nav, d = fakeNav(), UnloaderDriver.new("B", { approach = "trailEntry" })
    local team = HarvestTeam.new(SimCourses.straight(400, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
    for z = 0, 80, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    team:update(0.05, pose(0, 80, 0), nil)                  -- it stands
    local c = ctx({ pose = { x = -30, z = 150, dirX = 0, dirZ = -1, speed = 0 }, role = "active", team = team, nav = nav })
    d:update(c)
    lu.assertTrue(nav.asked[1].goal.z <= 80 - UnloaderDriver.DEFAULTS.pipeApproachBacks[1] + 0.5)
end

-- checking the plan before arriving (the measured "miss": it found out at the end of its way that its target had
-- gone stale and drove on for hundreds of metres; a correction before arriving costs nothing)

--- a chopper driven up x = 0 to z = zEnd on a 400 m course
local function longTeam(zEnd)
    local team = HarvestTeam.new(SimCourses.straight(400, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
    for z = 0, zEnd, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    return team
end

local function longNav()
    local nav = fakeNav()
    function nav:tripTo(from, goal)
        table.insert(self.asked, { what = "to", from = from, goal = goal })
        return { fakeLeg(100000, "long") }
    end
    return nav
end

function TestUnloaderDriver:testItPlansAnewBeforeArrivingWhenTheChoppersPlaceHasMovedOn()
    local p = UnloaderDriver.DEFAULTS
    lu.assertEquals({ p.replanCheck, p.replanStale, p.replanMinLeft, p.replanLock }, { 1, 40, 30, 8 })
    local nav, d, team = longNav(), UnloaderDriver.new("B", BEHIND), longTeam(80)
    local events = {}
    d.onEvent = function(e) table.insert(events, e) end
    local c = ctx({ pose = pose(-60, 0), role = "active", team = team, nav = nav })
    d:update(c)
    lu.assertEquals(#nav.asked, 1)
    local firstGoal = nav.asked[1].goal
    -- the chopper drives on 60 m: its place behind it is 60 m from where the unloader is heading
    for z = 80.5, 140, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    for _ = 1, 30 do d:update(c) end                               -- 1.5 s
    lu.assertEquals(#nav.asked, 2, "planned anew")
    lu.assertTrue(nav.asked[2].goal.z > firstGoal.z + 40)
    lu.assertStrContains(events[#events].why, "planned anew before arriving")
    -- not again right away (replanLock), although the chopper moves on again
    for z = 140.5, 200, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    for _ = 1, 60 do d:update(c) end                               -- 3 s
    lu.assertEquals(#nav.asked, 2)
end

function TestUnloaderDriver:testCloseToItsTargetItDoesNotPlanAnew()
    local nav, d, team = longNav(), UnloaderDriver.new("B"), longTeam(80)
    local c = ctx({ pose = pose(-10, 60), role = "active", team = team, nav = nav })
    d:update(c)
    local g = nav.asked[1].goal
    c.pose = pose(g.x - 20, g.z)                                   -- 20 m before its target
    for z = 80.5, 140, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    for _ = 1, 30 do d:update(c) end
    lu.assertEquals(#nav.asked, 1)
end

function TestUnloaderDriver:testFarFromItsChopperItDoesNotEscortButPlansAWay()
    -- measured (v27, A2 at 16:33): at the pipe in name, but 62 m behind its chopper and facing away; the escort steered
    -- at full lock straight for its place, through the standing crop, and it got stuck there for 200 s. The escort
    -- only steers close to the chopper (escortLeash); further away it plans a way (the planner keeps off the crop)
    lu.assertEquals(UnloaderDriver.DEFAULTS.escortLeash, 30)
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    local escort = { localX = 5, localZ = -1, speed = 4, moveForwards = true, allowedToDrive = true }
    d.state = "escort"
    local c = ctx({ pose = { x = 10, z = 20, dirX = 0, dirZ = -1, speed = 0 }, role = "active", team = team, nav = nav,
                    escortCommand = escort })
    local cmd = d:update(c)
    lu.assertNotEquals(cmd, escort)
    lu.assertEquals(d:getState(), "approaching")
    lu.assertEquals(#nav.asked, 1, "a planned way")
    -- close to it: the escort again
    d.state = "escort"
    c.pose = pose(-7, 75, 3)
    lu.assertIs(d:update(c), escort)
end

function TestUnloaderDriver:testWhenPlanningAnewFailsItKeepsTheWayItHas()
    -- measured (v28, A4 at 16:30 on the road from the silo): planning anew failed and it was left without a way
    local nav, d, team = longNav(), UnloaderDriver.new("B", BEHIND), longTeam(80)
    local c = ctx({ pose = pose(-60, 0), role = "active", team = team, nav = nav })
    d:update(c)
    local legs = d.legs
    lu.assertNotNil(legs)
    function nav:tripTo(from, goal)
        table.insert(self.asked, { what = "to", from = from, goal = goal })
        return nil
    end
    for z = 80.5, 140, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    for _ = 1, 30 do d:update(c) end
    lu.assertTrue(#nav.asked >= 2, "it tried")
    lu.assertIs(d.legs, legs, "and drives on on the way it had")
end

function TestUnloaderDriver:testWhenTheEscortWouldTurnItRoundItPlansAWayInstead()
    -- measured (v27, A2 at 16:10): its place moved behind it; the escort turned it round at full lock without looking
    -- at the ground or the traffic: through the lane of another team's chopper (a collision) and 62 m away
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    local turn = { localX = 5.4, localZ = 0, speed = 2, moveForwards = true, allowedToDrive = true, turnAround = true }
    d.state = "escort"
    local c = ctx({ pose = pose(-7, 70, 2), role = "active", team = team, nav = nav, escortCommand = turn })
    local cmd = d:update(c)
    lu.assertNotEquals(cmd, turn)
    lu.assertEquals(d:getState(), "approaching")
    lu.assertEquals(#nav.asked, 1)
end

function TestUnloaderDriver:testStuckBesideItsWaitingChopperItPlansAWayToItsPlace()
    -- measured (v55, H1 at the west corner): the escort could not bring it into the pipe's reach (no drivable ground
    -- for it), the chopper waited for it, both stood for 50 minutes. After escortStall s it plans a way instead.
    local nav, d, team = fakeNav(), UnloaderDriver.new("B"), teamDrivenTo(80)
    local stalled = { localX = 0, localZ = 5, speed = 0, moveForwards = true, allowedToDrive = true, stalled = true }
    d.state = "escort"
    local c = ctx({ pose = pose(-7, 70, 0), role = "active", team = team, nav = nav, escortCommand = stalled })
    d:update(c)
    lu.assertEquals(#nav.asked, 0, "not at once")
    for _ = 1, math.ceil(UnloaderDriver.DEFAULTS.escortStall / 0.05) + 1 do
        d:update(c)
    end
    lu.assertTrue(#nav.asked >= 1, "it plans a way to its place")
end

function TestUnloaderDriver:testALegThatFailsMakesItPlanAgain()
    -- backing the trailer round a bend may fail (about to jackknife): it plans anew from where it is
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    local failing = { kind = "field", failed = true }
    function failing:update() return { localX = 0, localZ = -5, speed = 1, moveForwards = false, allowedToDrive = true } end
    function failing:isFinished() return true end
    d.state, d.legs, d.legIndex = "toSilo", { failing, fakeLeg(2, "road") }, 1
    local cmd = d:update(ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav }))
    lu.assertNil(d.legs, "the failed way is dropped")
    d:update(ctx({ pose = pose(0, 0), role = "leaving", fill = 1, nav = nav }))
    lu.assertTrue(#nav.asked >= 1, "it planned anew")
    lu.assertTrue(cmd.allowedToDrive == false or cmd.moveForwards ~= false, "not on with the failed manoeuvre")
end

-- making way for a stuck vehicle (StuckWatch, decided by the user: stuck vehicles must get unstuck) -------------

function TestUnloaderDriver:testItMakesWayAwayFromTheStuckOneAndThenLetsItPass()
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    nav.isDrivable = function() return true end
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav })
    d:update(c)
    -- the stuck chopper is in front of it: it backs off
    lu.assertTrue(d:clearWayFor("H1", { x = 0, z = 8 }))
    local cmd = d:update(c)
    lu.assertFalse(cmd.moveForwards, "away from it: backwards")
    lu.assertTrue(cmd.speed > 0)
    -- far enough: it stands and lets it pass
    c.pose = pose(0, -UnloaderDriver.DEFAULTS.clearDistance - 0.1)
    cmd = d:update(c)
    lu.assertEquals(cmd.speed, 0)
    lu.assertEquals(d:trafficInfo().givingWayTo, "H1")
    -- after clearWait it goes on
    for _ = 1, math.ceil(UnloaderDriver.DEFAULTS.clearWait / 0.05) + 1 do cmd = d:update(c) end
    lu.assertTrue(cmd.speed > 0)
end

function TestUnloaderDriver:testTheStuckOneBehindItMakesItGoForwards()
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    nav.isDrivable = function() return true end
    local c = ctx({ pose = pose(0, 0), role = "idle", nav = nav })
    d:update(c)
    lu.assertTrue(d:clearWayFor("H1", { x = 0, z = -9 }))
    local cmd = d:update(c)
    lu.assertTrue(cmd.moveForwards)
    lu.assertTrue(cmd.speed > 0)
end

function TestUnloaderDriver:testWhereItCannotMoveAwayItSaysSo()
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    nav.isDrivable = function(x, z) return z > -1 end                -- nothing drivable behind it
    d:update(ctx({ pose = pose(0, 0), role = "idle", nav = nav }))
    lu.assertFalse(d:clearWayFor("H1", { x = 0, z = 8 }))
end

function TestUnloaderDriver:testAsALastResortItMakesWayThroughStandingCropButNeverOntoTheRoad()
    -- measured (v32): behind it standing crop, in front the stuck chopper: it stood for 47 minutes. Standing crop
    -- is expensive, not forbidden (the user's loss); being stuck for ever is worse
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    nav.isDrivable = function(x, z) return z > -1 end                -- crop behind it
    nav.isOnFieldOrStrip = function() return true end
    d:update(ctx({ pose = pose(0, 0), role = "idle", nav = nav }))
    lu.assertTrue(d:clearWayFor("H1", { x = 0, z = 8 }))
    lu.assertFalse(d:update(ctx({ pose = pose(0, 0), role = "idle", nav = nav })).moveForwards)
    -- the road behind it: no
    d = UnloaderDriver.new("A")
    nav.isOnFieldOrStrip = function(x, z) return z > -3 end
    d:update(ctx({ pose = pose(0, 0), role = "idle", nav = nav }))
    lu.assertFalse(d:clearWayFor("H1", { x = 0, z = 8 }))
end

function TestUnloaderDriver:testWhileTheRememberedTrackIsEmptyTheChoppersPlaceCounts()
    -- measured (v33): the chopper's track was cut in its turn; with no track the unloader 280 m away counted as near
    -- it, the escort steered it there blindly and the chopper waited for it for 45 minutes
    local team, d = teamDrivenTo(80), UnloaderDriver.new("A")
    team.track = HarvesterTrail.new()
    lu.assertFalse(d:nearChopper(team, pose(-3, 500)), "280 m away is not near")
    lu.assertTrue(d:nearChopper(team, pose(-7, 78)))
    lu.assertFalse(d:behindChopper(team, pose(0, 120)), "ahead of it is not behind it")
    lu.assertTrue(d:behindChopper(team, pose(-7, 70)))
end

function TestUnloaderDriver:testFarBehindItsChopperOnItsTrackItFollowsTheTrackAndDoesNotFlipToTheEscort()
    -- measured (v34): 280 m behind its chopper on its track it went following -> escort -> following ... every
    -- update (behind it: escort; not near it: following), crept along and its chopper waited for it for 45 minutes
    local team, d = teamDrivenTo(150), UnloaderDriver.new("A")
    local nav = fakeNav()
    local escort = { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true, escort = true }
    local c = ctx({ pose = pose(0, 40, 3), role = "active", team = team, nav = nav, escortCommand = escort })
    local changes, last = 0, nil
    for _ = 1, 20 do
        d:update(c)
        if last and d:getState() ~= last then changes = changes + 1 end
        last = d:getState()
    end
    lu.assertEquals(d:getState(), "following")
    lu.assertEquals(changes, 0, "no change of mode without a reason")
end

function TestUnloaderDriver:testOnTheRoadItMakesWayStraightBackOnItsLaneAsTheLastResort()
    -- measured (v35): at the turn into the silo road a full unloader turning in met it head on; it could not back
    -- off (never onto the road) and both stood for 47 minutes. Straight back on its own lane it may.
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    nav.isDrivable = function() return true end                      -- the road is drivable
    nav.isOnFieldOrStrip = function() return false end               -- it is on the road
    d:update(ctx({ pose = pose(0, 0), role = "idle", nav = nav }))
    lu.assertTrue(d:clearWayFor("B", { x = 0, z = 8 }))
    lu.assertFalse(d:update(ctx({ pose = pose(0, 0), role = "idle", nav = nav })).moveForwards)
end

function TestUnloaderDriver:testOnTheRoadItsLaneCountsWhereTheFieldMapEnds()
    -- measured (v37): the silo road is not on the navigator's field map (isDrivable), only its lanes are known
    local nav, d = fakeNav(), UnloaderDriver.new("A")
    nav.isDrivable = function() return false end
    nav.isOnFieldOrStrip = function() return false end
    function nav:laneDirectionAt(x) return math.abs(x) < 2 and 0 or nil, math.abs(x) < 2 and -1 or nil end
    d:update(ctx({ pose = pose(0, 0), role = "idle", nav = nav }))
    lu.assertTrue(d:clearWayFor("B", { x = 0, z = 8 }))
end
