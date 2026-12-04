--[[
FS25_Lotse - PathFollower
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Drives a planned path with pure pursuit, forward and reverse: e.g. the unloader's own turn from
UnloaderTurnPlanner. tests/test_drive_path_follower.lua describes the behaviour.

The path is split into legs where the driving direction changes (cusps). On a leg the vehicle aims at the
path point `lookahead` m further along the leg, never beyond the leg's end, so it does not aim across a cusp.
Before a cusp it slows down so it can stop there; once it is within cuspTolerance it switches to the next leg.

Path points: {x, z, forward (bool), maxSpeed (optional, m/s)}. Commands are in the format of
HarvesterDriver.update: localX/localZ (target in vehicle-local coordinates, left +x, forward +z), speed (m/s),
moveForwards, allowedToDrive. Pose: {x, z, dirX, dirZ} of the non-steered axle centre.
]]

PathFollower = {}
PathFollower.__index = PathFollower

PathFollower.DEFAULTS = {
    lookahead = 3.0,                -- m
    speed = 10 / 3.6,               -- m/s forward
    maxReverseSpeed = 10 / 3.6,     -- m/s
    deceleration = 1.0,             -- m/s^2, for stopping at a cusp
    creepSpeed = 0.3,               -- m/s, slowest speed while still approaching a cusp
    cuspTolerance = 0.5,            -- m
    endTolerance = 1.0,             -- m
    searchDistance = 15,            -- m ahead of the current point searched for the closest one
}

function PathFollower.new(path, params)
    local self = setmetatable({}, PathFollower)
    self.p = {}
    for k, v in pairs(PathFollower.DEFAULTS) do self.p[k] = v end
    for k, v in pairs(params or {}) do self.p[k] = v end
    self.path = path
    -- distance along the path, and the last index of the leg each point belongs to
    local s, legEnd = { 0 }, {}
    for i = 2, #path do
        s[i] = s[i - 1] + math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].z - path[i - 1].z) ^ 2)
    end
    local last = #path
    for i = #path, 1, -1 do
        if i < #path and (path[i].forward ~= false) ~= (path[i + 1].forward ~= false) then
            last = i
        end
        legEnd[i] = last
    end
    self.s, self.legEnd = s, legEnd
    self.index = 1
    self.finished = #path < 2
    return self
end

function PathFollower:isFinished()
    return self.finished
end

--- index of the path point the vehicle is at (closest point on the current leg)
function PathFollower:getIndex()
    return self.index
end

local function dist(a, x, z)
    return math.sqrt((a.x - x) ^ 2 + (a.z - z) ^ 2)
end

---@return table command
function PathFollower:update(pose)
    local p, path, s = self.p, self.path, self.s
    if self.finished then
        return { localX = 0, localZ = 1, speed = 0, moveForwards = true, allowedToDrive = false }
    end
    -- closest point on the current leg, searching forward only
    local legEnd = self.legEnd[self.index]
    local best, bestD = self.index, math.huge
    for i = self.index, legEnd do
        if s[i] - s[self.index] > p.searchDistance then break end
        local d = dist(path[i], pose.x, pose.z)
        if d < bestD then best, bestD = i, d end
    end
    self.index = best
    -- at a cusp: next leg; at the end: done. Reached when close to the leg end, or past it (it may pass a
    -- little to the side of the point)
    local tolerance = legEnd == #path and p.endTolerance or p.cuspTolerance
    local nearLegEnd = s[legEnd] - s[self.index] <= p.lookahead      -- a path may pass near its end earlier
    local reached = nearLegEnd and dist(path[legEnd], pose.x, pose.z) < tolerance
    if not reached and self.index == legEnd and legEnd > 1 then
        local e, before = path[legEnd], path[legEnd - 1]
        local len = dist(before, e.x, e.z)
        local along = ((pose.x - e.x) * (e.x - before.x) + (pose.z - e.z) * (e.z - before.z)) / math.max(len, 1e-9)
        reached = along > -tolerance
    end
    if reached then
        if legEnd == #path then
            self.finished = true
            return self:update(pose)
        end
        self.index = legEnd + 1
        legEnd = self.legEnd[self.index]
    end

    local current = path[self.index]
    local forward = current.forward ~= false
    local aim = self.index
    while aim < legEnd and s[aim] - s[self.index] < p.lookahead do
        aim = aim + 1
    end
    local dx, dz = path[aim].x - pose.x, path[aim].z - pose.z

    local speed = forward and p.speed or math.min(p.speed, p.maxReverseSpeed)
    if current.maxSpeed then
        speed = math.min(speed, current.maxSpeed)
    end
    if legEnd < #path then
        local toCusp = dist(path[legEnd], pose.x, pose.z)
        speed = math.min(speed, math.max(p.creepSpeed, math.sqrt(2 * p.deceleration * toCusp)))
    end
    return {
        localX = dx * pose.dirZ - dz * pose.dirX,
        localZ = dx * pose.dirX + dz * pose.dirZ,
        speed = speed,
        moveForwards = forward,
        allowedToDrive = true,
    }
end
