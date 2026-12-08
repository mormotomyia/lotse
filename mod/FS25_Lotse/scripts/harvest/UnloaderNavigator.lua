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
                      The flood knows no headings: if no curve fits to its quickest entries (e.g. they are behind
                      it in a cut too narrow to turn round in), once more with a flood that cannot go behind it.
                      In a cut one unloader wide that ends (at the chopper) there is no way forward and no room to
                      turn: it backs straight out of it first (backOutOfNarrow, decided by the user 2026-12-06).
  tripTo(pose, goal)  on the road (e.g. at the silo): leave the road where the way to the goal is shortest
                      (RoadNetwork.bestExit with a flood from the goal), then across the field to the goal.
                      On the field: across the field (staying off the lanes), or onto the road on either lane and
                      off it near the goal, whichever is faster (in the 5 m strip it cannot turn round).
  eta(pose, goal)     a quick estimate in seconds (straight line, road or field speed), for FieldLogistics.

Turning round (decided by the user: the road in both directions, never a round of the field only to change
direction, never along a lane the wrong way): the ways above only drive forward. If the best of them is slower than
an estimate without turning by more than turnSlack (to the goal: straight line * etaDetour at field speed; to the
silo: onto the road within 60 m, either lane), turning manoeuvres are tried first: 3-point turns (forward with full
lock, back with full lock to the other side) and backing round, on whatever ground is drivable there (strip, road,
harvested field), at turnSpeed; the fastest way wins. A field leg uses the road (beyond the strip) only within
nearRoad of where it starts or ends, and against the direction of a lane (crossing it, turning on it) only at
turnSpeed. Before it gets onto the road a field leg waits while a vehicle on the road comes towards that point
(mergeBehind) or is just beyond it on its lane (mergeAhead). A request that failed is answered nil for the next
failSkip identical ones (planning costs frame time).

An unloader that stands in the crop (e.g. its turn at the end of a row went wrong) may leave it within
escapeRadius by the shortest way; without that it would find no way at all.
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
    escapeRadius = 20,          -- m, an unloader standing in crop may leave it this far through the crop
    startClearance = 2.5,       -- m kept between where it stands and a shrunk obstacle (its half width + margin)
    reverseSpeed = 1.5,         -- m/s backing up (reverseTo)
    trailer = false,            -- it pulls a trailer: it backs up only straight (turnManeuvers)
    trailerMaxReverse = 15,     -- m it backs up at most to turn round with a trailer ...
    trailerReverseStep = 5,     -- ... tried in these steps
    tractorTurningRadius = nil, -- m, the tractor's own (backing a trailer it steers this hard; nil: turningRadius)
    trailerOffset = 7.5,        -- m from the tractor's rear axle back to its trailer's axle (hitch + drawbar)
    hitchOffset = 1.5,          -- m, the trailer's hitch behind the tractor's rear axle ...
    drawbarLength = 6,          -- ... and its axle behind the hitch
    trailerArcRadius = 10,      -- m, the quarter circle the trailer backs round to turn the rig
    trailerArcStraight = 4,     -- m it backs on straight after it (the rig straightens out)
    backInDistances = { 12, 20, 30 }, -- m past a place it cannot reach forwards, then back in (with a trailer)
    maxTripOptions = 3,         -- tripTo tries only the fastest of its ways (across the field, over the road)
    -- turning round (decided by the user: never a round of the field only to change direction)
    turnSpeed = 1.0,            -- m/s while turning round (on the road it crosses the lanes, never drives along them)
    turnSlack = 30,             -- s: a way slower than the estimate without turning by more than this: turn round
    turnTries = 3,              -- turning manoeuvres planned on from (the best fitting ones that fit the ground)
    nearRoad = 40,              -- m: a field leg uses the road band only this close to where it gets on or off
    mergeDistance = 12,         -- m before it gets onto the road it waits for vehicles coming on the road ...
    mergeBehind = 40,           -- ... up to this far before the entry point ...
    mergeAhead = 15,            -- ... or this close beyond it on its lane
    failSkip = 3,               -- a request that failed: the next this many identical ones fail without planning
    turnTime = 40,              -- s, estimate for turning round after leaving the road (a 3-point turn)
    spotSlack = 20,             -- m along the field edge a waiting spot (anyHeading) may be missed by (half, then all)
    detourFactor = 2,           -- a way off the field and more than this times the straight line is a detour
    narrowHalfWidth = 4.5,      -- m: a stretch of a way is narrow (one unloader wide) where neither side is drivable
                                -- this far out (NarrowPassages: one direction at a time)
    backOutBeyond = 12,         -- m it backs on beyond the end of a narrow stretch (room to turn), see backOutOfNarrow
    backOutMax = 400,           -- m at most it backs out of one
}

--- is the unloader's place (its width) on ground it may drive on?
function UnloaderNavigator:standsFree(pose)
    local fx, fz = pose.dirX or math.sin(pose.yaw), pose.dirZ or math.cos(pose.yaw)
    for _, side in ipairs({ -1.5, 0, 1.5 }) do
        if not self.isDrivable(pose.x + fz * side, pose.z - fx * side) then
            return false
        end
    end
    return true
end

--- runs fn with the escape from the crop allowed if the unloader stands in it
function UnloaderNavigator:escaping(pose, fn)
    -- where it stands: an obstacle too close to it is shrunk, so it can always leave (see drivable)
    self.from = { x = pose.x, z = pose.z }
    if self:standsFree(pose) then
        local a, b = fn()
        self.from = nil
        return a, b
    end
    self.escape = { x = pose.x, z = pose.z }
    local a, b = fn()
    self.escape, self.from = nil, nil
    return a, b
