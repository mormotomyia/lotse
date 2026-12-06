-- Step definitions for chopper_escort.feature and unloader_position.feature
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ChopperEscort.lua")

local KMH = 1 / 3.6
local STEER = { ["very slightly"] = 0.01, ["slightly"] = 0.02, ["noticeably"] = 0.06, ["sharply"] = 0.4 }
local DIRECTION = { left = 1, right = -1 }        -- turnRate sign: positive = left
local EPS = 1e-6

---------------------------------------------------------------------------
-- Escorting the chopper
-- The chopper stands at the origin facing +z, left is +x, the pipe points to the right (-x).
---------------------------------------------------------------------------
local function escort(world)
    world.result = ChopperEscort.compute(world.h, world.u)
    return world.result
end

local function steer(world, strength, direction)
    local rate = STEER[strength]
    assert(rate, "unknown steering strength: " .. strength)
    world.h.turnRate = rate * DIRECTION[direction]
    world.history = world.history or {}
    world.history[strength] = escort(world)
end

Steps:define("^a chopper drives straight ahead at ([%d%.]+) km/h$", function(world, kmh)
    world.h = { x = 0, z = 0, dirX = 0, dirZ = 1, speed = tonumber(kmh) * KMH, turnRate = 0,
                pipeSide = "right", distanceToHeadland = 200, isTurning = false }
end)
Steps:define("^the pipe points to the right$", function(world)
    world.h.pipeSide = "right"
end)
Steps:define("^the unloader drives beside the pipe$", function(world)
    local P = ChopperEscort.DEFAULTS
    world.u = { x = -P.pipeLateral, z = P.alongOffset }
end)
Steps:define("^the unloader stands ([%d%.]+) m directly behind the chopper$", function(world, m)
    world.u = { x = 0, z = -tonumber(m) }
end)
Steps:define("^the unloader is ([%d%.]+) m too far behind$", function(world, m)
    world.u.z = world.u.z - tonumber(m)
end)
Steps:define("^the unloader is ([%d%.]+) m too far ahead$", function(world, m)
    world.u.z = world.u.z + tonumber(m)
end)
Steps:define("^the chopper is standing still$", function(world)
    world.h.speed = 0
end)
Steps:define("^no side has been harvested yet$", function(world)
    world.h.pipeSide = false
    world.h.freeLeft, world.h.freeRight = false, false
end)
Steps:define("^the chopper steers (.-) to the (%a+)$", function(world, strength, direction)
    steer(world, strength, direction)
end)
Steps:define("^then it steers (.-) to the (%a+)$", function(world, strength, direction)
    steer(world, strength, direction)
end)
Steps:define("^the headland is still ([%d%.]+) m away$", function(world, m)
    world.h.distanceToHeadland = tonumber(m)
end)
Steps:define("^the chopper turns (%a+) at the headland$", function(world, direction)
    world.h.isTurning = true
    world.h.turnRate = 0.3 * DIRECTION[direction]
end)
--- 50 m row towards +z, 180 degree turn to the left with 4 m radius, 5 m back along the next row (x = 8)
Steps:define("^the chopper has driven along a row and turns 180 degrees$", function(world)
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/HarvesterTrail.lua")
    local trail = HarvesterTrail.new()
    for z = 0, 50, 0.1 do trail:add(0, z) end
    for a = 0, math.pi, 0.02 do trail:add(4 - 4 * math.cos(a), 50 + 4 * math.sin(a)) end
    for z = 50, 45, -0.1 do trail:add(8, z) end
    world.h.x, world.h.z, world.h.dirX, world.h.dirZ = 8, 45, 0, -1
    world.h.trail = trail
    world.u = { x = 0, z = 40 }
end)
Steps:define("^the unloader's target lies on the track the chopper has driven$", function(world)
    local r = escort(world)
    local _, offset = world.h.trail:distanceBack(r.targetX, r.targetZ)
    lu.assertTrue(offset < 0.1, string.format("target %.2f m beside the track", offset))
end)
Steps:define("^([%d%.]+) m behind the chopper, measured along the track$", function(world, m)
    local back = world.h.trail:distanceBack(world.result.targetX, world.result.targetZ)
    lu.assertAlmostEquals(back, tonumber(m), 0.1)
end)
Steps:define("^the chopper drives straight ahead again$", function(world)
    world.h.isTurning = false
    world.h.turnRate = 0
end)

