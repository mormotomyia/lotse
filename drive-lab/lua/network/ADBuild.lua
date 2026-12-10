--[[
drive-lab - ADBuild
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Small AutoDrive networks built in AutoDrive's own terms (ADNetwork's graph form), as AutoDrive networks on the maps
are made: a two-way road is a pair of one-way lanes (right-hand traffic), a junction has turning branches that split
off the inbound lane and merge into the outbound lanes, and lanes that only cross share no node.

  ADBuild.crossing(opts)   a junction of up to four arms S, W, N, E (opts.arms, default all four: a 4-way crossing;
                           { "S", "W", "E" }: a T-junction), each a two-way road ARM m long
  ADBuild.yard(opts)       a one-way road (flag 2) west to east, a recorded yard path (flag 0) joining it from the south

Coordinates: x east, z south (the game's). The arm S comes from the south (its inbound lane heads north, -z) and so
on. In the arm S's own frame: the inbound lane at x = +LANE, the outbound lane at x = -LANE; the inbound lane splits
SPLIT m from the centre into its branches (straight on, right, left), the outbound lane starts with the merge of the
branches into it, SPLIT m from the centre. The other arms are the arm S turned by 90 deg steps.
Markers: each outbound lane's end ("Süd", "West", "Nord", "Ost"), each inbound lane's start ("von Süd", ...).
]]

local ADBuild = {}

local sqrt, cos, sin, ceil, pi = math.sqrt, math.cos, math.sin, math.ceil, math.pi

ADBuild.LANE = 2.0          -- m from the road's centre line to a lane's middle (lanes 4 m apart)
ADBuild.SPLIT = 12.0        -- m from the centre: where the inbound lane splits, where the outbound lane starts
ADBuild.ARM = 150.0         -- m from the centre: the arms' ends
ADBuild.CURVE_STEP = 2.5    -- m between waypoints on curves (AutoDrive records them close)
ADBuild.STRAIGHT_STEP = 10  -- m on straights
ADBuild.INNER_STEP = 6      -- m on the straight branches through the junction

-- each arm's angle: the arm S turned by phi (x, z) -> (x cos - z sin, x sin + z cos)
local ARMS = { S = 0, W = pi / 2, N = pi, E = -pi / 2 }
local NAMES = { S = "Süd", W = "West", N = "Nord", E = "Ost" }
local ORDER = { "S", "W", "N", "E" }

local function r3(v)
    local r = math.floor(v * 1000 + 0.5) / 1000
    return r == 0 and 0 or r
end

local function turn(x, z, phi)
    local c, s = cos(phi), sin(phi)
    return x * c - z * s, x * s + z * c
end

