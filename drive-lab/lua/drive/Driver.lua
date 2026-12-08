--[[
drive-lab - Driver
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Drives a course (drive.Course) as exactly as the vehicle allows. tests/test_driver.lua describes the behaviour.

Which point follows the course:
  forwards                 the vehicle's reference point (tractor: the middle of its rear axle; chopper: the middle
                           of its front axle)
  backwards with a trailer the trailer's axle (as a driver does it: he puts the trailer where it shall go)
  backwards without        the reference point
At the end of a section it stops; then it drives the next one (a cusp: the direction changes).

Steering, in the direction of travel, per metre driven (so it behaves the same at any speed):
  curvature = curvature of the course a little ahead (steering lag) - gainLateral * lateral error
              - gainHeading * heading error
  (critically damped for gainHeading^2 = 4 gainLateral: it gets onto the course without overshooting).
Backwards with a trailer that is the curvature the trailer shall drive; the articulation that holds the trailer on it
(steady state: sin theta = -c (L + h cos theta)) is what the tractor aims for, and the tractor steers so the
articulation goes there (gainArticulation per metre): it steers the trailer by the articulation.
Speed: its speed (backwards reverseSpeed, at most 10 km/h), on curves at most sqrt(lateralAcceleration / curvature)
for everything within its braking distance ahead, braking with `deceleration` to stand at the end of a section.

The vehicle given to new() only tells its geometry (kind, wheelbase, minTurningRadius, hitchOffset, drawbarLength),
as the game would. update(dt, { pose = {x, z, yaw, speed}, trailer = {x, z, yaw} }) -> { curvature, speed }.
]]

local Course = require("drive.Course")

local Driver = {}
Driver.__index = Driver

Driver.DEFAULTS = {
    speed = 3.0,                -- m/s forwards
    reverseSpeed = 1.5,         -- m/s backwards (at most 10 km/h)
    lateralAcceleration = 1.5,  -- m/s^2 on curves
    deceleration = 1.0,         -- m/s^2 it plans to brake with
    gainLateral = 0.0625,       -- 1/m^2
    gainHeading = 0.5,          -- 1/m
    preview = 0.5,              -- s of the course ahead whose curvature it steers for (the steering lags)
    trailerGainLateral = 0.04,
    trailerGainHeading = 0.4,
    gainArticulation = 0.8,     -- 1/m
    aimArticulation = math.rad(40),
    endTolerance = 0.15,        -- m before the end of a section that counts as there
    stoppedSpeed = 0.05,        -- m/s
    creepSpeed = 0.3,           -- m/s, the slowest it drives on the way
}

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

function Driver.new(vehicle, course, opts)
    local self = setmetatable({}, Driver)
    for k, v in pairs(Driver.DEFAULTS) do self[k] = v end
    for k, v in pairs(opts or {}) do self[k] = v end
    self.reverseSpeed = math.min(self.reverseSpeed, 10 / 3.6)
    self.kind = vehicle.kind
    self.wheelbase = vehicle.wheelbase
    self.minTurningRadius = vehicle.minTurningRadius
    self.hitchOffset = vehicle.hitchOffset
    self.drawbarLength = vehicle.drawbarLength
    self.course = course
    self.index = 1
    self.hint = 1            -- where on the section it is: from its start on (a way may come back over itself)
    self.arrived = false
    return self
end

function Driver:isFinished()
    return self.index > #self.course.sections
end

function Driver:sectionIndex()
    return self.index
end

local STOP = { curvature = 0, speed = 0 }

--- the speed it may drive at s on the section: curves within its braking distance, the end of the section
function Driver:speedAt(sec, s, vMax)
    local v = vMax
    local reach = vMax * vMax / (2 * self.deceleration) + 3
    for _, p in ipairs(sec.points) do
        if p.s >= s and p.s <= s + reach then
            local k = math.abs(p.curvature)
            if k > 1e-6 then
                -- this slow at that point, and braked there in time from here
                local vk = math.sqrt(self.lateralAcceleration / k)
                v = math.min(v, math.sqrt(vk * vk + 2 * self.deceleration * (p.s - s)))
            end
        end
    end
    local remaining = math.max(0, sec.length - s - self.endTolerance)
    v = math.min(v, math.sqrt(2 * self.deceleration * remaining))
    return math.max(v, remaining > 0.5 and self.creepSpeed or 0)
end

--- curvature in the direction of travel to get the point onto the course
function Driver:steerPoint(sec, q, travelYaw, speed, gainLateral, gainHeading)
    local ahead = q.s + math.max(0.5, math.abs(speed) * self.preview)
    local kff = Course.curvatureAt(sec, ahead)
    local eHeading = normalise(travelYaw - q.yaw)
    return kff - gainLateral * q.lateral - gainHeading * math.sin(eHeading)
end

function Driver:update(dt, state)
    local sec = self.course.sections[self.index]
    if sec == nil then
        return STOP
    end
    local pose, trailer = state.pose, state.trailer
    local backing = sec.reverse
    local withTrailer = backing and trailer ~= nil and self.kind == "rig"
    local ref = withTrailer and trailer or pose
    local q = Course.project(sec, ref.x, ref.z, self.hint)
    self.hint = q.index
    local speedNow = math.abs(pose.speed or 0)

    -- at the end of the section: stand, then the next one
    if q.s >= sec.length - self.endTolerance or self.arrived then
        self.arrived = true
        if speedNow <= self.stoppedSpeed then
            self.index, self.hint, self.arrived = self.index + 1, 1, false
        end
        return STOP
    end

    local vMax = backing and self.reverseSpeed or self.speed
    local v = self:speedAt(sec, q.s, vMax)
    local kMax = 1 / self.minTurningRadius

    if withTrailer then
        -- the trailer travels backwards: its direction of travel is its heading turned round
        local trailerYaw = trailer.yaw or math.atan2(trailer.dirX, trailer.dirZ)
        local travelYaw = normalise(trailerYaw + math.pi)
        local c = self:steerPoint(sec, q, travelYaw, v, self.trailerGainLateral, self.trailerGainHeading)
        local h, L = self.hitchOffset, self.drawbarLength
        local aim = 0
        for _ = 1, 3 do
            aim = -math.asin(clamp(c * (L + h * math.cos(aim)), -0.99, 0.99))
        end
        aim = clamp(aim, -self.aimArticulation, self.aimArticulation)
        local yaw = pose.yaw or math.atan2(pose.dirX, pose.dirZ)
        local theta = normalise(yaw - trailerYaw)
        local k = (self.gainArticulation * (theta - aim) + math.sin(theta) / L) / (1 + h * math.cos(theta) / L)
        if math.abs(theta - aim) > math.rad(15) then
            v = math.min(v, 0.6)            -- crooked: slowly until the trailer is where it shall be
        end
        return { curvature = clamp(k, -kMax, kMax), speed = -v }
    end

    local yaw = pose.yaw or math.atan2(pose.dirX, pose.dirZ)
    local travelYaw = backing and normalise(yaw + math.pi) or yaw
    local c = self:steerPoint(sec, q, travelYaw, v, self.gainLateral, self.gainHeading)
    -- backwards the vehicle's curvature is the other way round to the one in its direction of travel
    local k = backing and -c or c
    return { curvature = clamp(k, -kMax, kMax), speed = backing and -v or v }
end

return Driver
