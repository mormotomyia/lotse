--[[
drive-lab - world.Grass (simulation: the field only)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Standing grass in squares of `cell` m (features/mowing.feature): the rectangle { x0, x1, z0, z1 }. A mower's tools cut what
is under them while they are down.

Grass.new(block) -> grass
grass:mow(box) -> m^2 cut now; box = { x, z, yaw, front, rear, width } (sim.Vehicles: Mower:toolBoxes)
grass:stands(x, z) -> does grass still stand there (false outside the rectangle)
grass:share() -> the share of it that is cut (0 .. 1)
grass:uncut() -> { { x, z } ... } the middles of the squares still standing
]]
local Grass = {}
Grass.__index = Grass
Grass.CELL = 0.5

local sin, cos, floor, max, min = math.sin, math.cos, math.floor, math.max, math.min

function Grass.new(block)
    local self = setmetatable({ block = block, cut = {}, nCut = 0 }, Grass)
    self.nx = math.ceil((block.x1 - block.x0) / Grass.CELL)
    self.nz = math.ceil((block.z1 - block.z0) / Grass.CELL)
    return self
end

function Grass:mow(b)
    local C, B = Grass.CELL, self.block
    local fx, fz = sin(b.yaw), cos(b.yaw)
    local r = math.sqrt(max(b.front, b.rear) ^ 2 + (b.width / 2) ^ 2)
    local i0, i1 = max(0, floor((b.x - r - B.x0) / C)), min(self.nx - 1, floor((b.x + r - B.x0) / C))
    local j0, j1 = max(0, floor((b.z - r - B.z0) / C)), min(self.nz - 1, floor((b.z + r - B.z0) / C))
    local n = 0
    for i = i0, i1 do
        local dx = B.x0 + (i + 0.5) * C - b.x
        for j = j0, j1 do
            local dz = B.z0 + (j + 0.5) * C - b.z
            local along, side = dx * fx + dz * fz, dx * fz - dz * fx
            local k = i * self.nz + j
            if not self.cut[k] and along <= b.front and along >= -b.rear and math.abs(side) <= b.width / 2 then
                self.cut[k], n = true, n + 1
            end
        end
    end
    self.nCut = self.nCut + n
    return n * C * C
end

function Grass:stands(x, z)
    local C, B = Grass.CELL, self.block
    local i, j = floor((x - B.x0) / C), floor((z - B.z0) / C)
    if i < 0 or j < 0 or i >= self.nx or j >= self.nz then return false end
    return not self.cut[i * self.nz + j]
end

function Grass:share() return self.nCut / (self.nx * self.nz) end

function Grass:uncut()
    local out, C, B = {}, Grass.CELL, self.block
    for i = 0, self.nx - 1 do
        for j = 0, self.nz - 1 do
            if not self.cut[i * self.nz + j] then out[#out + 1] = { x = B.x0 + (i + 0.5) * C, z = B.z0 + (j + 0.5) * C } end
        end
    end
    return out
end

return Grass
