--[[
drive-lab - team.Behind (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The unloader behind its chopper at the first cut between two beds, where no side is free (features/opening_cut.feature):
what team.Beside is for the one beside it. Behind.new(chopper, rig, alongChopper, alongRig); each frame
:update(fill) -> the most the chopper and the unloader may drive now (m/s), how far the unloader is behind its place,
reached. alongChopper(), alongRig(): how far each is along the row, the unloader measured on its way (it may still be
in the bend into the lane).
The pipe loads a wagon behind the chopper only as long as its box touches an area that ends 18.3 m behind the pipe
(notes/pipe-reach.md): about 5 m between the two. So the unloader keeps `gap` m, closer than rule A (the mod drives
both), and the chopper harvests only as fast as the wagon stays in reach if the unloader brakes now.
]]
local Beside = require("team.Beside")

local Behind = {}
Behind.__index = Behind
Behind.DEFAULTS = {
    gap = 3.5, least = 2.5,     -- m between the chopper's rear and the unloader's front; under `least` it stands
    margin = 0.4,               -- m of the pipe's area kept in hand
    gain = 0.6,                 -- 1/s
    catchUpSpeed = 15 / 3.6,    -- m/s: past the full one in the lane, up to the pipe
    braking = 1.0,
}

--- does the pipe load the wagon behind, with something in hand
function Behind.reaches(chopper, rig, fill)
    local P = chopper.pipe
    local fx, fz = math.sin(chopper.yaw), math.cos(chopper.yaw)
    local px, pz = chopper.x - fx * P.behind, chopper.z - fz * P.behind
    local x, z = rig:loadPoint(fill)
    local dx, dz = x - px, z - pz
    local d = math.sqrt(dx * dx + dz * dz)
    return -(dx * fx + dz * fz) >= d * math.cos(P.maxAngle - Beside.DEFAULTS.angleMargin)
            and rig:boxIn(P.trigger, px, pz, fx, fz, Behind.DEFAULTS.margin)
end

--- how far the unloader's tractor is behind the chopper (both along the row) in its place
function Behind.distance(chopper, rig) return chopper.bodyRear + Behind.DEFAULTS.gap + rig.tractorFront end

function Behind.new(chopper, rig, alongChopper, alongRig)
    local self = setmetatable({}, Behind)
    self.chopper, self.rig, self.alongChopper, self.alongRig = chopper, rig, alongChopper, alongRig
    self.D = Beside.DEFAULTS                    -- (full, slow: as beside)
    self.distance = Behind.distance(chopper, rig)
    -- how much further behind the box still touches the area, straight behind
    local T = chopper.pipe.trigger
    self.slack = T.last - Behind.DEFAULTS.margin - (self.distance + rig.hitchOffset + rig.trailerSpec.load.box.first)
    return self
end

function Behind:update(fill)
    local B, D, chopper, rig = Behind.DEFAULTS, self.D, self.chopper, self.rig
    -- (self.extra: m further back than its place it keeps now, as far as the pipe reaches)
    local extra = self.extra or 0
    local behind = self.alongChopper() - self.distance - extra - self.alongRig()
    local vc, vr = math.max(0, chopper.speed), math.abs(rig.speed)
    local closing = behind > 0 and math.min(B.gain * behind, math.sqrt(2 * B.braking * behind)) or B.gain * behind
    local rigSpeed = math.max(0, math.min(B.catchUpSpeed, vc + closing))
    if behind < B.least - B.gap then rigSpeed = 0 end
    local reached = Behind.reaches(chopper, rig, fill)
    local chopperSpeed = 0
    if reached then
        local room = self.slack - behind - extra + vr * vr / (2 * rig.deceleration)
        chopperSpeed = Beside.stopWithin(room, chopper.deceleration, D.reactionTime)
        if fill >= D.fullFill then
            chopperSpeed = 0
        elseif fill > D.slowFill then
            local u = (D.fullFill - fill) / (D.fullFill - D.slowFill)
            chopperSpeed = math.min(chopperSpeed, D.fullSpeed + (chopper.maxSpeed - D.fullSpeed) * u * u)
        end
    end
    self.behind, self.reached = behind, reached
    return chopperSpeed, rigSpeed, behind, reached
end

return Behind
