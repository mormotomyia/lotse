--[[
drive-lab - traffic.Grid
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The spatial hash of the reservations (traffic.Traffic): square cells of `size` m. A vehicle registers the points of
its way one by one, each as a square of half size r round it (it marks every cell the square touches, at most 2 x 2
when r < size / 2). Per cell and vehicle a record { n (points), lo, hi (the lowest and highest point index; lo..hi
may hold more points than are in the cell: a superset, which is enough to search) }.
]]

local Grid = {}
Grid.__index = Grid

local floor = math.floor

function Grid.new(size)
    return setmetatable({ size = size, cells = {} }, Grid)
end

--- the cell's key (cell indices within +-2^20)
local function key(cx, cz)
    return (cx + 1048576) * 2097152 + (cz + 1048576)
end
Grid.key = key

function Grid:add(id, k, x, z, r)
    local size, cells = self.size, self.cells
    local cx0, cx1 = floor((x - r) / size), floor((x + r) / size)
    local cz0, cz1 = floor((z - r) / size), floor((z + r) / size)
    for cx = cx0, cx1 do
        for cz = cz0, cz1 do
            local kk = key(cx, cz)
            local cell = cells[kk]
            if cell == nil then
                cell = {}
                cells[kk] = cell
            end
            local rec = cell[id]
            if rec == nil then
                cell[id] = { n = 1, lo = k, hi = k }
            else
                rec.n = rec.n + 1
                if k > rec.hi then rec.hi = k end
                if k < rec.lo then rec.lo = k end
            end
        end
    end
end

function Grid:remove(id, k, x, z, r)
    local size, cells = self.size, self.cells
    local cx0, cx1 = floor((x - r) / size), floor((x + r) / size)
    local cz0, cz1 = floor((z - r) / size), floor((z + r) / size)
    for cx = cx0, cx1 do
        for cz = cz0, cz1 do
            local kk = key(cx, cz)
            local cell = cells[kk]
            local rec = cell and cell[id]
            if rec then
                rec.n = rec.n - 1
                if rec.n <= 0 then
                    cell[id] = nil
                    if next(cell) == nil then cells[kk] = nil end
                elseif rec.lo == k then
                    rec.lo = k + 1
                end
            end
        end
    end
end

--- the cell at cell indices (cx, cz), or nil
function Grid:cell(cx, cz)
    return self.cells[key(cx, cz)]
end

return Grid
