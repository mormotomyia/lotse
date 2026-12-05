--[[
FS25_Lotse - ChopperEscort
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Decides where an unloader should drive next to a forage harvester (chopper), and how fast.
Pure function, no engine calls: tests/test_chopper_escort.lua describes the behaviour.

Which side:
  * only a side that is already harvested (free); none free (cutting a lane): behind the harvester
  * both free: the side that stays free while circling the field (clockwise: left), else the course side
  * the harvester driver can ask for left, right or behind; a side with standing crop becomes behind

Rules, as a driver would do it:
  * beside    drive next to the pipe, matching the harvester's speed
  * yield     the harvester steers toward the unloader, even slightly: move further out at once,
              the more it steers the further out
  * fallBack  it steers so hard that moving out is not enough: drop back behind it
  * headland  the headland is close: give more room and drop back a bit
  * turn      the harvester turns at the headland: wait behind it, diagonally on the own side,
              straight behind if it turns toward the unloader
  * behind    in the lane the harvester cuts, with a speed dependent gap, the trailer within pipe reach;
              the harvester then drives at most behindHarvesterMaxSpeed; if it reverses, the unloader backs off
  * rejoin    after a turn the unloader is behind the harvester: first move out sideways, then forward

Track: if the harvester brings the track it drove (harvester.trail, a HarvesterTrail), then in turn, behind
and fallBack the target lies on that track, the distance is measured along it and the unloader steers along
it (aimX/aimZ). So it follows the harvester through a 180 degree turn instead of cutting across it.

Lag: how far the unloader is behind its place at the pipe (the harvester waits for it, HarvestTeam).

Speed: match the harvester, catch up at up to maxFieldSpeed, but only as fast as it can still brake to the
harvester's speed at the target (approachDeceleration). Never reverses unless the harvester does.
Never runs away from the harvester: while driving away from it (more than awayMinDistance away, or anywhere
away beyond maxDistance) at most awaySpeed or the harvester's speed, e.g. while turning round toward it.

Conventions (GIANTS): a vehicle facing +z has its left side at +x.
  harvester.turnRate: rad/s, positive = turning left.
]]

ChopperEscort = {}

