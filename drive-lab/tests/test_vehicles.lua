--[[
The vehicles of the drive lab (physics only, decided by the user 2026-12-08: learn to drive first).
  Rig      tractor (kinematic bicycle, reference: the middle of its rear axle) pulling a one-axle trailer (hitch
           behind the rear axle, the trailer's axle drawbar m behind the hitch)
  Chopper  forage harvester steered by its rear wheels (reference: the middle of its front axle), header ahead
Conventions: yaw = atan2(dirX, dirZ), facing +z the left is +x, yaw grows turning left.
Command: { curvature (1/m, > 0 left, for its reference point), speed (m/s, < 0 reverse) }.
]]
local lu = require("luaunit")
local Vehicles = require("sim.Vehicles")

local DT = 0.05

local function drive(v, cmd, seconds)
    for _ = 1, math.floor(seconds / DT + 0.5) do
        v:step(DT, cmd)
    end
end

TestVehicles = {}

function TestVehicles:testTheRigDrivesStraightAndItsTrailerFollowsInLine()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    drive(rig, { curvature = 0, speed = 3 }, 10)
    lu.assertAlmostEquals(rig.x, 0, 1e-6)
    lu.assertAlmostEquals(rig.z, 30 - 3 * 3 / (2 * rig.acceleration), 0.1, "10 s at 3 m/s, less the 2 s it accelerates")
    lu.assertAlmostEquals(rig:articulation(), 0, 1e-6)
    local t = rig:trailerPose()
    lu.assertAlmostEquals(t.z, rig.z - rig.hitchOffset - rig.drawbarLength, 1e-6)
end

function TestVehicles:testTheTractorCannotSteerTighterThanItsLock()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    drive(rig, { curvature = 1, speed = 2 }, 30)
    -- full lock: the tractor runs round a circle of its minimum radius
    lu.assertAlmostEquals(rig:curvature(), 1 / rig.minTurningRadius, 1e-6)
end

function TestVehicles:testForwardsOnACircleTheTrailerSettlesInside()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    drive(rig, { curvature = 1 / 15, speed = 2 }, 120)
    -- steady state: articulation from the hitch geometry (turning left: the trailer is turned right of the tractor)
    local R, h, L = 15, rig.hitchOffset, rig.drawbarLength
    local expected = math.atan(h / R) + math.asin(L / math.sqrt(R * R + h * h))
    lu.assertAlmostEquals(rig:articulation(), expected, math.rad(1))
end

function TestVehicles:testBackingUpWithoutCorrectionTheTrailerFoldsAway()
    -- what every driver knows: backing a trailer is unstable
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(5) })
    drive(rig, { curvature = 0, speed = -1 }, 15)
    lu.assertTrue(math.abs(rig:articulation()) > math.rad(20))
end

function TestVehicles:testPastTheLimitTheRigCountsAsJackknifed()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(5) })
    drive(rig, { curvature = 0, speed = -1 }, 60)
    lu.assertTrue(rig:isJackknifed())
end

function TestVehicles:testTheChopperSteersWithItsRearWheels()
    local h = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    drive(h, { curvature = 1 / 20, speed = 2 }, 5)
    lu.assertTrue(h.x > 0, "a left curve: to +x")
    lu.assertTrue(h.yaw > 0)
    -- the rear swings out the other way: the rear axle moves to -x first
    local h2 = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    h2:step(DT, { curvature = 1 / h2.minTurningRadius, speed = 0.1 })
    for _ = 1, 40 do h2:step(DT, { curvature = 1 / h2.minTurningRadius, speed = 1 }) end
    local rear = h2:rearAxle()
    lu.assertTrue(rear.x < h2.x, "the rear axle swings out to the right")
end

