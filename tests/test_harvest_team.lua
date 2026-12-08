--[[
HarvestTeam: one chopper and its unloader. Everything the two decide per frame lives here, so the game and the
simulation run the same logic; the caller only passes poses in and applies the commands.
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/HarvesterDriver",
                     "harvest/HarvesterTrail", "harvest/ChopperEscort", "harvest/HarvestTeam" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Courses.lua")

local DRIVER = { workingSpeed = 3, turnSpeed = 2 }

--- a straight course with standing crop on both sides (opening cut)
local function openingCut(length)
    local course = SimCourses.straight(length, 2)
    for _, wp in ipairs(course.waypoints) do
        wp.harvestedSide = false
    end
    return course
end

--- pose facing +z
local function pose(x, z, speed)
    return { x = x, z = z, dirX = 0, dirZ = 1, speed = speed or 0 }
end

TestHarvestTeam = {}

function TestHarvestTeam:testWaitsForItsStartDelay()
    local course = SimCourses.straight(100, 2, "right")
    course.startDelay = 30                       -- m: 10 s at 3 m/s
    local team = HarvestTeam.new(course, { driver = DRIVER })
    local h, u = team:update(0.1, pose(0, 0), pose(-7, -2))
    lu.assertFalse(h.allowedToDrive)
    lu.assertEquals(u.speed, 0)
    lu.assertTrue(team:isWaiting())
    for _ = 1, 100 do
        h, u = team:update(0.1, pose(0, 0), pose(-7, -2))
    end
    lu.assertFalse(team:isWaiting())
    lu.assertTrue(h.allowedToDrive)
    lu.assertTrue(h.speed > 0)
end

function TestHarvestTeam:testTheFieldCoordinatorLimitsTheChopper()
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER })
    team:setHarvesterLimit(1.5, false)
    local h = team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertAlmostEquals(h.speed, 1.5, 1e-9)
    team:setHarvesterLimit(nil, true)
    h = team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(h.speed, 0)
    lu.assertFalse(h.allowedToDrive)
    team:setHarvesterLimit(nil, false)
    h = team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertAlmostEquals(h.speed, 3, 1e-9)
end

function TestHarvestTeam:testABlockedSideIsNotUsed()
    -- the right side is harvested, but another team's chopper drives there: behind instead
    local course = SimCourses.straight(200, 2, "right")
    local rightHarvested = function(x) return x < -3.75 end
    local team = HarvestTeam.new(course, { driver = DRIVER, isAllowed = rightHarvested })
    team:setBlockedSides(false, true)
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(team:escortResult().mode, "behind")
    team:setBlockedSides(false, false)
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(team:escortResult().mode, "beside")
end

function TestHarvestTeam:testABlockedSideIsNotUsedEvenWithoutAFieldQuery()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    team:setBlockedSides(false, true)
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(team:escortResult().mode, "behind")
end

function TestHarvestTeam:testAfterATurnNoTargetBesideWhereAnotherChopperDrives()
    -- after the turn the left side is harvested, but another team's chopper drives there
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/FieldCoordinator.lua")
    local team = HarvestTeam.new(SimCourses.straight(100, 2, "right"), { driver = DRIVER })
    local turn = { nextHarvestedSide = "left", endPose = { x = 0, z = 0, yaw = 0 } }
    lu.assertNotNil(team:poseAfterTurn(turn, pose(7, -2)))
    team:setOtherHarvesters({ { x = 14, z = 5 } })
    lu.assertNil(team:poseAfterTurn(turn, pose(7, -2)))
end

function TestHarvestTeam:testUnloaderBehindLimitsTheHarvesterSpeed()
    -- no harvested side: the unloader drives behind, the chopper may drive at most behindHarvesterMaxSpeed
    local course = openingCut(200)
    local team = HarvestTeam.new(course, { driver = { workingSpeed = 5, turnSpeed = 2 } })
    local h = team:update(0.1, pose(0, 50, 5), pose(0, 38, 5))
    lu.assertEquals(team:escortResult().mode, "behind")
    lu.assertAlmostEquals(h.speed, ChopperEscort.DEFAULTS.behindHarvesterMaxSpeed, 1e-9)
end

function TestHarvestTeam:testBesideTheHarvesterKeepsItsSpeed()
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER })
    local h = team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(team:escortResult().mode, "beside")
    lu.assertAlmostEquals(h.speed, 3, 1e-9)
end

function TestHarvestTeam:testTheFreeSideIsCheckedOnTheFieldNotInThePlan()
    -- the course says the right side is harvested, but on the field it is still standing crop
    local course = SimCourses.straight(200, 2, "right")
    local nothingHarvested = function() return false end
    local team = HarvestTeam.new(course, { driver = DRIVER, isAllowed = nothingHarvested })
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(team:escortResult().mode, "behind")
end

function TestHarvestTeam:testAHarvestedSideOnTheFieldIsUsed()
    local course = SimCourses.straight(200, 2, "right")
    local rightHarvested = function(x) return x < -3.75 end       -- facing +z the right is -x
    local team = HarvestTeam.new(course, { driver = DRIVER, isAllowed = rightHarvested })
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(team:escortResult().mode, "beside")
    lu.assertEquals(team:escortResult().side, "right")
end

function TestHarvestTeam:testUnloaderCommandSteersToTheEscortAimPoint()
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER })
    local unloader = pose(-12, 40, 3)
    local _, u = team:update(0.1, pose(0, 50, 3), unloader)
    local r = team:escortResult()
    -- local frame of a vehicle facing +z: left = +x, forward = +z
    lu.assertAlmostEquals(u.localX, r.aimX - unloader.x, 1e-9)
    lu.assertAlmostEquals(u.localZ, r.aimZ - unloader.z, 1e-9)
    lu.assertTrue(u.speed <= r.speed + 1e-9, "never faster than the escort wants")
    lu.assertEquals(u.moveForwards, r.moveForwards)