Steps:define("^the unloader drives beside the chopper$", function(world)
    lu.assertEquals(escort(world).mode, "beside")
end)
Steps:define("^it drives ([%d%.]+) m to the side of the chopper$", function(world, m)
    lu.assertAlmostEquals(world.result.sideOffset, tonumber(m), EPS)
end)
Steps:define("^it drives at least ([%d%.]+) m to the side of the chopper$", function(world, m)
    local r = world.result or escort(world)
    lu.assertTrue(r.sideOffset >= tonumber(m) - EPS,
            string.format("%.2f m to the side, expected at least %s m", r.sideOffset, m))
end)
Steps:define("^it drives at least ([%d%.]+) m behind the chopper$", function(world, m)
    local behind = -world.result.longitudinal
    lu.assertTrue(behind >= tonumber(m) - EPS, string.format("%.2f m behind, expected at least %s m", behind, m))
end)
Steps:define("^it drives as fast as the chopper$", function(world)
    lu.assertAlmostEquals(world.result.speed, world.h.speed, EPS)
end)
Steps:define("^the unloader moves aside$", function(world)
    lu.assertEquals(world.result.mode, "yield")
end)
Steps:define("^the distance when steering noticeably is greater than when steering slightly$", function(world)
    lu.assertTrue(world.history["noticeably"].sideOffset > world.history["slightly"].sideOffset)
end)
Steps:define("^the unloader drops back behind the chopper$", function(world)
    lu.assertEquals(world.result.mode, "fallBack")
end)
Steps:define("^the unloader gives more room before the headland$", function(world)
    lu.assertEquals(escort(world).mode, "headland")
end)
Steps:define("^the unloader waits diagonally behind the chopper$", function(world)
    local r = escort(world)
    lu.assertEquals(r.mode, "turn")
    lu.assertTrue(r.sideOffset > 1, "not diagonal: " .. r.sideOffset .. " m to the side")
end)
Steps:define("^the unloader waits directly behind the chopper$", function(world)
    local r = escort(world)
    lu.assertEquals(r.mode, "turn")
    lu.assertTrue(math.abs(r.sideOffset) < 0.5, "not directly behind: " .. r.sideOffset .. " m to the side")
end)
Steps:define("^the unloader first moves to the side$", function(world)
    local r = escort(world)
    lu.assertEquals(r.mode, "rejoin")
    lu.assertTrue(r.sideOffset >= ChopperEscort.DEFAULTS.pipeLateral - EPS)
end)
Steps:define("^it does not move any further forwards$", function(world)
    lu.assertTrue(world.result.longitudinal <= world.u.z + EPS)
end)
Steps:define("^the unloader follows behind the chopper$", function(world)
    if world.corner then
        -- unloader_turn.feature: the closed-loop corner run (turn_steps.lua)
        lu.assertEquals(world.corner.modeBefore, "behind")
        return
    end
    local r = escort(world)
    lu.assertEquals(r.mode, "behind")
    lu.assertTrue(r.longitudinal < 0)
    lu.assertAlmostEquals(r.sideOffset, 0, EPS)
end)
Steps:define("^it drives faster than the chopper$", function(world)
    lu.assertTrue(escort(world).speed > world.h.speed)
end)
Steps:define("^at most ([%d%.]+) km/h faster than the chopper$", function(world, kmh)
    local faster = (world.result.speed - world.h.speed) * 3.6
    lu.assertTrue(faster <= tonumber(kmh) + EPS, string.format("%.2f km/h faster", faster))
end)
Steps:define("^it stops and does not reverse$", function(world)
    lu.assertEquals(escort(world).speed, 0)
end)

---------------------------------------------------------------------------
-- Where does the unloader drive? (unloader_position.feature) and catching up
---------------------------------------------------------------------------
local SIDE_NAME = { left = "left", right = "right", behind = "behind" }