end

---@param params table network (RoadNetwork), siloTargets ({node, ...}), candidates (ring node ids), isNearLane
---       (set of node ids), isDrivable(x, z) (field, strip and road), isOnFieldOrStrip(x, z) (optional: a way
---       across the field stays there), isOnField(x, z) (optional: field and strip, not the car park; only a way
---       from there can be a detour), bounds {minX, minZ, maxX, maxZ}, road (RoadDriver params), plus DEFAULTS
function UnloaderNavigator.new(params)
    local self = setmetatable({}, UnloaderNavigator)
    for k, v in pairs(UnloaderNavigator.DEFAULTS) do self[k] = v end
    for k, v in pairs(params) do self[k] = v end
    self.obstacles = {}
    self.nextBay = 1
    return self
end

--- circles {x, z, r, id} to keep clear of when planning across the field; the one with id == ownId (the
--- unloader that plans) is skipped
function UnloaderNavigator:setObstacles(obstacles, ownId)
    self.obstacles, self.ownId = obstacles or {}, ownId
end

function UnloaderNavigator:drivable()
    local isDrivable, escape, ownId = self.isDrivable, self.escape, self.ownId
    local obstacles = self.obstacles
    local from = self.from
    if ownId ~= nil or from ~= nil then
        obstacles = {}
        for _, o in ipairs(self.obstacles) do
            if o.id == nil or o.id ~= ownId then
                if from then
                    -- one whose circle (with its own half width) covers where it stands is shrunk so that it can
                    -- leave (measured, v58: 7.9 m from its standing chopper every plan failed, 26 times)
                    local d = math.sqrt((o.x - from.x) ^ 2 + (o.z - from.z) ^ 2) - self.startClearance
                    if d < o.r then
                        o = d >= 0.5 and { x = o.x, z = o.z, r = d, id = o.id } or nil
                    end
                end
                if o then
                    table.insert(obstacles, o)
                end
            end
        end
    end
    -- the obstacles in a grid: a point only checks the circles of its cell (a parked unloader is several circles)
    local cell, grid = 8, {}
    local floor = math.floor
    for _, o in ipairs(obstacles) do
        for ix = floor((o.x - o.r) / cell), floor((o.x + o.r) / cell) do
            for iz = floor((o.z - o.r) / cell), floor((o.z + o.r) / cell) do
                local key = (ix + 50000) * 100000 + iz + 50000
                grid[key] = grid[key] or {}
                table.insert(grid[key], o)
            end
        end
    end
    return function(x, z)
        if not isDrivable(x, z) then
            -- standing in the crop: it may leave it within escapeRadius of where it is
            if escape == nil or (x - escape.x) ^ 2 + (z - escape.z) ^ 2 > self.escapeRadius ^ 2 then
                return false
            end
        end
        local near = grid[(floor(x / cell) + 50000) * 100000 + floor(z / cell) + 50000]
        if near then
            for _, o in ipairs(near) do
                if (x - o.x) ^ 2 + (z - o.z) ^ 2 < o.r * o.r then
                    return false
                end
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

--- a flood over the drivable ground from `from`; the last one over the default ground is reused while the
--- obstacles stay the same (several goals tried from the same place: planning costs frame time)
function UnloaderNavigator:flood(from, drivable)
    local memos = self.floodMemos or {}
    if drivable == nil then
        for _, memo in ipairs(memos) do
            if memo.x == from.x and memo.z == from.z and memo.obstacles == self.obstacles
                    and memo.ownId == self.ownId and memo.escape == self.escape then
                return memo.flood
            end
        end
    end
    local flood = FieldPathPlanner.flood({ x = from.x, z = from.z }, drivable or self:drivable(),
            { bounds = self.bounds, speed = self.fieldSpeed, cellSize = self.cellSize })
    if drivable == nil then
        table.insert(memos, 1, { x = from.x, z = from.z, obstacles = self.obstacles, ownId = self.ownId,
                                 escape = self.escape, flood = flood })
        memos[5] = nil                      -- the last four
        self.floodMemos = memos
    end
    return flood
end

--- a leg that backs up from pose to goal (both facing forward), over drivable ground, or nil: planned as the
--- forward way of the vehicle turned round, then driven in reverse
function UnloaderNavigator:reverseTo(pose, goal)
    local yaw = pose.yaw or math.atan2(pose.dirX, pose.dirZ)
    local path = FieldPathPlanner.plan({ x = pose.x, z = pose.z, yaw = yaw + math.pi },
            { x = goal.x, z = goal.z, yaw = goal.yaw + math.pi }, self:drivable(),
            { turningRadius = self.turningRadius, width = self.width, speed = self.reverseSpeed, bounds = self.bounds,
              cellSize = self.cellSize })
    if path == nil then
        return nil
    end
    for _, p in ipairs(path) do
        p.forward = false
        p.yaw = p.yaw + math.pi
    end
    local leg = PathFollower.new(path, { speed = self.reverseSpeed, maxReverseSpeed = self.reverseSpeed })
    leg.kind, leg.path = "field", path
    return leg
end

