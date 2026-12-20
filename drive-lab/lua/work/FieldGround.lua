--[[
drive-lab - work.FieldGround (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The fields as they lie on the ground now (features/field_ground.feature). The map's own outlines never change: whoever parts a
field, puts some together or makes a new one sees it only in the ground.

FieldGround.survey(q) -> fields { { id, name, points { x, z } (its outline), x, z (a place on it, near its middle), area (ha),
                                    of = { the map's fields it is made of }, part (true: one of several, "12a") } ... }, from north
                                    to south and west to east
  q = { size (m: the map reaches from -size/2 to size/2), isGround(x, z): is there field ground, where he may work,
        mapFields = { { id, points } ... } }            in a job of team.Thinking it hands on
  Names: "12" as the map has it; parted: "12a", "12b" ...; put together: "1+2"; where the map has none: "N1", "N2" ...
FieldGround.start(thinking, q) -> job     the survey as a job of team.Thinking, a little each frame; job.result[1]: the fields
FieldGround.outline(isGround, x, z, half) -> points, area (m^2), key, or nil: no field ground at x, z
  half: the map's half size. Found by following the edge, the ground on the right; places that only touch at a corner are two.
  Holes in it (a pole, a hut) are not seen. key: the same for the same piece of ground, wherever on it one begins
FieldGround.at(fields, x, z) -> the field there, or nil
FieldGround.thinned(points, most) -> fewer points: the outline is off by `most` m at most
]]
local Places = require("order.Places")
local Thinking = require("team.Thinking")

local FieldGround = {}
FieldGround.DEFAULTS = {
    grid = 0.5,                 -- m between the places looked at along an edge, as fine as the game's ground is (a map of 2 or
                                -- 4 km: 0.5 m): the narrowest gap there is parts a field
    step = 20,                  -- m between the places where a field is looked for
    beside = 3,                 -- m: so near a field that is known already no other one is looked for
    least = 1000,               -- m^2: less is no field
    straight = 0.8,             -- m the outline may be off when its points are thinned out (a slanted edge comes in steps of `grid`)
    share = 0.05,               -- of a field of the map lies on it: it is named after that one
    samples = 16,               -- places each way a field of the map is looked at, for the names
    row = 60,                   -- m: fields that begin so near each other from north to south are beside each other
    inside = 5,                 -- m round the place near its middle that are to be field ground too
}

local abs, floor, max, min, sqrt, huge = math.abs, math.floor, math.max, math.min, math.sqrt, math.huge

--- how far p is from the line a - b
local function off(p, a, b)
    local dx, dz = b.x - a.x, b.z - a.z
    local l = sqrt(dx * dx + dz * dz)
    if l < 1e-9 then return sqrt((p.x - a.x) ^ 2 + (p.z - a.z) ^ 2) end
    return abs((p.x - a.x) * dz - (p.z - a.z) * dx) / l
end

--- fewer points: each of the others lies within `most` of the line between its neighbours (Douglas, Peucker)
function FieldGround.thinned(points, most)
    local n = #points
    if n < 5 then return points end
    -- (round: from the first one to the one farthest from it, and back)
    local far, best = 1, -1
    for i, p in ipairs(points) do
        local d = (p.x - points[1].x) ^ 2 + (p.z - points[1].z) ^ 2
        if d > best then far, best = i, d end
    end
    local keep, todo = { [1] = true, [far] = true }, { { 1, far }, { far, n + 1 } }
    while #todo > 0 do
        local from, to = todo[#todo][1], todo[#todo][2]
        todo[#todo] = nil
        local a, b = points[from], points[(to - 1) % n + 1]
        local at, worst = nil, most
        for i = from + 1, to - 1 do
            local d = off(points[i], a, b)
            if d > worst then at, worst = i, d end
        end
        Thinking.spend((to - from) / 100)
        if at then
            keep[at] = true
            todo[#todo + 1], todo[#todo + 2] = { from, at }, { at, to }
        end
    end
    local out = {}
    for i, p in ipairs(points) do if keep[i] then out[#out + 1] = p end end
    return out
end

-- ways along the edge: 0 to +x, 1 to +z, 2 to -x, 3 to -z; the cell ahead on the right, and on the left, from the corner (i, j)
-- of the cells (cell i, j lies between the corners i, j and i + 1, j + 1)
local ON_X, ON_Z = { [0] = 1, 0, -1, 0 }, { [0] = 0, 1, 0, -1 }
local RIGHT_X, RIGHT_Z = { [0] = 0, -1, -1, 0 }, { [0] = 0, 0, -1, -1 }
local LEFT_X, LEFT_Z = { [0] = 0, 0, -1, -1 }, { [0] = -1, 0, 0, -1 }

--- once round along the edge, from the left side of cell (i, j) on -> points, twice the area in cells (< 0: round a hole),
--- the key, and how far to the left it comes in row j
local function follow(cell, i, j, g)
    local points, x, z, d = {}, i, j + 1, 3
    local area, left, top, topAt, steps = 0, i, huge, huge, 0
    local before
    repeat
        local nx, nz = x + ON_X[d], z + ON_Z[d]
        area = area + x * nz - nx * z
        -- (the far side of a hole in row j: down along it, the ground on the right is to its left)
        if d == 1 and z == j then left = min(left, x) end
        if min(z, nz) < top or min(z, nz) == top and min(x, nx) < topAt then top, topAt = min(z, nz), min(x, nx) end
        -- (the middle of each piece of edge, so that a slanted edge is no staircase; on a straight one the first and the last)
        local p = { x = (x + nx) / 2 * g, z = (z + nz) / 2 * g, d = d }
        local n = #points
        if before == d and n > 1 and points[n - 1].d == d then points[n] = p else points[n + 1] = p end
        before, x, z = d, nx, nz
        if not cell(x + RIGHT_X[d], z + RIGHT_Z[d]) then d = (d + 1) % 4
        elseif cell(x + LEFT_X[d], z + LEFT_Z[d]) then d = (d + 3) % 4 end
        steps = steps + 1
        if steps % 16 == 0 then Thinking.spend(16) end
    until x == i and z == j + 1 and d == 3
    return points, area, top .. ":" .. topAt, left
end

function FieldGround.outline(isGround, x, z, half)
    local D = FieldGround.DEFAULTS
    local g = D.grid
    local function cell(i, j)
        local cx, cz = (i + 0.5) * g, (j + 0.5) * g
        return abs(cx) < half and abs(cz) < half and isGround(cx, cz)
    end
    local i, j = floor(x / g), floor(z / g)
    if not cell(i, j) then return nil end
    while true do
        -- (to the left as far as the edge; round a hole there: on from its other side)
        while cell(i - 1, j) do i = i - 1 end
        local points, area, key, left = follow(cell, i, j, g)
        if area > 0 then
            local out = {}
            for n, p in ipairs(FieldGround.thinned(points, D.straight)) do out[n] = { x = p.x, z = p.z } end
            return out, area / 2 * g * g, key
        end
        i = left - 1
    end
end

local function boxOf(points)
    local b = { x0 = huge, x1 = -huge, z0 = huge, z1 = -huge }
    for _, p in ipairs(points) do b.x0, b.x1, b.z0, b.z1 = min(b.x0, p.x), max(b.x1, p.x), min(b.z0, p.z), max(b.z1, p.z) end
    return b
end

--- a field whose outline is nearer than `beside` to the place, or round it
local function known(fields, x, z, beside)
    for _, f in ipairs(fields) do
        local b = f.box
        if x > b.x0 - beside and x < b.x1 + beside and z > b.z0 - beside and z < b.z1 + beside then
            Thinking.spend(#f.points / 50)
            if Places.distance(f, x, z) <= beside then return f end
        end
    end
end

function FieldGround.at(fields, x, z)
    for _, f in ipairs(fields) do if Places.distance(f, x, z) == 0 then return f end end
end

--- a place on it, as near its middle as there is one with field ground all round
local function middle(field, isGround, x, z)
    local D, b, points = FieldGround.DEFAULTS, field.box, field.points
    local mx, mz, area = 0, 0, 0
    for i, p in ipairs(points) do
        local q = points[i % #points + 1]
        local a = p.x * q.z - q.x * p.z
        mx, mz, area = mx + (p.x + q.x) * a, mz + (p.z + q.z) * a, area + a
    end
    mx, mz = mx / (3 * area), mz / (3 * area)
    local function good(px, pz)
        Thinking.spend(5 + #points / 50)
        if Places.distance(field, px, pz) > 0 then return false end
        for _, d in ipairs({ { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            if not isGround(px + d[1] * D.inside, pz + d[2] * D.inside) then return false end
        end
        return true
    end
    if good(mx, mz) then return mx, mz end
    local places, n = {}, D.samples
    for i = 1, n do
        for j = 1, n do
            local px, pz = b.x0 + (b.x1 - b.x0) * (i - 0.5) / n, b.z0 + (b.z1 - b.z0) * (j - 0.5) / n
            places[#places + 1] = { x = px, z = pz, d = (px - mx) ^ 2 + (pz - mz) ^ 2 }
        end
    end
    table.sort(places, function(p, q) if p.d ~= q.d then return p.d < q.d end if p.x ~= q.x then return p.x < q.x end return p.z < q.z end)
    for _, p in ipairs(places) do if good(p.x, p.z) then return p.x, p.z end end
    return x, z
end

--- which of the map's fields it is made of
local function made(fields, mapFields)
    local D = FieldGround.DEFAULTS
    for _, m in ipairs(mapFields) do
        local b, n, on = boxOf(m.points), 0, {}
        for i = 1, D.samples do
            for j = 1, D.samples do
                local x, z = b.x0 + (b.x1 - b.x0) * (i - 0.5) / D.samples, b.z0 + (b.z1 - b.z0) * (j - 0.5) / D.samples
                if Places.distance(m, x, z) == 0 then
                    n = n + 1
                    local f = known(fields, x, z, 0)
                    if f then on[f] = (on[f] or 0) + 1 end
                end
            end
            Thinking.spend(8)
        end
        for f, hits in pairs(on) do
            if hits / n >= D.share then f.of[#f.of + 1] = m.id end
            -- (a small piece of a field is still one of that)
            if not f.most or hits / n > f.most.share then f.most = { id = m.id, share = hits / n } end
        end
    end
    for _, f in ipairs(fields) do
        if #f.of == 0 and f.most then f.of[1] = f.most.id end
        table.sort(f.of)
    end
end

--- from north to south, those beside each other from west to east
local function inOrder(fields)
    local function before(a, b, first, second)
        if a.box[first] ~= b.box[first] then return a.box[first] < b.box[first] end
        return a.box[second] < b.box[second]
    end
    table.sort(fields, function(a, b) return before(a, b, "z0", "x0") end)
    local out, row, from = {}, {}, nil
    local function done()
        table.sort(row, function(a, b) return before(a, b, "x0", "z0") end)
        for _, f in ipairs(row) do out[#out + 1] = f end
        row = {}
    end
    for _, f in ipairs(fields) do
        if from and f.box.z0 - from > FieldGround.DEFAULTS.row then done() end
        if #row == 0 then from = f.box.z0 end
        row[#row + 1] = f
    end
    done()
    return out
end

local function letter(n)
    local out = ""
    while n > 0 do
        out = string.char(97 + (n - 1) % 26) .. out
        n = floor((n - 1) / 26)
    end
    return out
end

local function named(fields)
    local same, count = {}, {}
    for _, f in ipairs(fields) do
        f.name = table.concat(f.of, "+")
        same[f.name] = (same[f.name] or 0) + 1
    end
    for _, f in ipairs(fields) do
        local base = f.name
        count[base] = (count[base] or 0) + 1
        if base == "" then f.name = "N" .. count[base]
        elseif same[base] > 1 then f.name, f.part = base .. letter(count[base]), true end
        f.id = f.name
    end
end

function FieldGround.survey(q)
    local D, half, fields, seen = FieldGround.DEFAULTS, q.size / 2, {}, {}
    for z = -half + D.step / 2, half, D.step do
        for x = -half + D.step / 2, half, D.step do
            if not known(fields, x, z, D.beside) and q.isGround(x, z) then
                local points, area, key = FieldGround.outline(q.isGround, x, z, half)
                if points and not seen[key] then
                    seen[key] = true
                    if area >= D.least then
                        local f = { points = points, area = area / 10000, box = boxOf(points), of = {} }
                        f.x, f.z = middle(f, q.isGround, x, z)
                        fields[#fields + 1] = f
                    end
                end
            end
            Thinking.spend(1)
        end
    end
    made(fields, q.mapFields or {})
    fields = inOrder(fields)
    named(fields)
    for _, f in ipairs(fields) do f.box, f.most = nil, nil end
    return fields
end

function FieldGround.start(thinking, q)
    return thinking:start(function() return FieldGround.survey(q) end)
end

return FieldGround
