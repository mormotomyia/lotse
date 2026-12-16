--[[
drive-lab - team.Corner (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The corner through the maize (features/headland.feature): on the headland the chopper has no room behind a row to turn in. It
cuts to the end, backs straight up and goes into the next row in a bend of `radius` m, cutting as it goes. The same bend
leads it in by the gate at the very beginning. The unloaders go round on the outside, in a bend of their own.

Everything is seen from the row it leads into: along it, aside (> 0 left, the outside).
  from    where they come from: -1 out of the row before (a turn to the right), 1 in by the gate (a turn to the left)
  line    along: the line they come on (the chopper's: -width / 2)

Corner.chopper(width, radius, from, lane, over) -> C: the chopper's bend: { line, radius, from, length, lane, over }: it ends
  `lane` m further out, from there in over `over` m (in by the gate: else the inner end of its header leaves a strip at the edge)
Corner.strip(chopper, radius) -> how wide that strip is: the header is ahead of the point that is on its way
Corner.at(C, s) -> along, aside, turned (rad): the chopper s m after the beginning of its bend (< 0 before it)
Corner.along(C, along, aside) -> s: how far the chopper is when a place beside it on the outside is abeam of it
Corner.rig(line, lane (aside), radius, from, wide, over) -> a rig's bend: onto a lane `wide` m further out, from there in over
  `over` m onto its lane: { line, begins (aside: where the bend begins), ends (along: there it is on its lane), length }
Corner.points(bend, step) -> { { along, aside } }
Corner.wide(C, lateral, rig, radius) -> how far further out the rig's bend has to be so that its wagon, cutting in, stays clear of the
  chopper's header
Corner.room(C, chopper, rig, half, bend, from (aside: where the rig stands), aside (where the chopper is at the end of the row before))
  -> m from the rig's front on its way round to where the chopper's header is, then or while it backs up; huge: it gets past it
Corner.follow(C, chopper, rig, half, bend, from (as there), gap) -> the rig's place behind the chopper all through the
  bend: list, one for every STEP m of the chopper's way from the beginning of its bend on: m the rig has driven from
  `from` on, as far as it can go without getting nearer than `gap` to the chopper then or later, or past it
]]
local Thinking = require("team.Thinking")

local Corner = {}
Corner.STEP = 0.5

local sin, cos, pi, min, max, sqrt = math.sin, math.cos, math.pi, math.min, math.max, math.sqrt

function Corner.chopper(width, radius, from, lane, over)
    return { line = -width / 2, radius = radius, from = from, length = radius * pi / 2, lane = lane or 0, over = over or 0 }
end

function Corner.strip(chopper, radius)
    local inner = radius - chopper.headerWidth / 2
    return sqrt(inner * inner + chopper.headerAhead * chopper.headerAhead) - inner
end

function Corner.at(C, s)
    local R = C.radius
    if s <= 0 then return C.line, C.lane + C.from * (R - s), 0 end
    if s >= C.length then
        local u = C.over > 0 and min(1, (s - C.length) / C.over) or 1
        return C.line + R + s - C.length, C.lane * (1 - u * u * (3 - 2 * u)), pi / 2
    end
    local a = s / R
    return C.line + R * (1 - cos(a)), C.lane + C.from * R * (1 - sin(a)), a
end

function Corner.along(C, along, aside)
    local R = C.radius
    local out = -C.from * (aside - C.lane - C.from * R)              -- (from the middle of the bend towards the row)
    local back = C.line + R - along                         -- (and back towards where they come from)
    if out <= 0 then return out end
    if back <= 0 then return C.length - back end
    return R * math.atan2(out, back)
end

function Corner.rig(line, lane, radius, from, wide, over)
    wide = wide or 0
    over = wide ~= 0 and (over or 25) or 0
    return { line = line, lane = lane, radius = radius, from = from, wide = wide, over = over,
             begins = lane + wide + from * radius, ends = line + radius + over,
             length = radius * pi / 2 + sqrt(over * over + wide * wide) }
end

function Corner.points(b, step)
    local out, r = {}, b.radius
    local n = math.ceil(r * pi / 2 / step)
    for k = 0, n do
        local a = k / n * pi / 2
        out[#out + 1] = { b.line + r * (1 - cos(a)), b.lane + b.wide + b.from * r * (1 - sin(a)) }
    end
    local m = math.ceil(b.over / step)
    for k = 1, m do
        local u = k / m
        out[#out + 1] = { b.line + r + b.over * u, b.lane + b.wide * (1 - u * u * (3 - 2 * u)) }
    end
    return out
end

function Corner.wide(C, lateral, rig, radius)
    local R = C.radius
    -- (both bends' middles; the wagon's inner side halfway round, as it drives steadily in such a bend)
    local header = sqrt((R + rig.chopper.headerWidth / 2) ^ 2 + (rig.chopper.headerAhead + rig.chopper.headerDepth) ^ 2)
    local wagon = sqrt(max(0, radius * radius - rig.pivot * rig.pivot)) - rig.half
    local lacks = header + 0.4 - (wagon + (R + lateral - radius) * sqrt(2))
    return max(0, lacks * sqrt(2))
end

--- does the line across a way at { along, aside, dir (along, aside) }, `half` m to each side, touch the chopper's box
local function touches(p, half, box)
    -- (nowhere near the box: its line across lies within `half` of p)
    local mid = (box[5] + box[6]) / 2
    local da, db = p[1] - box[1] - box[3] * mid, p[2] - box[2] - box[4] * mid
    local r = (box[6] - box[5]) / 2 + box[7] + half
    if da * da + db * db > r * r then return false end
    local n = max(1, math.ceil(half / 0.5))
    for k = -n, n do
        local d = half * k / n
        local da, db = p[1] - p[4] * d - box[1], p[2] + p[3] * d - box[2]
        local on, off = da * box[3] + db * box[4], -da * box[4] + db * box[3]
        if on >= box[5] and on <= box[6] and math.abs(off) <= box[7] then return true end
    end
    return false
end

--- a rig's way from where it stands (aside): straight on to its bend, round, straight on: list of { along, aside, direction
--- (along, aside), m from there }
local function wayOf(bend, from, on)
    local step, way, s = Corner.STEP, {}, 0
    local dir = -bend.from
    for m = 0, math.max(0, (bend.begins - from) * dir), step do way[#way + 1] = { bend.line, from + dir * m, 0, dir, m } end
    s = (bend.begins - from) * dir
    local last
    for _, p in ipairs(Corner.points(bend, step)) do
        if last then
            local da, db = p[1] - last[1], p[2] - last[2]
            local l = sqrt(da * da + db * db)
            s = s + l
            way[#way + 1] = { p[1], p[2], da / l, db / l, s }
        end
        last = p
    end
    for m = step, on, step do way[#way + 1] = { last[1] + m, last[2], 1, 0, s + m } end
    return way
end

function Corner.room(C, chopper, rig, half, bend, from, aside)
    local dir = -C.from
    -- (everywhere it has its header until it is back where its bend begins)
    local back = max(0, (aside - C.from * C.radius) * dir)
    local box = { C.line, aside, 0, dir, chopper.headerAhead - back, chopper.headerAhead + chopper.headerDepth, chopper.headerWidth / 2 }
    local way = wayOf(bend, from, 0)
    -- (its way looked along once, as in Corner.follow; it is asked for many bends one after the other)
    Thinking.spend(#way / 12)
    for _, p in ipairs(way) do
        if p[5] >= rig.tractorFront and touches(p, half, box) then return p[5] - rig.tractorFront end
    end
    return math.huge
end

function Corner.follow(C, chopper, rig, half, bend, from, gap)
    local step, way = Corner.STEP, wayOf(bend, from, 60)
    local out, n = {}, math.ceil((C.length + 30) / step)
    for k = 0, n do
        local a, b, turned = Corner.at(C, k * step)
        local fa, fb = sin(turned), -C.from * cos(turned)
        local body = { a, b, fa, fb, -chopper.bodyRear, chopper.bodyFront, chopper.bodyWidth / 2 }
        local header = { a, b, fa, fb, chopper.headerAhead, chopper.headerAhead + chopper.headerDepth, chopper.headerWidth / 2 }
        local most = way[#way][5]
        for _, p in ipairs(way) do
            if p[5] >= rig.tractorFront and (touches(p, half, body) or touches(p, half, header)) then most = p[5]; break end
        end
        most = most - gap
        -- (nor does its front get past the chopper's front axle beside it, on the inside of the bend not past its rear)
        local past = k * step - (C.from > 0 and chopper.bodyRear or 1)
        for _, p in ipairs(way) do
            if p[5] > most then break end
            if p[5] >= rig.tractorFront and Corner.along(C, p[1], p[2]) > past then most = p[5]; break end
        end
        out[k + 1] = most - rig.tractorFront
        -- (its way looked along twice: most of it far from the chopper)
        Thinking.spend(#way / 6)
    end
    for k = n, 1, -1 do out[k] = min(out[k], out[k + 1]) end
    for k = 1, n + 1 do out[k] = max(0, out[k]) end
    return out
end

return Corner
