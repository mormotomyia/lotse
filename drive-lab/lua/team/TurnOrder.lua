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
  looked: how many states were looked at
]]
local Thinking = require("team.Thinking")

local TurnOrder = {}
TurnOrder.DEFAULTS = { clear = 0.4 }

local sin, cos, max, min, huge = math.sin, math.cos, math.max, math.min, math.huge

-- (units of team.Thinking, as measured on the corners of a headland: about 500 steps of Lua's machine a unit, as the rest
-- of the preparing; tests/test_turn_order.lua testItChargesAboutWhatItCosts. A state of all of them 1500 to 1900 steps,
-- one of two alone 200, two boxes compared closely 260 (where the outlines come close: thousands of them in a corner, and
-- they made frames long when a state of two was charged the same however many there were), the outline of a moment 1500)
local UNITS, PAIR_UNITS = 3, 0.4  -- of work a state looked at is, of all or of two alone
local LOOKUPS = 30              -- pairs looked up again that are a unit of work
local SHAPE_UNITS = 2.5         -- of work the outline of a moment is
local BOX_UNITS = 0.55          -- of work two boxes of two outlines that overlap roughly are, compared closely

local compared = 0              -- (box pairs compared closely so far: what a step charges besides its own)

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
            compared = compared + 1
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
        for i, m in ipairs(list) do
            shapes[p][i] = { body = shape(m.boxes, clear / 2), way = shape(m.way, 0) }
            -- (hundreds of moments each)
            Thinking.spend(SHAPE_UNITS)
        end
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

    -- the quickest order, from the end backwards: what it costs from a state (a moment of each) to the end. Only states
    -- that may be on a quickest order are looked at (A*: from the first moments to a state it costs at least what it
    -- costs any two of them alone). Whole numbers: FULL a step, 1 once all in a hurry are at their end.
    local FULL = 1000
    local cost, left, at = { [total] = 0 }, {}, {}
    local function momentsOf(k)
        local rest = k - 1
        for p = 1, n do
            at[p] = math.floor(rest / stride[p]) + 1
            rest = rest - (at[p] - 1) * stride[p]
        end
    end
    local function stepCost()
        for p = 1, n do if at[p] < count[p] and not unhurried[p] then return FULL end end
        return 1
    end
    local function fits()
        for p = 1, n - 1 do
            for q = p + 1, n do if not free(p, at[p], q, at[q]) then return false end end
        end
        return true
    end
    --- from the state `at`, may those of step st go on (several at once only if no pair on the way is forbidden: they are
    --- not quite in step)
    local function mayGo(st)
        for p = 1, n do if st[p] and at[p] == count[p] then return false end end
        for p = 1, n - 1 do
            for q = p + 1, n do
                if st[p] and st[q] and not (free(p, at[p] + 1, q, at[q]) and free(p, at[p], q, at[q] + 1)) then return false end
            end
        end
        return true
    end
    --- what it costs two of them alone from their first moments to each state: all together it costs no less, and where two
    --- alone do not get there, all do not either. nil: the two do not get to their ends
    local function pairCosts(p, q)
        local np, nq, d = count[p], count[q], {}
        local function costAt(i, j) return (i < np and not unhurried[p] or j < nq and not unhurried[q]) and FULL or 1 end
        for i = 1, np do
            local row, last = {}, d[i - 1]
            for j = 1, nq do
                local before, best = compared, huge
                if free(p, i, q, j) then
                    if i == 1 and j == 1 then best = 0 end
                    if last and last[j] < huge then best = min(best, last[j] + costAt(i - 1, j)) end
                    if j > 1 and row[j - 1] < huge then best = min(best, row[j - 1] + costAt(i, j - 1)) end
                    if last and j > 1 and last[j - 1] < huge and last[j - 1] + costAt(i - 1, j - 1) < best
                            and free(p, i, q, j - 1) and free(p, i - 1, q, j) then
                        best = last[j - 1] + costAt(i - 1, j - 1)
                    end
                end
                row[j] = best
                -- (a long list of moments is a lot of work for one row: handed on within it; where they come close, the
                -- outlines are compared box by box, and that is most of it)
                Thinking.spend(PAIR_UNITS + (compared - before) * BOX_UNITS)
            end
            d[i] = row
        end
        return d[np][nq] < huge and d or nil
    end
    local alone = {}
    for p = 1, n - 1 do
        for q = p + 1, n do
            local d = pairCosts(p, q)
            if not d then return nil end
            alone[#alone + 1] = { p, q, d }
        end
    end
    local function leastBefore()
        local least = 0
        for _, a in ipairs(alone) do least = max(least, a[3][at[a[1]]][at[a[2]]]) end
        return least
    end

    -- the states to look at next, by what an order through them costs at least (a heap)
    local heap, size = {}, 0
    local function push(k, least)
        size = size + 1
        local i = size
        while i > 1 do
            local up = math.floor(i / 2)
            if heap[up][1] <= least then break end
            heap[i], i = heap[up], up
        end
        heap[i] = { least, k }
    end
    local function pop()
        local top, last = heap[1], heap[size]
        heap[size] = nil
        size = size - 1
        if size > 0 then
            local i = 1
            while true do
                local c = 2 * i
                if c > size then break end
                if c < size and heap[c + 1][1] < heap[c][1] then c = c + 1 end
                if heap[c][1] >= last[1] then break end
                heap[i], i = heap[c], c
            end
            heap[i] = last
        end
        return top[2], top[1]
    end

    local looked, fitting = 0, {}
    momentsOf(total)
    if not fits() then return nil end
    push(total, leastBefore())
    while size > 0 do
        -- (on until nothing is left that is as quick: of several quickest orders the same one is taken, whatever the heap does)
        if cost[1] and left[1] and heap[1][1] > cost[1] then break end
        local k = pop()
        if not left[k] then
            left[k] = true
            looked = looked + 1
            local before = compared
            for _, st in ipairs(steps) do
                momentsOf(k)
                local inside = true
                for p = 1, n do
                    if st[p] then
                        at[p] = at[p] - 1
                        if at[p] < 1 then inside = false end
                    end
                end
                local from = k - st.by
                if inside and not left[from] then
                    local ok = fitting[from]
                    if ok == nil then
                        ok = fits()
                        fitting[from] = ok
                    end
                    if ok then
                        local c = cost[k] + stepCost()
                        if (not cost[from] or c < cost[from]) and mayGo(st) then
                            local least = leastBefore()
                            if least < huge then
                                cost[from] = c
                                push(from, c + least)
                            end
                        end
                    end
                end
            end
            Thinking.spend(UNITS + (compared - before) * BOX_UNITS)
        end
    end
    if not cost[1] then return nil end

    -- along that order: where the others are when one comes to a moment
    local when, now, k = {}, {}, 1
    for p = 1, n do
        when[p], now[p] = { {} }, 1
        for q = 1, n do when[p][1][q] = 1 end
    end
    while k < total do
        local next
        momentsOf(k)
        for _, st in ipairs(steps) do
            local c = cost[k + st.by]
            if c and c + stepCost() == cost[k] and mayGo(st) then next = st; break end
        end
        k = k + next.by
        for p = 1, n do if next[p] then now[p] = now[p] + 1 end end
        for p = 1, n do
            if next[p] then
                when[p][now[p] ] = {}
                for q = 1, n do when[p][now[p] ][q] = now[q] end
            end
        end
    end
    -- how early it may be there: as long as nothing is in the way between
    local need, looks = {}, 0
    for p = 1, n do
        need[p] = {}
        for i = 1, count[p] do need[p][i] = {} end
        for q = 1, n do
            if q ~= p then
                local most = 1
                for i = 1, count[p] do
                    local o = when[p][i][q]
                    while o > 1 and free(p, i, q, o - 1) do
                        o = o - 1
                        -- (known by now, each of them quickly looked up: but there may be many thousands)
                        looks = looks + 1
                        if looks % LOOKUPS == 0 then Thinking.spend(1) end
                    end
                    most = max(most, o)
                    need[p][i][q] = most
                end
            end
        end
    end
    return { need = need, slots = math.floor(cost[1] / FULL), looked = looked }
end

return TurnOrder