--- can it get from pose to goal at all (field, strip and road)? One flood from pose, reused for the next calls.
--- On the road (e.g. at the silo) always true: it may leave the road anywhere, the planner decides.
function UnloaderNavigator:reachable(pose, goal)
    local b = self.bounds
    if pose.x < b.minX or pose.x > b.maxX or pose.z < b.minZ or pose.z > b.maxZ or self:roadNode(pose) then
        return true
    end
    return self:escaping(pose, function()
        return self:flood(pose):costAt(goal.x, goal.z) ~= nil
    end)
end

--- drivable, but not in a box 2R deep and 6R wide behind the pose (from 1 m behind it): a flood over it leaves
--- forward (where there is no room to turn round, e.g. in a double cut, it cannot get round the box)
function UnloaderNavigator:forwardDrivable(pose)
    local drivable, r = self:drivable(), self.turningRadius
    local fx, fz = pose.dirX or math.sin(pose.yaw), pose.dirZ or math.cos(pose.yaw)
    return function(x, z)
        local dx, dz = x - pose.x, z - pose.z
        local back = -(dx * fx + dz * fz)
        if back >= 1 and back <= 2 * r and math.abs(dx * fz - dz * fx) <= 3 * r then
            return false
        end
        return drivable(x, z)
    end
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
            local before = (to.x - n.x) * lx + (to.z - n.z) * lz
            if not to.anyHeading and math.sin(to.yaw) * lx + math.cos(to.yaw) * lz < 0 then
                -- the goal faces against the lane: off it beyond the goal, turn round, back to the goal
                if before > -ahead then
                    return nil
                end
                extra = self.turnTime
            elseif before < ahead then
                return nil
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

--- `drivable`, but the road (beyond the strip) only within nearRoad of where the leg starts or ends: a way across
--- the field never drives along the lanes (that would be against the direction of one of them)
function UnloaderNavigator:offTheLanes(drivable, a, b)
    local isOnField, r2 = self.isOnFieldOrStrip, self.nearRoad * self.nearRoad
    if isOnField == nil then
        return drivable
    end
    return function(x, z)
        if not drivable(x, z) then
            return false
        end
        return isOnField(x, z) or (x - a.x) ^ 2 + (z - a.z) ^ 2 <= r2 or (x - b.x) ^ 2 + (z - b.z) ^ 2 <= r2
    end
end

--- the direction of the lane at (x, z) (a lane node within onRoadDistance), nil off the road
function UnloaderNavigator:laneDirectionAt(x, z)
    local net = self.network
    if self.laneGrid == nil then
        self.laneGrid = {}
        for id, n in pairs(net.nodes) do
            local k = math.floor(n.x / 5) * 100000 + math.floor(n.z / 5)
            self.laneGrid[k] = self.laneGrid[k] or {}
            table.insert(self.laneGrid[k], id)
        end
    end
    local best, bestD = nil, self.onRoadDistance ^ 2
    local cx, cz = math.floor(x / 5), math.floor(z / 5)
    for ix = cx - 1, cx + 1 do
        for iz = cz - 1, cz + 1 do
            for _, id in ipairs(self.laneGrid[ix * 100000 + iz] or {}) do
                local n = net.nodes[id]
                local d = (n.x - x) ^ 2 + (n.z - z) ^ 2
                if d < bestD then
                    best, bestD = id, d
                end
            end
        end
    end
    if best == nil then
        return nil
    end
    local np = self:nodePose(best)
    return math.sin(np.yaw), math.cos(np.yaw)
end

--- on the road against the direction of a lane (crossing it, turning round on it) only at turnSpeed
function UnloaderNavigator:slowAgainstTheLanes(path)
    local isOnField = self.isOnFieldOrStrip
    for _, p in ipairs(path) do
        if isOnField == nil or not isOnField(p.x, p.z) then
            local lx, lz = self:laneDirectionAt(p.x, p.z)
            local sign = p.forward == false and -1 or 1
            if lx and sign * (math.sin(p.yaw) * lx + math.cos(p.yaw) * lz) < -0.5 then
                p.maxSpeed = math.min(p.maxSpeed or math.huge, self.turnSpeed)
            end
        end
    end
end

---@param entryNode number|nil the road node the leg ends at: before getting on it waits for traffic on the road
function UnloaderNavigator:fieldLeg(fromPose, goalPose, flood, drivable, entryNode)
    local ground = self:offTheLanes(drivable or self:drivable(), fromPose, goalPose)
    if drivable then
        flood = nil                 -- planned on other ground than the flood
    end
    -- (off the lanes the flood over field, strip and road is only a hint: every curve is checked on `ground`)
    local path = FieldPathPlanner.plan(poseOf(fromPose), goalPose, ground,
            { turningRadius = self.turningRadius, width = self.width, speed = self.fieldSpeed, bounds = self.bounds,
              cellSize = self.cellSize, flood = flood })
    if path == nil then
        return nil
    end
    self:slowAgainstTheLanes(path)
    local leg = PathFollower.new(path, { speed = self.fieldSpeed })
    leg.kind, leg.path = "field", path
    local narrow = self:narrowStretches(path)
    leg.narrow = #narrow > 0 and narrow or nil
    if entryNode then
        self:mergeBeforeRoad(leg, entryNode)
    end
    return leg
end

