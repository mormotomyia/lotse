--[[
FS25_Lotse - TrailerReverser
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Backing up a tractor with a one-axle trailer along a path for the trailer's axle (decided by the user, 2026-12-07:
reversing is not avoided, it is done properly). tests/test_trailer_reverser.lua describes the behaviour.

As a driver does it, in two loops:
  1. the trailer: pure pursuit for the trailer's axle in its direction of travel (backwards) towards the point
     `lookahead` m ahead on the path gives the curvature the trailer should drive; the articulation that holds the
     trailer on that curvature (steady state of the hitch kinematics) is the articulation it aims for, at most
     `aimArticulation`;
  2. the tractor: it steers so the articulation goes to that aim, `gain` per metre driven.
Kinematics (as tests/sim/Trailer.lua): theta = tractor yaw - trailer yaw, hitch `hitchOffset` m behind the tractor's
axle, trailer axle `drawbarLength` m behind the hitch. Backing up at tractor speed v (< 0) with tractor curvature k:
  dtheta/dt = v (k (1 + h cos theta / L) - sin theta / L)
so with k = (gain (theta - aim) + sin theta / L) / (1 + h cos theta / L) theta goes to its aim.
Steady state on a trailer curvature c (in its direction of travel): sin theta = -c (L + h cos theta).
Beyond `maxArticulation` it stops and fails (isFailed): it must pull forward first.
Commands are in the format of PathFollower (localX/localZ target, speed m/s, moveForwards false); poses
{x, z, dirX, dirZ} of the tractor's rear axle and of the trailer's axle.
]]

TrailerReverser = {}
TrailerReverser.__index = TrailerReverser

TrailerReverser.DEFAULTS = {
    hitchOffset = 1.5,              -- m behind the tractor's rear axle
    drawbarLength = 6.0,            -- m from the hitch to the trailer's axle
    lookahead = 6.0,                -- m ahead of the trailer on the path (in its direction of travel)
    speed = 1.5,                    -- m/s backing up (at most 10 km/h, decided by the user)
    aimArticulation = math.rad(35), -- rad, the most it aims for
    maxArticulation = math.rad(55), -- rad, beyond this it stops: it must pull forward first
    gain = 0.8,                     -- 1/m, how fast the articulation follows its aim
    minTurningRadius = 6,           -- m, the tractor's
    endTolerance = 0.5,             -- m: the trailer's axle this close to the end (or past it): finished
}

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end

local function yawOf(p)
    return p.yaw or math.atan2(p.dirX, p.dirZ)
end

---@param path table points {x, z} the trailer's axle backs along, from where it is now
function TrailerReverser.new(path, params)
    local self = setmetatable({}, TrailerReverser)
    for k, v in pairs(TrailerReverser.DEFAULTS) do self[k] = v end
    for k, v in pairs(params or {}) do self[k] = v end
    self.speed = math.min(self.speed, 10 / 3.6)
    self.path = path
    self.index = 1
    self.finished, self.failed = false, false
    return self
end

function TrailerReverser:isFinished()
    return self.finished
end

function TrailerReverser:isFailed()
    return self.failed
end

function TrailerReverser:getIndex()
    return self.index
end

local STOP = { localX = 0, localZ = -1, speed = 0, moveForwards = false, allowedToDrive = false }

