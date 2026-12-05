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

function TestHarvestTeam:testTheChopperDoesNotHarvestWhileItsUnloaderIsOutOfReachOfThePipe()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    local h = team:update(0.1, pose(0, 50, 3), pose(-7, 20, 3))      -- 28 m behind the pipe
    lu.assertFalse(team:unloaderAtPipe())
    lu.assertEquals(h.speed, 0)
    lu.assertFalse(h.allowedToDrive)
    h = team:update(0.1, pose(0, 50, 3), pose(-7, 44, 3))            -- 4 m behind the pipe
    lu.assertTrue(team:unloaderAtPipe())
    lu.assertAlmostEquals(h.speed, 3, 1e-9)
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

function TestHarvestTeam:testWithoutEnoughTrackThereIsNoStandbyTarget()
    local team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = DRIVER })
    for z = 0, 5, 0.5 do
        team:update(0.05, pose(0, z, 3), pose(-7, z - 2, 3))
    end
    lu.assertNil(team:standbyTarget(pose(-7, 3)))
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

function TestHarvestTeam:testAfterTheCornerTheUnloaderFollowsBehindAgain()
    local r = corner()
    lu.assertEquals(r.modeAfter, "behind")
    lu.assertTrue(r.distanceAfter <= 20, string.format("%.1f m from the chopper", r.distanceAfter or -1))
end

function TestHarvestTeam:testAtACornerTheUnloaderStaysWithin10mOfTheField()
    lu.assertTrue(corner().maxOutside <= 10, string.format("%.1f m outside", corner().maxOutside))
end