local function unloaderOrDefault(world)
    world.u = world.u or { x = 0, z = -12 }
    return world.u
end

local function escortAt(world, overrides)
    local h = {}
    for k, v in pairs(world.h) do
        h[k] = v
    end
    for k, v in pairs(overrides or {}) do
        h[k] = v
    end
    return ChopperEscort.compute(h, unloaderOrDefault(world))
end

Steps:define("^it has a working width of ([%d%.]+) m$", function(world, m)
    world.h.workingWidth = tonumber(m)
end)
Steps:define("^the (%a+) side of the chopper is already harvested$", function(world, side)
    world.h["free" .. (side == "left" and "Left" or "Right")] = true
end)
Steps:define("^there is still standing crop on the (%a+)$", function(world, side)
    world.h["free" .. (side == "left" and "Left" or "Right")] = false
end)
Steps:define("^both sides of the chopper are already harvested$", function(world)
    world.h.freeLeft, world.h.freeRight = true, true
end)
Steps:define("^the chopper circles the field clockwise$", function(world)
    world.h.circling = "clockwise"
end)
-- "on the right" / "on the left" / "behind": the last word is the side
Steps:define("^the chopper driver wants the unloader .-(%a+)$", function(world, side)
    world.h.unloaderSide = SIDE_NAME[side]
end)
Steps:define("^the chopper drives at ([%d%.]+) km/h$", function(world, kmh)
    world.h.speed = tonumber(kmh) * KMH
end)
Steps:define("^the chopper wants to drive at ([%d%.]+) km/h$", function(world, kmh)
    world.h.speed = tonumber(kmh) * KMH
end)
Steps:define("^the unloader is ([%d%.]+) m wide$", function(world, m)
    unloaderOrDefault(world).width = tonumber(m)
end)
Steps:define("^the unloader drives behind the chopper at a safe distance$", function(world)
    local r = escortAt(world)
    world.u = { x = r.targetX, z = r.targetZ }
end)
Steps:define("^the chopper reverses$", function(world)
    world.h.reversing = true
    world.h.speed = 1
end)

--- harvester brakes to a stop, the unloader follows the escort with limited acceleration (1-D, along +z)
Steps:define("^the chopper brakes to a standstill$", function(world)
    local P = ChopperEscort.DEFAULTS
    local dt, brake, unloaderAccel = 0.05, 2.5, 2.5
    local hz, hv = 0, world.h.speed
    local uz, uv = world.u.z, hv
    local minGap = math.huge
    for _ = 1, 400 do
        hv = math.max(0, hv - brake * dt)
        hz = hz + hv * dt
        local r = ChopperEscort.compute({ x = 0, z = hz, dirX = 0, dirZ = 1, speed = hv, turnRate = 0,
                                          freeLeft = false, freeRight = false }, { x = 0, z = uz })
        local wanted = r.speed
        uv = uv + math.max(-unloaderAccel * dt, math.min(unloaderAccel * dt, wanted - uv))
        uz = uz + uv * dt
        minGap = math.min(minGap, (hz - P.harvesterRearOffset) - (uz + P.unloaderFrontOffset))
    end
    world.braking = { minGap = minGap, unloaderSpeed = uv,
                      finalGap = (hz - P.harvesterRearOffset) - (uz + P.unloaderFrontOffset) }
end)

