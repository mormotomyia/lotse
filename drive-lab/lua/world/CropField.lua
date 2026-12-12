--[[
drive-lab - world.CropField (simulation: the field)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Standing maize in rows side by side, in squares of `cell` m. The first row begins at (0, 0) and goes along +z, the
next ones lie beside it towards -x; everything at larger x is harvested, and the headland round the rows too. Beyond
the last row the maize goes on (nobody harvests it here).
field = { rows, length (m), width (m, of a row), headland (m), strip (m outside that may be driven on),
litresPerSquareMetre }
]]
local CropField = {}
CropField.__index = CropField
CropField.CELL = 0.5
CropField.BEYOND = 20           -- m of standing maize beyond the last row

local sin, cos, floor, max, min = math.sin, math.cos, math.floor, math.max, math.min

function CropField.new(field)
    local self = setmetatable({}, CropField)
    self.field = field
    self.left = field.width / 2                                 -- the rows' edge towards the harvested ground
    self.right = self.left - field.rows * field.width           -- and the last row's far edge
    self.nx = math.ceil((self.left - self.right + CropField.BEYOND) / CropField.CELL)
    self.nz = math.ceil(field.length / CropField.CELL)
    self.cut, self.nCut = {}, 0
    self.nRows = floor((self.left - self.right) / CropField.CELL + 0.5) * self.nz
    return self
end

--- the squares whose middle is in the box { x, z, yaw, front, rear, width }: f(square) each
function CropField:each(b, f)
    local C = CropField.CELL
    local fx, fz = sin(b.yaw), cos(b.yaw)
    local r = math.sqrt(max(b.front, b.rear) ^ 2 + (b.width / 2) ^ 2)
    local i0, i1 = max(0, floor((self.left - b.x - r) / C)), min(self.nx - 1, floor((self.left - b.x + r) / C))
    local j0, j1 = max(0, floor((b.z - r) / C)), min(self.nz - 1, floor((b.z + r) / C))
    for i = i0, i1 do
        local dx = self.left - (i + 0.5) * C - b.x
        for j = j0, j1 do
            local dz = (j + 0.5) * C - b.z
            local along, side = dx * fx + dz * fz, dx * fz - dz * fx
            if along <= b.front and along >= -b.rear and math.abs(side) <= b.width / 2 then f(i * self.nz + j) end
        end
    end
end

--- harvests what stands under the header -> m^2
function CropField:harvest(header)
    local n = 0
    self:each(header, function(k)
        if not self.cut[k] then self.cut[k] = true; n = n + 1 end
    end)
    self.nCut = self.nCut + n
    return n * CropField.CELL ^ 2
end

--- how much of it (m^2) stands where the box is
function CropField:standing(b)
    local n = 0
    self:each(b, function(k) if not self.cut[k] then n = n + 1 end end)
    return n * CropField.CELL ^ 2
end

--- the share of the rows harvested
function CropField:share() return self.nCut / self.nRows end

--- how far (m) a point is outside the field (the far side, where the maize goes on, has no edge here)
function CropField:outside(x, z)
    local F = self.field
    return max(0, x - (self.left + F.headland), -z - F.headland, z - F.length - F.headland)
end

return CropField
