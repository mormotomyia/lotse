--[[
drive-lab - network.FieldAccess (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Where a field and the road network meet (features/silo_by_road.feature). The gate, a straight piece of track out of it with
two lanes (everyone drives on the right), and from its end a way for each direction: one out onto a lane of the network,
one in from a lane of it, in bends the rig can drive. Both become part of the network, as a recorded track: where they
meet the road there is a junction like any other (traffic.Junctions), and the road goes first.

On the track there is room for one that waits: off the road with all of it, clear of the gate.

FieldAccess.inFrame(g, at) -> the network seen from the field: at = { x, z, yaw }, where the field's origin is on the map and
  how it is turned (the field's logic has its first row along +z from (0, 0) on); ids, markers and flags stay
FieldAccess.find(g (in the field's frame), q) -> access, or nil, why
  q = { edge = { x0, x1, z0, z1 } (the field's outer edge), gate = { x, z, yaw, width } (nil: anywhere along the edge), silo =
  node id (the marker to unload at), near = { x, z } (where the chopper stands: a field has no gate of its own, the user
  2026-12-16, so it is the one nearest to it (of those within nearSlack m of that the best by road); nil: the best by road
  of all), ahead = m (a gate looked for is so far at least from the next corner, driving
  with the field on the right: nothing is cut yet, team.Headland), beside = polygons no track leads out through (nil: none), radius = m (the tightest bend it can drive steadily: drive.RouteCourse), back = m (from
  the point of it that is on its way to its rear end) }
  access = { gate (with road = m of straight track beyond it: team.Round; outCrosses: the track out leads over where one waits in the track in), out, back = { node (of the network: where it joins
  the road, or leaves it), points = { x, z } (from the end of the straight piece on, or to it), length, route (m from there to the
  silo, or from it) } }
FieldAccess.join(g, access) -> a copy of the network with the track in it; access.out.first, access.back.last: the ids of its
  ends at the straight piece
FieldAccess.near(g, ways = { { from, to (ids) }, ... }, within) -> what of the network lies within so many m of these ways by road (the
  way AutoDrive would take): a whole map's junctions take long to work out, and only those on the ways count; nil: there is no way
FieldAccess.exits(g, q (as for find, without gate; least = m of straight track beyond the edge at least)) -> { exit, ... }: the other places along the edge where a full one may leave
  the field over it onto the road (features/headland.feature), at both ends of each side: exit = { gate (with road), out = { node,
  points, length, route } }; only out, it comes back by the gate
FieldAccess.joinExits(g, exits) -> a copy of the network with their tracks in it; exit.out.first: the id of its end at the
  straight piece
What takes long hands on by team.Thinking.
]]
local AD = require("network.ADNetwork")
local Dubins = require("plan.Dubins")
local Places = require("order.Places")
local Round = require("team.Round")
local Thinking = require("team.Thinking")

local FieldAccess = {}
FieldAccess.DEFAULTS = {
    reach = 90,                 -- m from the field's edge the road is looked for
    straight = { 30, 24, 19 },  -- m of straight track beyond the gate: there one waits, the gate stays free for others
    everyGate = 15,             -- m between the gates that are tried along an edge
    corner = 30,                -- m they keep from its corners
    wider = 1.15,               -- times the rig's tightest bend
    step = 4,                   -- m between the track's points
    clearOfRoad = 3.6,          -- m from the middle of a lane to the middle of one that waits, at least
    clearOfWaiting = 3.5,       -- m from the middle of the track out to the middle of one that waits in the track in
    clearOfField = 2,           -- m the track keeps to the field's edge
    gently = 40, angle = math.rad(22), -- m: the bend it comes onto the lane in at last, and leaves it in at first; so much of it:
                                -- in a tighter one its front swings out into the lane beside that (3.3 m off on the map's roads)
    detour = 1.8,               -- times the straight line: longer ones are loops
    track = 1.3,                -- a metre of track counts as that many of road
    groups = 3,                 -- for so many gates the ways by road are looked at
    nearSlack = 1,              -- m: a gate so much further from the chopper than the nearest one is as near (q.near)
    exitCorner = 6,             -- m from a corner: there a full one may leave over the edge onto the road, straight on out
                                -- over the end of a side (each a junction more on the road: only there)
}

local sin, cos, sqrt, min, max, huge, pi = math.sin, math.cos, math.sqrt, math.min, math.max, math.huge, math.pi
local crossesTheWaiting

function FieldAccess.inFrame(g, at)
    local s, c = sin(at.yaw or 0), cos(at.yaw or 0)
    local out = { nodes = {}, byId = {}, markers = g.markers, mapName = g.mapName, version = g.version }
    for i, n in ipairs(g.nodes) do
        if i % 64 == 0 then Thinking.spend(16) end
        local dx, dz = n.x - at.x, n.z - at.z
        local m = { id = n.id, x = dx * c - dz * s, y = n.y, z = dx * s + dz * c, out = n.out, incoming = n.incoming, flags = n.flags }
        out.nodes[i], out.byId[n.id] = m, m
    end
    return out
end

--- the lanes near the field: { a, b (nodes), yaw }, driven forwards from a to b
local function lanesNear(g, E)
    local D, out = FieldAccess.DEFAULTS, {}
    for i, n in ipairs(g.nodes) do
        if i % 256 == 0 then Thinking.spend(8) end
        if n.x > E.x0 - D.reach and n.x < E.x1 + D.reach and n.z > E.z0 - D.reach and n.z < E.z1 + D.reach then
            for _, id in ipairs(n.out) do
                local m = g.byId[id]
                if m and AD.edgeKind(g, n.id, id) ~= "reverse" then
                    out[#out + 1] = { a = n, b = m, yaw = math.atan2(m.x - n.x, m.z - n.z) }
                end
            end
        end
    end
    return out
end

--- m from (x, z) to the nearest of the lanes
local function toLanes(lanes, x, z)
    local best = huge
    for _, l in ipairs(lanes) do
        local dx, dz = l.b.x - l.a.x, l.b.z - l.a.z
        local l2 = dx * dx + dz * dz
        local u = l2 > 1e-9 and max(0, min(1, ((x - l.a.x) * dx + (z - l.a.z) * dz) / l2)) or 0
        best = min(best, (l.a.x + dx * u - x) ^ 2 + (l.a.z + dz * u - z) ^ 2)
    end
    Thinking.spend(#lanes / 10)
    return sqrt(best)
end

--- a gentle bend onto a lane (way 1: ending there) or off it (-1), the field on its left (side 1) or right (-1): { x, z, yaw } as
--- one drives, the lane's end of it included
local function gentle(lane, way, side)
    local D, out = FieldAccess.DEFAULTS, {}
    for a = 0, 4 do
        local turned = D.angle * a / 4
        -- (so far from the lane's node along it, and beside it)
        local on, aside = -way * D.gently * sin(turned), side * D.gently * (1 - cos(turned))
        out[a + 1] = { x = lane.x + sin(lane.yaw) * on + cos(lane.yaw) * aside, z = lane.z + cos(lane.yaw) * on - sin(lane.yaw) * aside,
                       yaw = lane.yaw - way * side * turned }
    end
    if way < 0 then return out end
    local back = {}
    for i = #out, 1, -1 do back[#back + 1] = out[i] end
    return back
end

--- from one pose to another: points `step` m apart, length; nil where that would be a loop, or over the field
local function bends(E, from, to, radius)
    local D = FieldAccess.DEFAULTS
    local path = Dubins.solve({ x = from.z, y = from.x, t = from.yaw }, { x = to.z, y = to.x, t = to.yaw }, radius)
    Thinking.spend(2)
    if not path then return nil end
    local length = Dubins.length(path)
    local dx, dz = to.x - from.x, to.z - from.z
    if length > D.detour * sqrt(dx * dx + dz * dz) + 2 then return nil end
    local points = {}
    for i, q in ipairs(Dubins.sampleMany(path, D.step)) do
        points[i] = { x = q.y, z = q.x }
        if q.y > E.x0 - D.clearOfField and q.y < E.x1 + D.clearOfField and q.x > E.z0 - D.clearOfField
                and q.x < E.z1 + D.clearOfField then return nil end
    end
    return points, length
end

--- the track from the straight piece to a lane (way 1), or from a lane to it (-1)
local function track(E, G, at, lane, way, radius)
    local onLeft = (G.x - lane.x) * cos(lane.yaw) - (G.z - lane.z) * sin(lane.yaw) > 0
    local bend = gentle(lane, way, onLeft and 1 or -1)
    local points, length = bends(E, way > 0 and at or bend[#bend], way > 0 and bend[1] or at, radius)
    if not points then return nil end
    local all = {}
    local function add(list, first, last) for i = first, last do all[#all + 1] = { x = list[i].x, z = list[i].z } end end
    if way > 0 then add(points, 1, #points); add(bend, 2, #bend) else add(bend, 1, #bend - 1); add(points, 1, #points) end
    return all, length + FieldAccess.DEFAULTS.gently * FieldAccess.DEFAULTS.angle
end

--- does one that waits at the end of the track in stand off the road with all of it
local function hasRoom(lanes, G, points, length, back)
    local D, left = FieldAccess.DEFAULTS, back
    if length + G.road < back then return false end
    for i = #points, 2, -1 do
        local a, b = points[i], points[i - 1]
        if toLanes(lanes, a.x, a.z) < D.clearOfRoad then return false end
        left = left - sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
        if left <= 0 then return true end
    end
    return false
end

--- does the track come to the lane from one side (not across it and back again)
local function staysBeside(points, lane)
    local left, right = 0, 0
    for _, p in ipairs(points) do
        local aside = (p.x - lane.x) * cos(lane.yaw) - (p.z - lane.z) * sin(lane.yaw)
        left, right = max(left, aside), max(right, -aside)
    end
    return min(left, right) < 0.5
end

--- for a gate: the shortest track onto a lane of each direction (way 1), or in from one (-1)
--- (further on along the lane it is a longer track, but the less of the road is left)
local function tracks(lanes, E, G, q, way)
    local D, best = FieldAccess.DEFAULTS, {}
    -- (the straight piece across a road already: no room for it)
    for on = 0, G.road, 2 do
        if toLanes(lanes, G.x + sin(G.yaw) * on, G.z + cos(G.yaw) * on) < D.clearOfRoad + Round.DEFAULTS.roadLane then return best end
    end
    local from = way > 0 and Round.yard(G) or Round.waits(G)
    for _, l in ipairs(lanes) do
        local n = way > 0 and l.a or l.b
        local there = { x = n.x, z = n.z, yaw = l.yaw }
        local d = (n.x - from.x) ^ 2 + (n.z - from.z) ^ 2
        if d < D.reach ^ 2 then
            local points, length = track(E, G, from, there, way, q.radius * D.wider)
            -- (sampled, its bend added, looked at beside the lane: about a unit for three of its points)
            if points then Thinking.spend(#points / 3) end
            if points and staysBeside(points, there) then
                local on = way * ((n.x - G.x) * sin(l.yaw) + (n.z - G.z) * cos(l.yaw))
                local cost = D.track * length - on
                local side = math.floor(l.yaw / (pi / 4) + 0.5) % 8
                if (not best[side] or cost < best[side].cost - 1e-6) and (way > 0 or hasRoom(lanes, G, points, length, q.back)) then
                    best[side] = { node = n.id, beyond = way > 0 and l.b.id or l.a.id, points = points, length = length, cost = cost }
                end
            end
        end
    end
    local out = {}
    for side = 0, 7 do out[#out + 1] = best[side] end
    return out
end

--- m by road between the silo and where the track meets it, or nil
local function byRoad(g, t, silo, way)
    -- (onto the lane and on along it; or along the lane to where the track leaves it)
    local job = way > 0 and AD.routeJob(g, t.beyond, silo, { prev = t.node }) or AD.routeJob(g, silo, t.beyond)
    local before = 0
    while not job:run(25) do
        Thinking.spend((job.expanded - before) * 2)
        before = job.expanded
    end
    return job.result and job.result.length
end

--- does the straight piece out of a gate lead through something beside the field
local function isBlocked(q, G)
    for _, points in ipairs(q.beside or {}) do
        for on = 1, G.road, 3 do
            if Places.distance({ points = points }, G.x + sin(G.yaw) * on, G.z + cos(G.yaw) * on) < Round.DEFAULTS.roadLane + 1.5 then return true end
        end
    end
    return false
end

local function gatesOf(q, every, corner)
    if q.gate then return { q.gate } end
    local D, E, out = FieldAccess.DEFAULTS, q.edge, {}
    -- (the last: which way one drives along that side with the field on the right)
    for _, s in ipairs({ { "x", "z0", pi, 1 }, { "x", "z1", 0, -1 }, { "z", "x0", -pi / 2, -1 }, { "z", "x1", pi / 2, 1 } }) do
        local along, other = s[1], s[1] == "x" and "z" or "x"
        -- (with `corner`: evenly from that near one corner to that near the other one)
        local from, to, step = E[along .. "0"] + (corner or D.corner), E[along .. "1"] - (corner or D.corner), every or D.everyGate
        if corner then step, to = (to - from) / math.max(1, math.floor((to - from) / step + 0.5)), to + 0.01 end
        for at = from, to, step do
            local ahead = s[4] > 0 and E[along .. "1"] - at or at - E[along .. "0"]
            if ahead >= (q.ahead or 0) then out[#out + 1] = { [along] = at, [other] = E[s[2]], yaw = s[3] } end
        end
    end
    return out
end

--- does the track out lead over where one waits at the end of the track in (a turn to the left out of it)
function crossesTheWaiting(G, out, back, length)
    local D, taken = FieldAccess.DEFAULTS, { Round.waits(G) }
    for i = #back, 2, -1 do
        if length <= 0 then break end
        taken[#taken + 1] = back[i - 1]
        length = length - sqrt((back[i].x - back[i - 1].x) ^ 2 + (back[i].z - back[i - 1].z) ^ 2)
    end
    for _, p in ipairs(out) do
        for _, w in ipairs(taken) do if (p.x - w.x) ^ 2 + (p.z - w.z) ^ 2 < D.clearOfWaiting ^ 2 then return true end end
    end
    return false
end

function FieldAccess.find(g, q)
    local D, E = FieldAccess.DEFAULTS, q.edge
    local lanes = lanesNear(g, E)
    if #lanes == 0 then return nil, string.format("no road within %d m of the field", D.reach) end
    local found = {}
    for _, gate in ipairs(gatesOf(q)) do
        for _, straight in ipairs(D.straight) do
            local G = { x = gate.x, z = gate.z, yaw = gate.yaw, width = gate.width, road = straight }
            local out, back = {}, {}
            if not isBlocked(q, G) then out, back = tracks(lanes, E, G, q, 1), tracks(lanes, E, G, q, -1) end
            if out[1] and back[1] then
                local function least(list)
                    local m = huge
                    for _, t in ipairs(list) do m = min(m, t.cost) end
                    return m
                end
                found[#found + 1] = { gate = G, out = out, back = back, cost = math.floor((least(out) + least(back)) * 100 + 0.5), n = #found }
                break
            end
        end
    end
    if #found == 0 then return nil, "no gate with a track to the road this rig can drive" end
    if q.near then
        -- (only those near the chopper)
        local nearest = huge
        for _, f in ipairs(found) do
            f.d = sqrt((f.gate.x - q.near.x) ^ 2 + (f.gate.z - q.near.z) ^ 2)
            nearest = min(nearest, f.d)
        end
        local kept = {}
        for _, f in ipairs(found) do if f.d <= nearest + D.nearSlack then kept[#kept + 1] = f end end
        found = kept
    end
    table.sort(found, function(a, b) if a.cost ~= b.cost then return a.cost < b.cost end return a.n < b.n end)
    -- the ways by road: they count for which lane it takes, and for the gate
    local best
    for i = 1, min(D.groups, #found) do
        local f, pick = found[i], {}
        for key, way in pairs({ out = 1, back = -1 }) do
            for _, t in ipairs(f[key]) do
                t.route = byRoad(g, t, q.silo, way)
                if t.route and (not pick[key] or t.route + D.track * t.length < pick[key].route + D.track * pick[key].length) then
                    pick[key] = t
                end
            end
        end
        if pick.out and pick.back then
            local all = pick.out.route + pick.back.route + D.track * (pick.out.length + pick.back.length)
            if not best or all < best.all - 1e-6 then best = { gate = f.gate, out = pick.out, back = pick.back, all = all } end
        end
    end
    if not best then return nil, "no way by road between the field and the silo" end
    best.gate.outCrosses = crossesTheWaiting(best.gate, best.out.points, best.back.points, q.back) or nil
    return best
end

function FieldAccess.exits(g, q)
    local D, E = FieldAccess.DEFAULTS, q.edge
    local lanes = lanesNear(g, E)
    local out = {}
    for _, gate in ipairs(gatesOf({ edge = E }, huge, D.exitCorner)) do
        for _, straight in ipairs(D.straight) do
            -- (q.least: m of straight piece at least; open ground round the field, the way over it comes onto the piece there)
            if straight < (q.least or 0) then break end
            local G = { x = gate.x, z = gate.z, yaw = gate.yaw, width = gate.width, road = straight }
            local best
            for _, t in ipairs(isBlocked(q, G) and {} or tracks(lanes, E, G, q, 1)) do
                if not best or t.cost < best.cost then best = t end
            end
            if best then
                best.route = byRoad(g, best, q.silo, 1)
                if best.route then out[#out + 1] = { gate = G, out = best } end
                break
            end
        end
    end
    return out
end

--- a copy of the network (as `join` makes it) with a track: from the end of the straight piece onto the road
local function copyOf(g)
    local J = { nodes = {}, byId = {}, markers = g.markers, mapName = g.mapName, version = g.version, last = 0 }
    for i, n in ipairs(g.nodes) do
        J.nodes[i], J.byId[n.id], J.last = n, n, max(J.last, n.id)
    end
    return J
end

function FieldAccess.joinExits(g, exits)
    local J = copyOf(g)
    local last = J.last
    local function own(id)
        local n = J.byId[id]
        if g.byId[id] ~= n then return n end
        local m = { id = n.id, x = n.x, y = n.y, z = n.z, out = { unpack(n.out) }, incoming = { unpack(n.incoming) }, flags = n.flags }
        for i, o in ipairs(J.nodes) do if o == n then J.nodes[i] = m end end
        J.byId[id] = m
        return m
    end
    for _, e in ipairs(exits) do
        local road, prev = own(e.out.node), nil
        for i = 1, #e.out.points - 1 do
            last = last + 1
            local p = e.out.points[i]
            local n = { id = last, x = p.x, y = road.y, z = p.z, out = {}, incoming = {}, flags = 0 }
            J.nodes[#J.nodes + 1], J.byId[last] = n, n
            if prev then
                prev.out[#prev.out + 1] = n.id
                n.incoming[#n.incoming + 1] = prev.id
            else
                e.out.first = n.id
            end
            prev = n
        end
        prev.out[#prev.out + 1] = road.id
        road.incoming[#road.incoming + 1] = prev.id
    end
    J.last = nil
    return J
end

function FieldAccess.join(g, access)
    local J = { nodes = {}, byId = {}, markers = g.markers, mapName = g.mapName, version = g.version }
    local last = 0
    for i, n in ipairs(g.nodes) do
        J.nodes[i], J.byId[n.id], last = n, n, max(last, n.id)
        if i % 256 == 0 then Thinking.spend(16) end
    end
    --- (a node of the network gets a link more: a copy of it, the network given stays as it is)
    local function own(id)
        local n = J.byId[id]
        if g.byId[id] ~= n then return n end
        local m = { id = n.id, x = n.x, y = n.y, z = n.z, out = { unpack(n.out) }, incoming = { unpack(n.incoming) }, flags = n.flags }
        for i, o in ipairs(J.nodes) do if o == n then J.nodes[i] = m end end
        J.byId[id] = m
        return m
    end
    local function add(p, y)
        last = last + 1
        local n = { id = last, x = p.x, y = y, z = p.z, out = {}, incoming = {}, flags = 0 }
        J.nodes[#J.nodes + 1], J.byId[last] = n, n
        return n
    end
    local function link(a, b)
        a.out[#a.out + 1] = b.id
        b.incoming[#b.incoming + 1] = a.id
    end
    local road, prev = own(access.out.node), nil
    for i = 1, #access.out.points - 1 do
        local n = add(access.out.points[i], road.y)
        if prev then link(prev, n) else access.out.first = n.id end
        prev = n
    end
    link(prev, road)
    prev = own(access.back.node)
    for i = 2, #access.back.points do
        local n = add(access.back.points[i], prev.y)
        link(prev, n)
        prev = n
    end
    access.back.last = prev.id
    return J
end

function FieldAccess.near(g, ways, within)
    local cells = {}
    local function cellOf(x, z) return math.floor(x / within) * 65536 + math.floor(z / within) end
    for _, w in ipairs(ways) do
        local job, before = AD.routeJob(g, w[1], w[2]), 0
        while not job:run(25) do
            Thinking.spend((job.expanded - before) * 2)
            before = job.expanded
        end
        if not job.result then return nil end
        for _, id in ipairs(job.result.nodes) do
            local n = g.byId[id]
            local key = cellOf(n.x, n.z)
            cells[key] = cells[key] or {}
            table.insert(cells[key], n)
        end
    end
    local N = { nodes = {}, byId = {}, markers = g.markers, mapName = g.mapName, version = g.version }
    for i, n in ipairs(g.nodes) do
        if i % 64 == 0 then Thinking.spend(16) end
        local is = false
        for dx = -within, within, within do
            for dz = -within, within, within do
                for _, m in ipairs(not is and cells[cellOf(n.x + dx, n.z + dz)] or {}) do
                    if (m.x - n.x) ^ 2 + (m.z - n.z) ^ 2 < within ^ 2 then is = true break end
                end
            end
        end
        if is then N.nodes[#N.nodes + 1], N.byId[n.id] = n, n end
    end
    -- (links to what is left out go; the network given stays as it is)
    for i, n in ipairs(N.nodes) do
        if i % 64 == 0 then Thinking.spend(16) end
        local whole = true
        for _, list in ipairs({ n.out, n.incoming }) do
            for _, id in ipairs(list) do if not N.byId[id] then whole = false end end
        end
        if not whole then
            local m = { id = n.id, x = n.x, y = n.y, z = n.z, flags = n.flags, out = {}, incoming = {} }
            for _, key in ipairs({ "out", "incoming" }) do
                for _, id in ipairs(n[key]) do if N.byId[id] then table.insert(m[key], id) end end
            end
            N.nodes[i], N.byId[n.id] = m, m
        end
    end
    return N
end

return FieldAccess