--- the stretches of a path only one unloader wide (neither side drivable narrowHalfWidth out, without obstacles):
--- { from, to (indices), cells = { [NarrowPassages.key] = {dx, dz} } (the direction it is driven there) }
function UnloaderNavigator:narrowStretches(path)
    local isDrivable, w = self.isDrivable, self.narrowHalfWidth
    local list, cur = {}, nil
    for i, p in ipairs(path) do
        local fx, fz = math.sin(p.yaw), math.cos(p.yaw)
        if not isDrivable(p.x + fz * w, p.z - fx * w) and not isDrivable(p.x - fz * w, p.z + fx * w) then
            if cur == nil then
                cur = { from = i, to = i, cells = {} }
                table.insert(list, cur)
            end
            cur.to = i
            -- every cell within half a cell of the point: two ways through the same lane share cells even on both
            -- sides of a cell border
            local sign, h = p.forward == false and -1 or 1, NarrowPassages.cellSize / 2
            for _, o in ipairs({ { -h, -h }, { -h, h }, { h, -h }, { h, h } }) do
                cur.cells[NarrowPassages.key(p.x + o[1], p.z + o[2])] = { dx = fx * sign, dz = fz * sign }
            end
        else
            cur = nil
        end
    end
    return list
end

--- the leg waits mergeDistance before its end (on the road node `node`) while a vehicle on the road comes towards
--- that point within mergeBehind, or one is on its lane within mergeAhead beyond it
function UnloaderNavigator:mergeBeforeRoad(leg, node)
    local np = self:nodePose(node)
    local lx, lz = math.sin(np.yaw), math.cos(np.yaw)
    local e = leg.path[#leg.path]
    local update = leg.update
    local nav = self
    function leg:update(pose, traffic)
        local cmd = update(self, pose, traffic)
        local toEnd = math.sqrt((e.x - pose.x) ^ 2 + (e.z - pose.z) ^ 2)
        if cmd.speed <= 0 or toEnd > nav.mergeDistance or traffic == nil then
            return cmd
        end
        for _, o in ipairs(traffic) do
            local speed = math.abs(o.speed or 0)
            local dx, dz = e.x - o.x, e.z - o.z
            local d = math.sqrt(dx * dx + dz * dz)
            local ox, oz = o.dirX or 0, o.dirZ or 0
            -- on the road: along the lanes, within both lanes of the entry point
            local onRoad = math.abs(ox * lx + oz * lz) > 0.7 and math.abs(dx * lz - dz * lx) <= 6
            local coming = onRoad and speed > 0.5 and d <= nav.mergeBehind and dx * ox + dz * oz > 0
            local along = -(dx * lx + dz * lz)                  -- o beyond the entry point along the lane
            local ahead = along > -1 and along <= nav.mergeAhead and math.abs(dx * lz - dz * lx) < 2.5
                    and ox * lx + oz * lz > 0.7
            if coming or ahead then
                local c = {}
                for k, v in pairs(cmd) do c[k] = v end
                c.speed = 0
                return c
            end
        end
        return cmd
    end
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

---------------------------------------------------------------------------------------------------------------------
-- turning round
---------------------------------------------------------------------------------------------------------------------

local function polylineLength(pts)
    local len = 0
    for i = 2, #pts do
        len = len + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].z - pts[i - 1].z) ^ 2)
    end
    return len
end

--- seconds a trip takes: road legs at roadSpeed, turning at turnSpeed, the rest at fieldSpeed
function UnloaderNavigator:tripTime(legs)
    local t = 0
    for _, leg in ipairs(legs) do
        if leg.kind == "road" then
            t = t + polylineLength(leg.route) / self.roadSpeed
        else
            local pts = leg.path or leg.trailerPath     -- a trailer backed round a bend (TrailerReverser.leg)
            t = t + (pts.length or polylineLength(pts)) / ((leg.turning or leg.trailerPath) and self.turnSpeed or self.fieldSpeed)
        end
    end
    return t
end

--- is the vehicle's place at (x, z, yaw) on `drivable` ground: its width and the front of the tractor
local function placeFree(drivable, x, z, yaw, halfWidth)
    local fx, fz = math.sin(yaw), math.cos(yaw)
    for _, side in ipairs({ -halfWidth, 0, halfWidth }) do
        if not drivable(x + fz * side, z - fx * side) then
            return false
        end
    end
    return drivable(x + fx * 3, z + fz * 3)
end

