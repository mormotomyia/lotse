--[[
drive-lab - ADCheck
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The network check ("Netzprüfung") of an AutoDrive road network (network.ADNetwork): what is bad in a network drawn with
AutoDrive's drawing tool, so that the user can see it on the map. AutoDrive itself accepts all of it.

  local ADCheck = require("network.ADCheck")
  local r = ADCheck.check(g, opts)     -- g from ADNetwork.load; opts: ADCheck.DEFAULTS, and xml (the raw file, for
                                       -- links to missing nodes, which ADNetwork.parse drops)
  r.findings = { { kind, severity = "error" | "warn" | "info", x, z, nodes = { ids }, text (German: what is wrong),
                   fix (German: what to do), value } }
  r.summary  = { [kind] = { count, errors, warns, infos } }

The kinds:
  radius   too tight corners: the circle through a node and the points `window` m along the lane each side (the
           nodes themselves when they are farther apart: then the circle through them). Below tractorRadius no
           tractor can drive it (error); below rigRadius a rig with a Cargos cannot (warn).
  kink     an angle without a curve: a turn of more than kinkAngle at one node whose neighbours do not turn the same
           way (by at most kinkSpread of it). AutoDrive accepts it (up to 80 deg) and slows down by the angle, which
           hides it; nothing drives it smoothly. Error when not even the straight legs leave room for tractorRadius.
  zigzag   a node jumping sideways off the line of its neighbours (zigzagOffset m and zigzagAngle), its neighbours
           bending back the other way.
  spacing  points closer than shortSegment, farther apart than longCurve on a curve (curveAngle at an end) or
           longStraight on a straight.
  laneGap  the two directions of one road: one-way lanes side by side running opposite ways (laneMin..laneMax m,
           within laneParallel deg). Where their gap differs from the pair's median by more than laneTolerance, or
           changes by more than that within laneStep m.
  stray    points outside the map (opts.mapSize, else the standard size holding the 1st..99th percentile) or
           farther than strayDistance from every other point (a small part, strayParts points at most, counts as one).
  reach    by AutoDrive's own turn rule (PathCalculation / prepareWayPoints: at most 80 deg, sharper only onto or off
           a reverse connection): markers with no way out or never reached, dead ends and traps without a marker,
           parts that are never reached. The reason is every refused turn on the way with the fewest of them (a 0-1
           search over the links), or the dead end. Traps and dead parts within 30 m of each other are one finding.
  speed    AutoDrive's speed at a node by its angle rule (GraphManager getDriveTimeBetweenNodes, at most maxSpeed)
           against what the curve allows, v = sqrt(aLat R): too fast by fastFactor (warn), needlessly slow below
           crawlFactor of it (info). Too fast at a tight corner or a kink is part of that finding.
  data     an incoming link without the matching out, links to missing nodes, two nodes at the same place (not two
           of the map's own: its traffic system starts two lanes at one place).
  map      the geometry findings (radius, kink, zigzag, spacing, laneGap, speed) whose nodes all belong to the map's
           own roads (its traffic system, flag 2): the game's roads, not the user's drawing. Hints, one per junction.

Neighbouring findings of one kind on the same lane (sharing or linking nodes, or within the kind's merge distance) are
one finding with the worst value. A node explained by a zig-zag is no kink, a kink is no tight curve, and neither of
them is a speed finding.
]]

local ADCheck = {}

local sqrt, floor, abs, atan2, max, min, huge = math.sqrt, math.floor, math.abs, math.atan2, math.max, math.min,
        math.huge
local deg, rad = math.deg, math.rad

ADCheck.DEFAULTS = {
    window = 3.0,           -- m of lane each side for the radius
    tractorRadius = 6.0,    -- m: the tightest tractor (Axion 960 4.6, Fendt 1050 6.1); below: error
    rigRadius = 11.0,       -- m: a tractor with a Cargos in practice; below: warn
    kinkAngle = 25,         -- deg at one node
    kinkSpread = 0.5,       -- a neighbour turning the same way by more than this share of it: a drawn curve
    straightAngle = 10,     -- deg: a node turning less is straight (the legs of a kink)
    zigzagOffset = 0.3,     -- m off the line of the neighbours (below zigzagWarn: a hint only)
    zigzagWarn = 0.5,       -- m
    zigzagAngle = 10,       -- deg at the node
    duplicateDistance = 0.05, -- m: two nodes this close are at the same place
    shortSegment = 0.3,     -- m
    longCurve = 30,         -- m between two points on a curve
    longStraight = 60,      -- m between two points on a straight
    curveAngle = 10,        -- deg at an end of a segment: it is on a curve
    laneMin = 2, laneMax = 12, -- m: the other direction of the same road
    laneParallel = 20,      -- deg off anti-parallel
    laneTolerance = 1.0,    -- m off the pair's median, or the change within laneStep
    laneStep = 30,          -- m along the lane
    laneSamples = 3,        -- samples a pair needs for its median
    strayDistance = 300,    -- m from every other point
    strayParts = 10,        -- points: a part this small far from everything is a stray as a whole
    mapSize = nil,          -- m; nil: the standard size holding the 1st..99th percentile of the points
    maxTurn = 80,           -- deg: AutoDrive's sharpest turn (prepareWayPoints)
    aLat = 1.5,             -- m/s^2: the lab driver's lateral acceleration
    maxSpeed = 30,          -- km/h: AutoDrive's speed as PathCalculation calls it
    fastFactor = 1.5,       -- AutoDrive faster than this times the drivable speed: too fast (2.25 aLat)
    crawlFactor = 0.4,      -- slower than this times the drivable speed: needlessly slow
}

-- merging: linked nodes (adj), and within dist m
local MERGE = {
    radius = { adj = true, dist = 8 }, kink = { adj = true, dist = 0 }, zigzag = { adj = true, dist = 0 },
    spacing = { adj = true, dist = 0 }, laneGap = { adj = true, dist = 15 }, speed = { adj = true, dist = 8 },
    stray = { adj = true, dist = 0 },
    map = { adj = true, dist = 40 },        -- one per junction of the map's own roads
    reach = { adj = true, dist = 30 },      -- traps and dead parts at one place (a marker's finding stays its own)
    reachmarker = false,
}
local KIND_ORDER = { "reach", "stray", "data", "radius", "kink", "zigzag", "laneGap", "speed", "spacing", "map" }
-- the kinds that are about the drawn geometry: on the map's own roads (traffic system, flag 2) they become "map"
local GEOMETRY = { radius = true, kink = true, zigzag = true, spacing = true, laneGap = true, speed = true }
local RANK = { error = 3, warn = 2, info = 1 }

---------------------------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------------------------

--- a number in German: decimal comma, `d` decimals (0: an integer)
local function de(v, d)
    local s = string.format("%." .. (d or 0) .. "f", v)
    if s == "-0" then s = "0" end
    return (s:gsub("%.", ","))
end

--- "1 Punkt", "3 Punkte"
local function points(k)
    return k == 1 and "1 Punkt" or (k .. " Punkte")
end

--- a value below `limit` in German: an integer, unless rounding would reach the limit (5.6 against 6: "5,6")
local function deBelow(v, limit)
    if floor(v + 0.5) >= limit then return de(floor(v * 10) / 10, 1) end
    return de(v)
end

local function contains(list, v)
    for i = 1, #list do
        if list[i] == v then return true end
    end
    return false
end

local function dist(a, b)
    return sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

--- the signed turn from direction (ax, az) to (bx, bz) in degrees (> 0: towards +x when facing +z ... either way;
--- only the sign's consistency matters)
local function turn(ax, az, bx, bz)
    return deg(atan2(ax * bz - az * bx, ax * bx + az * bz))
end

--- the turn at n coming from p going to o
local function turnAt(p, n, o)
    return turn(n.x - p.x, n.z - p.z, o.x - n.x, o.z - n.z)
end

--- AutoDrive.angleBetween (UtilFuncs.lua:310) as ADNetwork uses it: degrees, absolute
local function angleBetween(x1, z1, x2, z2)
    local a = atan2(z2, x2) - atan2(z1, x1)
    if a > math.pi then a = a - 2 * math.pi elseif a < -math.pi then a = a + 2 * math.pi end
    return abs(deg(a))
end

--- AutoDrive's speed after a turn of `angle` deg (GraphManager getDriveTimeBetweenNodes), km/h
local function adSpeed(angle, maxSpeed)
    local s
    if angle < 3 then s = 50
    elseif angle < 5 then s = 38
    elseif angle < 8 then s = 27
    elseif angle < 12 then s = 20
    elseif angle < 15 then s = 13
    elseif angle < 20 then s = 10
    elseif angle < 30 then s = 7
    else s = 4 end
    return min(s, maxSpeed)
end

--- the radius of the circle through three points (huge when they lie on a line)
local function circumradius(ax, az, bx, bz, cx, cz)
    local abx, abz, acx, acz = bx - ax, bz - az, cx - ax, cz - az
    local cross = abx * acz - abz * acx
    if abs(cross) < 1e-9 then return huge end
    local a = sqrt((cx - bx) ^ 2 + (cz - bz) ^ 2)
    local b = sqrt(acx * acx + acz * acz)
    local c = sqrt(abx * abx + abz * abz)
    return a * b * c / (2 * abs(cross))
end

--- the signed offset of point p from the line a -> b (0 when a and b coincide)
local function offset(a, p, b)
    local dx, dz = b.x - a.x, b.z - a.z
    local l = sqrt(dx * dx + dz * dz)
    if l < 1e-9 then return 0 end
    return (dx * (p.z - a.z) - dz * (p.x - a.x)) / l
end

local function newUnion(n)
    local parent = {}
    for i = 1, n do parent[i] = i end
    local function find(i)
        while parent[i] ~= i do
            parent[i] = parent[parent[i]]
            i = parent[i]
        end
        return i
    end
    local function union(a, b)
        a, b = find(a), find(b)
        if a ~= b then parent[b] = a end
    end
    return find, union
end

--- a grid of points (cell m): add(i, x, z); each(x, z, r, fn(i))
local function pointGrid(cell)
    local cells = {}
    local px, pz = {}, {}
    local g = {}
    function g.add(i, x, z)
        px[i], pz[i] = x, z
        local k = floor(x / cell) * 1000003 + floor(z / cell)
        local c = cells[k]
        if c == nil then c = {}; cells[k] = c end
        c[#c + 1] = i
    end
    function g.each(x, z, r, fn)
        for cx = floor((x - r) / cell), floor((x + r) / cell) do
            for cz = floor((z - r) / cell), floor((z + r) / cell) do
                local c = cells[cx * 1000003 + cz]
                if c then
                    for k = 1, #c do
                        local i = c[k]
                        if (px[i] - x) ^ 2 + (pz[i] - z) ^ 2 <= r * r then
                            if fn(i) then return true end
                        end
                    end
                end
            end
        end
        return false
    end
    return g
end

---------------------------------------------------------------------------------------------------------------------
-- the network made ready: forward links (not driven backwards), their reverse, incoming sets
---------------------------------------------------------------------------------------------------------------------

local function prepare(g)
    local byId = g.byId
    local incomingSet, pred, succ = {}, {}, {}
    for _, n in ipairs(g.nodes) do
        local s = {}
        for _, i in ipairs(n.incoming) do s[i] = true end
        incomingSet[n.id] = s
        pred[n.id], succ[n.id] = {}, {}
    end
    for _, n in ipairs(g.nodes) do
        local seen = {}
        for _, b in ipairs(n.out) do
            -- forward: B knows A as incoming (a reverse connection is a manoeuvre, not a lane)
            if b ~= n.id and not seen[b] and byId[b] and incomingSet[b][n.id] then
                seen[b] = true
                succ[n.id][#succ[n.id] + 1] = b
                pred[b][#pred[b] + 1] = n.id
            end
        end
    end
    local markerAt = {}
    for _, m in ipairs(g.markers or {}) do
        if byId[m.id] and markerAt[m.id] == nil then markerAt[m.id] = m end
    end
    return { g = g, byId = byId, incomingSet = incomingSet, pred = pred, succ = succ, markerAt = markerAt,
             stray = {} }
end

---------------------------------------------------------------------------------------------------------------------
-- 8. data errors
---------------------------------------------------------------------------------------------------------------------

--- the links of the raw file to nodes that are not there: { { node, missing } }
function ADCheck.missingLinks(xml)
    local wp = xml and xml:match("<waypoints>(.-)</waypoints>")
    if wp == nil then return {} end
    local ids, exists = {}, {}
    for part in (wp:match("<id>(.-)</id>") or ""):gmatch("[^,]+") do
        local id = tonumber(part)
        ids[#ids + 1] = id or false
        if id then exists[id] = true end
    end
    local out = {}
    for _, tag in ipairs({ "out", "incoming" }) do
        local s = wp:match("<" .. tag .. ">(.-)</" .. tag .. ">") or ""
        local i = 0
        for entry in (s .. ";"):gmatch("([^;]*);") do
            i = i + 1
            local id = ids[i]
            if id then
                for part in entry:gmatch("[^,]+") do
                    local v = tonumber(part)
                    if v and v ~= -1 and not exists[v] then out[#out + 1] = { node = id, missing = v, list = tag } end
                end
            end
        end
    end
    return out
end

local function isMapNode(n)
    return n ~= nil and floor(n.flags / 2) % 2 == 1
end

local function checkData(C, o, add)
    local g, byId = C.g, C.byId
    for _, n in ipairs(g.nodes) do
        for _, a in ipairs(n.incoming) do
            local A = byId[a]
            if A and a ~= n.id and not contains(A.out, n.id) then
                add({ kind = "data", severity = "warn", x = n.x, z = n.z, nodes = { n.id, a }, value = 0, score = 1,
                      text = string.format("Verbindung halb eingetragen: %d kennt %d als Vorgänger, aber %d führt "
                              .. "nicht zu %d", n.id, a, a, n.id),
                      fix = string.format("die Verbindung %d → %d löschen und neu ziehen", a, n.id) })
            end
        end
    end
    for _, m in ipairs(ADCheck.missingLinks(o.xml)) do
        local n = byId[m.node]
        if n then
            add({ kind = "data", severity = "error", x = n.x, z = n.z, nodes = { n.id }, value = m.missing, score = 2,
                  text = string.format("Verbindung zu einem fehlenden Punkt (%d) bei %d", m.missing, n.id),
                  fix = string.format("die Verbindungen von %d löschen und neu ziehen", n.id) })
        end
    end
    -- two nodes at one place; not the map's own ones (its traffic system starts two lanes at one place)
    local grid = pointGrid(1)
    local d = o.duplicateDistance
    for i, n in ipairs(g.nodes) do
        grid.each(n.x, n.z, d, function(j)
            local m = g.nodes[j]
            if not (isMapNode(m) and isMapNode(n)) then
                add({ kind = "data", severity = "warn", x = n.x, z = n.z, nodes = { m.id, n.id }, value = dist(m, n),
                      score = 1, text = string.format("Zwei Punkte übereinander (%d und %d)", m.id, n.id),
                      fix = "einen der beiden löschen und seine Verbindungen auf den anderen legen" })
            end
        end)
        grid.add(i, n.x, n.z)
    end
end

---------------------------------------------------------------------------------------------------------------------
-- 5. strays
---------------------------------------------------------------------------------------------------------------------

local MAP_SIZES = { 1024, 2048, 4096, 8192, 16384 }

--- the map's half size: opts.mapSize / 2, or the smallest standard map holding the 1st..99th percentile of the
--- points (nil for fewer than 50 points or when none holds them)
local function mapHalf(nodes, o)
    if o.mapSize then return o.mapSize / 2 end
    if #nodes < 50 then return nil end
    local xs, zs = {}, {}
    for i, n in ipairs(nodes) do xs[i], zs[i] = n.x, n.z end
    table.sort(xs)
    table.sort(zs)
    local lo, hi = floor(#xs * 0.01) + 1, math.ceil(#xs * 0.99)
    local half = max(abs(xs[lo]), abs(xs[hi]), abs(zs[lo]), abs(zs[hi]))
    for _, s in ipairs(MAP_SIZES) do
        if s / 2 >= half then return s / 2 end
    end
    return nil
end

local function checkStrays(C, o, add)
    local g, byId = C.g, C.byId
    local nodes = g.nodes
    local index = {}
    for i, n in ipairs(nodes) do index[n.id] = i end
    -- the parts (linked in any way)
    local find, union = newUnion(#nodes)
    for i, n in ipairs(nodes) do
        for _, b in ipairs(n.out) do
            if index[b] then union(i, index[b]) end
        end
        for _, b in ipairs(n.incoming) do
            if index[b] then union(i, index[b]) end
        end
    end
    local size = {}
    for i = 1, #nodes do
        local r = find(i)
        size[r] = (size[r] or 0) + 1
    end
    local largest = 0
    for _, c in pairs(size) do largest = max(largest, c) end
    local grid = pointGrid(100)
    for i, n in ipairs(nodes) do grid.add(i, n.x, n.z) end
    local half = mapHalf(nodes, o)
    for i, n in ipairs(nodes) do
        local outside = half ~= nil and (abs(n.x) > half or abs(n.z) > half)
        local part = find(i)
        local small = size[part] <= o.strayParts and size[part] < largest
        local alone = not grid.each(n.x, n.z, o.strayDistance, function(j)
            return j ~= i and (not small or find(j) ~= part)
        end)
        if outside or alone then
            C.stray[n.id] = true
            -- its longest link
            local far = 0
            for _, list in ipairs({ n.out, n.incoming }) do
                for _, b in ipairs(list) do
                    if byId[b] then far = max(far, dist(n, byId[b])) end
                end
            end
            local where = string.format("(x %s, z %s)", de(n.x), de(n.z))
            local text = outside and ("Punkt außerhalb der Karte " .. where)
                    or ("Punkt weit abseits von allem " .. where)
            if far > o.strayDistance then
                text = text .. string.format(" – Verbindung %s m lang", de(far))
            end
            add({ kind = "stray", severity = "error", x = n.x, z = n.z, nodes = { n.id }, value = far,
                  score = max(abs(n.x), abs(n.z)), text = text,
                  fix = string.format("Punkt %d löschen (AutoDrive-Editor: zur Stelle springen, löschen)", n.id) })
        end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- 1, 2, 3 (zig-zag), 7: the geometry along the lanes
---------------------------------------------------------------------------------------------------------------------

--- the lane from n through `first` onwards (dir "back": against the links, "fwd": along them), choosing at every
--- node the straightest way on within AutoDrive's turn, until `len` m: { nodes, s (m from n) }
local function walk(C, n, first, dir, len, o)
    local byId = C.byId
    local list, s = { first }, { dist(n, first) }
    local prev, cur = n, first
    local seen = { [n.id] = true, [first.id] = true }
    while s[#s] < len and #list < 200 do
        local options = dir == "back" and C.pred[cur.id] or C.succ[cur.id]
        local best, bestTurn
        for _, id in ipairs(options) do
            local q = byId[id]
            if not seen[id] and not C.stray[id] then
                local t = dir == "back" and abs(turnAt(q, cur, prev)) or abs(turnAt(prev, cur, q))
                if t <= o.maxTurn and (bestTurn == nil or t < bestTurn) then best, bestTurn = q, t end
            end
        end
        if best == nil then break end
        seen[best.id] = true
        list[#list + 1] = best
        s[#s + 1] = s[#s] + dist(cur, best)
        prev, cur = cur, best
    end
    return list, s
end

--- the point `w` m along a walked lane: the first node when it is farther already, else interpolated
local function pointAlong(n, list, s, w)
    if #list == 0 then return nil end
    if s[1] >= w then return list[1].x, list[1].z end
    for i = 2, #list do
        if s[i] >= w then
            local a, b = list[i - 1], list[i]
            local f = (w - s[i - 1]) / (s[i] - s[i - 1])
            return a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f
        end
    end
    return list[#list].x, list[#list].z
end

--- the turn at the k-th node of a walked lane (k >= 1), its neighbours from the lane, n before list[1]
local function turnOnLane(n, list, k, dir)
    local before = k == 1 and n or list[k - 1]
    local after = list[k + 1]
    if after == nil then return 0 end
    if dir == "back" then return turnAt(after, list[k], before) end
    return turnAt(before, list[k], after)
end

--- the length of the straight leg: along the lane while its nodes turn less than straightAngle
local function straightLeg(n, list, s, dir, o)
    for k = 1, #list do
        if abs(turnOnLane(n, list, k, dir)) >= o.straightAngle then return s[k] end
    end
    return s[#list] or 0
end

local function checkGeometry(C, o, add)
    local g, byId = C.g, C.byId
    local reach = max(o.window, 40)
    local triples, seen = {}, {}
    for _, n in ipairs(g.nodes) do
        if not C.stray[n.id] then
            for _, pid in ipairs(C.pred[n.id]) do
                for _, oid in ipairs(C.succ[n.id]) do
                    local key = n.id .. ":" .. min(pid, oid) .. ":" .. max(pid, oid)
                    if oid ~= pid and not seen[key] and not C.stray[pid] and not C.stray[oid] then
                        local p, q = byId[pid], byId[oid]
                        local t = turnAt(p, n, q)
                        if abs(t) <= o.maxTurn then
                            seen[key] = true
                            local back, sb = walk(C, n, p, "back", reach, o)
                            local fwd, sf = walk(C, n, q, "fwd", reach, o)
                            triples[#triples + 1] = { n = n, p = p, o = q, turn = t, back = back, sb = sb, fwd = fwd,
                                                      sf = sf }
                        end
                    end
                end
            end
        end
    end

    -- zig-zag and kinks first: they explain what is around them
    local zig, kinkAt = {}, {}
    for _, T in ipairs(triples) do
        local n, p, q = T.n, T.p, T.o
        local dn = offset(p, n, q)
        local pp, oo = T.back[2], T.fwd[2]
        local dp = pp and offset(pp, p, n)
        local dq = oo and offset(n, q, oo)
        local function against(d)
            return d == nil or (d * dn < 0 and abs(d) >= 0.25 * abs(dn))
        end
        if abs(dn) >= o.zigzagOffset and abs(T.turn) >= o.zigzagAngle and (dp or dq) and against(dp) and against(dq) then
            T.zig = abs(dn)
            zig[n.id] = true
        end
        if abs(T.turn) >= o.kinkAngle then
            local tp, tq = turnOnLane(n, T.back, 1, "back"), turnOnLane(n, T.fwd, 1, "fwd")
            local function curveOn(t) return t * T.turn > 0 and abs(t) > o.kinkSpread * abs(T.turn) end
            if not curveOn(tp) and not curveOn(tq) then
                T.kink = true
                kinkAt[n.id] = true
            end
        end
    end

    -- the nodes within the window (at least the neighbours)
    local function windowHas(T, set)
        if set[T.n.id] then return true end
        for _, side in ipairs({ { T.back, T.sb }, { T.fwd, T.sf } }) do
            local list, s = side[1], side[2]
            for k = 1, #list do
                if k > 1 and s[k] > o.window then break end
                if set[list[k].id] then return true end
            end
        end
        return false
    end

    for _, T in ipairs(triples) do
        local n = T.n
        if T.zig then
            add({ kind = "zigzag", severity = T.zig >= o.zigzagWarn and "warn" or "info", x = n.x, z = n.z,
                  nodes = { n.id }, value = T.zig, score = T.zig,
                  text = string.format("Punkt %d springt %s m zur Seite (Zickzack)", n.id, de(T.zig, 1)),
                  fix = string.format("Punkt %d auf die Linie seiner Nachbarn setzen oder löschen", n.id) })
        elseif T.kink and not (zig[T.p.id] or zig[T.o.id]) then
            local a = abs(T.turn)
            local leg = min(straightLeg(n, T.back, T.sb, "back", o), straightLeg(n, T.fwd, T.sf, "fwd", o))
            local r = leg / math.tan(rad(a) / 2)
            local text, fix
            if r < o.rigRadius then
                text = string.format("Knick %s° ohne Bogen – Platz nur für %s m Radius", de(a),
                        deBelow(r, o.rigRadius))
                fix = string.format("Ecke neu zeichnen: Bogen mit mind. %s m Radius, dafür die Strecke davor oder "
                        .. "danach verlegen", de(o.rigRadius))
            else
                text = string.format("Knick %s° ohne Bogen", de(a))
                fix = string.format("Ecke durch einen Bogen mit mind. %s m Radius ersetzen", de(o.rigRadius))
            end
            add({ kind = "kink", severity = r < o.tractorRadius and "error" or "warn", x = n.x, z = n.z,
                  nodes = { n.id }, value = a, score = a, text = text, fix = fix })
        elseif not windowHas(T, zig) and not windowHas(T, kinkAt) then
            local ax, az = pointAlong(n, T.back, T.sb, o.window)
            local bx, bz = pointAlong(n, T.fwd, T.sf, o.window)
            local r = circumradius(ax, az, n.x, n.z, bx, bz)
            if r < o.rigRadius then
                local text
                if r < o.tractorRadius then
                    text = string.format("Kurve mit %s m Radius – kein Traktor kommt herum (mind. %s m nötig)",
                            deBelow(r, o.tractorRadius), de(o.tractorRadius))
                else
                    text = string.format("Kurve mit %s m Radius – für Gespann mit Cargos %s m nötig",
                            deBelow(r, o.rigRadius), de(o.rigRadius))
                end
                add({ kind = "radius", severity = r < o.tractorRadius and "error" or "warn", x = n.x, z = n.z,
                      nodes = { n.id }, value = r, score = -r, text = text,
                      fix = string.format("Bogen weiter ziehen (mind. %s m Radius)", de(o.rigRadius)) })
            end
            -- 7. speed
            local vAD = adSpeed(abs(T.turn), o.maxSpeed)
            local vDrive = min(o.maxSpeed, sqrt(o.aLat * r) * 3.6)
            if vAD > o.fastFactor * vDrive then
                add({ kind = "speed", severity = "warn", x = n.x, z = n.z, nodes = { n.id }, value = vAD,
                      score = vAD / vDrive,
                      speedText = string.format("AutoDrive fährt hier bis %s km/h, die Kurve verträgt %s km/h",
                              de(vAD), de(vDrive)),
                      text = string.format("Zu schnell: AutoDrive fährt hier bis %s km/h, die Kurve (%s m Radius) "
                              .. "verträgt %s km/h", de(vAD), de(r), de(vDrive)),
                      fix = "Punkte in der Kurve weiter auseinander setzen (AutoDrive bremst nach dem Winkel von "
                              .. "Punkt zu Punkt) oder den Bogen weiter ziehen" })
            elseif vAD < o.crawlFactor * vDrive then
                add({ kind = "speed", sub = "slow", severity = "info", x = n.x, z = n.z, nodes = { n.id }, value = vAD,
                      score = vDrive / vAD,
                      text = string.format("Unnötig langsam: AutoDrive bremst auf %s km/h, die Kurve (%s m Radius) "
                              .. "verträgt %s km/h", de(vAD), r < 1000 and de(r) or "∞", de(vDrive)),
                      fix = "mehr Punkte in den Bogen setzen (kleinere Winkel von Punkt zu Punkt)" })
            end
        end
    end
end


---------------------------------------------------------------------------------------------------------------------
-- 3. point spacing
---------------------------------------------------------------------------------------------------------------------

local function checkSpacing(C, o, add)
    local g, byId = C.g, C.byId
    local seen = {}
    --- the least turn at b over its ways on (or in, back = true): 0 without any
    local function leastTurn(a, b, back)
        local best = 0
        local first = true
        for _, id in ipairs(back and C.pred[a.id] or C.succ[b.id]) do
            local q = byId[id]
            if q ~= a and q ~= b then
                local t = back and abs(turnAt(q, a, b)) or abs(turnAt(a, b, q))
                if first or t < best then best, first = t, false end
            end
        end
        return best
    end
    for _, a in ipairs(g.nodes) do
        for _, bid in ipairs(a.out) do
            local b = byId[bid]
            local key = min(a.id, bid) .. ":" .. max(a.id, bid)
            if b and b ~= a and not seen[key] and not C.stray[a.id] and not C.stray[bid] then
                seen[key] = true
                local l = dist(a, b)
                local mx, mz = (a.x + b.x) / 2, (a.z + b.z) / 2
                if l >= o.duplicateDistance and l < o.shortSegment then
                    add({ kind = "spacing", severity = "warn", x = mx, z = mz, nodes = { a.id, bid }, value = l,
                          score = o.shortSegment - l,
                          text = string.format("Punkte nur %s m auseinander (fast doppelt)", de(l, 2)),
                          fix = "einen der beiden Punkte löschen" })
                elseif l > o.longCurve then
                    local bend = max(leastTurn(a, b, true), leastTurn(a, b, false))
                    if bend >= o.curveAngle then
                        add({ kind = "spacing", severity = "warn", x = mx, z = mz, nodes = { a.id, bid }, value = l,
                              score = l, text = string.format("Punkte %s m auseinander in der Kurve – AutoDrive "
                                .. "fährt sie eckig", de(l)),
                              fix = "Zwischenpunkte setzen: in Kurven alle 3–6 m" })
                    elseif l > o.longStraight then
                        add({ kind = "spacing", severity = "info", x = mx, z = mz, nodes = { a.id, bid }, value = l,
                              score = l, text = string.format("Punkte %s m auseinander", de(l)),
                              fix = "Zwischenpunkte setzen" })
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- 4. the two directions of one road
---------------------------------------------------------------------------------------------------------------------

local function checkLaneGap(C, o, add)
    local g, byId = C.g, C.byId
    local nodes = g.nodes
    local index = {}
    for i, n in ipairs(nodes) do index[n.id] = i end
    -- the one-way links (not both ways, not backwards) and each node's ones in and out
    local segs = {}
    local oneIn, oneOut = {}, {}
    for _, a in ipairs(nodes) do
        for _, bid in ipairs(C.succ[a.id]) do
            local b = byId[bid]
            if not contains(a.incoming, bid) and not C.stray[a.id] and not C.stray[bid] then
                segs[#segs + 1] = { a = a, b = b }
                oneOut[a.id] = (oneOut[a.id] or 0) + 1
                oneIn[bid] = (oneIn[bid] or 0) + 1
            end
        end
    end
    -- lanes: one-way links through nodes with exactly one in and one out
    local find, union = newUnion(#nodes)
    local laneNext = {}
    for _, s in ipairs(segs) do
        if oneOut[s.a.id] == 1 and oneIn[s.b.id] == 1 then
            union(index[s.a.id], index[s.b.id])
            laneNext[s.a.id] = s.b
        end
    end
    local laneOf = function(id) return find(index[id]) end
    -- each node's position along its lane (m from its first node)
    local along = {}
    local hasPrev = {}
    for _, b in pairs(laneNext) do hasPrev[b.id] = true end
    local function run(start)
        local s, cur = 0, start
        while cur and along[cur.id] == nil do
            along[cur.id] = s
            local nx = laneNext[cur.id]
            if nx then s = s + dist(cur, nx) end
            cur = nx
        end
    end
    for _, n in ipairs(nodes) do
        if (oneIn[n.id] or oneOut[n.id]) and not hasPrev[n.id] then run(n) end
    end
    for _, n in ipairs(nodes) do
        if (oneIn[n.id] or oneOut[n.id]) and along[n.id] == nil then run(n) end      -- rings
    end
    -- the segments in a grid
    local cell = 16
    local grid = {}
    for i, s in ipairs(segs) do
        for cx = floor(min(s.a.x, s.b.x) / cell), floor(max(s.a.x, s.b.x) / cell) do
            for cz = floor(min(s.a.z, s.b.z) / cell), floor(max(s.a.z, s.b.z) / cell) do
                local k = cx * 1000003 + cz
                grid[k] = grid[k] or {}
                table.insert(grid[k], i)
            end
        end
    end
    local cosPar = math.cos(rad(o.laneParallel))
    -- the samples: every node of a one-way lane, its gap to the nearest lane running the other way
    local groups = {}
    for _, n in ipairs(nodes) do
        if oneIn[n.id] or oneOut[n.id] then
            local ux, uz = 0, 0
            for _, pid in ipairs(C.pred[n.id]) do
                local p = byId[pid]
                if not contains(n.out, pid) then
                    local l = dist(p, n)
                    if l > 0 then ux, uz = ux + (n.x - p.x) / l, uz + (n.z - p.z) / l end
                end
            end
            for _, qid in ipairs(C.succ[n.id]) do
                local q = byId[qid]
                if not contains(n.incoming, qid) then
                    local l = dist(n, q)
                    if l > 0 then ux, uz = ux + (q.x - n.x) / l, uz + (q.z - n.z) / l end
                end
            end
            local ul = sqrt(ux * ux + uz * uz)
            if ul > 0.5 then
                ux, uz = ux / ul, uz / ul
                local best, bestSeg, bestFx, bestFz = o.laneMax, nil, nil, nil
                local r = o.laneMax
                local done = {}
                for cx = floor((n.x - r) / cell), floor((n.x + r) / cell) do
                    for cz = floor((n.z - r) / cell), floor((n.z + r) / cell) do
                        for _, i in ipairs(grid[cx * 1000003 + cz] or {}) do
                            local s = segs[i]
                            if not done[i] and s.a ~= n and s.b ~= n then
                                done[i] = true
                                local dx, dz = s.b.x - s.a.x, s.b.z - s.a.z
                                local l = sqrt(dx * dx + dz * dz)
                                if l > 0 and (dx * ux + dz * uz) / l <= -cosPar then
                                    local t = ((n.x - s.a.x) * dx + (n.z - s.a.z) * dz) / (l * l)
                                    if t >= -0.02 and t <= 1.02 then
                                        local fx, fz = s.a.x + dx * t, s.a.z + dz * t
                                        local d = sqrt((n.x - fx) ^ 2 + (n.z - fz) ^ 2)
                                        if d >= o.laneMin and d < best then
                                            best, bestSeg, bestFx, bestFz = d, s, fx, fz
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
                if bestSeg then
                    local lane, other = laneOf(n.id), laneOf(bestSeg.b.id)
                    local key = lane .. ":" .. other
                    groups[key] = groups[key] or {}
                    table.insert(groups[key], { n = n, gap = best, s = along[n.id] or 0, mx = (n.x + bestFx) / 2,
                                                mz = (n.z + bestFz) / 2 })
                end
            end
        end
    end
    local tol = o.laneTolerance
    for _, list in pairs(groups) do
        if #list >= o.laneSamples then
            local gaps = {}
            for i, smp in ipairs(list) do gaps[i] = smp.gap end
            table.sort(gaps)
            local median = #gaps % 2 == 1 and gaps[(#gaps + 1) / 2] or (gaps[#gaps / 2] + gaps[#gaps / 2 + 1]) / 2
            table.sort(list, function(a, b) return a.s < b.s end)
            for i, smp in ipairs(list) do
                local dev = abs(smp.gap - median)
                -- the largest change within laneStep m before it
                local step, from, over = 0, nil, nil
                for j = i - 1, 1, -1 do
                    local q = list[j]
                    if smp.s - q.s > o.laneStep then break end
                    local c = abs(smp.gap - q.gap)
                    if c > step then step, from, over = c, q.gap, smp.s - q.s end
                end
                if dev > tol then
                    add({ kind = "laneGap", severity = "warn", x = smp.mx, z = smp.mz, nodes = { smp.n.id },
                          value = smp.gap, score = dev,
                          text = string.format("Abstand zur Gegenrichtung %s m statt sonst %s m", de(smp.gap, 1),
                                  de(median, 1)),
                          fix = "diese Spur auf den üblichen Abstand zur Gegenrichtung verlegen" })
                elseif step > tol then
                    add({ kind = "laneGap", severity = "warn", x = smp.mx, z = smp.mz, nodes = { smp.n.id },
                          value = smp.gap, score = step,
                          text = string.format("Abstand zur Gegenrichtung springt von %s auf %s m (auf %s m)",
                                  de(from, 1),
                                  de(smp.gap, 1), de(over)),
                          fix = "die Spuren hier parallel führen, den Übergang über mind. 30 m strecken" })
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- 6. reachability by AutoDrive's own turn rule
---------------------------------------------------------------------------------------------------------------------

--- AutoDrive's ways on from n coming from p (prepareWayPoints, as ADNetwork.route uses them): every out when p is not
--- among n's incoming; else the turns up to maxTurn, sharper ones only onto or off a reverse connection. Also the
--- refused ones: { id, angle }
local function transit(C, n, p, o)
    if p == nil or #n.incoming == 0 or not C.incomingSet[n.id][p.id] then
        return n.out, {}
    end
    local ok, refused = {}, {}
    for _, oid in ipairs(n.out) do
        local q = C.byId[oid]
        if q then
            local angle = angleBetween(q.x - n.x, q.z - n.z, n.x - p.x, n.z - p.z)
            if angle <= o.maxTurn then
                ok[#ok + 1] = oid
            else
                local reverseStart = not C.incomingSet[oid][n.id]
                local reverseEnd = C.incomingSet[oid][n.id] and not C.incomingSet[n.id][p.id]
                if reverseStart or reverseEnd then ok[#ok + 1] = oid else refused[#refused + 1] = { oid, angle } end
            end
        end
    end
    return ok, refused
end

--- the strongly connected parts of a graph of states 1..n with successor lists (iterative Tarjan): comp[i]
local function scc(n, succ)
    local index, low, onStack, comp = {}, {}, {}, {}
    local stack, nextIndex, nComp = {}, 0, 0
    for root = 1, n do
        if index[root] == nil then
            local work = { { root, 1 } }
            nextIndex = nextIndex + 1
            index[root], low[root] = nextIndex, nextIndex
            stack[#stack + 1] = root
            onStack[root] = true
            while #work > 0 do
                local top = work[#work]
                local v, k = top[1], top[2]
                local list = succ[v]
                if k <= #list then
                    top[2] = k + 1
                    local w = list[k]
                    if index[w] == nil then
                        nextIndex = nextIndex + 1
                        index[w], low[w] = nextIndex, nextIndex
                        stack[#stack + 1] = w
                        onStack[w] = true
                        work[#work + 1] = { w, 1 }
                    elseif onStack[w] then
                        low[v] = min(low[v], index[w])
                    end
                else
                    work[#work] = nil
                    if #work > 0 then
                        local u = work[#work][1]
                        low[u] = min(low[u], low[v])
                    end
                    if low[v] == index[v] then
                        nComp = nComp + 1
                        while true do
                            local w = stack[#stack]
                            stack[#stack] = nil
                            onStack[w] = nil
                            comp[w] = nComp
                            if w == v then break end
                        end
                    end
                end
            end
        end
    end
    return comp, nComp
end

local function bfs(starts, succ)
    local seen, queue, head = {}, {}, 1
    for _, s in ipairs(starts) do
        if not seen[s] then seen[s] = true; queue[#queue + 1] = s end
    end
    while queue[head] do
        local v = queue[head]
        head = head + 1
        for _, w in ipairs(succ[v]) do
            if not seen[w] then seen[w] = true; queue[#queue + 1] = w end
        end
    end
    return seen
end

local function checkReach(C, o, add)
    local g, byId = C.g, C.byId
    -- the states: every link a -> b (backwards ones too), as AutoDrive's route search walks them
    local from, to, edgeOf = {}, {}, {}
    local outEdges, inEdges = {}, {}
    for _, n in ipairs(g.nodes) do outEdges[n.id], inEdges[n.id], edgeOf[n.id] = {}, {}, {} end
    for _, a in ipairs(g.nodes) do
        for _, bid in ipairs(a.out) do
            if byId[bid] and bid ~= a.id and edgeOf[a.id][bid] == nil then
                local e = #from + 1
                from[e], to[e] = a, byId[bid]
                edgeOf[a.id][bid] = e
                table.insert(outEdges[a.id], e)
                table.insert(inEdges[bid], e)
            end
        end
    end
    local nE = #from
    if nE == 0 then return end
    -- succ: the turns AutoDrive takes; refusedS: the ones it refuses { f, angle }
    local succ, predS, refusedS = {}, {}, {}
    for e = 1, nE do succ[e], predS[e], refusedS[e] = {}, {}, {} end
    for e = 1, nE do
        local ok, refused = transit(C, to[e], from[e], o)
        for _, oid in ipairs(ok) do
            local f = edgeOf[to[e].id][oid]
            if f then
                table.insert(succ[e], f)
                table.insert(predS[f], e)
            end
        end
        for _, r in ipairs(refused) do
            local f = edgeOf[to[e].id][r[1]]
            if f then table.insert(refusedS[e], { f, r[2] }) end
        end
    end
    -- the main part: the largest strongly connected one
    local comp, nComp = scc(nE, succ)
    local sizes = {}
    for e = 1, nE do sizes[comp[e]] = (sizes[comp[e]] or 0) + 1 end
    local mainComp, mainSize = nil, 0
    for c = 1, nComp do
        if sizes[c] > mainSize then mainComp, mainSize = c, sizes[c] end
    end
    local main = {}
    for e = 1, nE do
        if comp[e] == mainComp then main[#main + 1] = e end
    end
    local F = bfs(main, succ)        -- reached from the main part
    local B = bfs(main, predS)       -- leads back to it

    --- the way from the states `starts` to a state for which isGoal(e) holds with the fewest turns AutoDrive refuses
    --- (0-1 search): { turns = { {node, to, angle} }, states = { e } }, nil when there is none even with them
    local function cheapest(starts, isGoal)
        local level, cost, parent, how = {}, {}, {}, {}
        for _, s in ipairs(starts) do
            if cost[s] == nil then cost[s] = 0; level[#level + 1] = s end
        end
        local k = 0
        while #level > 0 do
            local nextLevel = {}
            local head = 1
            while level[head] do
                local e = level[head]
                head = head + 1
                if cost[e] == k then
                    if isGoal(e) then
                        local turns, states = {}, {}
                        local x = e
                        while x do
                            states[#states + 1] = x
                            if how[x] then
                                table.insert(turns, 1, { node = to[parent[x]].id, to = to[x].id, angle = how[x] })
                            end
                            x = parent[x]
                        end
                        return { turns = turns, states = states }
                    end
                    for _, f in ipairs(succ[e]) do
                        if cost[f] == nil or cost[f] > k then
                            cost[f], parent[f], how[f] = k, e, nil
                            level[#level + 1] = f
                        end
                    end
                    for _, r in ipairs(refusedS[e]) do
                        local f = r[1]
                        if cost[f] == nil or cost[f] > k + 1 then
                            cost[f], parent[f], how[f] = k + 1, e, r[2]
                            nextLevel[#nextLevel + 1] = f
                        end
                    end
                end
            end
            level = nextLevel
            k = k + 1
        end
        return nil
    end
    --- "zu scharfe Abbiegung bei 8995 (105° nach 9032)", several: "zu scharfe Abbiegungen bei ... , bei ..."
    local function turnsText(turns)
        local parts = {}
        for i, r in ipairs(turns) do
            if i > 3 then parts[#parts + 1] = "…"; break end
            parts[#parts + 1] = string.format("bei %d (%s° nach %d)", r.node, de(r.angle), r.to)
        end
        return (#turns > 1 and "zu scharfe Abbiegungen " or "zu scharfe Abbiegung ") .. table.concat(parts, ", ")
    end
    local MAX_TEXT = string.format(" – AutoDrive nimmt höchstens %s°", de(o.maxTurn))
    --- a dead end among the targets of `set`
    local function deadEnd(set)
        for e in pairs(set) do
            if #outEdges[to[e].id] == 0 then return to[e].id end
        end
        return nil
    end
    local function nodeList(set, ends, extra)
        local ids, have = {}, {}
        for _, id in ipairs(extra or {}) do
            if not have[id] then have[id] = true; ids[#ids + 1] = id end
        end
        for e in pairs(set) do
            local id = ends == "to" and to[e].id or from[e].id
            if not have[id] then have[id] = true; ids[#ids + 1] = id end
        end
        return ids
    end
    local function isMain(e) return F[e] and B[e] end
    local mainList = {}
    for e = 1, nE do
        if F[e] then mainList[#mainList + 1] = e end
    end
    local SHARP_FIX = "Abbiegung als Bogen zeichnen: höchstens " .. de(o.maxTurn) .. "° von Punkt zu Punkt"

    -- the groups of states outside the main part: trapped (F, not B), never reached (B, not F), cut off (neither)
    local find, union = newUnion(nE)
    local class = {}
    for e = 1, nE do
        class[e] = isMain(e) and "main" or F[e] and "trap" or B[e] and "unreached" or "apart"
    end
    for e = 1, nE do
        if class[e] ~= "main" then
            for _, f in ipairs(succ[e]) do
                if class[f] == class[e] then union(e, f) end
            end
        end
    end
    local groups = {}
    for e = 1, nE do
        if class[e] ~= "main" then
            local r = find(e)
            groups[r] = groups[r] or { class = class[e], set = {} }
            groups[r].set[e] = true
        end
    end
    local covered = {}       -- nodes told about already

    -- the markers
    for _, m in ipairs(g.markers or {}) do
        local n = byId[m.id]
        if n and not C.stray[n.id] then
            local canLeave, reached = false, false
            for _, e in ipairs(outEdges[n.id]) do
                if B[e] then canLeave = true end
            end
            for _, e in ipairs(inEdges[n.id]) do
                if F[e] then reached = true end
            end
            if not canLeave or not reached then
                local region, reasons, fixes = {}, {}, {}
                local function addStates(states)
                    for _, e in ipairs(states) do
                        if not isMain(e) then region[e] = true end
                    end
                end
                if not reached then
                    local isIn = {}
                    for _, e in ipairs(inEdges[n.id]) do isIn[e] = true end
                    local back = bfs(inEdges[n.id], predS)
                    for e in pairs(back) do if not F[e] then region[e] = true end end
                    local way = #inEdges[n.id] > 0 and cheapest(mainList, function(e) return isIn[e] end)
                    if #inEdges[n.id] == 0 then
                        reasons[#reasons + 1] = "nicht erreichbar (nichts führt hierher)"
                        fixes[#fixes + 1] = "eine Zufahrt anschließen"
                    elseif way then
                        addStates(way.states)
                        reasons[#reasons + 1] = "nicht erreichbar, " .. turnsText(way.turns)
                        fixes[#fixes + 1] = SHARP_FIX
                    else
                        reasons[#reasons + 1] = "nicht erreichbar (kein Weg aus dem Netz hierher)"
                        fixes[#fixes + 1] = "eine Zufahrt anschließen"
                    end
                end
                if not canLeave then
                    local fwd = bfs(outEdges[n.id], succ)
                    for e in pairs(fwd) do if not B[e] then region[e] = true end end
                    for _, e in ipairs(inEdges[n.id]) do
                        if class[e] == "trap" then
                            for f in pairs(groups[find(e)].set) do region[f] = true end
                        end
                    end
                    local way = #outEdges[n.id] > 0 and cheapest(outEdges[n.id], function(e) return B[e] end)
                    local dead = deadEnd(fwd)
                    if #outEdges[n.id] == 0 then
                        reasons[#reasons + 1] = "kein Weg hinaus (keine Verbindung ab dem Ziel)"
                        fixes[#fixes + 1] = "vom Ziel eine Ausfahrt zurück ins Netz ziehen"
                    elseif way then
                        addStates(way.states)
                        reasons[#reasons + 1] = "kein Weg hinaus, " .. turnsText(way.turns)
                        fixes[#fixes + 1] = SHARP_FIX
                    elseif dead then
                        reasons[#reasons + 1] = string.format("kein Weg hinaus (Sackgasse bei %d)", dead)
                        fixes[#fixes + 1] = "die Sackgasse ans Netz anschließen"
                    else
                        reasons[#reasons + 1] = "kein Weg hinaus"
                        fixes[#fixes + 1] = "eine Ausfahrt zurück ins Netz ziehen"
                    end
                end
                local ids = nodeList(region, "to", { n.id })
                for _, id in ipairs(ids) do covered[id] = true end
                local fixSet, fixList = {}, {}
                for _, x in ipairs(fixes) do
                    if not fixSet[x] then fixSet[x] = true; fixList[#fixList + 1] = x end
                end
                add({ kind = "reach", severity = "error", x = n.x, z = n.z, nodes = ids, value = #ids,
                      sub = "marker", score = 10,
                      text = string.format("Ziel „%s“: %s", m.name, table.concat(reasons, "; "))
                              .. (fixSet[SHARP_FIX] and MAX_TEXT or ""),
                      fix = table.concat(fixList, "; ") })
            end
        end
    end

    -- traps and parts without a marker
    local list = {}
    for r, grp in pairs(groups) do list[#list + 1] = { r = r, grp = grp } end
    table.sort(list, function(a, b) return a.r < b.r end)
    for _, item in ipairs(list) do
        local grp = item.grp
        local ends = grp.class == "unreached" and "from" or "to"
        local ids = nodeList(grp.set, ends)
        local skip = false
        for _, id in ipairs(ids) do
            if covered[id] or C.stray[id] then skip = true; break end
        end
        if not skip and #ids > 0 then
            for _, id in ipairs(ids) do covered[id] = true end
            local at = byId[ids[1]]
            local text, severity, fix
            local states = {}
            for e in pairs(grp.set) do states[#states + 1] = e end
            table.sort(states)
            if grp.class == "trap" then
                local dead = deadEnd(grp.set)
                local way = cheapest(states, function(e) return B[e] end)
                severity = "warn"
                if dead then
                    at = byId[dead]
                    text = string.format("Sackgasse: der Weg endet bei %d", dead)
                    fix = "ans Netz anschließen oder löschen"
                elseif way then
                    at = byId[way.turns[1].node]
                    text = "Falle, kein Weg zurück: " .. turnsText(way.turns) .. MAX_TEXT
                    fix = SHARP_FIX
                else
                    text = "Falle: kein Weg zurück ins Netz"
                    fix = "eine Verbindung zurück ins Netz ziehen"
                end
            elseif grp.class == "unreached" then
                severity = "info"
                -- its first node: one nothing in the group leads to
                for _, e in ipairs(states) do
                    local head = true
                    for _, p in ipairs(predS[e]) do
                        if grp.set[p] then head = false; break end
                    end
                    if head then at = from[e]; break end
                end
                local way = cheapest(mainList, function(e) return grp.set[e] end)
                text = string.format("Wird nie befahren: von nirgends erreichbar (%s)", points(#ids))
                if way then
                    text = text .. ", " .. turnsText(way.turns) .. MAX_TEXT
                    fix = SHARP_FIX .. ", oder löschen, wenn unnötig"
                else
                    fix = "eine Zufahrt anschließen oder löschen"
                end
            else
                severity = "info"
                text = string.format("Teilnetz ohne Verbindung zum übrigen Netz (%s)", points(#ids))
                fix = "anschließen oder löschen"
            end
            add({ kind = "reach", severity = severity, x = at.x, z = at.z, nodes = ids, value = #ids, score = #ids,
                  text = text, fix = fix })
        end
    end
    -- points without any link
    for _, n in ipairs(g.nodes) do
        if #n.out == 0 and #n.incoming == 0 and not C.stray[n.id] and not covered[n.id] and not C.markerAt[n.id] then
            if #inEdges[n.id] == 0 then
                add({ kind = "reach", severity = "info", x = n.x, z = n.z, nodes = { n.id }, value = 1, score = 1,
                      text = string.format("Punkt %d ohne jede Verbindung", n.id), fix = "löschen" })
            end
        end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- merging and the result
---------------------------------------------------------------------------------------------------------------------

local function worse(a, b)
    local ra, rb = a.rank or RANK[a.severity], b.rank or RANK[b.severity]
    if ra ~= rb then return ra > rb end
    return (a.score or 0) > (b.score or 0)
end

--- the geometry findings on the map's own roads (every node of the traffic system, flag 2): a hint of kind "map",
--- ranked by what it was (a tight corner first)
local function toMap(C, raw)
    for _, f in ipairs(raw) do
        if GEOMETRY[f.kind] then
            local all = true
            for _, id in ipairs(f.nodes) do
                if not isMapNode(C.byId[id]) then all = false; break end
            end
            if all then
                f.rank = RANK[f.severity] + (f.kind == "radius" and 0.5 or 0)
                if f.kind == "radius" then
                    f.detail = string.format("enge Abbiegung mit %s m Radius",
                            f.value < 6 and deBelow(f.value, 6) or de(f.value))
                else
                    f.detail = f.text
                end
                f.origKind, f.kind, f.sub, f.severity = f.kind, "map", nil, "info"
            end
        end
    end
end

--- a too fast curve where a tight corner or a kink is told already: part of that finding (a needlessly slow one there
--- is dropped)
local function foldSpeed(C, findings, o)
    local hosts, at = {}, {}
    for _, f in ipairs(findings) do
        if f.kind == "radius" or f.kind == "kink" then
            hosts[#hosts + 1] = f
            for _, id in ipairs(f.nodes) do at[id] = f end
        end
    end
    local out = {}
    for _, f in ipairs(findings) do
        local host
        if f.kind == "speed" then
            for _, id in ipairs(f.nodes) do
                host = host or at[id]
                local n = C.byId[id]
                for _, list in ipairs({ n.out, n.incoming }) do
                    for _, b in ipairs(list) do host = host or at[b] end
                end
            end
            if host == nil then
                for _, h in ipairs(hosts) do
                    if (h.x - f.x) ^ 2 + (h.z - f.z) ^ 2 <= MERGE.speed.dist ^ 2 then host = h; break end
                end
            end
        end
        if host then
            -- too fast: told with the corner; needlessly slow beside a tight corner: no wonder, dropped
            if f.sub == nil and not host.speedDone then
                host.text = host.text .. "; " .. f.speedText
                host.fix = host.fix .. "; " .. f.fix
                host.speedDone = true
            end
        else
            out[#out + 1] = f
        end
    end
    return out
end

local function merge(C, raw)
    local out = {}
    local byKey = {}
    for _, f in ipairs(raw) do
        local key = f.kind .. (f.sub or "")
        byKey[key] = byKey[key] or {}
        table.insert(byKey[key], f)
    end
    local keys = {}
    for k in pairs(byKey) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local list = byKey[key]
        local how = MERGE[key]
        if how == nil then how = MERGE[list[1].kind] end
        if not how then
            for _, f in ipairs(list) do out[#out + 1] = f end
        else
            local find, union = newUnion(#list)
            local at = {}
            for i, f in ipairs(list) do
                for _, id in ipairs(f.nodes) do
                    at[id] = at[id] or {}
                    table.insert(at[id], i)
                end
            end
            for i, f in ipairs(list) do
                for _, id in ipairs(f.nodes) do
                    for _, j in ipairs(at[id]) do union(i, j) end
                    if how.adj then
                        local n = C.byId[id]
                        for _, nl in ipairs({ n.out, n.incoming }) do
                            for _, b in ipairs(nl) do
                                for _, j in ipairs(at[b] or {}) do union(i, j) end
                            end
                        end
                    end
                end
            end
            if how.dist > 0 then
                local grid = pointGrid(how.dist)
                for i, f in ipairs(list) do
                    grid.each(f.x, f.z, how.dist, function(j) union(i, j) end)
                    grid.add(i, f.x, f.z)
                end
            end
            local groups, order = {}, {}
            for i, f in ipairs(list) do
                local r = find(i)
                if groups[r] == nil then groups[r] = {}; order[#order + 1] = r end
                table.insert(groups[r], f)
            end
            for _, r in ipairs(order) do
                local grp = groups[r]
                local best = grp[1]
                local ids, have = {}, {}
                for _, f in ipairs(grp) do
                    if worse(f, best) then best = f end
                    for _, id in ipairs(f.nodes) do
                        if not have[id] then have[id] = true; ids[#ids + 1] = id end
                    end
                end
                table.sort(ids)
                local m = {}
                for k, v in pairs(best) do m[k] = v end
                m.nodes = ids
                if m.kind == "map" then
                    m.text = "Straße der Karte (Verkehrssystem): " .. best.detail
                    if #grp > 1 then m.text = m.text .. " (und weitere Stellen hier)" end
                    m.fix = "nichts zu tun: so gibt die Karte ihre Straße vor (nur nachbessern, wenn Gespanne hier "
                            .. "hängen bleiben)"
                end
                out[#out + 1] = m
            end
        end
    end
    return out
end

--- the check: { findings, summary }
function ADCheck.check(g, opts)
    local o = {}
    for k, v in pairs(ADCheck.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    local C = prepare(g)
    local raw = {}
    local function add(f) raw[#raw + 1] = f end
    checkData(C, o, add)
    checkStrays(C, o, add)
    checkGeometry(C, o, add)
    checkSpacing(C, o, add)
    checkLaneGap(C, o, add)
    checkReach(C, o, add)
    toMap(C, raw)
    local findings = foldSpeed(C, merge(C, raw), o)
    local kindRank = {}
    for i, k in ipairs(KIND_ORDER) do kindRank[k] = i end
    table.sort(findings, function(a, b)
        if RANK[a.severity] ~= RANK[b.severity] then return RANK[a.severity] > RANK[b.severity] end
        if a.kind ~= b.kind then return (kindRank[a.kind] or 99) < (kindRank[b.kind] or 99) end
        if (a.score or 0) ~= (b.score or 0) then return (a.score or 0) > (b.score or 0) end
        return a.nodes[1] < b.nodes[1]
    end)
    local summary = {}
    for i, f in ipairs(findings) do
        local s = summary[f.kind] or { count = 0, errors = 0, warns = 0, infos = 0 }
        s.count = s.count + 1
        if f.severity == "error" then s.errors = s.errors + 1
        elseif f.severity == "warn" then s.warns = s.warns + 1
        else s.infos = s.infos + 1 end
        summary[f.kind] = s
        findings[i] = { kind = f.kind, severity = f.severity, x = f.x, z = f.z, nodes = f.nodes, text = f.text,
                        fix = f.fix, value = f.value }
    end
    return { findings = findings, summary = summary }
end

return ADCheck
