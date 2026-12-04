--[[
FS25_Lotse - SimTrailer tests
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One-axle trailer behind the simulated tractor (tests/sim/Trailer.lua).
Kinematics of an off-axle hitch (hitch a behind the tractor's rear axle, drawbar L, articulation
theta = tractor yaw - trailer yaw, tractor speed v and yaw rate w):
  trailer yaw rate = (v sin(theta) - a w cos(theta)) / L
Driving straight (w = 0) this gives d(theta)/ds = -sin(theta) / L, so tan(theta/2) shrinks with
exp(-s/L) forwards and grows with exp(s/L) in reverse.
On a circle of radius R (rear axle) the steady state is R sin(theta) - a cos(theta) = L:
  theta = atan(a/R) + asin(L / sqrt(R^2 + a^2)), trailer axle radius sqrt(R^2 + a^2 - L^2).
]]
local lu = require("luaunit")
dofile(ROOT .. "/tests/sim/Vehicle.lua")
dofile(ROOT .. "/tests/sim/Trailer.lua")

local DT = 0.05
local A, L = 1.5, 6

local function newTractor(params)
    local p = { wheelbase = 4, maxSteeringAngle = math.rad(35), maxSpeed = 10 }
    for k, v in pairs(params or {}) do
        p[k] = v
    end
    return SimVehicle.new(p)
end

--- puts the tractor on a constant circle (radius > 0 left, < 0 right, nil = straight) at a constant speed
local function setupMotion(tractor, speed, radius)
    tractor.speed = speed
    local cmd = { speed = math.abs(speed), moveForwards = speed >= 0, localX = 0, localZ = 10 }
    if radius then
        tractor.steering = math.atan(tractor.wheelbase / radius)
        cmd.localX, cmd.localZ = radius, math.abs(radius)
    end
    return cmd
end

--- drives until the tractor covered `distance` m; onStep returning true stops early
local function drive(tractor, trailer, cmd, distance, onStep)
    local target = tractor.distance + distance
    while tractor.distance < target - 1e-9 do
        tractor:step(DT, cmd)
        trailer:step(DT)
        if onStep and onStep(tractor, trailer) then
            return
        end
    end
end

local function dist(x1, z1, x2, z2)
    return math.sqrt((x1 - x2) ^ 2 + (z1 - z2) ^ 2)
end

local function hitchOf(tractor, a)
    return tractor.x - math.sin(tractor.yaw) * a, tractor.z - math.cos(tractor.yaw) * a
end

local function steadyArticulation(R, a, l)
    return math.atan(a / R) + math.asin(l / math.sqrt(R * R + a * a))
end

TestSimTrailer = {}

-- attaching ---------------------------------------------------------------------------------------

function TestSimTrailer:testDefaults()
    local trailer = SimTrailer.new({ tractor = newTractor() })
    lu.assertEquals(trailer.hitchOffset, 1.5)
    lu.assertEquals(trailer.drawbarLength, 6)
    lu.assertAlmostEquals(trailer.maxArticulation, math.rad(60), 1e-12)
end

function TestSimTrailer:testAttachesInLineBehindTheTractor()
    local tractor = newTractor({ x = 10, z = -5, yaw = 0.7 })
    local trailer = SimTrailer.new({ tractor = tractor, hitchOffset = A, drawbarLength = L })
    local pose = trailer:getPose()
    lu.assertAlmostEquals(pose.yaw, 0.7, 1e-12)
    lu.assertAlmostEquals(pose.dirX, math.sin(0.7), 1e-12)
    lu.assertAlmostEquals(pose.dirZ, math.cos(0.7), 1e-12)
    lu.assertAlmostEquals(pose.x, 10 - math.sin(0.7) * (A + L), 1e-12)
    lu.assertAlmostEquals(pose.z, -5 - math.cos(0.7) * (A + L), 1e-12)
    local hx, hz = trailer:getHitch()
    lu.assertAlmostEquals(hx, 10 - math.sin(0.7) * A, 1e-12)
    lu.assertAlmostEquals(hz, -5 - math.cos(0.7) * A, 1e-12)
    lu.assertEquals(trailer:articulation(), 0)
    lu.assertFalse(trailer:isJackknifed())
end

function TestSimTrailer:testInitialYawGivesTheArticulation()
    local tractor = newTractor({ yaw = 0.2 })
    local trailer = SimTrailer.new({ tractor = tractor, yaw = -0.1, drawbarLength = L })
    lu.assertAlmostEquals(trailer:articulation(), 0.3, 1e-12)
    local pose = trailer:getPose()
    local hx, hz = trailer:getHitch()
    lu.assertAlmostEquals(dist(pose.x, pose.z, hx, hz), L, 1e-12)
    lu.assertAlmostEquals(pose.x, hx - math.sin(-0.1) * L, 1e-12)
end