Steps:define("^the unloader drives on the (%a+) of the chopper$", function(world, side)
    local r = escortAt(world)
    world.result = r
    lu.assertNotEquals(r.mode, "behind")
    lu.assertEquals(r.side, SIDE_NAME[side])
end)
Steps:define("^the unloader drives behind the chopper$", function(world)
    world.result = escortAt(world)
    lu.assertEquals(world.result.mode, "behind")
end)
Steps:define("^it stays in the lane the chopper is clearing$", function(world)
    lu.assertTrue(math.abs(world.result.sideOffset) <= world.result.maxLateralOffset + EPS)
end)
Steps:define("^the gap between chopper and unloader is at least ([%d%.]+) m$", function(world, m)
    world.result = escortAt(world)
    lu.assertTrue(world.result.gap >= tonumber(m) - EPS, string.format("gap %.2f m", world.result.gap))
end)
Steps:define("^the gap between chopper and unloader is smaller than at ([%d%.]+) km/h$", function(world, kmh)
    world.result = escortAt(world)
    local other = escortAt(world, { speed = tonumber(kmh) * KMH })
    lu.assertTrue(world.result.gap < other.gap)
end)
Steps:define("^at least ([%d%.]+) m$", function(world, m)
    lu.assertTrue(world.result.gap >= tonumber(m) - EPS, string.format("gap %.2f m", world.result.gap))
end)
Steps:define("^the unloader's trailer stays within reach of the pipe$", function(world)
    local P = ChopperEscort.DEFAULTS
    lu.assertTrue(world.result.gap + P.unloaderLoadOffset <= P.pipeReach + EPS)
end)
Steps:define("^the chopper may drive at most ([%d%.]+) km/h$", function(world, kmh)
    local r = escortAt(world)
    lu.assertNotNil(r.harvesterMaxSpeed)
    lu.assertTrue(r.harvesterMaxSpeed * 3.6 <= tonumber(kmh) + EPS)
end)
Steps:define("^the chopper may drive at ([%d%.]+) km/h$", function(world, kmh)
    local r = escortAt(world)
    lu.assertTrue(r.harvesterMaxSpeed == nil or r.harvesterMaxSpeed * 3.6 >= tonumber(kmh) - EPS)
end)
Steps:define("^it drives behind the chopper offset by at most ([%d%.]+) m$", function(world, m)
    local r = escortAt(world)
    lu.assertEquals(r.mode, "behind")
    lu.assertAlmostEquals(r.maxLateralOffset, tonumber(m), EPS)
    lu.assertTrue(math.abs(r.sideOffset) <= tonumber(m) + EPS)
end)
Steps:define("^the unloader stops with a gap behind the chopper$", function(world)
    local b = world.braking
    lu.assertTrue(b.minGap >= 2, string.format("smallest gap %.2f m", b.minGap))
    lu.assertTrue(b.unloaderSpeed < 0.05, "still driving at " .. b.unloaderSpeed .. " m/s")
    lu.assertTrue(b.finalGap >= ChopperEscort.DEFAULTS.behindMinGap - 0.2, string.format("final gap %.2f m", b.finalGap))
end)
Steps:define("^the unloader also backs up and keeps its distance$", function(world)
    local r0 = escortAt(world)
    world.u = { x = r0.targetX, z = r0.targetZ }
    local r = escortAt(world)
    lu.assertFalse(r.moveForwards)
    lu.assertAlmostEquals(r.speed, world.h.speed, EPS)
end)

-- catching up
Steps:define("^it faces away from the chopper$", function(world)
    world.u.dirX, world.u.dirZ = 0, -1
end)
Steps:define("^it faces the chopper$", function(world)
    world.u.dirX, world.u.dirZ = 0, 1
end)
Steps:define("^the unloader is ([%d%.]+) m to the side of the chopper$", function(world, m)
    world.u = { x = -tonumber(m), z = 0 }
end)
Steps:define("^it drives slightly away from the chopper$", function(world)
    world.u.dirX, world.u.dirZ = -0.2, math.sqrt(1 - 0.04)
end)
Steps:define("^it drives faster than ([%d%.]+) km/h$", function(world, kmh)
    lu.assertTrue(escort(world).speed * 3.6 > tonumber(kmh))
end)
Steps:define("^it drives at ([%d%.]+) km/h$", function(world, kmh)
    lu.assertAlmostEquals(escort(world).speed * 3.6, tonumber(kmh), 1e-6)
end)
Steps:define("^it drives at most ([%d%.]+) km/h$", function(world, kmh)
    lu.assertTrue(escort(world).speed * 3.6 <= tonumber(kmh) + 1e-6)
end)
Steps:define("^at most so fast that it can still brake to chopper speed before reaching the target$", function(world)
    local r = world.result
    local distance = r.longitudinal - world.u.z
    lu.assertTrue(r.speed - world.h.speed <= math.sqrt(2 * ChopperEscort.DEFAULTS.approachDeceleration * distance) + EPS)
end)

