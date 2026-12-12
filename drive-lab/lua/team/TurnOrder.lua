--[[
drive-lab - team.TurnOrder (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Two or three vehicles of a team in a narrow place, their ways known to the end: who goes first where, worked out once
before they get there (the central reservation over time, decided by the user 2026-12-06; no waiting by timers).

Each way is driven beforehand in thought (the caller gives the moments: every `slot` s the outline, where on its way).
For every pair of moments (i of one, j of another) it is known whether they may be there at the same time: their
outlines (plus `clear` m) apart, and neither in the other's way within rule A's gap of its front. From all at their
first moment to all at their last the quickest order through the allowed states is searched, for all of them at once:
each step some or all of them go on one moment. That order is free of deadlocks; it is kept, whatever the speeds turn
out to be: each may go on to a moment only once each other is as far as that needs. Where nothing is in the way,
nobody waits.

TurnOrder.solve({ a, b[, c] }, opts) -> { need, slots } or nil
  a, b, c: lists of moments { boxes (the outline), way (boxes: the room rule A asks for ahead of it) }
  need[p][i][q]: the moment of q that p's moment i needs
  opts: clear; unhurried = { [p] = true }: how soon p is through counts little (it only leaves)
  slots: steps until all in a hurry are at their last moment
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

function TurnOrder.solve(lists, opts)
    local clear = opts and opts.clear or TurnOrder.DEFAULTS.clear
    local unhurried = opts and opts.unhurried or {}
    local n = #lists
    local count, stride, total = {}, {}, 1
    for p = n, 1, -1 do
        count[p], stride[p] = #lists[p], total
        total = total * count[p]
    end
    local shapes = {}
    for p, list in ipairs(lists) do
        shapes[p] = {}
        for i, m in ipairs(list) do shapes[p][i] = { body = shape(m.boxes, clear / 2), way = shape(m.way, 0) } end
    end
    local known = {}
    for p = 1, n do
        known[p] = {}
        for q = p + 1, n do known[p][q] = {} end
    end
    --- may p be at its moment i while q is at its moment j
    local function free(p, i, q, j)
        if p > q then p, i, q, j = q, j, p, i end
        local of, k = known[p][q], i * 4096 + j
        local f = of[k]
        if f == nil then
            local a, b = shapes[p][i], shapes[q][j]
            f = not (meet(a.body, b.body) or meet(a.way, b.body) or meet(b.way, a.body))
            of[k] = f
        end
        return f
    end

    -- the steps: which of them go on, all first
    local steps = {}
    for mask = 2 ^ n - 1, 1, -1 do
        local st = { by = 0 }
        for p = 1, n do
            st[p] = math.floor(mask / 2 ^ (p - 1)) % 2 == 1
            if st[p] then st.by = st.by + stride[p] end
        end
        st.many = 0
        for p = 1, n do if st[p] then st.many = st.many + 1 end end
        steps[#steps + 1] = st
    end
    table.sort(steps, function(x, y)
        if x.many ~= y.many then return x.many > y.many end
        return x.by > y.by
    end)

    -- the quickest order, backwards: what it costs from each state (a moment of each) to the end
    local cost, how, at = {}, {}, {}
    for p = 1, n do at[p] = count[p] end
    for k = total, 1, -1 do
        local ok = true
        for p = 1, n - 1 do
            for q = p + 1, n do
                if ok and not free(p, at[p], q, at[q]) then ok = false end
            end
        end
        local best, by = math.huge, 0
        if ok then
            if k == total then best = 0 end
            local one = 0.001                   -- (what a step costs: little once all in a hurry are there)
            for p = 1, n do if at[p] < count[p] and not unhurried[p] then one = 1 end end
            for m, st in ipairs(steps) do
                local may = true
                for p = 1, n do if st[p] and at[p] == count[p] then may = false end end
                if may and cost[k + st.by] + one < best then
                    -- (several at once only if no pair on the way is forbidden: they are not quite in step)
                    for p = 1, n - 1 do
                        for q = p + 1, n do
                            if may and st[p] and st[q] and not (free(p, at[p] + 1, q, at[q])
                                    and free(p, at[p], q, at[q] + 1)) then may = false end
                        end
                    end
                    if may then best, by = cost[k + st.by] + one, m end
                end
            end
        end
        cost[k], how[k] = best, by
        local p = n
        while p >= 1 do
            at[p] = at[p] - 1
            if at[p] >= 1 then break end
            at[p] = count[p]
            p = p - 1
        end
    end
    if cost[1] == math.huge then return nil end

    -- along that order: where the others are when one comes to a moment
    local when, now, k = {}, {}, 1
    for p = 1, n do
        when[p], now[p] = { {} }, 1
        for q = 1, n do when[p][1][q] = 1 end
    end
    while k < total do
        local st = steps[how[k] ]
        k = k + st.by
        for p = 1, n do if st[p] then now[p] = now[p] + 1 end end
        for p = 1, n do
            if st[p] then
                when[p][now[p] ] = {}
                for q = 1, n do when[p][now[p] ][q] = now[q] end
            end
        end
    end
    -- how early it may be there: as long as nothing is in the way between
    local need = {}
    for p = 1, n do
        need[p] = {}
        for i = 1, count[p] do need[p][i] = {} end
        for q = 1, n do
            if q ~= p then
                local most = 1
                for i = 1, count[p] do
                    local o = when[p][i][q]
                    while o > 1 and free(p, i, q, o - 1) do o = o - 1 end
                    most = max(most, o)
                    need[p][i][q] = most
                end
            end
        end
    end
    return { need = need, slots = math.floor(cost[1]) }
end

return TurnOrder