end

function TestHarvestTeam:testTheUnloaderSlowsDownWhereItHasToSteerHard()
    -- the unloader faces the wrong way, 30 m behind its target: catching up needs a full turn first
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER })
    local wrongWay = { x = -7, z = 20, dirX = 0, dirZ = -1, speed = 3 }
    local _, u = team:update(0.1, pose(0, 50, 3), wrongWay)
    local D = HarvestTeam.DEFAULTS
    lu.assertTrue(u.speed <= math.sqrt(D.unloaderMaxLateralAcceleration * D.unloaderTurningRadius) + 1e-9,
            string.format("%.1f km/h at full lock", u.speed * 3.6))
end

function TestHarvestTeam:testTheUnloaderDoesNotRunAwayFromTheChopper()
    -- 30 m behind its target but facing away from the chopper: no catch-up speed until it has turned round
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = { workingSpeed = 2, turnSpeed = 2 } })
    local wrongWay = { x = -7, z = 20, dirX = 0, dirZ = -1, speed = 2 }
    team:update(0.1, pose(0, 50, 2), wrongWay)
    lu.assertTrue(team:escortResult().speed <= ChopperEscort.DEFAULTS.awaySpeed + 1e-9,
            string.format("%.1f km/h", team:escortResult().speed * 3.6))
end

function TestHarvestTeam:testATargetBehindMeansTurningAtFullLock()
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER })
    local wrongWay = { x = -7, z = 20, dirX = 0, dirZ = -1, speed = 3 }
    local _, u = team:update(0.1, pose(0, 50, 3), wrongWay)
    local curvature = 2 * u.localX / (u.localX ^ 2 + u.localZ ^ 2)
    lu.assertTrue(math.abs(curvature) >= 1 / HarvestTeam.DEFAULTS.unloaderTurningRadius - 1e-9,
            string.format("curvature %.3f, radius %.1f m", curvature, 1 / math.abs(curvature)))
    -- and it says so: the driver plans a way instead (measured: the full-lock turn took it through another team's
    -- chopper and 62 m away into the crop)
    lu.assertTrue(u.turnAround)
end

function TestHarvestTeam:testOnAStraightTheUnloaderMayCatchUpFast()
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER })
    local _, u = team:update(0.1, pose(0, 80, 3), pose(-7, 30, 3))
    lu.assertTrue(u.speed > 8, string.format("only %.1f km/h", u.speed * 3.6))
end

function TestHarvestTeam:testTheHarvesterTrackIsRecordedAndUsed()
    local course = openingCut(200)
    local team = HarvestTeam.new(course, { driver = DRIVER })
    for z = 0, 30, 0.2 do
        team:update(0.05, pose(0, z, 3), pose(0, z - 12, 3))
    end
    lu.assertAlmostEquals(team:trail():length(), 30, 0.3)
    lu.assertTrue(team:escortResult().onTrail)
end

-- several unloaders take turns at the chopper (features/field_logistics.feature) -------------------------------

function TestHarvestTeam:testWithoutAnUnloaderTheChopperDoesNotHarvest()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    team:update(0.1, pose(0, 49.9, 3), pose(-7, 48, 3))
    local h, u = team:update(0.1, pose(0, 50, 3), nil)
    lu.assertFalse(h.allowedToDrive)
    lu.assertEquals(h.speed, 0)
    lu.assertNil(u)
    lu.assertFalse(team:unloaderAtPipe())
end

function TestHarvestTeam:testItKeepsHarvestingWhileItsUnloaderIsWithinReachWhateverThatUnloaderIsBusyWith()
    -- measured (v52): the unloader at the pipe switched to planning a way for a moment, the chopper counted that as
    -- "no unloader" and stopped at once, although the unloader was 8.5 m beside it. Only where it is counts.
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    team:update(0.1, pose(0, 49.9, 3), pose(-7, 48, 3))
    local h = team:update(0.1, pose(0, 50, 3), nil, pose(-7, 48, 3))
    lu.assertTrue(h.allowedToDrive)
    lu.assertTrue(h.speed > 0)
    -- out of reach: it stops
    h = team:update(0.1, pose(0, 50.1, 3), nil, pose(-7, 20, 3))
    lu.assertFalse(h.allowedToDrive)
end

--- the chopper stands at (0, 53) waiting for its unloader, which stands beside it `ahead` m ahead of its place
local function aheadOfItsPlace(ahead, isDrivable)
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER, isDrivable = isDrivable })
    local u = pose(-ChopperEscort.DEFAULTS.pipeLateral, 53 + ChopperEscort.DEFAULTS.alongOffset + ahead, 0)
    for i = 0, 10 do
        local z = 50 + 0.3 * i
        team:update(0.1, pose(0, z, 3), pose(u.x, z + ahead - 2, 0))
    end
    local h, uc
    for _ = 1, 5 do
        h, uc = team:update(0.1, pose(0, 53, 0), u)
    end
    return h, uc
end

function TestHarvestTeam:testAheadOfItsPlaceItBacksUpOnlyOverDrivableGround()
    local _, uc = aheadOfItsPlace(9)
    lu.assertFalse(uc.moveForwards, "it backs up to its place")
    lu.assertTrue(uc.speed > 0)
    -- behind it the ground is not drivable (measured, v55: it backed off the field onto the road)
    local _, stuck = aheadOfItsPlace(9, function(x, z) return z > 55 end)
    lu.assertEquals(stuck.speed, 0)
    lu.assertTrue(stuck.stalled, "it says it cannot get to its place by itself")