--- turning manoeuvres from pose: 3-point turns (forward with full lock to one side, back with full lock to the
--- other) and backing round, each checked on the drivable ground (strip, road, harvested field). The ones whose
--- end heading fits `towards` (a unit vector) best first.
---@return table array of { leg (PathFollower, kind "field", turning = true), endPose {x, z, yaw}, time }
--- the trailer's quarter circles back to either side (with a trailer): { leg, endPose, time, fit }
function UnloaderNavigator:trailerArcs(pose, drivable, halfWidth, towards)
    local start = poseOf(pose)
    local tr = pose.trailer
    local tx, tz, tyaw
    if tr then
        tx, tz, tyaw = tr.x, tr.z, tr.yaw or math.atan2(tr.dirX, tr.dirZ)
    else
        tx, tz, tyaw = start.x - math.sin(start.yaw) * self.trailerOffset,
                start.z - math.cos(start.yaw) * self.trailerOffset, start.yaw
    end
    local R, list = self.trailerArcRadius, {}
    for _, side in ipairs({ 1, -1 }) do
        -- in its direction of travel (backwards) the trailer turns to `side`; its heading turns the other way
        local path, ok = { { x = tx, z = tz } }, true
        local x, z, yaw = tx, tz, tyaw
        local n = 30
        local ds = (math.pi / 2) * R / n
        for _ = 1, n + math.ceil(self.trailerArcStraight / ds) do
            local turning = #path <= n
            local travel = yaw + math.pi
            x, z = x + math.sin(travel) * ds, z + math.cos(travel) * ds
            if turning then
                yaw = yaw - side * ds / R
            end
            local ax, az = x + math.sin(yaw) * self.trailerOffset, z + math.cos(yaw) * self.trailerOffset
            if not placeFree(drivable, x, z, yaw, halfWidth) or not placeFree(drivable, ax, az, yaw, halfWidth) then
                ok = false
                break
            end
            table.insert(path, { x = x, z = z })
        end
        if ok then
            local leg = TrailerReverser.leg(path, { hitchOffset = self.hitchOffset, drawbarLength = self.drawbarLength,
                                                    minTurningRadius = self.tractorTurningRadius or self.turningRadius })
            local endPose = { x = x + math.sin(yaw) * self.trailerOffset, z = z + math.cos(yaw) * self.trailerOffset,
                              yaw = yaw }
            local fit = towards and (math.sin(yaw) * towards.x + math.cos(yaw) * towards.z) or 0
            table.insert(list, { leg = leg, endPose = endPose, time = polylineLength(path) / self.reverseSpeed,
                                 fit = fit })
        end
    end
    return list
end

function UnloaderNavigator:turnManeuvers(pose, towards)
    local R, rad = self.turningRadius, math.rad
    local defs = {}
    if self.trailer then
        -- with a trailer it backs up only straight (on an arc the trailer jackknifes, measured v68), at most
        -- trailerMaxReverse m: the way on from there turns forwards
        for d = self.trailerReverseStep, self.trailerMaxReverse + 1e-9, self.trailerReverseStep do
            table.insert(defs, { { -1, 0, d } })
        end
    else
        for _, s in ipairs({ 1, -1 }) do
            for _, a in ipairs({ { 90, 90 }, { 60, 60 }, { 45, 90 }, { 90, 45 }, { 60, 120 }, { 120, 60 } }) do
                table.insert(defs, { { 1, s / R, rad(a[1]) }, { -1, -s / R, rad(a[2]) } })
            end
            for _, a in ipairs({ 90, 135, 180 }) do
                table.insert(defs, { { -1, s / R, rad(a) } })
            end
        end
    end
    local drivable = self:drivable()
    local halfWidth = self.width / 2 + 0.25
    local start = poseOf(pose)
    local list = {}
    for _, def in ipairs(defs) do
        local x, z, yaw = start.x, start.z, start.yaw
        local path, ok, step = { { x = x, z = z, yaw = yaw, forward = def[1][1] > 0, maxSpeed = self.turnSpeed } }, true, 0.25
        for _, seg in ipairs(def) do
            local dir, curvature, angle = seg[1], seg[2], seg[3]
            -- a straight segment: `angle` is its length
            local length = curvature == 0 and angle or angle / math.abs(curvature)
            local n = math.ceil(length / step)
            local ds = length / n
            for _ = 1, n do
                x, z = x + dir * math.sin(yaw) * ds, z + dir * math.cos(yaw) * ds
                yaw = yaw + dir * curvature * ds
                if not placeFree(drivable, x, z, yaw, halfWidth) then
                    ok = false
                    break
                end
                table.insert(path, { x = x, z = z, yaw = yaw, forward = dir > 0, maxSpeed = self.turnSpeed })
            end
            if not ok then
                break
            end
        end
        if ok then
            path.length = polylineLength(path)
            local leg = PathFollower.new(path, { speed = self.turnSpeed, maxReverseSpeed = self.turnSpeed })
            leg.kind, leg.path, leg.turning = "field", path, true
            local fit = towards and (math.sin(yaw) * towards.x + math.cos(yaw) * towards.z) or 0
            table.insert(list, { leg = leg, endPose = { x = x, z = z, yaw = yaw }, time = path.length / self.turnSpeed,
                                 fit = fit })
        end
    end
    if self.trailer then
        -- the trailer backs round a quarter circle to either side (TrailerReverser), as a driver turns a rig in a
        -- gateway; the tractor ends up trailerOffset ahead of the trailer on its new heading
        for _, m in ipairs(self:trailerArcs(pose, drivable, halfWidth, towards)) do
            table.insert(list, m)
        end
    end
    table.sort(list, function(a, b) return a.fit > b.fit end)
    return list
end

