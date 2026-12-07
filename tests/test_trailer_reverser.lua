--[[
TrailerReverser: backing up a tractor with a one-axle trailer along a path for the trailer (decided by the user,
2026-12-07: "du musst sinnvoll zurücksetzen können" - reversing is not avoided, it is done properly). The trailer's
axle follows the path; the tractor steers the trailer by the articulation angle, as a driver does.
Closed loop with the simulator's tractor (SimVehicle) and trailer (SimTrailer): only their movement is simulated.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/TrailerReverser.lua")
dofile(ROOT .. "/tests/sim/Vehicle.lua")
dofile(ROOT .. "/tests/sim/Trailer.lua")

local DT = 0.05

--- tractor facing `yaw` at (x, z) with a trailer at articulation `art` (rad); hitch 1.5 m, drawbar 6 m
local function rig(x, z, yaw, art)
    local v = SimVehicle.new({ x = x, z = z, yaw = yaw, wheelbase = 3, maxSteeringAngle = math.atan(3 / 6),
                               maxSpeed = 10, acceleration = 1.5, deceleration = 3 })
    local t = SimTrailer.new({ tractor = v, hitchOffset = 1.5, drawbarLength = 6, maxArticulation = math.rad(60),
                               yaw = yaw - (art or 0) })
    return v, t
end

local function poseOf(v)
    return { x = v.x, z = v.z, dirX = math.sin(v.yaw), dirZ = math.cos(v.yaw), speed = v.speed }
end

--- reverses until the reverser is finished (at most `seconds`); the worst articulation and distance of the trailer's
--- axle from the path's polyline on the way
local function run(v, t, path, seconds)
    local r = TrailerReverser.new(path, { hitchOffset = 1.5, drawbarLength = 6, minTurningRadius = 6 })
    local worstArt, worstOff = 0, 0
    local function off(x, z)
        local best = math.huge
        for i = 1, #path - 1 do
            local a, b = path[i], path[i + 1]
            local dx, dz = b.x - a.x, b.z - a.z
            local l2 = dx * dx + dz * dz
            local u = l2 > 0 and math.max(0, math.min(1, ((x - a.x) * dx + (z - a.z) * dz) / l2)) or 0
            best = math.min(best, math.sqrt((a.x + u * dx - x) ^ 2 + (a.z + u * dz - z) ^ 2))
        end
        return best
    end
    for _ = 1, seconds / DT do
        if r:isFinished() then
            break
        end
        local cmd = r:update(poseOf(v), t:getPose())
        v:step(DT, cmd)
        t:step(DT)
        worstArt = math.max(worstArt, math.abs(t:articulation()))
        worstOff = math.max(worstOff, off(t.x, t.z))
    end
    return r, math.deg(worstArt), worstOff
end

TestTrailerReverser = {}

function TestTrailerReverser:testStraightBackTheTrailerStaysOnTheLine()
    local v, t = rig(0, 0, 0)
    local path = {}
    for s = 0, 25 do table.insert(path, { x = t.x, z = t.z - s }) end
    local r, art, off = run(v, t, path, 60)
    lu.assertTrue(r:isFinished(), "it gets to the end")
    lu.assertTrue(art < 5, string.format("articulation %.1f deg", art))
    lu.assertTrue(off < 0.3, string.format("%.2f m off the line", off))
    lu.assertAlmostEquals(t.z, path[#path].z, 1.0)
end

function TestTrailerReverser:testCrookedAtTheStartItStraightensTheTrailerOut()
    -- 20 degrees between tractor and trailer, as after a turn: it straightens out backing up straight
    local v, t = rig(0, 0, 0, math.rad(20))
    local fx, fz = math.sin(t.yaw), math.cos(t.yaw)
    local path = {}
    for s = 0, 30 do table.insert(path, { x = t.x - fx * s, z = t.z - fz * s }) end
    local r, art, off = run(v, t, path, 60)
    lu.assertTrue(r:isFinished())
    lu.assertTrue(art < 35, string.format("articulation %.1f deg on the way", art))
    lu.assertTrue(math.deg(math.abs(t:articulation())) < 5, "straight at the end")
    lu.assertTrue(off < 1.5, string.format("%.2f m off the line", off))
end

function TestTrailerReverser:testRoundABendTheTrailerFollowsItWithoutJackknifing()
    -- the trailer backs round a quarter circle of 15 m radius to the left (seen in its direction of travel)
    local v, t = rig(0, 0, 0)
    local R, path = 15, {}
    for i = 0, 45 do
        local a = math.rad(i * 2)
        -- start at the trailer axle going -z, the centre to its (travel) left: +x... seen from above going -z the
        -- left of the travel direction is +x
        table.insert(path, { x = t.x + R - R * math.cos(a), z = t.z - R * math.sin(a) })
    end
    for _ = 1, 10 do table.insert(path, { x = path[#path].x + 1, z = path[#path].z }) end
    local r, art, off = run(v, t, path, 90)
    lu.assertTrue(r:isFinished(), "it gets round")
    lu.assertTrue(art < 45, string.format("articulation %.1f deg", art))
    lu.assertTrue(off < 1.5, string.format("%.2f m off the bend", off))
end

function TestTrailerReverser:testItBacksUpSlowly()
    local v, t = rig(0, 0, 0)
    local path = {}
    for s = 0, 25 do table.insert(path, { x = t.x, z = t.z - s }) end
    local r = TrailerReverser.new(path, { hitchOffset = 1.5, drawbarLength = 6 })
    local cmd = r:update(poseOf(v), t:getPose())
    lu.assertFalse(cmd.moveForwards)
    lu.assertTrue(cmd.speed <= 10 / 3.6 + 1e-9, "at most 10 km/h (decided by the user)")
end

function TestTrailerReverser:testAboutToJackknifeItStopsAndSaysSo()
    local v, t = rig(0, 0, 0, math.rad(70))
    local path = {}
    for s = 0, 25 do table.insert(path, { x = t.x, z = t.z - s }) end
    local r = TrailerReverser.new(path, { hitchOffset = 1.5, drawbarLength = 6 })
    local cmd = r:update(poseOf(v), t:getPose())
    lu.assertEquals(cmd.allowedToDrive, false)
    lu.assertTrue(r:isFailed(), "it cannot back up like this: it must pull forward first")
end

function TestTrailerReverser:testAnyStraightBackingCommandIsSteeredByTheTrailer()
    -- whatever backs up straight (the escort closing in, backing out of a cut, a straight escape): the tractor
    -- steers so the trailer goes straight back, it does not back up like a tractor alone (measured v71: jackknifed)
    local v, t = rig(0, 0, 0, math.rad(15))
    local worst = 0
    for _ = 1, 15 / DT do
        local raw = { localX = 0, localZ = -5, speed = 1.5, moveForwards = false, allowedToDrive = true }
        local cmd = TrailerReverser.steerStraight(raw, poseOf(v), t:getPose(), { hitchOffset = 1.5, drawbarLength = 6 })
        v:step(DT, cmd)
        t:step(DT)
        worst = math.max(worst, math.abs(t:articulation()))
    end
    lu.assertTrue(math.deg(worst) < 25, string.format("articulation %.1f deg", math.deg(worst)))
    lu.assertTrue(math.deg(math.abs(t:articulation())) < 3, "straightened out")
    -- forwards it changes nothing
    local fwd = { localX = 1, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true }
    lu.assertIs(TrailerReverser.steerStraight(fwd, poseOf(v), t:getPose()), fwd)
end

function TestTrailerReverser:testAsALegOfAWayItBacksTheTrailerAlongItsPath()
    -- a leg of a planned way (UnloaderDriver drives legs): the pose it gets carries the trailer's pose
    local v, t = rig(0, 0, 0)
    local path = {}
    for s = 0, 20 do table.insert(path, { x = t.x, z = t.z - s }) end
    local leg = TrailerReverser.leg(path, { hitchOffset = 1.5, drawbarLength = 6 })
    lu.assertEquals(leg.kind, "field")
    lu.assertIs(leg.trailerPath, path)
    lu.assertNil(leg.path, "the traffic does not take it for the tractor's path")
    for _ = 1, 40 / DT do
        if leg:isFinished() then break end
        local p = poseOf(v)
        p.trailer = t:getPose()
        local cmd = leg:update(p, {})
        lu.assertTrue(cmd.trailerSteered)
        v:step(DT, cmd)
        t:step(DT)
    end
    lu.assertTrue(leg:isFinished())
    lu.assertAlmostEquals(t.z, path[#path].z, 1.0)
end