function TestSimTrailer:testArticulationIsNormalised()
    -- 3.0 - (-3.0) = 6.0 rad is really -0.283 rad
    local trailer = SimTrailer.new({ tractor = newTractor({ yaw = 3.0 }), yaw = -3.0 })
    lu.assertAlmostEquals(trailer:articulation(), 6.0 - 2 * math.pi, 1e-12)
    trailer = SimTrailer.new({ tractor = newTractor({ yaw = -3.0 }), yaw = 3.0 })
    lu.assertAlmostEquals(trailer:articulation(), 2 * math.pi - 6.0, 1e-12)
    trailer = SimTrailer.new({ tractor = newTractor({ yaw = math.pi / 2 }), yaw = -math.pi / 2 })
    lu.assertAlmostEquals(trailer:articulation(), math.pi, 1e-12)     -- (-pi, pi]
end

-- forward ------------------------------------------------------------------------------------------

function TestSimTrailer:testStraightForwardStaysInLine()
    local tractor = newTractor({ x = 3, z = 4, yaw = 0.7 })
    local trailer = SimTrailer.new({ tractor = tractor, hitchOffset = A, drawbarLength = L })
    local cmd = setupMotion(tractor, 3)
    local steps = 0
    drive(tractor, trailer, cmd, 50, function()
        local pose = trailer:getPose()
        lu.assertAlmostEquals(trailer:articulation(), 0, 1e-9)
        lu.assertAlmostEquals(dist(pose.x, pose.z, tractor.x, tractor.z), A + L, 1e-9)
        lu.assertAlmostEquals(pose.x, tractor.x - math.sin(0.7) * (A + L), 1e-9)
        lu.assertAlmostEquals(pose.z, tractor.z - math.cos(0.7) * (A + L), 1e-9)
        steps = steps + 1
    end)
    lu.assertTrue(steps > 300)
end

function TestSimTrailer:testInitialArticulationDecaysForward()
    local tractor = newTractor()
    local theta0 = 0.3
    local trailer = SimTrailer.new({ tractor = tractor, yaw = -theta0, hitchOffset = A, drawbarLength = L })
    local cmd = setupMotion(tractor, 2)
    local last = theta0
    drive(tractor, trailer, cmd, 30, function()
        local theta = trailer:articulation()
        lu.assertTrue(theta > 0 and theta <= last + 1e-12)
        last = theta
        -- tractrix: tan(theta/2) = tan(theta0/2) exp(-s/L)
        local expected = 2 * math.atan(math.tan(theta0 / 2) * math.exp(-tractor.distance / L))
        lu.assertTrue(math.abs(theta - expected) < 0.005 * theta0, "theta " .. theta .. " expected " .. expected)
    end)
    lu.assertTrue(last < 0.3 * math.exp(-30 / L) * 1.1)
end

local function driveCircle(radius, distance)
    local tractor = newTractor({ yaw = 0.4 })
    local trailer = SimTrailer.new({ tractor = tractor, hitchOffset = A, drawbarLength = L })
    local cmd = setupMotion(tractor, 2, radius)
    -- centre of the tractor's circle: left of the rear axle for radius > 0
    local cx = tractor.x + math.cos(tractor.yaw) * radius
    local cz = tractor.z - math.sin(tractor.yaw) * radius
    local maxDrawbarError = 0
    drive(tractor, trailer, cmd, distance, function()
        local pose = trailer:getPose()
        local hx, hz = hitchOf(tractor, A)
        maxDrawbarError = math.max(maxDrawbarError, math.abs(dist(pose.x, pose.z, hx, hz) - L))
    end)
    return tractor, trailer, cx, cz, maxDrawbarError
end

function TestSimTrailer:testSteadyLeftCircleMatchesTheAnalyticArticulation()
    local R = 10
    local tractor, trailer, cx, cz, maxDrawbarError = driveCircle(R, 250)
    local pose = trailer:getPose()
    lu.assertAlmostEquals(dist(tractor.x, tractor.z, cx, cz), R, 1e-6)    -- the tractor really circles
    lu.assertAlmostEquals(trailer:articulation(), steadyArticulation(R, A, L), 0.002)
    lu.assertAlmostEquals(dist(pose.x, pose.z, cx, cz), math.sqrt(R * R + A * A - L * L), 0.01)
    lu.assertTrue(dist(pose.x, pose.z, cx, cz) < R)                        -- cuts inside (a < L)
    lu.assertTrue(maxDrawbarError < 1e-9)
    lu.assertFalse(trailer:isJackknifed())
end

function TestSimTrailer:testSteadyRightCircleIsTheMirrorImage()
    local R = 12
    local _, trailer, cx, cz = driveCircle(-R, 250)
    local pose = trailer:getPose()
    lu.assertAlmostEquals(trailer:articulation(), -steadyArticulation(R, A, L), 0.002)
    lu.assertAlmostEquals(dist(pose.x, pose.z, cx, cz), math.sqrt(R * R + A * A - L * L), 0.01)
end

