--[[
drive-lab - Obstacles
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Free polygons the user draws (convex or not). tests/test_obstacles.lua describes them.
  distance(x, z)        m to the nearest obstacle, negative inside one; from a grid of `cell` m around the polygons
                        (up to `reach` m out; farther counts as `reach`)
  clearance(boxes)      the smallest distance of an outline (boxes { x, z, yaw, front, rear, width }) to the obstacles,
                        sampled on and in the boxes every `sampleStep` m
  outlineClear(boxes, gap, tick)  clearance >= gap, without working the clearance out: it stops at the first sample
                        too near and leaves out those that cannot be too near, as one beside them is far from
                        everything. tick(0), optional: called after each piece of a box (a planner in time slices)
  distanceTo(x, z)      the exact distance, worked out at once, without the grid (huge where there is no obstacle)
  boxesClear(boxes, gap)  is every box at least `gap` m (> 0) from every obstacle: worked out exactly, edge by edge,
                        without the grid: cheaper where every look is at a new place and the obstacles are few and simple
                        (team.Round: long ways round a field)
The grid's points are worked out when they are first asked for (a field's obstacles have 270000 of them, a plan on it
asks for a few): nothing to wait for when the obstacles are made. worked: how many so far (a planner in time slices
counts them as work).
]]

local Obstacles = {}
Obstacles.__index = Obstacles

Obstacles.DEFAULTS = { cell = 0.25, reach = 6, sampleStep = 0.5 }

local floor, ceil, min, max, sin, cos, sqrt = math.floor, math.ceil, math.min, math.max, math.sin, math.cos, math.sqrt
local abs = math.abs

local function segDist2(px, pz, a, b)
    local dx, dz = b.x - a.x, b.z - a.z
    local l2 = dx * dx + dz * dz
    local u = l2 > 0 and math.max(0, math.min(1, ((px - a.x) * dx + (pz - a.z) * dz) / l2)) or 0
    local qx, qz = a.x + dx * u - px, a.z + dz * u - pz
    return qx * qx + qz * qz
end

local function inside(px, pz, poly)
    local c = false
    local j = #poly
    for i = 1, #poly do
        local a, b = poly[i], poly[j]
        if ((a.z > pz) ~= (b.z > pz)) and (px < (b.x - a.x) * (pz - a.z) / (b.z - a.z) + a.x) then
            c = not c
        end
        j = i
    end
    return c
end

