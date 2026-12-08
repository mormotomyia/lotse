--[[
drive-lab - ADNetwork
Copyright (C) 2026 fs25-ai-perf contributors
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
  AD.edges(g), AD.edgeKind(g, a, b), AD.junctions(g), AD.stopLines(g, opts), AD.route(g, from, to, opts)
]]

local ADNetwork = {}

local sqrt, floor, abs, atan2, max, min = math.sqrt, math.floor, math.abs, math.atan2, math.max, math.min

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
    for i, n in ipairs(g.nodes) do sorted[i] = n end
    table.sort(sorted, function(a, b) return a.id < b.id end)
    for _, n in ipairs(sorted) do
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
    for _, a in ipairs(g.nodes) do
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
--- reverse connection; no mapping for prev: every way out, PathCalculation.lua:64-70)
local function transit(g, n, prevId)
    if prevId == nil or #n.incoming == 0 or not contains(n.incoming, prevId) then
        return n.out
    end
    n._transit = n._transit or {}
    local t = n._transit[prevId]
    if t then return t end
    t = {}
    local p = g.byId[prevId]
    for _, oid in ipairs(n.out) do
        local o = g.byId[oid]
        local angle = angleBetween(o.x - n.x, o.z - n.z, n.x - p.x, n.z - p.z)
        if angle <= 80 then
            t[#t + 1] = oid
        else
            local reverseStart = not contains(o.incoming, n.id)
            local reverseEnd = contains(o.incoming, n.id) and not contains(n.incoming, p.id)
            if reverseStart or reverseEnd then t[#t + 1] = oid end
        end
    end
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

return ADNetwork
