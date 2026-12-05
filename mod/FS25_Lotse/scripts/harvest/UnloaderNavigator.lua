--[[
FS25_Lotse - UnloaderNavigator
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The ways of the unloaders (UnloaderDriver): across the field (FieldPathPlanner, only where they may drive) and
on the road (RoadNetwork, RoadDriver). Pure logic, no engine calls: tests/test_unloader_navigator.lua.

  tripToSilo(pose)    one flood over the field from the unloader gives the time to every road node; the road
                      network compares entering at every ring node, in both directions, with the cached times to
                      the silo (RoadNetwork.bestEntry). Getting onto the far lane costs crossingPenalty more.
                      Legs: across the field to that node, then on the road to a silo bay (the bays in turn).
  tripTo(pose, goal)  on the road (e.g. at the silo): leave the road where the way to the goal is shortest
                      (RoadNetwork.bestExit with a flood from the goal), then across the field to the goal.
                      On the field: across the field (staying off the lanes), or onto the road on either lane and
                      off it near the goal, whichever is faster (in the 5 m strip it cannot turn round).
  eta(pose, goal)     a quick estimate in seconds (straight line, road or field speed), for FieldLogistics.

A leg has update(pose, traffic) -> command, isFinished() and kind ("field" | "road").
Obstacles (e.g. unloaders waiting in the strip) are kept clear of when planning (setObstacles).
]]

UnloaderNavigator = {}
UnloaderNavigator.__index = UnloaderNavigator

UnloaderNavigator.DEFAULTS = {
    fieldSpeed = 15 / 3.6,      -- m/s across the field
    roadSpeed = 40 / 3.6,       -- m/s, for eta
    turningRadius = 6,          -- m
    width = 3,                  -- m
    cellSize = 2,               -- m, flood grid
    crossingPenalty = 2,        -- s, getting onto the far lane across the near one
    turnRoundPenalty = 10,      -- s, turning round (strip and road) onto the lane that runs the other way
    entryTries = 4,             -- entries onto the road tried, fastest first, before the next `ahead`
    entrySpacing = 20,          -- m, entries tried are at least this far apart (neighbours fail alike)
    onRoadDistance = 3,
    aheads = { 10, 20, 35, 60 },-- m, onto a lane only this far ahead, off it only this far before the goal: the
                                -- shortest first, then further if no curve fits         -- m, this close to a lane node (and heading along it) it is on the road
    etaDetour = 1.3,            -- straight line times this
}

---@param params table network (RoadNetwork), siloTargets ({node, ...}), candidates (ring node ids), isNearLane
---       (set of node ids), isDrivable(x, z) (field, strip and road), isOnFieldOrStrip(x, z) (optional: a way
---       across the field stays there), bounds {minX, minZ, maxX, maxZ}, road (RoadDriver params), plus DEFAULTS
function UnloaderNavigator.new(params)
    local self = setmetatable({}, UnloaderNavigator)
    for k, v in pairs(UnloaderNavigator.DEFAULTS) do self[k] = v end
    for k, v in pairs(params) do self[k] = v end
    self.obstacles = {}
    self.nextBay = 1
    return self
end

--- circles {x, z, r} to keep clear of when planning across the field
function UnloaderNavigator:setObstacles(obstacles)
    self.obstacles = obstacles or {}
end

function UnloaderNavigator:drivable()
    local isDrivable, obstacles = self.isDrivable, self.obstacles
    return function(x, z)
        if not isDrivable(x, z) then
            return false
        end
        for _, o in ipairs(obstacles) do
            if (x - o.x) ^ 2 + (z - o.z) ^ 2 < o.r * o.r then
                return false
            end
        end
        return true
    end
end

--- pose of a lane node: heading to the next node on its lane
function UnloaderNavigator:nodePose(id)
    local net = self.network
    local n = net:getNode(id)
    local out = net.outEdges[id] and net.outEdges[id][1]
    local m = out and net:getNode(out.to)
    if m == nil then
        local into = net.inEdges[id] and net.inEdges[id][1]
        m = into and net:getNode(into.from)
        return { x = n.x, z = n.z, yaw = m and math.atan2(n.x - m.x, n.z - m.z) or 0 }
    end
    return { x = n.x, z = n.z, yaw = math.atan2(m.x - n.x, m.z - n.z) }
end

local function poseOf(p)
    return { x = p.x, z = p.z, yaw = p.yaw or math.atan2(p.dirX, p.dirZ) }
end

--- the lane node the vehicle is on (close, heading along the lane), nil if it is not on the road
function UnloaderNavigator:roadNode(pose)
    local net, best, bestD = self.network, nil, self.onRoadDistance
    local fx, fz = pose.dirX or math.sin(pose.yaw), pose.dirZ or math.cos(pose.yaw)
    for id, n in pairs(net.nodes) do
        local d = math.sqrt((n.x - pose.x) ^ 2 + (n.z - pose.z) ^ 2)
        if d < bestD then
            local np = self:nodePose(id)
            if math.sin(np.yaw) * fx + math.cos(np.yaw) * fz > 0.7 then
                best, bestD = id, d
            end
        end
    end
    return best