end

function TestHarvestTeam:testTheChopperWaitingTooLongForItsUnloaderSaysTheEscortDoesNotBringItThere()
    -- measured (v62, the west corner): the escort steered the unloader back and forth beside the waiting chopper,
    -- never still, never within reach of the pipe, for 50 minutes
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    for i = 0, 10 do
        team:update(0.1, pose(0, 50 + 0.3 * i, 3), pose(-7, 25, 3))
    end
    local uc
    for _ = 1, (HarvestTeam.DEFAULTS.escortGiveUp - 1) * 10 do
        _, uc = team:update(0.1, pose(0, 53, 0), pose(-7, 25, 3))
    end
    lu.assertFalse(uc.stalled == true, "not yet: the escort may still bring it there")
    for _ = 1, 20 do
        _, uc = team:update(0.1, pose(0, 53, 0), pose(-7, 25, 3))
    end
    lu.assertTrue(uc.stalled, "the driver plans a way instead")
end

function TestHarvestTeam:testWithATrailerThePipeFillsTheTrailerAndTheTractorDrivesAheadOfIt()
    -- decided by the user (2026-12-07): trailers are simulated; the pipe fills the trailer, not the tractor
    local rig = 7.5                                         -- hitch 1.5 m + drawbar 6 m behind the tractor's axle
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER, rigOffset = rig })
    lu.assertAlmostEquals(team.escortParams.alongOffset, ChopperEscort.DEFAULTS.alongOffset + rig, 1e-9,
            "its place: the trailer where the unloader was without one")
    -- the tractor beside the chopper, its trailer behind it: within reach is where the trailer is
    local tractor = pose(-7, 50 + ChopperEscort.DEFAULTS.alongOffset + rig, 3)
    tractor.trailer = { x = -7, z = 50 + ChopperEscort.DEFAULTS.alongOffset, dirX = 0, dirZ = 1 }
    lu.assertTrue(team:inPipeReach(pose(0, 50, 3), tractor))
    -- without a trailer pose: rigOffset behind the tractor
    tractor.trailer = nil
    lu.assertTrue(team:inPipeReach(pose(0, 50, 3), tractor))
    -- behind the chopper (the opening cut): the pipe reaches over the tractor to its trailer behind it
    local behind = pose(0, 50 - 10, 3)
    behind.trailer = { x = 0, z = 50 - 10 - rig, dirX = 0, dirZ = 1 }
    lu.assertTrue(team:inPipeReach(pose(0, 50, 3), behind), "the trailer 17.5 m behind the chopper")
    -- the tractor where the unloader without a trailer would be: its trailer is out of reach behind
    lu.assertFalse(team:inPipeReach(pose(0, 50, 3), pose(-7, 50 + ChopperEscort.DEFAULTS.alongOffset - 1, 3)))
end

function TestHarvestTeam:testOnTheFirstRoundTheUnloaderDrivesBesideItOnTheStripOutsideTheField()
    -- the user (2026-12-07, v66 at 7:20): on the outer round the unloader belongs beside the chopper on the strip
    -- outside the field, not behind it; drivable ground beside the chopper is a free side, harvested or not
    local course = openingCut(200)
    local team = HarvestTeam.new(course, { driver = DRIVER, isAllowed = function() return false end,
                                           isDrivable = function(x) return x < -1 end })
    for i = 0, 20 do
        team:update(0.1, pose(0, 50 + 0.3 * i, 3), pose(-7, 48 + 0.3 * i, 3))
    end
    local r = team:escortResult()
    lu.assertEquals(r.mode, "beside", r.reason)
    lu.assertEquals(r.side, "right", "toward the strip (-x)")
end

function TestHarvestTeam:testAlsoInACornerTheEscortCountsAsStalledWhenTheChopperWaitsTooLong()
    -- measured (v75): after its corner the chopper waited for its unloader, the corner manoeuvre kept steering the
    -- unloader into the chopper's side, and the stall was never said (the corner returned early)
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    for i = 0, 10 do
        team:update(0.1, pose(0, 50 + 0.3 * i, 3), pose(-7, 25, 3))
    end
    team.corner = { phase = "out", turn = { startS = 1e9 } }
    team.driveCorner = function() return { localX = 0, localZ = 5, speed = 2, moveForwards = true, allowedToDrive = true } end
    local uc
    for _ = 1, (HarvestTeam.DEFAULTS.escortGiveUp + 2) * 10 do
        _, uc = team:update(0.1, pose(0, 53, 0), pose(-7, 25, 3))
    end
    lu.assertTrue(uc.stalled, "the driver plans a way instead")
end

function TestHarvestTeam:testAtTheStartTheChopperOpensItsWayAloneSoThatAnUnloaderCanFollow()
    -- nothing is harvested yet: no unloader can get to it before it has cut the first metres
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    local h = team:update(0.1, pose(0, 0, 0), nil)
    lu.assertTrue(h.allowedToDrive)
    lu.assertTrue(h.speed > 0)
    h = team:update(0.1, pose(0, HarvestTeam.DEFAULTS.openingDistance + 1, 3), nil)
    lu.assertFalse(h.allowedToDrive, "after the opening it waits for its unloader")
end

function TestHarvestTeam:testOnceItHadAnUnloaderTheOpeningIsOver()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    team:update(0.1, pose(0, 0, 0), pose(-7, -2))
    local h = team:update(0.1, pose(0, 1, 3), nil)
    lu.assertFalse(h.allowedToDrive)
end

