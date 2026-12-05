--[[
FS25_Lotse - RoadNetwork
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A directed road graph like the AutoDrive network: nodes {x, z} and directed edges. A two-lane road is two lanes,
one per direction. Pure logic, no engine calls. tests/test_road_network.lua describes the behaviour.

Cost of an edge = driving time in seconds = length / speed, with
    speed = min(speed limit of the edge, curve limit),   curve limit = sqrt(lateralAcceleration / curvature).
The curvature of a lane point is its turning angle divided by the mean length of its two edges (exact for points
on a circle); an edge has the larger curvature of its two end points. Lane ends have curvature 0: a lane that
continues another one (e.g. a turn at a junction) takes its curvature from its own points. Acceleration and
braking are not part of the cost.

Route choice (the key requirement): an unloader on the field does not simply take the nearest road point. It
compares entering the road at EVERY node, in both directions:
    bestEntry(target, fieldCost)  = the node n with the smallest fieldCost(n) + costsTo(target)[n]
    bestExit(source, fieldCost)   = the node n with the smallest costsFrom(source)[n] + fieldCost(n)
fieldCost(node) -> seconds or nil (unreachable) is supplied by the caller: the time from the vehicle across the
field and the strip onto that node (bestEntry), or from that node to the goal on the field (bestExit). Getting
onto the far lane (the oncoming direction) means crossing the near lane: the caller simply returns a slightly
longer fieldCost for far-lane nodes (the extra way plus a margin for crossing). The road costs are computed once
per target / source with Dijkstra over the whole network and cached, so one choice is a single pass over the
nodes (or the given candidates).

Coordinates are world x, z (GIANTS: facing +z the left side is +x). Speeds in m/s, times in s, lengths in m.
]]

RoadNetwork = {}
RoadNetwork.__index = RoadNetwork

RoadNetwork.DEFAULTS = {
    speedLimit = 40 / 3.6,          -- m/s, default limit of an edge
    lateralAcceleration = 2.0,      -- m/s^2, tractor with a full trailer
}

local huge = math.huge
local sqrt = math.sqrt

function RoadNetwork.new(params)
    local self = setmetatable({}, RoadNetwork)
    self.p = {}
    for k, v in pairs(RoadNetwork.DEFAULTS) do self.p[k] = v end
    for k, v in pairs(params or {}) do self.p[k] = v end
    self.nodes = {}             -- id -> {x, z}
    self.edges = {}             -- id -> {from, to, length, speed, time}
    self.outEdges = {}          -- node id -> list of edges
    self.inEdges = {}           -- node id -> list of edges
    self.edgeByPair = {}        -- "from:to" -> edge
    self.dijkstraRuns = 0       -- how often costs were computed (they are cached)
    self:clearCache()
    return self
end

function RoadNetwork:clearCache()
    self.toCache, self.fromCache = {}, {}
end

---@return number node id
function RoadNetwork:addNode(x, z)
    local id = #self.nodes + 1
    self.nodes[id] = { x = x, z = z }
    self.outEdges[id], self.inEdges[id] = {}, {}
    self:clearCache()
    return id
end

function RoadNetwork:getNode(id)
    return self.nodes[id]
end

function RoadNetwork:getNodeCount()
    return #self.nodes
end

--- the node closest to (x, z): a linear scan, not meant for every frame
---@return number|nil id, number distance
function RoadNetwork:findNearestNode(x, z)
    local best, bestD2 = nil, huge
    for id, n in ipairs(self.nodes) do
        local d2 = (n.x - x) ^ 2 + (n.z - z) ^ 2
        if d2 < bestD2 then best, bestD2 = id, d2 end
    end
    return best, sqrt(bestD2)
end

--- directed edge (one lane) from -> to
---@param opts table|nil speedLimit (m/s), curvature (1/m, default 0)
---@return table edge {from, to, length, speed, time}
function RoadNetwork:addEdge(from, to, opts)
    opts = opts or {}
    local a, b = self.nodes[from], self.nodes[to]
    assert(a and b, "unknown node")
    local length = sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    local speed = opts.speedLimit or self.p.speedLimit
    local curvature = opts.curvature or 0
    if curvature > 1e-9 then
        speed = math.min(speed, sqrt(self.p.lateralAcceleration / curvature))
    end
    local edge = { from = from, to = to, length = length, speed = speed, time = length / speed }
    table.insert(self.edges, edge)
    table.insert(self.outEdges[from], edge)
    table.insert(self.inEdges[to], edge)
    self.edgeByPair[from .. ":" .. to] = edge
    self:clearCache()
    return edge