--- does the way drive more than half way round the field on the road? (the signed angle round the middle of the
--- field's surroundings, `bounds`, summed over the road points within them; the road to the silo does not count)
function UnloaderNavigator:roundsTheField(legs)
    local b = self.bounds
    if b == nil or legs == nil then
        return false
    end
    local cx, cz = (b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2
    local sum, last = 0, nil
    for _, leg in ipairs(legs) do
        if leg.kind == "road" then
            for _, p in ipairs(leg.route) do
                if p.x >= b.minX and p.x <= b.maxX and p.z >= b.minZ and p.z <= b.maxZ then
                    local a = math.atan2(p.z - cz, p.x - cx)
                    if last then
                        local d = a - last
                        if d > math.pi then d = d - 2 * math.pi elseif d < -math.pi then d = d + 2 * math.pi end
                        sum = sum + d
                    end
                    last = a
                else
                    last = nil
                end
            end
        end
    end
    return math.abs(sum) > math.pi
end

--- the way from pose by plan(p) -> legs; if it is slower than `bound` + turnSlack, goes more than half way round
--- the field (decided by the user: never a round of the field only to change direction) or there is none: also by
--- turning round first (turnTries manoeuvres). A way round the field only if there is no other, else the fastest.
function UnloaderNavigator:withTurning(pose, plan, bound, towards)
    local best = plan(pose)
    local bestTime = best and self:tripTime(best) or math.huge
    local bestRounds = self:roundsTheField(best)
    if best and bestTime <= bound + self.turnSlack and not bestRounds then
        return best
    end
    local tried = 0
    for _, m in ipairs(self:turnManeuvers(pose, towards)) do
        if tried >= self.turnTries then
            break
        end
        tried = tried + 1
        local rest = plan(m.endPose)
        if rest then
            local legs = { m.leg }
            for _, leg in ipairs(rest) do
                table.insert(legs, leg)
            end
            local time, rounds = m.time + self:tripTime(rest), self:roundsTheField(legs)
            if best == nil or (bestRounds and not rounds) or (rounds == bestRounds and time < bestTime) then
                best, bestTime, bestRounds = legs, time, rounds
            end
        end
    end
    if best == nil then
        -- no way forward and no room to turn round: in a cut one unloader wide it backs out of it (decided by the
        -- user, 2026-12-06: the full unloader backs out, the next one waits before the cut) and goes from there
        local out = self:backOutOfNarrow(pose)
        local rest = out and self:withTurning(out.endPose, plan, bound, towards)
        if rest then
            best = { out.leg }
            for _, leg in ipairs(rest) do
                table.insert(best, leg)
            end
            best.roundsTheField, best.detour = rest.roundsTheField, rest.detour
        end
    end
    return best
end

--- is (x, z, yaw) in a stretch only one unloader wide (neither side drivable narrowHalfWidth out)?
function UnloaderNavigator:isNarrow(x, z, yaw)
    local fx, fz, w = math.sin(yaw), math.cos(yaw), self.narrowHalfWidth
    return not self.isDrivable(x + fz * w, z - fx * w) and not self.isDrivable(x - fz * w, z + fx * w)
end

--- standing in a stretch only one unloader wide: a leg straight back out of it and backOutBeyond m further (room to
--- turn), as long as its place stays on drivable ground; nil if it is not in one or cannot get out backwards
---@return table|nil { leg (PathFollower, kind "field", narrow = its stretches), endPose {x, z, yaw} }
function UnloaderNavigator:backOutOfNarrow(pose)
    local start = poseOf(pose)
    local yaw = start.yaw
    if not self:isNarrow(start.x, start.z, yaw) then
        return nil
    end
    local drivable, halfWidth = self:drivable(), self.width / 2 + 0.25
    local fx, fz, step = math.sin(yaw), math.cos(yaw), 0.5
    local x, z = start.x, start.z
    local path = { { x = x, z = z, yaw = yaw, forward = false } }
    local beyond = nil
    for _ = 1, math.floor(self.backOutMax / step) do
        local nx, nz = x - fx * step, z - fz * step
        if not placeFree(drivable, nx, nz, yaw, halfWidth) or not drivable(nx - fx * 2, nz - fz * 2) then
            break
        end
        x, z = nx, nz
        table.insert(path, { x = x, z = z, yaw = yaw, forward = false })
        if beyond == nil and not self:isNarrow(x, z, yaw) then
            beyond = 0
        elseif beyond then
            beyond = beyond + step
            if beyond >= self.backOutBeyond then
                break
            end
        end
    end
    if beyond == nil then
        return nil                      -- still in it where it cannot go on backwards
    end
    path.length = polylineLength(path)
    local leg = PathFollower.new(path, { speed = self.reverseSpeed, maxReverseSpeed = self.reverseSpeed })
    leg.kind, leg.path = "field", path
    local narrow = self:narrowStretches(path)
    leg.narrow = #narrow > 0 and narrow or nil
    return { leg = leg, endPose = { x = x, z = z, yaw = yaw } }
end

---@return table|nil legs
function UnloaderNavigator:tripToSilo(pose)
    local key = string.format("%.0f,%.0f,%.0f>silo", pose.x, pose.z, math.deg(poseOf(pose).yaw))
    return self:marked(self:unlessFailedBefore(key, function()
        return self:escaping(pose, function() return self:planToSilo(pose) end)
    end))
end

--- to the silo, turning round first if that is much faster (e.g. on the road facing away from it)
function UnloaderNavigator:planToSilo(pose)
    local bay = self.siloTargets[self.nextBay]
    -- the estimate without turning: onto the road close by, either way
    local costs, bound, towards = self.network:costsTo(self.siloTargets), math.huge, nil
    for _, id in ipairs(self.candidates) do
        local n = self.network:getNode(id)
        local d = math.sqrt((n.x - pose.x) ^ 2 + (n.z - pose.z) ^ 2)
        if d <= 60 and costs[id] and costs[id] + d / self.fieldSpeed < bound then
            local np = self:nodePose(id)
            bound, towards = costs[id] + d / self.fieldSpeed, { x = math.sin(np.yaw), z = math.cos(np.yaw) }
        end
    end
    local legs = self:withTurning(pose, function(p) return self:planToSiloForward(p, bay) end, bound, towards)
    if legs then
        self.nextBay = self.nextBay % #self.siloTargets + 1
    end
    return legs
end

function UnloaderNavigator:planToSiloForward(pose, bay)
    local start = self:roadNode(pose)
    if start then
        local leg = self:roadLeg(start, bay)
        return leg and { leg } or nil
    end
    -- the flood knows no headings: its quickest entries may need a turn the unloader has no room for (in a cut);
    -- then once more with the entries it reaches leaving forward
    local entry, field
    for pass = 1, 2 do
        local flood = pass == 1 and self:flood(pose) or self:flood(pose, self:forwardDrivable(pose))
        for _, ahead in ipairs(self.aheads) do
            for _, id in ipairs(self:entriesByTime(self.siloTargets, self:fieldCost(flood, pose, nil, ahead))) do
                field = self:fieldLeg(pose, self:nodePose(id), flood, nil, id)
                if field then
                    entry = id
                    break
                end
            end
            if field then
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
    return { field, road }
end

---@param goal table {x, z, yaw, anyHeading} on the field or in the strip (anyHeading: e.g. a waiting spot, it may
---       face either way along yaw)
---@return table|nil legs
function UnloaderNavigator:tripTo(pose, goal, attempt)
    local key = string.format("%.0f,%.0f,%.0f>%.0f,%.0f", pose.x, pose.z, math.deg(poseOf(pose).yaw), goal.x, goal.z)
    return self:marked(self:unlessFailedBefore(key, function()
        return self:escaping(pose, function()
            local legs = self:planTo(pose, goal, attempt)
            if legs == nil and self.trailer and goal.yaw ~= nil then
                -- with a trailer: past the place and back in (decided by the user, 2026-12-07: reverse sensibly)
                legs = self:backingIn(pose, goal, function(p, g) return self:planTo(p, g, attempt) end)
            end
            return legs
        end)
    end), pose, goal)
end

--- the way to a place it cannot reach forwards (a rig with its trailer: wide turns): forwards to a point
--- backInDistances m further on along the place's heading, then the trailer backs straight in (TrailerReverser)
--- until the tractor is at the place. nil if none of them works. plan(pose, goal) -> legs
function UnloaderNavigator:backingIn(pose, goal, plan)
    local yaw = goal.yaw
    local fx, fz = math.sin(yaw), math.cos(yaw)
    -- the ground only: the place itself may be right beside a standing chopper (its pipe), whose planning circle
    -- reaches it (measured, v78: no back-in beside the chopper after its corner); the traffic keeps the gap there
    local drivable = self.isDrivable
    local halfWidth = self.width / 2 + 0.25
    for _, d in ipairs(self.backInDistances) do
        local ok = true
        for s = 0, d, 1 do
            if not placeFree(drivable, goal.x + fx * s, goal.z + fz * s, yaw, halfWidth) then
                ok = false
                break
            end
        end
        local past = { x = goal.x + fx * d, z = goal.z + fz * d, yaw = yaw }
        local legs = ok and plan(pose, past)
        if legs then
            local path = {}
            for s = 0, d, 1 do
                table.insert(path, { x = past.x - fx * (self.trailerOffset + s), z = past.z - fz * (self.trailerOffset + s) })
            end
            if path[#path] and math.abs(d % 1) > 1e-9 then
                table.insert(path, { x = goal.x - fx * self.trailerOffset, z = goal.z - fz * self.trailerOffset })
            end
            local leg = TrailerReverser.leg(path, { hitchOffset = self.hitchOffset, drawbarLength = self.drawbarLength,
                                                    minTurningRadius = self.tractorTurningRadius or self.turningRadius })
            local all = {}
            for _, l in ipairs(legs) do table.insert(all, l) end
            table.insert(all, leg)
            all.goal, all.roundsTheField, all.detour = legs.goal, legs.roundsTheField, legs.detour
            return all
        end
    end
    return nil
end

--- a detour (decided by the user: rather wait on harvested ground nearby): the way leaves the field for the road
--- and is more than detourFactor times as long as the straight line from `from` to `goal`
function UnloaderNavigator:isDetour(legs, from, goal)
    local length, road = 0, false
    for _, leg in ipairs(legs or {}) do
        local pts = leg.path or leg.route or leg.trailerPath or {}
        if leg.kind == "road" then
            road = true
        end
        for i = 2, #pts do
            length = length + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].z - pts[i - 1].z) ^ 2)
        end
    end
    local straight = math.sqrt((goal.x - from.x) ^ 2 + (goal.z - from.z) ^ 2)
    -- only a way from the field leaves it (isOnField; e.g. from the car park at the junction the road is the way)
    local fromField = self.isOnField == nil or self.isOnField(from.x, from.z)
    return fromField and road and length > self.detourFactor * straight