--- the exact signed distance (slow; the grid's points have it)
function Obstacles.exactDistance(polygons, x, z)
    local best = math.huge
    local isIn = false
    for _, poly in ipairs(polygons) do
        if #poly >= 3 then
            if inside(x, z, poly) then isIn = true end
            local a = poly[#poly]
            for i = 1, #poly do
                local b = poly[i]
                local d2 = segDist2(x, z, a, b)
                if d2 < best then best = d2 end
                a = b
            end
        end
    end
    local d = sqrt(best)
    return isIn and -d or d
end

--- is the polygon a rectangle along x and z
local function isUpright(poly)
    if #poly ~= 4 then return false end
    local a, b, c, d = poly[1], poly[2], poly[3], poly[4]
    return (a.x == b.x and b.z == c.z and c.x == d.x and d.z == a.z) or (a.z == b.z and b.x == c.x and c.z == d.z and d.x == a.x)
end

function Obstacles.new(polygons, params)
    local self = setmetatable({}, Obstacles)
    for k, v in pairs(Obstacles.DEFAULTS) do self[k] = v end
    for k, v in pairs(params or {}) do self[k] = v end
    self.polygons = {}
    for _, p in ipairs(polygons or {}) do
        if #p >= 3 then table.insert(self.polygons, p) end
    end
    if #self.polygons == 0 then
        return self
    end
    local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
    for _, poly in ipairs(self.polygons) do
        for _, p in ipairs(poly) do
            minX, maxX = math.min(minX, p.x), math.max(maxX, p.x)
            minZ, maxZ = math.min(minZ, p.z), math.max(maxZ, p.z)
        end
    end
    local r, c = self.reach, self.cell
    self.x0, self.z0 = minX - r, minZ - r
    self.nx = math.ceil((maxX - minX + 2 * r) / c) + 1
    self.nz = math.ceil((maxZ - minZ + 2 * r) / c) + 1
    -- per polygon the cells within reach of its box (the rest stays `reach`)
    local near = {}
    for n, poly in ipairs(self.polygons) do
        local pminX, pminZ, pmaxX, pmaxZ = math.huge, math.huge, -math.huge, -math.huge
        for _, p in ipairs(poly) do
            pminX, pmaxX = math.min(pminX, p.x), math.max(pmaxX, p.x)
            pminZ, pmaxZ = math.min(pminZ, p.z), math.max(pmaxZ, p.z)
        end
        local i0, i1 = math.floor((pminX - r - self.x0) / c), math.ceil((pmaxX + r - self.x0) / c)
        local j0, j1 = math.floor((pminZ - r - self.z0) / c), math.ceil((pmaxZ + r - self.z0) / c)
        near[n] = { only = { poly }, i0 = i0, i1 = i1, j0 = j0, j1 = j1, minX = pminX, maxX = pmaxX, minZ = pminZ,
                    maxZ = pmaxZ, upright = isUpright(poly) }
    end
    self.near = near
    self.grid = {}              -- [i][j]: the distance at (x0 + i * cell, z0 + j * cell); nil: not worked out yet
    self.worked = 0
    return self
end

--- the distance at the grid's point i, j, worked out once
function Obstacles:gridPoint(i, j)
    local column = self.grid[i]
    if column == nil then
        column = {}
        self.grid[i] = column
    end
    local best = column[j]
    if best then return best end
    best = self.reach
    local x, z = self.x0 + i * self.cell, self.z0 + j * self.cell
    for _, n in ipairs(self.near) do
        if i >= n.i0 and i <= n.i1 and j >= n.j0 and j <= n.j1 then
            local d = Obstacles.exactDistance(n.only, x, z)
            if d < best then best = d end
        end
    end
    column[j] = best
    self.worked = self.worked + 1
    return best
end

--- m to the nearest obstacle (negative inside), bilinear from the grid; `reach` far away
function Obstacles:distance(x, z)
    local grid = self.grid
    if grid == nil then
        return self.reach
    end
    local fx, fz = (x - self.x0) / self.cell, (z - self.z0) / self.cell
    local i, j = floor(fx), floor(fz)
    if i < 0 or j < 0 or i >= self.nx - 1 or j >= self.nz - 1 then
        return self.reach
    end
    local u, v = fx - i, fz - j
    local g0, g1 = grid[i], grid[i + 1]
    local a = g0 and g0[j] or self:gridPoint(i, j)
    if u == 0 and v == 0 then return a end      -- (on a point of the grid: no need for the others)
    local b = g1 and g1[j] or self:gridPoint(i + 1, j)
    local c = g0 and g0[j + 1] or self:gridPoint(i, j + 1)
    local d = g1 and g1[j + 1] or self:gridPoint(i + 1, j + 1)
    return (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
end

--- the exact distance to the nearest obstacle (negative inside one)
function Obstacles:distanceTo(x, z)
    local best, near = math.huge, self.near
    for i = 1, near and #near or 0 do
        local n = near[i]
        -- (no nearer than the rectangle round it)
        local dx, dz = max(n.minX - x, x - n.maxX), max(n.minZ - z, z - n.maxZ)
        local d
        if dx > 0 and dz > 0 then d = sqrt(dx * dx + dz * dz) else d = max(dx, dz) end
        if d < best then
            if n.upright then best = d else best = min(best, Obstacles.exactDistance(n.only, x, z)) end
        end
    end
    return best
end

--- does the edge from (ax, az) to (bx, bz) come within `gap` of the box |x| <= hx, |z| <= hz
local function edgeNear(ax, az, bx, bz, hx, hz, gap)
    local gx, gz = hx + gap, hz + gap
    if (ax >= gx and bx >= gx) or (ax <= -gx and bx <= -gx) or (az >= gz and bz >= gz) or (az <= -gz and bz <= -gz) then
        return false
    end
    -- an end near the box
    local g2 = gap * gap
    local ox, oz = max(0, abs(ax) - hx), max(0, abs(az) - hz)
    if ox * ox + oz * oz < g2 then return true end
    ox, oz = max(0, abs(bx) - hx), max(0, abs(bz) - hz)
    if ox * ox + oz * oz < g2 then return true end
    -- a corner of the box near the edge; or the corners on both sides of it: it goes through
    local dx, dz = bx - ax, bz - az
    local l2 = dx * dx + dz * dz
    local left, right = false, false
    for corner = 1, 4 do
        local cx, cz = (corner <= 2 and hx or -hx) - ax, (corner % 2 == 0 and hz or -hz) - az
        local across, u = dx * cz - dz * cx, dx * cx + dz * cz
        if across > 0 then left = true else right = true end
        if u >= 0 and u <= l2 and across * across < g2 * l2 then return true end
    end
    -- (its ends are not near the box, and it is not all on one side: it can only go through)
    if not (left and right) then return false end
    local t0, t1 = 0, 1
    if dx ~= 0 then
        local p, q = (-hx - ax) / dx, (hx - ax) / dx
        t0, t1 = max(t0, min(p, q)), min(t1, max(p, q))
    elseif abs(ax) > hx then
        return false
    end
    if dz ~= 0 then
        local p, q = (-hz - az) / dz, (hz - az) / dz
        t0, t1 = max(t0, min(p, q)), min(t1, max(p, q))
    elseif abs(az) > hz then
        return false
    end
    return t0 <= t1
end

--- is every box (as clearance's) at least `gap` from every obstacle
function Obstacles:boxesClear(boxes, gap)
    local near = self.near
    if near == nil then return true end
    for b = 1, #boxes do
        local box = boxes[b]
        local s, c = sin(box.yaw), cos(box.yaw)
        local hz, hx, on = (box.front + box.rear) / 2, box.width / 2, (box.front - box.rear) / 2
        local x, z = box.x + s * on, box.z + c * on         -- (its middle)
        local round2 = (sqrt(hx * hx + hz * hz) + gap) ^ 2
        for i = 1, #near do
            local n = near[i]
            local dx, dz = max(0, n.minX - x, x - n.maxX), max(0, n.minZ - z, z - n.maxZ)
            if dx * dx + dz * dz < round2 then
                local poly = n.only[1]
                if inside(x, z, poly) then return false end
                -- the polygon's edges as the box sees them
                local p = poly[#poly]
                local ax, az = (p.x - x) * c - (p.z - z) * s, (p.x - x) * s + (p.z - z) * c
                for m = 1, #poly do
                    p = poly[m]
                    local bx, bz = (p.x - x) * c - (p.z - z) * s, (p.x - x) * s + (p.z - z) * c
                    if edgeNear(ax, az, bx, bz, hx, hz, gap) then return false end
                    ax, az = bx, bz
                end
            end
        end
    end
    return true
end

--- the smallest distance of the outline's boxes to the obstacles (sampled on and in the boxes)
function Obstacles:clearance(boxes)
    if self.grid == nil then
        return self.reach
    end
    local best = math.huge
    local step = self.sampleStep
    for _, b in ipairs(boxes) do
        local fx, fz = math.sin(b.yaw), math.cos(b.yaw)
        local lx, lz = fz, -fx
        local hw = b.width / 2
        local nl = math.max(1, math.ceil((b.front + b.rear) / step))
        local nw = math.max(1, math.ceil(b.width / step))
        for a = 0, nl do
            local along = -b.rear + (b.front + b.rear) * a / nl
            for w = 0, nw do
                local across = -hw + b.width * w / nw
                local d = self:distance(b.x + fx * along + lx * across, b.z + fz * along + lz * across)
                if d < best then best = d end
            end
        end
    end
    return best
end

--- clearance(boxes) >= gap, from the same samples. The distance changes at most 1 m per m, and between the grid's
--- points it is off by cell / sqrt(2) at most (the mean distance to the four points round it, weighted as they are):
--- D at one place is at least D - r - sqrt(2) cell everywhere within r of it. So a box is looked at in pieces about as
--- long as it is wide, a piece is left out if its middle is far enough from everything, and along a row of samples
--- each one says how many of the next ones can be left out.
function Obstacles:outlineClear(boxes, gap, tick)
    gap = gap or 0
    if self.grid == nil then
        return self.reach >= gap
    end
    local step = self.sampleStep
    local enough = gap + sqrt(2) * self.cell + 1e-6
    for _, b in ipairs(boxes) do
        local fx, fz = sin(b.yaw), cos(b.yaw)
        local lx, lz = fz, -fx
        local width, rear, length = b.width, b.rear, b.front + b.rear
        local hw = width / 2
        local nl = max(1, ceil(length / step))
        local nw = max(1, ceil(width / step))
        local piece = max(1, floor(width / step))       -- (rows of samples in a piece, less one)
        local apart = width / nw
        local a0 = 0
        while a0 <= nl do
            local a1 = min(nl, a0 + piece)
            local middle = -rear + length * (a0 + a1) / 2 / nl
            local half = length * (a1 - a0) / 2 / nl
            if self:distance(b.x + fx * middle, b.z + fz * middle) < sqrt(half * half + hw * hw) + enough then
                for a = a0, a1 do
                    local along = -rear + length * a / nl
                    local x, z, w = b.x + fx * along, b.z + fz * along, 0
                    while w <= nw do
                        local across = -hw + width * w / nw
                        local d = self:distance(x + lx * across, z + lz * across)
                        if d < gap then return false end
                        w = w + 1 + max(0, floor((d - enough) / apart))
                    end
                end
            end
            if tick then tick(0) end
            a0 = a1 + 1
        end
    end
    return true
end

return Obstacles
