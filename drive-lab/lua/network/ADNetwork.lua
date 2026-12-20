--[[
drive-lab - ADNetwork
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The road network of the FS25 mod AutoDrive: its waypoint graph exactly as AutoDrive stores it in a savegame's
AutoDrive_config.xml (AutoDrive scripts/XML.lua readFromXML / saveToXML), and what AutoDrive's own rules say about it.

The file (XML.lua:72-257, 277-365):
  <AutoDrive>
    <version>, <MapName>, settings...
    <waypoints>
      <id>1,2,3</id>  <x>..</x> <y>..</y> <z>..</z>      comma lists, %.3f; y is the height
      <out>2;3,7;-1</out>  <incoming>-1;1;2</incoming>   per waypoint ';', inside ','; -1: none
      <flags>0,2,1</flags>                               bit 1 subprio, 2 traffic system (from the map's AI
                                                         splines), 4 traffic system connection, 8 field point
    </waypoints>
    <mapmarker><mm1><id>8622.000000</id><name>..</name><group>All</group></mm1>...</mapmarker>
  </AutoDrive>

Connections (GraphManager.lua toggleConnectionBetween / setConnectionBetween / isDualRoad / isReverseRoad):
  "one"      A.out has B, B.incoming has A (and not both ways)
  "dual"     A.incoming has B and B.incoming has A (isDualRoad): two-way
  "reverse"  A.out has B but B.incoming lacks A (isReverseRoad): driven backwards from A to B
Subprio is a node flag; a connection counts as subprio when its target node has it (PathCalculation.lua:107).

Coordinates: the game's world x (east), z (south), y up; yaw = atan2(dx, dz) as MathUtil.getYRotationFromDirection,
the lab's convention.

  local AD = require("network.ADNetwork")
  local g = AD.load(pathOrXml)   -- g.nodes, g.byId, g.markers, g.mapName, g.version, g.junctions, g.stopLines
  AD.save(g)                     -- the AutoDrive XML (network parts only)
  (junctionAreas, rings, crossings and junctions take long on a whole map: in a job of team.Thinking they hand on)
  AD.edges(g), AD.edgeKind(g, a, b), AD.junctions(g), AD.stopLines(g, opts), AD.route(g, from, to, opts),
  AD.turns(g, node, the id one comes from) -> the ids AutoDrive goes on to from there
]]

local Thinking = require("team.Thinking")

local ADNetwork = {}

local sqrt, floor, abs, atan2, max, min = math.sqrt, math.floor, math.abs, math.atan2, math.max, math.min
local huge = math.huge

ADNetwork.FLAG_SUBPRIO = 1
ADNetwork.FLAG_TRAFFIC_SYSTEM = 2
ADNetwork.FLAG_TRAFFIC_SYSTEM_CONNECTION = 4
ADNetwork.FLAG_FIELD_POINT = 8
ADNetwork.SUB_PRIO_FACTOR = 20          -- GraphManager.lua:4
ADNetwork.VERSION = "3.0.1.4"           -- AutoDrive.lua:2, written when a graph has none

---------------------------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------------------------

local function isSubPrio(node)
    return node.flags % 2 == 1
end

local function contains(list, v)
    for i = 1, #list do
        if list[i] == v then return true end
    end
    return false
end

--- s split at the plain separator sep, empty parts kept
local function split(s, sep)
    local out, n, pos = {}, 0, 1
    while true do
        local i = s:find(sep, pos, true)
        n = n + 1
        if i == nil then
            out[n] = s:sub(pos)
            return out
        end
        out[n] = s:sub(pos, i - 1)
        pos = i + 1
    end
end