end

--- legs.roundsTheField: the way goes more than half way round the field (the caller may look for a better goal);
--- legs.detour: off the field and back to a goal nearby (isDetour)
function UnloaderNavigator:marked(legs, from, goal)
    if legs then
        legs.roundsTheField = self:roundsTheField(legs)
        legs.detour = goal ~= nil and self:isDetour(legs, from, goal)
    end
    return legs
end

--- planning costs frame time: a request that failed is answered nil for the next failSkip identical requests
function UnloaderNavigator:unlessFailedBefore(key, fn)
    self.failed = self.failed or {}
    local skip = self.failed[key]
    if skip and skip > 0 then
        self.failed[key] = skip - 1
        return nil
    end
    local legs = fn()
    self.failed[key] = legs == nil and self.failSkip or nil
    return legs
end

--- to the goal, turning round first if that is much faster than the way without (e.g. on the road, the goal
--- behind it)
function UnloaderNavigator:planTo(pose, goal, attempt)
    local d = math.sqrt((goal.x - pose.x) ^ 2 + (goal.z - pose.z) ^ 2)
    local bound = d * self.etaDetour / self.fieldSpeed
    local towards = d > 1e-6 and { x = (goal.x - pose.x) / d, z = (goal.z - pose.z) / d } or nil
    -- `attempt` tries the next ways from the same place; after turning round it is somewhere else: the best first
    return self:withTurning(pose, function(p) return self:planToForward(p, goal, p == pose and attempt or 1) end,
            bound, towards)
