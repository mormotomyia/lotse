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

The headland (features/headland.feature), where nothing is cut yet: from the outside inwards, with the maize on the right as
in the spiral. The first round begins at the gate and ends there (what stands beside the gate is cut last); from there its
last pass leads on over cut ground to the next corner, where the second round begins: from there on it is the spiral (the
bed after the headland), only beginning at another side.
Pattern.headland(block (all of the maize), width, { rounds, gate = { x, z, yaw (out of the field), width }, radius (of the
  chopper's bend), over (m after it until it is on its line), front (m its header's front is ahead of the point that is on its way), pattern ("spiral", "bed"), passes })
  -> passes, each with more: round (1: the outermost; those of the field inside count on), opens (nothing is cut beside it but
  the grass: the first round), through (it begins in a bend through the maize: there is no room to turn in outside), maize (m of it
  that stand: the last one of the first round), works (m along it the header stays down: as far as the first one's bend was not quite
  on the line), others (blocks that stand there besides `standing`), entry (the first one: it
  comes in by the gate; its bend begins Pattern.begins(pass) m along it)
Pattern.begins(pass) -> where along a pass its bend through the maize begins
]]
local Pattern = {}
Pattern.LEAST = 40
Pattern.ENTRY = 4               -- m: the chopper comes in so far beside the middle of the gate, away from where it drives to
local sin, cos, pi, min, max, floor = math.sin, math.cos, math.pi, math.min, math.max, math.floor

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

function Pattern.begins(p) return -p.width / 2 end

--- what is left of the block cut along its sides in turn: "right" (+z), "far" (-x), "left" (-z), "near" (+x)
--- all: every side, however short
local function inwards(block, width, passes, sides, all)
    local x0, x1, z0, z1 = block.x0, block.x1, block.z0, block.z1
    local out, w = {}, width
    local k = 0
    while x1 - x0 > 0.01 and z1 - z0 > 0.01 and not (passes and #out >= passes) do
        k = k + 1
        local side = sides[(k - 1) % #sides + 1]
        if #sides > 2 and not all then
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

local SIDES = { "right", "far", "left", "near" }        -- (as one drives round with the maize on the right)

--- the side of the field the gate is in
local function sideOf(gate)
    for s, yaw in ipairs({ pi / 2, 0, -pi / 2, pi }) do if cos(gate.yaw - yaw) > 0.7 then return s end end
end

--- four sides from side s on
local function from(s)
    local out = {}
    for k = 0, 3 do out[k + 1] = SIDES[(s + k - 1) % 4 + 1] end
    return out
end

local function shrunk(b, d) return { x0 = b.x0 + d, x1 = b.x1 - d, z0 = b.z0 + d, z1 = b.z1 - d } end

function Pattern.headland(block, width, q)
    local s, w = sideOf(q.gate), width
    -- the first round: its first pass split at the gate
    local out = inwards(block, w, 4, from(s), true)
    local first = out[1]
    local gate = Pattern.along(first, q.gate.x, q.gate.z)
    local enters = gate - min(Pattern.ENTRY, max(0, (q.gate.width or 20) / 2 - w / 2 - 1.5))        -- (its line in by the gate)
    -- (the bend ends `radius` m further on; what its header does not reach there stands until the end of the round)
    local starts, ends, works = enters + w / 2, enters + q.radius - q.front + 0.5, enters + q.radius + 0.6 * (q.over or 0)
    local corner = first.length
    first.x, first.z = Pattern.at(first, starts)
    first.length, first.entry = first.length - starts, true
    -- (its edge there is round: in three pieces, the one by the grass the shortest)
    local function rest(a)
        local pieces, reach = {}, math.sqrt((q.radius + w / 2) ^ 2 + q.front ^ 2)
        for n = 0, 2 do
            local from, to = w / 2 - (n + 1) * w / 3, w / 2 - n * w / 3
            local b = enters + q.radius - math.sqrt(reach ^ 2 - (q.radius - from) ^ 2) + 0.3
            local x0, z0 = Pattern.at(first, a - starts, from)
            local x1, z1 = Pattern.at(first, b - starts, to)
            pieces[n + 1] = { x0 = min(x0, x1), x1 = max(x0, x1), z0 = min(z0, z1), z1 = max(z0, z1) }
        end
        return pieces
    end
    -- (the pass before it goes on to the outer edge, across where it began)
    out[4].length = out[4].length + w
    for i = 1, 4 do out[i].others = rest(0) end
    local inner = shrunk(block, w)
    out[5] = { x = 0, z = 0, yaw = first.yaw, width = w, side = "left", standing = inner, others = rest(w),
               length = corner - 2 * w, maize = ends - w, works = works - w }
    out[5].x, out[5].z = Pattern.at(first, w - starts)
    for _, p in ipairs(out) do p.round, p.opens = 1, true end
    -- the rounds further in, then the field inside
    local function add(list, round, of)
        local n = {}
        for _, p in ipairs(list) do
            local side = floor(p.yaw / (pi / 2) + 0.5)
            n[side] = (n[side] or 0) + 1
            p.round = max(round - 1 + (of and n[side] or 1), out[#out].round)
            out[#out + 1] = p
        end
    end
    for round = 2, q.rounds do add(inwards(shrunk(block, (round - 1) * w), w, 4, from(s % 4 + 1), true), round) end
    inner = shrunk(block, q.rounds * w)
    local sides = from(s % 4 + 1)
    if q.pattern == "bed" then
        local long = {}
        for _, side in ipairs(sides) do if side == "right" or side == "left" then long[#long + 1] = side end end
        sides = long
    end
    add(inwards(inner, w, nil, sides), q.rounds + 1, true)
    for i, p in ipairs(out) do
        local before = out[i - 1]
        p.through = not before or before.round <= q.rounds and math.abs(cos(p.yaw - before.yaw)) < 0.7 or nil
    end
    while q.passes and #out > q.passes do out[#out] = nil end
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