function TestVehicles:testOutlinesForCollisionsAndTheDrawing()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 })
    local boxes = rig:outline()
    lu.assertEquals(#boxes, 3, "tractor, trailer and its drawbar")
    local h = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    lu.assertEquals(#h:outline(), 2, "body and header")
    lu.assertAlmostEquals(h:outline()[2].width, h.headerWidth, 1e-9)
end

---------------------------------------------------------------------------------------------------------------------
-- features/trailers.feature: trailers with several axles and forced steering, as the game computes them

local KMH = 1 / 3.6

local function settled(trailer, curvature, speed, seconds)
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { trailer = trailer })
    drive(rig, { curvature = curvature, speed = speed }, seconds or 120)
    return rig
end

--- the steady articulation of a one-axle trailer L m behind the hitch on a circle of radius R
local function steadyArticulation(R, h, L)
    return math.atan(h / R) + math.asin(L / math.sqrt(R * R + h * h))
end

--- how far the trailer's pivot is from the centre of the tractor's circle (radius R, turning left)
local function trailerRadius(rig, R)
    local cx, cz = rig.x + math.cos(rig.yaw) * R, rig.z - math.sin(rig.yaw) * R   -- the centre: R to the left
    local t = rig:trailerPose()
    return math.sqrt((t.x - cx) ^ 2 + (t.z - cz) ^ 2)
end

function TestVehicles:testTwoFixedAxlesActAsOneInBetween()
    local rig = settled({ axles = { { distance = 6 }, { distance = 8 } } }, 1 / 15, 2)
    local L = (36 + 64) / (6 + 8)
    lu.assertAlmostEquals(rig.drawbarLength, L, 1e-9, "its pivot")
    lu.assertAlmostEquals(rig:articulation(), steadyArticulation(15, rig.hitchOffset, L), math.rad(1))
end

function TestVehicles:testTheCargos750SteersItsRearAxleAgainstTheTurn()
    local R = 15
    local rig = settled("cargos750", 1 / R, 10 * KMH)
    local theta = rig:articulation()
    lu.assertTrue(theta > 0, "turning left: the tractor turned left of the trailer")
    local angles = rig:axleAngles()
    lu.assertEquals(#angles, 2)
    lu.assertAlmostEquals(angles[1], 0, 1e-12, "the front axle is fixed")
    local expected = math.max(-math.rad(15), math.min(math.rad(15), -0.7 * theta * (1 - 10 / 90)))
    lu.assertAlmostEquals(angles[2], expected, math.rad(0.3))
    -- with its rear axle fixed it would cut in further
    local fixed = settled({ axles = { { distance = 6.206 }, { distance = 7.734 } } }, 1 / R, 10 * KMH)
    lu.assertTrue(trailerRadius(rig, R) > trailerRadius(fixed, R) + 0.1,
        string.format("steered %.2f m, fixed %.2f m from the centre", trailerRadius(rig, R), trailerRadius(fixed, R)))
end

function TestVehicles:testTheSteeringFadesWithSpeed()
    local rig = settled("cargos750", 1 / 100, 36 * KMH, 60)
    local theta = rig:articulation()
    lu.assertAlmostEquals(rig.speed, 10, 1e-6)
    lu.assertAlmostEquals(rig:axleAngles()[2], -0.7 * theta * (1 - 36 / 90), math.rad(0.05))
end

function TestVehicles:testBackingUpTheCargosStraightensItsAxle()
    local rig = settled("cargos750", 1 / 15, 10 * KMH)
    lu.assertTrue(math.abs(rig:axleAngles()[2]) > math.rad(5))
    drive(rig, { curvature = 1 / 15, speed = -1 }, 3)
    lu.assertAlmostEquals(rig:axleAngles()[2], 0, 1e-12, "straight while reversing")
    -- straight, it backs like a wagon with two fixed axles
    local a = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(5) }, { trailer = "cargos750" })
    local b = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(5) },
        { trailer = { axles = { { distance = 6.206 }, { distance = 7.734 } } } })
    drive(a, { curvature = 0, speed = -1 }, 5)
    drive(b, { curvature = 0, speed = -1 }, 5)
    lu.assertAlmostEquals(a:articulation(), b:articulation(), 1e-9)
end

function TestVehicles:testTheCargos760SteersFrontWithRearAgainst()
    local rig = settled("cargos760", 1 / 20, 10 * KMH)
    local angles = rig:axleAngles()
    lu.assertEquals(#angles, 3)
    local A = rig.axleAngle
    lu.assertTrue(A > 0)
    lu.assertAlmostEquals(angles[1], math.min(math.rad(20), 0.2 * A), 1e-9, "front: with the turn")
    lu.assertAlmostEquals(angles[2], 0, 1e-12, "middle: fixed")
    lu.assertAlmostEquals(angles[3], math.max(-math.rad(15), -0.7 * A), 1e-9, "rear: against it")
    lu.assertAlmostEquals(A, rig:articulation() * (1 - 10 / 90), math.rad(0.3))
end

function TestVehicles:testAWagonThatSteersBackwardsKeepsSteering()
    local trailer = { axles = { { distance = 6 }, { distance = 7.5, steerScale = -1, rotMax = math.rad(15) } },
                      steering = { startSpeed = 0, endSpeed = 90, backwards = true } }
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(8) }, { trailer = trailer })
    drive(rig, { curvature = 0, speed = -1 }, 1)
    local theta = rig:articulation()
    lu.assertAlmostEquals(rig:axleAngles()[2], -theta * (1 - 3.6 / 90), math.rad(0.5))
