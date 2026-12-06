--[[
PathFollower, stopping at the end of a path (stopAtEnd): the last leg of a trip to a place where the vehicle stands
(e.g. a parking bay) brakes with the follower's comfortable deceleration so the vehicle stands at the last point,
heading as planned. Without it (the default) a leg keeps its speed to the end: the next leg chains on.
Closed loop with SimVehicle (tests/sim/Vehicle.lua). The other PathFollower tests: test_drive_path_follower.lua.
]]
local lu = require("luaunit")
for _, f in ipairs({ "drive/PathFollower" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")

local P = PathFollower.DEFAULTS
local DT = 0.05
local FIELD_SPEED = 15 / 3.6

--- straight path along +z from z0 to z1, points every 0.5 m
local function straight(z0, z1, forward)
    local pts = {}
    local step = z1 > z0 and 0.5 or -0.5
    for z = z0, z1, step do
        table.insert(pts, { x = 0, z = z, yaw = 0, forward = forward })
    end
    return pts
end

--- straight along +z to z = 20, then a left arc of radius r through `angle` (rad), then `tail` m straight on
--- (e.g. into a parking bay), points every ~0.5 m
local function straightThenArc(r, angle, tail)
    local pts = straight(0, 20, true)
    local n = math.ceil(r * angle / 0.5)
    for k = 1, n do
        local a = angle * k / n
        -- left turn (yaw grows) round the centre at (r, 20): x = r - r cos a, z = 20 + r sin a
        table.insert(pts, { x = r - r * math.cos(a), z = 20 + r * math.sin(a), yaw = a, forward = true })
    end
    local e, ex, ez = pts[#pts], math.sin(angle), math.cos(angle)
    for d = 0.5, tail or 0, 0.5 do
        table.insert(pts, { x = e.x + ex * d, z = e.z + ez * d, yaw = angle, forward = true })
    end
    return pts
end

local function headingOf(v)
    return math.atan2(math.sin(v.yaw), math.cos(v.yaw))
end

local function angleDiff(a, b)
    return math.abs((a - b + math.pi) % (2 * math.pi) - math.pi)
end

--- drives the path until the follower is finished, then commands STOP (as the drivers do) until the vehicle
--- stands. Returns the vehicle and the largest deceleration while following (m/s^2).
local function drive(path, params, vehicleParams)
    local v = SimVehicle.new(vehicleParams)
    local f = PathFollower.new(path, params)
    local maxDecel, steps = 0, 0
    while not f:isFinished() and steps < 20000 do
        local cmd = f:update(v:getPose())
        if f:isFinished() then break end
        local before = math.abs(v.speed)
        v:step(DT, cmd)
        maxDecel = math.max(maxDecel, (before - math.abs(v.speed)) / DT)
        steps = steps + 1
    end
    lu.assertTrue(f:isFinished(), "did not reach the end")
    local finishSpeed = math.abs(v.speed)
    local stop = { localX = 0, localZ = 1, speed = 0, allowedToDrive = false, moveForwards = true }
    for _ = 1, 400 do
        v:step(DT, stop)
    end
    return v, maxDecel, finishSpeed
end

TestPathFollowerStopAtEnd = {}

function TestPathFollowerStopAtEnd:testStandsAtTheLastPointOfAStraightPath()
    local v = drive(straight(0, 40, true), { speed = FIELD_SPEED, stopAtEnd = true })
    lu.assertTrue(math.abs(v.z - 40) <= 0.3, string.format("stands at z = %.2f, the end is at 40", v.z))
    lu.assertTrue(math.abs(v.x) <= 0.05)
end

function TestPathFollowerStopAtEnd:testBrakesComfortablyAndIsSlowWhenItFinishes()
    local _, maxDecel, finishSpeed = drive(straight(0, 40, true), { speed = FIELD_SPEED, stopAtEnd = true })
    -- (the closed loop at DT brakes a few per cent harder than the profile)
    lu.assertTrue(maxDecel <= P.deceleration * 1.1,
            string.format("brakes at %.2f m/s^2, comfortable is %.2f", maxDecel, P.deceleration))
    lu.assertTrue(finishSpeed <= P.creepSpeed + 0.05,
            string.format("%.2f m/s when the path is finished", finishSpeed))
end

local UNLOADER = { wheelbase = 3, maxSteeringAngle = math.atan(3 / 6), steeringRate = 0.8 }

--- out of a curve and 3 m straight into the end (like into a parking bay)
function TestPathFollowerStopAtEnd:testStandsAtTheEndOfACurveIntoABayHeadingAsPlanned()
    local path = straightThenArc(8, math.pi / 2, 3)
    local e = path[#path]
    local v = drive(path, { speed = FIELD_SPEED, stopAtEnd = true }, UNLOADER)
    local d = math.sqrt((v.x - e.x) ^ 2 + (v.z - e.z) ^ 2)
    lu.assertTrue(d <= 0.3, string.format("stands %.2f m from the last point", d))
    lu.assertTrue(angleDiff(headingOf(v), math.pi / 2) <= math.rad(3),
            string.format("heading %.1f deg, planned 90", math.deg(headingOf(v))))
end

--- the path ends in a curve of the unloader's turning radius (as planned ways into a parking bay do): pure pursuit
--- cuts a curve, with the full lookahead by about 7 degrees; on the final approach it looks ahead less
function TestPathFollowerStopAtEnd:testStandsAtTheEndOfATightCurveHeadingAsPlanned()
    local path = straightThenArc(6, math.pi / 2)
    local e = path[#path]
    local v = drive(path, { speed = FIELD_SPEED, stopAtEnd = true }, UNLOADER)
    local d = math.sqrt((v.x - e.x) ^ 2 + (v.z - e.z) ^ 2)
    lu.assertTrue(d <= 0.3, string.format("stands %.2f m from the last point", d))
    lu.assertTrue(angleDiff(headingOf(v), math.pi / 2) <= math.rad(4),
            string.format("heading %.1f deg, planned 90", math.deg(headingOf(v))))
end

--- the shorter lookahead is only for the final approach: before it, it aims as far ahead as ever
function TestPathFollowerStopAtEnd:testFullLookaheadBeforeTheFinalApproach()
    local f = PathFollower.new(straight(0, 40, true), { speed = FIELD_SPEED, stopAtEnd = true })
    local cmd = f:update({ x = 0, z = 10, dirX = 0, dirZ = 1, speed = FIELD_SPEED })
    lu.assertAlmostEquals(cmd.localZ, P.lookahead, 0.51)
end

function TestPathFollowerStopAtEnd:testReverseLegStandsAtItsEnd()
    -- the vehicle faces +z and backs down from z = 30 to z = 10
    local v = drive(straight(30, 10, false), { speed = 1.5, maxReverseSpeed = 1.5, stopAtEnd = true },
                    { z = 30 })
    lu.assertTrue(math.abs(v.z - 10) <= 0.3, string.format("stands at z = %.2f, the end is at 10", v.z))
end

function TestPathFollowerStopAtEnd:testSetStopAtEndOnALegAlreadyBuilt()
    local f = PathFollower.new(straight(0, 40, true), { speed = FIELD_SPEED })
    f:setStopAtEnd(true)
    local cmd = f:update({ x = 0, z = 38, dirX = 0, dirZ = 1, speed = FIELD_SPEED })
    lu.assertTrue(cmd.speed < FIELD_SPEED, "slows down before the end")
end

--- a leg followed by another leg in the same direction keeps its speed to its end (the default)
function TestPathFollowerStopAtEnd:testWithoutStopAtEndItKeepsItsSpeedToTheEnd()
    local f = PathFollower.new(straight(0, 40, true), { speed = FIELD_SPEED })
    local cmd = f:update({ x = 0, z = 37.5, dirX = 0, dirZ = 1, speed = FIELD_SPEED })
    lu.assertFalse(f:isFinished())
    lu.assertAlmostEquals(cmd.speed, FIELD_SPEED, 1e-9)
end

--- stopping at the end must not slow it down where it is not needed: far from the end it drives at full speed
function TestPathFollowerStopAtEnd:testFullSpeedUntilItMustBrake()
    local f = PathFollower.new(straight(0, 40, true), { speed = FIELD_SPEED, stopAtEnd = true })
    -- braking distance from field speed at the comfortable deceleration: v^2 / 2a = 8.7 m
    local cmd = f:update({ x = 0, z = 30, dirX = 0, dirZ = 1, speed = FIELD_SPEED })
    lu.assertAlmostEquals(cmd.speed, FIELD_SPEED, 1e-9)
end