end

function UnloaderNavigator:flood(from)
    return FieldPathPlanner.flood({ x = from.x, z = from.z }, self:drivable(),
            { bounds = self.bounds, speed = self.fieldSpeed, cellSize = self.cellSize })
end

--- seconds across the field to (or from) a road node; with `from` only nodes at least `ahead` m in front of the
--- vehicle (it cannot get onto a lane right beside it) or, on a lane running the other way, at least `ahead` m
--- behind it (it turns round in strip and road, turnRoundPenalty more); with `to` only nodes at least `ahead` m
--- before the goal along their lane (it cannot leave the lane for a goal right beside it)
function UnloaderNavigator:fieldCost(flood, from, to, ahead)
    local net, near, penalty = self.network, self.isNearLane, self.crossingPenalty
    ahead = ahead or self.aheads[1]
    local fx, fz
    if from then
        fx, fz = from.dirX or math.sin(from.yaw), from.dirZ or math.cos(from.yaw)
    end
    return function(id)
        local n = net:getNode(id)
        local extra = 0
        if from then
            local along = (n.x - from.x) * fx + (n.z - from.z) * fz
            local np = self:nodePose(id)
            if math.sin(np.yaw) * fx + math.cos(np.yaw) * fz < -0.5 then
                if along > -ahead then
                    return nil              -- the lane runs the other way: onto it only behind, after turning round
                end
                extra = self.turnRoundPenalty
            elseif along < ahead then
                return nil
            end
        end
        if to then
            local np = self:nodePose(id)
            local lx, lz = math.sin(np.yaw), math.cos(np.yaw)
            if (to.x - n.x) * lx + (to.z - n.z) * lz < ahead then
                return nil
            end
            if not to.anyHeading and math.sin(to.yaw) * lx + math.cos(to.yaw) * lz < 0 then
                return nil                  -- it would have to turn round to face the goal's heading
            end
        end
        local c = flood:costAt(n.x, n.z)
        if c and near and not near[id] then
            c = c + penalty
        end
        return c and c + extra
    end
end

--- road nodes to get onto towards `target`, fastest (field + road) first, at most entryTries of them, at least
--- entrySpacing m apart
function UnloaderNavigator:entriesByTime(target, fieldCost)
    local net, road = self.network, self.network:costsTo(target)
    local all = {}
    for _, id in ipairs(self.candidates) do
        if road[id] and road[id] < math.huge then
            local c = fieldCost(id)
            if c then
                table.insert(all, { id = id, time = c + road[id] })
            end
        end
    end
    table.sort(all, function(a, b) return a.time < b.time end)
    local chosen = {}
    for _, e in ipairs(all) do
        local n, apart = net:getNode(e.id), true
        for _, o in ipairs(chosen) do
            local m = net:getNode(o)
            if (n.x - m.x) ^ 2 + (n.z - m.z) ^ 2 < self.entrySpacing ^ 2 then
                apart = false
                break
            end
        end
        if apart then
            table.insert(chosen, e.id)
            if #chosen >= self.entryTries then
                break
            end
        end
    end
    return chosen
end

--- the goal turned to the heading that suits arriving from `from` (only for goals with anyHeading)
local function facing(goal, fromYaw)
    if not goal.anyHeading or math.cos(goal.yaw - fromYaw) >= 0 then
        return goal
    end
    return { x = goal.x, z = goal.z, yaw = goal.yaw + math.pi, anyHeading = true }
end

--- the field and the strip, not the road: a way across the field stays off the lanes
function UnloaderNavigator:fieldOnly()
    local drivable, isOnField = self:drivable(), self.isOnFieldOrStrip
    if isOnField == nil then
        return drivable
    end
    return function(x, z)
        return isOnField(x, z) and drivable(x, z)
    end
end

function UnloaderNavigator:fieldLeg(fromPose, goalPose, flood, drivable)
    if flood and drivable then
        flood = nil                 -- planned on other ground than the flood
    end
    local path = FieldPathPlanner.plan(poseOf(fromPose), goalPose, drivable or self:drivable(),
            { turningRadius = self.turningRadius, width = self.width, speed = self.fieldSpeed, bounds = self.bounds,
              cellSize = self.cellSize, flood = flood })
    if path == nil then
        return nil
    end
    local leg = PathFollower.new(path, { speed = self.fieldSpeed })
    leg.kind, leg.path = "field", path
    return leg
end

