--[[
drive-lab - network.FieldTargets (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A destination in AutoDrive on each part of a field, with a way of its own (features/field_targets.feature): off the road, in a
quarter circle along the field's edge, a straight piece on which a rig stands with all of it, a quarter circle out again and back
to the road. From and to each lane of the road:

     road    ====+=====================+====       in: from both lanes to one point before the edge, straight onto the field
     edge    -----\-------------------/-----       out: from one point to both lanes
     field         \____________ X __/             X: the destination, at the end of the straight piece

FieldTargets.plan(g, fields, q) -> plan
  g: the network (its markers in AutoDrive's order); fields: work.FieldGround's, those with `part` get a destination
  q = { nameOf(field) -> the destination's name, isFree(x, z, yaw, long, deep): does nothing stand there (as work.FieldShape.of),
        made = { { name, x, z, points = { { x, z } ... } (its way's) } ... }: what the Lotse has made so far. A destination that is
        not there any more, or on another point, is the player's doing }
  plan = { add = { { name, points, links = { { from, to } ... } (places in points), joins = { { node, x, z, to or from (a place in
           points) } ... }, target (a place in points) } ... },
           remove = { places in g.markers ... } (the last one first), clear = { { node, x, z } ... } (points of the network that go,
           the last one first; then nothing is added yet: the points have other numbers afterwards), sort = { places in g.markers ... }
           (into the folder), made (as q.made, when all this is done), without = { names of the parts without a place for one },
           changes (is there anything to do), count (how many points the network had) }
FieldTargets.start(thinking, g, fields, q) -> job     the plan as a job of team.Thinking, a little each frame; job.result[1]: the plan
FieldTargets.apply(graphs, g, plan, folder, height(x, z)) -> true     does it. graphs: AutoDrive's ADGraphManager, whose network g is,
  in a game with one player. false: nothing is done, its network or its list is another one by now
FieldTargets.without(g, made) -> the network without what the Lotse has made: what the crews drive by
FieldTargets.toEdge(field, x, z) -> m to the field's outline, on it as well
What takes long hands on by team.Thinking.
]]
local AD = require("network.ADNetwork")
local Dubins = require("plan.Dubins")
local Places = require("order.Places")
local Thinking = require("team.Thinking")

local FieldTargets = {}
FieldTargets.DEFAULTS = {
    radius = 13,        -- m: the tightest the user's rigs drive steadily is 11.3 (drive.RouteCourse.minRadius), 15 % more
    stand = 20,         -- m of straight piece along the edge: a tractor with a Cargos 760 is 18 m long
    inside = 3,         -- m on the field at least before the first bend there
    every = 8,          -- m between the places that are tried along an edge
    nearest = 2, reach = 45, -- m from the edge the road may be
    otherLane = 15,     -- m beyond the nearer lane the one for the other direction may be
    along = 0.85,       -- the road goes along the edge: the cosine of the angle between them at least
    before = 3, after = 25, -- m a lane's point may be nearer to the bend than it need be, or further off
    turn = math.rad(110), -- so much of a bend from the lane to the field at most: more is a loop
    curve = 2.8, line = 10, -- m between the points in bends, and on straight pieces
    close = 1,          -- m: nearer to each other points are one
    clear = 6,          -- m to other ways on the field
    edge = 2.5,         -- m the way on the field keeps to its edge
    width = 4,          -- m free of trees, buildings, ... along the way
    missing = 1000,     -- m: so much worse is a place from or to one direction less
    middle = 0.05,      -- m worse for each m away from the middle of an edge
    boxCosts = 8,       -- units of team.Thinking
    same = 0.05,        -- m: a point so near to where the Lotse has made one is that one
}

local abs, min, max, sqrt, huge = math.abs, math.min, math.max, math.sqrt, math.huge
local sin, cos, atan2, pi, ceil, floor = math.sin, math.cos, math.atan2, math.pi, math.ceil, math.floor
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

---------------------------------------------------------------------------------------------------------------------
-- the network
---------------------------------------------------------------------------------------------------------------------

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

--- finds the network's points by their place: at(p) -> the point there, or nil
local function finder(g)
    local same, cells = FieldTargets.DEFAULTS.same, {}
    local function key(i, j) return i * 65536 + j end
    for i, n in ipairs(g.nodes) do
        local k = key(floor(n.x), floor(n.z))
        cells[k] = cells[k] or {}
        table.insert(cells[k], n)
        if i % 256 == 0 then Thinking.spend(16) end
    end
    return function(p)
        for i = floor(p.x - same), floor(p.x + same) do
            for j = floor(p.z - same), floor(p.z + same) do
                for _, n in ipairs(cells[key(i, j)] or {}) do
                    if abs(n.x - p.x) < same and abs(n.z - p.z) < same then return n end
                end
            end
        end
    end
end

--- all links near a field: { a, b, usable (one may leave it at a, and join it at b) }
local function linksNear(g, field, usable, taken)
    local D = FieldTargets.DEFAULTS
    local reach = D.reach + D.otherLane + D.stand + 2 * D.radius + D.after
    local x0, x1, z0, z1 = huge, -huge, huge, -huge
    for _, p in ipairs(field.points) do x0, x1, z0, z1 = min(x0, p.x), max(x1, p.x), min(z0, p.z), max(z1, p.z) end
    --- a point in the middle of a lane, no junction: there the way may begin or end
    local function plain(n) return usable[n.id] and not taken[n.id] and #n.out == 1 and #n.incoming == 1 end
    local out = {}
    for i, n in ipairs(g.nodes) do
        if i % 256 == 0 then Thinking.spend(8) end
        if n.x > x0 - reach and n.x < x1 + reach and n.z > z0 - reach and n.z < z1 + reach then
            for _, id in ipairs(n.out) do
                local m = g.byId[id]
                if m and m ~= n then
                    local forwards = AD.edgeKind(g, n.id, id) ~= "reverse" and usable[n.id] and usable[id]
                    out[#out + 1] = { a = n, b = m, forwards = forwards, leave = forwards and plain(n), join = forwards and plain(m) }
                end
            end
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- the way: in a frame of its own: u along the edge, as the nearer lane goes, v onto the field
---------------------------------------------------------------------------------------------------------------------

--- a path of plan.Dubins as points, the first and the last included: near each other in its bends
local function sampled(path)
    local D, out = FieldTargets.DEFAULTS, {}
    local from = 0
    out[1] = Dubins.sample(path, 0)
    for k = 1, 3 do
        local length = path.param[k] * path.rho
        local n = ceil(length / (path["type" .. k] == "S" and D.line or D.curve) - 1e-6)
        for i = 1, n do out[#out + 1] = Dubins.sample(path, min(Dubins.length(path), from + length * i / n)) end
        from = from + length
    end
    local points = { out[1] }
    for i = 2, #out do
        local p, q = out[i], points[#points]
        if (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 >= D.close ^ 2 then points[#points + 1] = p
        elseif i == #out and #points > 1 then points[#points] = p end
    end
    return points
end

--- from one pose { u, v, yaw (0: along v, as on the map) } to another: how long, or nil where that would be a loop
local function bend(from, to)
    local D = FieldTargets.DEFAULTS
    local p1, p2, p3, word = Dubins.shortest({ x = from.v, y = from.u, t = from.yaw }, { x = to.v, y = to.u, t = to.yaw }, D.radius)
    Thinking.spend(2)
    if not p1 then return nil end
    local turned = 0
    for k, p in ipairs({ p1, p2, p3 }) do if word:sub(k, k) ~= "S" then turned = turned + p end end
    if turned > D.turn then return nil end
    return (p1 + p2 + p3) * D.radius
end

--- the place at p on an edge with the direction (ex, ez), the field along (nx, nz): what there is of a way, or nil
local function placeAt(links, p, ex, ez, nx, nz)
    local D = FieldTargets.DEFAULTS
    local function frame(n) return (n.x - p.x) * ex + (n.z - p.z) * ez, (n.x - p.x) * nx + (n.z - p.z) * nz end
    -- the lanes that go by here, the nearest one of each direction
    local near = {}
    for _, l in ipairs(links) do
        if l.forwards then
            local au, av = frame(l.a)
            local bu, bv = frame(l.b)
            if min(au, bu) <= 0 and max(au, bu) > 0 then
                local length = sqrt((bu - au) ^ 2 + (bv - av) ^ 2)
                local v = av + (bv - av) * (0 - au) / (bu - au)
                local way = bu > au and 1 or -1
                if abs(bu - au) / length > D.along and -v >= D.nearest and -v <= D.reach + D.otherLane
                        and (not near[way] or -v < near[way]) then near[way] = -v end
            end
        end
    end
    Thinking.spend(#links / 20)
    local s = (near[1] or huge) <= (near[-1] or huge) and 1 or -1
    local off = near[s]
    if not off or off > D.reach then return nil end
    local lanes = { [1] = off, [-1] = near[-s] and near[-s] <= off + D.otherLane and near[-s] or nil }
    -- (from here on u goes as the nearer lane does)
    local depth = max(D.inside, D.radius + 0.5 - off)
    local half = D.stand / 2 + D.radius
    local enter, leave = { u = -half, v = depth, yaw = 0 }, { u = half, v = depth, yaw = pi }
    local best = {}
    for _, l in ipairs(links) do
        if l.leave or l.join then
            local au, av = frame(l.a)
            local bu, bv = frame(l.b)
            au, bu = au * s, bu * s
            local way = bu > au and 1 or -1
            local length = sqrt((bu - au) ^ 2 + (bv - av) ^ 2)
            if lanes[way] and length > 0.1 and abs(bu - au) / length > D.along then
                local yaw = atan2(bu - au, bv - av)
                --- beside where the bend would begin or end at best, so many m along the lane
                local function try(key, n, u, v, ideal, from, to)
                    local more = key == "from" and (ideal - u) * way or (u - ideal) * way
                    if more < -D.before or more > D.after or abs(-v - lanes[way]) > 4 then return end
                    local cost = bend(from, to)
                    local k = key .. way
                    if cost and (not best[k] or cost < best[k].cost) and not (key == "to" and best["from" .. way] and best["from" .. way].node == n) then
                        best[k] = { node = n, cost = cost, from = from, to = to }
                    end
                end
                if l.leave then try("from", l.a, au, av, -half - way * D.radius, { u = au, v = av, yaw = yaw }, enter) end
                if l.join then try("to", l.b, bu, bv, half + way * D.radius, leave, { u = bu, v = bv, yaw = yaw }) end
            end
        end
    end
    if not (best["from1"] or best["from-1"]) or not (best["to1"] or best["to-1"]) then return nil end
    local cost, tracks = 0, {}
    for _, k in ipairs({ "from1", "from-1", "to1", "to-1" }) do
        if best[k] then tracks[#tracks + 1] = best[k] end
        cost = cost + (best[k] and best[k].cost or D.missing)
    end
    if best["from-1"] and best["to-1"] and best["from-1"].node == best["to-1"].node then return nil end
    return { cost = cost, tracks = tracks, enter = enter, leave = leave, depth = depth,
             onMap = function(u, v) return p.x + u * s * ex + v * nx, p.z + u * s * ez + v * nz end,
             inFrame = function(n)
                 local u, v = frame(n)
                 return u * s, v
             end }
end

--- the way at such a place: its points on the map, links, joins and the destination (as plan.add has them), and what is of it on the field
local function wayAt(place)
    local D = FieldTargets.DEFAULTS
    local way = { points = {}, links = {}, joins = {}, field = {} }
    local function add(u, v)
        local x, z = place.onMap(u, v)
        -- (as AutoDrive's file has them: mm)
        way.points[#way.points + 1] = { x = floor(x * 1000 + 0.5) / 1000, z = floor(z * 1000 + 0.5) / 1000 }
        return #way.points
    end
    local function link(a, b) way.links[#way.links + 1] = { a, b } end
    -- on the field: from the one point to the other
    local enter = add(place.enter.u, place.enter.v)
    local last = enter
    local function on(u, v)
        local i = add(u, v)
        link(last, i)
        last = i
        return i
    end
    local R, n = D.radius, ceil(pi / 2 * D.radius / D.curve)
    local half = D.stand / 2
    for i = 1, n do
        local a = pi / 2 * i / n
        on(-half - R * cos(a), place.depth + R * sin(a))
    end
    local pieces = ceil(D.stand / D.line)
    for i = 1, pieces do on(-half + D.stand * i / pieces, place.depth + R) end
    way.target = last
    for i = 1, n do
        local a = pi / 2 * i / n
        on(half + R * sin(a), place.depth + R * cos(a))
    end
    local leave = last
    for i = 1, #way.points do way.field[i] = true end
    -- from the lanes and to them
    for _, t in ipairs(place.tracks) do
        local path = Dubins.solve({ x = t.from.v, y = t.from.u, t = t.from.yaw }, { x = t.to.v, y = t.to.u, t = t.to.yaw }, D.radius)
        local points = sampled(path)
        Thinking.spend(#points / 2)
        if t.to == place.enter then
            local before
            for i = 2, #points - 1 do
                local k = add(points[i].y, points[i].x)
                if before then link(before, k) else way.joins[#way.joins + 1] = { node = t.node.id, x = t.node.x, z = t.node.z, to = k } end
                before = k
            end
            link(before, enter)
        else
            local before = leave
            for i = 2, #points - 1 do
                local k = add(points[i].y, points[i].x)
                link(before, k)
                before = k
            end
            way.joins[#way.joins + 1] = { node = t.node.id, x = t.node.x, z = t.node.z, from = before }
        end
    end
    return way
end

--- may the way be there: on its field with what has to be, over no other field, clear of other ways, nothing in the way
local function isGood(way, place, field, fields, links, isFree)
    local D = FieldTargets.DEFAULTS
    for i, p in ipairs(way.points) do
        if way.field[i] then
            if Places.distance(field, p.x, p.z) > 0 or FieldTargets.toEdge(field, p.x, p.z) < D.edge then return false end
        end
        for _, f in ipairs(fields) do if f ~= field and Places.distance(f, p.x, p.z) == 0 then return false end end
        Thinking.spend((#field.points + #fields) / 30)
    end
    for _, l in ipairs(links) do
        local au, av = place.inFrame(l.a)
        local bu, bv = place.inFrame(l.b)
        if max(av, bv) > -1 then
            for i, p in ipairs(way.points) do
                local u, v = place.inFrame(p)
                if way.field[i] or v > 0 then
                    local du, dv = bu - au, bv - av
                    local l2 = du * du + dv * dv
                    local t = l2 > 0 and max(0, min(1, ((u - au) * du + (v - av) * dv) / l2)) or 0
                    if (au + t * du - u) ^ 2 + (av + t * dv - v) ^ 2 < D.clear ^ 2 then return false end
                end
            end
            Thinking.spend(2)
        end
    end
    local function free(a, b)
        local dx, dz = b.x - a.x, b.z - a.z
        Thinking.spend(D.boxCosts)
        return isFree((a.x + b.x) / 2, (a.z + b.z) / 2, atan2(dx, dz), sqrt(dx * dx + dz * dz) + 1, D.width)
    end
    for _, l in ipairs(way.links) do if not free(way.points[l[1]], way.points[l[2]]) then return false end end
    return true
end

--- the best place for a field's destination: its way, or nil
local function wayFor(g, field, fields, usable, taken, isFree)
    local D = FieldTargets.DEFAULTS
    local links, found = linksNear(g, field, usable, taken), {}
    local points = field.points
    local a = points[#points]
    for _, b in ipairs(points) do
        local length = sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        local half = D.stand / 2 + D.radius + D.edge
        if length >= 2 * half then
            local ex, ez = (b.x - a.x) / length, (b.z - a.z) / length
            local nx, nz = -ez, ex
            if Places.distance(field, (a.x + b.x) / 2 + nx, (a.z + b.z) / 2 + nz) > 0 then nx, nz = -nx, -nz end
            local n = max(1, floor((length - 2 * half) / D.every + 0.5))
            for i = 0, n do
                local on = half + (length - 2 * half) * i / n
                local place = placeAt(links, { x = a.x + ex * on, z = a.z + ez * on }, ex, ez, nx, nz)
                if place then
                    place.cost, place.n = place.cost + D.middle * abs(on - length / 2), #found
                    found[#found + 1] = place
                end
            end
        end
        a = b
    end
    table.sort(found, function(p, q) if p.cost ~= q.cost then return p.cost < q.cost end return p.n < q.n end)
    for _, place in ipairs(found) do
        local way = wayAt(place)
        if isGood(way, place, field, fields, links, isFree) then return way end
    end
    return nil
end

---------------------------------------------------------------------------------------------------------------------
-- what is to be done
---------------------------------------------------------------------------------------------------------------------

--- "Feld 13c", "feld13C": the same to whoever reads it
local function plain(name) return (tostring(name):lower():gsub("%s", "")) end

--- the points of the network that go with what the Lotse has made: those of its way; none if the player has changed it, or drawn on
local function wayOf(at, g, entry)
    local own, list = {}, {}
    for _, p in ipairs(entry.points) do
        local n = at(p)
        if not n then return {} end
        own[n.id] = true
        list[#list + 1] = n
    end
    local roads = 0
    for _, n in ipairs(list) do
        for _, links in ipairs({ n.out, n.incoming }) do
            for _, id in ipairs(links) do if not own[id] then roads = roads + 1 end end
        end
    end
    if roads > entry.joins then return {} end
    return list
end

function FieldTargets.plan(g, fields, q)
    local plan = { add = {}, remove = {}, clear = {}, sort = {}, made = {}, without = {}, changes = false, count = #g.nodes }
    if #fields == 0 then
        plan.made = q.made
        return plan
    end
    local at = finder(g)
    -- which destinations are the Lotse's, and which names are there
    local mine, his = {}, {}
    for i, m in ipairs(g.markers) do
        local n, own = g.byId[m.id], nil
        for _, o in ipairs(q.made) do if o.name == m.name and not mine[o] and n and at(o) == n then own = o end end
        if own then mine[own] = i else his[plain(m.name)] = his[plain(m.name)] or i end
    end
    local function sorted(i) if g.markers[i].group == UNSORTED then plan.sort[#plan.sort + 1] = i end end

    local todo, kept = {}, {}
    for _, f in ipairs(fields) do
        if f.part then
            local name = q.nameOf(f)
            if his[plain(name)] then
                sorted(his[plain(name)])
            else
                local there
                for o, i in pairs(mine) do
                    if o.name == name and Places.distance(f, o.x, o.z) == 0 then
                        there, kept[o] = true, true
                        sorted(i)
                    end
                end
                if not there then todo[#todo + 1] = { field = f, name = name } end
            end
        end
    end
    for _, o in ipairs(q.made) do
        if kept[o] then
            plan.made[#plan.made + 1] = o
        else
            if mine[o] then plan.remove[#plan.remove + 1] = mine[o] end
            for _, n in ipairs(wayOf(at, g, o)) do plan.clear[#plan.clear + 1] = { node = n.id, x = n.x, z = n.z } end
        end
    end
    table.sort(plan.remove, function(a, b) return a > b end)
    table.sort(plan.clear, function(a, b) return a.node > b.node end)

    if #plan.clear == 0 and #todo > 0 then
        local usable, taken = connected(g), {}
        for _, t in ipairs(todo) do
            local way = wayFor(g, t.field, fields, usable, taken, q.isFree)
            if way then
                for _, j in ipairs(way.joins) do taken[j.node] = true end
                local target = way.points[way.target]
                plan.add[#plan.add + 1] = { name = t.name, points = way.points, links = way.links, joins = way.joins, target = way.target }
                plan.made[#plan.made + 1] = { name = t.name, x = target.x, z = target.z, points = way.points, joins = #way.joins }
            else
                plan.without[#plan.without + 1] = t.field.name
            end
        end
    end
    table.sort(plan.made, function(a, b) return a.name < b.name end)
    plan.changes = #plan.add + #plan.remove + #plan.clear + #plan.sort > 0
    return plan
end

function FieldTargets.start(thinking, g, fields, q)
    return thinking:start(function() return FieldTargets.plan(g, fields, q) end)
end

--- is all the plan speaks of still as it was when the plan was made (that took some frames)
local function isAsPlanned(graphs, g, plan)
    local markers = graphs:getMapMarkers()
    if graphs:getWayPointsCount() ~= plan.count or #markers ~= #g.markers then return false end
    for i, m in ipairs(g.markers) do
        if markers[i].id ~= m.id or markers[i].name ~= m.name then return false end
    end
    local function isThere(p)
        local n = graphs:getWayPointById(p.node)
        return n ~= nil and n.x == p.x and n.z == p.z
    end
    for _, p in ipairs(plan.clear) do if not isThere(p) then return false end end
    for _, a in ipairs(plan.add) do
        for _, j in ipairs(a.joins) do if not isThere(j) then return false end end
    end
    return true
end

function FieldTargets.apply(graphs, g, plan, folder, height)
    if not isAsPlanned(graphs, g, plan) then return false end
    if #plan.add + #plan.sort > 0 and graphs:getGroupByName(folder) == nil then graphs:addGroup(folder, false) end
    for _, i in ipairs(plan.sort) do graphs:changeMapMarkerGroup(folder, i, false) end
    for _, i in ipairs(plan.remove) do graphs:removeMapMarker(i, false) end
    for _, p in ipairs(plan.clear) do graphs:removeWayPoint(p.node, false) end
    local function link(a, b) graphs:toggleConnectionBetween(a, b, false, false, false) end
    for _, a in ipairs(plan.add) do
        local nodes = {}
        for i, p in ipairs(a.points) do
            nodes[i] = graphs:createWayPointWithConnections(p.x, height(p.x, p.z), p.z, {}, {}, AD.FLAG_SUBPRIO, false, false, false, nil, false)
        end
        for _, l in ipairs(a.links) do link(nodes[l[1]], nodes[l[2]]) end
        for _, j in ipairs(a.joins) do
            local road = graphs:getWayPointById(j.node)
            if j.to then link(road, nodes[j.to]) else link(nodes[j.from], road) end
        end
        graphs:createMapMarker(nodes[a.target].id, a.name, false)
        graphs:changeMapMarkerGroup(folder, #graphs:getMapMarkers(), false)
    end
    return true
end

function FieldTargets.without(g, made)
    if #made == 0 then return g end
    local at, hidden = finder(g), {}
    for _, o in ipairs(made) do
        for _, p in ipairs(o.points) do
            local n = at(p)
            if n then hidden[n.id] = true end
        end
    end
    local out = { nodes = {}, byId = {}, markers = {}, mapName = g.mapName, version = g.version }
    --- (a list without what is hidden; AutoDrive's own stays as it is)
    local function seen(list)
        local kept = {}
        for _, id in ipairs(list) do if not hidden[id] then kept[#kept + 1] = id end end
        return #kept < #list and kept or list
    end
    for _, n in ipairs(g.nodes) do
        if not hidden[n.id] then
            local o, i, m = seen(n.out), seen(n.incoming), n
            if o ~= n.out or i ~= n.incoming then m = { id = n.id, x = n.x, y = n.y, z = n.z, flags = n.flags, out = o, incoming = i } end
            out.nodes[#out.nodes + 1], out.byId[n.id] = m, m
        end
    end
    for _, m in ipairs(g.markers) do if not hidden[m.id] then out.markers[#out.markers + 1] = m end end
    return out
end

return FieldTargets
