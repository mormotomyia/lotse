--[[
FS25_Lotse - ChopperEscort
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Decides where an unloader should drive next to a forage harvester (chopper), and how fast.
Pure function, no engine calls: tests/test_chopper_escort.lua describes the behaviour.

Rules, as a driver would do it:
  * beside    drive next to the pipe, matching the harvester's speed
  * yield     the harvester steers toward the unloader, even slightly: move further out at once,
              the more it steers the further out
  * fallBack  it steers so hard that moving out is not enough: drop back behind it
  * headland  the headland is close: give more room and drop back a bit
  * turn      the harvester turns at the headland: wait behind it, diagonally on the own side,
              straight behind if it turns toward the unloader
  * behind    no free side yet (opening cut): drive behind it
  * rejoin    after a turn the unloader is behind the harvester: first move out sideways, then forward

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
    openingBehind = 10.0,       -- m, behind during the opening cut
    rejoinLateralShare = 0.8,   -- share of the side distance reached before moving forward
    catchUpGain = 0.5,          -- 1/s, speed change per m of longitudinal error
    maxSpeedDelta = 3.0,        -- m/s, at most this much faster than the harvester
}

local SIDE_SIGN = { left = 1, right = -1 }

--- predicted sideways movement of the harvester after `t` seconds, positive = to its left
local function lateralDrift(speed, turnRate, t)
    if speed <= 0 or math.abs(turnRate) < 1e-9 then
        return 0
    end
    return speed / turnRate * (1 - math.cos(turnRate * t))
end

---@param harvester table x, z, dirX, dirZ, speed, turnRate, pipeSide, distanceToHeadland, isTurning (+ optional parameter overrides)
---@param unloader table x, z
---@param params table|nil parameter overrides
---@return table mode, targetX, targetZ, sideOffset, longitudinal, speed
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
    local speed = harvester.speed or 0
    local turnRate = harvester.turnRate or 0
    local sideSign = SIDE_SIGN[harvester.pipeSide] or 0

    -- unloader in the harvester's frame
    local dx, dz = unloader.x - harvester.x, unloader.z - harvester.z
    local unloaderLong = dx * fx + dz * fz
    local unloaderSide = (dx * lx + dz * lz) * sideSign

    local turningTowardUnloader = sideSign ~= 0 and turnRate * sideSign > p("turnDeadband")
    local mode, side, long

    if sideSign == 0 then
        mode, side, long = "behind", 0, -p("openingBehind")
    elseif harvester.isTurning then
        mode, long = "turn", -p("followDistance")
        side = turningTowardUnloader and 0 or p("diagonalLateral")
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
        -- behind the target and not yet out to the side: move out first, do not drive into its back
        if mode ~= "fallBack" and unloaderLong < long and unloaderSide < p("rejoinLateralShare") * side then
            mode, long = "rejoin", unloaderLong
        end
    end

    local longError = long - unloaderLong     -- positive: unloader is behind its target
    local targetSpeed = speed + p("catchUpGain") * longError
    targetSpeed = math.max(0, math.min(speed + p("maxSpeedDelta"), targetSpeed))

    local left = side * sideSign
    return {
        mode = mode,
        targetX = harvester.x + fx * long + lx * left,
        targetZ = harvester.z + fz * long + lz * left,
        sideOffset = side,
        longitudinal = long,
        speed = targetSpeed,
    }
end
