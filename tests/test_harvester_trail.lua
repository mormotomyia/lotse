--[[
The track the harvester actually drove (HarvesterTrail): the unloader follows it in turns and behind.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/HarvesterTrail.lua")

local P = HarvesterTrail.DEFAULTS

--- straight along +z from z0 to z1 in 0.1 m steps
local function driveStraight(trail, x, z0, z1)
    local step = z1 > z0 and 0.1 or -0.1
    for z = z0, z1, step do
        trail:add(x, z)
    end
end

TestHarvesterTrail = {}

function TestHarvesterTrail:testEmptyTrailHasNoPoints()
    local trail = HarvesterTrail.new()
    lu.assertEquals(trail:length(), 0)
    lu.assertNil(trail:pointBack(5))
end

function TestHarvesterTrail:testPointBackOnAStraightTrack()
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 50)
    local x, z, dirX, dirZ = trail:pointBack(12)
    lu.assertAlmostEquals(x, 0, 1e-6)
    lu.assertAlmostEquals(z, 38, 0.1)
    lu.assertAlmostEquals(dirX, 0, 1e-6)
    lu.assertAlmostEquals(dirZ, 1, 1e-6)
end

function TestHarvesterTrail:testPointBackFollowsTheTurnNotTheStraightLine()
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 50)
    -- 180 degree turn to the left with radius 4: centre at (4, 50), ends at (8, 50) heading -z
    for a = 0, math.pi, 0.02 do
        trail:add(4 - 4 * math.cos(a), 50 + 4 * math.sin(a))
    end
    driveStraight(trail, 8, 50, 45)
    -- 12 m back along the track: 5 m back down row 2, then about 7 m back into the half circle of 12.6 m
    local x, z = trail:pointBack(12)
    local distanceToCentre = math.sqrt((x - 4) ^ 2 + (z - 50) ^ 2)
    lu.assertAlmostEquals(distanceToCentre, 4, 0.1)
    lu.assertTrue(z > 50)
end

function TestHarvesterTrail:testPointBackBeyondTheStartIsTheOldestPoint()
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 5)
    local x, z = trail:pointBack(50)
    lu.assertAlmostEquals(x, 0, 1e-6)
    lu.assertAlmostEquals(z, 0, 1e-6)
end

function TestHarvesterTrail:testStandingStillAddsNoBreadcrumb()
    local trail = HarvesterTrail.new()
    trail:add(0, 0)
    trail:add(0, 0)
    lu.assertEquals(trail:length(), 0)
    trail:add(0, P.spacing / 2)
    lu.assertEquals(trail:pointCount(), 1)
    lu.assertAlmostEquals(trail:length(), P.spacing / 2, 1e-9)
end

function TestHarvesterTrail:testOldPartOfTheTrackIsForgotten()
    local trail = HarvesterTrail.new({ maxLength = 30 })
    driveStraight(trail, 0, 0, 100)
    lu.assertTrue(trail:pointCount() <= 30 / P.spacing + 2)
    local _, z = trail:pointBack(1000)
    lu.assertTrue(z >= 100 - 30 - P.spacing - 1e-6)
end

function TestHarvesterTrail:testAWholeRowAndTheTurnAreRemembered()
    -- an unloader still in the row the chopper has finished (600 m) follows the track through the turn
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 600)
    for a = 0, math.pi, 0.02 do
        trail:add(4 - 4 * math.cos(a), 600 + 4 * math.sin(a))
    end
    driveStraight(trail, 8, 600, 550)
    local back, off = trail:distanceBack(0, 100, math.huge)
    lu.assertAlmostEquals(off, 0, 0.1)
    lu.assertAlmostEquals(back, 500 + 4 * math.pi + 50, 1)
end

function TestHarvesterTrail:testUnlessAskedForMoreOnlyTheRecentTrackCounts()
    -- the unloader at the pipe is measured on the last nearLength m only: an old pass close by does not count
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 600)
    for a = 0, math.pi, 0.02 do
        trail:add(4 - 4 * math.cos(a), 600 + 4 * math.sin(a))
    end
    driveStraight(trail, 8, 600, 300)
    local _, off = trail:distanceBack(0, 300)
    lu.assertAlmostEquals(off, 8, 0.1)
    _, off = trail:distanceBack(0, 300, math.huge)
    lu.assertAlmostEquals(off, 0, 0.1)
end

function TestHarvesterTrail:testDistanceAlongTheTrackOfAPoint()
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 50)
    -- a point 2 m beside the track at z = 30 lies 20 m back along it
    lu.assertAlmostEquals(trail:distanceBack(2, 30), 20, 0.1)
end

function TestHarvesterTrail:testBehindTheStartOfTheTrackTheDistanceGrowsOn()
    -- an unloader waiting behind where the harvester started: the track counts as extended straight back
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 6)
    local back, off = trail:distanceBack(0, -12)
    lu.assertAlmostEquals(back, 18, 0.1)
    lu.assertAlmostEquals(off, 0, 1e-6)
end

function TestHarvesterTrail:testFarBehindTheStartIsNotOnTheTrack()
    -- the straight extension back only reaches as far as an unloader would wait behind the start
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 6)
    local _, off = trail:distanceBack(0, -200)
    lu.assertTrue(off > 100, string.format("%.1f m off", off))
end

function TestHarvesterTrail:testPursuitPointLiesAheadOnTheTrackButNotBeyondTheLimit()
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 50)
    -- unloader at z = 10 (40 m back), look 6 m ahead along the track, but stay at least 12 m back
    local x, z = trail:pursuitPoint(0.5, 10, 6, 12)
    lu.assertAlmostEquals(z, 16, 0.1)
    x, z = trail:pursuitPoint(0.5, 35, 6, 12)
    lu.assertAlmostEquals(z, 38, 0.1)
    lu.assertAlmostEquals(x, 0, 1e-6)
end

--- north along x = 0 up to z = 52, a 270 degree loop of radius 3 to the right side (+x), then west along z = 49:
--- the track crosses itself at (0, 49)
local function driveCornerLoop(trail)
    driveStraight(trail, 0, 0, 52)
    for a = 0, 1.5 * math.pi, 0.02 do
        trail:add(3 - 3 * math.cos(a), 52 + 3 * math.sin(a))
    end
    for x = 3, -10, -0.1 do
        trail:add(x, 49)
    end
end

function TestHarvesterTrail:testALoopIsCutAtTheCrossing()
    local trail = HarvesterTrail.new()
    driveCornerLoop(trail)
    -- 10 m back is the crossing, 2 m further the incoming track; without cutting it would be in the loop
    local x, z = trail:pointBack(12)
    lu.assertAlmostEquals(x, 0, 0.1)
    lu.assertAlmostEquals(z, 47, 0.2)
end

function TestHarvesterTrail:testAfterCuttingTheLoopDistancesAreMeasuredWithoutIt()
    local trail = HarvesterTrail.new()
    driveCornerLoop(trail)
    lu.assertAlmostEquals(trail:distanceBack(0, 40), 10 + 9, 0.2)
end

function TestHarvesterTrail:testWhileStillInTheLoopNothingIsCut()
    local trail = HarvesterTrail.new()
    driveStraight(trail, 0, 0, 52)
    for a = 0, math.pi, 0.02 do
        trail:add(3 - 3 * math.cos(a), 52 + 3 * math.sin(a))
    end
    local x, z = trail:pointBack(3 * math.pi / 2)
    lu.assertAlmostEquals(x, 3, 0.1)
    lu.assertAlmostEquals(z, 55, 0.1)
end
