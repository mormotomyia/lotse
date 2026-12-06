--[[
FS25_Lotse - CornerSim (test helper)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One chopper and its unloader on the outermost headland of a rectangular field (120 m x 80 m), closed loop,
around the first sharp corner (the chopper's 3-point turn) until the chopper is 30 m along the next side.
Every decision is made by HarvestTeam (mod code); here only physics (SimVehicle) and the field: what is cut
(1 m cells within +-workingWidth/2 beside the chopper while it is working, as in FieldSim) and where the
unloader may drive (harvested ground, and up to OFF_FIELD m outside the field).
]]

for _, f in ipairs({ "course/CourseGeometry", "course/HeadlandPlan", "course/CourseCoverage", "course/ConflictChecker",
                     "course/FieldCourse", "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/PathFollower",
                     "drive/HarvesterDriver", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")

CornerSim = {}

CornerSim.WIDTH, CornerSim.HEIGHT = 120, 80
CornerSim.WORKING_WIDTH = 7.5
CornerSim.OFF_FIELD = 10        -- m outside the field the unloader may still drive (any point of it)

local function cellKey(ix, iz)
    return ix * 100000 + iz
end

--- distance outside the field, 0 inside
function CornerSim.outside(x, z)
    return math.max(0 - x, x - CornerSim.WIDTH, 0 - z, z - CornerSim.HEIGHT, 0)
end

---@return table record:
---   turn                 the chopper's corner turn (nextTurn when the unloader started to pull out), nil if none
---   modeBefore           escort mode while the corner was still 35..45 m ahead (nil if never seen)
---   outerOffsetAtReverse m the unloader was to the outer side of the old side's lane when the chopper reversed
---   minDistance          m, unloader to chopper from the start of its corner manoeuvre to its end
---   unloaderReversed     the unloader moved backwards during its corner manoeuvre
---   inPath               the unloader's path from its waiting pose to the chopper's pipe
---   harvestedWithoutUnloader  m the chopper harvested after its turn while the unloader was still on its way
---   modeAfter, distanceAfter  escort mode and unloader-chopper distance when the chopper is 30 m along the next side
---   maxOutside           m, the unloader outside the field
--- opts.unloaderLeaves: the unloader leaves (full) as soon as the chopper starts its turn at the corner; the next one
--- is called and comes along the chopper's track, still 48 m behind the start of the turn (the dispatcher says: wait,
--- as measured in LogisticsSim). Then also
---   turnFinished         s after the unloader left the chopper had finished its turn (nil: never)
---   harvestedAfterTurn   m the chopper harvested after its turn without an unloader
---   trailAfterTurn       m of the chopper's track (HarvestTeam:trail) right after its turn
function CornerSim.run(opts)
    opts = opts or {}
    local cut = {}
    local function isHarvested(x, z)
        return CornerSim.outside(x, z) == 0 and cut[cellKey(math.floor(x), math.floor(z))] ~= nil
    end
    local function isDrivable(x, z)
        local out = CornerSim.outside(x, z)
        return (out > 0 and out <= CornerSim.OFF_FIELD) or isHarvested(x, z)
    end
    local W, H = CornerSim.WIDTH, CornerSim.HEIGHT
    local courses = assert(FieldCourse.generate({
        boundary = { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = 0, z = H } },
        workingWidth = CornerSim.WORKING_WIDTH, headerWidth = CornerSim.WORKING_WIDTH, nVehicles = 1, nHeadlands = 1,
        turningRadius = 3.5 }))
    -- the chopper starts on its headland round: the way in from the field edge (section "entry") is not part of it
    local course, wps = courses[1], {}
    for _, wp in ipairs(course.waypoints) do
        if wp.section ~= "entry" or #wps > 0 then
            table.insert(wps, wp)
        end
    end
    course.waypoints = wps
    local team = HarvestTeam.new(course, {
        driver = { turningRadius = 3.5, turnRadiusMargin = 1.0, workingSpeed = 12 / 3.6, turnSpeed = 10 / 3.6,
                   maxLateralAcceleration = 2.5 },
        unloaderTurningRadius = 6, isAllowed = isHarvested, isDrivable = isDrivable })
    local a, b = course.waypoints[1], course.waypoints[2]
    local yaw = math.atan2(b.x - a.x, b.z - a.z)
    local h = SimVehicle.new({ x = a.x, z = a.z, yaw = yaw, wheelbase = 3.5, maxSteeringAngle = math.atan(1), maxSpeed = 6 })
    local u = SimVehicle.new({ x = a.x - math.sin(yaw) * 12, z = a.z - math.cos(yaw) * 12, yaw = yaw, wheelbase = 3,
                               maxSteeringAngle = math.atan(3 / 6), maxSpeed = 40 / 3.6, acceleration = 1.5,
                               deceleration = 3 })
    local rec = { minDistance = math.huge, unloaderReversed = false, harvestedWithoutUnloader = 0, maxOutside = 0 }
    local dt, half = 0.05, CornerSim.WORKING_WIDTH / 2
    local cornerSeen, cornerDone = false, false
    local left, leftTime = false, 0
    for _ = 1, 20 * 300 do
        local hp, up = h:getPose(), u:getPose()
        if left then
            local s0 = rec.turn.startPose
            up = { x = s0.x - math.sin(s0.yaw) * 48, z = s0.z - math.cos(s0.yaw) * 48, dirX = math.sin(s0.yaw),
                   dirZ = math.cos(s0.yaw), speed = 0 }
            leftTime = leftTime + dt
        end
        local hc, uc = team:update(dt, hp, up)
        local state, r = team:harvesterState(), team:escortResult()
        if state.isWorking and hp.speed > 0.5 then
            for off = -half + 0.25, half - 0.25, 0.5 do
                local cx, cz = hp.x + hp.dirZ * off, hp.z - hp.dirX * off
                if CornerSim.outside(cx, cz) == 0 then
                    cut[cellKey(math.floor(cx), math.floor(cz))] = true
                end
            end
        end
        local turn = state.nextTurn
        if not cornerSeen and turn and turn.kind == "corner" and turn.reverses and team:unloaderMode() == "escort"
                and turn.distanceToStart >= 35 and turn.distanceToStart <= 45 then
            rec.modeBefore = r.mode
        end
        local c = team:cornerManoeuvre()
        if c and not cornerSeen then
            cornerSeen, rec.turn = true, c.turn
        end
        if opts.unloaderLeaves and cornerSeen and not left and state.isTurning then
            left = true
            team:setUnloader("next")                -- the next one is called ...
            team:setUnloadLimit(0, true)            -- ... but not in its place: the dispatcher says wait
        end
        if left then
            local passed = state.nextTurn == nil or state.nextTurn.startS ~= rec.turn.startS
            if passed and not state.isTurning then
                if rec.turnFinished == nil then
                    rec.turnFinished, rec.trailAfterTurn = leftTime, team:trail():length()
                end
                if state.isWorking then
                    rec.harvestedAfterTurn = (rec.harvestedAfterTurn or 0) + math.abs(hp.speed) * dt
                end
            end
            if leftTime > 90 then
                break
            end
        end
        if cornerSeen and not cornerDone then
            rec.minDistance = math.min(rec.minDistance, math.sqrt((u.x - h.x) ^ 2 + (u.z - h.z) ^ 2))
            rec.unloaderReversed = rec.unloaderReversed or u.speed < -0.01
            if c and c.phase == "in" then
                rec.inPath = c.path
            end
            if state.isReversing and rec.outerOffsetAtReverse == nil then
                local s0, e = rec.turn.startPose, rec.turn.endPose
                -- the outer side of the old lane is where the new direction does not point
                local ox, oz = -math.sin(e.yaw), -math.cos(e.yaw)
                rec.outerOffsetAtReverse = (u.x - s0.x) * ox + (u.z - s0.z) * oz
            end
            local passed = state.nextTurn == nil or state.nextTurn.startS ~= rec.turn.startS
            if c and passed and not state.isTurning and state.isWorking then
                rec.harvestedWithoutUnloader = rec.harvestedWithoutUnloader + math.abs(hp.speed) * dt
            end
            if c == nil then
                cornerDone = true
            end
        end
        if cornerSeen then
            rec.maxOutside = math.max(rec.maxOutside, CornerSim.outside(u.x, u.z))
        end
        if cornerDone then
            local e = rec.turn.endPose
            local along = (h.x - e.x) * math.sin(e.yaw) + (h.z - e.z) * math.cos(e.yaw)
            if along >= 30 then
                rec.modeAfter = r.mode
                rec.distanceAfter = math.sqrt((u.x - h.x) ^ 2 + (u.z - h.z) ^ 2)
                break
            end
        end
        h:step(dt, hc)
        if not left then
            u:step(dt, uc)
        end
    end
    return rec
end