end

function RoadNetwork:getEdge(from, to)
    return self.edgeByPair[from .. ":" .. to]
end

--- curvature (1/m) at point i of a polyline: turning angle / mean length of the two adjacent segments
local function curvatureAt(pts, i, closed)
    local n = #pts
    local prev, nxt = pts[i - 1], pts[i + 1]
    if closed then
        prev, nxt = pts[(i - 2) % n + 1], pts[i % n + 1]
    end
    if not prev or not nxt then
        return 0
    end
    local p = pts[i]
    local ax, az = p.x - prev.x, p.z - prev.z
    local bx, bz = nxt.x - p.x, nxt.z - p.z
    local la, lb = sqrt(ax * ax + az * az), sqrt(bx * bx + bz * bz)
    if la < 1e-9 or lb < 1e-9 then
        return 0
    end
    local angle = math.abs(math.atan2(ax * bz - az * bx, ax * bx + az * bz))
    return angle / ((la + lb) / 2)
end

--- a lane: a polyline of points {x, z} (new nodes) or node ids (existing nodes, e.g. at a junction), connected
--- in order by edges whose speed includes the curve limit of the polyline
---@param opts table|nil speedLimit (m/s), closed (connect the last point to the first)
---@return table node ids along the lane
function RoadNetwork:addLane(points, opts)
    opts = opts or {}
    local ids, pts = {}, {}
    for i, p in ipairs(points) do
        if type(p) == "number" then
            ids[i] = p
        else
            ids[i] = self:addNode(p.x, p.z)
        end
        pts[i] = self.nodes[ids[i]]
    end
    local n = #ids
    local kappa = {}
    for i = 1, n do
        kappa[i] = curvatureAt(pts, i, opts.closed)
    end
    local last = opts.closed and n or n - 1
    for i = 1, last do
        local j = i % n + 1
        self:addEdge(ids[i], ids[j], { speedLimit = opts.speedLimit, curvature = math.max(kappa[i], kappa[j]) })
    end
    return ids
end

---------------------------------------------------------------------------
-- Dijkstra (binary heap with lazy deletion)
---------------------------------------------------------------------------

local function heapPush(heap, cost, node)
    local n = heap.n + 1
    heap.n = n
    local c, v = heap.c, heap.v
    c[n], v[n] = cost, node
    while n > 1 do
        local parent = math.floor(n / 2)
        if c[parent] <= c[n] then break end
        c[parent], c[n] = c[n], c[parent]
        v[parent], v[n] = v[n], v[parent]
        n = parent
    end
end

local function heapPop(heap)
    local c, v = heap.c, heap.v
    local cost, node = c[1], v[1]
    local n = heap.n
    c[1], v[1] = c[n], v[n]
    c[n], v[n] = nil, nil
    n = n - 1
    heap.n = n
    local i = 1
    while true do
        local l, r, m = 2 * i, 2 * i + 1, i
        if l <= n and c[l] < c[m] then m = l end
        if r <= n and c[r] < c[m] then m = r end
        if m == i then break end
        c[i], c[m] = c[m], c[i]
        v[i], v[m] = v[m], v[i]
        i = m
    end
    return cost, node
end

--- times from (forward = false: to) a set of nodes; via[node] = the next node on the fastest way to the set
--- (backwards) or the previous one on the fastest way from it (forwards)
function RoadNetwork:dijkstra(sources, forward)
    self.dijkstraRuns = self.dijkstraRuns + 1
    local time, via = {}, {}
    for id = 1, #self.nodes do
        time[id] = huge
    end
    local heap = { n = 0, c = {}, v = {} }
    for _, s in ipairs(sources) do
        time[s] = 0
        heapPush(heap, 0, s)
    end
    local adjacent = forward and self.outEdges or self.inEdges
    while heap.n > 0 do
        local t, node = heapPop(heap)
        if t <= time[node] then
            for _, e in ipairs(adjacent[node]) do
                local other = forward and e.to or e.from
                local nt = t + e.time
                if nt < time[other] then
                    time[other] = nt
                    via[other] = node
                    heapPush(heap, nt, other)
                end
            end
        end
    end
    return { time = time, via = via }
