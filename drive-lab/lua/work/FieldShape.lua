--[[
drive-lab - work.FieldShape (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A field of the map as the crews need it: a rectangle in a frame of its own, with what still stands on it
(features/field_in_game.feature).

FieldShape.rectangle(points { x, z }) -> rect, or nil, why, code ("tooSmall", "notRectangular")
  rect = { x, z (its middle), yaw (along its long side), length, across }: no part of its sides is outside the field; a corner may be
FieldShape.look(rect, stands) -> { u0, u1, v0, v1 (the crop that stands: m from the middle, across to the left and along),
                                   looks (how often it was asked) }, or nil: nothing stands
  stands(x, z): does crop stand there, ready or not (on the map). Asked at some places only, from each side inwards until crop
  begins; a strip left standing by itself, narrower than `thick`, does not count. Hands on by team.Thinking
FieldShape.strip(rect, isFree) -> m beyond the field's edge that may be driven on, all round (0 .. most)
  isFree(x, z, yaw, long, deep): does nothing stand there (on the map; a box `long` m along yaw, `deep` m across). In a job it hands on
FieldShape.headland(rect, standing, strip) -> m that are cut all round (0: nothing is cut, the chopper cuts the headland itself:
  team.Headland), or nil, why, code ("headlandStands": a part of it is cut, "nothingStands")
FieldShape.open(rect, isFree, strip) -> m of open ground beyond the strip all round (`open`), or nil: something is in the way
  somewhere (features/headland.feature: a full one leaves over the edge there)
FieldShape.of(map) -> field, or nil, why, code: all of the above, one after the other; in a job it hands on. map = {
  points, stands, isFree, litres, width, from: as above and below; roundsCut: so many rounds of the header's width are cut
  (nil: it is looked up; 0: nothing) }. Nothing cut: the field has roundsCut = 0, and openAround (FieldShape.open)
FieldShape.field(rect, standing, q) -> field as world.CropField has it, with at = { x, z, yaw }: where on the map its frame lies
  q = { width (the header's), headland (m, cut all round), strip (m beyond the field's edge that may be driven on), litres (per m^2),
  from = { x, z }: where the chopper is: it begins at the nearest corner; roundsCut, openAround: as they are given on }
]]
local Thinking = require("team.Thinking")

local FieldShape = {}
FieldShape.DEFAULTS = {
    least = 60,                 -- m: a shorter side has no room for a crew
    off = 4,                    -- m the edge may come in from the straight line
    corner = 14,                -- m a corner may be cut off ...
    round = 20,                 -- ... within so many m of it the edge does not count as a side
    lines = 9,                  -- places along each side it is looked from
    coarse = 2, fine = 0.5,     -- m between the looks: until there is crop, then back to where it begins
    thick = 1.5,                -- m of crop one behind the other: less is a strip left by itself
    lookCosts = 4,              -- units of team.Thinking
    strip = 4, band = 1, piece = 6, -- m beyond the edge it looks at most; in bands so deep, in pieces so long
    boxCosts = 8,
    nothingCut = 1,             -- m: less cut all round than that is nothing (twice how finely the crop is looked for)
    open = 20,                  -- m of open ground beyond the strip round a field with nothing cut (as the lab has it,
                                -- tests/test_headland.lua)
    turns = 22,                 -- m round the crop, headland and strip, they need to turn (measured in the lab with a 7.5 m
                                -- header, Fendt 1050 and Cargos 750: 22 is enough, 18 is not)
}

local sin, cos, abs, min, max, sqrt, huge = math.sin, math.cos, math.abs, math.min, math.max, math.sqrt, math.huge

--- the convex hull, one way round
local function hull(points)
    local p = {}
    for i, q in ipairs(points) do p[i] = q end
    table.sort(p, function(a, b) if a.x ~= b.x then return a.x < b.x end return a.z < b.z end)
    local function half(from, to, by)
        local h = {}
        for i = from, to, by do
            local q = p[i]
            while #h >= 2 and (h[#h].x - h[#h - 1].x) * (q.z - h[#h - 1].z) - (h[#h].z - h[#h - 1].z) * (q.x - h[#h - 1].x) <= 0 do
                h[#h] = nil
            end
            h[#h + 1] = q
        end
        h[#h] = nil
        return h
    end
    local out = half(1, #p, 1)
    for _, q in ipairs(half(#p, 1, -1)) do out[#out + 1] = q end
    return out
end

--- a place on the map from u (to the left of yaw) and v (along it), m from the middle
local function onMap(rect, u, v)
    local s, c = sin(rect.yaw), cos(rect.yaw)
    return rect.x + u * c + v * s, rect.z - u * s + v * c
end

function FieldShape.rectangle(points)
    local D, best = FieldShape.DEFAULTS, nil
    local h = hull(points)
    if #h < 3 then return nil, "the field has no area", "tooSmall" end
    -- the smallest rectangle round it: one of its sides lies on one of the hull's
    for i, a in ipairs(h) do
        local b = h[i % #h + 1]
        local yaw = math.atan2(b.x - a.x, b.z - a.z)
        local s, c = sin(yaw), cos(yaw)
        local u0, u1, v0, v1 = huge, -huge, huge, -huge
        for _, p in ipairs(h) do
            local u, v = p.x * c - p.z * s, p.x * s + p.z * c
            u0, u1, v0, v1 = min(u0, u), max(u1, u), min(v0, v), max(v1, v)
        end
        if not best or (u1 - u0) * (v1 - v0) < best.area - 1e-6 then
            best = { area = (u1 - u0) * (v1 - v0), yaw = yaw, u0 = u0, u1 = u1, v0 = v0, v1 = v1 }
        end
    end
    if best.u1 - best.u0 > best.v1 - best.v0 then
        -- (along the long side: a quarter turn)
        best = { yaw = best.yaw + math.pi / 2, u0 = -best.v1, u1 = -best.v0, v0 = best.u0, v1 = best.u1 }
    end
    best.yaw = math.atan2(sin(best.yaw), cos(best.yaw))
    if best.u1 - best.u0 < D.least then
        return nil, string.format("the field is too small: %.0f m wide, a crew needs %.0f m", best.u1 - best.u0, D.least), "tooSmall"
    end
    -- how far each side comes in, and each corner
    local s, c = sin(best.yaw), cos(best.yaw)
    local into = { u0 = 0, u1 = 0, v0 = 0, v1 = 0 }
    local corners = { { best.u0, best.v0 }, { best.u0, best.v1 }, { best.u1, best.v0 }, { best.u1, best.v1 } }
    local toCorner = { huge, huge, huge, huge }
    for i, a in ipairs(points) do
        local b = points[i % #points + 1]
        local n = max(1, math.ceil(sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)))
        for k = 0, n - 1 do
            local x, z = a.x + (b.x - a.x) * k / n, a.z + (b.z - a.z) * k / n
            local u, v = x * c - z * s, x * s + z * c
            for m, q in ipairs(corners) do toCorner[m] = min(toCorner[m], (u - q[1]) ^ 2 + (v - q[2]) ^ 2) end
            local side, off = "u0", u - best.u0
            if best.u1 - u < off then side, off = "u1", best.u1 - u end
            if v - best.v0 < off then side, off = "v0", v - best.v0 end
            if best.v1 - v < off then side, off = "v1", best.v1 - v end
            local near = side:sub(1, 1) == "u" and min(v - best.v0, best.v1 - v) or min(u - best.u0, best.u1 - u)
            if near > D.round then into[side] = max(into[side], off) end
        end
    end
    local worst, where = 0, "its edge comes in by %.0f m from a straight line, %.0f m are allowed"
    for _, off in pairs(into) do worst = max(worst, off) end
    local most = D.off
    if worst <= D.off then
        worst, most, where = 0, D.corner, "a corner is missing by %.0f m, %.0f m are allowed"
        for m = 1, 4 do worst = max(worst, sqrt(toCorner[m])) end
    end
    if worst > most then return nil, "the field is not a rectangle: " .. string.format(where, worst, most), "notRectangular" end
    local u0, u1, v0, v1 = best.u0 + into.u0, best.u1 - into.u1, best.v0 + into.v0, best.v1 - into.v1
    local u, v = (u0 + u1) / 2, (v0 + v1) / 2
    return { x = u * c + v * s, z = -u * s + v * c, yaw = best.yaw, across = u1 - u0, length = v1 - v0 }
end

function FieldShape.look(rect, stands)
    local D, looks = FieldShape.DEFAULTS, 0
    local function at(u, v)
        looks = looks + 1
        Thinking.spend(D.lookCosts)
        local x, z = onMap(rect, u, v)
        return stands(x, z)
    end
    local whole = { u0 = -rect.across / 2, u1 = rect.across / 2, v0 = -rect.length / 2, v1 = rect.length / 2 }
    --- from a side of it inwards, the other way within `box`: where crop begins, the outermost of all lines; nil: nowhere
    local function from(side, box)
        local along = side:sub(1, 1) == "u" and "v" or "u"
        local edge, inwards = whole[side], side:sub(2) == "0" and 1 or -1
        local far = (side:sub(1, 1) == "u" and rect.across or rect.length)
        local least
        for n = 1, D.lines do
            local other = box[along .. "0"] + (box[along .. "1"] - box[along .. "0"]) * (n - 0.5) / D.lines
            local function crop(d)
                local w = edge + inwards * d
                if along == "v" then return at(w, other) end
                return at(other, w)
            end
            local d = D.coarse / 2
            while d < (least or far) do
                if crop(d) and crop(d + D.thick) then
                    local back = d
                    while back - D.fine > d - D.coarse and crop(back - D.fine) do back = back - D.fine end
                    least = min(least or huge, max(0, back))
                    break
                end
                d = d + D.coarse
            end
        end
        return least and edge + inwards * least
    end
    -- (twice: what stands may be a small piece in the middle, seen by few lines of the whole field's)
    local box = whole
    for _ = 1, 2 do
        local next2 = { u0 = from("u0", box), u1 = from("u1", box), v0 = from("v0", box), v1 = from("v1", box) }
        if not (next2.u0 and next2.u1 and next2.v0 and next2.v1) or next2.u1 - next2.u0 < D.thick or next2.v1 - next2.v0 < D.thick then
            return nil
        end
        box = next2
    end
    box.looks = looks
    return box
end

function FieldShape.strip(rect, isFree)
    local D = FieldShape.DEFAULTS
    local function bandIsFree(d)
        for _, side in ipairs({ { rect.across / 2, 0, rect.length, 1, 0 }, { -rect.across / 2, 0, rect.length, -1, 0 },
                                { 0, rect.length / 2, rect.across, 0, 1 }, { 0, -rect.length / 2, rect.across, 0, -1 } }) do
            local long, along = side[3], side[4] ~= 0
            local n = math.ceil(long / D.piece)
            for i = 1, n do
                local on = -long / 2 + long * (i - 0.5) / n
                local x, z = onMap(rect, side[1] + side[4] * (d + D.band / 2) + (along and 0 or on), side[2] + side[5] * (d + D.band / 2) + (along and on or 0))
                Thinking.spend(D.boxCosts)
                if not isFree(x, z, rect.yaw + (along and 0 or math.pi / 2), long / n, D.band) then return false end
            end
        end
        return true
    end
    local d = 0
    while d < D.strip and bandIsFree(d) do d = d + D.band end
    return d
end

function FieldShape.headland(rect, standing, strip)
    local need = FieldShape.DEFAULTS.turns - (strip or 0)
    if not standing then return nil, "nothing stands on the field any more", "nothingStands" end
    local cut = min(standing.u0 + rect.across / 2, rect.across / 2 - standing.u1, standing.v0 + rect.length / 2, rect.length / 2 - standing.v1)
    if cut < FieldShape.DEFAULTS.nothingCut then return 0 end
    if cut < need then
        return nil, string.format("the headland has to be cut first: %.0f m round the field, %.0f m are", need, max(0, cut)), "headlandStands"
    end
    return cut
end

function FieldShape.open(rect, isFree, strip)
    local D = FieldShape.DEFAULTS
    for _, side in ipairs({ { rect.across / 2, 0, rect.length, 1, 0 }, { -rect.across / 2, 0, rect.length, -1, 0 },
                            { 0, rect.length / 2, rect.across, 0, 1 }, { 0, -rect.length / 2, rect.across, 0, -1 } }) do
        local long, along = side[3], side[4] ~= 0
        local n = math.ceil(long / D.piece)
        for i = 1, n do
            local on = -long / 2 + long * (i - 0.5) / n
            local d = strip + D.open / 2
            local x, z = onMap(rect, side[1] + side[4] * d + (along and 0 or on), side[2] + side[5] * d + (along and on or 0))
            Thinking.spend(D.boxCosts)
            if not isFree(x, z, rect.yaw + (along and 0 or math.pi / 2), long / n, D.open) then return nil end
        end
    end
    return D.open
end

function FieldShape.field(rect, standing, q)
    local best, nearest
    local um, vm = (standing.u0 + standing.u1) / 2, (standing.v0 + standing.v1) / 2
    local wide, long = standing.u1 - standing.u0, standing.v1 - standing.v0
    -- the first row may begin at each corner: along the side with the rest of the crop on its right
    for turn = 0, 3 do
        local yaw = rect.yaw + turn * math.pi / 2
        local across, length = wide, long
        if turn % 2 == 1 then across, length = long, wide end
        local mx, mz = onMap(rect, um, vm)
        local s, c = sin(yaw), cos(yaw)
        local left = across / 2 - q.width / 2
        local x, z = mx + left * c - length / 2 * s, mz - left * s - length / 2 * c
        local d = q.from and (q.from.x - x) ^ 2 + (q.from.z - z) ^ 2 or turn
        if not best or d < nearest then
            nearest = d
            best = { pattern = "spiral", across = across, length = length, width = q.width, headland = q.headland, strip = q.strip or 0,
                     litresPerSquareMetre = q.litres, at = { x = x, z = z, yaw = math.atan2(s, c) }, roundsCut = q.roundsCut,
                     openAround = q.openAround }
        end
    end
    return best
end

function FieldShape.of(map)
    local rect, why, code = FieldShape.rectangle(map.points)
    if not rect then return nil, why, code end
    local standing = FieldShape.look(rect, map.stands)
    if standing and map.roundsCut == 0 then
        -- (as it was said: nothing is cut)
        standing = { u0 = -rect.across / 2, u1 = rect.across / 2, v0 = -rect.length / 2, v1 = rect.length / 2 }
    elseif standing and map.roundsCut then
        -- (as it was said: what stands there yet is not looked at)
        local cut = map.roundsCut * map.width
        standing = { u0 = max(standing.u0, cut - rect.across / 2), u1 = min(standing.u1, rect.across / 2 - cut),
                     v0 = max(standing.v0, cut - rect.length / 2), v1 = min(standing.v1, rect.length / 2 - cut) }
    end
    local strip = FieldShape.strip(rect, map.isFree)
    local headland
    headland, why, code = FieldShape.headland(rect, standing, strip)
    if not headland then return nil, why, code end
    local roundsCut, open
    if headland == 0 then roundsCut, open = 0, FieldShape.open(rect, map.isFree, strip) end
    return FieldShape.field(rect, standing, { width = map.width, headland = headland, strip = strip, litres = map.litres, from = map.from,
                                              roundsCut = roundsCut, openAround = open })
end

--- a place on the map as seen from at = { x, z, yaw }, and back
function FieldShape.seenFrom(at, x, z)
    local s, c, dx, dz = sin(at.yaw), cos(at.yaw), x - at.x, z - at.z
    return dx * c - dz * s, dx * s + dz * c
end
function FieldShape.onMap(at, x, z)
    local s, c = sin(at.yaw), cos(at.yaw)
    return at.x + x * c + z * s, at.z - x * s + z * c
end

return FieldShape