function UnloaderNavigator:roadLeg(from, to)
    local route = self.network:route(from, to)
    if route == nil then
        return nil
    end
    local leg = RoadDriver.new(route, self.road)
    leg.kind, leg.route = "road", route
    return leg
end

---@return table|nil legs
function UnloaderNavigator:tripToSilo(pose)
    local net = self.network
    local bay = self.siloTargets[self.nextBay]
    local start = self:roadNode(pose)
    if start then
        local leg = self:roadLeg(start, bay)
        if leg then
            self.nextBay = self.nextBay % #self.siloTargets + 1
        end
        return leg and { leg } or nil
    end
    local flood = self:flood(pose)
    local entry, field
    for _, ahead in ipairs(self.aheads) do
        for _, id in ipairs(self:entriesByTime(self.siloTargets, self:fieldCost(flood, pose, nil, ahead))) do
            field = self:fieldLeg(pose, self:nodePose(id), flood)
            if field then
                entry = id
                break
            end
        end
        if field then
            break
        end
    end
    local road = field and self:roadLeg(entry, bay)
    if road == nil then
        return nil
    end
    self.nextBay = self.nextBay % #self.siloTargets + 1
    return { field, road }
end

---@param goal table {x, z, yaw, anyHeading} on the field or in the strip (anyHeading: e.g. a waiting spot, it may
---       face either way along yaw)
---@return table|nil legs
function UnloaderNavigator:tripTo(pose, goal)
    local net = self.network
    local floodGoal = self:flood(goal)
    local start = self:roadNode(pose)
    if start then
        local road, field = self:leaveRoad(start, goal, floodGoal)
        return field and { road, field } or nil
    end
    -- across the field, or over the road (onto it in either direction, off it where the way to the goal is
    -- shortest): every way is estimated, then they are tried fastest first until a curve fits (across the field
    -- it may not be able to turn round in the strip; onto a lane the nearest node may be too close for a curve)
    local floodStart = self:flood(pose)
    local options = {}
    local fieldTime = floodStart:costAt(goal.x, goal.z)
    if fieldTime then
        table.insert(options, { time = fieldTime })
    end
    local seen = {}
    for _, nearLane in ipairs({ true, false }) do
        for _, ahead in ipairs(self.aheads) do
            local startCost = self:fieldCost(floodStart, pose, nil, ahead)
            local entry, entryTime
            for _, id in ipairs(self.candidates) do
                if self.isNearLane == nil or (self.isNearLane[id] == true) == nearLane then
                    local c = startCost(id)
                    if c and (entryTime == nil or c < entryTime) then
                        entry, entryTime = id, c
                    end
                end
            end
            if entry and not seen[entry] then
                seen[entry] = true
                local exit, total = net:bestExit(entry, self:fieldCost(floodGoal, nil, goal), self.candidates)
                if exit then
                    table.insert(options, { entry = entry, time = entryTime + total })
                end
            end
        end
    end
    table.sort(options, function(a, b) return a.time < b.time end)
    local yaw = pose.yaw or math.atan2(pose.dirX, pose.dirZ)
    for _, o in ipairs(options) do
        if o.entry == nil then
            local leg = self:fieldLeg(pose, facing(goal, yaw), floodStart, self:fieldOnly())
            if leg == nil and goal.anyHeading then
                leg = self:fieldLeg(pose, facing(goal, yaw + math.pi), floodStart, self:fieldOnly())
            end
            if leg then
                return { leg }
            end
        else
            local toRoad = self:fieldLeg(pose, self:nodePose(o.entry), floodStart)
            local road, fromRoad
            if toRoad then
                road, fromRoad = self:leaveRoad(o.entry, goal, floodGoal)
            end
            if fromRoad then
                return { toRoad, road, fromRoad }
            end
        end
    end
    return nil
end
--- from a road node to the goal: off the road where the way is shortest and a curve to the goal fits
---@return table|nil roadLeg, table|nil fieldLeg
function UnloaderNavigator:leaveRoad(start, goal, floodGoal)
    for _, ahead in ipairs(self.aheads) do
        local exit = self.network:bestExit(start, self:fieldCost(floodGoal, nil, goal, ahead), self.candidates)
        if exit then
            local exitPose = self:nodePose(exit)
            local field = self:fieldLeg(exitPose, facing(goal, exitPose.yaw), floodGoal)
            local road = field and self:roadLeg(start, exit)
            if road then
                return road, field
            end
        end
    end
    return nil
end
function UnloaderNavigator:eta(pose, goal)
    local d = math.sqrt((goal.x - pose.x) ^ 2 + (goal.z - pose.z) ^ 2) * self.etaDetour
    local onField = pose.x >= self.bounds.minX and pose.x <= self.bounds.maxX
            and pose.z >= self.bounds.minZ and pose.z <= self.bounds.maxZ
    return d / (onField and self.fieldSpeed or self.roadSpeed)
end