--- the point `lookahead` m on along the path from the point of it nearest to (x, z) (searching forward)
function TrailerReverser:target(x, z)
    local path = self.path
    local best, bestD = self.index, math.huge
    for i = self.index, math.min(#path, self.index + 30) do
        local d = (path[i].x - x) ^ 2 + (path[i].z - z) ^ 2
        if d < bestD then
            best, bestD = i, d
        end
    end
    self.index = best
    local left, px, pz = self.lookahead, path[best].x, path[best].z
    for i = best + 1, #path do
        local q = path[i]
        local len = math.sqrt((q.x - px) ^ 2 + (q.z - pz) ^ 2)
        if len >= left then
            local f = left / len
            return px + (q.x - px) * f, pz + (q.z - pz) * f, false
        end
        left = left - len
        px, pz = q.x, q.z
    end
    -- beyond the end: on along the last segment
    local a, b = path[#path - 1] or path[#path], path[#path]
    local dx, dz = b.x - a.x, b.z - a.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len > 1e-6 then
        return b.x + dx / len * left, b.z + dz / len * left, true
    end
    return b.x, b.z, true
end

--- a leg of a planned way (as PathFollower for UnloaderDriver): backs the trailer along `trailerPath`; the pose it
--- is given carries the trailer's pose (pose.trailer). Its commands say trailerSteered. Failing (about to jackknife)
--- it is finished with leg.failed (the driver plans again).
function TrailerReverser.leg(trailerPath, params)
    local r = TrailerReverser.new(trailerPath, params)
    local leg = { kind = "field", trailerPath = trailerPath, reverser = r }
    function leg:update(pose)
        if pose.trailer == nil then
            r.failed = true
            return STOP
        end
        local cmd = r:update(pose, pose.trailer)
        cmd.trailerSteered = true
        return cmd
    end
    function leg:isFinished()
        self.failed = r:isFailed()
        return r:isFinished() or r:isFailed()
    end
    function leg:getIndex()
        return r:getIndex()
    end
    return leg
end

--- a command that backs up straight (anything else is returned as it is): the tractor steers so the trailer goes
--- straight back (aim: no articulation), at the command's speed but at most `speed`
function TrailerReverser.steerStraight(cmd, tractor, trailer, params)
    if cmd == nil or cmd.moveForwards ~= false or cmd.allowedToDrive == false or trailer == nil then
        return cmd
    end
    local p = {}
    for k, v in pairs(TrailerReverser.DEFAULTS) do p[k] = v end
    for k, v in pairs(params or {}) do p[k] = v end
    local theta = normalise(yawOf(tractor) - yawOf(trailer))
    local h, L = p.hitchOffset, p.drawbarLength
    local k = (p.gain * theta + math.sin(theta) / L) / (1 + h * math.cos(theta) / L)
    local kMax = 1 / p.minTurningRadius
    k = math.max(-kMax, math.min(kMax, k))
    local z, x = -5, 0
    if math.abs(k) > 1e-9 then
        x = (1 - math.sqrt(math.max(0, 1 - z * z * k * k))) / k
    end
    local out = {}
    for key, v in pairs(cmd) do out[key] = v end
    out.localX, out.localZ = x, z
    out.speed = math.min(cmd.speed or 0, p.speed)
    if math.abs(theta) > math.rad(20) then
        out.speed = math.min(out.speed, 0.7)
    end
    return out
end

---@param tractor table pose of the tractor's rear axle
---@param trailer table pose of the trailer's axle
function TrailerReverser:update(tractor, trailer)
    local last = self.path[#self.path]
    local tYaw, trYaw = yawOf(tractor), yawOf(trailer)
    local theta = normalise(tYaw - trYaw)
    if math.abs(theta) > self.maxArticulation then
        self.failed = true
        return STOP
    end
    -- finished: at the end, or past it (in its direction of travel)
    local travelYaw = trYaw + math.pi
    local tx, tz = math.sin(travelYaw), math.cos(travelYaw)
    local prev = self.path[#self.path - 1] or last
    local ex, ez = last.x - prev.x, last.z - prev.z
    local past = (trailer.x - last.x) * ex + (trailer.z - last.z) * ez > 0
    if (trailer.x - last.x) ^ 2 + (trailer.z - last.z) ^ 2 <= self.endTolerance ^ 2 or (past and self.index >= #self.path - 1) then
        self.finished = true
        return STOP
    end
    -- 1. the trailer: pure pursuit in its direction of travel
    local px, pz = self:target(trailer.x, trailer.z)
    local dx, dz = px - trailer.x, pz - trailer.z
    local ld = math.max(1, math.sqrt(dx * dx + dz * dz))
    local alpha = normalise(math.atan2(dx, dz) - travelYaw)      -- > 0: the point is left of its way
    local c = 2 * math.sin(alpha) / ld                             -- curvature in its direction of travel
    local h, L = self.hitchOffset, self.drawbarLength
    local s = math.max(-1, math.min(1, -c * (L + h)))
    local aim = math.max(-self.aimArticulation, math.min(self.aimArticulation, math.asin(s)))
    -- 2. the tractor: the articulation to its aim
    local k = (self.gain * (theta - aim) + math.sin(theta) / L) / (1 + h * math.cos(theta) / L)
    local kMax = 1 / self.minTurningRadius
    k = math.max(-kMax, math.min(kMax, k))
    -- a target behind the tractor on the circle of curvature k (driveToPoint: curvature = 2 x / (x^2 + z^2))
    local z = -5
    local x = 0
    if math.abs(k) > 1e-9 then
        x = (1 - math.sqrt(math.max(0, 1 - z * z * k * k))) / k
    end
    -- slower when crooked or near the end
    local remaining = math.sqrt((trailer.x - last.x) ^ 2 + (trailer.z - last.z) ^ 2)
    local speed = math.min(self.speed, math.max(0.3, math.sqrt(2 * 0.5 * remaining)))
    if math.abs(theta - aim) > math.rad(20) then
        speed = math.min(speed, 0.7)
    end
    return { localX = x, localZ = z, speed = speed, moveForwards = false, allowedToDrive = true }
end