--- drives the chopper from z = 50 at 3 m/s for `seconds` with the unloader at a fixed offset; the last commands
local function driveWithUnloaderAt(team, ux, udz, uspeed, seconds)
    local h
    for i = 0, seconds * 10 do
        local z = 50 + 0.3 * i
        h = team:update(0.1, pose(0, z, 3), pose(ux, z + udz, uspeed))
    end
    return h
end

function TestHarvestTeam:testTheChopperDoesNotHarvestWhileItsUnloaderIsOutOfReachOfThePipe()
    -- (at most pipeGapAllowance m: after 1 s at 3 m/s it stands)
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    local h = driveWithUnloaderAt(team, -7, -30, 3, 1)               -- 28 m behind the pipe
    lu.assertFalse(team:unloaderAtPipe())
    lu.assertEquals(h.speed, 0)
    lu.assertFalse(h.allowedToDrive)
    h = team:update(0.1, pose(0, 50, 3), pose(-7, 44, 3))            -- 4 m behind the pipe
    lu.assertTrue(team:unloaderAtPipe())
    lu.assertAlmostEquals(h.speed, 3, 1e-9)
end

-- Decided by the user: a chopper never harvests without an unloader within reach of its pipe ("das ist illegal"):
-- also not while its unloader drives a manoeuvre of its own, stands, or moves out from behind it. Only if the
-- unloader is too close behind it to get to its place it may creep on (creepSpeed) to give it room.
function TestHarvestTeam:testItNeverHarvestsWithoutAnUnloaderAtThePipe()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    -- the unloader stands 25 m to the side (out of reach), not coming
    local h = driveWithUnloaderAt(team, -25, 0, 0, 1)
    lu.assertFalse(team:unloaderAtPipe())
    lu.assertEquals(h.speed, 0)
    lu.assertFalse(h.allowedToDrive)
    -- gone more than 20 m back (e.g. a manoeuvre of its own)
    team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    h = driveWithUnloaderAt(team, -5, -24, 3, 1)
    lu.assertFalse(team:unloaderAtPipe())
    lu.assertEquals(h.speed, 0)
end

-- Measured (300 x 150 m field, 2 choppers): the chopper waited for its unloader, which stood level with its place
-- but 16 m out to the side, and both stood for good. Closed loop: the chopper stands, the unloader is a SimVehicle.
dofile(ROOT .. "/tests/sim/Vehicle.lua")

--- the chopper drove 3 m with its unloader `side` m out level with its place: it stands at (0, 53). Then the
--- unloader drives the team's commands for up to `seconds`. Returns what happened.
local function closeInRun(side, params, seconds)
    params = params or {}
    params.driver = DRIVER
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), params)
    local h = driveWithUnloaderAt(team, -side, -2, 0, 1)
    local run = { stoodAtFirst = h.speed == 0 and not h.allowedToDrive, minLateral = math.huge, maxSpeed = 0,
                  chopperDroveWithout = false, path = {} }
    local chopper = pose(0, 53, 0)
    local u = SimVehicle.new({ x = -side, z = 51, yaw = 0, wheelbase = 3 })
    for i = 1, seconds * 10 do
        local hc, uc = team:update(0.1, chopper, u:getPose())
        if team:unloaderAtPipe() then
            run.reachedAfter = i / 10
            run.chopperDrives = hc.allowedToDrive and hc.speed > 0
            break
        end
        if hc.allowedToDrive and hc.speed > 0 then
            run.chopperDroveWithout = true
        end
        u:step(0.1, uc)
        run.minLateral = math.min(run.minLateral, math.abs(u.x))
        run.maxSpeed = math.max(run.maxSpeed, math.abs(u.speed))
        table.insert(run.path, { x = u.x, z = u.z })
    end
    run.team = team
    return run
end

function TestHarvestTeam:testTooFarOutToTheSideTheUnloaderClosesInWhileTheChopperWaits()
    local run = closeInRun(16, nil, 60)
    lu.assertTrue(run.stoodAtFirst)
    lu.assertFalse(run.chopperDroveWithout)
    lu.assertNotNil(run.reachedAfter, "the unloader never reached the pipe")
    lu.assertTrue(run.reachedAfter < 30, run.reachedAfter .. " s")
    lu.assertTrue(run.chopperDrives)
    lu.assertTrue(run.maxSpeed <= ChopperEscort.DEFAULTS.closeInSpeed + 0.01, run.maxSpeed .. " m/s")
end

function TestHarvestTeam:testTooFarInBesideTheChopperTheUnloaderMovesOut()
    local run = closeInRun(3.5, nil, 60)
    lu.assertNotNil(run.reachedAfter, "the unloader never reached the pipe")
    lu.assertTrue(run.minLateral >= 3.5 - 0.05, run.minLateral .. " m beside the chopper's line")
end

function TestHarvestTeam:testClosingInTheUnloaderStaysOnDrivableGround()
    -- it would back up first, but behind it the ground is not drivable: it swings in forwards at once instead
    local drivable = function(_, z) return z >= 48 end
    local run = closeInRun(16, { isDrivable = drivable }, 20)
    for _, p in ipairs(run.path) do
        lu.assertTrue(drivable(p.x, p.z - 1.5), string.format("at (%.1f, %.1f)", p.x, p.z))
    end
    lu.assertNotNil(run.reachedAfter, "it swings in forwards instead")
end

