--[[
drive-lab - network.FieldTargets (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A destination in AutoDrive for each part of a field (features/field_targets.feature): which are missing, where they go, which
are to go. The game part does it (game/FS25_Lotse/scripts/FieldTargets.lua); the network itself is never changed.

FieldTargets.plan(g, fields, q) -> plan
  g: the network (its markers in AutoDrive's order); fields: work.FieldGround's, those with `part` get a destination
  q = { folder (the name of the folder), nameOf(field) -> the destination's name,
        made = { { name, x, z } ... }: those the Lotse has made so far, and on which points: one that is not there any more, or on
        another point, is the player's doing }
  plan = { add = { { name, node, x, z } ... }, remove = { place in g.markers ... } (the last one first), sort = { place in g.markers
           ... (as it is before anything is done): into the folder }, made (as q.made, when all this is done),
           without = { names of the parts without a point near them }, changes (is there anything to do) }
FieldTargets.toEdge(field, x, z) -> m to the field's outline, on it as well
What takes long hands on by team.Thinking.
]]
local AD = require("network.ADNetwork")
local Places = require("order.Places")
local Thinking = require("team.Thinking")

local FieldTargets = {}
FieldTargets.DEFAULTS = {
    reach = 90,         -- m from the edge a point of the network may be (as network.FieldAccess looks for the road)
    nearer = 10,        -- m: so much nearer to another field than to its own, a destination is looked at anew
    same = 1,           -- m: a destination so near to where the Lotse has made it is that one
}

local abs, min, max, sqrt, huge = math.abs, math.min, math.max, math.sqrt, math.huge
local UNSORTED = "All"          -- AutoDrive's folder for what is in none

function FieldTargets.toEdge(field, x, z)
    local points, best = field.points, huge
    local a = points[#points]
    for _, b in ipairs(points) do
        local dx, dz = b.x - a.x, b.z - a.z
        local l2 = dx * dx + dz * dz
        local t = l2 > 0 and max(0, min(1, ((x - a.x) * dx + (z - a.z) * dz) / l2)) or 0
        best = min(best, (a.x + t * dx - x) ^ 2 + (a.z + t * dz - z) ^ 2)
        a = b
    end
    return sqrt(best)
end

--- the points AutoDrive gets to forwards and away from again, from and to nearly everywhere: { [id] = true }. Its way on depends on
--- where it comes from, so what hangs together are the links, not the points: the largest part in which one gets from each to each
--- (Tarjan, without recursion)
local function connected(g)
    local from, to, first = {}, {}, {}
    for i, n in ipairs(g.nodes) do
        first[n.id] = #from + 1
        for _, id in ipairs(n.out) do
            if g.byId[id] and id ~= n.id then from[#from + 1], to[#to + 1] = n, g.byId[id] end
        end
        if i % 64 == 0 then Thinking.spend(8) end
    end
    --- the links one may go on by after link e
    local function onward(e)
        local n, out = to[e], {}
        local turns = AD.turns(g, n, from[e].id)
        local k = first[n.id]
        while from[k] == n do
            for _, id in ipairs(turns) do if to[k].id == id then out[#out + 1] = k break end end
            k = k + 1
        end
        return out
    end
    local index, low, open, stack, count = {}, {}, {}, {}, 0
    local best = {}
    for root = 1, #from do
        local work = {}
        local function enter(e)
            count = count + 1
            index[e], low[e], open[e] = count, count, true
            stack[#stack + 1] = e
            work[#work + 1] = { e = e, list = onward(e), at = 1 }
        end
        if not index[root] then enter(root) end
        while #work > 0 do
            local top = work[#work]
            local e, f = top.e, top.list[top.at]
            top.at = top.at + 1
            if f and not index[f] then
                enter(f)
                if count % 32 == 0 then Thinking.spend(16) end
            elseif f then
                if open[f] then low[e] = min(low[e], index[f]) end
            else
                work[#work] = nil
                local before = work[#work]
                if before then low[before.e] = min(low[before.e], low[e]) end
                if low[e] == index[e] then
                    local part = {}
                    repeat
                        local last = stack[#stack]
                        stack[#stack], open[last] = nil, nil
                        part[#part + 1] = last
                    until last == e
                    if #part > #best then best = part end
                end
            end
        end
    end
    local out = {}
    for _, e in ipairs(best) do
        if AD.edgeKind(g, from[e].id, to[e].id) ~= "reverse" then out[to[e].id] = true end
    end
    return out
end

--- "Feld 13c", "feld13C": the same to whoever reads it
local function plain(name) return (tostring(name):lower():gsub("%s", "")) end

local function boxOf(points)
    local x0, x1, z0, z1 = huge, -huge, huge, -huge
    for _, p in ipairs(points) do x0, x1, z0, z1 = min(x0, p.x), max(x1, p.x), min(z0, p.z), max(z1, p.z) end
    return x0, x1, z0, z1
end

--- the point for a field: the nearest one to its edge that AutoDrive can use, on no other field, with no destination on it yet
local function pointFor(g, field, fields, usable, taken)
    local reach = FieldTargets.DEFAULTS.reach
    local x0, x1, z0, z1 = boxOf(field.points)
    local best, nearest = nil, reach
    for i, n in ipairs(g.nodes) do
        if i % 256 == 0 then Thinking.spend(8) end
        if usable[n.id] and not taken[n.id] and n.x > x0 - reach and n.x < x1 + reach and n.z > z0 - reach and n.z < z1 + reach then
            local d = FieldTargets.toEdge(field, n.x, n.z)
            Thinking.spend(#field.points / 50)
            if d < nearest then
                local other = false
                for _, f in ipairs(fields) do other = other or f ~= field and Places.distance(f, n.x, n.z) == 0 end
                Thinking.spend(#fields / 10)
                if not other then best, nearest = n, d end
            end
        end
    end
    return best
end

--- does a destination still lie by its field: not far from it, and not clearly nearer to another one
local function liesBy(field, fields, n)
    local D = FieldTargets.DEFAULTS
    local own = FieldTargets.toEdge(field, n.x, n.z)
    if own > D.reach then return false end
    for _, f in ipairs(fields) do
        if f ~= field and (Places.distance(f, n.x, n.z) == 0 or FieldTargets.toEdge(f, n.x, n.z) < own - D.nearer) then return false end
    end
    return true
end

function FieldTargets.plan(g, fields, q)
    local D = FieldTargets.DEFAULTS
    local plan = { add = {}, remove = {}, sort = {}, made = {}, without = {}, changes = false }
    if #fields == 0 then
        plan.made = q.made
        return plan
    end
    -- which destinations are the Lotse's, and which names are there
    local mine, his, taken = {}, {}, {}
    for i, m in ipairs(g.markers) do
        local n, own = g.byId[m.id], false
        for _, o in ipairs(q.made) do
            own = own or n ~= nil and o.name == m.name and not mine[o.name] and abs(o.x - n.x) < D.same and abs(o.z - n.z) < D.same
        end
        if own then mine[m.name] = i else his[plain(m.name)] = his[plain(m.name)] or i end
        taken[m.id] = (taken[m.id] or 0) + 1
    end
    local function keep(name, n) plan.made[#plan.made + 1] = { name = name, x = n.x, z = n.z } end
    local function sorted(i) if g.markers[i].group == UNSORTED then plan.sort[#plan.sort + 1] = i end end

    local todo, wanted = {}, {}
    for _, f in ipairs(fields) do
        if f.part then
            local name = q.nameOf(f)
            local i = mine[name]
            if his[plain(name)] then
                sorted(his[plain(name)])
            else
                wanted[name] = true
                local n = i and g.byId[g.markers[i].id]
                if n and liesBy(f, fields, n) then
                    sorted(i)
                    keep(name, n)
                else
                    todo[#todo + 1] = { field = f, name = name, i = i, node = n }
                    -- (where it is now may be the best place there is)
                    if n then taken[n.id] = taken[n.id] > 1 and taken[n.id] - 1 or nil end
                end
            end
        end
    end
    for name, i in pairs(mine) do if not wanted[name] then plan.remove[#plan.remove + 1] = i end end

    local usable = #todo > 0 and connected(g) or nil
    for _, t in ipairs(todo) do
        local n = pointFor(g, t.field, fields, usable, taken)
        if not n then plan.without[#plan.without + 1] = t.field.name end
        if n then taken[n.id] = 1 end
        if n and n == t.node then
            sorted(t.i)
            keep(t.name, n)
        else
            if t.i then plan.remove[#plan.remove + 1] = t.i end
            if n then
                plan.add[#plan.add + 1] = { name = t.name, node = n.id, x = n.x, z = n.z }
                keep(t.name, n)
            end
        end
    end
    table.sort(plan.remove, function(a, b) return a > b end)
    table.sort(plan.made, function(a, b) return a.name < b.name end)
    plan.changes = #plan.add + #plan.remove + #plan.sort > 0
    return plan
end

return FieldTargets
