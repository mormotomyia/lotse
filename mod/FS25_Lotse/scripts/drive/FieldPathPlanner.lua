--[[
FS25_Lotse - FieldPathPlanner
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The unloader's way across a field over ground it may drive on (harvested ground, the strip beside the field),
never through standing crop: e.g. from a chopper's pipe to the road when the trailer is full, or from the road
back to a chopper. Pure logic, no engine calls. Tests: tests/test_field_path_planner.lua.

World query: isDrivable(x, z) -> bool (in the game: fruit density / field edge, in the simulator a 1 m grid of
cut cells plus the strip outside the field). It should be a cheap lookup: a flood calls it once per sample point.

Poses are world poses {x, z, yaw}, yaw = atan2(dirX, dirZ) (GIANTS: facing +z has its left at +x).

API
  FieldPathPlanner.flood(start, isDrivable, opts) -> flood
      flood:costAt(x, z) -> seconds | nil       O(1)
      flood:pathTo(x, z) -> {{x, z}, ...} | nil grid path, start first, (x, z) last
  FieldPathPlanner.plan(startPose, goalPose, isDrivable, opts) -> path | nil, reason
  One flood per trip gives the cost to every road entry point at once; plan(..., {flood = flood}) reuses it.

Cost model: driving time at the field speed (opts.speed, default 15 km/h): cost = distance / speed. The flood
measures the distance on an 8-neighbour grid (straight 1, diagonal 17/12 cells), which overestimates the straight
line by up to 8 %; costAt adds the straight rest from the nearest reached node. plan reports the real length of
its path and time = length / speed. No extra cost for curves or for driving near the crop yet.

Grid (flood): nodes every cellSize (2 m) inside opts.bounds; drivability is sampled every sampleSpacing (1 m),
lazily and only once per sample. A node is clear if every sample within width / 2 + margin + sampleSpacing / 2
(3 m wide unloader: 2.25 m) of it is drivable, so the vehicle fits there whatever its heading; outside the bounds
nothing is drivable. Dijkstra over the clear nodes (8 neighbours, no cutting corners) with a bucket queue on
integer costs; with opts.goal it is an A* (straight-line heuristic) that stops when the goal's cost is final.
With the defaults a lane of 6 m or more is always passable for the 3 m unloader, 5.5 m only at some grid
alignments (measured; a 7.5 m land row is fine). Narrower ways need a smaller cellSize / sampleSpacing.

Plan:
  1. start and goal pose must be drivable over the vehicle's width (+ margin);
  2. the shortest Dubins path (Dubins.lua, turning radius) from start to goal, if it is drivable;
  3. otherwise the grid path of a flood (A* to the goal, or opts.flood), shortened by line of sight (from each
     kept point the farthest one it sees: doubling, then bisection);
  4. a chain of Dubins paths along it: from the current pose, farthest first, the goal, each kept vertex (heading
     the bisector of its two segments, else the outgoing, else the incoming direction) and, if none of those
     fits, the grid points up to the next vertex (heading along the grid path); the shortest drivable Dubins word
     wins. Arriving at a corner on the bisector makes the curves bulge away from the corner's obstacle.
  5. if no chain fits ("no drivable curve"): the grid knows no headings, its way may start behind the vehicle (e.g.
     facing the wrong end of a lane). Once more with a flood that has walls in a 2R x 2R box behind the start and
     ahead of the goal, so it leaves forward and arrives from behind.
  Drivable means: the centre line point and points across the vehicle's width at +-(width / 2 + margin) and half
  of that, perpendicular to the heading, every `step` m. The length of the vehicle is not checked (the reference
  point is the rear axle centre as for PathFollower), nor a trailer.

Path: list of points {x, z, yaw, curvature, forward = true, maxSpeed = speed}, at most step apart, from the start
pose to the goal pose (UnloaderTurnPlanner's format, PathFollower drives it). |curvature| <= 1 / turningRadius.
Fields: length (m), time (s), hops (Dubins pieces), checks (Dubins validations), samples (pose checks), flood.

Limits: forward only (no reversing; a turn on the spot in a closed lane is impossible: nil); the chain is greedy
and can miss a way that needs a better heading at a vertex (then "no drivable curve"); the default bounds (start
and goal + padding) may cut off a way round, pass the field + strip as bounds.

Measured (LuaJIT 2.1, this PC; tests print them): flood 620 m x 220 m at 2 m (34521 nodes) with 11026 reachable
6-9 ms, all 34521 reachable 9 ms (up to 19 ms in a tight loop with garbage collection); interpreter only (-joff,
like plain Lua 5.1) 19 / 36 ms. sampleSpacing = 2 halves the flood (5 ms) but can miss 1 m crop cells. plan on
that field: lane to strip 3-4 ms, lane over the strip to another lane (472 m) 5-6 ms (-joff 5 / 11 ms).
]]

FieldPathPlanner = {}

FieldPathPlanner.DEFAULTS = {
    speed = 15 / 3.6,           -- m/s on the field; every cost is driving time = distance / speed
    cellSize = 2,               -- m between grid nodes
    sampleSpacing = 1,          -- m between drivability samples of the grid (cellSize is a multiple of it)
    width = 3,                  -- m, vehicle width
    margin = 0.25,              -- m kept free beside the vehicle on each side
    -- plan only
    turningRadius = 6,          -- m
    step = 0.5,                 -- m between path points (and validation samples)
    padding = 30,               -- m around start and goal for the flood when no bounds are given
    maxChecks = 3000,           -- max. Dubins validations per plan
}

local sqrt, floor = math.sqrt, math.floor
local INF = math.huge
-- grid costs in integer units: 12 per cell straight, 17 diagonally (17 / 12 = 1.4167, sqrt(2) = 1.4142)
local UNITS, DIAGONAL_UNITS = 12, 17
local BUCKETS = 256

local function withDefaults(opts, extra)
    local o = {}
    for k, v in pairs(FieldPathPlanner.DEFAULTS) do
        o[k] = v
    end
    for k, v in pairs(extra or {}) do
        o[k] = v
    end
    for k, v in pairs(opts or {}) do
        o[k] = v
    end
    return o
end

------------------------------------------------------------------------------------------------------------------------
-- Grid: nodes every cellSize m, drivability sampled on a lattice every sampleSpacing m (lazily, cached).
-- A node is clear if every lattice point within half width + margin + sampleSpacing / 2 of it is drivable (the
-- extra half spacing because drivable ground may end anywhere between two samples). Outside the bounds nothing
-- is drivable. Arrays are preallocated (LuaJIT keeps them in the array part).
------------------------------------------------------------------------------------------------------------------------

local function newGrid(isDrivable, o)
    local b = o.bounds
    local h = o.sampleSpacing
    local k = math.max(1, floor(o.cellSize / h + 0.5))
    local cell = k * h
    local nlx = floor((b.maxX - b.minX) / h + 1e-9) + 1
    local nlz = floor((b.maxZ - b.minZ) / h + 1e-9) + 1
    local nx, nz = floor((nlx - 1) / k) + 1, floor((nlz - 1) / k) + 1
    local minX, minZ = b.minX, b.minZ
    local grid = { minX = minX, minZ = minZ, cell = cell, nx = nx, nz = nz, n = nx * nz }

    local clearance = o.width / 2 + o.margin + h / 2
    local offI, offJ, offD = {}, {}, {}
    local reach = 0
    local r = math.ceil(clearance / h)
    for dj = -r, r do
        for di = -r, r do
            if (di * di + dj * dj) * h * h <= clearance * clearance + 1e-9 then
                table.insert(offI, di)
                table.insert(offJ, dj)
                table.insert(offD, dj * nlx + di)
                reach = math.max(reach, math.abs(di), math.abs(dj))
            end
        end
    end
    local nOff = #offD

    local raw = {}              -- lattice index -> 0 unknown, 1 drivable, 2 not drivable
    for i = 1, nlx * nlz do
        raw[i] = 0
    end
    local clear = {}            -- node index -> 0 unknown, 1 clear, 2 not clear, 3 clear and settled by the flood
    for i = 1, nx * nz do
        clear[i] = 0
    end
    grid.samples = 0

    --- node (i, j) inside the grid is clear
    local function isClear(i, j)
        local idx = j * nx + i + 1
        local v = clear[idx]
        if v == 0 then
            local li, lj = i * k, j * k
            if li < reach or lj < reach or li + reach >= nlx or lj + reach >= nlz then
                v = 2                       -- needs ground outside the bounds
            else
                v = 1
                local base = lj * nlx + li + 1
                for n = 1, nOff do
                    local q = base + offD[n]
                    local s = raw[q]
                    if s == 0 then
                        s = isDrivable(minX + (li + offI[n]) * h, minZ + (lj + offJ[n]) * h) and 1 or 2
                        raw[q] = s
                        grid.samples = grid.samples + 1
                    end
                    if s == 2 then
                        v = 2
                        break
                    end
                end
            end
            clear[idx] = v
        end
        return v ~= 2
    end
    grid.isClear = isClear
    grid.state = clear

    --- node index (1-based) of node (i, j), or nil outside
    function grid.index(i, j)
        if i < 0 or j < 0 or i >= nx or j >= nz then
            return nil
        end
        return j * nx + i + 1
    end
    function grid.position(idx)
        local i = (idx - 1) % nx
        local j = (idx - 1 - i) / nx
        return minX + i * cell, minZ + j * cell
    end
    --- nearest node (i, j) of a point (may be outside the grid)
    function grid.nearest(x, z)
        return floor((x - minX) / cell + 0.5), floor((z - minZ) / cell + 0.5)
    end
    return grid
end

------------------------------------------------------------------------------------------------------------------------
-- Flood (Dijkstra, or A* towards opts.goal)
------------------------------------------------------------------------------------------------------------------------

local Flood = {}
Flood.__index = Flood
FieldPathPlanner.Flood = Flood

--- true if the centre line from (x1, z1) to (x2, z2) is drivable (every sampleSpacing m)
local function lineDrivable(isDrivable, x1, z1, x2, z2, spacing)
    local d = sqrt((x2 - x1) ^ 2 + (z2 - z1) ^ 2)
    local n = math.max(1, math.ceil(d / spacing))
    for s = 0, n do
        if not isDrivable(x1 + (x2 - x1) * s / n, z1 + (z2 - z1) * s / n) then
            return false
        end
    end
    return true
end

--- one flood over the drivable ground from the start position, in driving time at the field speed.
---@param start table {x, z} (a heading is ignored)
---@param isDrivable function(x, z) -> bool
---@param opts table bounds = {minX, minZ, maxX, maxZ} (required: nothing outside is drivable), speed, cellSize,
---  sampleSpacing, width, margin (see DEFAULTS), goal = {x, z} (optional: A* towards it, stops as soon as the
---  cost to the goal is known; costs elsewhere are then only known where the search got to)
---@return table flood with costAt(x, z), pathTo(x, z); fields reason ("start not drivable" if nothing could be
---  reached), settled (nodes with a final cost), nodes (grid size), samples (isDrivable calls of the grid)
function FieldPathPlanner.flood(start, isDrivable, opts)
    local o = withDefaults(opts)
    assert(o.bounds, "FieldPathPlanner.flood: opts.bounds is required")
    local grid = newGrid(isDrivable, o)
    local nx, nz, N = grid.nx, grid.nz, grid.n
    local self = setmetatable({ grid = grid, isDrivable = isDrivable, speed = o.speed, start = start,
                                nodes = N, settled = 0 }, Flood)
    local g, parent, state = {}, {}, grid.state
    for i = 1, N do
        g[i], parent[i] = INF, -1
    end
    self.g, self.parent = g, parent

    -- costs are integer units: UNITS per cell straight, DIAGONAL_UNITS diagonally; unitTime s per unit
    local speed, cell = o.speed, grid.cell
    local unitTime = cell / UNITS / speed
    self.unitTime = unitTime
    local index, isClear, position = grid.index, grid.isClear, grid.position

    -- bucket queue (Dial): keys are integers and never fall below the current one (consistent heuristic); a new key
    -- is at most 2 * DIAGONAL_UNITS above it, the seeds at most about 110 units apart, both less than BUCKETS.
    -- Duplicates allowed, stale entries are skipped.
    local buckets, counts = {}, {}
    for b = 1, BUCKETS do
        buckets[b], counts[b] = {}, 0
    end
    local size, current = 0, INF
    local function push(n, key)
        local b = key % BUCKETS + 1
        local c = counts[b] + 1
        counts[b] = c
        buckets[b][c] = n
        size = size + 1
        if key < current then
            current = key
        end
    end
    local function pop()
        local b = current % BUCKETS + 1
        while counts[b] == 0 do
            current = current + 1
            b = current % BUCKETS + 1
        end
        local c = counts[b]
        counts[b] = c - 1
        size = size - 1
        return buckets[b][c], current
    end

    -- A*: straight-line heuristic, floored to units (still consistent: edge costs are integers), stop at the goal
    local goal = o.goal
    local gx, gz = goal and goal.x, goal and goal.z
    local minX, minZ = grid.minX, grid.minZ
    local targets = {}
    if goal then
        local gi, gj = grid.nearest(gx, gz)
        for dj = -1, 1 do
            for di = -1, 1 do
                local idx = index(gi + di, gj + dj)
                if idx then
                    targets[idx] = true
                end
            end
        end
    end

    local function relax(m, mi, mj, gm)
        if gm < g[m] and state[m] ~= 3 then
            g[m] = gm
            parent[m] = self.current
            local key = gm
            if goal then
                key = gm + floor(sqrt((minX + mi * cell - gx) ^ 2 + (minZ + mj * cell - gz) ^ 2) / cell * UNITS)
            end
            push(m, key)
        end
    end
    local straight, diagonal = UNITS, DIAGONAL_UNITS

    -- seeds: clear nodes near the start, reached on a drivable straight line
    local si, sj = grid.nearest(start.x, start.z)
    self.current = 0
    for radius = 1, 2 do
        for dj = -radius, radius do
            for di = -radius, radius do
                local i, j = si + di, sj + dj
                local idx = index(i, j)
                if idx and g[idx] == INF and isClear(i, j) then
                    local x, z = position(idx)
                    if lineDrivable(isDrivable, start.x, start.z, x, z, o.sampleSpacing) then
                        relax(idx, i, j, floor(sqrt((x - start.x) ^ 2 + (z - start.z) ^ 2) / cell * UNITS + 0.5))
                    end
                end
            end
        end
        if size > 0 then
            break
        end
    end
    if size == 0 then
        self.reason = "start not drivable"
        grid.isClear = nil
        return self
    end

    local bestGoal = INF
    local settled = 0
    while size > 0 do
        local n, key = pop()
        if state[n] ~= 3 then
            if key >= bestGoal then
                break
            end
            state[n] = 3
            settled = settled + 1
            self.current = n
            local gn = g[n]
            local i = (n - 1) % nx
            local j = (n - 1 - i) / nx
            if targets[n] then
                -- every key is at most the node's cost + the straight rest to the goal: no better way to come
                local rest = sqrt((minX + i * cell - gx) ^ 2 + (minZ + j * cell - gz) ^ 2) / cell * UNITS
                bestGoal = math.min(bestGoal, gn + rest)
            end
            local e = i < nx - 1 and isClear(i + 1, j)
            local w = i > 0 and isClear(i - 1, j)
            local up = j < nz - 1 and isClear(i, j + 1)
            local down = j > 0 and isClear(i, j - 1)
            if e then relax(n + 1, i + 1, j, gn + straight) end
            if w then relax(n - 1, i - 1, j, gn + straight) end
            if up then relax(n + nx, i, j + 1, gn + straight) end
            if down then relax(n - nx, i, j - 1, gn + straight) end
            -- diagonals only between two clear orthogonal neighbours (no cutting corners)
            if e and up and isClear(i + 1, j + 1) then relax(n + nx + 1, i + 1, j + 1, gn + diagonal) end
            if e and down and isClear(i + 1, j - 1) then relax(n - nx + 1, i + 1, j - 1, gn + diagonal) end
            if w and up and isClear(i - 1, j + 1) then relax(n + nx - 1, i - 1, j + 1, gn + diagonal) end
            if w and down and isClear(i - 1, j - 1) then relax(n - nx - 1, i - 1, j - 1, gn + diagonal) end
        end
    end
    self.current = nil
    self.settled = settled
    self.samples = grid.samples
    grid.isClear = nil          -- frees the sample lattice: costAt and pathTo only need the node state
    return self
end

--- the reached node next to (x, z) with the lowest cost to (x, z), and that cost
function Flood:best(x, z)
    if not self.isDrivable(x, z) then
        return nil
    end
    local grid = self.grid
    local ci, cj = grid.nearest(x, z)
    local bestIdx, bestCost
    for dj = -1, 1 do
        for di = -1, 1 do
            local idx = grid.index(ci + di, cj + dj)
            if idx and grid.state[idx] == 3 then
                local px, pz = grid.position(idx)
                local c = self.g[idx] * self.unitTime + sqrt((px - x) ^ 2 + (pz - z) ^ 2) / self.speed
                if bestCost == nil or c < bestCost then
                    bestIdx, bestCost = idx, c
                end
            end
        end
    end
    return bestIdx, bestCost
end

--- driving time (s) from the start to (x, z), nil if unreachable, not drivable or outside the bounds. O(1): the
--- cost of the best reached grid node within one cell plus the straight rest.
function Flood:costAt(x, z)
    local _, cost = self:best(x, z)
    return cost
end

--- grid path from the start to (x, z): {{x, z}, ...}, the start position first, then grid nodes, (x, z) last;
--- nil if unreachable
function Flood:pathTo(x, z)
    local idx = self:best(x, z)
    if idx == nil then
        return nil
    end
    local reversed = { { x = x, z = z } }
    while idx ~= 0 do
        local px, pz = self.grid.position(idx)
        table.insert(reversed, { x = px, z = pz })
        idx = self.parent[idx]
    end
    table.insert(reversed, { x = self.start.x, z = self.start.z })
    local path = {}
    for i = #reversed, 1, -1 do
        table.insert(path, reversed[i])
    end
    return path
end

------------------------------------------------------------------------------------------------------------------------
-- Plan: grid path -> line of sight shortcuts -> chain of drivable Dubins paths
------------------------------------------------------------------------------------------------------------------------

local DUBINS_WORDS = { "LSL", "LSR", "RSL", "RSR", "RLR", "LRL" }
local COARSE = 8        -- validations look at every COARSE-th sample first: most bad candidates fail there
local atan2, cos, sin = math.atan2, math.cos, math.sin

local function normalizeAngle(a)
    a = a % (2 * math.pi)
    if a > math.pi then
        a = a - 2 * math.pi
    end
    return a
end

--- the vehicle at (x, z) heading yaw stands on drivable ground over its width (+ margin on both sides)
local function poseFree(ctx, x, z, yaw)
    local isDrivable = ctx.isDrivable
    ctx.samples = ctx.samples + 1
    if not isDrivable(x, z) then
        return false
    end
    local lx, lz = cos(yaw), -sin(yaw)
    for _, off in ipairs(ctx.offsets) do
        if not isDrivable(x + lx * off, z + lz * off) then
            return false
        end
    end
    return true
end

--- the vehicle can drive the straight line from a to b (heading along it), checked every `spacing` m
local function segmentFree(ctx, a, b, spacing)
    local dx, dz = b.x - a.x, b.z - a.z
    local d = sqrt(dx * dx + dz * dz)
    if d < 1e-9 then
        return true
    end
    local yaw = atan2(dx, dz)
    local n = math.max(1, math.ceil(d / spacing))
    for pass = 1, 2 do
        for i = 0, n do
            if (i % COARSE == 0) == (pass == 1) then
                if not poseFree(ctx, a.x + dx * i / n, a.z + dz * i / n, yaw) then
                    return false
                end
            end
        end
    end
    return true
end

--- Dubins paths from pose a to pose b, shortest first. Dubins works in a frame with X = z, Y = x, t = yaw.
local function dubinsPaths(a, b, radius)
    local list = {}
    for _, word in ipairs(DUBINS_WORDS) do
        local p = Dubins.solve({ x = a.z, y = a.x, t = a.yaw }, { x = b.z, y = b.x, t = b.yaw }, radius,
                               { Dubins.PathType[word] })
        if p then
            table.insert(list, { dubins = p, length = Dubins.length(p) })
        end
    end
    table.sort(list, function(p, q)
        return p.length < q.length
    end)
    return list
end

--- true if the vehicle can drive the Dubins path; nil when the validation budget is used up
local function dubinsFree(ctx, hop)
    if ctx.checks >= ctx.maxChecks then
        return nil
    end
    ctx.checks = ctx.checks + 1
    local length = hop.length
    local n = math.max(1, math.ceil(length / ctx.step - 1e-9))
    for pass = 1, 2 do
        for i = 0, n do
            if (i % COARSE == 0) == (pass == 1) then
                local q = Dubins.sample(hop.dubins, math.min(length, length * i / n))
                if not poseFree(ctx, q.y, q.x, q.t) then
                    return false
                end
            end
        end
    end
    return true
end

--- the shortest drivable Dubins path from a to b not longer than maxLength; nil, true when out of budget
local function bestHop(ctx, a, b, maxLength)
    for _, hop in ipairs(dubinsPaths(a, b, ctx.radius)) do
        if hop.length > maxLength then
            return nil
        end
        local free = dubinsFree(ctx, hop)
        if free == nil then
            return nil, true
        elseif free then
            return hop
        end
    end
    return nil
end

--- indices of the grid path's points that remain after line of sight shortcuts (the first and the last always):
--- from each kept point the farthest one it sees, found by doubling the distance, then bisection
local function shortcut(ctx, pts, spacing)
    local n = #pts
    local kept = { 1 }
    local i = 1
    while i < n do
        local good, bad, ahead = i + 1, nil, 2
        while good < n do
            local j = math.min(i + ahead, n)
            if segmentFree(ctx, pts[i], pts[j], spacing) then
                good = j
                ahead = ahead * 2
            else
                bad = j
                break
            end
        end
        if bad then
            while bad - good > 1 do
                local mid = floor((good + bad) / 2)
                if segmentFree(ctx, pts[i], pts[mid], spacing) then
                    good = mid
                else
                    bad = mid
                end
            end
        end
        table.insert(kept, good)
        i = good
    end
    return kept
end

local function heading(a, b)
    return atan2(b.x - a.x, b.z - a.z)
end

local function angleDiff(a, b)
    return normalizeAngle(a - b)
end

--- chain of Dubins paths from start to goal along the grid path pts. From the current pose it tries, farthest
--- first: the goal, the shortcut vertices (heading: bisector, outgoing, incoming), then the grid points up to the
--- next vertex (heading along the grid path); the first one with a drivable Dubins path is the next pose.
local function chainHops(ctx, pts, start, goal, spacing)
    local n = #pts
    local s = { 0 }
    for i = 2, n do
        s[i] = s[i - 1] + sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].z - pts[i - 1].z) ^ 2)
    end
    local vertices = shortcut(ctx, pts, spacing)
    local function vertexPoses(k)
        local a, v, b = pts[vertices[k - 1]], pts[vertices[k]], pts[vertices[k + 1]]
        local inYaw, outYaw = heading(a, v), heading(v, b)
        local bisector = inYaw + angleDiff(outYaw, inYaw) / 2
        return { { x = v.x, z = v.z, yaw = bisector }, { x = v.x, z = v.z, yaw = outYaw },
                 { x = v.x, z = v.z, yaw = inYaw } }
    end
    -- a hop may be longer than the grid path it replaces by a full turn at most (heading changes at the ends)
    local extra = 2 * math.pi * ctx.radius

    local hops = {}
    local current, currentIdx = start, 1
    while currentIdx < n do
        local candidates = { { pose = goal, idx = n } }
        local nextVertex = n
        for k = #vertices - 1, 2, -1 do
            if vertices[k] > currentIdx then
                nextVertex = vertices[k]
                for _, pose in ipairs(vertexPoses(k)) do
                    table.insert(candidates, { pose = pose, idx = vertices[k] })
                end
            end
        end
        for i = nextVertex - 1, currentIdx + 1, -1 do
            local yaw = heading(pts[math.max(1, i - 1)], pts[math.min(n, i + 1)])
            table.insert(candidates, { pose = { x = pts[i].x, z = pts[i].z, yaw = yaw }, idx = i })
        end
        local found
        for _, candidate in ipairs(candidates) do
            local hop, exhausted = bestHop(ctx, current, candidate.pose, s[candidate.idx] - s[currentIdx] + extra)
            if exhausted then
                return nil, "too many checks"
            end
            if hop then
                table.insert(hops, hop)
                found = candidate
                break
            end
        end
        if not found then
            return nil, "no drivable curve"
        end
        current, currentIdx = found.pose, found.idx
    end
    return hops