--- a graph under construction: nodes, byId, add(x, z, flags), link(a, b) (one-way)
function ADBuild.graph(mapName)
    local g = { nodes = {}, byId = {}, markers = {}, mapName = mapName or "DriveLab", version = "3.0.1.4" }
    function g.add(x, z, flags)
        local n = { id = #g.nodes + 1, x = r3(x), y = 0, z = r3(z), out = {}, incoming = {}, flags = flags or 0 }
        g.nodes[#g.nodes + 1] = n
        g.byId[n.id] = n
        return n
    end
    function g.link(a, b)
        table.insert(a.out, b.id)
        table.insert(b.incoming, a.id)
    end
    --- nodes along points (without the first, which is `from`), linked from `from` on; the last node or `to`
    function g.chain(from, pts, flags, to)
        local prev = from
        for k, p in ipairs(pts) do
            local n
            if k == #pts and to then n = to else n = g.add(p[1], p[2], flags) end
            g.link(prev, n)
            prev = n
        end
        return prev
    end
    function g.marker(node, name)
        g.markers[#g.markers + 1] = { id = node.id, name = name, group = "All" }
    end
    --- the graph alone (what ADNetwork.save / prepare take)
    function g.plain()
        return { nodes = g.nodes, byId = g.byId, markers = g.markers, mapName = g.mapName, version = g.version }
    end
    return g
end

--- points of a straight from (x0, z0) to (x1, z1) every <= step m, without its first point
function ADBuild.line(x0, z0, x1, z1, step, out)
    out = out or {}
    local l = sqrt((x1 - x0) ^ 2 + (z1 - z0) ^ 2)
    local n = math.max(1, ceil(l / step - 1e-9))
    for k = 1, n do
        out[#out + 1] = { x0 + (x1 - x0) * k / n, z0 + (z1 - z0) * k / n }
    end
    return out
end

--- points of an arc (centre, radius, angle a0 to a1) every <= step m, without its first point
function ADBuild.arc(cx, cz, r, a0, a1, step, out)
    out = out or {}
    local n = math.max(1, ceil(math.abs(a1 - a0) * r / step - 1e-9))
    for k = 1, n do
        local a = a0 + (a1 - a0) * k / n
        out[#out + 1] = { cx + r * cos(a), cz + r * sin(a) }
    end
    return out
end

--- a junction of two-way roads as pairs of one-way lanes with turning branches. opts: arms (list of "S", "W", "N",
--- "E"), flags (all nodes; default 2: the traffic system), lane, split, arm (m), mapName.
--- -> the graph (ADNetwork's form), with g.arm[key] = { inStart, split, merge, outEnd } nodes
function ADBuild.crossing(opts)
    opts = opts or {}
    local L = opts.lane or ADBuild.LANE
    local S = opts.split or ADBuild.SPLIT
    local E = opts.arm or ADBuild.ARM
    local flags = opts.flags or 2
    local present = {}
    for _, k in ipairs(opts.arms or ORDER) do present[k] = true end
    local g = ADBuild.graph(opts.mapName or (opts.arms and #opts.arms == 3 and "DriveLab_Einmuendung"
            or "DriveLab_Kreuzung"))
    local arm = {}
    -- the split and merge nodes first (the branches join them), then the lanes out to the arms' ends
    for _, k in ipairs(ORDER) do
        if present[k] then
            local phi = ARMS[k]
            local a = {}
            a.split = g.add(turn(L, S, phi))
            a.split.flags = flags
            a.merge = g.add(turn(-L, S, phi))
            a.merge.flags = flags
            arm[k] = a
        end
    end
    for _, k in ipairs(ORDER) do
        if present[k] then
            local phi, a = ARMS[k], arm[k]
            -- the inbound lane: from the arm's end to the split
            local x0, z0 = turn(L, E, phi)
            a.inStart = g.add(x0, z0, flags)
            local x1, z1 = turn(L, S, phi)
            g.chain(a.inStart, ADBuild.line(x0, z0, x1, z1, ADBuild.STRAIGHT_STEP), flags, a.split)
            -- the outbound lane: from the merge out to the arm's end
            local x2, z2 = turn(-L, S, phi)
            local x3, z3 = turn(-L, E, phi)
            a.outEnd = g.chain(a.merge, ADBuild.line(x2, z2, x3, z3, ADBuild.STRAIGHT_STEP), flags)
        end
    end
    -- the branches: right to the arm at phi - 90 deg, straight on to phi + 180, left to phi + 90
    local function armAt(phi)
        for _, k in ipairs(ORDER) do
            local d = (ARMS[k] - phi) % (2 * pi)
            if present[k] and (d < 1e-6 or 2 * pi - d < 1e-6) then return k end
        end
    end
    for _, k in ipairs(ORDER) do
        if present[k] then
            local phi, a = ARMS[k], arm[k]
            local right, straight, left = armAt(phi - pi / 2), armAt(phi + pi), armAt(phi + pi / 2)
            local function branch(pts, to)
                local out = {}
                for _, p in ipairs(pts) do out[#out + 1] = { turn(p[1], p[2], phi) } end
                g.chain(a.split, out, flags, arm[to].merge)
            end
            if right then branch(ADBuild.arc(S, S, S - L, pi, 3 * pi / 2, ADBuild.CURVE_STEP), right) end
            if straight then branch(ADBuild.line(L, S, L, -S, ADBuild.INNER_STEP), straight) end
            if left then branch(ADBuild.arc(-S, S, S + L, 0, -pi / 2, ADBuild.CURVE_STEP), left) end
        end
    end
    for _, k in ipairs(ORDER) do
        if present[k] then g.marker(arm[k].outEnd, NAMES[k]) end
    end
    for _, k in ipairs(ORDER) do
        if present[k] then g.marker(arm[k].inStart, "von " .. NAMES[k]) end
    end
    local out = g.plain()
    out.arm = arm
    return out
end

--- a one-way road (flag 2) from x = -ROAD to x = +ROAD at z = 0, heading east, and a recorded yard path (flag 0)
--- from the south: straight north at x = -R from z = YARD to z = R, then an arc of radius R turning right onto the
--- road at (0, 0). Markers: "Straße Ende" (the road's end), "Hof" (the yard path's start), "Straße Anfang".
--- -> the graph, with g.mergeNode, g.roadStart, g.yardStart, g.roadEnd
function ADBuild.yard(opts)
    opts = opts or {}
    local ROAD = opts.road or 150
    local YARD = opts.yard or 120
    local R = opts.radius or 15
    local g = ADBuild.graph("DriveLab_Hofweg")
    local roadStart = g.add(-ROAD, 0, 2)
    local merge = g.chain(roadStart, ADBuild.line(-ROAD, 0, 0, 0, ADBuild.STRAIGHT_STEP), 2)
    local roadEnd = g.chain(merge, ADBuild.line(0, 0, ROAD, 0, ADBuild.STRAIGHT_STEP), 2)
    local yardStart = g.add(-R, YARD, 0)
    local pts = ADBuild.line(-R, YARD, -R, R, ADBuild.STRAIGHT_STEP)
    ADBuild.arc(0, R, R, pi, 3 * pi / 2, ADBuild.CURVE_STEP, pts)
    g.chain(yardStart, pts, 0, merge)
    g.marker(roadEnd, "Straße Ende")
    g.marker(yardStart, "Hof")
    g.marker(roadStart, "Straße Anfang")
    local out = g.plain()
    out.mergeNode, out.roadStart, out.yardStart, out.roadEnd = merge, roadStart, yardStart, roadEnd
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- a vehicle's course along a route, as the web page draws and samples it

local function r4(v)
    local r = math.floor(v * 10000 + 0.5) / 10000
    return r == 0 and 0 or r
end

--- the page's anchors (x, z, handles ix, iz, ox, oz) through the route's nodes (ids, in order): the tangent at each
--- node the mean of the directions of its two pieces, each handle a third of its piece long (a cubic Hermite through
--- every node: the course runs through the nodes, smooth where AutoDrive's polyline turns)
function ADBuild.anchors(g, ids)
    local out = {}
    for i, id in ipairs(ids) do
        local n = g.byId[id]
        local p, q = g.byId[ids[i - 1]], g.byId[ids[i + 1]]
        local tx, tz, lin, lout = 0, 0, 0, 0
        if p then
            lin = sqrt((n.x - p.x) ^ 2 + (n.z - p.z) ^ 2)
            if lin > 1e-9 then tx, tz = tx + (n.x - p.x) / lin, tz + (n.z - p.z) / lin end
        end
        if q then
            lout = sqrt((q.x - n.x) ^ 2 + (q.z - n.z) ^ 2)
            if lout > 1e-9 then tx, tz = tx + (q.x - n.x) / lout, tz + (q.z - n.z) / lout end
        end
        local l = sqrt(tx * tx + tz * tz)
        if l > 1e-9 then tx, tz = tx / l, tz / l end
        out[i] = { x = r4(n.x), z = r4(n.z), ix = r4(n.x - tx * lin / 3), iz = r4(n.z - tz * lin / 3),
                   ox = r4(n.x + tx * lout / 3), oz = r4(n.z + tz * lout / 3) }
    end
    return out
end

--- the page's sampling (web/index.html sample): every Bezier piece in max(8, ceil(chord / 0.5)) steps
function ADBuild.sample(a)
    local out = { { x = a[1].x, z = a[1].z } }
    for i = 2, #a do
        local p0, p3 = a[i - 1], a[i]
        local n = math.max(8, math.ceil(sqrt((p3.x - p0.x) ^ 2 + (p3.z - p0.z) ^ 2) / 0.5))
        for k = 1, n do
            local t = k / n
            local u = 1 - t
            out[#out + 1] = {
                x = r4(u * u * u * p0.x + 3 * u * u * t * p0.ox + 3 * u * t * t * p3.ix + t * t * t * p3.x),
                z = r4(u * u * u * p0.z + 3 * u * u * t * p0.oz + 3 * u * t * t * p3.iz + t * t * t * p3.z) }
        end
    end
    return out
end

return ADBuild
