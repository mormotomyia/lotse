--[[
FS25_Lotse - RoadDriver
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Drives a vehicle along a road route, e.g. from RoadNetwork:route, and stops at its end (e.g. a silo bay).
Pure logic, no engine calls. tests/test_road_driver.lua describes the behaviour.

Route points: {x, z, maxSpeed (optional, m/s)}. RoadNetwork:route sets maxSpeed to the speed limit including the
curve limit, so the curve limit comes with the route. Commands are in the format of HarvesterDriver.update and
PathFollower: localX/localZ (target in vehicle-local coordinates, left +x, forward +z), speed (m/s), moveForwards,
allowedToDrive. Pose: {x, z, dirX, dirZ, speed}.

Steering: pure pursuit on a point `lookahead` m further along the route, lookahead = speed * lookaheadTime
within [minLookahead, maxLookahead]. PathFollower is not reused because its lookahead is fixed and road driving
needs distances along the route for braking and gap keeping; there is no reversing on the road.

Speed = the smallest of
  - maxSpeed (the vehicle's own limit),
  - sqrt(v_i^2 + 2 * deceleration * d_i) for every route point i ahead with maxSpeed v_i, d_i m away (curves),
  - sqrt(2 * deceleration * d_end) to stop at the route end (at least creepSpeed until within endTolerance),
  - gap keeping: sqrt(v_lead^2 + 2 * deceleration * (gap - minGap - gapMargin)), 0 below that.
    If the vehicle ahead brakes with the same deceleration, the gap never falls below minGap.

The vehicle ahead: among the other vehicles {x, z, dirX, dirZ, speed} the nearest one ahead along the route
within detectionRange, laterally within laneHalfWidth of the route and heading the same way (within
sameDirectionAngle). Oncoming vehicles on the other lane are ignored. The gap is measured along the route between
the given positions, so the caller decides which point of a vehicle it passes (e.g. the rear of a trailer).
]]

RoadDriver = {}
RoadDriver.__index = RoadDriver

RoadDriver.DEFAULTS = {
    maxSpeed = 40 / 3.6,            -- m/s
    deceleration = 1.0,             -- m/s^2, planned braking (a full trailer)
    creepSpeed = 0.5,               -- m/s, slowest speed while still approaching the route end
    endTolerance = 0.5,             -- m, the route end is reached
    minLookahead = 4.0,             -- m
    maxLookahead = 12.0,            -- m
    lookaheadTime = 0.8,            -- s
    minGap = 15.0,                  -- m to the vehicle ahead, never closer
    gapMargin = 1.0,                -- m, kept in addition when stopping behind a vehicle
    laneHalfWidth = 2.0,            -- m, a vehicle this close to the route is on the lane
    sameDirectionAngle = math.rad(30),
    detectionRange = 150,           -- m along the route
    searchDistance = 30,            -- m ahead of the current position searched for the closest route point
}

local sqrt = math.sqrt

function RoadDriver.new(route, params)
    local self = setmetatable({}, RoadDriver)
    self.p = {}
    for k, v in pairs(RoadDriver.DEFAULTS) do self.p[k] = v end
    for k, v in pairs(params or {}) do self.p[k] = v end
    self.route = route
    local s = { 0 }
    for i = 2, #route do
        s[i] = s[i - 1] + sqrt((route[i].x - route[i - 1].x) ^ 2 + (route[i].z - route[i - 1].z) ^ 2)
    end
    self.s = s
    self.index = 1              -- current segment: route[index] -> route[index + 1]
    self.along = 0              -- distance along the route of the vehicle's projection
    self.finished = #route < 2
    self.gap = nil
    return self
end

function RoadDriver:isFinished()
    return self.finished
end

--- index of the route segment the vehicle is on
function RoadDriver:getIndex()
    return self.index
end

function RoadDriver:getDistanceToEnd()
    return self.s[#self.s] - self.along
end

--- gap to the vehicle ahead found in the last update, nil if there was none
function RoadDriver:getGap()
    return self.gap
end

--- projection of (x, z) onto segment i: distance along the route, squared distance to it, parameter t
local function project(self, i, x, z)
    local a, b = self.route[i], self.route[i + 1]
    local ex, ez = b.x - a.x, b.z - a.z
    local len2 = ex * ex + ez * ez
    local t = 0
    if len2 > 1e-12 then
        t = math.max(0, math.min(1, ((x - a.x) * ex + (z - a.z) * ez) / len2))
    end
    local px, pz = a.x + t * ex, a.z + t * ez
    return self.s[i] + t * (self.s[i + 1] - self.s[i]), (x - px) ^ 2 + (z - pz) ^ 2, t
end

--- the closest segment from `first` on, searching up to `range` m along the route
local function closest(self, first, x, z, range)
    local n = #self.route
    local bestI, bestAlong, bestD2 = first, self.s[first], math.huge
    local limit = self.s[first] + range
    for i = first, n - 1 do
        if self.s[i] > limit then break end
        local along, d2 = project(self, i, x, z)
        if d2 < bestD2 then
            bestI, bestAlong, bestD2 = i, along, d2
        end
    end
    return bestI, bestAlong, bestD2
end

--- route point at distance `along`
local function pointAt(self, along)
    local s, route = self.s, self.route
    local i = self.index
    while i < #route - 1 and s[i + 1] < along do
        i = i + 1
    end
    local a, b = route[i], route[i + 1]
    local len = s[i + 1] - s[i]
    local t = len > 1e-9 and math.max(0, math.min(1, (along - s[i]) / len)) or 1
    return a.x + t * (b.x - a.x), a.z + t * (b.z - a.z)
end

--- the nearest vehicle ahead on the route's lane: gap (m along the route) and its speed along the route
function RoadDriver:findLeader(pose, others)
    local p = self.p
    local cosMax = math.cos(p.sameDirectionAngle)
    local range2 = p.detectionRange * p.detectionRange
    local half2 = p.laneHalfWidth * p.laneHalfWidth
    local bestGap, bestSpeed = nil, 0
    for _, o in ipairs(others or {}) do
        local dx, dz = o.x - pose.x, o.z - pose.z
        local d2 = dx * dx + dz * dz
        -- cheap filters first: in range, not clearly behind the vehicle
        if d2 <= range2 and d2 > 1e-6 and dx * pose.dirX + dz * pose.dirZ > -p.laneHalfWidth then
            local i, along, off2 = closest(self, self.index, o.x, o.z, p.detectionRange)
            local gap = along - self.along
            if off2 <= half2 and gap > 0 and (bestGap == nil or gap < bestGap) then
                local a, b = self.route[i], self.route[i + 1]
                local ex, ez = b.x - a.x, b.z - a.z
                local len = sqrt(ex * ex + ez * ez)
                local cos = len > 1e-9 and (o.dirX * ex + o.dirZ * ez) / len or 0
                if cos >= cosMax then
                    bestGap, bestSpeed = gap, math.max(0, (o.speed or 0) * cos)
                end
            end
        end
    end
    return bestGap, bestSpeed
end

local function stopCommand()
    return { localX = 0, localZ = 1, speed = 0, moveForwards = true, allowedToDrive = false }
end

---@param pose table {x, z, dirX, dirZ, speed}
---@param others table|nil other vehicles {x, z, dirX, dirZ, speed}, without this one
---@return table command
function RoadDriver:update(pose, others)
    local p, route, s = self.p, self.route, self.s
    if self.finished then
        self.gap = nil
        return stopCommand()
    end
    local n = #route
    -- the first update searches the whole route: the vehicle may join it anywhere
    local range = self.located and p.searchDistance or math.huge
    self.located = true
    local i, along = closest(self, self.index, pose.x, pose.z, range)
    self.index, self.along = i, along
    local toEnd = s[n] - along
    if toEnd <= p.endTolerance then
        self.finished = true
        self.gap = nil
        return stopCommand()
    end

    -- speed: own limit, route points ahead (curves), the end of the route
    local d = p.deceleration
    local speed = p.maxSpeed
    local horizon = p.maxSpeed * p.maxSpeed / (2 * d)
    for j = i, n do
        local dist = s[j] - along
        if dist > horizon then break end
        local vj = route[j].maxSpeed
        if vj and j > i then
            speed = math.min(speed, sqrt(vj * vj + 2 * d * math.max(0, dist)))
        elseif vj then
            speed = math.min(speed, math.max(vj, route[j + 1].maxSpeed or vj))
        end
    end
    speed = math.min(speed, math.max(p.creepSpeed, sqrt(2 * d * toEnd)))

    -- gap to the vehicle ahead
    local gap, leadSpeed = self:findLeader(pose, others)
    self.gap = gap
    if gap then
        local room = gap - p.minGap - p.gapMargin
        if room < 0 then
            speed = 0
        else
            speed = math.min(speed, sqrt(leadSpeed * leadSpeed + 2 * d * room))
        end
    end

    -- steering: pure pursuit
    local lookahead = math.max(p.minLookahead, math.min(p.maxLookahead, (pose.speed or 0) * p.lookaheadTime))
    local ax, az = pointAt(self, math.min(s[n], along + lookahead))
    local dx, dz = ax - pose.x, az - pose.z
    return {
        localX = dx * pose.dirZ - dz * pose.dirX,
        localZ = dx * pose.dirX + dz * pose.dirZ,
        speed = speed,
        moveForwards = true,
        allowedToDrive = speed > 0,
    }
end
