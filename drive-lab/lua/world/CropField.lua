--[[
drive-lab - world.CropField (simulation: the field)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Standing maize, in squares of `cell` m: a rectangle `across` m wide (towards -x) and `length` m long (along +z); the
first row's middle begins at (0, 0). Round it the headland is harvested; with rows next to each other (pattern "rows")
the maize goes on beyond the last one (nobody harvests it here).
field = { beds (so many, side by side: each "bed" below; nil: one field), pattern ("rows", the default, "spiral", "bed":
team.Pattern), across (m; rows: rows x width), rows (how many
passes are cut; nil: all), length (m), width (m, of a row: the header's), headland (m), strip (m outside that may be
driven on), litresPerSquareMetre (what stands), expected (what the mod reckons with; nil: the same), gate = { x, z, yaw
(out of the field), width (20) }: at the outer edge of the strip, a road leads on from it to the yard,
unload = s a full wagon takes there, openAround (m of open ground beyond the strip all round, with a field road on it
that leads to the gate's road: features/headland.feature; nil: none) }
]]
local CropField = {}
CropField.__index = CropField
CropField.CELL = 0.5
CropField.ROAD = 30             -- m of road from the gate to the yard (wide open)
CropField.BEYOND = 20           -- m of standing maize beyond the last row

local sin, cos, floor, max, min = math.sin, math.cos, math.floor, math.max, math.min

--- toCut: m^2 that are to be harvested (nil: all)
function CropField.new(field, toCut)
    local self = setmetatable({}, CropField)
    self.field = field
    self.left = field.width / 2                                 -- the rows' edge towards the harvested ground
    self.open = (field.pattern or "rows") == "rows" and not field.beds
    self.right = self.left - (field.across or field.rows * field.width)         -- and the far edge
    self.nx = math.ceil((self.left - self.right + (self.open and CropField.BEYOND or 0)) / CropField.CELL)
    self.nz = math.ceil(field.length / CropField.CELL)
    self.cut, self.nCut = {}, 0
    self.nRows = (toCut or (self.left - self.right) * field.length) / CropField.CELL ^ 2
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

--- how far (m) a point is outside the field (the side where the maize goes on has no edge here)
function CropField:outside(x, z)
    local F = self.field
    local G = F.gate
    if G then
        -- (on the road, or in the gate)
        local dx, dz = x - G.x, z - G.z
        local on, aside = dx * sin(G.yaw) + dz * cos(G.yaw), dx * cos(G.yaw) - dz * sin(G.yaw)
        if on > -1 and math.abs(aside) <= (G.width or 20) / 2 or on > CropField.ROAD then return 0 end
    end
    -- (open ground round the field, openAround m beyond the strip: driven on as the strip)
    return max(0, max(x - (self.left + F.headland), -z - F.headland, z - F.length - F.headland,
               self.open and 0 or self.right - F.headland - x) - (F.openAround or 0))
end

return CropField