--- a ','-list of ids: -1 and empty entries are none (XML.lua:221-243)
local function idList(s)
    local out = {}
    if s == nil then return out end
    for part in s:gmatch("[^,]+") do
        local v = tonumber(part)
        if v ~= nil and v ~= -1 then
            out[#out + 1] = v
        end
    end
    return out
end

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

local function unescape(s)
    return (s:gsub("&(#?x?)(%w+);", function(kind, body)
        if kind == "#" then return string.char(tonumber(body)) end
        if kind == "#x" then return string.char(tonumber(body, 16)) end
        return ENTITIES[body] or ("&" .. body .. ";")
    end))
end

local function escape(s)
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function textOf(xml, tag)
    local v = xml:match("<" .. tag .. ">(.-)</" .. tag .. ">")
    return v and unescape(v) or nil
end

local function readAll(path)
    local f, err = io.open(path, "rb")
    if not f then error("cannot open " .. tostring(path) .. ": " .. tostring(err), 0) end
    local s = f:read("*a")
    f:close()
    return s
end

---------------------------------------------------------------------------------------------------------------------
-- loading and saving
---------------------------------------------------------------------------------------------------------------------

--- the graph from an AutoDrive_config.xml (a path, or the XML itself): nodes in the file's order, byId, markers,
--- mapName, version; junctions and stop lines (default options) computed once. opts: { stopLines = <options> }
function ADNetwork.load(source, opts)
    local xml = source
    if not source:find("<", 1, true) then
        xml = readAll(source)
    end
    local g = ADNetwork.parse(xml)
    ADNetwork.prepare(g, opts and opts.stopLines)
    return g
end

--- the graph only, nothing computed
function ADNetwork.parse(xml)
    -- the waypoints: AutoDrive.waypoints, or (older files) AutoDrive.<map>.waypoints: the first block anywhere
    local wp = xml:match("<waypoints>(.-)</waypoints>")
    if wp == nil then
        error("no <waypoints> in the AutoDrive XML", 0)
    end
    local idS = wp:match("<id>(.-)</id>")
    if idS == nil then
        error("no <id> in <waypoints>", 0)
    end
    local idT = split(idS, ",")
    local xT = split(wp:match("<x>(.-)</x>") or "", ",")
    local yT = split(wp:match("<y>(.-)</y>") or "", ",")
    local zT = split(wp:match("<z>(.-)</z>") or "", ",")
    local outT = split(wp:match("<out>(.-)</out>") or "", ";")
    local inT = split(wp:match("<incoming>(.-)</incoming>") or "", ";")
    local flagS = wp:match("<flags>(.-)</flags>")
    local flagT = (flagS ~= nil and flagS ~= "") and split(flagS, ",") or nil

    local nodes, byId = {}, {}
    for i = 1, #idT do
        local id = tonumber(idT[i])
        if id ~= nil then
            local x, y, z = tonumber(xT[i]), tonumber(yT[i]), tonumber(zT[i])
            if x == nil or z == nil then
                error("waypoint " .. id .. " has no position", 0)
            end
            local node = { id = id, x = x, y = y or 0, z = z, out = idList(outT[i]), incoming = idList(inT[i]),
                           flags = flagT and tonumber(flagT[i]) or 0 }
            nodes[#nodes + 1] = node
            byId[id] = node
        end
    end
    -- connections to waypoints that do not exist are dropped (AutoDrive would fail on them)
    for _, n in ipairs(nodes) do
        for _, list in ipairs({ n.out, n.incoming }) do
            for k = #list, 1, -1 do
                if byId[list[k]] == nil then table.remove(list, k) end
            end
        end
    end

    -- the map markers: mm1, mm2, ... up to the first missing one (XML.lua:110-150)
    local markers = {}
    local mmBlock = xml:match("<mapmarker>(.-)</mapmarker>")
    if mmBlock then
        local byIndex = {}
        for index, body in mmBlock:gmatch("<mm(%d+)>(.-)</mm%1>") do
            byIndex[tonumber(index)] = body
        end
        local i = 1
        while byIndex[i] do
            local body = byIndex[i]
            local id = tonumber(textOf(body, "id") or "")
            if id == nil then break end
            markers[#markers + 1] = { id = id, name = textOf(body, "name") or "", group = textOf(body, "group") or "All" }
            i = i + 1
        end
    end

    return { nodes = nodes, byId = byId, markers = markers, mapName = textOf(xml, "MapName"),
             version = textOf(xml, "version") }
end

--- edges, junctions and stop lines, once
function ADNetwork.prepare(g, stopLineOpts)
    g.junctions = ADNetwork.junctions(g)
    g.stopLines = ADNetwork.stopLines(g, stopLineOpts)
    return g
end

--- the AutoDrive XML of the graph: the network parts only (version, MapName, waypoints, mapmarker), in the format
--- AutoDrive.saveToXML writes (XML.lua:277-365: GIANTS' XML writer, UTF-8 with BOM, CRLF, 4 spaces)
function ADNetwork.save(g)
    local idT, xT, yT, zT, oT, iT, fT = {}, {}, {}, {}, {}, {}, {}
    local fmt = string.format
    for i, n in ipairs(g.nodes) do
        idT[i] = fmt("%d", n.id)
        xT[i] = fmt("%.3f", n.x)
        yT[i] = fmt("%.3f", n.y or 0)
        zT[i] = fmt("%.3f", n.z)
        oT[i] = #n.out > 0 and table.concat(n.out, ",") or "-1"
        iT[i] = #n.incoming > 0 and table.concat(n.incoming, ",") or "-1"
        fT[i] = tostring(n.flags or 0)
    end
    local L = {
        "\239\187\191<?xml version=\"1.0\" encoding=\"utf-8\" standalone=\"no\"?>",
        "<AutoDrive>",
        "    <version>" .. escape(g.version or ADNetwork.VERSION) .. "</version>",
        "    <MapName>" .. escape(g.mapName or "") .. "</MapName>",
    }
    if #g.nodes > 0 then
        L[#L + 1] = "    <waypoints>"
        L[#L + 1] = "        <id>" .. table.concat(idT, ",") .. "</id>"
        L[#L + 1] = "        <x>" .. table.concat(xT, ",") .. "</x>"
        L[#L + 1] = "        <y>" .. table.concat(yT, ",") .. "</y>"
        L[#L + 1] = "        <z>" .. table.concat(zT, ",") .. "</z>"
        L[#L + 1] = "        <out>" .. table.concat(oT, ";") .. "</out>"
        L[#L + 1] = "        <incoming>" .. table.concat(iT, ";") .. "</incoming>"
        L[#L + 1] = "        <flags>" .. table.concat(fT, ",") .. "</flags>"
        L[#L + 1] = "    </waypoints>"
    end
    if #g.markers > 0 then
        L[#L + 1] = "    <mapmarker>"
        for i, m in ipairs(g.markers) do
            L[#L + 1] = "        <mm" .. i .. ">"
            L[#L + 1] = "            <id>" .. fmt("%.6f", m.id) .. "</id>"
            L[#L + 1] = "            <name>" .. escape(m.name) .. "</name>"
            L[#L + 1] = "            <group>" .. escape(m.group or "All") .. "</group>"
            L[#L + 1] = "        </mm" .. i .. ">"
        end
        L[#L + 1] = "    </mapmarker>"
    end
    L[#L + 1] = "</AutoDrive>"
    L[#L + 1] = ""
    return table.concat(L, "\r\n")
end

function ADNetwork.saveFile(g, path)
    local f = assert(io.open(path, "wb"))
    f:write(ADNetwork.save(g))
    f:close()
end

function ADNetwork.markerByName(g, name)
    for _, m in ipairs(g.markers) do
        if m.name == name then return m end
    end
    return nil
end

---------------------------------------------------------------------------------------------------------------------
-- connections
---------------------------------------------------------------------------------------------------------------------

--- the kind of the connection a -> b by AutoDrive's rules, nil when a.out lacks b
function ADNetwork.edgeKind(g, a, b)
    local A, B = g.byId[a], g.byId[b]
    if A == nil or B == nil or not contains(A.out, b) then return nil end
    if contains(A.incoming, b) and contains(B.incoming, a) then return "dual" end     -- isDualRoad
    if not contains(B.incoming, a) then return "reverse" end                          -- isReverseRoad
    return "one"
end

--- every connection a -> b (each direction of a dual road on its own): { a, b, kind, subPrio }
function ADNetwork.edges(g)
    local out = {}
    for _, n in ipairs(g.nodes) do
        local seen = {}
        for _, b in ipairs(n.out) do
            if not seen[b] then
                seen[b] = true
                out[#out + 1] = { a = n.id, b = b, kind = ADNetwork.edgeKind(g, n.id, b),
                                  subPrio = isSubPrio(g.byId[b]) }
            end
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- junctions
---------------------------------------------------------------------------------------------------------------------

--- singles in, singles out and duals at a node, as Specialization.lua getWayPointsInRange counts them
local function countLinks(n)
    local singleIn, singleOut, dual = 0, 0, 0
    for _, i in ipairs(n.incoming) do
        if contains(n.out, i) then dual = dual + 1 else singleIn = singleIn + 1 end
    end
    for _, o in ipairs(n.out) do
        if not contains(n.incoming, o) then singleOut = singleOut + 1 end
    end
    return singleIn, singleOut, dual
end

--- AutoDrive's own "right of way centre" (Specialization.lua:1665-1700): at least two ways in and one out, except a
--- single road turning into a dual one, a dual one into a single one, and a straight dual road
local function isMerge(n)
    if not (#n.out >= 1 and #n.incoming >= 2) then return false end
    local singleIn, singleOut, dual = countLinks(n)
    if dual == 1 and singleIn == 1 and singleOut == 0 then return false end
    if dual == 1 and singleIn == 0 and singleOut == 1 then return false end
    if dual == 2 and singleIn == 0 and singleOut == 0 then return false end
    return true
end

--- the same rule the other way round: at least one way in and two out, with the same exceptions
local function isSplit(n)
    if not (#n.incoming >= 1 and #n.out >= 2) then return false end
    local singleIn, singleOut, dual = countLinks(n)
    if dual == 1 and singleIn == 1 and singleOut == 0 then return false end
    if dual == 1 and singleIn == 0 and singleOut == 1 then return false end
    if dual == 2 and singleIn == 0 and singleOut == 0 then return false end
    return true
end

local function unique(list)
    local out, seen = {}, {}
    for _, v in ipairs(list) do
        if not seen[v] then seen[v] = true; out[#out + 1] = v end
    end
    return out
end

--- the merges and splits, by node id (a node can be both: then the merge first):
--- { node, kind = "merge" | "split", x, z, incoming = { ids }, outgoing = { ids } }
function ADNetwork.junctions(g)
    local out = {}
    local sorted = {}
    local inOrder = true
    for i, n in ipairs(g.nodes) do
        sorted[i] = n
        if i > 1 and g.nodes[i - 1].id > n.id then inOrder = false end
        if i % 500 == 0 then Thinking.spend(20) end
    end
    if not inOrder then table.sort(sorted, function(a, b) return a.id < b.id end) end
    for i, n in ipairs(sorted) do
        if i % 100 == 0 then Thinking.spend(20) end
        local merge, splitHere = isMerge(n), isSplit(n)
        if merge or splitHere then
            local inc, outg = unique(n.incoming), unique(n.out)
            if merge then
                out[#out + 1] = { node = n.id, kind = "merge", x = n.x, z = n.z, incoming = inc, outgoing = outg }
            end
            if splitHere then
                out[#out + 1] = { node = n.id, kind = "split", x = n.x, z = n.z, incoming = inc, outgoing = outg }
            end
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- stop lines
---------------------------------------------------------------------------------------------------------------------

ADNetwork.STOP_DEFAULTS = {
    width = 3.0,            -- m: the waiting vehicle's width
    otherWidth = nil,       -- m: the width of who drives on the other branches (default: width)
    margin = 0.5,           -- m: between the waiting vehicle and the others' half width
    front = 4.3,            -- m: from the vehicle's reference point (tractor's rear axle) to its front
    length = 18.0,          -- m: from its front to its rear end (tractor and trailer)
    tractorLength = 6.0,    -- m: from its front back to where the trailer starts
    swing = 0.5,            -- m: how far the trailer swings out (added to its half width)
    reach = 50.0,           -- m: how far the other branches are followed from the merge
    maxDist = 60.0,         -- m: how far back a stop line is searched
    step = 0.1,             -- m: sampling along the branch
    sideMargin = 0.5,       -- m each side of a vehicle's corridor (rule A, traffic.Traffic)
    hitch = 0.85,           -- m: the hitch behind the tractor's reference point (the user's Fendt 1050)
    pivot = 7.56,           -- m: from the hitch to the trailer's pivot (Cargos 760, the longest of the user's rigs)
    turnAllowance = 1.0,    -- m a turning vehicle may come nearer than its lane (its front swings out, it settles)
    settle = 6,             -- m after its turn it has settled on its lane
}

local CELL = 16
local KEY = 2097152         -- 2^21: segment key a * KEY + b (a < b)

local function cellKey(cx, cz)
    return cx * 65536 + cz
end

--- every connection once as a segment, in a grid of CELL m
local function segmentGrid(g)
    if g._grid then return g._grid end
    local grid = { cells = {}, ax = {}, az = {}, bx = {}, bz = {}, key = {} }
    local seen = {}
    local n = 0
    for i, a in ipairs(g.nodes) do
        if i % 50 == 0 then Thinking.spend(20) end
        for _, bid in ipairs(a.out) do
            local b = g.byId[bid]
            local lo, hi = min(a.id, bid), max(a.id, bid)
            local k = lo * KEY + hi
            if not seen[k] and a ~= b then
                seen[k] = true
                n = n + 1
                grid.ax[n], grid.az[n], grid.bx[n], grid.bz[n], grid.key[n] = a.x, a.z, b.x, b.z, k
                for cx = floor(min(a.x, b.x) / CELL), floor(max(a.x, b.x) / CELL) do
                    for cz = floor(min(a.z, b.z) / CELL), floor(max(a.z, b.z) / CELL) do
                        local ck = cellKey(cx, cz)
                        local cell = grid.cells[ck]
                        if cell == nil then cell = {}; grid.cells[ck] = cell end
                        cell[#cell + 1] = n
                    end
                end
            end
        end
    end
    g._grid = grid
    return grid
end

local function segKey(a, b)
    return min(a, b) * KEY + max(a, b)
end

--- the distance from (px, pz) to the nearest segment of `set` (keys) within r, or r
local function clearance(grid, set, px, pz, r)
    local best = r
    local ax, az, bx, bz, key, cells = grid.ax, grid.az, grid.bx, grid.bz, grid.key, grid.cells
    for cx = floor((px - r) / CELL), floor((px + r) / CELL) do
        for cz = floor((pz - r) / CELL), floor((pz + r) / CELL) do
            local cell = cells[cellKey(cx, cz)]
            if cell then
                for i = 1, #cell do
                    local s = cell[i]
                    if set[key[s]] then
                        local x1, z1 = ax[s], az[s]
                        local dx, dz = bx[s] - x1, bz[s] - z1
                        local l2 = dx * dx + dz * dz
                        local t = l2 > 0 and ((px - x1) * dx + (pz - z1) * dz) / l2 or 0
                        if t < 0 then t = 0 elseif t > 1 then t = 1 end
                        local ex, ez = x1 + dx * t - px, z1 + dz * t - pz
                        local d = sqrt(ex * ex + ez * ez)
                        if d < best then best = d end
                    end
                end
            end
        end
    end
    return best
end

--- the branch from merge node m back through `first`: the nodes while each has exactly one other way in
local function branchChain(g, m, first, maxLen)
    local chain, inChain = { m, first }, { [m.id] = true, [first.id] = true }
    local len = sqrt((first.x - m.x) ^ 2 + (first.z - m.z) ^ 2)
    local prev, cur = m, first
    while len < maxLen do
        local nextId
        local count = 0
        for _, i in ipairs(cur.incoming) do
            if i ~= prev.id and i ~= cur.id and not inChain[i] then
                if nextId ~= i then count = count + 1 end
                nextId = i
            end
        end
        if count ~= 1 then break end
        local nxt = g.byId[nextId]
        len = len + sqrt((nxt.x - cur.x) ^ 2 + (nxt.z - cur.z) ^ 2)
        chain[#chain + 1] = nxt
        inChain[nextId] = true
        prev, cur = cur, nxt
    end
    return chain, inChain
end

--- the other branches' segments near merge m: forward along out and back along incoming from m, `reach` m, never
--- into the waiting branch
local function corridor(g, m, inChain, reach)
    local set = {}
    for _, dir in ipairs({ "out", "incoming" }) do
        local best = { [m.id] = reach }
        local queue, head = { m }, 1
        while queue[head] do
            local n = queue[head]
            head = head + 1
            local left = best[n.id]
            for _, nid in ipairs(n[dir]) do
                if not inChain[nid] or (nid == m.id) then
                    local o = g.byId[nid]
                    if o ~= n then
                        set[segKey(n.id, nid)] = true
                        local rest = left - sqrt((o.x - n.x) ^ 2 + (o.z - n.z) ^ 2)
                        if rest > 0 and (best[nid] == nil or rest > best[nid]) and nid ~= m.id then
                            best[nid] = rest
                            queue[#queue + 1] = o
                        end
                    end
                end
            end
        end
    end
    return set
end

--- the point s m along the chain's polyline, and the index of the piece it is on
local function pointAt(chain, cum, s)
    local i = 2
    while i < #chain and cum[i] < s do i = i + 1 end
    local a, b = chain[i - 1], chain[i]
    local l = cum[i] - cum[i - 1]
    local f = l > 0 and (s - cum[i - 1]) / l or 0
    if f > 1 then f = 1 elseif f < 0 then f = 0 end
    return a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f
end

--- the stop line of one branch into merge node m
local function stopLineOf(g, grid, m, first, o)
    local chain, inChain = branchChain(g, m, first, o.maxDist + o.length)
    local set = corridor(g, m, inChain, o.reach)
    local cum = { 0 }
    for i = 2, #chain do
        cum[i] = cum[i - 1] + sqrt((chain[i].x - chain[i - 1].x) ^ 2 + (chain[i].z - chain[i - 1].z) ^ 2)
    end
    local total = cum[#chain]
    local half = o.width / 2
    local need = half + (o.otherWidth or o.width) / 2 + o.margin       -- the front and the tractor
    local needTrailer = need + o.swing                                 -- the trailer swinging out
    local step = o.step
    local nSamples = floor(total / step)

    local c = {}
    local function cl(k)
        local v = c[k]
        if v == nil then
            local x, z = pointAt(chain, cum, k * step)
            v = clearance(grid, set, x, z, needTrailer)
            c[k] = v
        end
        return v
    end

    local found, full
    local maxK = floor(o.maxDist / step)
    local k = 0
    while k <= min(maxK, nSamples) do
        if cl(k) < need then
            k = k + 1
        else
            -- the body behind the front at k: the tractor needs `need`, the trailer `needTrailer`
            local okAll, nextK = true, nil
            local last = min(nSamples, k + floor(o.length / step))
            for j = k + 1, last do
                local off = (j - k) * step
                local v = cl(j)
                if v < need then
                    okAll, nextK = false, j + 1
                    break
                elseif off > o.tractorLength and v < needTrailer then
                    okAll, nextK = false, max(k + 1, j - floor(o.tractorLength / step))
                    break
                end
            end
            if okAll then
                found, full = k, (k + floor(o.length / step) <= nSamples)
                break
            end
            k = nextK
        end
    end

    local dist, clear
    if found then
        dist, clear = found * step, true
        -- the front's exact place between the sample before (too close) and this one
        if found > 0 and cl(found - 1) < need then
            local lo, hi = (found - 1) * step, found * step
            for _ = 1, 12 do
                local mid = (lo + hi) / 2
                local x, z = pointAt(chain, cum, mid)
                if clearance(grid, set, x, z, needTrailer) < need then lo = mid else hi = mid end
            end
            dist = hi
        end
    else
        dist, clear, full = total, false, false
    end
    local x, z = pointAt(chain, cum, dist)
    return { node = m.id, branch = first.id, dist = dist, refDist = dist + o.front, x = x, z = z, clear = clear,
             full = full or false }
end

--- the stop lines before every merge, one per branch into it: where a waiting vehicle's front stays clear of the
--- other branches (their half width + margin), its body behind it too (the trailer swinging out by `swing`).
--- { node (the merge), branch (the first node of the branch), dist (m before the merge along the branch), refDist
--- (where the reference point stops), x, z, clear (found on the branch), full (the whole body checked) }
function ADNetwork.stopLines(g, opts)
    local o = {}
    for k, v in pairs(ADNetwork.STOP_DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    local grid = segmentGrid(g)
    local out = {}
    for _, j in ipairs(g.junctions or ADNetwork.junctions(g)) do
        if j.kind == "merge" then
            local m = g.byId[j.node]
            for _, bid in ipairs(j.incoming) do
                if bid ~= m.id then
                    out[#out + 1] = stopLineOf(g, grid, m, g.byId[bid], o)
                end
            end
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- routes (PathCalculation.lua, GraphManager.lua prepareWayPoints / getDriveTimeBetweenNodes)
---------------------------------------------------------------------------------------------------------------------

--- AutoDrive.angleBetween (UtilFuncs.lua:310), in degrees, absolute
local function angleBetween(x1, z1, x2, z2)
    local a = atan2(z2, x2) - atan2(z1, x1)
    if a > math.pi then a = a - 2 * math.pi elseif a < -math.pi then a = a + 2 * math.pi end
    return abs(math.deg(a))
end

--- the ways on from node n when coming from prev (prepareWayPoints: turns up to 80 deg, sharper only onto or off a
--- reverse connection; no mapping for prev: every way out, PathCalculation.lua:64-70). Worked out anew each time
function ADNetwork.turns(g, n, prevId)
    if prevId == nil or #n.incoming == 0 or not contains(n.incoming, prevId) then
        return n.out
    end
    local t = {}
    local p = g.byId[prevId]
    for _, oid in ipairs(n.out) do
        local o = g.byId[oid]
        local angle = o and p and angleBetween(o.x - n.x, o.z - n.z, n.x - p.x, n.z - p.z)
        if not angle then
            -- (the player is taking points out of the running AutoDrive's network)
        elseif angle <= 80 then
            t[#t + 1] = oid
        else
            local reverseStart = not contains(o.incoming, n.id)
            local reverseEnd = contains(o.incoming, n.id) and not contains(n.incoming, p.id)
            if reverseStart or reverseEnd then t[#t + 1] = oid end
        end
    end
    return t
end

--- the same, kept with the node
local function transit(g, n, prevId)
    if prevId == nil or #n.incoming == 0 or not contains(n.incoming, prevId) then
        return n.out
    end
    n._transit = n._transit or {}
    local t = n._transit[prevId]
    if t then return t end
    t = ADNetwork.turns(g, n, prevId)
    n._transit[prevId] = t
    return t
end

--- the drive time from a to b coming from prev (getDriveTimeBetweenNodes: the speed falls with the angle, at most
--- 30 km/h as PathCalculation calls it)
local function driveTime(a, b, prev, maxSpeed)
    local angle = 0
    if prev ~= nil then
        angle = angleBetween(b.x - a.x, b.z - a.z, a.x - prev.x, a.z - prev.z)
    end
    local speed
    if angle < 3 then speed = 50
    elseif angle < 5 then speed = 38
    elseif angle < 8 then speed = 27
    elseif angle < 12 then speed = 20
    elseif angle < 15 then speed = 13
    elseif angle < 20 then speed = 10
    elseif angle < 30 then speed = 7
    else speed = 4 end
    speed = min(speed, maxSpeed)
    local d = sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    return d / (speed / 3.6), d
end

-- a binary heap of { cost, key }
local function heapPush(h, cost, key)
    local n = #h + 1
    h[n] = { cost, key }
    while n > 1 do
        local p = floor(n / 2)
        if h[p][1] <= h[n][1] then break end
        h[p], h[n] = h[n], h[p]
        n = p
    end
end

local function heapPop(h)
    local top = h[1]
    local last = h[#h]
    h[#h] = nil
    if #h > 0 then
        h[1] = last
        local n = 1
        while true do
            local l, r, s = 2 * n, 2 * n + 1, n
            if h[l] and h[l][1] < h[s][1] then s = l end
            if h[r] and h[r][1] < h[s][1] then s = r end
            if s == n then break end
            h[s], h[n] = h[n], h[s]
            n = s
        end
    end
    return top
end

--- the cheapest route from node `from` to node `to` as AutoDrive weighs it: drive time by the turn angle, subprio
--- targets x subPrioFactor (20), mapMarkerDetour (m, default 0) added at every marker passed, turns only as
--- prepareWayPoints allows them. opts: { subPrioFactor, mapMarkerDetour, maxSpeed (km/h, 30) }.
--- { nodes = { ids }, points = { {x, z} }, length (m), cost (s) } or nil
function ADNetwork.route(g, from, to, opts)
    opts = opts or {}
    local factor = opts.subPrioFactor or ADNetwork.SUB_PRIO_FACTOR
    local detour = opts.mapMarkerDetour or 0
    local maxSpeed = opts.maxSpeed or 30
    local byId = g.byId
    if byId[from] == nil or byId[to] == nil then return nil end
    local added = {}
    if detour > 0 then
        for _, m in ipairs(g.markers) do added[m.id] = detour end
    end
    -- states: (prev, node) as a number prev * KEY + node (prev 0: the start)
    local best, parent, h = {}, {}, {}
    local startKey = from
    best[startKey] = 0
    heapPush(h, 0, startKey)
    local goal
    while #h > 0 do
        local top = heapPop(h)
        local cost, key = top[1], top[2]
        if cost <= best[key] then
            local nodeId = key % KEY
            local prevId = (key - nodeId) / KEY
            if nodeId == to then
                goal = key
                break
            end
            local n = byId[nodeId]
            local prev = prevId > 0 and byId[prevId] or nil
            for _, oid in ipairs(transit(g, n, prev and prevId or nil)) do
                local o = byId[oid]
                if o ~= n then
                    local t = driveTime(n, o, prev, maxSpeed)
                    local f = isSubPrio(o) and factor or 1
                    local c = cost + (t + (added[oid] or 0)) * f
                    local k = nodeId * KEY + oid
                    if best[k] == nil or c < best[k] then
                        best[k] = c
                        parent[k] = key
                        heapPush(h, c, k)
                    end
                end
            end
        end
    end
    if goal == nil then return nil end
    local rev = {}
    local k = goal
    while k ~= nil do
        rev[#rev + 1] = k % KEY
        k = parent[k]
    end
    local nodes, points, length = {}, {}, 0
    for i = #rev, 1, -1 do
        local n = byId[rev[i]]
        nodes[#nodes + 1] = n.id
        points[#points + 1] = { x = n.x, z = n.z }
        if #points > 1 then
            local p = points[#points - 1]
            length = length + sqrt((n.x - p.x) ^ 2 + (n.z - p.z) ^ 2)
        end
    end
    return { nodes = nodes, points = points, length = length, cost = best[goal] }
end

---------------------------------------------------------------------------------------------------------------------
-- junction areas and right of way (lesson 3, features/right_of_way.feature; decided by the user 2026-12-08 and
-- 2026-12-10). AutoDrive has no rules for this; they belong to the network and are worked out once:
--
--   rings         one-way loops of a roundabout (the shortest cycle through a merge that turns the same way all
--                 round, no turn above 45 deg at a node, a mean radius of at most 60 m)
--   crossings     lanes that cross without a shared node
--   areas         mode "area": merges, splits (not the ring's) and crossings, clustered when connected along lanes
--                 within 30 m (never along the ring: each ring entry is an area of its own); mode "merge": every
--                 merge an area of its own (today's stop lines: before every merge, on its branch)
--   approaches    per area, every lane that enters it: its rank (ring 3, traffic system 2, else 1), its heading
--                 (where it comes from), its stop line (none when it outranks every other approach of the area)
--   paths         per area, every way through it from an approach to an exit, and whether it turns left, right or
--                 goes straight on
--   pathPriority  1. rank; 2. right before left; 3. opposite approaches: a left-turner yields to the oncoming one,
--                 two left-turners: the first to arrive (0); 4. else the first to arrive (0)
--   conflictBox   where two paths come closer than D (oncoming lanes ignored), on each path; shared when both go on
--                 into the same lane
---------------------------------------------------------------------------------------------------------------------

ADNetwork.KEY = KEY
ADNetwork.AREA_DEFAULTS = {
    cluster = 30,           -- m along lanes: elements nearer than this are one area
    back = 30,              -- m of the approach before an area's entry that belongs to its paths (conflict boxes)
    ringRadius = 60,        -- m: a ring's mean radius at most
    ringTurn = 45,          -- deg: a ring's turn at one node at most
    reachAhead = 5,         -- m: a waiting vehicle's front this much before the first point others' corridors reach
}

local function unit(dx, dz)
    local l = sqrt(dx * dx + dz * dz)
    if l < 1e-12 then return 0, 0, 0 end
    return dx / l, dz / l, l
end

local function nodeDist(a, b)
    return sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
end

local function edgeKey(a, b)
    return a * KEY + b
end

--- the one-way loops of roundabouts: { nodes = { ids in driving order }, length, radius, turn = 1 left | -1 right,
--- edges = { [a * KEY + b] = true } }
function ADNetwork.rings(g, opts)
    if g._rings then return g._rings end
    local o = ADNetwork.AREA_DEFAULTS
    if opts then
        o = setmetatable(opts, { __index = ADNetwork.AREA_DEFAULTS })
    end
    local maxLen = 2 * math.pi * o.ringRadius + 1
    local rings, inRing = {}, {}
    for _, j in ipairs(g.junctions or ADNetwork.junctions(g)) do
        local m = g.byId[j.node]
        Thinking.spend(j.kind == "merge" and 40 or 0.2)
        if j.kind == "merge" and not inRing[m.id] then
            -- the shortest way from m back to m (Dijkstra, at most maxLen)
            local dist, parent, done = { [m.id] = 0 }, {}, {}
            local h = {}
            heapPush(h, 0, m.id)
            local bestLen, bestLast
            while #h > 0 do
                local top = heapPop(h)
                local d, id = top[1], top[2]
                if not done[id] and d <= maxLen then
                    done[id] = true
                    local n = g.byId[id]
                    for _, oid in ipairs(n.out) do
                        local nd = d + nodeDist(n, g.byId[oid])
                        if oid == m.id then
                            if bestLen == nil or nd < bestLen then bestLen, bestLast = nd, id end
                        elseif oid ~= id and (dist[oid] == nil or nd < dist[oid]) then
                            dist[oid], parent[oid] = nd, id
                            heapPush(h, nd, oid)
                        end
                    end
                end
            end
            if bestLast then
                local rev = {}
                local id = bestLast
                while id ~= nil and id ~= m.id do
                    rev[#rev + 1] = id
                    id = parent[id]
                end
                local cyc = { m.id }
                for i = #rev, 1, -1 do cyc[#cyc + 1] = rev[i] end
                -- the same way round all the time, no sharp turn
                local ok, sign, total = #cyc >= 3, 0, 0
                local limit = math.rad(o.ringTurn)
                for i = 1, #cyc do
                    if not ok then break end
                    local p, n, q = g.byId[cyc[(i - 2) % #cyc + 1]], g.byId[cyc[i]], g.byId[cyc[i % #cyc + 1]]
                    local ax, az = unit(n.x - p.x, n.z - p.z)
                    local bx, bz = unit(q.x - n.x, q.z - n.z)
                    local turn = atan2(ax * bz - az * bx, ax * bx + az * bz)
                    if abs(turn) > limit then ok = false end
                    if abs(turn) > 1e-3 then
                        local s = turn > 0 and 1 or -1
                        if sign == 0 then sign = s elseif s ~= sign then ok = false end
                    end
                    total = total + turn
                end
                local radius = bestLen / (2 * math.pi)
                if ok and abs(abs(total) - 2 * math.pi) < 0.2 and radius <= o.ringRadius then
                    local edges = {}
                    for i = 1, #cyc do
                        inRing[cyc[i]] = true
                        edges[edgeKey(cyc[i], cyc[i % #cyc + 1])] = true
                    end
                    -- (x east, z south: a turn with a positive cross product is a right turn on the map)
                    rings[#rings + 1] = { nodes = cyc, length = bestLen, radius = radius, turn = -sign,
                                          edges = edges }
                end
            end
        end
    end
    g._rings = rings
    return rings
end

--- do the segments p1-p2 and p3-p4 cross (inside both, not at an end): the point, or nil
local function segmentsCross(x1, z1, x2, z2, x3, z3, x4, z4)
    local dx1, dz1, dx2, dz2 = x2 - x1, z2 - z1, x4 - x3, z4 - z3
    local den = dx1 * dz2 - dz1 * dx2
    if abs(den) < 1e-12 then return nil end
    local t = ((x3 - x1) * dz2 - (z3 - z1) * dx2) / den
    local u = ((x3 - x1) * dz1 - (z3 - z1) * dx1) / den
    if t <= 0 or t >= 1 or u <= 0 or u >= 1 then return nil end
    return x1 + dx1 * t, z1 + dz1 * t
end

--- lanes that cross without a shared node: { a = { id1, id2 }, b = { id3, id4 }, x, z }
function ADNetwork.crossings(g)
    if g._crossings then return g._crossings end
    local grid = segmentGrid(g)
    local out, seen = {}, {}
    local ax, az, bx, bz, key = grid.ax, grid.az, grid.bx, grid.bz, grid.key
    local nSeg = #key
    local open = 0
    for _, cell in pairs(grid.cells) do
        open = open + 1 + #cell * #cell / 20
        if open > 20 then Thinking.spend(open) open = 0 end
        for i = 1, #cell do
            local s = cell[i]
            local sa, sb = floor(key[s] / KEY), key[s] % KEY
            for j = i + 1, #cell do
                local t = cell[j]
                local lo, hi = min(s, t), max(s, t)
                local pk = lo * (nSeg + 1) + hi
                if not seen[pk] then
                    seen[pk] = true
                    local ta, tb = floor(key[t] / KEY), key[t] % KEY
                    if sa ~= ta and sa ~= tb and sb ~= ta and sb ~= tb then
                        local x, z = segmentsCross(ax[s], az[s], bx[s], bz[s], ax[t], az[t], bx[t], bz[t])
                        if x then
                            out[#out + 1] = { a = { sa, sb }, b = { ta, tb }, x = x, z = z }
                        end
                    end
                end
            end
        end
    end
    table.sort(out, function(p, q)
        if p.a[1] ~= q.a[1] then return p.a[1] < q.a[1] end
        if p.a[2] ~= q.a[2] then return p.a[2] < q.a[2] end
        if p.b[1] ~= q.b[1] then return p.b[1] < q.b[1] end
        return p.b[2] < q.b[2]
    end)
    g._crossings = out
    return out
end

--- the traffic system flag (AutoDrive: from the map's AI splines)
local function isTrafficSystem(n)
    return floor((n.flags or 0) / 2) % 2 == 1
end

--- the convex hull of points { {x, z} } (monotone chain), counter-clockwise in x/z
local function hull(points)
    local p = {}
    for i, v in ipairs(points) do p[i] = v end
    table.sort(p, function(a, b) return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]) end)
    if #p < 3 then return p end
    local function cross(o, a, b) return (a[1] - o[1]) * (b[2] - o[2]) - (a[2] - o[2]) * (b[1] - o[1]) end
    local lower, upper = {}, {}
    for _, v in ipairs(p) do
        while #lower >= 2 and cross(lower[#lower - 1], lower[#lower], v) <= 0 do lower[#lower] = nil end
        lower[#lower + 1] = v
    end
    for i = #p, 1, -1 do
        local v = p[i]
        while #upper >= 2 and cross(upper[#upper - 1], upper[#upper], v) <= 0 do upper[#upper] = nil end
        upper[#upper + 1] = v
    end
    lower[#lower] = nil
    upper[#upper] = nil
    for _, v in ipairs(upper) do lower[#lower + 1] = v end
    return lower
end

--- a polyline { {x, z, d} } through nodes (ids), d from the node `zeroAt` (index) on, resampled every `step` m
local function polyline(g, ids, zeroAt, step)
    local cum = { 0 }
    for i = 2, #ids do
        cum[i] = cum[i - 1] + nodeDist(g.byId[ids[i - 1]], g.byId[ids[i]])
    end
    local base = cum[zeroAt]
    local out = {}
    local first = g.byId[ids[1]]
    out[1] = { first.x, first.z, -base }
    for i = 2, #ids do
        local a, b = g.byId[ids[i - 1]], g.byId[ids[i]]
        local l = cum[i] - cum[i - 1]
        local n = math.max(1, math.ceil(l / step - 1e-9))
        for k = 1, n do
            local f = k / n
            out[#out + 1] = { a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f, cum[i - 1] + l * f - base }
        end
    end
    return out
end

--- the approach's chain back from its entry: { entry, u, ... } (ids) while each node has exactly one way in, at most
--- maxLen m
local function chainBack(g, entry, first, maxLen)
    local chain = branchChain(g, g.byId[entry], g.byId[first], maxLen)
    local ids = {}
    for i, n in ipairs(chain) do ids[i] = n.id end
    return ids
end

--- the unit heading of the chain (ids, entry first) between d0 and d1 m back from its entry (as far as it goes)
local function chainHeading(g, ids, d0, d1)
    local pts = polyline(g, ids, 1, 1)
    local total = pts[#pts][3]
    local function at(d)
        d = min(d, total)
        for i = 2, #pts do
            if pts[i][3] >= d then
                local a, b = pts[i - 1], pts[i]
                local f = (b[3] > a[3]) and (d - a[3]) / (b[3] - a[3]) or 0
                return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f
            end
        end
        return pts[#pts][1], pts[#pts][2]
    end
    local x1, z1 = at(d1)
    local x0, z0 = at(min(d0, max(0, total - 1)))
    -- (the chain runs backwards: from d1 to d0 is the direction of travel)
    local hx, hz = unit(x0 - x1, z0 - z1)
    return hx, hz
end

--- where a rig's trailer goes when its tractor's reference point follows the polyline (each point { x, z, d }): the
--- trailer's pivot for each point (it follows the hitch, `hitch` m behind the reference point, at `pivot` m; it starts
--- straight behind the first point). Its trailer cuts the inside of a curve: that is where the trace runs.
local function trailerTrace(poly, hitch, pivot)
    local out = {}
    local x0, z0 = poly[1][1], poly[1][2]
    local hx, hz = 0, 1
    if poly[2] then hx, hz = unit(poly[2][1] - x0, poly[2][2] - z0) end
    local px, pz = x0 - hx * (hitch + pivot), z0 - hz * (hitch + pivot)
    out[1] = { px, pz }
    for i = 2, #poly do
        local ux, uz = unit(poly[i][1] - poly[i - 1][1], poly[i][2] - poly[i - 1][2])
        if ux ~= 0 or uz ~= 0 then hx, hz = ux, uz end
        local cx, cz = poly[i][1] - hx * hitch, poly[i][2] - hz * hitch
        local dx, dz = unit(cx - px, cz - pz)
        px, pz = cx - dx * pivot, cz - dz * pivot
        out[i] = { px, pz }
    end
    local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
    for _, p in ipairs(out) do
        minX, maxX, minZ, maxZ = min(minX, p[1]), max(maxX, p[1]), min(minZ, p[2]), max(maxZ, p[2])
    end
    out.minX, out.maxX, out.minZ, out.maxZ = minX, maxX, minZ, maxZ
    return out
end

--- an item in every square of `size` m that the bounds x0..x1, z0..z1 touch
local function inSquares(cells, size, x0, x1, z0, z1, item)
    for cx = floor(x0 / size), floor(x1 / size) do
        local col = cells[cx]
        if not col then col = {}; cells[cx] = col end
        for cz = floor(z0 / size), floor(z1 / size) do
            local list = col[cz]
            if not list then list = {}; col[cz] = list end
            list[#list + 1] = item
        end
    end
end

--- what a waiting one has to keep clear of on an area's paths, in squares, so that a place looks only at what is near it
--- (on a whole map's junctions most of the time went into looking at all of it for each place on each lane in):
---   traces: the trailers' traces of the turning paths, piece by piece { a, b, approach } (squares of 4 m: about the room a
---           waiting one needs beside them)
---   reach:  the places another one's outline can reach, { x, z, extra (m more: a turning one swings out), approach },
---           in squares as wide as that reaches at most
local function othersNear(area, o)
    local traces, places = { cells = {}, size = 4, stamp = 0 }, { cells = {} }
    places.reach = o.width / 2 + o.sideMargin + (o.otherWidth or o.width) / 2
    places.size = places.reach + o.turnAllowance
    for _, p in ipairs(area.paths) do
        local turning, t = p.turn ~= "straight", p.trace
        if turning then
            for i = 2, #t do
                local a, b = t[i - 1], t[i]
                inSquares(traces.cells, traces.size, min(a[1], b[1]), max(a[1], b[1]), min(a[2], b[2]), max(a[2], b[2]),
                        { a, b, approach = p.approach, seen = 0 })
            end
            Thinking.spend(#t / 20)
        end
        -- (their lanes from 10 m before the area on)
        for i, q in ipairs(p.poly) do
            if q[3] >= -10 then
                inSquares(places.cells, places.size, q[1], q[1], q[2], q[2],
                        { q[1], q[2], (turning and q[3] <= p.length + o.settle) and o.turnAllowance or 0, p.approach })
                if turning then inSquares(places.cells, places.size, t[i][1], t[i][1], t[i][2], t[i][2], { t[i][1], t[i][2], 0, p.approach }) end
            end
        end
        Thinking.spend(#p.poly / 4)
    end
    return { traces = traces, places = places }
end

--- the distance from (px, pz) to the nearest piece of the traces (othersNear) within r, or r; not those of approach `but`.
--- Once it is less than `enough`, that is all that is asked: it may be less still. And how many pieces it looked at
local function traceClearance(traces, but, px, pz, r, enough)
    local best, size, cells, looked = r, traces.size, traces.cells, 0
    traces.stamp = traces.stamp + 1
    local stamp = traces.stamp
    -- (a piece in none of these squares lies further than r off to one side: it cannot be nearer)
    local edge = r + 0.01
    for cx = floor((px - edge) / size), floor((px + edge) / size) do
        local col = cells[cx]
        if col then
            for cz = floor((pz - edge) / size), floor((pz + edge) / size) do
                local list = col[cz]
                if list then
                    for n = 1, #list do
                        local piece = list[n]
                        if piece.seen ~= stamp and piece.approach ~= but then
                            piece.seen, looked = stamp, looked + 1
                            local a, b = piece[1], piece[2]
                            local ax, az, bx, bz = a[1] - px, a[2] - pz, b[1] - px, b[2] - pz
                            -- (a piece all of which is further off to one side cannot be nearer)
                            if not (ax > best and bx > best or ax < -best and bx < -best or az > best and bz > best or az < -best and bz < -best) then
                                local dx, dz = bx - ax, bz - az
                                local l2 = dx * dx + dz * dz
                                local u = l2 > 0 and (-ax * dx - az * dz) / l2 or 0
                                if u < 0 then u = 0 elseif u > 1 then u = 1 end
                                local ex, ez = ax + dx * u, az + dz * u
                                local d = sqrt(ex * ex + ez * ez)
                                if d < best then
                                    best = d
                                    if best < enough then return best, looked end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return best, looked
end

--- can the outline of one on another approach's path (othersNear) reach (x, z); not those of approach `but`. And how many
--- places it looked at
local function isReached(places, but, x, z)
    local size, cells, reach, looked = places.size, places.cells, places.reach, 0
    -- (a place in none of these squares lies further off than the most it reaches)
    local edge = size + 0.01
    for cx = floor((x - edge) / size), floor((x + edge) / size) do
        local col = cells[cx]
        if col then
            for cz = floor((z - edge) / size), floor((z + edge) / size) do
                local list = col[cz]
                if list then
                    for n = 1, #list do
                        local q = list[n]
                        if q[4] ~= but then
                            looked = looked + 1
                            local r = reach + q[3]
                            local dx, dz = q[1] - x, q[2] - z
                            if dx * dx + dz * dz < r * r then return true, looked end
                        end
                    end
                end
            end
        end
    end
    return false, looked
end

--- the stop line of an approach into a multi-element area: back from its entry along its chain, where the waiting
--- vehicle (front, tractor, trailer swinging out) is clear of the other approaches' paths (not the oncoming ones),
--- and its front is reachAhead m before the first point where others' corridors reach its own ways
local function areaStopLine(g, grid, area, ai, o, oa, near)
    local ap = area.approaches[ai]
    local chainIds = chainBack(g, ap.entry, ap.edge[1], o.maxDist + o.length)
    local chain = {}
    for i, id in ipairs(chainIds) do chain[i] = g.byId[id] end
    -- the others' segments: every path of another approach, without the ones running against this approach
    local set, own = {}, {}
    for _, p in ipairs(area.paths) do
        Thinking.spend(#p.nodes / 4)
        if p.approach == ai then
            for i = 2, #p.nodes do own[segKey(p.nodes[i - 1], p.nodes[i])] = true end
        end
    end
    for _, p in ipairs(area.paths) do
        if p.approach ~= ai then
            Thinking.spend(#p.nodes / 2)
            for i = 2, #p.nodes do
                local a, b = g.byId[p.nodes[i - 1]], g.byId[p.nodes[i]]
                local ux, uz = unit(b.x - a.x, b.z - a.z)
                local k = segKey(a.id, b.id)
                if ux * ap.hx + uz * ap.hz > -0.7 and not own[k] then set[k] = true end
            end
        end
    end
    -- (the trailers of the others' turning paths cut the inside of their curves: othersNear)
    local cum = { 0 }
    for i = 2, #chain do cum[i] = cum[i - 1] + nodeDist(chain[i - 1], chain[i]) end
    local total = cum[#chain]
    local half = o.width / 2
    local need = half + (o.otherWidth or o.width) / 2 + o.margin
    local needTrailer = need + o.swing
    local step = o.step
    local nSamples = floor(total / step)
    local cache = {}
    local function cl(k)
        local v = cache[k]
        if v == nil then
            local x, z = pointAt(chain, cum, k * step)
            -- (only whether it is less than need or needTrailer counts below: nearer than need, that is enough)
            local looked = 0
            v = clearance(grid, set, x, z, needTrailer)
            if v >= need then
                local t
                t, looked = traceClearance(near.traces, ai, x, z, needTrailer, need)
                v = min(v, t)
            end
            cache[k] = v
            -- (units of team.Thinking: a place on the lane, and the pieces of the traces looked at for it)
            Thinking.spend(1 + looked / 15)
        end
        return v
    end
    local found
    local k, most = 0, min(floor(o.maxDist / step), nSamples)
    while k <= most do
        local ok, nextK = true, k + 1
        for j = k, min(nSamples, k + floor(o.length / step)) do
            local v = cl(j)
            if v < need then
                -- (nor is there room for any other place from which it reaches over that one)
                ok, nextK = false, j + 1
                break
            elseif (j - k) * step > o.tractorLength and v < needTrailer then
                ok, nextK = false, max(k + 1, floor(j - o.tractorLength / step) - 1)
                break
            end
        end
        if ok then found = k break end
        k = nextK
    end
    local dist = found and found * step or total
    -- the front reachAhead m before the first point of its way (its lane, then its own paths) that another one's
    -- outline can reach: a vehicle on another approach's path (the oncoming ones too: a left turn crosses them) or its
    -- trailer cutting the curve; a turning one also swings its front out and settles only a few metres after the turn
    -- (turnAllowance); their lanes from 10 m before the area on (a ring passing an entry): othersNear
    local function reached(x, z)
        local yes, looked = isReached(near.places, ai, x, z)
        Thinking.spend(0.5 + looked / 50)
        return yes
    end
    -- along its lane from as far back as a stop line may be, then along each of its own paths: the first point reached
    local first
    for k = floor(min(o.maxDist, total) / 0.5), 0, -1 do
        local x, z = pointAt(chain, cum, k * 0.5)
        if reached(x, z) then first = -k * 0.5 break end
    end
    if first == nil then
        for _, p in ipairs(area.paths) do
            if p.approach == ai then
                for _, q in ipairs(polyline(g, p.nodes, 1, 0.5)) do
                    if reached(q[1], q[2]) then
                        if first == nil or q[3] < first then first = q[3] end
                        break
                    end
                end
            end
        end
    end
    if first then dist = max(dist, oa.reachAhead - first) end
    dist = max(dist, 0)
    local x, z = pointAt(chain, cum, min(dist, total))
    return { dist = dist, x = x, z = z, clear = found ~= nil }
end

--- the junction areas of the network for mode "area" (default) or "merge", worked out once per mode:
--- { { id, kind = "area" | "merge", nodes = { ids }, nodeSet, approaches = { { edge = { u, v }, entry = v, rank,
---   priority, hx, hz (heading), stop = { dist, x, z } or nil } }, exits = { { u, v } }, paths = { { approach, nodes,
---   exit = { w, x }, length, turn = "left" | "straight" | "right", hx, hz (out) } }, bounds, polygon } ...,
---   byApproachEdge = { [u * KEY + v] = { area, approach } }, mode }
function ADNetwork.junctionAreas(g, opts)
    opts = opts or {}
    local mode = opts.mode or "area"
    g._areas = g._areas or {}
    if g._areas[mode] then return g._areas[mode] end
    local oa = ADNetwork.AREA_DEFAULTS
    local o = {}
    for k, v in pairs(ADNetwork.STOP_DEFAULTS) do o[k] = v end
    for k, v in pairs(opts.stopLines or {}) do o[k] = v end
    local grid = segmentGrid(g)
    local junctions = g.junctions or ADNetwork.junctions(g)
    local ringEdges, ringNode = {}, {}
    for _, r in ipairs(ADNetwork.rings(g)) do
        for k in pairs(r.edges) do ringEdges[k] = true end
        for _, id in ipairs(r.nodes) do ringNode[id] = true end
    end

    -- the elements: { nodes = { ids } }, and which element each node belongs to
    local elements, elemOf = {}, {}
    local function addElement(ids, kind)
        local e = { nodes = ids, kind = kind, id = #elements + 1 }
        elements[#elements + 1] = e
        for _, id in ipairs(ids) do
            elemOf[id] = elemOf[id] or {}
            table.insert(elemOf[id], e.id)
        end
    end
    for _, j in ipairs(junctions) do
        if j.kind == "merge" then
            addElement({ j.node }, "merge")
        elseif mode == "area" and not ringNode[j.node] then
            addElement({ j.node }, "split")
        end
    end
    if mode == "area" then
        for _, c in ipairs(ADNetwork.crossings(g)) do
            addElement({ c.a[1], c.a[2], c.b[1], c.b[2] }, "crossing")
        end
    end

    -- clusters (union-find): elements connected along lanes (either way, never along the ring) within `cluster` m
    local parent = {}
    for i = 1, #elements do parent[i] = i end
    local function find(i)
        while parent[i] ~= i do
            parent[i] = parent[parent[i]]
            i = parent[i]
        end
        return i
    end
    local function union(a, b)
        a, b = find(a), find(b)
        if a ~= b then parent[max(a, b)] = min(a, b) end
    end
    if mode == "area" then
        for _, e in ipairs(elements) do
            for _, start in ipairs(e.nodes) do
                Thinking.spend(15)
                for _, dir in ipairs({ "out", "incoming" }) do
                    local best = { [start] = 0 }
                    local queue, head = { start }, 1
                    while queue[head] do
                        local id = queue[head]
                        head = head + 1
                        local n = g.byId[id]
                        for _, nid in ipairs(n[dir]) do
                            local ek = dir == "out" and edgeKey(id, nid) or edgeKey(nid, id)
                            if nid ~= id and not ringEdges[ek] then
                                local d = best[id] + nodeDist(n, g.byId[nid])
                                if d <= oa.cluster and (best[nid] == nil or d < best[nid]) then
                                    best[nid] = d
                                    if elemOf[nid] then
                                        for _, other in ipairs(elemOf[nid]) do union(e.id, other) end
                                    end
                                    queue[#queue + 1] = nid
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    local clusters, order = {}, {}
    for _, e in ipairs(elements) do
        local r = find(e.id)
        if clusters[r] == nil then
            clusters[r] = {}
            order[#order + 1] = r
        end
        table.insert(clusters[r], e)
    end

    local areas = { byApproachEdge = {}, byNode = {}, mode = mode }
    for _, r in ipairs(order) do
        local cl = clusters[r]
        local hasConflict = false
        local elemNodes = {}
        for _, e in ipairs(cl) do
            if e.kind ~= "split" then hasConflict = true end
            for _, id in ipairs(e.nodes) do elemNodes[id] = true end
        end
        Thinking.spend(#cl * 15)
        if hasConflict then
            -- the area's nodes: the elements' and those on the ways between them (forward, within `cluster` m)
            local nodeSet = {}
            for id in pairs(elemNodes) do nodeSet[id] = true end
            if #cl > 1 then
                for id in pairs(elemNodes) do
                    local best, from = { [id] = 0 }, {}
                    local queue, head = { id }, 1
                    while queue[head] do
                        local cur = queue[head]
                        head = head + 1
                        local n = g.byId[cur]
                        for _, nid in ipairs(n.out) do
                            if nid ~= cur and not ringEdges[edgeKey(cur, nid)] then
                                local d = best[cur] + nodeDist(n, g.byId[nid])
                                if d <= oa.cluster and best[nid] == nil then
                                    best[nid], from[nid] = d, cur
                                    queue[#queue + 1] = nid
                                    if elemNodes[nid] then
                                        local back = nid
                                        while back ~= nil and back ~= id do
                                            nodeSet[back] = true
                                            back = from[back]
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
            local area = { id = #areas + 1, kind = (#cl == 1 and cl[1].kind == "merge") and "merge" or "area",
                           nodeSet = nodeSet, nodes = {}, approaches = {}, exits = {}, paths = {}, boxes = {} }
            for id in pairs(nodeSet) do area.nodes[#area.nodes + 1] = id end
            table.sort(area.nodes)
            -- the approaches and exits
            for _, id in ipairs(area.nodes) do
                local n = g.byId[id]
                for _, uid in ipairs(unique(n.incoming)) do
                    if not nodeSet[uid] and uid ~= id and contains(g.byId[uid].out, id) then
                        local u = g.byId[uid]
                        local rank = ringEdges[edgeKey(uid, id)] and 3
                                or ((isTrafficSystem(u) and isTrafficSystem(n)) and 2 or 1)
                        area.approaches[#area.approaches + 1] = { edge = { uid, id }, entry = id, rank = rank }
                    end
                end
                for _, xid in ipairs(unique(n.out)) do
                    if not nodeSet[xid] and xid ~= id then
                        area.exits[#area.exits + 1] = { id, xid }
                    end
                end
            end
            -- the paths: from each approach's entry through the area's nodes to an exit
            for ai, ap in ipairs(area.approaches) do
                local function walk(ids, seen)
                    local id = ids[#ids]
                    local n = g.byId[id]
                    Thinking.spend(1 + #ids / 10)
                    for _, nid in ipairs(unique(n.out)) do
                        if nid ~= id then
                            if not nodeSet[nid] then
                                local p = { approach = ai, nodes = {}, exit = { id, nid } }
                                for i, v in ipairs(ids) do p.nodes[i] = v end
                                area.paths[#area.paths + 1] = p
                            elseif not seen[nid] then
                                seen[nid] = true
                                ids[#ids + 1] = nid
                                walk(ids, seen)
                                ids[#ids] = nil
                                seen[nid] = nil
                            end
                        end
                    end
                end
                walk({ ap.entry }, { [ap.entry] = true })
            end
            -- priority approaches, stop lines, headings
            for ai, ap in ipairs(area.approaches) do
                local top = true
                for aj, other in ipairs(area.approaches) do
                    if aj ~= ai and other.rank >= ap.rank then top = false end
                end
                ap.priority = top
                if not top then
                    if mode == "merge" then
                        local s = stopLineOf(g, grid, g.byId[ap.entry], g.byId[ap.edge[1]], o)
                        ap.stop = { dist = s.dist, x = s.x, z = s.z, clear = s.clear }
                    end
                end
            end
            for _, ap in ipairs(area.approaches) do
                local d0 = ap.stop and ap.stop.dist or 0
                ap.chain = chainBack(g, ap.entry, ap.edge[1], max(oa.back, d0 + 40))
                ap.hx, ap.hz = chainHeading(g, ap.chain, d0 + 20, d0 + 30)
            end
            for _, p in ipairs(area.paths) do
                local ap = area.approaches[p.approach]
                local length = 0
                for i = 2, #p.nodes do length = length + nodeDist(g.byId[p.nodes[i - 1]], g.byId[p.nodes[i]]) end
                p.length = length
                local w, x = g.byId[p.exit[1]], g.byId[p.exit[2]]
                p.hx, p.hz = unit(x.x - w.x, x.z - w.z)
                local cross, dot = ap.hx * p.hz - ap.hz * p.hx, ap.hx * p.hx + ap.hz * p.hz
                local angle = atan2(cross, dot)
                -- (x east, z south: a negative cross product turns to the left on the map)
                p.turn = abs(angle) < math.rad(30) and "straight" or (angle < 0 and "left" or "right")
                p.id = #area.paths
                -- the polyline for the conflict boxes: the approach's chain back, then the path
                local ids = {}
                local back = math.max(oa.back, (ap.stop and ap.stop.dist or 0)) + 10
                local chain = chainBack(g, ap.entry, ap.edge[1], back)
                for i = #chain, 2, -1 do ids[#ids + 1] = chain[i] end
                for _, id in ipairs(p.nodes) do ids[#ids + 1] = id end
                -- and on past the exit until the trailer is out too (its trace sweeps on behind the tractor)
                local cur = p.exit[2]
                ids[#ids + 1] = cur
                local ahead = nodeDist(g.byId[p.exit[1]], g.byId[cur])
                while ahead < o.hitch + o.pivot + 4 do
                    local outs = unique(g.byId[cur].out)
                    if #outs ~= 1 or outs[1] == cur then break end
                    ahead = ahead + nodeDist(g.byId[cur], g.byId[outs[1]])
                    cur = outs[1]
                    ids[#ids + 1] = cur
                end
                p.poly = polyline(g, ids, #chain, 0.5)
                p.trace = trailerTrace(p.poly, o.hitch, o.pivot)
                Thinking.spend(#p.poly / 2)
            end
            for i, p in ipairs(area.paths) do p.id = i end
            if mode ~= "merge" then
                local near
                for ai, ap in ipairs(area.approaches) do
                    if not ap.priority then
                        near = near or othersNear(area, o)
                        ap.stop = areaStopLine(g, grid, area, ai, o, oa, near)
                    end
                end
            end
            -- bounds and outline (for the page)
            local pts = {}
            local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
            for _, id in ipairs(area.nodes) do
                local n = g.byId[id]
                pts[#pts + 1] = { n.x, n.z }
                minX, maxX, minZ, maxZ = min(minX, n.x), max(maxX, n.x), min(minZ, n.z), max(maxZ, n.z)
            end
            for _, ap in ipairs(area.approaches) do
                if ap.stop then pts[#pts + 1] = { ap.stop.x, ap.stop.z } end
            end
            area.bounds = { minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ }
            area.polygon = hull(pts)
            if #area.polygon < 3 then
                area.polygon = { { minX - 2, minZ - 2 }, { maxX + 2, minZ - 2 }, { maxX + 2, maxZ + 2 },
                                 { minX - 2, maxZ + 2 } }
            end
            areas[#areas + 1] = area
            for ai, ap in ipairs(area.approaches) do
                areas.byApproachEdge[edgeKey(ap.edge[1], ap.edge[2])] = { area = area, approach = ai }
            end
            for _, id in ipairs(area.nodes) do areas.byNode[id] = area end
        end
    end
    g._areas[mode] = areas
    return areas
end

--- who of two paths of an area goes first, as far as the network decides it: 1 p, -1 q, 0 the first to arrive
function ADNetwork.pathPriority(area, p, q)
    local A, B = area.approaches[p.approach], area.approaches[q.approach]
    if A.rank ~= B.rank then return A.rank > B.rank and 1 or -1 end
    local dot = A.hx * B.hx + A.hz * B.hz
    if dot < -0.7 then
        -- opposite: a left-turner yields to the oncoming one
        local lp, lq = p.turn == "left", q.turn == "left"
        if lp and not lq then return -1 end
        if lq and not lp then return 1 end
        return 0
    end
    local cross = A.hx * B.hz - A.hz * B.hx
    if abs(cross) < 0.5 then return 0 end
    -- B comes from A's right when it heads to A's left (facing +z the left is +x: left = (hz, -hx))
    local towardsLeft = B.hx * A.hz - B.hz * A.hx
    return towardsLeft > 0 and -1 or 1
end

--- where paths p and q of an area come closer than D (m; points of one within D of the other's polyline, oncoming
--- pieces ignored): { a0, a1 (m along p from its entry), b0, b1 (along q), shared }, or nil; cached per D. Paths of
--- the same approach are a queue, not a conflict. shared: both go on into the same lane (the box then reaches to
--- the end of each path).
function ADNetwork.conflictBox(area, p, q, D)
    if p.approach == q.approach then return nil end
    local key = p.id * 4096 + q.id
    local byD = area.boxes[key]
    local dk = floor(D * 10 + 0.5)
    if byD == nil then
        byD = {}
        area.boxes[key] = byD
    end
    local hit = byD[dk]
    if hit ~= nil then return hit or nil end
    local shared = p.exit[1] == q.exit[1] and p.exit[2] == q.exit[2]
    -- (each path as its tractor's line and its trailer's trace: the trailer cuts the inside of a curve)
    local function near(px, pz, ux, uz, Q, D2)
        for k = 2, #Q do
            local ax, az, bx, bz = Q[k - 1][1], Q[k - 1][2], Q[k][1], Q[k][2]
            local dx, dz = bx - ax, bz - az
            local l2 = dx * dx + dz * dz
            local t = l2 > 0 and ((px - ax) * dx + (pz - az) * dz) / l2 or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local ex, ez = ax + dx * t - px, az + dz * t - pz
            if ex * ex + ez * ez < D2 then
                local l = sqrt(l2)
                if l < 1e-9 or (ux * dx + uz * dz) / l > -0.7 then return true end
            end
        end
        return false
    end
    local function range(p, q)
        local P, T = p.poly, p.trace
        local lo, hi
        local D2 = D * D
        for i = 1, #P do
            local px, pz = P[i][1], P[i][2]
            local j = i < #P and i + 1 or i - 1
            local ux, uz = unit((P[j][1] - px) * (j > i and 1 or -1), (P[j][2] - pz) * (j > i and 1 or -1))
            if near(px, pz, ux, uz, q.poly, D2) or near(px, pz, ux, uz, q.trace, D2)
                    or near(T[i][1], T[i][2], ux, uz, q.poly, D2) or near(T[i][1], T[i][2], ux, uz, q.trace, D2) then
                local d = P[i][3]
                if lo == nil or d < lo then lo = d end
                if hi == nil or d > hi then hi = d end
            end
        end
        return lo, hi
    end
    local a0, a1 = range(p, q)
    local b0, b1 = range(q, p)
    local box = false
    if a0 and b0 then
        box = { a0 = a0, a1 = shared and p.length or a1, b0 = b0, b1 = shared and q.length or b1, shared = shared }
    end
    byD[dk] = box
    return box or nil
end

--- the same as ADNetwork.conflictBox (same results, same cache), faster: each polyline split into chunks of 8
--- segments with a circle round each, so only the segments near a point are looked at (lesson 4: a box worked out
--- the first time during a run took up to 4.5 ms on the user's network)
local CB_CHUNK = 8

local function chunksOf(Q)
    local ch = Q._chunks
    if ch then return ch end
    ch = {}
    local n = #Q
    local k0 = 2
    while k0 <= n do
        local k1 = min(n, k0 + CB_CHUNK - 1)
        local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
        for k = k0 - 1, k1 do
            local x, z = Q[k][1], Q[k][2]
            if x < minX then minX = x end
            if x > maxX then maxX = x end
            if z < minZ then minZ = z end
            if z > maxZ then maxZ = z end
        end
        ch[#ch + 1] = { (minX + maxX) / 2, (minZ + maxZ) / 2, sqrt((maxX - minX) ^ 2 + (maxZ - minZ) ^ 2) / 2, k0, k1 }
        k0 = k1 + 1
    end
    Q._chunks = ch
    return ch
end

local function nearFast(px, pz, ux, uz, Q, D, D2)
    local ch = chunksOf(Q)
    for c = 1, #ch do
        local C = ch[c]
        local ex, ez, er = px - C[1], pz - C[2], C[3] + D
        if ex * ex + ez * ez <= er * er then
            for k = C[4], C[5] do
                local ax, az, bx, bz = Q[k - 1][1], Q[k - 1][2], Q[k][1], Q[k][2]
                local dx, dz = bx - ax, bz - az
                local l2 = dx * dx + dz * dz
                local t = l2 > 0 and ((px - ax) * dx + (pz - az) * dz) / l2 or 0
                if t < 0 then t = 0 elseif t > 1 then t = 1 end
                local fx, fz = ax + dx * t - px, az + dz * t - pz
                if fx * fx + fz * fz < D2 then
                    local l = sqrt(l2)
                    if l < 1e-9 or (ux * dx + uz * dz) / l > -0.7 then return true end
                end
            end
        end
    end
    return false
end

function ADNetwork.conflictBoxFast(area, p, q, D)
    if p.approach == q.approach then return nil end
    local key = p.id * 4096 + q.id
    local byD = area.boxes[key]
    local dk = floor(D * 10 + 0.5)
    if byD == nil then
        byD = {}
        area.boxes[key] = byD
    end
    local hit = byD[dk]
    if hit ~= nil then return hit or nil end
    local shared = p.exit[1] == q.exit[1] and p.exit[2] == q.exit[2]
    local D2 = D * D
    local function range(p, q)
        local P, T = p.poly, p.trace
        local lo, hi
        for i = 1, #P do
            local px, pz = P[i][1], P[i][2]
            local j = i < #P and i + 1 or i - 1
            local ux, uz = unit((P[j][1] - px) * (j > i and 1 or -1), (P[j][2] - pz) * (j > i and 1 or -1))
            if nearFast(px, pz, ux, uz, q.poly, D, D2) or nearFast(px, pz, ux, uz, q.trace, D, D2)
                    or nearFast(T[i][1], T[i][2], ux, uz, q.poly, D, D2)
                    or nearFast(T[i][1], T[i][2], ux, uz, q.trace, D, D2) then
                local d = P[i][3]
                if lo == nil or d < lo then lo = d end
                if hi == nil or d > hi then hi = d end
            end
        end
        return lo, hi
    end
    local a0, a1 = range(p, q)
    local b0, b1 = range(q, p)
    local box = false
    if a0 and b0 then
        box = { a0 = a0, a1 = shared and p.length or a1, b0 = b0, b1 = shared and q.length or b1, shared = shared }
    end
    byD[dk] = box
    return box or nil
end

---------------------------------------------------------------------------------------------------------------------
-- fast routes (lesson 4, many vehicles on the user's network): the same costs and turn rule as ADNetwork.route
-- (AutoDrive's own search), found by A* (lower bound: the straight line at the top speed, maxSpeed km/h), so only
-- the states towards the goal are expanded; in time slices if wanted (a job), so no frame waits for a long search.
--
--   AD.findRoute(g, from, to, opts)  -> as ADNetwork.route, or nil; opts as route's and
--                                       prev: the node it came from (the start's turns as prepareWayPoints allows)
--                                       forbid: { [prev * KEY + node] = { [next] = true } }: turns it must not take
--                                       (corners a vehicle cannot drive)
--   job = AD.routeJob(g, from, to, opts); job:run(maxExpanded) -> true when done; job.result (nil: no route),
--   job.expanded (states so far)
---------------------------------------------------------------------------------------------------------------------

local RouteJob = {}
RouteJob.__index = RouteJob

function ADNetwork.routeJob(g, from, to, opts)
    opts = opts or {}
    local job = setmetatable({ g = g, from = from, to = to, factor = opts.subPrioFactor or ADNetwork.SUB_PRIO_FACTOR,
                               detour = opts.mapMarkerDetour or 0, maxSpeed = opts.maxSpeed or 30, forbid = opts.forbid,
                               best = {}, parent = {}, hc = {}, hk = {}, hn = 0, expanded = 0, done = false },
                             RouteJob)
    local byId = g.byId
    local goal = byId[to]
    if byId[from] == nil or goal == nil or (opts.prev and byId[opts.prev] == nil) then
        job.done = true
        return job
    end
    job.gx, job.gz, job.v = goal.x, goal.z, job.maxSpeed / 3.6
    if job.detour > 0 then
        job.added = {}
        for _, m in ipairs(g.markers) do job.added[m.id] = job.detour end
    end
    local startKey = (opts.prev or 0) * KEY + from
    job.startKey = startKey
    job.best[startKey] = 0
    job:push(job:h(byId[from]), startKey)
    return job
end

--- the lower bound of the cost from node n to the goal
function RouteJob:h(n)
    local dx, dz = n.x - self.gx, n.z - self.gz
    return sqrt(dx * dx + dz * dz) / self.v
end

function RouteJob:push(c, k)
    local hc, hk = self.hc, self.hk
    local n = self.hn + 1
    self.hn = n
    while n > 1 do
        local p = floor(n / 2)
        if hc[p] <= c then break end
        hc[n], hk[n] = hc[p], hk[p]
        n = p
    end
    hc[n], hk[n] = c, k
end

function RouteJob:pop()
    local hc, hk = self.hc, self.hk
    local n = self.hn
    local topC, topK = hc[1], hk[1]
    local lc, lk = hc[n], hk[n]
    hc[n], hk[n] = nil, nil
    n = n - 1
    self.hn = n
    if n > 0 then
        local i = 1
        while true do
            local l = 2 * i
            if l > n then break end
            local r = l + 1
            if r <= n and hc[r] < hc[l] then l = r end
            if hc[l] >= lc then break end
            hc[i], hk[i] = hc[l], hk[l]
            i = l
        end
        hc[i], hk[i] = lc, lk
    end
    return topC, topK
end

--- expands at most maxExpanded states (all: nil); true when done (job.result the route, or nil: none)
function RouteJob:run(maxExpanded)
    if self.done then return true end
    local g, byId, best, parent = self.g, self.g.byId, self.best, self.parent
    local to, factor, added, maxSpeed = self.to, self.factor, self.added, self.maxSpeed
    local budget = maxExpanded or huge
    while self.hn > 0 do
        if budget <= 0 then return false end
        local f, key = self:pop()
        local nodeId = key % KEY
        local cost = best[key]
        local n = byId[nodeId]
        -- (stale heap entries: their f is above the state's best f now)
        if f <= cost + self:h(n) + 1e-9 then
            budget = budget - 1
            self.expanded = self.expanded + 1
            if nodeId == to then
                self:finish(key)
                return true
            end
            local prevId = (key - nodeId) / KEY
            local prev = prevId > 0 and byId[prevId] or nil
            local fb = self.forbid and self.forbid[key]
            for _, oid in ipairs(transit(g, n, prev and prevId or nil)) do
                local o = byId[oid]
                if o ~= n and not (fb and fb[oid]) then
                    local t = driveTime(n, o, prev, maxSpeed)
                    local fct = isSubPrio(o) and factor or 1
                    local c = cost + (t + (added and added[oid] or 0)) * fct
                    local k = nodeId * KEY + oid
                    local b = best[k]
                    if b == nil or c < b then
                        best[k] = c
                        parent[k] = key
                        self:push(c + self:h(o), k)
                    end
                end
            end
        end
    end
    self.done = true
    return true
end

function RouteJob:finish(goalKey)
    local byId, parent = self.g.byId, self.parent
    local rev = {}
    local k = goalKey
    while k ~= nil do
        rev[#rev + 1] = k % KEY
        if k == self.startKey then break end
        k = parent[k]
    end
    local nodes, points, length = {}, {}, 0
    for i = #rev, 1, -1 do
        local n = byId[rev[i]]
        nodes[#nodes + 1] = n.id
        points[#points + 1] = { x = n.x, z = n.z }
        if #points > 1 then
            local p = points[#points - 1]
            length = length + sqrt((n.x - p.x) ^ 2 + (n.z - p.z) ^ 2)
        end
    end
    self.result = { nodes = nodes, points = points, length = length, cost = self.best[goalKey],
                    expanded = self.expanded }
    self.done = true
    -- (the search's tables are not needed any more)
    self.best, self.parent, self.hc, self.hk, self.hn = nil, nil, nil, nil, 0
end

function ADNetwork.findRoute(g, from, to, opts)
    local job = ADNetwork.routeJob(g, from, to, opts)
    job:run()
    return job.result
end

return ADNetwork