function TestSimTrailer:testOneBigStepEqualsManySmallSteps()
    local function run(dt, n)
        local tractor = newTractor({ yaw = 0.3 })
        local trailer = SimTrailer.new({ tractor = tractor, yaw = 0.1, hitchOffset = A, drawbarLength = L })
        local cmd = setupMotion(tractor, 3, 8)
        for _ = 1, n do
            tractor:step(dt, cmd)
            trailer:step(dt)
        end
        return trailer:getPose()
    end
    local coarse, fine = run(2.0, 1), run(0.05, 40)
    lu.assertAlmostEquals(coarse.x, fine.x, 1e-3)
    lu.assertAlmostEquals(coarse.z, fine.z, 1e-3)
    lu.assertAlmostEquals(coarse.yaw, fine.yaw, 1e-3)
end

-- reverse ------------------------------------------------------------------------------------------

function TestSimTrailer:testReversingStraightMakesTheArticulationGrow()
    local tractor = newTractor()
    local theta0 = 0.05
    local trailer = SimTrailer.new({ tractor = tractor, yaw = -theta0, hitchOffset = A, drawbarLength = L })
    local cmd = setupMotion(tractor, -2)
    local last = theta0
    drive(tractor, trailer, cmd, 12, function()
        local theta = trailer:articulation()
        lu.assertTrue(theta >= last - 1e-12)
        last = theta
        -- unstable: tan(theta/2) = tan(theta0/2) exp(+s/L)
        local expected = 2 * math.atan(math.tan(theta0 / 2) * math.exp(tractor.distance / L))
        lu.assertTrue(math.abs(theta - expected) < 0.01 * expected, "theta " .. theta .. " expected " .. expected)
    end)
    lu.assertTrue(tractor.z < -11.9)                     -- really went backwards
    lu.assertTrue(last > 5 * theta0)
end

function TestSimTrailer:testTightReverseJackknifesAndStaysLatched()
    local tractor = newTractor()
    local trailer = SimTrailer.new({ tractor = tractor, hitchOffset = A, drawbarLength = L })
    local cmd = setupMotion(tractor, -2, 8)
    drive(tractor, trailer, cmd, 40, function()
        return trailer:isJackknifed()
    end)
    lu.assertTrue(trailer:isJackknifed())
    lu.assertTrue(tractor.distance < 40)
    lu.assertTrue(math.abs(trailer:articulation()) > trailer.maxArticulation)
    lu.assertTrue(trailer.maxArticulationSeen > trailer.maxArticulation)
    local seen = trailer.maxArticulationSeen

    -- straightening out forwards does not clear the latch
    drive(tractor, trailer, setupMotion(tractor, 2), 40)
    lu.assertTrue(math.abs(trailer:articulation()) < math.rad(5))
    lu.assertTrue(trailer:isJackknifed())
    lu.assertEquals(trailer.maxArticulationSeen, seen)

    trailer:reset()
    lu.assertFalse(trailer:isJackknifed())
    lu.assertEquals(trailer.maxArticulationSeen, 0)
    lu.assertEquals(trailer:articulation(), 0)
    local pose = trailer:getPose()
    lu.assertAlmostEquals(dist(pose.x, pose.z, tractor.x, tractor.z), A + L, 1e-9)
end

function TestSimTrailer:testMaxArticulationSeenTracksTheLargestAngle()
    local tractor = newTractor()
    local trailer = SimTrailer.new({ tractor = tractor, yaw = 0.2 })
    lu.assertAlmostEquals(trailer.maxArticulationSeen, 0.2, 1e-12)
    drive(tractor, trailer, setupMotion(tractor, 2), 20)
    lu.assertAlmostEquals(trailer.maxArticulationSeen, 0.2, 1e-12)
    lu.assertFalse(trailer:isJackknifed())
end

-- helpers ------------------------------------------------------------------------------------------

function TestSimTrailer:testPointAlong()
    local tractor = newTractor({ x = 2, z = 1, yaw = 0 })
    local trailer = SimTrailer.new({ tractor = tractor, yaw = math.pi / 2, hitchOffset = A, drawbarLength = L })
    -- trailer faces +x, its axle is L in -x from the hitch (2, -0.5)
    local pose = trailer:getPose()
    lu.assertAlmostEquals(pose.x, 2 - L, 1e-12)
    lu.assertAlmostEquals(pose.z, -0.5, 1e-12)
    local x, z = trailer:pointAlong(2)
    lu.assertAlmostEquals(x, 2 - L + 2, 1e-12)
    lu.assertAlmostEquals(z, -0.5, 1e-12)
    x, z = trailer:pointAlong(-3)
    lu.assertAlmostEquals(x, 2 - L - 3, 1e-12)
    lu.assertAlmostEquals(z, -0.5, 1e-12)
    x, z = trailer:pointAlong(L)                         -- the hitch
    lu.assertAlmostEquals(x, 2, 1e-12)
    lu.assertAlmostEquals(z, -0.5, 1e-12)
end