function TestHarvestTeam:testNoClosingInNextToAnotherTeamsChopper()
    -- measured in the field sim (600 x 200 m, 3 choppers): backing up to swing in, the unloader came within 2.3 m of
    -- the unloader of another team's chopper passing there. Near another chopper it keeps the usual approach.
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    driveWithUnloaderAt(team, -16, -2, 0, 1)
    team:setOtherHarvesters({ { x = -24, z = 45 } })
    local _, u = team:update(0.1, pose(0, 53, 0), pose(-16, 51, 0))
    lu.assertEquals(team:escortResult().mode, "closeIn")
    lu.assertTrue(u.moveForwards)
    lu.assertAlmostEquals(u.speed, team:escortResult().approachSpeed, 1e-9)
    team:setOtherHarvesters({ { x = -60, z = 45 } })
    _, u = team:update(0.1, pose(0, 53, 0), pose(-16, 51, 0))
    lu.assertFalse(u.moveForwards)
end

function TestHarvestTeam:testWhereClosingInIsNotDrivableItKeepsTheNormalApproach()
    -- measured in the field sim: neither backing up nor swinging in was drivable, the unloader stood, where before it
    -- had driven on towards its place (and got there)
    -- (2 m behind its place: the usual approach drives on slowly)
    local drivable = function(x, z) return x <= -14 and z >= 47.5 end
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER, isDrivable = drivable })
    driveWithUnloaderAt(team, -16, -4, 0, 1)
    local _, u = team:update(0.1, pose(0, 53, 0), pose(-16, 49, 0))
    lu.assertEquals(team:escortResult().mode, "closeIn")
    lu.assertTrue(u.moveForwards)
    lu.assertTrue(u.allowedToDrive)
    lu.assertAlmostEquals(u.speed, team:escortResult().approachSpeed, 1e-9)
    lu.assertTrue(u.speed > 0)
end

function TestHarvestTeam:testWhileItsUnloaderSwingsIntoTheLaneBehindItTheChopperCreepsOn()
    -- half way out of its lane 14 m behind: it needs the chopper to move to get into the lane, but not at full speed
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    local h = driveWithUnloaderAt(team, -5, -14, 3, 1)
    lu.assertFalse(team:unloaderAtPipe())
    lu.assertTrue(h.speed > 0)
    lu.assertTrue(h.speed <= HarvestTeam.DEFAULTS.creepSpeed + 1e-9)
end

function TestHarvestTeam:testWithItsUnloaderTooCloseBehindItTheChopperOnlyCreepsOn()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    local h = team:update(0.1, pose(0, 50, 3), pose(0, 46, 0))     -- 4 m behind it in its lane
    lu.assertFalse(team:unloaderAtPipe())
    lu.assertTrue(h.speed > 0)
    lu.assertTrue(h.speed <= HarvestTeam.DEFAULTS.creepSpeed + 1e-9)
end

function TestHarvestTeam:testBehindTheChopperThePipeReachesTheUnloaderInItsLane()
    local team = HarvestTeam.new(openingCut(200), { driver = DRIVER })
    team:update(0.1, pose(0, 50, 3), pose(0, 38, 3))
    lu.assertTrue(team:unloaderAtPipe())
    team:update(0.1, pose(0, 50, 3), pose(0, 25, 3))
    lu.assertFalse(team:unloaderAtPipe())
end

function TestHarvestTeam:testTheDispatcherSlowsDownOrStopsTheChopper()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    team:setUnloadLimit(0.5, false)
    local h = team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertAlmostEquals(h.speed, 1.5, 1e-9)
    team:setUnloadLimit(0, true)
    h = team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(h.speed, 0)
    lu.assertFalse(h.allowedToDrive)
    team:setUnloadLimit(1, false)
    h = team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertAlmostEquals(h.speed, 3, 1e-9)
end

function TestHarvestTeam:testANewUnloaderDoesNotTakeOverTheOldOnesManoeuvre()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    team:setUnloader("A")
    team.corner = { phase = "wait" }                 -- A made room at a corner
    team.plannedCorners[10] = true
    team:setUnloader("A")
    lu.assertEquals(team:unloaderMode(), "corner")
    team:setUnloader("B")
    lu.assertEquals(team:unloaderId(), "B")
    lu.assertEquals(team:unloaderMode(), "escort")
    lu.assertNil(team.plannedCorners[10], "B plans the next corner for itself")
end

function TestHarvestTeam:testTheNextUnloaderWaitsOnTheChoppersTrackBehindTheActiveOne()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    for z = 0, 60, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    -- beside the chopper: standbyDistance back on its track
    local t = team:standbyTarget(pose(-7, 58))
    lu.assertAlmostEquals(t.x, 0, 1e-6)
    lu.assertAlmostEquals(t.z, 60 - HarvestTeam.DEFAULTS.standbyDistance, 1e-6)
    lu.assertAlmostEquals(t.yaw, 0, 1e-6)
end

function TestHarvestTeam:testBehindTheActiveUnloaderTheNextOneKeepsItsDistance()
    local team = HarvestTeam.new(openingCut(200), { driver = DRIVER })
    for z = 0, 60, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(0, z - 12, 3))
    end
    -- the active one is 12 m back on the track: the next one at least minUnloaderGap behind it
    local t = team:standbyTarget(pose(0, 48))
    lu.assertTrue(60 - t.z >= 12 + HarvestTeam.DEFAULTS.minUnloaderGap - 1e-6, string.format("%.1f m back", 60 - t.z))
end

local function teamDrivenTo(zEnd)
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    for z = 0, zEnd, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    return team
end

function TestHarvestTeam:testTheNextUnloaderCatchesUpOnTheTrack()
    local team = teamDrivenTo(80)
    local cmd = team:standbyCommand(pose(0, 50), pose(-7, 78))      -- 30 m back, its place is 20 m back
    lu.assertNotNil(cmd)
    lu.assertTrue(cmd.speed > 3, string.format("%.1f m/s", cmd.speed))
    lu.assertTrue(cmd.moveForwards)
    lu.assertTrue(cmd.localZ > 0)
    lu.assertAlmostEquals(cmd.localX, 0, 1e-6)
