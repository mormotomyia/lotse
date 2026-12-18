--[[
drive-lab - ADEdit
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The network editor ("Netz bearbeiten"): drawing and changing an AutoDrive road network (network.ADNetwork) anywhere on
the map, precisely, with sensible radii, and getting a valid AutoDrive network out. Asked for by the user on
2026-12-10: AutoDrive's own editor draws only where the vehicle stands, and imprecisely.

  local ADEdit = require("network.ADEdit")
  local g = ADEdit.copy(AD.parse(xml))     -- the editor works on its own copy
  ADEdit.road(g, spec)                     -- a road drawn as Bezier curves: one-way, dual, or two lanes
  ADEdit.repairCorner(g, ids, radius)      -- a tight corner replaced by an arc
  ADEdit.replay(g, ops)                    -- operations (the page's list, undo = fewer of them)
  ADEdit.saveInto(xml, g)                  -- the original file with the edited network in it

Ids. While editing, the loaded nodes keep their ids; new ones get ids after the largest (never reused); deleted ones
leave holes. AutoDrive keeps its waypoints in an array (GraphManager.lua: wayPoints[id], #wayPoints; removeWayPoint
shifts every later id down by one), so the saved file has them renumbered densely in the list's order (compact).

Heights. A new node gets y = -1: AutoDrive puts every waypoint with y == -1 onto the terrain when a game is loaded
(ADGraphManager:checkYPositionIntegrity, from AutoDrive:init). A node split into a link takes the height between its
neighbours, a moved node keeps its own.

Lanes. Right-hand traffic: on a two-lane road the lane driving the way it was drawn is on the right (x east, z south:
facing +z the right is -x), the other one on the left. A road's end is connected to the lanes near it: each lane end to
the lane whose direction fits best (the lane arriving into the one going the same way, the one leaving out of the
other), through an arc of the minimum radius tangent to both (or the largest that fits, with a warning). AutoDrive
refuses turns of more than 80 deg from one point to the next; the arcs' points are close enough for that.

Points. Every 2..3 m in tight curves, up to maxStep on straights: the step is the chord whose distance from the curve
(sagitta) is `sagitta` m, sqrt(8 R sagitta), between minStep and maxStep; spread evenly by that measure.
]]

local AD = require("network.ADNetwork")

local ADEdit = {}

local sqrt, floor, ceil, abs, atan2, max, min, huge = math.sqrt, math.floor, math.ceil, math.abs, math.atan2,
        math.max, math.min, math.huge
local cos, sin, tan, rad, deg, pi = math.cos, math.sin, math.tan, math.rad, math.deg, math.pi

ADEdit.DEFAULTS = {
    minRadius = 11,         -- m: a tractor with a Cargos (ADCheck rigRadius)
    margin = 1.04,          -- arcs the editor makes (joins, repairs) aim this much above minRadius when there is room
    spacing = 5.4,          -- m between a road's two lanes when the network has none to measure
    snap = 3,               -- m: a road's end this near the network is connected to it
    sample = 0.25,          -- m between the points of a drawn curve
    sagitta = 0.08,         -- m: how far a link may run off the curve it stands for
    minStep = 2,            -- m between nodes at the least
    maxStep = 15,           -- m between nodes at the most (straights)
    window = 1.5,           -- m each side: the radius of a drawn curve at a point
    checkWindow = 3,        -- m each side: how ADCheck measures a curve through the nodes (its `window`)
    tightRadius = 25,       -- m: curves tighter than this get nodes a fixed chord (checkWindow) apart
    halfChordRadius = 9.4,  -- m: curves tighter than this get half that chord
    joinTolerance = 1.0,    -- m: a lane end this near the lane it joins is joined there, without a curve
    nodeTolerance = 1.5,    -- m along a lane: an existing node this near the joining point is used (no split)
    alignedAngle = 12,      -- deg: a lane end turning less onto the lane it joins needs no arc
    reach = 120,            -- m: how far a lane is followed to join it
    cornerChain = 60,       -- m: how far a corner's legs are followed (their nodes may make room for the arc)
    cornerOffLine = 1.0,    -- m: a leg's node this far off its line is not taken away for the arc
}

---------------------------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------------------------

local function indexOf(list, v)
    for i = 1, #list do
        if list[i] == v then return i end
    end
    return nil
end

local function addUnique(list, v)
    if not indexOf(list, v) then list[#list + 1] = v end
end

local function removeAll(list, v)
    for i = #list, 1, -1 do
        if list[i] == v then table.remove(list, i) end
    end
end

local function options(...)
    local o = {}
    for k, v in pairs(ADEdit.DEFAULTS) do o[k] = v end
    for i = 1, select("#", ...) do
        local t = select(i, ...)
        if t then
            for k, v in pairs(t) do o[k] = v end
        end
    end
    return o
end

local function unit(dx, dz)
    local l = sqrt(dx * dx + dz * dz)
    if l < 1e-12 then return 0, 0, 0 end
    return dx / l, dz / l, l
end

local function dist(a, b)
    return sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

--- a number in German: decimal comma, d decimals
local function de(v, d)
    local s = string.format("%." .. (d or 0) .. "f", v)
    if s == "-0" then s = "0" end
    return (s:gsub("%.", ","))
end

--- the signed turn (rad) from direction a to direction b; < 0 turns towards the left normal (x east, z south:
--- facing +z the left is +x)
local function turnAngle(ax, az, bx, bz)
    return atan2(ax * bz - az * bx, ax * bx + az * bz)
end

local at      -- the point at s m along a polyline (below)

local function circumradius(ax, az, bx, bz, cx, cz)
    local abx, abz, acx, acz = bx - ax, bz - az, cx - ax, cz - az
    local cross = abx * acz - abz * acx
    if abs(cross) < 1e-9 then return huge end
    local a = sqrt((cx - bx) ^ 2 + (cz - bz) ^ 2)
    local b = sqrt(acx * acx + acz * acz)
    local c = sqrt(abx * abx + abz * abz)
    return a * b * c / (2 * abs(cross))
end

---------------------------------------------------------------------------------------------------------------------
-- the graph: copy, nodes, links, markers
---------------------------------------------------------------------------------------------------------------------

--- ADNetwork caches what it works out (segment grid, rings, junctions, turns per node): gone after a change
local function dirty(g)
    g._grid, g._rings, g._crossings, g._areas, g.junctions, g.stopLines = nil, nil, nil, nil, nil, nil
    for _, n in ipairs(g.nodes) do
        if n._transit then n._transit = nil end
    end
end

--- the editor's own copy of a graph (ADNetwork.parse / load): nodes, byId, markers, mapName, version, nextId
function ADEdit.copy(g)
    local nodes, byId, maxId = {}, {}, 0
    for i, n in ipairs(g.nodes) do
        local out, inc = {}, {}
        for k, v in ipairs(n.out) do out[k] = v end
        for k, v in ipairs(n.incoming) do inc[k] = v end
        local c = { id = n.id, x = n.x, y = n.y or 0, z = n.z, flags = n.flags or 0, out = out, incoming = inc }
        nodes[i] = c
        byId[c.id] = c
        if c.id > maxId then maxId = c.id end
    end
    local markers = {}
    for i, m in ipairs(g.markers or {}) do
        markers[i] = { id = m.id, name = m.name, group = m.group or "All" }
    end
    return { nodes = nodes, byId = byId, markers = markers, mapName = g.mapName, version = g.version,
             nextId = maxId + 1 }
end

local function nextId(g)
    if g.nextId == nil then
        local m = 0
        for _, n in ipairs(g.nodes) do m = max(m, n.id) end
        g.nextId = m + 1
    end
    local id = g.nextId
    g.nextId = id + 1
    return id
end

local function newNode(g, x, z, flags, y)
    local n = { id = nextId(g), x = x, y = y or -1, z = z, flags = flags or 0, out = {}, incoming = {} }
    g.nodes[#g.nodes + 1] = n
    g.byId[n.id] = n
    return n
end

local function need(g, id)
    local n = g.byId[id]
    if n == nil then error("Punkt " .. tostring(id) .. " gibt es nicht", 0) end
    return n
end

--- a new node; its id
function ADEdit.addNode(g, x, z, flags, y)
    local n = newNode(g, x, z, flags, y)
    dirty(g)
    return n.id
end

local function rawLink(g, a, b, kind)
    local A, B = need(g, a), need(g, b)
    if a == b then error("ein Punkt kann nicht mit sich selbst verbunden werden", 0) end
    if kind == "dual" then
        addUnique(A.out, b); addUnique(B.incoming, a)
        addUnique(B.out, a); addUnique(A.incoming, b)
    elseif kind == "reverse" then
        addUnique(A.out, b)
        removeAll(B.incoming, a)
    else
        addUnique(A.out, b); addUnique(B.incoming, a)
    end
end

local function rawUnlink(g, a, b)
    local A, B = g.byId[a], g.byId[b]
    if A then removeAll(A.out, b); removeAll(A.incoming, b) end
    if B then removeAll(B.out, a); removeAll(B.incoming, a) end
end

--- a -> b as AutoDrive stores it: "one" (a.out has b, b.incoming has a), "dual" (both ways), "reverse" (a.out has b,
--- b.incoming lacks a: driven backwards)
function ADEdit.link(g, a, b, kind)
    rawLink(g, a, b, kind or "one")
    dirty(g)
end

--- no link between a and b any more, either way
function ADEdit.unlink(g, a, b)
    rawUnlink(g, a, b)
    dirty(g)
end

local function linked(g, a, b)
    local A, B = g.byId[a], g.byId[b]
    return A ~= nil and B ~= nil and (indexOf(A.out, b) ~= nil or indexOf(B.out, a) ~= nil)
end

--- the link between a and b made `kind` from a to b ("one", "dual", "reverse")
function ADEdit.setEdgeKind(g, a, b, kind)
    if not linked(g, a, b) then error("keine Verbindung zwischen " .. a .. " und " .. b, 0) end
    if kind ~= "one" and kind ~= "dual" and kind ~= "reverse" then error("unbekannte Art " .. tostring(kind), 0) end
    rawUnlink(g, a, b)
    rawLink(g, a, b, kind)
    dirty(g)
end

local function rawDelete(g, ids)
    local gone = {}
    for _, id in ipairs(ids) do
        if g.byId[id] then gone[id] = true end
    end
    if next(gone) == nil then return end
    local kept = {}
    for _, n in ipairs(g.nodes) do
        if gone[n.id] then
            g.byId[n.id] = nil
        else
            kept[#kept + 1] = n
            -- every reference, also links driven backwards into a deleted one (its incoming lacks them)
            for _, list in ipairs({ n.out, n.incoming }) do
                for k = #list, 1, -1 do
                    if gone[list[k]] then table.remove(list, k) end
                end
            end
        end
    end
    g.nodes = kept
    for k = #g.markers, 1, -1 do
        if gone[g.markers[k].id] then table.remove(g.markers, k) end
    end
end

--- the nodes deleted, with their links and markers
function ADEdit.deleteNodes(g, ids)
    for _, id in ipairs(ids) do need(g, id) end
    rawDelete(g, ids)
    dirty(g)
end

function ADEdit.moveNode(g, id, x, z)
    local n = need(g, id)
    n.x, n.z = x, z
    dirty(g)
end

function ADEdit.setFlags(g, id, flags)
    need(g, id).flags = flags
    dirty(g)
end

local function markerAt(g, id)
    for i, m in ipairs(g.markers) do
        if m.id == id then return m, i end
    end
    return nil
end

--- a map marker on node id: a new one, or its marker renamed (a node has one)
function ADEdit.setMarker(g, id, name, group)
    need(g, id)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then error("ein Ziel braucht einen Namen", 0) end
    for _, m in ipairs(g.markers) do
        if m.name == name and m.id ~= id then error("ein Ziel „" .. name .. "“ gibt es schon (Punkt " .. m.id .. ")", 0) end
    end
    local m = markerAt(g, id)
    if m then
        m.name = name
        if group then m.group = group end
    else
        g.markers[#g.markers + 1] = { id = id, name = name, group = group or "All" }
    end
end

function ADEdit.removeMarker(g, id)
    local _, i = markerAt(g, id)
    if i == nil then error("Punkt " .. tostring(id) .. " hat kein Ziel", 0) end
    table.remove(g.markers, i)
end

--- the flags a node splitting a -> b gets: the bits both have; subprio when the link leads to a subprio node
local function splitFlags(A, B, kind)
    local fa, fb = A.flags or 0, B.flags or 0
    local common = 0
    for bit = 0, 4 do
        local v = 2 ^ bit
        if floor(fa / v) % 2 == 1 and floor(fb / v) % 2 == 1 then common = common + v end
    end
    if kind ~= "dual" and fb % 2 == 1 and common % 2 == 0 then common = common + 1 end
    return common
end

--- a new node on the link between a and b (either way) at the point nearest (x, z); the link's kind on both halves.
--- Its id
local function rawSplit(g, a, b, x, z)
    local A, B = need(g, a), need(g, b)
    local fwd, bwd = AD.edgeKind(g, a, b), AD.edgeKind(g, b, a)
    if fwd == nil and bwd == nil then error("keine Verbindung zwischen " .. a .. " und " .. b, 0) end
    if fwd == nil then
        A, B, a, b = B, A, b, a
        fwd, bwd = bwd, fwd
    end
    local dx, dz = B.x - A.x, B.z - A.z
    local l2 = dx * dx + dz * dz
    local t = l2 > 0 and ((x - A.x) * dx + (z - A.z) * dz) / l2 or 0.5
    t = max(0.001, min(0.999, t))
    local y = -1
    if (A.y or -1) ~= -1 and (B.y or -1) ~= -1 then y = A.y + (B.y - A.y) * t end
    local kind = fwd
    local n = newNode(g, A.x + dx * t, A.z + dz * t, splitFlags(A, B, kind), y)
    -- both one-way links (a -> b one and b -> a one) are AutoDrive's "dual"; a -> b one and b -> a reverse stay so
    rawUnlink(g, a, b)
    if kind == "dual" then
        rawLink(g, a, n.id, "dual"); rawLink(g, n.id, b, "dual")
    else
        rawLink(g, a, n.id, kind); rawLink(g, n.id, b, kind)
        if bwd ~= nil then rawLink(g, b, n.id, bwd); rawLink(g, n.id, a, bwd) end
    end
    return n.id
end

function ADEdit.splitEdge(g, a, b, x, z)
    local id = rawSplit(g, a, b, x, z)
    dirty(g)
    return id
end

--- the segments of the network once each: { a, b } with a.out having b
local function eachSegment(g, fn)
    for _, A in ipairs(g.nodes) do
        for _, bid in ipairs(A.out) do
            local B = g.byId[bid]
            if B and B ~= A and not (indexOf(B.out, A.id) and bid < A.id) then fn(A, B) end
        end
    end
end

local function project(px, pz, A, B)
    local dx, dz = B.x - A.x, B.z - A.z
    local l2 = dx * dx + dz * dz
    local t = l2 > 0 and ((px - A.x) * dx + (pz - A.z) * dz) / l2 or 0
    t = max(0, min(1, t))
    local x, z = A.x + dx * t, A.z + dz * t
    return x, z, t, sqrt((x - px) ^ 2 + (z - pz) ^ 2)
end

--- what (x, z) snaps to within r m: the nearest node { node, x, z, d }, else the nearest point of a link
--- { edge = { a, b }, x, z, t, d }, else nil
function ADEdit.snap(g, x, z, r)
    local best, bd = nil, r
    for _, n in ipairs(g.nodes) do
        local d = sqrt((n.x - x) ^ 2 + (n.z - z) ^ 2)
        if d <= bd then best, bd = n, d end
    end
    if best then return { node = best.id, x = best.x, z = best.z, d = bd } end
    local e
    bd = r
    eachSegment(g, function(A, B)
        if min(A.x, B.x) - r <= x and max(A.x, B.x) + r >= x and min(A.z, B.z) - r <= z and max(A.z, B.z) + r >= z then
            local px, pz, t, d = project(x, z, A, B)
            if d <= bd then e, bd = { edge = { A.id, B.id }, x = px, z = pz, t = t, d = d }, d end
        end
    end)
    return e
end

---------------------------------------------------------------------------------------------------------------------
-- saving: dense ids as AutoDrive needs them, written into the original file
---------------------------------------------------------------------------------------------------------------------

--- the graph renumbered 1..n in its nodes' order (AutoDrive's list); links and markers follow, links to nodes that are
--- gone and markers on them are dropped. Returns old id -> new id
function ADEdit.compact(g)
    local map = {}
    for i, n in ipairs(g.nodes) do map[n.id] = i end
    local byId = {}
    for i, n in ipairs(g.nodes) do
        for _, list in ipairs({ n.out, n.incoming }) do
            local k = 1
            for j = 1, #list do
                local v = map[list[j]]
                if v then list[k] = v; k = k + 1 end
            end
            for j = #list, k, -1 do list[j] = nil end
        end
        n.id = i
        n._transit = nil
        byId[i] = n
    end
    g.byId = byId
    local markers = {}
    for _, m in ipairs(g.markers) do
        if map[m.id] then markers[#markers + 1] = { id = map[m.id], name = m.name, group = m.group } end
    end
    g.markers = markers
    g.nextId = #g.nodes + 1
    dirty(g)
    return map
end

--- a renumbered copy (the graph itself keeps its ids)
function ADEdit.compacted(g)
    local c = ADEdit.copy(g)
    ADEdit.compact(c)
    return c
end

--- the block <tag>...</tag> in s: its start and end (inclusive), or nil
local function block(s, tag)
    local a = s:find("<" .. tag .. ">", 1, true)
    if not a then return nil end
    local _, b = s:find("</" .. tag .. ">", a, true)
    if not b then return nil end
    return a, b
end

--- the original AutoDrive file (its text) with the edited network in it: its <waypoints> and <mapmarker> as
--- ADNetwork.save writes them (dense ids); everything else (AutoDrive's settings) as it was
function ADEdit.saveInto(xml, g)
    local saved = AD.save(ADEdit.compacted(g))
    local nl = xml:find("\r\n", 1, true) and "\r\n" or (xml:find("\n", 1, true) and "\n" or "")
    local function part(tag)
        local a, b = block(saved, tag)
        if not a then return nil end
        local p = saved:sub(a, b)
        if nl ~= "\r\n" then p = p:gsub("\r\n%s*", nl) end
        return p
    end
    local out = xml
    for _, tag in ipairs({ "waypoints", "mapmarker" }) do
        local new = part(tag)
        local a, b = block(out, tag)
        if a and new then
            out = out:sub(1, a - 1) .. new .. out:sub(b + 1)
        elseif a then
            -- nothing of it any more: the block goes with its line
            local lineStart = a
            while lineStart > 1 and out:sub(lineStart - 1, lineStart - 1):match("[ \t]") do lineStart = lineStart - 1 end
            local after = b + 1
            if out:sub(after, after + #nl - 1) == nl and nl ~= "" then after = after + #nl end
            out = out:sub(1, lineStart - 1) .. out:sub(after)
        elseif new then
            local close = out:find("</AutoDrive>", 1, true)
            if not close then error("kein </AutoDrive> in der Datei", 0) end
            local lineStart = close
            while lineStart > 1 and out:sub(lineStart - 1, lineStart - 1):match("[ \t]") do lineStart = lineStart - 1 end
            local indent = nl ~= "" and "    " or ""
            out = out:sub(1, lineStart - 1) .. indent .. new .. nl .. out:sub(lineStart)
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- the network's typical lane spacing: its two-direction roads
---------------------------------------------------------------------------------------------------------------------

--- the network's typical gap between the two directions of a road: one-way lanes running opposite ways side by side
--- (2..12 m apart, within 20 deg), the median gap of each such pair of lanes (with at least 5 places), then the median
--- of those pairs: the user's own roads (not the map's traffic system, flag 2) when there are 3 such pairs, else all.
--- nil when there is none
function ADEdit.typicalSpacing(g)
    local byId = g.byId
    local segs, cell, grid = {}, 16, {}
    local oneIn, oneOut = {}, {}
    local function isMap(n) return floor((n.flags or 0) / 2) % 2 == 1 end
    for _, A in ipairs(g.nodes) do
        for _, bid in ipairs(A.out) do
            local B = byId[bid]
            if B and B ~= A and indexOf(B.incoming, A.id) and not indexOf(A.incoming, bid) then
                local ux, uz, l = unit(B.x - A.x, B.z - A.z)
                if l > 0.1 then
                    local s = { A = A, B = B, ux = ux, uz = uz, map = isMap(A) and isMap(B) }
                    segs[#segs + 1] = s
                    oneOut[A.id] = (oneOut[A.id] or 0) + 1
                    oneIn[bid] = (oneIn[bid] or 0) + 1
                    for cx = floor(min(A.x, B.x) / cell), floor(max(A.x, B.x) / cell) do
                        for cz = floor(min(A.z, B.z) / cell), floor(max(A.z, B.z) / cell) do
                            local k = cx * 1000003 + cz
                            local c = grid[k]
                            if c == nil then c = {}; grid[k] = c end
                            c[#c + 1] = s
                        end
                    end
                end
            end
        end
    end
    -- lanes: one-way links through nodes with one way in and one out
    local parent = {}
    local function find(i)
        while parent[i] and parent[i] ~= i do
            parent[i] = parent[parent[i]] or parent[i]
            i = parent[i]
        end
        return i
    end
    for _, s in ipairs(segs) do
        if oneOut[s.A.id] == 1 and oneIn[s.B.id] == 1 then
            local a, b = find(s.A.id), find(s.B.id)
            parent[a] = parent[a] or a
            parent[b] = parent[b] or b
            if a ~= b then parent[b] = a end
        end
    end
    local cosPar = cos(rad(20))
    local pairsOf = {}
    for _, s in ipairs(segs) do
        -- the middle of each segment: its gap to the nearest opposite one
        local mx, mz = (s.A.x + s.B.x) / 2, (s.A.z + s.B.z) / 2
        local best, other = 12, nil
        for cx = floor((mx - 12) / cell), floor((mx + 12) / cell) do
            for cz = floor((mz - 12) / cell), floor((mz + 12) / cell) do
                for _, o in ipairs(grid[cx * 1000003 + cz] or {}) do
                    if o ~= s and s.ux * o.ux + s.uz * o.uz <= -cosPar then
                        local _, _, t, d = project(mx, mz, o.A, o.B)
                        if t > 0 and t < 1 and d >= 2 and d < best then best, other = d, o end
                    end
                end
            end
        end
        if other then
            local key = find(s.A.id) .. ":" .. find(other.A.id)
            local p = pairsOf[key]
            if p == nil then p = { map = s.map and other.map, gaps = {} }; pairsOf[key] = p end
            p.gaps[#p.gaps + 1] = best
        end
    end
    local function median(list)
        table.sort(list)
        local n = #list
        return n % 2 == 1 and list[(n + 1) / 2] or (list[n / 2] + list[n / 2 + 1]) / 2
    end
    local own, all = {}, {}
    for _, p in pairs(pairsOf) do
        if #p.gaps >= 5 then
            local m = median(p.gaps)
            all[#all + 1] = m
            if not p.map then own[#own + 1] = m end
        end
    end
    if #own >= 3 then return median(own) end
    if #all > 0 then return median(all) end
    return nil
end

---------------------------------------------------------------------------------------------------------------------
-- curves: Bezier, resampling, offsets, radius, AutoDrive-like points
---------------------------------------------------------------------------------------------------------------------

--- a polyline resampled every `step` m along it (first and last point kept)
local function resample(pts, step)
    if #pts < 2 then return { { x = pts[1].x, z = pts[1].z } } end
    local out = { { x = pts[1].x, z = pts[1].z } }
    local carry = 0           -- m along the polyline since the last point put out
    for i = 2, #pts do
        local a, b = pts[i - 1], pts[i]
        local l = dist(a, b)
        local pos = step - carry
        while pos <= l + 1e-12 do
            local f = l > 0 and pos / l or 0
            out[#out + 1] = { x = a.x + (b.x - a.x) * f, z = a.z + (b.z - a.z) * f }
            pos = pos + step
        end
        carry = l - (pos - step)
    end
    local last = pts[#pts]
    local tail = out[#out]
    if dist(tail, last) < step * 0.3 and #out > 1 then
        out[#out] = { x = last.x, z = last.z }
    elseif dist(tail, last) > 1e-9 then
        out[#out + 1] = { x = last.x, z = last.z }
    end
    return out
end
ADEdit.resample = resample

local function cubic(p0, c1, c2, p3, t)
    local u = 1 - t
    return u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p3.x,
           u * u * u * p0.z + 3 * u * u * t * c1.z + 3 * u * t * t * c2.z + t * t * t * p3.z
end

--- the cubic Bezier curves through anchors { x, z, ix, iz, ox, oz } (in and out handles, absolute; on the anchor: a
--- straight) as a polyline of points `step` m apart (default DEFAULTS.sample)
function ADEdit.bezier(anchors, step)
    step = step or ADEdit.DEFAULTS.sample
    if #anchors == 0 then return {} end
    local fine = { { x = anchors[1].x, z = anchors[1].z } }
    for i = 2, #anchors do
        local p0, p3 = anchors[i - 1], anchors[i]
        local c1 = { x = p0.ox or p0.x, z = p0.oz or p0.z }
        local c2 = { x = p3.ix or p3.x, z = p3.iz or p3.z }
        local len = dist(p0, c1) + dist(c1, c2) + dist(c2, p3)
        local n = max(16, ceil(len / 0.02))
        for k = 1, n do
            local x, z = cubic(p0, c1, c2, p3, k / n)
            fine[#fine + 1] = { x = x, z = z }
        end
    end
    return resample(fine, step)
end

--- the unit direction of the polyline at point i (central difference)
local function tangent(pts, i)
    local a, b = pts[max(1, i - 1)], pts[min(#pts, i + 1)]
    return unit(b.x - a.x, b.z - a.z)
end

--- the polyline moved sideways by d m (> 0: to the left of its direction; facing +z the left is +x), resampled
local function offset(pts, d, step)
    local out = {}
    for i, p in ipairs(pts) do
        local tx, tz = tangent(pts, i)
        out[i] = { x = p.x + tz * d, z = p.z - tx * d }
    end
    return resample(out, step or ADEdit.DEFAULTS.sample)
end
ADEdit.offset = offset

local function reversed(pts)
    local out = {}
    for i = #pts, 1, -1 do out[#out + 1] = pts[i] end
    return out
end

local function cumulative(pts)
    local cum = { 0 }
    for i = 2, #pts do cum[i] = cum[i - 1] + dist(pts[i - 1], pts[i]) end
    return cum
end

--- the radius of the polyline at each point: the circle through the points `window` m before and after
local function radii(pts, window)
    local cum = cumulative(pts)
    local R = {}
    local n = #pts
    local lo, hi = 1, 1
    for i = 1, n do
        while lo < i and cum[i] - cum[lo + 1] >= window do lo = lo + 1 end
        if hi < i then hi = i end
        while hi < n and cum[hi] - cum[i] < window do hi = hi + 1 end
        if lo < i and hi > i then
            local a, b, c = pts[lo], pts[i], pts[hi]
            R[i] = circumradius(a.x, a.z, b.x, b.z, c.x, c.z)
        else
            R[i] = huge
        end
    end
    -- the ends: as their neighbours
    for i = 1, n do
        if R[i] == huge then
            local j = i
            if i <= 2 then j = i + 1 elseif i >= n - 1 then j = i - 1 end
            if R[j] and R[j] ~= huge and (i <= 2 or i >= n - 1) then R[i] = R[j] end
        end
    end
    return R, cum
end

--- the radius at each node as ADCheck measures it: the circle through the node and the points `window` m along the
--- node line each side (interpolated on the links; a neighbour farther away: that neighbour). The ends: huge
function ADEdit.measuredRadii(nodes, window)
    window = window or 3
    local cum = cumulative(nodes)
    local n = #nodes
    local function pointAt(s)
        if s <= 0 then return nodes[1].x, nodes[1].z end
        if s >= cum[n] then return nodes[n].x, nodes[n].z end
        local x, z = at(nodes, cum, s)
        return x, z
    end
    local R = {}
    for i = 1, n do
        if i == 1 or i == n then
            R[i] = huge
        else
            -- a neighbour farther than the window: that neighbour (as the check does)
            local sb = cum[i] - cum[i - 1] >= window and cum[i - 1] or cum[i] - window
            local sf = cum[i + 1] - cum[i] >= window and cum[i + 1] or cum[i] + window
            local ax, az = pointAt(sb)
            local bx, bz = pointAt(sf)
            R[i] = circumradius(ax, az, nodes[i].x, nodes[i].z, bx, bz)
        end
    end
    return R
end

--- AutoDrive-like node positions along a dense polyline (both ends kept). In curves tighter than tightRadius (and
--- 3 m around them) the nodes are a fixed chord apart, checkWindow (3 m) or half of it below halfChordRadius: ADCheck
--- measures a curve through the points 3 m along it, so it then sees the radius as drawn. A tight stretch at the end
--- of the line is stepped from that end (the join to a lane is a node of it). Elsewhere the step comes from the local
--- radius (sqrt(8 R sagitta), minStep..maxStep, the least within 3 m), spread evenly by that measure.
function ADEdit.placeNodes(pts, opts)
    local o = options(opts)
    if #pts < 2 then return { { x = pts[1].x, z = pts[1].z } } end
    local R, cum = radii(pts, o.window)
    local n = #pts
    local total = cum[n]
    if total < 1e-6 then return { { x = pts[1].x, z = pts[1].z } } end
    local W = o.checkWindow

    -- the step of the free stretches: from the radius, the least within 3 m
    local step = {}
    for i = 1, n do
        local c = R[i] == huge and o.maxStep or sqrt(8 * R[i] * o.sagitta)
        step[i] = max(o.minStep, min(o.maxStep, c))
    end
    local eroded = {}
    do
        local lo, hi = 1, 1
        for i = 1, n do
            while cum[i] - cum[lo] > 3 do lo = lo + 1 end
            while hi < n and cum[hi + 1] - cum[i] <= 3 do hi = hi + 1 end
            local m = huge
            for j = lo, hi do if step[j] < m then m = step[j] end end
            eroded[i] = m
        end
    end

    -- the tight stretches [a, b] (m along), grown by W each side, those closer than 2 W joined
    local intervals = {}
    do
        local i = 1
        while i <= n do
            if R[i] < o.tightRadius then
                local j = i
                while j < n and R[j + 1] < o.tightRadius do j = j + 1 end
                local a, b = max(0, cum[i] - W), min(total, cum[j] + W)
                local last = intervals[#intervals]
                if last and a - last.b < 2 * W then last.b = b else intervals[#intervals + 1] = { a = a, b = b } end
                i = j + 1
            else
                i = i + 1
            end
        end
    end
    -- the chord in a tight stretch at s: W, half of it where the curve within W ahead is tighter than halfChordRadius
    local function chordAt(s)
        local x, z, _, _, k = at(pts, cum, s)
        local m = huge
        local j = k
        while j <= n and cum[j] - s <= W do
            if R[j] < m then m = R[j] end
            j = j + 1
        end
        return m < o.halfChordRadius and W / 2 or W
    end
    -- from s, the point exactly c m away (straight) along the line in direction dir (1 forward, -1 back): its s
    local function chordFrom(s, c, dir)
        local px, pz = at(pts, cum, s)
        local _, _, _, _, k = at(pts, cum, s)
        local j = dir > 0 and k + 1 or k
        while j >= 1 and j <= n and (pts[j].x - px) ^ 2 + (pts[j].z - pz) ^ 2 < c * c do j = j + dir end
        if j < 1 or j > n then return nil end
        local a, b = pts[j - dir], pts[j]
        local dx, dz = b.x - a.x, b.z - a.z
        local fx, fz = a.x - px, a.z - pz
        local A2 = dx * dx + dz * dz
        local B2 = 2 * (fx * dx + fz * dz)
        local C2 = fx * fx + fz * fz - c * c
        local t = A2 > 0 and (-B2 + sqrt(max(0, B2 * B2 - 4 * A2 * C2))) / (2 * A2) or 0
        t = max(0, min(1, t))
        local sa, sb = cum[j - dir], cum[j]
        return sa + (sb - sa) * t
    end
    -- the nodes of each tight stretch (s values), stepped from its start (or from the line's end when it reaches it)
    local spans = {}
    for _, iv in ipairs(intervals) do
        local list = {}
        if iv.b >= total - 1e-9 and iv.a > 1e-9 then
            local s = total
            list[1] = s
            while true do
                local c = chordAt(max(0, s - W))
                local nx = chordFrom(s, c, -1)
                if nx == nil or nx <= iv.a then break end
                list[#list + 1] = nx
                s = nx
                if s <= iv.a then break end
            end
            local r = {}
            for k = #list, 1, -1 do r[#r + 1] = list[k] end
            list = r
        else
            local s = iv.a
            list[1] = s
            while s < iv.b do
                local c = chordAt(s)
                if iv.b >= total - 1e-9 and total - s <= 1.5 * c then
                    -- the whole line is tight: the last bit shared
                    if total - s > c then list[#list + 1] = (s + total) / 2 end
                    list[#list + 1] = total
                    break
                end
                local nx = chordFrom(s, c, 1)
                if nx == nil then list[#list + 1] = total; break end
                list[#list + 1] = nx
                s = nx
            end
        end
        spans[#spans + 1] = list
    end
    -- the free stretches between them, spread evenly
    local sList = {}
    local function free(a, b)
        if b - a < 1e-6 then return end
        local us, ss = { 0 }, { a }
        local u = 0
        local _, _, _, _, k0 = at(pts, cum, a)
        for k = k0, n - 1 do
            local s0, s1 = max(cum[k], a), min(cum[k + 1], b)
            if s1 > s0 then
                u = u + (s1 - s0) / ((eroded[k] + eroded[k + 1]) / 2)
                us[#us + 1], ss[#ss + 1] = u, s1
            end
            if cum[k + 1] >= b then break end
        end
        local m = max(1, ceil(u - 1e-9))
        local q = 2
        for kk = 1, m - 1 do
            local target = u * kk / m
            while q < #us and us[q] < target do q = q + 1 end
            local f = (us[q] > us[q - 1]) and (target - us[q - 1]) / (us[q] - us[q - 1]) or 0
            sList[#sList + 1] = ss[q - 1] + (ss[q] - ss[q - 1]) * f
        end
    end
    local cur = 0
    sList[1] = 0
    for _, list in ipairs(spans) do
        local first = list[1]
        if first > cur + 1e-6 then
            free(cur, first)
        end
        for _, s in ipairs(list) do
            if s > sList[#sList] + 0.3 then sList[#sList + 1] = s end
        end
        cur = sList[#sList]
    end
    if cur < total - 1e-6 then
        free(cur, total)
        if total - sList[#sList] < 0.3 and #sList > 1 then sList[#sList] = total else sList[#sList + 1] = total end
    end
    local out = {}
    for i, s in ipairs(sList) do
        local x, z = at(pts, cum, s)
        out[i] = { x = x, z = z }
    end
    out[1] = { x = pts[1].x, z = pts[1].z }
    out[#out] = { x = pts[n].x, z = pts[n].z }
    return out
end

--- the point and the unit direction at s m along a polyline (with its cumulative lengths)
function at(pts, cum, s)
    local n = #pts
    if s <= 0 then
        local tx, tz = unit(pts[2].x - pts[1].x, pts[2].z - pts[1].z)
        return pts[1].x + tx * s, pts[1].z + tz * s, tx, tz, 1
    end
    if s >= cum[n] then
        local tx, tz = unit(pts[n].x - pts[n - 1].x, pts[n].z - pts[n - 1].z)
        return pts[n].x + tx * (s - cum[n]), pts[n].z + tz * (s - cum[n]), tx, tz, n - 1
    end
    local lo, hi = 1, n
    while hi - lo > 1 do
        local mid = floor((lo + hi) / 2)
        if cum[mid] <= s then lo = mid else hi = mid end
    end
    local a, b = pts[lo], pts[hi]
    local l = cum[hi] - cum[lo]
    local f = l > 0 and (s - cum[lo]) / l or 0
    local tx, tz = unit(b.x - a.x, b.z - a.z)
    return a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f, tx, tz, lo
end

--- the polyline up to s m (the point at s the last one)
local function cutEnd(pts, cum, s)
    local out = {}
    for i = 1, #pts do
        if cum[i] < s - 1e-9 then out[#out + 1] = pts[i] else break end
    end
    local x, z = at(pts, cum, s)
    out[#out + 1] = { x = x, z = z }
    return out
end

--- the direction over the last `back` m of a polyline (into its last point)
local function endDirection(pts, back)
    local cum = cumulative(pts)
    local x, z = at(pts, cum, max(0, cum[#pts] - back))
    local e = pts[#pts]
    local tx, tz, l = unit(e.x - x, e.z - z)
    if l < 1e-9 then tx, tz = tangent(pts, #pts) end
    return tx, tz
end

--- a cubic Bezier from p (direction t1) to q (direction t2), handles h1 and h2 m, dense
local function connectorCurve(px, pz, t1x, t1z, h1, qx, qz, t2x, t2z, h2, step)
    return ADEdit.bezier({ { x = px, z = pz, ox = px + t1x * h1, oz = pz + t1z * h1 },
                           { x = qx, z = qz, ix = qx - t2x * h2, iz = qz - t2z * h2 } }, step)
end

---------------------------------------------------------------------------------------------------------------------
-- joining a lane end to the network
---------------------------------------------------------------------------------------------------------------------

--- every link that is driven forwards (a -> b with b knowing a as incoming; a dual link both ways), near (x, z):
--- { a, b, ux, uz, d }
local function lanesNear(g, x, z, r, own)
    local out = {}
    for _, A in ipairs(g.nodes) do
        if not own[A.id] then
            for _, bid in ipairs(A.out) do
                local B = g.byId[bid]
                if B and B ~= A and not own[bid] and indexOf(B.incoming, A.id)
                        and min(A.x, B.x) - r <= x and max(A.x, B.x) + r >= x
                        and min(A.z, B.z) - r <= z and max(A.z, B.z) + r >= z then
                    local _, _, _, d = project(x, z, A, B)
                    if d <= r then
                        local ux, uz = unit(B.x - A.x, B.z - A.z)
                        out[#out + 1] = { a = A.id, b = bid, ux = ux, uz = uz, d = d }
                    end
                end
            end
        end
    end
    return out
end

--- the lane through link a -> b followed both ways up to `reach` m (at a fork the straightest way): node ids in
--- driving order
local function followLane(g, a, b, reach, own)
    local function drivable(p, q) -- p -> q driven forwards
        local P, Q = g.byId[p], g.byId[q]
        return P and Q and indexOf(P.out, q) and indexOf(Q.incoming, p)
    end
    local ahead, seen = { a, b }, { [a] = true, [b] = true }
    local len = dist(g.byId[a], g.byId[b])
    while len < reach do
        local p, c = g.byId[ahead[#ahead - 1]], g.byId[ahead[#ahead]]
        local ux, uz = unit(c.x - p.x, c.z - p.z)
        local best, bestTurn
        for _, q in ipairs(c.out) do
            if not seen[q] and not own[q] and drivable(c.id, q) then
                local Q = g.byId[q]
                local vx, vz = unit(Q.x - c.x, Q.z - c.z)
                local t = abs(turnAngle(ux, uz, vx, vz))
                if t < rad(80) and (bestTurn == nil or t < bestTurn) then best, bestTurn = q, t end
            end
        end
        if not best then break end
        ahead[#ahead + 1] = best
        seen[best] = true
        len = len + dist(c, g.byId[best])
    end
    local behind = {}
    len = 0
    local first, second = a, b
    while len < reach do
        local c, nx = g.byId[first], g.byId[second]
        local ux, uz = unit(nx.x - c.x, nx.z - c.z)
        local best, bestTurn
        for _, p in ipairs(c.incoming) do
            if not seen[p] and not own[p] and drivable(p, c.id) then
                local P = g.byId[p]
                local vx, vz = unit(c.x - P.x, c.z - P.z)
                local t = abs(turnAngle(vx, vz, ux, uz))
                if t < rad(80) and (bestTurn == nil or t < bestTurn) then best, bestTurn = p, t end
            end
        end
        if not best then break end
        behind[#behind + 1] = best
        seen[best] = true
        len = len + dist(g.byId[best], c)
        second, first = first, best
    end
    local ids = {}
    for i = #behind, 1, -1 do ids[#ids + 1] = behind[i] end
    for _, id in ipairs(ahead) do ids[#ids + 1] = id end
    return ids
end

--- where on the lane T (points, cum) the point (x, z) is nearest: s, the point, its distance
local function nearestOn(T, cum, x, z)
    local bestS, bestD, bx, bz = 0, huge, T[1].x, T[1].z
    for i = 2, #T do
        local px, pz, t, d = project(x, z, T[i - 1], T[i])
        if d < bestD then
            bestD, bestS, bx, bz = d, cum[i - 1] + t * (cum[i] - cum[i - 1]), px, pz
        end
    end
    return bestS, bx, bz, bestD
end

--- where the ray from (x, z) along (tx, tz) crosses the lane T: lambda (m along the ray, may be < 0) and s on T
local function rayCross(T, cum, x, z, tx, tz, lo, hi)
    local best
    for i = 2, #T do
        local a, b = T[i - 1], T[i]
        local ex, ez = b.x - a.x, b.z - a.z
        local den = tx * ez - tz * ex
        if abs(den) > 1e-9 then
            local wx, wz = a.x - x, a.z - z
            local lambda = (wx * ez - wz * ex) / den
            local mu = (wx * tz - wz * tx) / den
            if mu >= -1e-6 and mu <= 1 + 1e-6 and lambda >= lo and lambda <= hi then
                if best == nil or abs(lambda) < abs(best.lambda) then
                    best = { lambda = lambda, s = cum[i - 1] + mu * (cum[i] - cum[i - 1]) }
                end
            end
        end
    end
    return best
end

--- how a lane's last point (pts, driving order) joins the network: the lane it runs into (its direction fits best),
--- an arc of radius minRadius tangent to both (or the largest that fits), the point where it meets that lane (an
--- existing node near it, or a link to split). backward: the lane's first point instead, fed by the lane it comes from
--- (pts are then given reversed, ending at that first point). { trimmed (pts up to the arc), connector (pts after the
--- trimmed ones up to the joining point), attach = { node } | { a, b, x, z }, warnings } or nil, warning
local function joinEnd(g, pts, o, backward, own)
    local E = pts[#pts]
    local tx, tz = endDirection(pts, 2)
    local cands = lanesNear(g, E.x, E.z, o.joinRadius, own)
    local best, bestDot
    for _, c in ipairs(cands) do
        local ux, uz = c.ux, c.uz
        if backward then ux, uz = -ux, -uz end
        local d = tx * ux + tz * uz
        if bestDot == nil or d > bestDot + 0.05 or (abs(d - bestDot) <= 0.05 and c.d < best.d) then
            best, bestDot = c, d
        end
    end
    if not best then
        return nil, { kind = "free", x = E.x, z = E.z, text = "kein Weg in der Nähe: Ende ohne Anschluss" }
    end
    if bestDot < -0.17 then
        return nil, { kind = "direction", x = E.x, z = E.z,
                      text = "keine Spur in passender Fahrtrichtung in der Nähe: Ende ohne Anschluss" }
    end
    local ids = followLane(g, best.a, best.b, o.reach, own)
    if backward then
        local r = {}
        for i = #ids, 1, -1 do r[#r + 1] = ids[i] end
        ids = r
    end
    local T = {}
    for i, id in ipairs(ids) do T[i] = g.byId[id] end
    local Tcum = cumulative(T)
    local Tlen = Tcum[#T]
    local warnings = {}
    local R = o.minRadius
    local cum = cumulative(pts)
    local Llen = cum[#pts]

    local sP, Px, Pz = nearestOn(T, Tcum, E.x, E.z)
    local _, _, dTx, dTz = at(T, Tcum, sP)
    local theta = turnAngle(tx, tz, dTx, dTz)
    -- the joining point at s m along T: an existing node a little further on (s moves onto it: the arc only gets
    -- gentler) or right there, else the link split there
    local function attachAt(sWanted)
        local _, _, _, _, seg = at(T, Tcum, sWanted)
        seg = max(1, min(#T - 1, seg))
        if sWanted - Tcum[seg] <= 0.3 then return { node = T[seg].id }, Tcum[seg] end
        if Tcum[seg + 1] - sWanted <= o.nodeTolerance then return { node = T[seg + 1].id }, Tcum[seg + 1] end
        local x, z = at(T, Tcum, sWanted)
        return { a = T[seg].id, b = T[seg + 1].id, x = x, z = z }, sWanted
    end
    local trimmed, connector, sA, attach
    if abs(theta) < rad(o.alignedAngle) then
        local gap = sqrt((E.x - Px) ^ 2 + (E.z - Pz) ^ 2)
        if gap <= o.joinTolerance then
            trimmed, connector = {}, {}
            attach, sA = attachAt(sP)
            for i = 1, #pts - 1 do trimmed[i] = pts[i] end
        else
            -- beside it: an S-curve onto it (two arcs of R: sqrt(4 R offset) along it)
            local side = abs((E.x - Px) * dTz - (E.z - Pz) * dTx)
            local ahead = side > 0.3 and max(4, sqrt(4 * R * side)) or 0
            attach, sA = attachAt(min(Tlen, sP + ahead))
            local qx, qz, qtx, qtz = at(T, Tcum, sA)
            local h = sqrt((qx - E.x) ^ 2 + (qz - E.z) ^ 2) / 3
            trimmed = pts
            connector = connectorCurve(E.x, E.z, tx, tz, h, qx, qz, qtx, qtz, h, o.sample)
            table.remove(connector, 1)
        end
    else
        local hit = rayCross(T, Tcum, E.x, E.z, tx, tz, -(o.joinRadius + 2), o.joinRadius + 40)
        local e, sI
        if hit then
            e, sI = hit.lambda, hit.s
        else
            e, sI = (Px - E.x) * tx + (Pz - E.z) * tz, sP
        end
        local keep = min(2, Llen / 2)
        local roomL = Llen + e - keep
        local roomT = Tlen - sI - 0.5
        -- the turn from the lane at the arc's start to T at its end (T may curve: a few rounds)
        local thetaUse, half, d, dUse = theta
        for _ = 1, 5 do
            half = abs(thetaUse) / 2
            d = R * o.margin * tan(half)
            dUse = max(0, min(d, roomL, roomT))
            local _, _, t1x, t1z = at(pts, cum, Llen + e - dUse)
            local _, _, qtx, qtz = at(T, Tcum, sI + dUse)
            local th = turnAngle(t1x, t1z, qtx, qtz)
            local done = abs(abs(th) - abs(thetaUse)) < rad(0.3)
            thetaUse = th
            if done then break end
        end
        half = abs(thetaUse) / 2
        local Ruse = dUse / tan(half)
        if Ruse < R - 1e-6 then
            warnings[#warnings + 1] = { kind = "radius", value = Ruse, x = E.x, z = E.z,
                text = string.format("Anschluss: Platz nur für %s m Radius – mind. %s m nötig", de(Ruse, 1), de(R)) }
        end
        local sT1 = Llen + e - dUse
        if dUse < 0.5 then
            -- no room for an arc at all: straight onto the lane, as close as it gets
            sT1 = min(Llen, max(0, sT1))
            trimmed = cutEnd(pts, cum, sT1)
            attach, sA = attachAt(min(Tlen, sI + 0.5))
            local qx, qz = at(T, Tcum, sA)
            connector = { { x = qx, z = qz } }
        else
            local x1, z1, t1x, t1z = at(pts, cum, sT1)
            trimmed = cutEnd(pts, cum, sT1)
            attach, sA = attachAt(sI + dUse)
            local qx, qz, qtx, qtz = at(T, Tcum, sA)
            local h = 4 / 3 * tan(abs(thetaUse) / 4) * Ruse
            -- (moved on to a node: the arc's end handle that much longer)
            connector = connectorCurve(x1, z1, t1x, t1z, h, qx, qz, qtx, qtz, h + max(0, sA - sI - dUse), o.sample)
            table.remove(connector, 1)
        end
    end
    local ax, az
    if attach.node then ax, az = g.byId[attach.node].x, g.byId[attach.node].z else ax, az = attach.x, attach.z end
    if #connector > 0 then
        connector[#connector] = { x = ax, z = az }
    else
        connector = { { x = ax, z = az } }
    end
    return { trimmed = trimmed, connector = connector, attach = attach, warnings = warnings }
end

--- the node an attach point stands for: the node, or a new one splitting the link (the link may be split already by
--- another lane: then the part of it nearest the point)
local function attachNode(g, att)
    if att.node then return att.node end
    if linked(g, att.a, att.b) then return rawSplit(g, att.a, att.b, att.x, att.z) end
    local best, bd
    for _, id in ipairs({ att.a, att.b }) do
        local A = g.byId[id]
        for _, list in ipairs({ A.out, A.incoming }) do
            for _, o in ipairs(list) do
                local _, _, t, d = project(att.x, att.z, A, g.byId[o])
                if t > 0 and t < 1 and (bd == nil or d < bd) then best, bd = { id, o }, d end
            end
        end
    end
    if best then return rawSplit(g, best[1], best[2], att.x, att.z) end
    error("Anschlusspunkt nicht mehr gefunden", 0)
end

---------------------------------------------------------------------------------------------------------------------
-- roads
---------------------------------------------------------------------------------------------------------------------

--- a road drawn as Bezier curves through spec.anchors ({ x, z, ix, iz, ox, oz }):
---   lanes = 1 (one-way as drawn; dual = true: both ways on one lane) or 2 (right-hand traffic, spacing m apart),
---   flags (0 own way, 2 traffic system), minRadius,
---   start / end = { connect = true }: that end joins the lanes near it.
--- { lanes = { { ids in driving order } } (two lanes: the one driving as drawn first), created = { ids },
---   warnings = { { kind = "radius" | "free" | "direction", value, x, z, text } } }
function ADEdit.road(g, spec, opts)
    local o = options(opts, spec)
    o.lanes = spec.lanes or 1
    o.spacing = spec.spacing or o.spacing
    local centre = ADEdit.bezier(spec.anchors or {}, o.sample)
    if #centre < 2 or cumulative(centre)[#centre] < 1 then error("eine Straße braucht zwei Punkte", 0) end
    o.joinRadius = o.snap + (o.lanes == 2 and o.spacing / 2 or 0) + 0.5
    local kind = (o.lanes ~= 2 and spec.dual) and "dual" or "one"
    local geos
    if o.lanes == 2 then
        -- the right lane drives as drawn, the left one back; a lane's first point is at the road's start / end
        geos = { { pts = offset(centre, -o.spacing / 2, o.sample), from = "start", to = "end" },
                 { pts = reversed(offset(centre, o.spacing / 2, o.sample)), from = "end", to = "start" } }
    else
        geos = { { pts = centre, from = "start", to = "end" } }
    end
    local wantJoin = { start = spec.start and spec.start.connect, ["end"] = spec["end"] and spec["end"].connect }
    local result = { lanes = {}, created = {}, warnings = {} }
    local own = {}
    local freeTold = {}
    local function warn(w) result.warnings[#result.warnings + 1] = w end
    local function free(which, p)
        if not freeTold[which] then
            freeTold[which] = true
            warn({ kind = "free", x = p.x, z = p.z,
                   text = (which == "start" and "Anfang" or "Ende") .. " der Straße ohne Anschluss (Sackgasse)" })
        end
    end
    -- one lane built (nothing changed in g yet): its joins with the arcs `margin` above minRadius, its nodes, the
    -- radius the check will measure (the least, and the stretches below minRadius)
    local function buildLane(geo, margin)
        local oo = setmetatable({ margin = margin }, { __index = o })
        local pts = geo.pts
        local b = { warnings = {}, free = {} }
        if wantJoin[geo.to] then
            local j, w = joinEnd(g, pts, oo, false, own)
            if j then b.tail = j else b.warnings[#b.warnings + 1] = w; b.free[geo.to] = true end
        end
        if wantJoin[geo.from] then
            local j, w = joinEnd(g, reversed(pts), oo, true, own)
            if j then b.head = j else b.warnings[#b.warnings + 1] = w; b.free[geo.from] = true end
        end
        local head, tail = b.head, b.tail
        -- the lane between its two joins: the end's arc cut off from the start's
        local cum = cumulative(pts)
        local sFrom, sTo = 0, cum[#pts]
        if tail then sTo = cumulative(tail.trimmed)[#tail.trimmed] end
        if head then sFrom = cum[#pts] - cumulative(head.trimmed)[#head.trimmed] end
        if sFrom > sTo then
            b.warnings[#b.warnings + 1] = { kind = "short", x = pts[1].x, z = pts[1].z,
                                            text = "Straße zu kurz für die Anschlussbögen an beiden Enden" }
            local mid = (sFrom + sTo) / 2
            sFrom, sTo = mid, mid
        end
        local line = {}
        if head then
            local c = reversed(head.connector)
            for i = 1, #c do line[#line + 1] = c[i] end
        end
        local x0, z0 = at(pts, cum, sFrom)
        line[#line + 1] = { x = x0, z = z0 }
        for i = 1, #pts do
            if cum[i] > sFrom + 1e-6 and cum[i] < sTo - 1e-6 then line[#line + 1] = pts[i] end
        end
        local x1, z1 = at(pts, cum, sTo)
        line[#line + 1] = { x = x1, z = z1 }
        if tail then
            for i = 1, #tail.connector do line[#line + 1] = tail.connector[i] end
        end
        -- (points closer than 1 cm are one)
        local clean = { line[1] }
        for i = 2, #line do
            if dist(clean[#clean], line[i]) > 0.01 then clean[#clean + 1] = line[i] end
        end
        if #clean < 2 then clean[2] = { x = clean[1].x + 0.01, z = clean[1].z } end
        local dense = resample(clean, o.sample)
        b.joinLimited = false
        for _, j in ipairs({ head or false, tail or false }) do
            for _, w in ipairs(j and j.warnings or {}) do
                b.warnings[#b.warnings + 1] = w
                if w.kind == "radius" then b.joinLimited = true end
            end
        end
        b.placed = ADEdit.placeNodes(dense, o)
        -- too tight where the network check will say so: measured as it measures (through the nodes)
        local Rm = ADEdit.measuredRadii(b.placed, o.checkWindow)
        b.least = huge
        b.tight = {}
        local cur
        for i = 1, #b.placed do
            if Rm[i] < b.least then b.least = Rm[i] end
            if Rm[i] < o.minRadius * 0.995 then
                if cur == nil then
                    cur = { kind = "radius", value = Rm[i], x = b.placed[i].x, z = b.placed[i].z }
                    b.tight[#b.tight + 1] = cur
                elseif Rm[i] < cur.value then
                    cur.value, cur.x, cur.z = Rm[i], b.placed[i].x, b.placed[i].z
                end
            else
                cur = nil
            end
        end
        return b
    end
    for _, geo in ipairs(geos) do
        -- the joining arcs a little wider while the check would still find them too tight (a lane they join may curve)
        local b = buildLane(geo, o.margin)
        if (b.head or b.tail) and not b.joinLimited then
            local m = o.margin
            for _ = 1, 4 do
                if b.least >= o.minRadius * 0.995 then break end
                m = m * min(1.3, o.minRadius / b.least * 1.02)
                local b2 = buildLane(geo, m)
                if b2.least > b.least then b = b2 end
                if b2.joinLimited then break end
            end
        end
        for _, w in ipairs(b.warnings) do warn(w) end
        for which in pairs(b.free) do freeTold[which] = true end
        if not wantJoin[geo.to] then free(geo.to, geo.pts[#geo.pts]) end
        if not wantJoin[geo.from] then free(geo.from, geo.pts[1]) end
        for _, w in ipairs(b.tight) do
            w.text = string.format("Kurve mit %s m Radius – mind. %s m nötig", de(w.value, 1), de(o.minRadius))
            warn(w)
        end
        local head, tail, placed = b.head, b.tail, b.placed
        local ids = {}
        for i, p in ipairs(placed) do
            local id
            if i == 1 and head then
                id = attachNode(g, head.attach)
            elseif i == #placed and tail then
                id = attachNode(g, tail.attach)
            else
                id = newNode(g, p.x, p.z, spec.flags or 0).id
                result.created[#result.created + 1] = id
                own[id] = true
            end
            if ids[#ids] ~= id then ids[#ids + 1] = id end
        end
        for i = 2, #ids do rawLink(g, ids[i - 1], ids[i], kind) end
        result.lanes[#result.lanes + 1] = ids
    end
    dirty(g)
    return result
end

---------------------------------------------------------------------------------------------------------------------
-- repairing a tight corner
---------------------------------------------------------------------------------------------------------------------

local function neighbours(n)
    local set, list = {}, {}
    for _, l in ipairs({ n.out, n.incoming }) do
        for _, v in ipairs(l) do
            if v ~= n.id and not set[v] then set[v] = true; list[#list + 1] = v end
        end
    end
    return list
end

--- a node in the middle of one lane: two neighbours, nothing else
local function isSimple(n)
    return #neighbours(n) == 2
end

--- the runs (paths along links) the ids make, each { ids } in driving order where there is one
local function runsOf(g, ids)
    local inSet = {}
    for _, id in ipairs(ids) do if g.byId[id] then inSet[id] = true end end
    local done, runs = {}, {}
    for _, id in ipairs(ids) do
        if inSet[id] and not done[id] then
            -- the component, walked from one of its ends
            local comp, stack = {}, { id }
            done[id] = true
            while #stack > 0 do
                local c = table.remove(stack)
                comp[#comp + 1] = c
                for _, nb in ipairs(neighbours(g.byId[c])) do
                    if inSet[nb] and not done[nb] then done[nb] = true; stack[#stack + 1] = nb end
                end
            end
            local start = comp[1]
            for _, c in ipairs(comp) do
                local k = 0
                for _, nb in ipairs(neighbours(g.byId[c])) do if inSet[nb] then k = k + 1 end end
                if k <= 1 then start = c; break end
            end
            local run, seen, cur = { start }, { [start] = true }, start
            while true do
                local nx
                for _, nb in ipairs(neighbours(g.byId[cur])) do
                    if inSet[nb] and not seen[nb] then nx = nb; break end
                end
                if not nx then break end
                run[#run + 1] = nx
                seen[nx] = true
                cur = nx
            end
            if #run < #comp then error("die gewählten Punkte sind keine einfache Folge", 0) end
            -- driving order: the first link driven forwards
            if #run >= 2 then
                local A, B = g.byId[run[1]], g.byId[run[2]]
                if not (indexOf(A.out, B.id) and indexOf(B.incoming, A.id)) then
                    local r = {}
                    for i = #run, 1, -1 do r[#r + 1] = run[i] end
                    run = r
                end
            end
            runs[#runs + 1] = run
        end
    end
    return runs
end

--- the leg from node `from` away from `prev` while the nodes are simple, up to maxLen m: { ids }, from first
local function leg(g, from, prev, maxLen, stop)
    local out = { from }
    local len, p, c = 0, prev, from
    while len < maxLen and isSimple(g.byId[c]) do
        local nb = neighbours(g.byId[c])
        local nx = nb[1] == p and nb[2] or nb[1]
        if nx == nil or stop[nx] or indexOf(out, nx) then break end
        len = len + dist(g.byId[c], g.byId[nx])
        out[#out + 1] = nx
        p, c = c, nx
    end
    return out
end

local function repairRun(g, run, R, o, result)
    local warnings = result.warnings
    local inRun = {}
    for _, id in ipairs(run) do inRun[id] = true end
    -- junctions at the run's ends stay where they are (they become the legs' ends)
    while #run > 0 and not isSimple(g.byId[run[1]]) do inRun[table.remove(run, 1)] = nil end
    while #run > 0 and not isSimple(g.byId[run[#run]]) do inRun[table.remove(run)] = nil end
    if #run == 0 then error("nur Abzweige gewählt: da ist keine Ecke zu reparieren", 0) end
    for _, id in ipairs(run) do
        if not isSimple(g.byId[id]) then
            error("Abzweig oder Einmündung mitten in der Ecke (Punkt " .. id .. "): nicht automatisch zu reparieren", 0)
        end
    end
    local first, last = g.byId[run[1]], g.byId[run[#run]]
    -- the neighbours outside the run: before (driving into it) and after
    local function outside(n)
        local r = {}
        for _, nb in ipairs(neighbours(n)) do if not inRun[nb] then r[#r + 1] = nb end end
        return r
    end
    local bCand, aCand = outside(first), outside(last)
    local b0, a0
    if #run == 1 then
        if #bCand ~= 2 then error("Ecke ohne zwei Nachbarn", 0) end
        local p, q = bCand[1], bCand[2]
        -- the one driving into it first
        if indexOf(g.byId[p].out, first.id) and indexOf(first.incoming, p) then b0, a0 = p, q else b0, a0 = q, p end
    else
        b0, a0 = bCand[1], aCand[1]
    end
    if not b0 or not a0 then error("die Ecke hat kein Davor und Danach", 0) end
    local kind = AD.edgeKind(g, b0, first.id) or AD.edgeKind(g, first.id, b0)
    if kind == "reverse" then error("rückwärts zu fahrende Verbindung: nicht automatisch zu reparieren", 0) end
    local B = leg(g, b0, first.id, o.cornerChain, inRun)
    local Aleg = leg(g, a0, last.id, o.cornerChain, inRun)
    local B0, A0 = g.byId[b0], g.byId[a0]
    -- the legs' directions: into the run and out of it
    local u1x, u1z, u2x, u2z
    if B[2] and dist(g.byId[B[2]], B0) >= 1 then
        u1x, u1z = unit(B0.x - g.byId[B[2]].x, B0.z - g.byId[B[2]].z)
    else
        u1x, u1z = unit(first.x - B0.x, first.z - B0.z)
    end
    if Aleg[2] and dist(g.byId[Aleg[2]], A0) >= 1 then
        u2x, u2z = unit(g.byId[Aleg[2]].x - A0.x, g.byId[Aleg[2]].z - A0.z)
    else
        u2x, u2z = unit(A0.x - last.x, A0.z - last.z)
    end
    local theta = turnAngle(u1x, u1z, u2x, u2z)
    if abs(theta) > rad(170) then error("eine Wende: nicht automatisch zu reparieren", 0) end
    local keepB, keepA = b0, a0
    local consumed = {}
    local line
    local Ruse = R
    -- where the legs' lines meet
    local den = u1x * u2z - u1z * u2x
    local lambda, mu
    if abs(den) > 1e-9 then
        local wx, wz = A0.x - B0.x, A0.z - B0.z
        -- B0 + u1 lambda = A0 - u2 mu
        lambda = (wx * u2z - wz * u2x) / den
        mu = (wx * u1z - wz * u1x) / den
        mu = -mu
        -- check: B0 + u1 lambda == A0 - u2 mu
    end
    if abs(theta) < rad(3) or lambda == nil or lambda < -0.5 or mu < -0.5 then
        -- nearly straight (a zig-zag) or legs that do not meet ahead: a smooth curve from leg to leg
        local h = dist(B0, A0) / 3
        line = connectorCurve(B0.x, B0.z, u1x, u1z, h, A0.x, A0.z, u2x, u2z, h, o.sample)
        Ruse = nil
    else
        local Ix, Iz = B0.x + u1x * lambda, B0.z + u1z * lambda
        local half = abs(theta) / 2
        local d = R * o.margin * tan(half)
        -- the legs give room: their nodes inside the arc's reach go (if simple and on the line)
        local function room(legIds, sign, ux, uz, ox, oz)
            local keep, avail = legIds[1], nil
            local gone = {}
            for k, id in ipairs(legIds) do
                local n = g.byId[id]
                local D = sign * ((Ix - n.x) * ux + (Iz - n.z) * uz)
                local off = abs((n.x - ox) * uz - (n.z - oz) * ux)
                keep, avail = id, D
                if D >= d then break end
                local canGo = k < #legIds and isSimple(n) and off <= o.cornerOffLine
                if not canGo then break end
                gone[#gone + 1] = id
            end
            return keep, avail, gone
        end
        local _, roomB, goneB = room(B, 1, u1x, u1z, B0.x, B0.z)
        local _, roomA, goneA = room(Aleg, -1, u2x, u2z, A0.x, A0.z)
        local dUse = min(d, roomB, roomA)
        if dUse < 0.3 then error("kein Platz für einen Bogen", 0) end
        Ruse = dUse / tan(half)
        if Ruse < R - 1e-6 then
            warnings[#warnings + 1] = { kind = "radius", value = Ruse, x = Ix, z = Iz,
                text = string.format("Ecke: Platz nur für %s m Radius – mind. %s m nötig", de(Ruse, 1), de(R)) }
        end
        -- only what the arc needs goes
        local function within(list, sign, ux, uz)
            local r = {}
            for _, id in ipairs(list) do
                local n = g.byId[id]
                if sign * ((Ix - n.x) * ux + (Iz - n.z) * uz) < dUse then r[#r + 1] = id end
            end
            return r
        end
        for _, id in ipairs(within(goneB, 1, u1x, u1z)) do consumed[#consumed + 1] = id end
        for _, id in ipairs(within(goneA, -1, u2x, u2z)) do consumed[#consumed + 1] = id end
        -- keepB / keepA: the first leg node not taken
        local takenSet = {}
        for _, id in ipairs(consumed) do takenSet[id] = true end
        for _, id in ipairs(B) do if not takenSet[id] then keepB = id; break end end
        for _, id in ipairs(Aleg) do if not takenSet[id] then keepA = id; break end end
        local T1x, T1z = Ix - u1x * dUse, Iz - u1z * dUse
        local T2x, T2z = Ix + u2x * dUse, Iz + u2z * dUse
        -- the centre: on the side it turns to
        local lx, lz = u1z, -u1x
        if theta > 0 then lx, lz = -lx, -lz end
        local Cx, Cz = T1x + lx * Ruse, T1z + lz * Ruse
        local a0a = atan2(T1z - Cz, T1x - Cx)
        local a1a = atan2(T2z - Cz, T2x - Cx)
        local delta = a1a - a0a
        if delta > pi then delta = delta - 2 * pi elseif delta < -pi then delta = delta + 2 * pi end
        local KB, KA = g.byId[keepB], g.byId[keepA]
        line = { { x = KB.x, z = KB.z } }
        if dist(KB, { x = T1x, z = T1z }) > 0.01 then line[#line + 1] = { x = T1x, z = T1z } end
        local steps = max(8, ceil(abs(delta) * Ruse / 0.05))
        for k = 1, steps do
            local a = a0a + delta * k / steps
            line[#line + 1] = { x = Cx + Ruse * cos(a), z = Cz + Ruse * sin(a) }
        end
        if dist(KA, { x = T2x, z = T2z }) > 0.01 then line[#line + 1] = { x = KA.x, z = KA.z } end
        line[#line] = { x = KA.x, z = KA.z }
        line = resample(line, o.sample)
    end
    -- the old corner goes; its markers move onto the new arc
    local goneIds = {}
    for _, id in ipairs(run) do goneIds[#goneIds + 1] = id end
    for _, id in ipairs(consumed) do goneIds[#goneIds + 1] = id end
    local flags = first.flags or 0
    local movedMarkers = {}
    for _, id in ipairs(goneIds) do
        local m = markerAt(g, id)
        if m then movedMarkers[#movedMarkers + 1] = { m = m, x = g.byId[id].x, z = g.byId[id].z } end
    end
    for _, mm in ipairs(movedMarkers) do mm.m.id = -1 end
    rawDelete(g, goneIds)
    local placed = ADEdit.placeNodes(line, o)
    local ids = { keepB }
    for i = 2, #placed - 1 do
        local n = newNode(g, placed[i].x, placed[i].z, flags)
        ids[#ids + 1] = n.id
        result.created[#result.created + 1] = n.id
    end
    ids[#ids + 1] = keepA
    for i = 2, #ids do rawLink(g, ids[i - 1], ids[i], kind) end
    for _, id in ipairs(goneIds) do result.removed[#result.removed + 1] = id end
    for _, mm in ipairs(movedMarkers) do
        local best, bd = keepB, huge
        for _, id in ipairs(ids) do
            local d = sqrt((g.byId[id].x - mm.x) ^ 2 + (g.byId[id].z - mm.z) ^ 2)
            if d < bd then best, bd = id, d end
        end
        mm.m.id = best
        warnings[#warnings + 1] = { kind = "marker", x = mm.x, z = mm.z,
                                    text = "Ziel „" .. mm.m.name .. "“ auf den neuen Bogen gelegt (Punkt " .. best .. ")" }
    end
    if Ruse and (result.radius == nil or Ruse < result.radius) then result.radius = Ruse end
end

--- a tight corner (the nodes of a check finding, or nodes chosen on the map) replaced by an arc of `radius` m tangent
--- to the lane before and after it (the largest that fits when the legs leave less room: warned), points AutoDrive-
--- like; the links at both ends stay. Several runs (e.g. both lanes of a road) are repaired each on its own.
--- { created = { ids }, removed = { ids }, radius (the arc's, the least), warnings }
function ADEdit.repairCorner(g, ids, radius, opts)
    local o = options(opts)
    local R = radius or o.minRadius
    local result = { created = {}, removed = {}, warnings = {} }
    local runs = runsOf(g, ids)
    if #runs == 0 then error("keine Punkte gewählt", 0) end
    for _, run in ipairs(runs) do repairRun(g, run, R, o, result) end
    dirty(g)
    return result
end

---------------------------------------------------------------------------------------------------------------------
-- operations: what the page sends, replayed on the base network
---------------------------------------------------------------------------------------------------------------------

--- "prev" in an operation: the last node the operations before it made (the page does not know new ids yet)
local function resolve(g, id)
    if id ~= "prev" then return id end
    if g.lastCreated == nil then error("kein Punkt davor", 0) end
    return g.lastCreated
end

local OPS = {
    road = function(g, op) return ADEdit.road(g, op) end,
    node = function(g, op)
        -- a node of its own at x, z; with `from`, linked from that one (kind: "one" default, "dual", "reverse")
        local from = op.from ~= nil and resolve(g, op.from) or nil
        if from ~= nil and not g.byId[from] then error("keinen Punkt " .. tostring(from), 0) end
        local id = ADEdit.addNode(g, op.x, op.z, op.flags or 0)
        if from ~= nil then ADEdit.link(g, from, id, op.kind or "one") end
        return { created = { id } }
    end,
    move = function(g, op) ADEdit.moveNode(g, op.id, op.x, op.z); return {} end,
    delete = function(g, op) ADEdit.deleteNodes(g, op.nodes or { op.id }); return {} end,
    deleteEdge = function(g, op) ADEdit.unlink(g, op.a, op.b); return {} end,
    link = function(g, op) ADEdit.link(g, resolve(g, op.a), resolve(g, op.b), op.kind or "one"); return {} end,
    edgeKind = function(g, op) ADEdit.setEdgeKind(g, op.a, op.b, op.kind); return {} end,
    marker = function(g, op) ADEdit.setMarker(g, op.id, op.name, op.group); return {} end,
    unmarker = function(g, op) ADEdit.removeMarker(g, op.id); return {} end,
    split = function(g, op) return { created = { ADEdit.splitEdge(g, op.a, op.b, op.x, op.z) } } end,
    repair = function(g, op) return ADEdit.repairCorner(g, op.nodes, op.radius) end,
    flags = function(g, op)
        for _, id in ipairs(op.nodes or { op.id }) do ADEdit.setFlags(g, id, op.flags) end
        return {}
    end,
}

--- one operation { op = "road" | "node" | "move" | "delete" | "deleteEdge" | "link" | "edgeKind" | "marker" | "unmarker" |
--- "split" | "repair" | "flags", ... }: its result ({ created, warnings, ... })
function ADEdit.apply(g, op)
    local f = OPS[op.op]
    if not f then error("unbekannte Änderung " .. tostring(op.op), 0) end
    local r = f(g, op) or {}
    r.created = r.created or {}
    r.warnings = r.warnings or {}
    return r
end

--- the operations one after the other; one that fails changes nothing and gives { error } (the others go on)
function ADEdit.replay(g, ops)
    local results = {}
    for i, op in ipairs(ops) do
        -- the big ones change much before they may fail: the graph as it was is kept to go back to
        local before, beforeNext
        if op.op == "road" or op.op == "repair" then before, beforeNext = ADEdit.copy(g), g.nextId end
        local ok, r = pcall(ADEdit.apply, g, op)
        if ok then
            results[i] = r
            if r.created and #r.created > 0 then g.lastCreated = r.created[#r.created] end
        else
            if before then
                g.nodes, g.byId, g.markers, g.nextId = before.nodes, before.byId, before.markers, beforeNext
                dirty(g)
            end
            results[i] = { error = tostring(r), created = {}, warnings = {} }
        end
    end
    return results
end

return ADEdit
