--[[
drive-lab - traffic.Junctions (the mod side: right of way on the road network, lesson 3)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

features/right_of_way.feature; tests/test_right_of_way.lua describes it. Decided by the user 2026-12-08 and
2026-12-10. The network's side (junction areas, their approaches with rank and stop line, the paths through them, the
priority between two paths, the conflict box of two paths) is worked out once at load (network.ADNetwork
junctionAreas); this is the vehicles' side, called from traffic.Traffic.

A vehicle on the network knows its route (AutoDrive node ids). When it is added, each route node gets its s on the
vehicle's way, and every junction area the route passes becomes a passage: { area, approach, path, entryS, exitS,
stopS (nil: its approach has priority), safeS }. The vehicle is present in the area until its rear has left it.

Rule D, "free to the safe point" (the user's idea; nothing is reserved): at its stop line a vehicle goes only if
  (a) no one with priority reaches its conflict point before it is through, with rule A's gap (and 1 m), and
  (b) at its safe point (beyond the area's exit; on a ring, beyond the ring's exit) there is room for its whole
      length + 5 m (no one standing there, or about to stand: see `stands`).
  Chained areas (the user's choice B, 2026-12-10, "don't block the box"): that place to stop must not be inside the
  next junction area (it must end before the next area's stop line); where it is, (a) must hold for the next area too,
  and so on to a place to stop, and (b) for the whole way from the first safe point to that place. It then goes
  committed to all of them (their lines are no places to wait); the others count it as committed there.
  A vehicle that starts inside an area, or between a stop line and its area, has its line where its front stands.
  Its line on its own course (ownLine, when it first comes to it): the area's line lies on AutoDrive's line; where its
  course leaves that (a corner rounded at the start beside a marker, a corner cut) its corridor may come nearer to
  the others' lanes. Where rule A's standstill gap from its front at the line to the others' lanes does not fit, the
  line is moved back until it does.
It is checked within 2 x rule A's gap + junctionLook m of the line, every time the vehicle is checked. While the
answer is no, the vehicle's limit is its stop line (its front stops there). Once it cannot stop comfortably before
the line any more (comfortDecel), it is committed and goes.

Who counts for a vehicle at its line (the held-up rule: whoever waits at its own stop line is no reason to wait):
  - one that goes or is committed: always;
  - one on an approach with priority (no line, e.g. the ring): always;
  - one still approaching its line: only if it goes first by the network's priority (pathPriority), or, where the
    network leaves it open (0), if it arrives first;
  - one waiting at its line, or held up by the one ahead of it before its line: never;
  - one stuck behind me (I am ahead on its way, or the queue it is in ends at me or at one waiting for me): never.
Whoever has waited long gets priority (the user, 2026-12-10): one that has waited at its line longer than longWait s
counts for every one that has not entered yet, as if it had the higher rank and were in the box already (no time
check: they wait until it has gone); they do not count for it, unless they cannot stop before their line any more.
One on an approach with priority (no line; not the ring) stops where its line would be (yieldToLong). Of several long
waiters the one waiting longest goes first (a strict order: no circle); one waiting for room beyond the area has no
priority over another long waiter (one standing in its place may wait for that one). Whoever is inside (committed,
going, in the ring) still counts: only new entries yield.
One standing past where the area's line would be (it started at a marker there: its line is where its front is) has
the others' lanes nearer to its front than rule A's gap: one coming along through that gap waits at its own line for
it as for one inside the area (inFrontGap), so it goes first.
The checks run in vehicle order within a frame, so a circle of right-before-left breaks: the first one goes, the
others then see it going.

The time check for a counted one o, in their conflict box (on my path a0..a1, on o's path b0..b1):
  - o's rear past the box (shared: past its end): o is through, no matter;
  - o's front in the box: wait;
  - else, me accelerating from my speed to my driver's speed (no faster than the path's curves allow), o
    accelerating to its driver's speed: o's front plus rule A's gap plus 1 m must not come past my obstacle position
    on o's way before I am through. Crossing: my obstacle is the box's start on o's way, I am through when my rear
    is past the box's end. Shared (both go on into the same lane): my obstacle is the box's start, then my rear as
    it moves along the shared lane, until my rear is past the box's start and I am as fast as o.
]]

local AD = require("network.ADNetwork")
local Thinking = require("team.Thinking")

local Junctions = {}

Junctions.DEFAULTS = {
    junctionLook = 10,      -- m beyond 2 x rule A's gap before the line where the check starts
    comfortDecel = 1.5,     -- m/s^2: braking harder than this for the line, it is committed
    standing = 0.3,         -- m/s: slower counts as standing (the safe point)
    timeStep = 0.25,        -- s between the moments of the shared check
    gapExtra = 1,           -- m on top of rule A's gap
    accelFactor = 0.8,      -- of its acceleration a vehicle is assumed to have through the junction
    arriveWithin = 10,      -- m before the line: there it has arrived (first come)
    wideOff = 1.0,          -- m its course may be off the area's path before it counts as wide (whole paths conflict)
    soonLine = 25,          -- m: one this close before a line it is not yet free to pass may stop there (room check)
    roomReach = 20,         -- m: a vehicle whose position is farther than this (and half the corridor) from a stretch
                            -- of the way is not in it (the quick look before the outline test of the room check)
    longWait = 60,          -- s at its line: then it goes before those that have not entered yet (the user,
                            -- 2026-12-10); false: no such priority
    otherHalf = 1.65,       -- m: half the body of the widest other vehicle on a lane (the chopper, 3.3 m; its line on
                            -- its own course)
    ownLineBack = 15,       -- m: its line on its own course at most this far before the area's line
    log = true,             -- keep each passage's times (for the lab)
}

local abs, max, min, sqrt, huge, floor = math.abs, math.max, math.min, math.sqrt, math.huge, math.floor
local KEY = AD.KEY

local function requiredGap(v, d, P)
    v = abs(v)
    return P.standstillGap + v * P.reactionTime + v * v / (2 * d)
end

--- distance and speed after t s, from v0 accelerating with a up to vmax
local function motion(t, v0, a, vmax)
    if v0 >= vmax or a <= 0 then return v0 * t, v0 end
    local t1 = (vmax - v0) / a
    if t <= t1 then return v0 * t + 0.5 * a * t * t, v0 + a * t end
    return v0 * t1 + 0.5 * a * t1 * t1 + vmax * (t - t1), vmax
end

--- the time to drive d m, from v0 accelerating with a up to vmax
local function timeTo(d, v0, a, vmax)
    if d <= 0 then return 0 end
    if v0 >= vmax or a <= 0 then return d / max(v0, 0.1) end
    local t1 = (vmax - v0) / a
    local d1 = v0 * t1 + 0.5 * a * t1 * t1
    if d <= d1 then return (-v0 + sqrt(v0 * v0 + 2 * a * d)) / a end
    return t1 + (d - d1) / vmax
end

--- the sharpest curvature of a path (with its approach's chain): from the turn at each node
local function pathCurvature(path)
    if path.kmax then return path.kmax end
    local pts = path.poly
    local k = 0
    local step = 4                       -- points (2 m) each way: the turn over 4 m
    for i = 1 + step, #pts - step do
        local a, b, c = pts[i - step], pts[i], pts[i + step]
        local ax, az, bx, bz = b[1] - a[1], b[2] - a[2], c[1] - b[1], c[2] - b[2]
        local la, lb = sqrt(ax * ax + az * az), sqrt(bx * bx + bz * bz)
        if la > 1e-9 and lb > 1e-9 then
            local turn = math.atan2(abs(ax * bz - az * bx), ax * bx + az * bz)
            k = max(k, turn / ((la + lb) / 2))
        end
    end
    path.kmax = k
    return k
end

---------------------------------------------------------------------------------------------------------------------
-- setup

--- each route node's s on the vehicle's way (the way runs through them: its course was drawn through them)
local function routeS(run, g, nodes, tick)
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local out = {}
    local k = 1
    for i, id in ipairs(nodes) do
        local nd = g.byId[id]
        local bestD, bestS, bestK = huge, nil, k
        for j = k, n - 1 do
            local ax, az = xs[j], zs[j]
            local dx, dz = xs[j + 1] - ax, zs[j + 1] - az
            local l2 = dx * dx + dz * dz
            local u = 0
            if l2 > 1e-12 then
                u = ((nd.x - ax) * dx + (nd.z - az) * dz) / l2
                if u < 0 then u = 0 elseif u > 1 then u = 1 end
            end
            local ex, ez = ax + dx * u - nd.x, az + dz * u - nd.z
            local d = ex * ex + ez * ez
            if d < bestD then
                bestD, bestS, bestK = d, ss[j] + (ss[j + 1] - ss[j]) * u, j
            end
            if tick then tick() end
            if bestD < 1 and ss[j] > bestS + 20 then break end
        end
        out[i] = bestS
        k = bestK
    end
    return out
end

Junctions.routeS = routeS

--- a passage among those of a route
local function wideKey(P)
    local e = P.area.approaches[P.approach].edge
    return (e[1] * KEY + e[2]) * (P.startsInside and -1 or 1)
end

Junctions.wideKey = wideKey

--- is the vehicle wide in this passage: its course (its run from the entry to the exit) more than wideOff m off the
--- area's path (AutoDrive's line: a corner cut), or turning tighter than its trailer allows (Driver.kJoint, on the road
--- network: it will swing out), or a chopper turning (its tail swings out). Then the conflict boxes on AutoDrive's
--- lines do not hold for it (proposed lesson 4).
--- Known beforehand for a way that is always the same (r.preparedWide: Traffic:prepareRoad); tick(n): n distances worked out
local function wideIn(T, r, P, tick)
    if r.preparedWide then return r.preparedWide[wideKey(P)] or false end
    -- a chopper (rear wheels steering) turning swings its tail out, the other way round to a trailer: wide
    if r.vehicle.kind == "chopper" and P.path.turn ~= "straight" then return true end
    local run, poly = r.run, P.path.poly
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local J = T.jparams
    local kJ = r.driver and r.driver.strictJoint and r.driver.kJoint
    local k0 = 1
    while k0 < n and ss[k0] < P.entryS do k0 = k0 + 1 end
    local last
    for k = k0, n, 2 do
        if ss[k] > P.exitS then break end
        last = k
        if tick then tick(#poly) end
        local x, z = xs[k], zs[k]
        local best = huge
        for i = 2, #poly do
            local ax, az = poly[i - 1][1], poly[i - 1][2]
            local dx, dz = poly[i][1] - ax, poly[i][2] - az
            local l2 = dx * dx + dz * dz
            local u = l2 > 1e-12 and ((x - ax) * dx + (z - az) * dz) / l2 or 0
            if u < 0 then u = 0 elseif u > 1 then u = 1 end
            local ex, ez = ax + dx * u - x, az + dz * u - z
            local d = ex * ex + ez * ez
            if d < best then best = d end
        end
        if best > J.wideOff * J.wideOff then return true end
        if kJ and k > 4 and k + 4 <= n then
            -- the turn over 2 m each way
            local ax, az, cx, cz = xs[k - 4], zs[k - 4], xs[k + 4], zs[k + 4]
            local ab = sqrt((x - ax) ^ 2 + (z - az) ^ 2)
            local bc = sqrt((cx - x) ^ 2 + (cz - z) ^ 2)
            local ca = sqrt((ax - cx) ^ 2 + (az - cz) ^ 2)
            if ab * bc * ca > 1e-9 then
                local kk = abs(2 * ((x - ax) * (cz - az) - (z - az) * (cx - ax)) / (ab * bc * ca))
                if kk > kJ * 1.05 then return true end
            end
        end
    end
    return false
end

--- the sharpest curvature of the vehicle's own way (its course, rounded to what it can drive) from s0 to s1: the turn
--- over 2 m each way, every 2 m
local function runCurvature(run, s0, s1)
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local lo, hi = 1, n
    while hi - lo > 1 do
        local mid = floor((lo + hi) / 2)
        if ss[mid] < s0 then lo = mid else hi = mid end
    end
    local k = 0
    for i = max(lo, 5), n - 4, 4 do
        if ss[i] > s1 then break end
        local ax, az, bx, bz, cx, cz = xs[i - 4], zs[i - 4], xs[i], zs[i], xs[i + 4], zs[i + 4]
        local ab = sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
        local bc = sqrt((cx - bx) ^ 2 + (cz - bz) ^ 2)
        local ca = sqrt((ax - cx) ^ 2 + (az - cz) ^ 2)
        if ab * bc * ca > 1e-9 then
            local kk = abs(2 * ((bx - ax) * (cz - az) - (bz - az) * (cx - ax)) / (ab * bc * ca))
            if kk > k then k = kk end
        end
    end
    return k
end

--- the vehicle's passages through the junction areas on its route (once, when it is placed)
function Junctions.setup(T, r, tick)
    local net = T.network
    if net == nil or r.route == nil or r.passages ~= nil then return end
    local g, areas = net.g, net.areas
    local nodes = r.route
    local s = r.preparedRouteS or routeS(r.run, g, nodes)
    r.routeS = s
    r.passages, r.pi = {}, 1
    local ringEdges = net.ringEdges
    local function addPresent(area, P)
        local present = T.present[area.id]
        if present == nil then
            present = {}
            T.present[area.id] = present
        end
        -- (a route through the same area twice: present there with the first passage until it is done)
        if present[r.id] == nil then present[r.id] = P end
    end
    -- a route that starts inside a junction area (a marker in it, e.g. the user's Feld 6): it stands there, its stop
    -- line where its front is; the path is the area's way through that contains its start and its way out
    local i = 2
    local inside = areas.byNode and areas.byNode[nodes[1]]
    if inside then
        local area = inside
        local j = 1
        while j < #nodes and area.nodeSet[nodes[j + 1]] do j = j + 1 end
        local path, offset
        for _, p in ipairs(area.paths) do
            local pn = p.nodes
            if pn[#pn] == nodes[j] and (j == #nodes or p.exit[2] == nodes[j + 1]) then
                for q = 1, #pn do
                    if pn[q] == nodes[1] and #pn - q == j - 1 then
                        local same = true
                        for u = 0, j - 1 do
                            if pn[q + u] ~= nodes[1 + u] then same = false break end
                        end
                        if same then
                            path, offset = p, 0
                            for u = 2, q do
                                local a, b = g.byId[pn[u - 1]], g.byId[pn[u]]
                                offset = offset + sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
                            end
                        end
                        break
                    end
                end
            end
            if path then break end
        end
        if path then
            local stopS = max(s[1], r.s + r.front)
            local P = { area = area, approach = path.approach, path = path, entryS = s[1] - offset, exitS = s[j],
                        safeS = s[j], stopS = stopS, vehicle = r.id, state = "approach", startsInside = true }
            P.wide = T.jparams.wide ~= false and wideIn(T, r, P, tick) or false
            table.insert(r.passages, P)
            addPresent(area, P)
            i = j + 1
        end
    end
    while i <= #nodes do
        local hit = areas.byApproachEdge[nodes[i - 1] * KEY + nodes[i]]
        if hit then
            local area, ai = hit.area, hit.approach
            local j = i
            while j < #nodes and area.nodeSet[nodes[j + 1]] do j = j + 1 end
            -- the path: the area's way with these nodes
            local path
            for _, p in ipairs(area.paths) do
                if p.approach == ai and #p.nodes == j - i + 1 then
                    local same = true
                    for q = 1, #p.nodes do
                        if p.nodes[q] ~= nodes[i + q - 1] then same = false break end
                    end
                    if same then path = p break end
                end
            end
            if path then
                local ap = area.approaches[ai]
                -- the safe point: beyond the area's exit; on a ring, beyond the ring's exit
                local k = j
                local onRing = false
                while k < #nodes and ringEdges[nodes[k] * KEY + nodes[k + 1]] do
                    k = k + 1
                    onRing = true
                end
                -- off the ring: on until the lane is clear of the ring (the exit curve leaves it slowly)
                if onRing then
                    local clear = 2 * r.hw + T.params.mergeMargin
                    while k < #nodes and net.ringDistance(g.byId[nodes[k]]) < clear do k = k + 1 end
                end
                local P = { area = area, approach = ai, path = path, entryS = s[i], exitS = s[j], safeS = s[k],
                            stopS = ap.stop and (s[i] - ap.stop.dist) or nil, vehicle = r.id,
                            state = ap.stop and "approach" or "priority" }
                if P.stopS and ap.stop then
                    P.stopX, P.stopZ = ap.stop.x, ap.stop.z
                end
                -- (in a ring: the ring goes first, it never yields, not to a long waiter either)
                if ringEdges[nodes[i - 1] * KEY + nodes[i]] then P.ring = true end
                P.wide = T.jparams.wide ~= false and wideIn(T, r, P, tick) or false
                table.insert(r.passages, P)
                addPresent(area, P)
            end
            i = j + 1
        else
            i = i + 1
        end
    end
    -- the place to stop beyond each passage (the user's choice B, 2026-12-10): its whole length + 5 m from the safe
    -- point on, before the next area's stop line (its entry, where its approach has no line). Where that does not fit,
    -- the passage is chained to the next one: rule D asks for both at its line (Junctions.free).
    local need = r.front + r.back + T.params.standstillGap
    local list = r.passages
    for idx = 1, #list do
        -- (the next area beyond its safe point: on a ring the areas of the other entries it passes are part of its way
        -- to the safe point)
        local P, nxt = list[idx], idx + 1
        while list[nxt] and list[nxt].entryS < P.safeS do nxt = nxt + 1 end
        local N = list[nxt]
        P.nextIdx = N and nxt or nil
        P.index = idx
        P.placeEnd = P.safeS + need
        -- (how fast it can go through: the curves of its own course there, not AutoDrive's corners it cuts)
        P.kmax = runCurvature(r.run, P.entryS, P.exitS + r.back)
        P.fits = N == nil or P.placeEnd <= min(N.stopS or N.entryS, N.entryS)
    end
end

local LINE_CELL = 8         -- m: the cells of an area's lane points (ownLine)
local PASS_AGAIN = 300       -- m: a later passage of a route through the same area counts when its entry is this near

--- each area's lanes as points in cells, for the line on a vehicle's own course (ownLine): the paths through it with
--- their approach's lane before it (ADNetwork: up to 30 m) and past the exit until a trailer is out, a turning path's
--- trailer trace too; each point with its heading and its approach. Once, when the network is set (not in a frame).
function Junctions.prepare(areas)
    for _, area in ipairs(areas) do
        local cells, xs, zs, ux, uz, ap, n = {}, {}, {}, {}, {}, {}, 0
        local function put(x, z, dx, dz, a)
            local l = sqrt(dx * dx + dz * dz)
            if l < 1e-9 then dx, dz, l = 0, 0, 1 end
            n = n + 1
            xs[n], zs[n], ux[n], uz[n], ap[n] = x, z, dx / l, dz / l, a
            local k = floor(x / LINE_CELL) * 65536 + floor(z / LINE_CELL)
            local c = cells[k]
            if c == nil then
                c = {}
                cells[k] = c
            end
            c[#c + 1] = n
        end
        local laneDone = {}
        for _, p in ipairs(area.paths) do
            local poly, trace = p.poly, p.trace
            Thinking.spend(poly and #poly or 0)
            if poly then
                -- (the paths of one approach share its lane before the area: once)
                local lane = not laneDone[p.approach]
                laneDone[p.approach] = true
                for i = 1, #poly do
                    local q = poly[i]
                    if i % 64 == 0 then Thinking.spend(10) end
                    if lane or q[3] >= 0 then
                        local a, b = poly[i > 1 and i - 1 or i], poly[i < #poly and i + 1 or i]
                        put(q[1], q[2], b[1] - a[1], b[2] - a[2], p.approach)
                        if p.turn ~= "straight" and trace and trace[i] then
                            local ta, tb = trace[i > 1 and i - 1 or i], trace[i < #trace and i + 1 or i]
                            put(trace[i][1], trace[i][2], tb[1] - ta[1], tb[2] - ta[2], p.approach)
                        end
                    end
                end
            end
        end
        area.lanePoints = { cells = cells, xs = xs, zs = zs, ux = ux, uz = uz, ap = ap, n = n }
    end
end

--- its line on its own course: where rule A's standstill gap from its front at the area's line to the others' lanes
--- does not fit on its course (it is off AutoDrive's line there), the line moved back until it does (at most
--- ownLineBack m). Another's lane is in its way where a vehicle on it (its body: otherHalf each side) would be in its
--- corridor; not a lane running against its way (more than 120 deg: the other half of the road, as Traffic's merges),
--- nor its own lane (the same heading, within 1 m).
local function ownLine(T, r, P)
    P.ownLine = true
    local L = P.area.lanePoints
    if L == nil or P.stopS == nil then return end
    local J = T.jparams
    local run = r.run
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local gap = T.params.standstillGap
    local reach = r.hw + J.otherHalf
    local reach2 = reach * reach
    local cells, px, pz, pux, puz, pap = L.cells, L.xs, L.zs, L.ux, L.uz, L.ap
    local own = P.approach
    local floorS = P.stopS - J.ownLineBack
    for _ = 1, 8 do
        local s0, s1 = P.stopS, P.stopS + gap
        local lo, hi = 1, n
        while hi - lo > 1 do
            local mid = floor((lo + hi) / 2)
            if ss[mid] < s0 then lo = mid else hi = mid end
        end
        local hit
        for k = lo, n - 1 do
            local s = ss[k]
            if s > s1 then break end
            if s >= s0 - 0.25 then
                local x, z = xs[k], zs[k]
                local dx, dz = xs[k + 1] - x, zs[k + 1] - z
                local l = sqrt(dx * dx + dz * dz)
                if l > 1e-9 then dx, dz = dx / l, dz / l end
                for cx = floor((x - reach) / LINE_CELL), floor((x + reach) / LINE_CELL) do
                    for cz = floor((z - reach) / LINE_CELL), floor((z + reach) / LINE_CELL) do
                        local c = cells[cx * 65536 + cz]
                        if c then
                            for i = 1, #c do
                                local m = c[i]
                                if pap[m] ~= own then
                                    local ex, ez = px[m] - x, pz[m] - z
                                    local d2 = ex * ex + ez * ez
                                    if d2 < reach2 then
                                        local dot = dx * pux[m] + dz * puz[m]
                                        if dot > -0.5 and not (dot > 0.95 and d2 < 1) then
                                            hit = s
                                            break
                                        end
                                    end
                                end
                            end
                        end
                        if hit then break end
                    end
                    if hit then break end
                end
                if hit then break end
            end
        end
        if hit == nil then return end
        P.stopS = max(floorS, hit - gap - 0.05)
        if P.stopS <= floorS then return end
    end
end

Junctions.ownLine = ownLine

--- the current passage done once the rear has left the area (constant work, every frame)
function Junctions.advance(T, r)
    local list = r.passages
    if list == nil then return end
    local P = list[r.pi]
    while P and (r.done or r.s - r.back > P.exitS + 0.5) do
        if P.state ~= "committed" and P.state ~= "priority" and P.stopS then
            P.wentAt = P.wentAt or T.time
        end
        P.state = "done"
        P.leftAt = T.time
        -- present in the area with its next passage through it, if its route comes back to it
        local nextP
        for k = r.pi + 1, #list do
            if list[k].area == P.area then nextP = list[k] break end
        end
        T.present[P.area.id][r.id] = nextP
        r.pi = r.pi + 1
        P = list[r.pi]
    end
end

---------------------------------------------------------------------------------------------------------------------
-- rule D

--- when it arrives (or arrived) at its line
local function arrival(T, o, Q)
    if Q.arrivedAt then return Q.arrivedAt end
    local d = Q.stopS and (Q.stopS - (o.s + o.front)) or 0
    -- (from its speed now up to its driver's: one standing far from the line, e.g. at the line of an area chained to
    -- this one, gets going too)
    local v = abs(o.vehicle.speed)
    return T.time + timeTo(max(0, d - T.jparams.arriveWithin), v, o.vehicle.acceleration * T.jparams.accelFactor,
            max(o.driver.speed or 3, v, 1))
end

--- the passage whose stop line the vehicle checks next, or nil: its current one; but through an area it is committed
--- to, or has priority in, the next one's line is checked already while it is still in this one (once it went chained
--- to it, the others count it as going there; the check at that line is still made: the others decided on their own
--- meanwhile)
local function nextLine(r)
    local list = r.passages
    if list == nil then return nil end
    local i = r.pi
    local P = list[i]
    -- (one it is committed to, or through on an approach with priority, is decided: its next line is checked while it
    -- is still in that area, whether there is a place to stop between or not; 2026-12-12: with a place to stop between
    -- it was checked only once its rear had left the area, at areas close together too late to stop)
    while P and (P.state == "committed" or P.state == "done" or P.stopS == nil) and list[i + 1] do
        i = i + 1
        P = list[i]
    end
    if P == nil or P.stopS == nil then return nil end
    return P
end

--- since when o has waited long at its line, for passage Q (the line's own, or one chained to it: it goes through
--- that one too), or nil: waiting there longWait s or more; and whether it waits for room beyond (full)
local function longSince(T, o, Q)
    local J = T.jparams
    if not J.longWait or o.passages == nil then return nil end
    local W = nextLine(o)
    if W == nil or W.state ~= "wait" or W.waitFrom == nil or T.time - W.waitFrom < J.longWait then
        return nil
    end
    local since, full, list = W.waitFrom, W.full, o.passages
    while W ~= Q do
        if W.fits or not W.nextIdx then return nil end
        W = list[W.nextIdx]
    end
    return since, full
end

--- do two paths leave the area by the same lane
local function sameExit(p, q)
    return p.exit[1] == q.exit[1] and p.exit[2] == q.exit[2]
end

--- can o still stop comfortably before its line (for Q: its own, or the line of the one Q is chained to)
local function mayStop(T, o, Q)
    local L = nextLine(o)
    local stop = Q.stopS
    if L and L ~= Q and L.index and Q.index and L.index < Q.index then
        -- (Q chained to the line it comes to next: it stops there; else at Q's own line)
        local X, list = L, o.passages
        while X ~= Q and not X.fits and X.nextIdx do X = list[X.nextIdx] end
        if X == Q then stop = L.stopS end
    end
    if stop == nil then return false end
    local v = abs(o.vehicle.speed)
    return o.s + o.front + v * v / (2 * T.jparams.comfortDecel) + 0.5 < stop
end

--- does o (its passage Q) count for r at its line (passage P); mine, mineFull: since when r has waited long there and
--- whether for room (longSince; false: not long)
local function counts(T, r, P, o, Q, mine, mineFull)
    -- waited long at its line (the user, 2026-12-10): it goes before whoever has not entered yet; of two long waiters
    -- the one waiting longer. One waiting for room beyond the area keeps that priority over those that have not waited
    -- long (else they fill its place again and again), not over another long waiter: one standing in its place may
    -- wait for that one (a circle; a long waiter's priority over the one in its place makes that one wait, a vehicle
    -- yielding is no reason for anyone to wait)
    if mine == nil then
        mine, mineFull = longSince(T, r, P)
        mine = mine or false
    end
    local its, itsFull = longSince(T, o, Q)
    if its and mine then
        if itsFull and not mineFull then its = nil
        elseif mineFull and not itsFull then mine = false end
    end
    if its and (not mine or its < mine or (its == mine and o.id < r.id)) then return true, true end
    -- still before an earlier junction of its route, waiting there or held up standing: it comes after that one
    local cur = o.passages[o.pi]
    if cur ~= Q and cur and (cur.state == "wait"
            or (cur.state == "held" and abs(o.vehicle.speed) < T.jparams.standing)) then
        return false
    end
    local st = Q.state
    if st == "committed" or st == "go" or st == "priority" then return true end
    if st == "wait" then return false end                   -- waiting at its own line
    -- held up by the one ahead of it before its line, standing: it cannot come before that one (a queue that still
    -- moves may)
    if st == "held" and abs(o.vehicle.speed) < T.jparams.standing then return false end
    -- going through an earlier one chained to this one (no place to stop between them): it goes here too, unless it
    -- stands behind another one (then it comes after that one)
    if cur ~= Q and cur and (cur.state == "go" or cur.state == "committed") and cur.chainTo and Q.index
            and Q.index <= cur.chainTo then
        -- (I have waited long and it has not passed that line yet, it can still stop there: it yields)
        if mine and cur.state == "go" and mayStop(T, o, cur) then return false end
        return not (o.ahead and abs(o.vehicle.speed) < T.jparams.standing)
    end
    -- I have waited long: one not entered yet yields to me (unless it cannot stop before its line any more)
    if mine and mayStop(T, o, Q) then return false end
    local pr = AD.pathPriority(P.area, Q.path, P.path)
    if pr ~= 0 then return pr == 1 end
    local ta, tb = arrival(T, o, Q), arrival(T, r, P)
    return ta < tb or (ta == tb and o.id < r.id)
end

--- is r (passage P) clear of o (passage Q) in their conflict box
local function clearOf(T, r, P, o, Q, box)
    local Pp, J = T.params, T.jparams
    local cs_o, ce_o = Q.entryS + box.b0, Q.entryS + box.b1
    local fo, ro = o.s + o.front, o.s - o.back
    if ro >= ce_o then return true end
    if fo >= cs_o then return false end
    if o.done then return true end
    local cs_me, ce_me = P.entryS + box.a0, P.entryS + box.a1
    local aMe = r.vehicle.acceleration * J.accelFactor
    local vMe = abs(r.vehicle.speed)
    local kmax = P.kmax or pathCurvature(P.path)
    local vmaxMe = r.driver.speed or 3
    if kmax > 1e-6 then vmaxMe = min(vmaxMe, sqrt((r.driver.lateralAcceleration or 1.5) / kmax)) end
    vmaxMe = max(vmaxMe, 0.5)
    local rearMe = r.s - r.back
    local aO = o.vehicle.acceleration
    local vO = abs(o.vehicle.speed)
    local vmaxO = max(o.driver.speed or 3, vO)
    if not box.shared then
        -- (a passage farther on, chained to the one at its line: up to its line at its driver's speed, the curves of
        -- that area's path only from there)
        local lead = max(0, (P.stopS or P.entryS) - (r.s + r.front))
        local t0 = 0
        if lead > 0 then
            local vDrive = max(r.driver.speed or 3, vmaxMe)
            t0 = timeTo(lead, vMe, aMe, vDrive)
            vMe = min(vDrive, sqrt(vMe * vMe + 2 * aMe * lead))
            rearMe = rearMe + lead
        end
        local tT = t0 + timeTo(ce_me - rearMe, min(vMe, vmaxMe), aMe, vmaxMe)
        local d, v = motion(tT, vO, aO, vmaxO)
        return fo + d + requiredGap(v, o.decel, Pp) + J.gapExtra <= cs_o
    end
    local tT = timeTo(cs_me - rearMe, vMe, aMe, vmaxMe)
    local vTarget = min(vmaxO, vmaxMe)
    local tEq = vMe >= vTarget and 0 or (vTarget - vMe) / aMe
    local tEnd = min(max(tT, tEq), tT + 15)
    local t = 0
    while true do
        local dm = motion(t, vMe, aMe, vmaxMe)
        local d, v = motion(t, vO, aO, vmaxO)
        local obstacle = max(cs_o, Q.exitS + (rearMe + dm - P.exitS))
        if fo + d + requiredGap(v, o.decel, Pp) + J.gapExtra > obstacle then return false end
        if t >= tEnd then return true end
        t = min(tEnd, t + J.timeStep)
    end
end

--- does o stand, or is it about to stand (a place it is in is taken): it is at its marker (done), standing, waiting at
--- its own stop line or held up before it, or closing up on one standing
local function stands(T, o)
    local still = T.jparams.standing
    if o.done or abs(o.vehicle.speed) < still then return true end
    local L = nextLine(o)
    if L then
        local st = L.state
        if st == "wait" or st == "held" then return true end
        -- (coming up to its line, not yet free to go on: it may stop there)
        if st == "approach" and L.stopS - (o.s + o.front) < T.jparams.soonLine then return true end
    end
    local a = o.ahead and T.vehicles[o.ahead]
    return a ~= nil and (a.done or abs(a.vehicle.speed) < still)
end

--- room on r's way from s0 to s1: no one standing (or about to stand, see stands) there (-> true, or false and who)
local function room(T, r, s0, s1)
    local vs = T.vehicles
    -- (a quick look first: where its way runs from s0 to s1, and who is near it at all)
    local run = r.run
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local lo, hi = 1, n
    while hi - lo > 1 do
        local mid = floor((lo + hi) / 2)
        if ss[mid] < s0 then lo = mid else hi = mid end
    end
    local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
    local k = lo
    while k <= n do
        local x, z = xs[k], zs[k]
        if x < minX then minX = x end
        if x > maxX then maxX = x end
        if z < minZ then minZ = z end
        if z > maxZ then maxZ = z end
        if ss[k] > s1 then break end
        k = k + 2
    end
    local pad = r.hw + T.jparams.roomReach
    minX, maxX, minZ, maxZ = minX - pad, maxX + pad, minZ - pad, maxZ + pad
    for oid = 1, #vs do
        local o = vs[oid]
        if o ~= r then
            local v = o.vehicle
            local x, z = v.x, v.z
            if x >= minX and x <= maxX and z >= minZ and z <= maxZ and stands(T, o) and T:hitBetween(r, o, s0, s1) then
                return false, oid
            end
        end
    end
    return true
end

--- is o stuck behind r: it waits for r (yields to it at a merge), or r is the one ahead on o's way, or the one ahead
--- of that one, and so on (a queue behind r), or one in that queue waits for r; and o is not on r's way itself. Then o
--- cannot come before r: it is no reason for r to wait (else they would wait for each other in a circle. On the user's
--- map: a route passes an area twice, its second stop line inside the area, on its own first path, the queue behind it
--- "in the box"; a marker right at a merge, the one starting there with its front past its line, the one on the road
--- with priority yielding to it)
local function follows(T, o, r, long)
    if r.ahead == o.id then return false end
    -- (a long waiter yields to r only until r has seen it: not a reason for r to go first)
    if o.yieldTo == r.id and not long then return true end
    local vs = T.vehicles
    local x = o
    for _ = 1, 12 do
        local a = x.ahead
        if a == nil then return false end
        if a == r.id then return true end
        x = vs[a]
        if x.yieldTo == r.id then return true end
    end
    return false
end

--- does r's way through P pass through the gap rule A asks in front of o, standing at its line past where the area's
--- line is (it started at a marker there, Q.startsPastLine / startsInside: the others' lanes nearer to its front than
--- the area's line keeps them)? Then r waits for o as for one inside the area (o goes first: r waiting does not count
--- for it). Not when r is ahead on o's way already (passing it), nor when o has gone.
local function inFrontGap(T, r, P, o, Q)
    if abs(o.vehicle.speed) >= T.jparams.standing or o.ahead == r.id or o.done then return false end
    if nextLine(o) ~= Q or Q.state == "committed" or Q.state == "done" then return false end
    -- o's front gap: its way from its front on, rule A's standstill gap long
    local orun, run = o.run, r.run
    local oxs, ozs, oss, on = orun.xs, orun.zs, orun.ss, orun.n
    local f0 = o.s + o.front
    local f1 = f0 + T.params.standstillGap
    local k0 = o.cur
    while k0 < on and oss[k0] < f0 do k0 = k0 + 1 end
    local k1 = k0
    while k1 < on and oss[k1] < f1 do k1 = k1 + 1 end
    local D = o.hw + r.hw - T.params.sideMargin          -- (r's body in o's corridor)
    local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
    for k = k0, k1 do
        minX, maxX = min(minX, oxs[k]), max(maxX, oxs[k])
        minZ, maxZ = min(minZ, ozs[k]), max(maxZ, ozs[k])
    end
    minX, maxX, minZ, maxZ = minX - D, maxX + D, minZ - D, maxZ + D
    -- r's way from where it is to the end of its passage and its length on
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local s1 = P.exitS + r.back + r.front
    local D2 = D * D
    local Don = D - T.params.sideMargin                   -- (oncoming: within its own width only)
    local Don2 = Don * Don
    for k = max(r.cur, 1), n - 1 do
        if ss[k] > s1 then break end
        local x, z = xs[k], zs[k]
        if x >= minX and x <= maxX and z >= minZ and z <= maxZ then
            local ux, uz = xs[k + 1] - x, zs[k + 1] - z
            for j = k0, k1 do
                local dx, dz = oxs[j] - x, ozs[j] - z
                local d2 = dx * dx + dz * dz
                if d2 <= D2 then
                    local jn = j < on and j + 1 or j
                    local jp = jn - 1
                    local vx, vz = oxs[jn] - oxs[jp], ozs[jn] - ozs[jp]
                    local dot = ux * vx + uz * vz
                    local onc = dot < 0 and dot * dot > 0.9409 * (ux * ux + uz * uz) * (vx * vx + vz * vz)
                    if not onc or d2 <= Don2 then return true end
                end
            end
        end
    end
    return false
end

Junctions.inFrontGap = inFrontGap

--- the conflicts of rule D (a) for r in passage P: nil, or the counted one it is not clear of; mine: since when r has
--- waited long at its line (longSince, false: not long)
local function conflict(T, r, P, mine, mineFull)
    local present = T.present[P.area.id]
    local vs = T.vehicles
    for oid = 1, #vs do
        local Q = present[oid]
        if Q and oid ~= r.id then
            local o = vs[oid]
            if (Q.startsPastLine or Q.startsInside) and inFrontGap(T, r, P, o, Q) then return oid end
            -- (its route may pass this area again soon after: it is present with its first passage until that is done,
            -- its later ones here count too; on the user's map routes pass area 37 two or three times, G 43 went
            -- chained through all of them and G 28 checked only the first: rule A broken, 2026-12-12)
            local list, k, follow = o.passages, Q.index or #o.passages, nil
            local reach = o.s + o.front + PASS_AGAIN
            while Q do
                local c, long = counts(T, r, P, o, Q, mine, mineFull)
                if c then
                    if follow == nil then follow = follows(T, o, r, long) end
                    if follow then break end
                    local box = AD.conflictBoxFast(P.area, P.path, Q.path, r.hw + o.hw + T.params.mergeMargin)
                    if (P.wide or Q.wide) and P.approach ~= Q.approach then
                        -- one of them wide (off AutoDrive's line): the whole of both paths through the area
                        box = { a0 = 0, a1 = P.path.length, b0 = 0, b1 = Q.path.length, shared = false }
                    end
                    -- (one that has waited long: no time check, it is as good as in the box until it has gone; with
                    -- the time check each one coming saw it standing far enough back and went first, 2026-12-12)
                    if box and (long or not clearOf(T, r, P, o, Q, box)) then return oid end
                end
                -- its next passage through this area, if it comes soon
                local nxt
                for i = k + 1, #list do
                    local X = list[i]
                    if X.entryS > reach then break end
                    if X.area == P.area then nxt, k = X, i break end
                end
                Q = nxt
            end
        end
    end
    return nil
end

--- rule D for r at its line (passage P): free (true) or the one it waits for (and whether for room), and the last
--- passage the check went to. Beyond P there must be a place to stop for its whole length + 5 m that is not inside
--- the next junction area (P.fits); else it must be free to go through the next one too, and so on, to a place to
--- stop (the user's choice B, 2026-12-10: don't block the box). That place, and all of its way from P's safe point to
--- it, must have no one standing in it.
local function free(T, r, P)
    local list = r.passages
    local Q = P
    local mine, mineFull = longSince(T, r, P)
    mine = mine or false
    while true do
        local who = conflict(T, r, Q, mine, mineFull)
        if who then return false, who, false, Q, mine end
        local N = not Q.fits and Q.nextIdx and list[Q.nextIdx]
        if not N then break end
        Q = N
    end
    -- (its course ends before that: the place to stop is where it ends, at its marker or where it turns round)
    local s1 = min(Q.placeEnd or (Q.safeS + r.front + r.back + T.params.standstillGap), r.run.endS or huge)
    local ok, who = room(T, r, P.safeS, s1)
    if not ok then return false, who, true, Q, mine end
    return true, nil, nil, Q, mine
end

--- committed at P, and to the passages it went chained to (no place to stop between: their lines are no places to
--- wait, it goes through them as decided at P's line; the others count it as committed there)
local function commit(T, r, P)
    P.state = "committed"
    P.wentAt = T.time
    if P.waitFrom and not P.waitTo then P.waitTo = T.time end
    local list = r.passages
    for i = P.index + 1, P.chainTo or 0 do
        local Q = list[i]
        if Q.stopS and Q.state ~= "done" and Q.state ~= "committed" then
            Q.state = "committed"
            Q.wentAt = T.time
            Q.chained = true
        end
    end
end

--- a long waiter in r's area (passage P on an approach with priority) that r is not clear of, or nil (whether the
--- long waiter waits for r itself does not matter: it waits for r only because r has priority)
local function longBlocker(T, r, P)
    local Pp = T.params
    local present = T.present[P.area.id]
    local vs = T.vehicles
    for oid = 1, #vs do
        local Q = present[oid]
        if Q and oid ~= r.id and Q.stopS then
            local o = vs[oid]
            local its, full = longSince(T, o, Q)
            if its and o.ahead ~= r.id then
                local box = AD.conflictBoxFast(P.area, P.path, Q.path, r.hw + o.hw + Pp.mergeMargin)
                if (P.wide or Q.wide) and P.approach ~= Q.approach then
                    box = { a0 = 0, a1 = P.path.length, b0 = 0, b1 = Q.path.length, shared = false }
                end
                if box then return oid end          -- (as good as in the box: no time check, see conflict)
            end
        end
    end
    return nil
end

--- on an approach with priority (a road before a yard path; not the ring): it has no stop line, but a long waiter
--- in the area (the user, 2026-12-10: whoever has waited long gets priority over those that have not entered yet)
--- makes it stop where its line would be (its own line, ownLine from the area's entry) if it can still stop there
--- comfortably and is not clear of the long waiter. While it stands there (state "wait") it is no reason for the
--- long waiter to wait; it goes on when no long waiter is left that it is not clear of and rule D lets it (free of
--- whoever goes or is committed), with priority again. -> limit, who, line as Junctions.check, or nil
local function yieldToLong(T, r, P)
    local Pp, J = T.params, T.jparams
    local frontS = r.s + r.front
    if P.yieldS == nil then
        local line = { area = P.area, approach = P.approach, stopS = P.entryS - 0.5 }
        ownLine(T, r, line)
        P.yieldS = line.stopS
    end
    local v = abs(r.vehicle.speed)
    if P.state == "wait" then
        local who = longBlocker(T, r, P) or conflict(T, r, P, false, false)
        if who == nil then
            if P.waitFrom and not P.waitTo then P.waitTo = T.time end
            P.state = "priority"
            return nil
        end
        P.yieldTo = who
        if J.log then P.waitedFor[who] = true end
        return P.yieldS + Pp.standstillGap, who, P.yieldS
    end
    local dLine = P.yieldS - frontS
    if dLine < 0 or dLine > 2 * requiredGap(v, r.decel, Pp) + J.junctionLook then return nil end
    if frontS + v * v / (2 * J.comfortDecel) + 0.5 >= P.yieldS then return nil end
    local who = longBlocker(T, r, P)
    if who == nil then return nil end
    P.state, P.yieldTo, P.longYield = "wait", who, true
    P.waitFrom, P.waitTo = P.waitFrom or T.time, nil
    if J.log then
        P.waitedFor = P.waitedFor or {}
        P.waitedFor[who] = true
    end
    return P.yieldS + Pp.standstillGap, who, P.yieldS
end

--- rule D at the vehicle's next stop line: -> the limit (s: its front stops rule A's standstill gap before it, at the
--- line), who it waits for, the line (for its level); nil when it may go
function Junctions.check(T, r)
    -- on an approach with priority (no line) a long waiter may ask it to yield: the next such passage before its next
    -- line, not entered yet
    local list = r.passages
    if list and T.jparams.longWait then
        local frontS = r.s + r.front
        for i = r.pi, #list do
            local C = list[i]
            if C.stopS then break end
            if C.entryS > frontS and (C.state == "priority" or C.state == "wait") then
                if not C.ring then
                    local lim, who, line = yieldToLong(T, r, C)
                    if lim or C.state == "wait" then return lim, who, line end
                end
                break
            end
        end
    end
    local P = nextLine(r)
    if P == nil or P.state == "committed" or P.state == "done" then return nil end
    local Pp, J = T.params, T.jparams
    local v = abs(r.vehicle.speed)
    local frontS = r.s + r.front
    if not P.seen then
        P.seen = true
        -- its line on its own course
        if not P.startsInside then ownLine(T, r, P) end
        -- standing past its line (but before the area) when first checked: it starts there (a marker between the line
        -- and the area): its line where its front is
        if frontS > P.stopS and frontS < P.entryS and v < J.standing then P.stopS, P.startsPastLine = frontS, true end
    end
    local dLine = P.stopS - frontS
    -- held up before the line by the one ahead: it goes when that one has gone
    if r.hitS and r.hitS < P.stopS + Pp.standstillGap and dLine > -0.5 then
        P.state = "held"
        return nil, nil, P.stopS
    end
    if dLine > 2 * requiredGap(v, r.decel, Pp) + J.junctionLook then
        P.state = "approach"
        return nil
    end
    if dLine <= J.arriveWithin and not P.arrivedAt then P.arrivedAt = T.time end
    local ok, who, full, last, mine = free(T, r, P)
    if ok then
        if P.state == "wait" and P.waitFrom and not P.waitTo then P.waitTo = T.time end
        if mine then P.longWait = true end          -- (for the log: it went by its long wait)
        P.state = "go"
        P.chainTo = last ~= P and last.index or nil
        if frontS + v * v / (2 * J.comfortDecel) + 0.5 >= P.stopS then commit(T, r, P) end
        return nil, nil, P.stopS
    end
    P.chainTo = nil
    if frontS + v * v / (2 * r.decel) > P.stopS + 0.5 then
        -- it cannot stop before the line any more
        commit(T, r, P)
        P.forced = true
        return nil
    end
    P.state = "wait"
    P.yieldTo = who
    P.full = full
    if P.waitFrom == nil then P.waitFrom = T.time end
    P.waitTo = nil
    if J.log then
        P.waitedFor = P.waitedFor or {}
        P.waitedFor[who] = true
    end
    return P.stopS + Pp.standstillGap, who, P.stopS
end

--- does the conflict at s (on r's way) with o lie in a junction area both pass (then rule D decides, not the
--- first-come merge of lesson 2)
function Junctions.covers(T, r, o, s)
    local list = r.passages
    if list == nil or o.passages == nil then return false end
    for i = r.pi, #list do
        local P = list[i]
        local from = min(P.stopS or P.entryS, P.entryS) - 15
        if s < from then return false end
        if s <= P.exitS + 5 then
            local present = T.present[P.area.id]
            if present and present[o.id] then return true end
        end
    end
    return false
end

-- the parts, for tests/test_junctions.lua
Junctions.counts = counts
Junctions.clearOf = clearOf
Junctions.room = room
Junctions.free = free
Junctions.stands = stands
Junctions.follows = follows

--- the vehicle's passages as the lab logs them
function Junctions.log(r, onlyWaits)
    local out = {}
    local all = {}
    for _, P in ipairs(r.history or {}) do all[#all + 1] = P end       -- (earlier legs of a tour)
    for _, P in ipairs(r.passages or {}) do all[#all + 1] = P end
    for _, P in ipairs(all) do
      if not onlyWaits or P.waitFrom then
        local i = #out + 1
        local who = {}
        for id in pairs(P.waitedFor or {}) do who[#who + 1] = id end
        table.sort(who)
        out[i] = { area = P.area.id, approach = P.approach, turn = P.path.turn, priority = P.stopS == nil,
                   stopS = P.stopS, entryS = P.entryS, exitS = P.exitS, stopX = P.stopX, stopZ = P.stopZ,
                   arrivedAt = P.arrivedAt, waitFrom = P.waitFrom, waitTo = P.waitTo, wentAt = P.wentAt,
                   leftAt = P.leftAt, forced = P.forced or false, waitedFor = who, state = P.state,
                   wide = P.wide or nil, longWait = P.longWait or nil }
      end
    end
    return out
end

return Junctions