end

--- isDrivable, but not in a 2R x 2R box behind the start (from 1 m behind it) and ahead of the goal (from 1 m
--- ahead of it): a flood with these walls leaves the start forward and reaches the goal from behind
local function withWalls(isDrivable, start, goal, radius)
    local function inBox(pose, x, z, sign)
        local dx, dz = sin(pose.yaw), cos(pose.yaw)
        local f = sign * ((x - pose.x) * dx + (z - pose.z) * dz)
        if f < 1 or f > 2 * radius then
            return false
        end
        return math.abs((x - pose.x) * dz - (z - pose.z) * dx) <= radius
    end
    return function(x, z)
        if inBox(start, x, z, -1) or inBox(goal, x, z, 1) then
            return false
        end
        return isDrivable(x, z)
    end
end

local function buildPath(ctx, hops, o)
    local path, length = {}, 0
    for _, hop in ipairs(hops) do
        length = length + hop.length
        for _, q in ipairs(Dubins.sampleMany(hop.dubins, ctx.step)) do
            local last = path[#path]
            if last == nil or (q.y - last.x) ^ 2 + (q.x - last.z) ^ 2 > 1e-12 then
                table.insert(path, { x = q.y, z = q.x, yaw = normalizeAngle(q.t), curvature = q.curvature,
                                     forward = true, maxSpeed = o.speed })
            end
        end
    end
    path.length = length
    path.time = length / o.speed
    path.hops = #hops
    path.checks = ctx.checks
    path.samples = ctx.samples
    return path
end

--- a path the vehicle can drive forward from startPose to goalPose over drivable ground only.
---@param startPose table {x, z, yaw}
---@param goalPose table {x, z, yaw}
---@param isDrivable function(x, z) -> bool
---@param opts table see DEFAULTS (turningRadius, width, margin, step, speed, cellSize, sampleSpacing, maxChecks),
---  bounds of the flood (default: around start and goal + padding), flood (a flood from the same start to reuse)
---@return table|nil path {x, z, yaw, curvature, forward = true, maxSpeed = speed} at most step apart, with length
---  (m), time (s), hops (Dubins pieces), checks, samples, flood (nil if the direct Dubins path was drivable);
---  or nil, reason: "start not drivable", "goal not drivable", "unreachable", "no drivable curve", "too many checks"
function FieldPathPlanner.plan(startPose, goalPose, isDrivable, opts)
    local o = withDefaults(opts)
    local c = o.width / 2 + o.margin
    local ctx = { isDrivable = isDrivable, offsets = { c, -c, c / 2, -c / 2 }, step = o.step,
                  radius = o.turningRadius, checks = 0, samples = 0, maxChecks = o.maxChecks }
    local start = { x = startPose.x, z = startPose.z, yaw = normalizeAngle(startPose.yaw) }
    local goal = { x = goalPose.x, z = goalPose.z, yaw = normalizeAngle(goalPose.yaw) }
    if not poseFree(ctx, start.x, start.z, start.yaw) then
        return nil, "start not drivable"
    end
    if not poseFree(ctx, goal.x, goal.z, goal.yaw) then
        return nil, "goal not drivable"
    end

    -- the shortest Dubins path is the best there is, if it is drivable
    local direct = dubinsPaths(start, goal, ctx.radius)[1]
    if direct and dubinsFree(ctx, direct) then
        return buildPath(ctx, { direct }, o)
    end

    local p = o.padding
    local b = o.bounds or { minX = math.min(start.x, goal.x) - p, minZ = math.min(start.z, goal.z) - p,
                            maxX = math.max(start.x, goal.x) + p, maxZ = math.max(start.z, goal.z) + p }
    local function newFlood(drivable)
        return FieldPathPlanner.flood(start, drivable, { bounds = b, goal = goal, speed = o.speed,
                                                         cellSize = o.cellSize, sampleSpacing = o.sampleSpacing,
                                                         width = o.width, margin = o.margin })
    end
    local flood = o.flood or newFlood(isDrivable)
    local pts = flood:pathTo(goal.x, goal.z)
    if pts == nil then
        return nil, "unreachable"
    end
    local hops, reason = chainHops(ctx, pts, start, goal, o.sampleSpacing)
    if hops == nil and reason == "no drivable curve" then
        -- the grid knows no headings: its way may start behind the vehicle or end beyond the goal where there is no
        -- room to turn (e.g. in a lane). Once more with walls behind the start and ahead of the goal.
        flood = newFlood(withWalls(isDrivable, start, goal, ctx.radius))
        pts = flood:pathTo(goal.x, goal.z)
        if pts then
            hops, reason = chainHops(ctx, pts, start, goal, o.sampleSpacing)
        end
    end
    if hops == nil then
        return nil, reason
    end
    local path = buildPath(ctx, hops, o)
    path.flood = flood
    return path
end