end

function TestVehicles:testTheUsersTractors()
    local expect = {
        fendt1050 = { wheelbase = 3.310, radius = 6.10, hitch = 0.849, limit = 50 },
        fendt930 = { wheelbase = 3.162, radius = 5.03, hitch = 0.814, limit = 50 },
        axion960 = { wheelbase = 3.164, radius = 4.57, hitch = 0.745, limit = 45 },
    }
    for name, e in pairs(expect) do
        local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = name, trailer = "cargos750" })
        lu.assertAlmostEquals(rig.wheelbase, e.wheelbase, 1e-3, name)
        lu.assertAlmostEquals(rig.minTurningRadius, e.radius, 0.01, name)
        lu.assertAlmostEquals(rig.hitchOffset, e.hitch, 1e-3, name)
        lu.assertAlmostEquals(rig.maxArticulation, math.rad(e.limit), 1e-9, name)
        drive(rig, { curvature = 1, speed = 1 }, 5)
        lu.assertAlmostEquals(rig:curvature(), 1 / e.radius, 1e-6, name .. ": full lock")
    end
end

function TestVehicles:testTheTrailerHasANarrowDrawbarAndItsBodyBehind()
    -- asked for by the user (2026-12-08): the drawbar must be drawn; it is narrow, the body starts behind it
    -- (Cargos 750 i3d: drawbar hinge 2.09 m behind the eye, the body's front 1.8 m behind it)
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local boxes = rig:outline()
    local body, bar = boxes[2], boxes[3]
    local hz = rig.z - rig.hitchOffset
    lu.assertAlmostEquals(body.z + body.front, hz - 1.8, 1e-6, "the body's front 1.8 m behind the hitch")
    lu.assertAlmostEquals(body.z - body.rear, hz - 10.205, 1e-6, "its rear end")
    lu.assertAlmostEquals(body.width, 2.75, 1e-9)
    lu.assertAlmostEquals(bar.z + bar.front, hz, 1e-6, "the drawbar from the hitch")
    lu.assertAlmostEquals(bar.z - bar.rear, hz - 1.8, 1e-6, "to the body")
    lu.assertTrue(bar.width < 1, "narrow")
    -- folded 45 degrees the tractor's corner is beside the drawbar, not inside the trailer's body
    local folded = Vehicles.rig({ x = 0, z = 0, yaw = 0, articulation = math.rad(45) },
        { tractor = "fendt1050", trailer = "cargos750" })
    local b = folded:outline()[2]
    local fx, fz = math.sin(b.yaw), math.cos(b.yaw)
    -- the tractor's rear corner on the inside of the fold (left side: +x)
    local cx, cz = folded.x + folded.tractorWidth / 2, folded.z - folded.tractorRear
    local along = (cx - b.x) * fx + (cz - b.z) * fz
    lu.assertTrue(along > b.front, "ahead of the body's front")
end

--- a planner tries thousands of states with one vehicle: put somewhere (place) it is as a new one there
function TestVehicles:testPutSomewhereElseItIsAsANewOneThere()
    local pose = { x = 4, z = -7, yaw = 0.4, articulation = -0.3, axleAngle = 0.1, speed = 0.5 }
    for _, make in ipairs({
        function(p) return Vehicles.rig(p, { tractor = "axion960", trailer = "cargos760" }) end,
        function(p) return Vehicles.chopper(p) end,
    }) do
        local used, new = make({ x = 0, z = 0, yaw = 0 }), make(pose)
        drive(used, { curvature = 1, speed = 3 }, 20)
        used:place(pose)
        lu.assertEquals(used, new)
        drive(used, { curvature = 0.1, speed = -1 }, 2)
        drive(new, { curvature = 0.1, speed = -1 }, 2)
        lu.assertEquals(used, new)
    end
end
