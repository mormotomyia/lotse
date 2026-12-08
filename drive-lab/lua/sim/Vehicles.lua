--[[
drive-lab - Vehicles (simulation: physics only)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The vehicles of the drive lab. tests/test_vehicles.lua describes them. Conventions: yaw = atan2(dirX, dirZ), facing +z
the left is +x, yaw grows turning left. A command is { curvature (1/m, > 0 left, of the reference point's path),
speed (m/s, < 0 reverse) }; the vehicle steers towards that curvature at most steeringRate (rad/s of steering angle)
and accelerates / brakes at most acceleration / deceleration.

Rig: a tractor (kinematic bicycle; reference: the middle of its rear axle, which moves along its heading) pulling a
one-axle trailer. The hitch is hitchOffset m behind the rear axle, the trailer's axle drawbarLength m behind the hitch;
the trailer's axle follows the hitch without side slip (a tractrix, integrated in small steps). articulation =
tractor yaw - trailer yaw; beyond maxArticulation the rig counts as jackknifed (latched).

Chopper: a forage harvester steered by its rear wheels. Reference: the middle of its front axle, which is not steered
and moves along its heading; the rear swings out. The header is ahead of the front axle.
]]

local Vehicles = {}

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end
Vehicles.normalise = normalise

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

--- the common driving part: speed, steering angle, and the reference point moving on an arc
local Base = {}
Base.__index = Base

function Base:init(pose, params, defaults)
    for k, v in pairs(defaults) do self[k] = v end
    for k, v in pairs(params or {}) do self[k] = v end
    self.x, self.z, self.yaw = pose.x, pose.z, pose.yaw or 0
    self.speed = pose.speed or 0
    self.steering = 0
    self.maxSteering = math.atan(self.wheelbase / self.minTurningRadius)
    self.distance = 0
end

--- curvature of the reference point's path now (1/m, > 0 left)
function Base:curvature()
    return math.tan(self.steering) / self.wheelbase
end

function Base:pose()
    return { x = self.x, z = self.z, yaw = self.yaw, dirX = math.sin(self.yaw), dirZ = math.cos(self.yaw),
             speed = self.speed }
end

function Base:move(dt, cmd)
    local target = clamp(cmd.speed or 0, -self.maxReverseSpeed, self.maxSpeed)
    local accelerating = self.speed * target >= 0 and math.abs(target) > math.abs(self.speed)
    local limit = (accelerating and self.acceleration or self.deceleration) * dt
    self.speed = self.speed + clamp(target - self.speed, -limit, limit)
    local wanted = clamp(math.atan(self.wheelbase * (cmd.curvature or 0)), -self.maxSteering, self.maxSteering)
    local change = self.steeringRate * dt
    self.steering = self.steering + clamp(wanted - self.steering, -change, change)
    local s = self.speed * dt
    local k = self:curvature()
    local x0, z0, yaw0 = self.x, self.z, self.yaw
    if math.abs(k) < 1e-9 then
        self.x, self.z = x0 + math.sin(yaw0) * s, z0 + math.cos(yaw0) * s
    else
        local yaw1 = yaw0 + k * s
        self.x = x0 + (math.cos(yaw0) - math.cos(yaw1)) / k
        self.z = z0 + (math.sin(yaw1) - math.sin(yaw0)) / k
        self.yaw = normalise(yaw1)
    end
    self.distance = self.distance + math.abs(s)
    return x0, z0, yaw0, k
end

local function box(x, z, yaw, front, rear, width)
    return { x = x, z = z, yaw = yaw, front = front, rear = rear, width = width }
end

---------------------------------------------------------------------------------------------------------------------
-- the tractor with its trailer
---------------------------------------------------------------------------------------------------------------------

local Rig = setmetatable({}, { __index = Base })
Rig.__index = Rig

Vehicles.RIG = {
    wheelbase = 3.0,            -- m
    minTurningRadius = 6.0,     -- m, of the rear axle's middle at full lock
    steeringRate = 0.8,         -- rad/s of steering angle
    maxSpeed = 11,              -- m/s
    maxReverseSpeed = 10 / 3.6, -- m/s
    acceleration = 1.5,         -- m/s^2
    deceleration = 3.0,         -- m/s^2
    hitchOffset = 1.5,          -- m behind the rear axle
    drawbarLength = 6.0,        -- m from the hitch to the trailer's axle
    maxArticulation = math.rad(60),
    tractorFront = 4, tractorRear = 2, tractorWidth = 3,         -- m round the rear axle's middle
    trailerFront = 4.5, trailerRear = 5.5, trailerWidth = 3,     -- m round the trailer's axle
}

--- pose = { x, z, yaw, speed, articulation (rad, default 0) }
function Vehicles.rig(pose, params)
    local self = setmetatable({}, Rig)
    self:init(pose, params, Vehicles.RIG)
    self.kind = "rig"
    self.trailerYaw = self.yaw - (pose.articulation or 0)
    local hx, hz = self:hitch()
    self.tx = hx - math.sin(self.trailerYaw) * self.drawbarLength
    self.tz = hz - math.cos(self.trailerYaw) * self.drawbarLength
    self.jackknifed = false
    return self
end

function Rig:hitch(x, z, yaw)
    x, z, yaw = x or self.x, z or self.z, yaw or self.yaw
    return x - math.sin(yaw) * self.hitchOffset, z - math.cos(yaw) * self.hitchOffset
end

function Rig:step(dt, cmd)
    local x0, z0, yaw0, k = self:move(dt, cmd)
    -- the trailer follows the hitch along the tractor's arc in small steps (no side slip of its axle)
    local s = self.speed * dt
    local n = math.max(1, math.ceil(math.abs(s) / 0.01))
    for i = 1, n do
        local si = s * i / n
        local yaw = yaw0 + k * si
        local px, pz
        if math.abs(k) < 1e-9 then
            px, pz = x0 + math.sin(yaw0) * si, z0 + math.cos(yaw0) * si
        else
            px, pz = x0 + (math.cos(yaw0) - math.cos(yaw)) / k, z0 + (math.sin(yaw) - math.sin(yaw0)) / k
        end
        local hx, hz = self:hitch(px, pz, yaw)
        local dx, dz = hx - self.tx, hz - self.tz
        local d = math.sqrt(dx * dx + dz * dz)
        if d > 1e-12 then
            self.tx, self.tz = hx - dx / d * self.drawbarLength, hz - dz / d * self.drawbarLength
            self.trailerYaw = math.atan2(dx, dz)
        end
    end
    if math.abs(self:articulation()) > self.maxArticulation then
        self.jackknifed = true
    end
end

function Rig:articulation()
    return normalise(self.yaw - self.trailerYaw)
end

function Rig:isJackknifed()
    return self.jackknifed
end

--- the trailer's axle
function Rig:trailerPose()
    return { x = self.tx, z = self.tz, yaw = self.trailerYaw, dirX = math.sin(self.trailerYaw),
             dirZ = math.cos(self.trailerYaw) }
end

function Rig:outline()
    return { box(self.x, self.z, self.yaw, self.tractorFront, self.tractorRear, self.tractorWidth),
             box(self.tx, self.tz, self.trailerYaw, self.trailerFront, self.trailerRear, self.trailerWidth) }
end

---------------------------------------------------------------------------------------------------------------------
-- the chopper
---------------------------------------------------------------------------------------------------------------------

local Chopper = setmetatable({}, { __index = Base })
Chopper.__index = Chopper

Vehicles.CHOPPER = {
    wheelbase = 3.8,            -- m between front and rear axle
    minTurningRadius = 8.0,     -- m, of the front axle's middle at full lock (of the rear wheels)
    steeringRate = 0.6,
    maxSpeed = 8,
    maxReverseSpeed = 10 / 3.6,
    acceleration = 1.0,
    deceleration = 2.5,
    bodyFront = 1.5, bodyRear = 6.5, bodyWidth = 3.3,             -- m round the front axle's middle
    headerAhead = 2.5, headerDepth = 1.5, headerWidth = 7.5,      -- the header: from headerAhead on, this deep
}

function Vehicles.chopper(pose, params)
    local self = setmetatable({}, Chopper)
    self:init(pose, params, Vehicles.CHOPPER)
    self.kind = "chopper"
    return self
end

function Chopper:step(dt, cmd)
    self:move(dt, cmd)
end

function Chopper:rearAxle()
    return { x = self.x - math.sin(self.yaw) * self.wheelbase, z = self.z - math.cos(self.yaw) * self.wheelbase }
end

function Chopper:outline()
    local fx, fz = math.sin(self.yaw), math.cos(self.yaw)
    local hx, hz = self.x + fx * self.headerAhead, self.z + fz * self.headerAhead
    return { box(self.x, self.z, self.yaw, self.bodyFront, self.bodyRear, self.bodyWidth),
             box(hx, hz, self.yaw, self.headerDepth, 0, self.headerWidth) }
end

return Vehicles