end

local function targetKey(target)
    if type(target) == "number" then
        return tostring(target), { target }
    end
    local list = {}
    for i, t in ipairs(target) do list[i] = t end
    table.sort(list)
    return table.concat(list, ","), list
end

local function cached(self, cache, target, forward)
    local key, list = targetKey(target)
    local entry = cache[key]
    if not entry then
        entry = self:dijkstra(list, forward)
        cache[key] = entry
    end
    return entry
end

--- driving time from every node to the target (a node id or a list of node ids: the nearest of them counts),
--- math.huge where the target cannot be reached. Computed once per target and cached.
---@return table time by node id
function RoadNetwork:costsTo(target)
    return cached(self, self.toCache, target, false).time
end

--- driving time from the source (node id or list) to every node; computed once per source and cached
---@return table time by node id
function RoadNetwork:costsFrom(source)
    return cached(self, self.fromCache, source, true).time
end

--- one pass over the nodes: the node with the smallest fieldCost(node) + road[node]. fieldCost is only called
--- for nodes whose road time alone could still beat the best so far.
local function bestNode(self, road, fieldCost, candidates)
    local best, bestTotal, bestField = nil, huge, nil
    local n = candidates and #candidates or #self.nodes
    for i = 1, n do
        local node = candidates and candidates[i] or i
        local r = road[node]
        if r < bestTotal then
            local f = fieldCost(node)
            if f and f + r < bestTotal then
                best, bestTotal, bestField = node, f + r, f
            end
        end
    end
    return best, (best and bestTotal or nil), bestField
end

--- where to get onto the road to reach the target fastest
---@param target number|table node id or list of node ids (e.g. the silo bays)
---@param fieldCost function(node) -> seconds from the vehicle onto that node, or nil if it cannot get there
---@param candidates table|nil node ids to consider (default: all nodes)
---@return number|nil node, number total seconds (field + road), number field seconds
function RoadNetwork:bestEntry(target, fieldCost, candidates)
    return bestNode(self, self:costsTo(target), fieldCost, candidates)
end

--- where to leave the road on the way from the source to a goal off the road
---@param source number|table node id or list of node ids
---@param fieldCost function(node) -> seconds from that node to the goal, or nil if the goal cannot be reached
---@param candidates table|nil node ids to consider (default: all nodes)
---@return number|nil node, number total seconds (road + field), number field seconds
function RoadNetwork:bestExit(source, fieldCost, candidates)
    return bestNode(self, self:costsFrom(source), fieldCost, candidates)
end

--- the fastest way along the lanes as points {x, z, node, maxSpeed}; maxSpeed is the speed of the slower of the
--- point's two edges on the route (curve limit included). Uses the cached costs to `to` or from `from`.
---@param to number|table node id or list of node ids (the route ends at the nearest of them)
---@return table|nil points, nil if `to` cannot be reached
function RoadNetwork:route(from, to)
    local ids = {}
    local toKey = targetKey(to)
    local fromKey = type(from) == "number" and tostring(from) or nil
    local back = self.toCache[toKey]
    if not back and fromKey and self.fromCache[fromKey] and type(to) == "number" then
        local fwd = self.fromCache[fromKey]
        if fwd.time[to] == huge then return nil end
        local node = to
        while node do
            table.insert(ids, 1, node)
            node = node ~= from and fwd.via[node] or nil
        end
    else
        back = back or cached(self, self.toCache, to, false)
        if back.time[from] == huge then return nil end
        local node = from
        while node do
            table.insert(ids, node)
            node = back.via[node]
        end
    end
    local points = {}
    for i, id in ipairs(ids) do
        local speed = huge
        if i > 1 then speed = math.min(speed, self:getEdge(ids[i - 1], id).speed) end
        if i < #ids then speed = math.min(speed, self:getEdge(id, ids[i + 1]).speed) end
        if speed == huge then speed = self.p.speedLimit end
        local n = self.nodes[id]
        points[i] = { x = n.x, z = n.z, node = id, maxSpeed = speed }
    end
    return points
end
