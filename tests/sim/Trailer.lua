--[[
FS25_Lotse - SimTrailer (test simulator)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One-axle trailer pulled by a SimVehicle (tests/sim/Vehicle.lua), same conventions: yaw = atan2(dirX, dirZ),
facing +z the left side is +x, yaw grows when turning left. The trailer's reference point is the centre
of its axle.

Geometry: the hitch is hitchOffset m behind the tractor's rear axle, the trailer axle drawbarLength m
behind the hitch along the trailer heading. Kinematics of this off-axle hitch (articulation
theta = tractor yaw - trailer yaw, tractor speed v, yaw rate w):
  trailer yaw rate = (v sin(theta) - hitchOffset w cos(theta)) / drawbarLength
Forwards the articulation settles, in reverse it diverges (the model does not stabilise it).

Usage:
  local trailer = SimTrailer.new({ tractor = vehicle, hitchOffset = 1.5, drawbarLength = 6,
                                   maxArticulation = math.rad(60), yaw = <trailer yaw, default tractor yaw> })
  each tick: vehicle:step(dt, cmd); trailer:step(dt)

step() reads the tractor's pose and moves the trailer from the tractor pose of the previous step (or the
attach/reset pose) to the current one; dt itself is not needed. The tractor's motion in between is taken
as a circular arc tangent to its heading (exactly what SimVehicle does), cut into substeps of at most
SUBSTEP m of hitch travel. Each substep moves the hitch and puts the trailer axle on the line from its old
position to the new hitch at drawbarLength (tractrix step: no side slip of the trailer axle, drawbar length
exact). This works the same forwards and in reverse.
]]

SimTrailer = {}
SimTrailer.__index = SimTrailer

SimTrailer.DEFAULTS = {
    hitchOffset = 1.5,                     -- m behind the tractor's rear axle
    drawbarLength = 6.0,                   -- m from the hitch to the trailer axle
    maxArticulation = math.rad(60),        -- rad, beyond this the trailer counts as jackknifed
}

SimTrailer.SUBSTEP = 0.01                  -- m of hitch travel per integration substep
SimTrailer.MAX_SUBSTEPS = 100000

local function normaliseAngle(a)
    a = a % (2 * math.pi)                  -- [0, 2pi)
    if a > math.pi then
        a = a - 2 * math.pi
    end
    return a                               -- (-pi, pi]
end

--- params.tractor (required), hitchOffset, drawbarLength, maxArticulation, yaw (trailer yaw at attach time)
function SimTrailer.new(params)
    local self = setmetatable({}, SimTrailer)
    for k, v in pairs(SimTrailer.DEFAULTS) do
        self[k] = v
    end
    for k, v in pairs(params or {}) do
        if k ~= "yaw" then
            self[k] = v
        end
    end
    assert(self.tractor, "SimTrailer.new needs params.tractor")
    self:reset(params and params.yaw)
    return self
end

--- re-attach behind the tractor's current pose with the given trailer yaw (default: in line with the
--- tractor) and clear the jackknife latch
function SimTrailer:reset(yaw)
    self.yaw = yaw or self.tractor.yaw
    local hx, hz = self:getHitch()
    self.x = hx - math.sin(self.yaw) * self.drawbarLength
    self.z = hz - math.cos(self.yaw) * self.drawbarLength
    self:rememberTractorPose()
    self.jackknifed = false
    self.maxArticulationSeen = 0
    self:updateJackknife()
end

function SimTrailer:rememberTractorPose()
    self.lastTractorX, self.lastTractorZ, self.lastTractorYaw = self.tractor.x, self.tractor.z, self.tractor.yaw
end

--- hitch point for a tractor pose (default: the tractor's current pose)
function SimTrailer:getHitch(tx, tz, tyaw)
    tx, tz, tyaw = tx or self.tractor.x, tz or self.tractor.z, tyaw or self.tractor.yaw
    return tx - math.sin(tyaw) * self.hitchOffset, tz - math.cos(tyaw) * self.hitchOffset
end

--- trailer axle follows the hitch to (hx, hz): no side slip, drawbar length kept
function SimTrailer:followHitch(hx, hz)
    local dx, dz = hx - self.x, hz - self.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d < 1e-12 then
        return
    end
    local ux, uz = dx / d, dz / d
    self.x = hx - ux * self.drawbarLength
    self.z = hz - uz * self.drawbarLength
    self.yaw = math.atan2(ux, uz)
end

--- dt is not used: the trailer follows the tractor from its pose at the previous step to the current one
function SimTrailer:step(dt)
    local x0, z0, yaw0 = self.lastTractorX, self.lastTractorZ, self.lastTractorYaw
    local x1, z1, yaw1 = self.tractor.x, self.tractor.z, self.tractor.yaw
    local dYaw = normaliseAngle(yaw1 - yaw0)
    local dx, dz = x1 - x0, z1 - z0
    -- arc tangent to the start heading: displacement = radius * (cos yaw0 - cos yaw, sin yaw - sin yaw0)
    local radius = 0
    if math.abs(dYaw) > 1e-9 then
        local vx, vz = math.cos(yaw0) - math.cos(yaw0 + dYaw), math.sin(yaw0 + dYaw) - math.sin(yaw0)
        radius = (dx * vx + dz * vz) / (vx * vx + vz * vz)
        -- whatever the arc does not explain (not a pure arc) is spread linearly over the step
        dx, dz = dx - radius * vx, dz - radius * vz
    end
    local travel = math.sqrt((x1 - x0) ^ 2 + (z1 - z0) ^ 2) + math.abs(dYaw) * (math.abs(radius) + self.hitchOffset)
    local n = math.min(SimTrailer.MAX_SUBSTEPS, math.max(1, math.ceil(travel / SimTrailer.SUBSTEP)))
    for i = 1, n do
        local t = i / n
        local yaw = yaw0 + t * dYaw
        local px, pz = x0 + t * dx, z0 + t * dz
        if radius ~= 0 then
            px = px + radius * (math.cos(yaw0) - math.cos(yaw))
            pz = pz + radius * (math.sin(yaw) - math.sin(yaw0))
        end
        self:followHitch(self:getHitch(px, pz, yaw))
    end
    self:rememberTractorPose()
    self:updateJackknife()
end

function SimTrailer:updateJackknife()
    local a = math.abs(self:articulation())
    self.maxArticulationSeen = math.max(self.maxArticulationSeen, a)
    if a > self.maxArticulation then
        self.jackknifed = true
    end
end

--- tractor yaw minus trailer yaw, in (-pi, pi]; positive when the tractor is turned left of the trailer
function SimTrailer:articulation()
    return normaliseAngle(self.tractor.yaw - self.yaw)
end

--- latched: true once |articulation| exceeded maxArticulation, until reset()
function SimTrailer:isJackknifed()
    return self.jackknifed
end

--- pose of the trailer axle centre
function SimTrailer:getPose()
    return { x = self.x, z = self.z, yaw = self.yaw, dirX = math.sin(self.yaw), dirZ = math.cos(self.yaw) }
end

--- world point d m ahead (d > 0) or behind (d < 0) the trailer axle centre along the trailer heading
function SimTrailer:pointAlong(d)
    return self.x + math.sin(self.yaw) * d, self.z + math.cos(self.yaw) * d
end