end

function TestHarvestTeam:testAtItsPlaceTheNextUnloaderKeepsUpWithTheChopper()
    local team = teamDrivenTo(80)
    local cmd = team:standbyCommand({ x = 0, z = 60, dirX = 0, dirZ = 1, speed = 3 }, pose(-7, 78))
    lu.assertAlmostEquals(cmd.speed, 3, 0.2)
end

function TestHarvestTeam:testAtItsPlaceTheNextUnloaderStillSteersAlongTheTrack()
    -- at its place, 0.5 m beside the track and turned away from it: it steers back, aiming well ahead
    local team = teamDrivenTo(80)
    local a = math.rad(15)                  -- towards +x, away from the track
    local cmd = team:standbyCommand({ x = 0.5, z = 60, dirX = math.sin(a), dirZ = math.cos(a), speed = 3 }, pose(-7, 78))
    lu.assertTrue(cmd.localZ >= 3, string.format("aims %.1f m ahead", cmd.localZ))
    lu.assertTrue(cmd.localX < 0, "steers back towards the track (on its right)")
end

function TestHarvestTeam:testTooCloseTheNextUnloaderStops()
    local team = teamDrivenTo(80)
    local cmd = team:standbyCommand(pose(0, 70), pose(-7, 78))
    lu.assertEquals(cmd.speed, 0)
end

function TestHarvestTeam:testOffTheTrackTheNextUnloaderNeedsAPlannedWay()
    local team = teamDrivenTo(80)
    lu.assertNil(team:standbyCommand(pose(12, 50), pose(-7, 78)))
end

function TestHarvestTeam:testFarBackOnItsTrackItStillFollowsTheChopper()
    -- decided by the user: it gets onto the chopper's track where it can first and follows it, also far back.
    -- (Measured before: an unloader on the track of the round before got the commands for the pipe there and drove in
    -- circles; the pipe is taken over only from behind the chopper now, UnloaderDriver.behindChopper.)
    local team = HarvestTeam.new(SimCourses.straight(400, 2, "right"), { driver = DRIVER })
    for z = 0, 300, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    lu.assertNotNil(team:standbyCommand(pose(0, 260, 3), nil), "40 m behind it: on its track")
    lu.assertNotNil(team:standbyCommand(pose(0, 150, 3), nil), "150 m back: it follows the track too")
    lu.assertNil(team:standbyCommand(pose(10, 150, 3), nil), "beside the track: not on it")
end

function TestHarvestTeam:testWithoutEnoughTrackThereIsNoStandbyTarget()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    for z = 0, 5, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    lu.assertNil(team:standbyTarget(pose(-7, 3)))
end

function TestHarvestTeam:testWithAShortTrackTheNextUnloaderWaitsStraightBehindTheChopperIfThatIsHarvested()
    -- measured: after its 3-point turn at a corner the chopper's track starts anew; it waited there for its next
    -- unloader, which found no place behind it, for the rest of the run
    local function shortTrack(isDrivable)
        local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER, isAllowed = isDrivable })
        for z = 0, 5, 0.5 do
            team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
        end
        return team
    end
    local t = shortTrack(function() return true end):standbyTarget(nil, 20)
    lu.assertNotNil(t)
    lu.assertAlmostEquals(t.x, 0, 1e-6)
    lu.assertAlmostEquals(t.z, 5 - 20, 0.6)
    lu.assertAlmostEquals(t.yaw, 0, 1e-6)
    lu.assertNil(shortTrack(function(_, z) return z > -8 end):standbyTarget(nil, 20), "standing crop behind it")
    lu.assertNil(shortTrack(function() return true end):standbyTarget(nil, 45), "only up to maxExtension")
end

function TestHarvestTeam:testRightAfterItsTurnTheNextUnloaderWaitsStraightBehindTheStandingChopper()
    -- measured (300 x 150, v45): the chopper stood right after its corner turn, waiting for its next unloader; its
    -- new track was one point long, so there was no place behind it and the unloader never came
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER, isAllowed = function() return true end })
    for _ = 1, 10 do
        team:update(0.05, pose(0, 5, 0), nil)
    end
    lu.assertTrue(team:trail():length() < 0.5)
    local t = team:standbyTarget(nil, 20)
    lu.assertNotNil(t, "straight behind the chopper as it stands")
    lu.assertAlmostEquals(t.x, 0, 1e-6)
    lu.assertAlmostEquals(t.z, 5 - 20, 0.6)
    lu.assertAlmostEquals(t.yaw, 0, 1e-6)
end

function TestHarvestTeam:testWhenTheHarvesterIsDoneBothStop()
    local course = SimCourses.straight(20, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER })
    local h, u
    for _ = 1, 5 do
        h, u = team:update(0.1, pose(0, 20, 0), pose(-7, 18, 1))
    end
    lu.assertTrue(team:isFinished())
    lu.assertFalse(h.allowedToDrive)
    lu.assertEquals(u.speed, 0)
end

-- the unloader's own turn (closed loop in a land, tests/sim/LandSim.lua) ---------------------------------
dofile(ROOT .. "/tests/sim/LandSim.lua")

local landRecord
local function driveLand()
    landRecord = landRecord or LandSim.run()
    return landRecord
end

function TestHarvestTeam:testAtARowChangeTheUnloaderTurnsOnItsOwn()
    lu.assertTrue(driveLand().ownTurn)
end

