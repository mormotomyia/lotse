--[[
drive-lab - team.Pattern (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

In which order a chopper cuts a rectangle of maize (decided by the user 2026-12-12, features/field_pattern.feature):
  spiral  all four sides in turn, always tighter: one chopper on a field. In the middle, where a side is shorter than
          `LEAST` m, only the long sides, as in a bed (a short cut costs a corner and brings little)
  bed     the two long sides in turn, up the one and down the other, always tighter; nothing cut at the head ends:
          several choppers, a bed each (Pattern.beds splits the field)
  rows    up and down next to each other (until then; the turn between two neighbouring passes is the bed's last one)
The ground round the rectangle is harvested. In spiral and bed the harvested side is the outside, on the left all the
time, and the chopper turns to the right.

block = { x0, x1, z0, z1 } (m), width: the header's. Facing +z the left is +x.
Pattern.spiral(block, width, passes), Pattern.bed(...), Pattern.rows(...) -> list of passes
  { x, z (where the maize begins, the middle of the header), yaw, length (m of maize), side ("left" / "right": the
    harvested one), width (m of maize the header meets), standing = { x0, x1, z0, z1 } (what stands before it) }
passes: at most so many (nil: all). Pattern.beds(block, n) -> n blocks along the longer side
A pass has Pattern.at(pass, along, aside) -> x, z; Pattern.along(pass, x, z) -> along, aside (m, > 0 left)
]]
local Pattern = {}
Pattern.LEAST = 40
local sin, cos, pi, min, max = math.sin, math.cos, math.pi, math.min, math.max

function Pattern.at(p, along, aside)
    local s, c = sin(p.yaw), cos(p.yaw)
    aside = aside or 0
    return p.x + s * along + c * aside, p.z + c * along - s * aside
end

function Pattern.along(p, x, z)
    local s, c = sin(p.yaw), cos(p.yaw)
    local dx, dz = x - p.x, z - p.z
    return dx * s + dz * c, dx * c - dz * s
end

--- what is left of the block cut along its sides in turn: "right" (+z), "far" (-x), "left" (-z), "near" (+x)
local function inwards(block, width, passes, sides)
    local x0, x1, z0, z1 = block.x0, block.x1, block.z0, block.z1
    local out, w = {}, width
    local k = 0
    while x1 - x0 > 0.01 and z1 - z0 > 0.01 and not (passes and #out >= passes) do
        k = k + 1
        local side = sides[(k - 1) % #sides + 1]
        if #sides > 2 then
            local along, across = x1 - x0, z1 - z0
            if side == "right" or side == "left" then along, across = across, along end
            if along < Pattern.LEAST and along < across then k = k + 1; side = sides[(k - 1) % #sides + 1] end
        end
        local p = { side = "left", standing = { x0 = x0, x1 = x1, z0 = z0, z1 = z1 } }
        -- (the last one, narrower than the header: the header's outer edge along the maize's)
        if side == "right" then
            p.x, p.z, p.yaw, p.length, p.width = x1 - w / 2, z0, 0, z1 - z0, min(w, x1 - x0)
            x1 = x1 - w
        elseif side == "far" then
            p.x, p.z, p.yaw, p.length, p.width = x1, z1 - w / 2, -pi / 2, x1 - x0, min(w, z1 - z0)
            z1 = z1 - w
        elseif side == "left" then
            p.x, p.z, p.yaw, p.length, p.width = x0 + w / 2, z1, pi, z1 - z0, min(w, x1 - x0)
            x0 = x0 + w
        else
            p.x, p.z, p.yaw, p.length, p.width = x0, z0 + w / 2, pi / 2, x1 - x0, min(w, z1 - z0)
            z0 = z0 + w
        end
        out[#out + 1] = p
    end
    return out
end

function Pattern.spiral(block, width, passes)
    return inwards(block, width, passes, { "right", "far", "left", "near" })
end

function Pattern.bed(block, width, passes)
    return inwards(block, width, passes, { "right", "left" })
end

function Pattern.rows(block, width, passes)
    local out = {}
    local n = math.ceil((block.x1 - block.x0) / width - 0.01)
    for i = 1, min(n, passes or n) do
        local up = i % 2 == 1
        local right = block.x1 - (i - 1) * width
        out[i] = { x = right - width / 2, z = up and block.z0 or block.z1, yaw = up and 0 or pi, length = block.z1 - block.z0,
                   side = up and "left" or "right", width = min(width, right - block.x0),
                   standing = { x0 = block.x0, x1 = right, z0 = block.z0, z1 = block.z1 } }
    end
    return out
end

--- the block in n beds side by side, along its longer side
function Pattern.beds(block, n)
    local out = {}
    local w, l = block.x1 - block.x0, block.z1 - block.z0
    for i = 1, n do
        if l >= w then
            out[i] = { x0 = block.x0 + (i - 1) * w / n, x1 = block.x0 + i * w / n, z0 = block.z0, z1 = block.z1 }
        else
            out[i] = { x0 = block.x0, x1 = block.x1, z0 = block.z0 + (i - 1) * l / n, z1 = block.z0 + i * l / n }
        end
    end
    return out
end

return Pattern
