--[[
drive-lab - team.TurnOrder (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Two vehicles of a team in a narrow place, both ways known to the end: who goes first where, worked out once before
they get there (the central reservation over time, decided by the user 2026-12-06; no waiting by timers).

Each way is driven beforehand in thought (the caller gives the moments: every `slot` s the outline, where on its way).
For every pair of moments (i of a, j of b) it is known whether they may be there at the same time: their outlines
(plus `clear` m) apart, and neither in the other's way within rule A's gap of its front. From (first, first) to (last,
last) the quickest order through the allowed pairs is searched: each step one of them or both go on one moment. That
order is free of deadlocks; it is kept, whatever the speeds turn out to be: each may go on to a moment only once the
other is as far as that needs (needA[i]: the moment of b, needB[j]: of a). Where nothing is in the way, nobody waits.

TurnOrder.solve(a, b, opts) -> { needA, needB, slots } or nil. a, b: lists of { boxes (the outline), way (boxes: the
room rule A asks for ahead of it) }.
]]
local TurnOrder = {}
TurnOrder.DEFAULTS = { clear = 0.4 }

local sin, cos, max, min = math.sin, math.cos, math.max, math.min

local function corners(b, grow)
    local fx, fz = sin(b.yaw), cos(b.yaw)
    local f, r, hw = b.front + grow, -b.rear - grow, b.width / 2 + grow
    return { b.x + fx * f + fz * hw, b.z + fz * f - fx * hw, b.x + fx * f - fz * hw, b.z + fz * f + fx * hw,
             b.x + fx * r - fz * hw, b.z + fz * r + fx * hw, b.x + fx * r + fz * hw, b.z + fz * r - fx * hw }
end

local function apart(p, q)
    for e = 1, 3, 2 do
        local ux, uz = p[e + 2] - p[e], p[e + 3] - p[e + 1]
        local pl, ph, ql, qh = math.huge, -math.huge, math.huge, -math.huge
        for i = 1, 7, 2 do
            local s, t = p[i] * ux + p[i + 1] * uz, q[i] * ux + q[i + 1] * uz
            pl, ph, ql, qh = min(pl, s), max(ph, s), min(ql, t), max(qh, t)
        end
        if ph < ql or qh < pl then return true end
    end
    return false
end

local function shape(boxes, grow)
    local out = { x0 = math.huge, x1 = -math.huge, z0 = math.huge, z1 = -math.huge }
    for k, b in ipairs(boxes) do
        local c = corners(b, grow)
        out[k] = c
        for i = 1, 7, 2 do
            out.x0, out.x1 = min(out.x0, c[i]), max(out.x1, c[i])
            out.z0, out.z1 = min(out.z0, c[i + 1]), max(out.z1, c[i + 1])
        end
    end
    return out
end

local function meet(p, q)
    if p.x0 > q.x1 or q.x0 > p.x1 or p.z0 > q.z1 or q.z0 > p.z1 then return false end
    for _, c in ipairs(p) do
        for _, d in ipairs(q) do
            if not (apart(c, d) or apart(d, c)) then return true end
        end
    end
    return false
end

function TurnOrder.solve(a, b, opts)
    local clear = opts and opts.clear or TurnOrder.DEFAULTS.clear
    local na, nb = #a, #b
    local function prepare(list)
        local out = {}
        for i, m in ipairs(list) do out[i] = { body = shape(m.boxes, clear / 2), way = shape(m.way, 0) } end
        return out
    end
    local pa, pb = prepare(a), prepare(b)
    local known = {}
    local function free(i, j)
        local k = (i - 1) * nb + j
        local f = known[k]
        if f == nil then
            local p, q = pa[i], pb[j]
            f = not (meet(p.body, q.body) or meet(p.way, q.body) or meet(q.way, p.body))
            known[k] = f
        end
        return f
    end
    -- the quickest order, backwards: how many steps from (i, j) to the end
    local cost, step = {}, {}
    for i = na, 1, -1 do
        for j = nb, 1, -1 do
            local k = (i - 1) * nb + j
            local best, how = math.huge, nil
            if free(i, j) then
                if i == na and j == nb then best = 0 end
                -- (both at once only if neither pair on the way is forbidden: they are not quite in step)
                if i < na and j < nb and free(i + 1, j) and free(i, j + 1) and cost[k + nb + 1] + 1 < best then
                    best, how = cost[k + nb + 1] + 1, 3
                end
                if i < na and cost[k + nb] + 1 < best then best, how = cost[k + nb] + 1, 1 end
                if j < nb and cost[k + 1] + 1 < best then best, how = cost[k + 1] + 1, 2 end
            end
            cost[k], step[k] = best, how
        end
    end
    if cost[1] == math.huge then return nil end
    local needA, needB = {}, {}
    local i, j = 1, 1
    local atA, atB = {}, {}             -- the other's moment when this one comes to a moment
    atA[1], atB[1] = 1, 1
    while i < na or j < nb do
        local how = step[(i - 1) * nb + j]
        if how ~= 2 then i = i + 1 end
        if how ~= 1 then j = j + 1 end
        if how ~= 2 then atA[i] = j end
        if how ~= 1 then atB[j] = i end
    end
    -- how early it may be there: as long as nothing is in the way between
    local need = 1
    for m = 1, na do
        local o = atA[m]
        while o > 1 and free(m, o - 1) do o = o - 1 end
        need = max(need, o)
        needA[m] = need
    end
    need = 1
    for m = 1, nb do
        local o = atB[m]
        while o > 1 and free(o - 1, m) do o = o - 1 end
        need = max(need, o)
        needB[m] = need
    end
    return { needA = needA, needB = needB, slots = cost[1] }
end

return TurnOrder
