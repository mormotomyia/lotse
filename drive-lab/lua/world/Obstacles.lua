--[[
drive-lab - Obstacles
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Free polygons the user draws (convex or not). tests/test_obstacles.lua describes them.
  distance(x, z)        m to the nearest obstacle, negative inside one; from a grid of `cell` m around the polygons
                        (up to `reach` m out; farther counts as `reach`)
  clearance(boxes)      the smallest distance of an outline (boxes { x, z, yaw, front, rear, width }) to the obstacles,
                        sampled on and in the boxes every `sampleStep` m
  outlineClear(boxes, gap)  clearance >= gap
]]

local Obstacles = {}
Obstacles.__index = Obstacles

Obstacles.DEFAULTS = { cell = 0.25, reach = 6, sampleStep = 0.5 }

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

--- the exact signed distance (slow; used to fill the grid)
function Obstacles.exactDistance(polygons, x, z)
    local best = math.huge
    local isIn = false
    for _, poly in ipairs(polygons) do
        if #poly >= 3 then
            if inside(x, z, poly) then isIn = true end
            for i = 1, #poly do
                best = math.min(best, segDist2(x, z, poly[i], poly[i % #poly + 1]))
            end
        end
    end
    local d = math.sqrt(best)
    return isIn and -d or d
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
    -- per polygon only the cells within reach of its box (the rest stays `reach`)
    local grid = {}
    for i = 0, self.nx * self.nz - 1 do grid[i] = r end
    for _, poly in ipairs(self.polygons) do
        local pminX, pminZ, pmaxX, pmaxZ = math.huge, math.huge, -math.huge, -math.huge
        for _, p in ipairs(poly) do
            pminX, pmaxX = math.min(pminX, p.x), math.max(pmaxX, p.x)
            pminZ, pmaxZ = math.min(pminZ, p.z), math.max(pmaxZ, p.z)
        end
        local i0, i1 = math.floor((pminX - r - self.x0) / c), math.ceil((pmaxX + r - self.x0) / c)
        local j0, j1 = math.floor((pminZ - r - self.z0) / c), math.ceil((pmaxZ + r - self.z0) / c)
        for i = math.max(0, i0), math.min(self.nx - 1, i1) do
            local x = self.x0 + i * c
            for j = math.max(0, j0), math.min(self.nz - 1, j1) do
                local z = self.z0 + j * c
                local d = Obstacles.exactDistance({ poly }, x, z)
                local k = i * self.nz + j
                if d < grid[k] then grid[k] = d end
            end
        end
    end
    self.grid = grid
    return self
end

--- m to the nearest obstacle (negative inside), bilinear from the grid; `reach` far away
function Obstacles:distance(x, z)
    if self.grid == nil then
        return self.reach
    end
    local fx, fz = (x - self.x0) / self.cell, (z - self.z0) / self.cell
    local i, j = math.floor(fx), math.floor(fz)
    if i < 0 or j < 0 or i >= self.nx - 1 or j >= self.nz - 1 then
        return self.reach
    end
    local u, v = fx - i, fz - j
    local g, nz = self.grid, self.nz
    local a, b = g[i * nz + j], g[(i + 1) * nz + j]
    local c, d = g[i * nz + j + 1], g[(i + 1) * nz + j + 1]
    return (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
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

function Obstacles:outlineClear(boxes, gap)
    return self:clearance(boxes) >= (gap or 0)
end

return Obstacles