---------------------------------------------------------------------------
-- Out of pipe reach to the side while the chopper waits (closed loop)
--   HarvestTeam (mod code: the chopper's rule and the escort) -> commands -> SimVehicle (the unloader)
-- The chopper on a straight row along +z, pipe on the right (-x); it drives 3 m from z = 50 with its unloader out of
-- reach, then stands at (0, 53). Only the unloader moves (the team's commands); the chopper's command is recorded.
---------------------------------------------------------------------------
for _, f in ipairs({ "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/HarvesterDriver",
                     "harvest/HarvesterTrail", "harvest/HarvestTeam" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Courses.lua")
dofile(ROOT .. "/tests/sim/Vehicle.lua")

local function rowPose(x, z, speed)
    return { x = x, z = z, dirX = 0, dirZ = 1, speed = speed }
end

Steps:define("^the chopper has stopped because its unloader is out of reach of the pipe$", function(world)
    world.team = HarvestTeam.new(SimCourses.straight(200, 2, "right"), { driver = { workingSpeed = 3, turnSpeed = 2 } })
end)
Steps:define("^the unloader stands level with its place, but ([%d%.]+) m to the side of the chopper$", function(world, m)
    world.u = { x = -tonumber(m), z = ChopperEscort.DEFAULTS.alongOffset }
end)
Steps:define("^the unloader stands beside the chopper, but ([%d%.]+) m ahead of its place$", function(world, m)
    world.u = { x = -ChopperEscort.DEFAULTS.pipeLateral, z = ChopperEscort.DEFAULTS.alongOffset + tonumber(m) }
end)
Steps:define("^the unloader drives for ([%d%.]+) s$", function(world, seconds)
    local team, offX, offZ = world.team, world.u.x, world.u.z
    local hc
    for i = 0, 10 do                                    -- 3 m at 3 m/s without an unloader at the pipe
        local z = 50 + 0.3 * i
        hc = team:update(0.1, rowPose(0, z, 3), rowPose(offX, z + offZ, 0))
    end
    local run = { stopped = hc.speed == 0 and not hc.allowedToDrive, chopperMoved = false, maxSpeed = 0,
                  minLateral = math.huge }
    local chopper = rowPose(0, 53, 0)
    local u = SimVehicle.new({ x = offX, z = 53 + offZ, yaw = 0, wheelbase = 3 })
    for i = 1, tonumber(seconds) * 10 do
        local uc
        hc, uc = team:update(0.1, chopper, u:getPose())
        if team:unloaderAtPipe() then
            run.reachedAfter = run.reachedAfter or i / 10
        elseif hc.allowedToDrive and hc.speed > 0 then
            run.chopperMoved = true
        end
        if run.reachedAfter then
            break
        end
        u:step(0.1, uc)
        run.maxSpeed = math.max(run.maxSpeed, math.abs(u.speed))
        run.minLateral = math.min(run.minLateral, math.abs(u.x))
    end
    world.closeIn = run
end)
Steps:define("^within ([%d%.]+) s it is within reach of the pipe$", function(world, s)
    local run = world.closeIn
    lu.assertNotNil(run.reachedAfter, "never within reach of the pipe")
    lu.assertTrue(run.reachedAfter <= tonumber(s), string.format("after %.1f s", run.reachedAfter))
end)
Steps:define("^until then the chopper does not move$", function(world)
    lu.assertTrue(world.closeIn.stopped, "the chopper had not stopped")
    lu.assertFalse(world.closeIn.chopperMoved)
end)
Steps:define("^the unloader drives at most ([%d%.]+) km/h$", function(world, kmh)
    local v = world.closeIn.maxSpeed * 3.6
    lu.assertTrue(v <= tonumber(kmh) + EPS, string.format("%.1f km/h", v))
end)
Steps:define("^it never comes closer to the chopper than the pipe reaches$", function(world)
    local minimum = HarvestTeam.DEFAULTS.pipeBesideLateral[1]
    lu.assertTrue(world.closeIn.minLateral >= minimum, string.format("%.1f m to the side", world.closeIn.minLateral))
end)