end

--- a field leg to the goal; a goal with anyHeading (a waiting spot, along the field edge) facing either way, and if
--- neither fits, up to spotSlack m along the edge from it (there it only waits: e.g. coming out of the cross lane it
--- cannot turn into the strip exactly in front of the lane)
function UnloaderNavigator:fieldLegTo(pose, goal, flood, drivable)
    local yaw = pose.yaw or math.atan2(pose.dirX, pose.dirZ)
    local leg = self:fieldLeg(pose, facing(goal, yaw), flood, drivable)
    if leg or not goal.anyHeading then
        return leg
    end
    leg = self:fieldLeg(pose, facing(goal, yaw + math.pi), flood, drivable)
    if leg then
        return leg
    end
    local gx, gz = math.sin(goal.yaw), math.cos(goal.yaw)
    for _, s in ipairs({ self.spotSlack / 2, -self.spotSlack / 2, self.spotSlack, -self.spotSlack }) do
        local shifted = { x = goal.x + gx * s, z = goal.z + gz * s, yaw = goal.yaw, anyHeading = true }
        for _, y in ipairs({ yaw, yaw + math.pi }) do
            leg = self:fieldLeg(pose, facing(shifted, y), flood, drivable)
            if leg then
                return leg
            end
        end
    end
    return nil
end

function UnloaderNavigator:planToForward(pose, goal, attempt)
    local net = self.network
    local floodGoal = self:flood(goal)
    local start = self:roadNode(pose)
    if start then
        local legs
        local road, field = self:leaveRoad(start, goal, floodGoal)
        if field then
            legs = { road }
            for _, leg in ipairs(field) do
                table.insert(legs, leg)
            end
        end
        -- off the road straight across the field (e.g. through the cross lane), if that is faster
        local floodStart = self:flood(pose)
        local fieldTime = floodStart:costAt(goal.x, goal.z)
        if fieldTime and (legs == nil or fieldTime < self:tripTime(legs)) then
            local leg = self:fieldLegTo(pose, goal, floodStart)
            if leg and (legs == nil or self:tripTime({ leg }) < self:tripTime(legs)) then
                return { leg }
            end
        end
        return legs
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
    -- the fastest few (planning costs frame time); a further attempt tries the next ones
    local tried = {}
    local first = #options > 0 and (((attempt or 1) - 1) * self.maxTripOptions) % #options or 0
    for k = 1, math.min(self.maxTripOptions, #options) do
        table.insert(tried, options[(first + k - 1) % #options + 1])
    end
    for _, o in ipairs(tried) do
        if o.entry == nil then
            local leg = self:fieldLegTo(pose, goal, floodStart, self:fieldOnly())
            if leg then
                return { leg }
            end
        else
            local toRoad = self:fieldLeg(pose, self:nodePose(o.entry), floodStart, nil, o.entry)
            local road, fromRoad
            if toRoad then
                road, fromRoad = self:leaveRoad(o.entry, goal, floodGoal)
            end
            if fromRoad then
                local legs = { toRoad, road }
                for _, leg in ipairs(fromRoad) do
                    table.insert(legs, leg)
                end
                return legs
            end
        end
    end
    return nil
end
--- field legs from fromPose to the goal: forward if a curve fits, else after turning round (turnTries manoeuvres)
---@return table|nil legs
function UnloaderNavigator:fieldLegs(fromPose, goal, flood)
    local yaw = poseOf(fromPose).yaw
    local leg = self:fieldLeg(fromPose, facing(goal, yaw), flood)
    if leg then
        return { leg }
    end
    local d = math.sqrt((goal.x - fromPose.x) ^ 2 + (goal.z - fromPose.z) ^ 2)
    local towards = d > 1e-6 and { x = (goal.x - fromPose.x) / d, z = (goal.z - fromPose.z) / d } or nil
    local tried = 0
    for _, m in ipairs(self:turnManeuvers(fromPose, towards)) do
        if tried >= self.turnTries then
            break
        end
        tried = tried + 1
        local rest = self:fieldLeg(m.endPose, facing(goal, m.endPose.yaw))
        if rest then
            return { m.leg, rest }
        end
    end
    return nil
end

--- from a road node to the goal: off the road where the way is shortest and a curve to the goal fits (turning
--- round after leaving the road if the goal faces against the lane)
---@return table|nil roadLeg, table|nil fieldLegs
function UnloaderNavigator:leaveRoad(start, goal, floodGoal)
    for _, ahead in ipairs(self.aheads) do
        local exit = self.network:bestExit(start, self:fieldCost(floodGoal, nil, goal, ahead), self.candidates)
        if exit then
            local field = self:fieldLegs(self:nodePose(exit), goal, floodGoal)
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
