--[[
FS25_Lotse - SimVehicle (test simulator)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Kinematic bicycle model for the driver tests. The reference point is the centre of the non-steered
(rear) axle, the same point the driver's pure pursuit assumes.

Conventions (GIANTS): yaw = atan2(dirX, dirZ), a vehicle facing +z has its left side at +x,
yaw grows when turning left.

step(dt, cmd) takes the driver's output exactly as it would go to
AIVehicleUtil.driveToPoint(vehicle, dt, acc, allowedToDrive, moveForwards, localX, localZ, maxSpeed):
  cmd.localX, cmd.localZ   target point in vehicle-local coordinates (left +x, forward +z)
  cmd.speed                m/s (driveToPoint takes km/h: the glue multiplies by 3.6)
  cmd.moveForwards         false = reverse
  cmd.allowedToDrive       false = brake to a standstill

Steering approximation of driveToPoint: GIANTS computes the radius of the circle that starts tangent to
the vehicle's heading and passes through the target, r = (x^2 + z^2) / (2x), and sets the steering as
atan(1/r) / atan(1/minTurningRadius) of full lock. We use the bicycle relation steering = atan(wheelbase / r)
instead. Both are zero for a target straight ahead and both reach full lock at exactly r = minTurningRadius,
in between they differ by a few percent. Real steering is not instant: it moves at most steeringRate rad/s.
]]

SimVehicle = {}
SimVehicle.__index = SimVehicle

SimVehicle.DEFAULTS = {
    x = 0, z = 0, yaw = 0, speed = 0,
    wheelbase = 4.0,                       -- m
    maxSteeringAngle = math.rad(35),       -- rad
    steeringRate = 0.8,                    -- rad/s
    maxSpeed = 10.0,                       -- m/s
    acceleration = 1.5,                    -- m/s^2
    deceleration = 3.0,                    -- m/s^2
}

function SimVehicle.new(params)
    local self = setmetatable({}, SimVehicle)
    for k, v in pairs(SimVehicle.DEFAULTS) do
        self[k] = v
    end
    for k, v in pairs(params or {}) do
        self[k] = v
    end
    self.steering = 0
    self.requestedSteering = 0
    self.maxRequestedSteering = 0
    self.distance = 0
    return self
end

function SimVehicle:minTurningRadius()
    return self.wheelbase / math.tan(self.maxSteeringAngle)
end

function SimVehicle:getPose()
    return { x = self.x, z = self.z, yaw = self.yaw, dirX = math.sin(self.yaw), dirZ = math.cos(self.yaw),
             speed = math.abs(self.speed) }
end

--- world point -> vehicle-local (left +x, forward +z)
function SimVehicle:worldToLocal(wx, wz)
    local fx, fz = math.sin(self.yaw), math.cos(self.yaw)
    local lx, lz = fz, -fx
    local dx, dz = wx - self.x, wz - self.z
    return dx * lx + dz * lz, dx * fx + dz * fz
end

function SimVehicle:localToWorld(localX, localZ)
    local fx, fz = math.sin(self.yaw), math.cos(self.yaw)
    return self.x + localX * fz + localZ * fx, self.z - localX * fx + localZ * fz
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

function SimVehicle:updateSpeed(dt, cmd)
    local target = 0
    if cmd.allowedToDrive ~= false then
        target = clamp(cmd.speed or 0, 0, self.maxSpeed)
        if cmd.moveForwards == false then
            target = -target
        end
    end
    local accelerating = self.speed * target >= 0 and math.abs(target) > math.abs(self.speed)
    local limit = (accelerating and self.acceleration or self.deceleration) * dt
    self.speed = self.speed + clamp(target - self.speed, -limit, limit)
end

function SimVehicle:updateSteering(dt, cmd)
    local x, z = cmd.localX or 0, cmd.localZ or 0
    local d2 = x * x + z * z
    if d2 > 1e-9 then
        local curvature = 2 * x / d2
        self.requestedSteering = math.atan(self.wheelbase * curvature)
        self.maxRequestedSteering = math.max(self.maxRequestedSteering, math.abs(self.requestedSteering))
        local target = clamp(self.requestedSteering, -self.maxSteeringAngle, self.maxSteeringAngle)
        local maxChange = self.steeringRate * dt
        self.steering = self.steering + clamp(target - self.steering, -maxChange, maxChange)
    end
end

--- advance the vehicle by dt seconds along an exact arc
function SimVehicle:step(dt, cmd)
    self:updateSpeed(dt, cmd)
    self:updateSteering(dt, cmd)
    local s = self.speed * dt
    local curvature = math.tan(self.steering) / self.wheelbase
    local yaw0 = self.yaw
    if math.abs(curvature) < 1e-9 then
        self.x = self.x + math.sin(yaw0) * s
        self.z = self.z + math.cos(yaw0) * s
    else
        local yaw1 = yaw0 + curvature * s
        self.x = self.x + (math.cos(yaw0) - math.cos(yaw1)) / curvature
        self.z = self.z + (math.sin(yaw1) - math.sin(yaw0)) / curvature
        self.yaw = yaw1
    end
    self.distance = self.distance + math.abs(s)
end
