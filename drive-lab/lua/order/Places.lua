--[[
drive-lab - order.Places (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Which field a new order is for, what is to be done there, and which silo takes the crop (features/orders.feature).
The game part reads fields, crops and silos (game/FS25_Lotse/scripts/Places.lua).

field = { id, name, x, z (its middle), points = { {x, z} ... } (its border), crop (or nil: nothing to harvest there) }
crop = { name, chopped, threshed }     what becomes of it: the fill type a chopper, a combine makes of it, or nil
silo = { id, name, x, z, takes = function(fill type) }

Places.work(kind, crop) -> "chop" or "thresh": what a rig of this kind would do there; nil: neither
Places.fits(work, crop) -> does this work suit what stands there
Places.yield(work, crop) -> the fill type to be hauled, or nil
Places.distance(field, x, z) -> 0 on it, otherwise m to its border
Places.field(fields, x, z, kind) -> the one a rig there would work on: the one it stands on, otherwise the nearest one
     with something for this kind to harvest, otherwise the nearest one; nil: there is none. fields: those the player may
     work on
Places.silos(silos, field, fill, reaches) -> those that take it, the nearest one first. reaches(silo) -> false, why leaves it
     out (the crew knows no way there); none left: also why, for the nearest one that takes it
]]
local Places = {}

--- what a kind is for; a tipper is for both
local WORK = { chopper = "chop", loaderWagon = "chop", combine = "thresh", augerWagon = "thresh", hopper = "thresh" }
--- both a chopper and a combine take it, and a tipper says nothing: this one is usually chopped
local USUALLY_CHOPPED = { MAIZE = true }

function Places.yield(work, crop)
    if not crop then return nil end
    if work == "chop" then return crop.chopped end
    return crop.threshed
end

function Places.fits(work, crop) return Places.yield(work, crop) ~= nil end

function Places.work(kind, crop)
    if WORK[kind] then return WORK[kind] end
    if not crop then return "chop" end
    if crop.chopped and (USUALLY_CHOPPED[crop.name] or not crop.threshed) then return "chop" end
    return crop.threshed and "thresh" or nil
end

local function inside(points, x, z)
    local is, j = false, #points
    for i = 1, #points do
        local a, b = points[i], points[j]
        if (a.z > z) ~= (b.z > z) and x < (b.x - a.x) * (z - a.z) / (b.z - a.z) + a.x then is = not is end
        j = i
    end
    return is
end

function Places.distance(field, x, z)
    local points = field.points or {}
    if #points < 3 then return math.sqrt((field.x - x) ^ 2 + (field.z - z) ^ 2) end
    if inside(points, x, z) then return 0 end
    local best, j = math.huge, #points
    for i = 1, #points do
        local a, b = points[j], points[i]
        local dx, dz = b.x - a.x, b.z - a.z
        local length = dx * dx + dz * dz
        local t = length > 0 and math.max(0, math.min(1, ((x - a.x) * dx + (z - a.z) * dz) / length)) or 0
        best = math.min(best, (a.x + t * dx - x) ^ 2 + (a.z + t * dz - z) ^ 2)
        j = i
    end
    return math.sqrt(best)
end

function Places.field(fields, x, z, kind)
    local nearest, ripe, dNearest, dRipe = nil, nil, math.huge, math.huge
    for _, field in ipairs(fields) do
        local d = Places.distance(field, x, z)
        if d == 0 then return field end
        if d < dNearest then nearest, dNearest = field, d end
        if d < dRipe and Places.fits(Places.work(kind, field.crop), field.crop) then ripe, dRipe = field, d end
    end
    return ripe or nearest
end

function Places.silos(silos, field, fill, reaches)
    local out = {}
    if fill == nil then return out end
    local refused, nearest = nil, math.huge
    for _, silo in ipairs(silos) do
        if silo.takes(fill) then
            local distance = math.sqrt((silo.x - field.x) ^ 2 + (silo.z - field.z) ^ 2)
            local can, why
            if reaches then can, why = reaches(silo) end
            if can ~= false then
                out[#out + 1] = { silo = silo, distance = distance }
            elseif distance < nearest then
                refused, nearest = why, distance
            end
        end
    end
    table.sort(out, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        return tostring(a.silo.id) < tostring(b.silo.id)
    end)
    for n, s in ipairs(out) do out[n] = s.silo end
    if #out == 0 then return out, refused end
    return out
end

return Places