function TestHarvestTeam:testTheChopperWaitsAtTheStartOfTheNextRowForTheUnloader()
    local seen = driveLand()
    -- it stops right after its turn: at most its braking distance into the row
    lu.assertTrue(seen.harvestedWithoutUnloader <= 2, string.format("%.1f m without unloader", seen.harvestedWithoutUnloader))
end

function TestHarvestTeam:testTheOwnTurnKeepsClearOfWhereTheChopperWaits()
    local seen = driveLand()
    local e = seen.turn.endPose
    for _, q in ipairs(seen.plan) do
        local d = math.sqrt((q.x - e.x) ^ 2 + (q.z - e.z) ^ 2)
        lu.assertTrue(d >= HarvestTeam.DEFAULTS.waitingClearance - 1e-9, string.format("%.1f m from the waiting chopper", d))
    end
end

function TestHarvestTeam:testAfterItsOwnTurnItDrivesBackInItsOwnTrack()
    local seen = driveLand()
    lu.assertTrue(#seen.row1X > 10 and #seen.row2X > 10, "drove both ways")
    local mean = 0
    for _, x in ipairs(seen.row1X) do mean = mean + x / #seen.row1X end
    for _, x in ipairs(seen.row2X) do
        lu.assertTrue(math.abs(x - mean) <= 1.0, string.format("%.2f m beside its own track", x - mean))
    end
    lu.assertTrue(seen.modesOnTheWayBack.beside, "beside the chopper on the way back")
end

function TestHarvestTeam:testDuringTheTurnTheUnloaderStaysOnHarvestedGroundAndOutOfTheWay()
    local seen = driveLand()
    lu.assertEquals(seen.outside, 0)
    lu.assertTrue(seen.minDistance >= 5, string.format("came within %.1f m of the chopper", seen.minDistance))
end
-- sharp corner on the headland ---------------------------------------------------------------------------------------
-- The chopper drives up the old side's lane (x = 0, facing +z), the lane corner is at the origin, it turns onto the
-- next side (facing +x) with a 3-point turn that ends 3.5 m before the corner. The field is x > -3.75, z < 3.75.

local CORNER = { kind = "corner", reverses = true, startPose = { x = 0, z = 0, yaw = 0 },
                 endPose = { x = -3.5, z = 0, yaw = math.pi / 2 },
                 points = { { x = 0, z = 0, forward = true }, { x = 0, z = 3.8, forward = true },
                            { x = 0, z = 3.5, forward = false }, { x = -3.5, z = 0, forward = false } } }

function TestHarvestTeam:testAfterTheCornerTheUnloaderIsBesideTheChopperOnTheOuterSide()
    local team = HarvestTeam.new(SimCourses.straight(100, 2, "right"), { driver = DRIVER })
    local wait, beside = team:cornerPoses(CORNER)
    local P = ChopperEscort.DEFAULTS
    -- facing +x the outer side (where the old side's lane continued) is +z
    lu.assertAlmostEquals(beside.x, -3.5 + P.alongOffset, 1e-9)
    lu.assertAlmostEquals(beside.z, P.pipeLateral, 1e-9)
    lu.assertAlmostEquals(beside.yaw, math.pi / 2, 1e-9)
end

function TestHarvestTeam:testOneForwardTurnTakesTheUnloaderFromItsWaitingPoseBesideTheChopper()
    local team = HarvestTeam.new(SimCourses.straight(100, 2, "right"), { driver = DRIVER })
    local wait, beside = team:cornerPoses(CORNER)
    local R = HarvestTeam.DEFAULTS.unloaderTurningRadius
    -- facing the old direction, R to the outside of the beside pose's x and R behind its z, then straight back
    lu.assertAlmostEquals(wait.yaw, 0, 1e-9)
    lu.assertAlmostEquals(wait.x, beside.x - R, 1e-9)
    lu.assertTrue(wait.z <= beside.z - R + 1e-9)
end

function TestHarvestTeam:testTheWaitingPoseKeepsClearOfTheChoppersTurn()
    local team = HarvestTeam.new(SimCourses.straight(100, 2, "right"), { driver = DRIVER })
    local wait = team:cornerPoses(CORNER)
    for _, p in ipairs(CORNER.points) do
        lu.assertTrue(math.sqrt((wait.x - p.x) ^ 2 + (wait.z - p.z) ^ 2) >= HarvestTeam.DEFAULTS.cornerClearance - 1e-9)
    end
end

function TestHarvestTeam:testMirroredCornerPullsOutToTheOtherSide()
    -- the same corner turning right: facing +z onto -x
    local corner = { kind = "corner", reverses = true, startPose = { x = 0, z = 0, yaw = 0 },
                     endPose = { x = 3.5, z = 0, yaw = -math.pi / 2 },
                     points = { { x = 0, z = 0 }, { x = 0, z = 3.8 }, { x = 3.5, z = 0 } } }
    local team = HarvestTeam.new(SimCourses.straight(100, 2, "right"), { driver = DRIVER })
    local wait, beside = team:cornerPoses(corner)
    lu.assertTrue(beside.z > 0)
    lu.assertTrue(wait.x > 3.75, "outside on the right")
end
-- sharp corner, closed loop (tests/sim/CornerSim.lua) ----------------------------------------------------------------
local cornerRecord
local function corner()
    if cornerRecord == nil then
        dofile(ROOT .. "/tests/sim/CornerSim.lua")
        cornerRecord = CornerSim.run()
    end
    return cornerRecord
end

function TestHarvestTeam:testAtACornerTheUnloaderPullsOutToTheOuterSide()
    local r = corner()
    lu.assertNotNil(r.turn, "the unloader never made room at a corner")
    lu.assertTrue(r.outerOffsetAtReverse >= 5, string.format("only %.1f m to the outer side", r.outerOffsetAtReverse or -1))
end

function TestHarvestTeam:testAtACornerTheUnloaderKeepsClearOfTheChopper()
    lu.assertTrue(corner().minDistance >= 5, string.format("came within %.1f m", corner().minDistance))
end

function TestHarvestTeam:testAtACornerTheUnloaderComesInForwardsOnly()
    local r = corner()
    lu.assertNotNil(r.inPath)
    lu.assertEquals(r.inPath.reverseLength, 0)
    lu.assertFalse(r.unloaderReversed)
end

function TestHarvestTeam:testAfterTheCornerTheChopperWaitsForItsUnloader()
    lu.assertTrue(corner().harvestedWithoutUnloader <= 2, string.format("%.1f m", corner().harvestedWithoutUnloader))
end

function TestHarvestTeam:testAfterTheCornerTheUnloaderIsBackAtThePipe()
    -- on the first round beside it on the strip outside the field (the user, 2026-12-07), else behind it
    local r = corner()
    lu.assertTrue(r.modeAfter == "beside" or r.modeAfter == "behind", tostring(r.modeAfter))
    lu.assertTrue(r.distanceAfter <= 20, string.format("%.1f m from the chopper", r.distanceAfter or -1))
end

function TestHarvestTeam:testAtACornerTheUnloaderStaysWithin10mOfTheField()
    lu.assertTrue(corner().maxOutside <= 10, string.format("%.1f m outside", corner().maxOutside))
end
function TestHarvestTeam:testEveryChangeOfTheEscortModeIsLoggedWithItsReason()
    -- decided by the user: no change between beside and behind without a reason, written to an event log
    local course = SimCourses.straight(200, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER, isAllowed = function(x) return x < -3.75 end })
    local events = {}
    team.onEvent = function(e) table.insert(events, e) end
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(#events, 1, "the first mode")
    lu.assertEquals({ events[1].kind, events[1].to }, { "escort", "beside" })
    team:setBlockedSides(false, true)
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(#events, 2)
    local e = events[2]
    lu.assertEquals({ e.kind, e.from, e.to }, { "escort", "beside", "behind" })
    lu.assertStrContains(e.why, "chopper wants it right, right not free (another chopper there)")
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals(#events, 2, "no change, no entry")
end

function TestHarvestTeam:testTheChopperSaysOnWhichSideItWantsItsUnloader()
    -- decided by the user: the chopper tells its unloader where it wants it (its course plans the side, e.g. outside
    -- while circling the field); if that side is not free the unloader goes behind, never to the other side
    -- (seen: A6 beside H1 on the field side right before a turn towards that side)
    local course = SimCourses.straight(200, 2, "right")              -- the course plans the unloader on the right
    local team = HarvestTeam.new(course, { driver = DRIVER, isAllowed = function() return true end })
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    lu.assertEquals({ team:escortResult().mode, team:escortResult().side }, { "beside", "right" })
    team:setBlockedSides(false, true)
    team:update(0.1, pose(0, 50, 3), pose(-7, 48, 3))
    local r = team:escortResult()
    lu.assertEquals(r.mode, "behind", "not to the left, although the left side is harvested too")
    lu.assertStrContains(r.reason, "chopper wants it right")
end

function TestHarvestTeam:testInACurveTheUnloaderDoesNotSwitchBackAndForth()
    -- measured (v19, H2 10:05-10:15): the chopper steered towards its unloader a little more and a little less, the
    -- unloader switched mode eleven times in 10 s. Yielding is held for yieldHold s after the chopper stops steering
    -- towards it.
    lu.assertEquals(HarvestTeam.DEFAULTS.yieldHold, 1.5)
    local course = SimCourses.straight(400, 2, "right")
    local team = HarvestTeam.new(course, { driver = DRIVER, isAllowed = function() return true end })
    local changes = 0
    team.onEvent = function(e) if e.from then changes = changes + 1 end end
    local t = 0
    for z = 50, 110, 0.15 do
        t = t + 0.05
        -- steering towards the unloader (right) on and off every 0.4 s
        local rate = (math.floor(t / 0.4) % 2 == 0) and -0.03 or 0
        team.turnRateOverride = rate
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    lu.assertTrue(changes <= 2, changes .. " changes")
end

function TestHarvestTeam:testOnItsTrackFarBehindTheUnloaderCatchesUp()
    -- decided by the user: it gets onto the chopper's track where it can first and follows it, catching up
    local team = teamDrivenTo(200)
    local cmd = team:standbyCommand(pose(0, 50), pose(-7, 198))        -- 150 m back
    lu.assertNotNil(cmd)
    lu.assertTrue(cmd.speed > 3, string.format("%.1f m/s", cmd.speed))
    lu.assertTrue(cmd.moveForwards)
end

function TestHarvestTeam:testAtARowChangeTheUnloadersOwnTurnIsPlannedAlsoFromFarOut()
    -- measured (v26, H1 at 15:59): at the row change the unloader stood 14.5 m beside the next row; the planning of
    -- its own turn took the chopper as standing there and chose "close in" instead of "beside", so no own turn was
    -- planned; the unloader followed the turning chopper at full lock through the crop and stood in it for 200 s
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    local turn = { nextHarvestedSide = "right", endPose = { x = 0, z = 0, yaw = 0 } }
    -- facing +z the right side is -x: the unloader 14.5 m out, level with its place
    local goal = team:poseAfterTurn(turn, { x = -14.5, z = -2 })
    lu.assertNotNil(goal, "its own turn is planned")
    lu.assertAlmostEquals(goal.x, -ChopperEscort.DEFAULTS.pipeLateral, 1e-6)
end