ChopperEscort.DEFAULTS = {
    pipeLateral = 7.0,          -- m, harvester centre to unloader centre when unloading
    alongOffset = -2.0,         -- m, unloader centre relative to harvester centre (negative = behind)
    lookahead = 3.0,            -- s, how far ahead the harvester's path is predicted
    turnDeadband = 0.005,       -- rad/s, steering below this is treated as noise
    minSpeed = 0.1,             -- m/s, a slower harvester cannot sweep sideways
    minYield = 1.5,             -- m, extra room as soon as it steers toward the unloader
    yieldGain = 1.0,            -- m extra per m predicted sideways drift
    maxYield = 5.0,             -- m, more than this: fall back behind instead
    headlandDistance = 25.0,    -- m, start giving room this far before the headland
    headlandExtraLateral = 2.5, -- m
    headlandDropBack = 4.0,     -- m
    followDistance = 12.0,      -- m, centre to centre when waiting behind
    diagonalLateral = 4.0,      -- m, sideways when waiting diagonally behind
    rejoinLateralShare = 0.8,   -- share of the side distance reached before moving forward
    rejoinSpeed = 2.0,          -- m/s, moving out at least this fast toward a waiting harvester, while clear of its rear
    -- behind the harvester (estimates, to be checked in the game)
    behindMinGap = 3.0,         -- m, harvester rear to unloader front, standing
    behindGapTime = 0.8,        -- s, additional gap per m/s of harvester speed
    pipeReach = 10.0,           -- m, harvester rear to the front of the loading area the pipe still reaches
    unloaderLoadOffset = 5.0,   -- m, unloader front to the front of its loading area
    harvesterRearOffset = 4.5,  -- m, harvester centre to its rear
    unloaderFrontOffset = 2.5,  -- m, unloader centre to its front
    behindHarvesterMaxSpeed = 10 / 3.6, -- m/s, harvester speed limit with the unloader behind
    behindLateral = 0.0,        -- m, wanted offset behind (positive = left), kept inside the cut lane
    workingWidth = 7.5,         -- m, width of the lane the harvester cuts
    unloaderWidth = 3.0,        -- m
    -- speed
    catchUpGain = 0.5,          -- 1/s, speed change per m of longitudinal error
    approachDeceleration = 2.0, -- m/s^2, catching up only as fast as it can brake to the harvester's speed
    maxFieldSpeed = 40 / 3.6,   -- m/s, top speed on the field
    -- not running away from the harvester (needs unloader.dirX/dirZ)
    awaySpeed = 10 / 3.6,       -- m/s, at most this (or the harvester's speed) while driving away from it
    awayCos = -0.3,             -- driving away: cos(driving direction, direction to the harvester) below this
    awayMinDistance = 10.0,     -- m, closer than this the direction does not matter (beside, behind)
    maxDistance = 50.0,         -- m, further than this any direction away from the harvester counts
    -- steering
    aimLead = 6.0,              -- m, the unloader steers to a point this far ahead of its target
    trailLookahead = 6.0,       -- m, on the harvester's track: steer to a track point this far ahead of the unloader
}

--- modes in which the unloader drives in the harvester's track, if the harvester brings one (harvester.trail)
local TRAIL_MODES = { turn = true, behind = true, fallBack = true }

local SIDE_SIGN = { left = 1, right = -1 }

--- predicted sideways movement of the harvester after `t` seconds, positive = to its left
local function lateralDrift(speed, turnRate, t)
    if speed <= 0 or math.abs(turnRate) < 1e-9 then
        return 0
    end
    return speed / turnRate * (1 - math.cos(turnRate * t))
end

--- "left", "right" or nil (behind)
local function chooseSide(h)
    local free = { left = h.freeLeft, right = h.freeRight }
    for side in pairs(SIDE_SIGN) do
        if free[side] == nil then
            free[side] = h.pipeSide == side
        end
    end
    local wanted = h.unloaderSide or "auto"
    if wanted == "behind" then
        return nil
    elseif wanted == "left" or wanted == "right" then
        return free[wanted] and wanted or nil
    end
    if free.left and free.right then
        if h.circling == "clockwise" then
            return "left"
        elseif h.circling == "counterclockwise" then
            return "right"
        end
        return SIDE_SIGN[h.pipeSide] and h.pipeSide or "left"
    end
    return (free.left and "left") or (free.right and "right") or nil
end

--- signed correction of the unloader's speed for a longitudinal error (positive: it is behind its target)
local function closingSpeed(err, p)
    local magnitude = math.min(p("catchUpGain") * math.abs(err), math.sqrt(2 * p("approachDeceleration") * math.abs(err)))
    return err >= 0 and magnitude or -magnitude
end

--- does the unloader drive away from the harvester? (it never runs away from it: no catch-up speed then)
local function drivingAway(harvester, unloader, moveForwards, p)
    local dx, dz = harvester.x - unloader.x, harvester.z - unloader.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d < p("awayMinDistance") then
        return false
    end
    local sign = moveForwards and 1 or -1
    local cos = (unloader.dirX * dx + unloader.dirZ * dz) * sign / d
    return cos < p("awayCos") or (d > p("maxDistance") and cos < 0)
end

---@param harvester table x, z, dirX, dirZ, speed, turnRate, distanceToHeadland, isTurning, reversing,
---       freeLeft, freeRight, pipeSide, circling, unloaderSide, workingWidth (+ optional parameter overrides)
---@param unloader table x, z, optional width, optional dirX/dirZ (its heading: then it never runs away from the harvester)
---@param params table|nil parameter overrides
---@return table mode, side, targetX, targetZ, targetDirX, targetDirZ (the target is a pose), aimX, aimZ, onTrail, sideOffset, longitudinal, speed, moveForwards,
---         lag (m it is behind its place at the pipe, 0 if not behind, while the harvester turns or it falls back on purpose),
---         gap, maxLateralOffset, harvesterMaxSpeed (the last three only behind)
function ChopperEscort.compute(harvester, unloader, params)
    local function p(name)
        if harvester[name] ~= nil then
            return harvester[name]
        end
        if params ~= nil and params[name] ~= nil then
            return params[name]
        end
        return ChopperEscort.DEFAULTS[name]
    end

    local fx, fz = harvester.dirX, harvester.dirZ
    local lx, lz = fz, -fx                      -- left of the harvester
    local speed = math.abs(harvester.speed or 0)
    local turnRate = harvester.turnRate or 0
    local sideName = chooseSide(harvester)
    local sideSign = SIDE_SIGN[sideName] or 0

    -- unloader in the harvester's frame
    local dx, dz = unloader.x - harvester.x, unloader.z - harvester.z
    local unloaderLong = dx * fx + dz * fz
    local unloaderSide = (dx * lx + dz * lz) * sideSign

    local turningTowardUnloader = sideSign ~= 0 and turnRate * sideSign > p("turnDeadband")
    local result = {}
    local mode, side, long, place

    if harvester.isTurning then
        mode, long = "turn", -p("followDistance")
        side = (turningTowardUnloader or sideSign == 0) and 0 or p("diagonalLateral")
    elseif sideSign == 0 then
        mode, sideName, sideSign = "behind", "behind", 1         -- side offset counts to the left
        local gap = math.min(p("behindMinGap") + p("behindGapTime") * speed, p("pipeReach") - p("unloaderLoadOffset"))
        long = -(p("harvesterRearOffset") + gap + p("unloaderFrontOffset"))
        local laneMax = math.max(0, (p("workingWidth") - (unloader.width or p("unloaderWidth"))) / 2)
        side = math.max(-laneMax, math.min(laneMax, p("behindLateral")))
        result.gap, result.maxLateralOffset = gap, laneMax
        result.harvesterMaxSpeed = p("behindHarvesterMaxSpeed")
    else
        side, long = p("pipeLateral"), p("alongOffset")
        mode = "beside"
        local nearHeadland = harvester.distanceToHeadland ~= nil and harvester.distanceToHeadland <= p("headlandDistance")
        if nearHeadland then
            mode = "headland"
            side = side + p("headlandExtraLateral")
            long = long - p("headlandDropBack")
        end
        if turningTowardUnloader and speed > p("minSpeed") then
            local drift = math.max(0, lateralDrift(speed, turnRate, p("lookahead")) * sideSign)
            local extra = p("minYield") + p("yieldGain") * drift
            if extra > p("maxYield") then
                mode, side, long = "fallBack", 0, -p("followDistance")
            else
                mode = "yield"
                side = side + extra
            end
        end
        place = long
        -- behind the target and not yet out to the side: move out first, do not drive into its back
        if mode ~= "fallBack" and unloaderLong < long and unloaderSide < p("rejoinLateralShare") * side then
            mode, long = "rejoin", unloaderLong
        end
    end

    -- in the track the harvester drove: target and distance measured along it, steer along it
    local trail = harvester.trail
    local onTrail = trail ~= nil and TRAIL_MODES[mode] and trail:length() > 0
    local longError = long - unloaderLong
    if onTrail then
        if mode == "turn" then
            side = 0
        end
        local back = -long
        local tx, tz, tdx, tdz = trail:pointBack(back)
        local left = side * sideSign
        result.targetX, result.targetZ = tx + tdz * left, tz - tdx * left
        result.targetDirX, result.targetDirZ = tdx, tdz
        longError = trail:distanceBack(unloader.x, unloader.z) - back
        result.aimX, result.aimZ = trail:pursuitPoint(unloader.x, unloader.z, p("trailLookahead"), p("harvesterRearOffset"))
    end

    -- signed speeds along the harvester's heading
    local harvesterVelocity = harvester.reversing and -speed or speed
    local velocity = harvesterVelocity + closingSpeed(longError, p)
    if harvester.reversing then
        velocity = math.min(0, velocity)        -- back off with it, do not drive toward it
    else
        velocity = math.max(0, velocity)        -- never reverse on its own
    end
    if mode == "rejoin" and not harvester.reversing and place - unloaderLong > 0 then
        -- a waiting harvester does not pull it along: drive on while moving out, but not into its rear
        local clearOfRear = unloaderLong + p("unloaderFrontOffset") <= -(p("harvesterRearOffset") + p("behindMinGap"))
        local clearBeside = unloaderSide >= (p("workingWidth") + (unloader.width or p("unloaderWidth"))) / 2
        if clearOfRear or clearBeside then
            velocity = math.max(velocity, p("rejoinSpeed"))
        end
    end
    velocity = math.max(-p("maxFieldSpeed"), math.min(p("maxFieldSpeed"), velocity))

    if not onTrail then
        local left = side * sideSign
        result.targetX = harvester.x + fx * long + lx * left
        result.targetZ = harvester.z + fz * long + lz * left
        result.targetDirX, result.targetDirZ = fx, fz
        local lead = harvester.reversing and -p("aimLead") or p("aimLead")
        result.aimX, result.aimZ = result.targetX + fx * lead, result.targetZ + fz * lead
    end
    -- how far it lags behind its place at the pipe (while rejoining its target is level with it, its place is not)
    -- along the track only as far as it is straight back: an old pass of the track nearby is not its way to the place
    local lagError = mode == "rejoin" and (place - unloaderLong) or math.min(longError, long - unloaderLong)
    result.lag = (mode == "turn" or mode == "fallBack") and 0 or math.max(0, lagError)
    result.mode = mode
    result.side = sideName
    result.onTrail = onTrail or false
    result.sideOffset = side
    result.longitudinal = long
    result.speed = math.abs(velocity)
    result.moveForwards = velocity >= 0
    if unloader.dirX ~= nil and drivingAway(harvester, unloader, result.moveForwards, p) then
        result.speed = math.min(result.speed, math.max(p("awaySpeed"), speed))
    end
    return result
end
