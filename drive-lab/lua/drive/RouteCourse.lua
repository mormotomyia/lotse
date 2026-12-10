--[[
drive-lab - RouteCourse (the mod side: how a vehicle drives an AutoDrive route)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

An AutoDrive route (node ids, network.ADNetwork) as a course (drive.Course sections) the vehicle can drive.
tests/test_real_network.lua describes it.

  - Reverse connections (ADNetwork.edgeKind "reverse") are driven backwards: each stretch of them is a section of its
    own, the sections meet at a cusp (the vehicle stops and changes direction there).
  - AutoDrive's lines have corners a rig cannot drive (the user's network: down to 4 m radius). Where the line is
    tighter than the vehicle's radius (RouteCourse.minRadius) the course cuts the corner: the line is pulled towards
    the inside, point by point (each towards the middle of its neighbours), until nowhere is it tighter than that
    radius, but never more than maxCut m off AutoDrive's line. Each corner rounded is reported: where (x, z of
    AutoDrive's line, its node), how far the course is off the line there (cut, m), the radius the course has there
    now and whether that is drivable (if maxCut was not enough, it is not: the planner should avoid it).
  - The ends stay where AutoDrive has them (the marker is reached exactly).

The vehicle's radius (minRadius): no tighter than it can steer plus a metre (the tracking needs some steering in
hand); a rig: no tighter than where its trailer, in a steady turn, would be at its joint's limit less 8 degrees
(drive.Driver.steadyArticulation; the Cargos 760 behind the Axion 960 with its 45 degree joint: about 11 m).

  RouteCourse.minRadius(vehicle)                                  -> m
  RouteCourse.build(g, nodes, { minRadius, reverseMinRadius, maxCut = 4, spacing = 1, before, yield, yieldEvery })
      before: the nodes it came along to nodes[1] (where it stands): a corner right at the start is rounded with
      them (the course then starts beside nodes[1], at most maxCut off, in the direction it came)
      maxCutAt(x, z): the most it may cut at a point of AutoDrive's line there (less inside junction areas)
      steerRadius: the tightest the vehicle can steer at all (cut.steerable: the corner left is no tighter)
      yield(work, kb, ahead): called every yieldEvery steps of work (about distances worked out) and at the end, kb:
      KB made meanwhile, ahead: KB the next step makes at once (a section's arrays made at their size)
      -> { sections = { { reverse, xs, zs, n } }, cuts = { { x, z, node, cut, radius, drivable, reverse } }, maxCut }
      (a section's points as flat arrays, what drive.Course.new reads; sec.points = { {x, z}, ... } made when asked)
]]

local Driver = require("drive.Driver")

local RouteCourse = {}

RouteCourse.DEFAULTS = {
    minRadius = 11,         -- m (an Axion 960 with a Cargos 760)
    maxCut = 4,             -- m off AutoDrive's line at most (an 80 degree kink at 11 m: 3.4 m)
    spacing = 1,            -- m between the points worked on
    chord = 2,              -- points each way for the curvature (2 m)
    steerMargin = 1,        -- m on top of the vehicle's own turning radius
    jointMargin = math.rad(8),
    reverseFactor = 1.3,    -- backwards: this much wider than forwards
    maxIterations = 3000,   -- per corner
}

local sqrt, abs, max, min, huge = math.sqrt, math.abs, math.max, math.min, math.huge

--- the radius the vehicle can drive steadily (m)
function RouteCourse.minRadius(v, opts)
    local o = opts or RouteCourse.DEFAULTS
    local margin = o.steerMargin or RouteCourse.DEFAULTS.steerMargin
    local R = v.minTurningRadius + margin
    if v.kind ~= "chopper" and v.drawbarLength and v.maxArticulation then
        local limit = v.maxArticulation - (o.jointMargin or RouteCourse.DEFAULTS.jointMargin)
        local L, h = v.drawbarLength, v.hitchOffset or 0
        if Driver.steadyArticulation(1 / R, L, h) > limit then
            local lo, hi = R, 200
            for _ = 1, 60 do
                local mid = (lo + hi) / 2
                if Driver.steadyArticulation(1 / mid, L, h) > limit then lo = mid else hi = mid end
            end
            R = hi
        end
    end
    return R
end

--- the curvature at i from the circle through i - k, i, i + k (signed; 0 where it cannot be worked out)
local function curvature(xs, zs, i, k)
    local ax, az, bx, bz, cx, cz = xs[i - k], zs[i - k], xs[i], zs[i], xs[i + k], zs[i + k]
    local ab = sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
    local bc = sqrt((cx - bx) ^ 2 + (cz - bz) ^ 2)
    local ca = sqrt((ax - cx) ^ 2 + (az - cz) ^ 2)
    local d = ab * bc * ca
    if d < 1e-12 then return 0 end
    return 2 * ((bx - ax) * (cz - az) - (bz - az) * (cx - ax)) / d
end

-- (Allocation, lesson 4: a route across the map is up to 7 km, a point a metre. The work arrays are kept and used
-- again by the next route (a pool: a plan in time slices may stop in the middle of one, another then takes its own
-- set); a section comes out as flat arrays xs, zs (its `points` made only when asked for); no closures per corner.)

local pool = {}
-- (arrays made at their size at once where LuaJIT allows it: no growing by doubling; the work arrays for routes up
-- to 8 km at once, when the first is planned)
local okNew, tableNew = pcall(require, "table.new")
local newArray = okNew and function(n) return tableNew(n, 0) end or function() return {} end
local WORK_POINTS = 8192

local function acquire()
    local b = pool[#pool]
    if b then
        pool[#pool] = nil
        return b
    end
    local N = WORK_POINTS
    return { xs = newArray(N), zs = newArray(N), near = newArray(N), ox = newArray(N), oz = newArray(N),
             nx = newArray(N), nz = newArray(N), bad = newArray(N), ids = newArray(N / 2) }
end

local function release(b)
    b.o, b.yield = nil, nil             -- (not keeping the plan it was used for)
    pool[#pool + 1] = b
end

--- a section: flat arrays xs, zs, n; its points { {x, z}, ... } made when first asked for (tests, tools)
local Section = {
    __index = function(sec, key)
        if key ~= "points" then return nil end
        local pts = {}
        for i = 1, sec.n do pts[i] = { x = sec.xs[i], z = sec.zs[i] } end
        rawset(sec, "points", pts)
        return pts
    end,
}

--- the work handed on: W.yield(work, kb) every W.every steps of work (now: at once; a step: about a distance worked
--- out), with the KB made meanwhile
local function worked(W, work, kb, now)
    work = W.work + work
    if kb then W.kb = W.kb + kb end
    if work >= W.every or now then
        W.yield(work, W.kb)
        work, W.kb = 0, 0
    end
    W.work = work
end

--- a lump of `kb` KB comes next (a list made at its size): the work so far handed on, the lump announced (the planner
--- may hand on before it)
local function announce(W, kb)
    W.yield(W.work, W.kb, kb)
    W.work, W.kb = 0, 0
end

-- (the work of a step, in distances worked out: measured 2026-12-10, see traffic.Fleet's units)
local WORK = {
    edge = 4,               -- a connection's kind looked up (ADNetwork.edgeKind)
    point = 3,              -- a point of the line resampled and kept
    limit = 60,             -- the cut allowed at a point looked up (maxCutAt: the grid round the junction areas)
    curve = 6,              -- the curvature at a point
    copy = 2,               -- a point copied into the section
}
local SECTION_KB = 0.016    -- KB a point of a section takes (two flat arrays made at their size, counted when made)

--- the polyline through the nodes, resampled every `spacing` m into W.xs, W.zs, W.near (the nearest node of each
--- point) and a copy of it in W.ox, W.oz (AutoDrive's line): -> its number of points
local function resample(g, ids, nIds, spacing, W)
    local xs, zs, near, ox, oz = W.xs, W.zs, W.near, W.ox, W.oz
    local yield = W.yield
    local first = g.byId[ids[1]]
    xs[1], zs[1], near[1] = first.x, first.z, first.id
    local n, s, nextS = 1, 0, spacing
    for i = 2, nIds do
        local a, b = g.byId[ids[i - 1]], g.byId[ids[i]]
        local len = sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        if len > 1e-9 then
            while nextS <= s + len - 1e-9 do
                local f = (nextS - s) / len
                n = n + 1
                xs[n], zs[n], near[n] = a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f, f < 0.5 and a.id or b.id
                nextS = nextS + spacing
                if yield then worked(W, WORK.point) end
            end
            s = s + len
        end
    end
    local last = g.byId[ids[nIds]]
    if (xs[n] - last.x) ^ 2 + (zs[n] - last.z) ^ 2 > 1e-12 then
        -- (the last piece: a point closer than half a spacing to the end is dropped, the end kept)
        if n > 1 and (xs[n] - last.x) ^ 2 + (zs[n] - last.z) ^ 2 < (spacing / 2) ^ 2 then n = n - 1 end
        n = n + 1
    end
    xs[n], zs[n], near[n] = last.x, last.z, last.id
    for i = 1, n do ox[i], oz[i] = xs[i], zs[i] end
    return n
end

--- the nearest point of AutoDrive's line (ox, oz) to (x, z), searched within `w` points of index i: x, z, distance
local function nearestOnLine(ox, oz, n, i, w, x, z)
    local bd, bx, bz = huge, ox[i], oz[i]
    for j = max(1, i - w), min(n - 1, i + w) do
        local ax, az = ox[j], oz[j]
        local dx, dz = ox[j + 1] - ax, oz[j + 1] - az
        local l2 = dx * dx + dz * dz
        local u = 0
        if l2 > 1e-12 then
            u = ((x - ax) * dx + (z - az) * dz) / l2
            if u < 0 then u = 0 elseif u > 1 then u = 1 end
        end
        local px, pz = ax + dx * u, az + dz * u
        local d = (x - px) ^ 2 + (z - pz) ^ 2
        if d < bd then bd, bx, bz = d, px, pz end
    end
    return bx, bz, sqrt(bd)
end

--- one corner (points lo..hi too tight) of the line in W rounded to curvature kl, at most maxCut off: -> the points
--- moved t0..t1
local function round(W, lo, hi, kl)
    local xs, zs, ox, oz, nx, nz, bad = W.xs, W.zs, W.ox, W.oz, W.nx, W.nz, W.bad
    local n, k, w, o = W.n, W.k, W.w, W.o
    local maxCut = o.maxCut
    local yield = W.yield
    local tol = kl * 1.02
    local t0, t1 = huge, -huge
    for _ = 1, o.maxIterations do
        -- the points to move: those where it is still too tight and their neighbours
        local a, b = max(2, lo - k - 1), min(n - 1, hi + k + 1)
        for i = a - 1, b + 1 do bad[i] = false end
        local nlo, nhi
        for i = max(1 + k, a), min(n - k, b) do
            if abs(curvature(xs, zs, i, k)) > tol then
                nlo = nlo or i
                nhi = i
                bad[i - 1], bad[i], bad[i + 1] = true, true, true
            end
            if yield then worked(W, WORK.curve) end
        end
        if nlo == nil then break end
        lo, hi = nlo, nhi
        local m0, m1 = max(2, lo - 1), min(n - 1, hi + 1)
        t0, t1 = min(t0, m0), max(t1, m1)
        for i = m0, m1 do
            local tx, tz = xs[i], zs[i]
            if bad[i] then
                -- halfway towards the middle of its neighbours, but no more than maxCut off AutoDrive's line
                tx = tx + 0.5 * ((xs[i - 1] + xs[i + 1]) / 2 - tx)
                tz = tz + 0.5 * ((zs[i - 1] + zs[i + 1]) / 2 - tz)
                local px, pz, d = nearestOnLine(ox, oz, n, i, w, tx, tz)
                if d > maxCut then
                    local f = maxCut / d
                    tx, tz = px + (tx - px) * f, pz + (tz - pz) * f
                end
                if yield then worked(W, 2 * w + 1) end
            end
            nx[i], nz[i] = tx, tz
        end
        local moved = 0
        for i = m0, m1 do
            local d = abs(nx[i] - xs[i]) + abs(nz[i] - zs[i])
            if d > moved then moved = d end
            xs[i], zs[i] = nx[i], nz[i]
        end
        if moved < 1e-4 then break end
    end
    return t0, t1
end

--- how far over its limit (maxCutAt) the corner t0..t1 is: the largest cut / limit
local function over(W, t0, t1)
    local xs, zs, ox, oz, maxCutAt = W.xs, W.zs, W.ox, W.oz, W.o.maxCutAt
    local yield = W.yield
    local worst = 0
    for i = t0, t1 do
        local dx, dz = xs[i] - ox[i], zs[i] - oz[i]
        local d = sqrt(dx * dx + dz * dz)
        if d > 1e-6 then
            local r = d / max(1e-3, maxCutAt(ox[i], oz[i]))
            if r > worst then worst = r end
            if yield then worked(W, WORK.limit) end
        end
    end
    return worst
end

--- the line in W back to AutoDrive's line between a0 and a1
local function reset(W, a0, a1)
    local xs, zs, ox, oz = W.xs, W.zs, W.ox, W.oz
    for i = a0, a1 do xs[i], zs[i] = ox[i], oz[i] end
    if W.yield then worked(W, a1 - a0 + 1) end
end

--- one section's line (W.ids) rounded to radius R (at most maxCut off) in W.xs, W.zs (W.n points); the corners
--- rounded added to `cuts`
local function smooth(g, ids, nIds, R, o, reverse, cuts, W)
    local spacing, k = o.spacing, o.chord
    local n = resample(g, ids, nIds, spacing, W)
    local xs, zs, near, ox, oz = W.xs, W.zs, W.near, W.ox, W.oz
    local yield = W.yield
    local kLim = 1 / R
    local w = math.ceil(o.maxCut / spacing) + 4         -- (points of the line searched each way)
    W.n, W.k, W.w = n, k, w
    -- the corners: stretches where the line is tighter than R (closer than 30 points: one corner)
    local clusters = {}
    for i = 1 + k, n - k do
        if yield then worked(W, WORK.curve) end
        if abs(curvature(xs, zs, i, k)) > kLim * 1.02 then
            local c = clusters[#clusters]
            if c and i - c[2] <= 30 then c[2] = i else clusters[#clusters + 1] = { i, i } end
        end
    end
    for _, c in ipairs(clusters) do
        local t0, t1 = round(W, c[1], c[2], kLim)
        -- where it may cut less (maxCutAt: in junction areas): the largest radius below R whose cut stays within it
        local limited = false
        if o.maxCutAt and t0 <= t1 and over(W, t0, t1) > 1 + 1e-6 then
            limited = true
            local a0, a1 = max(1, t0 - 40), min(n, t1 + 40)
            local kmax0 = 0
            for i = max(1 + k, a0), min(n - k, a1) do
                kmax0 = max(kmax0, abs(curvature(ox, oz, i, k)))
                if yield then worked(W, WORK.curve) end
            end
            local good, lo, hi = kmax0, kLim, kmax0          -- curvature: lo too large a cut ... hi (no cut) fine
            for _ = 1, 6 do
                local mid = (lo + hi) / 2
                reset(W, a0, a1)
                local s0, s1 = round(W, c[1], c[2], mid)
                if s0 > s1 or over(W, s0, s1) <= 1 then hi, good = mid, mid else lo = mid end
            end
            reset(W, a0, a1)
            t0, t1 = round(W, c[1], c[2], good)
            if t0 > t1 then t0, t1 = c[1], c[2] end
        end
        -- the report: the point furthest off AutoDrive's line, the tightest radius left
        if t0 <= t1 then
            local best, bi, bx, bz, kmax = -1, nil, nil, nil, 0
            for i = t0, t1 do
                local px, pz, d = nearestOnLine(ox, oz, n, i, w, xs[i], zs[i])
                if d > best then best, bi, bx, bz = d, i, px, pz end
                if yield then worked(W, 2 * w + 1) end
            end
            for i = max(1 + k, t0 - k), min(n - k, t1 + k) do
                kmax = max(kmax, abs(curvature(xs, zs, i, k)))
                if yield then worked(W, WORK.curve) end
            end
            cuts[#cuts + 1] = { x = bx, z = bz, node = near[bi], cut = best, reverse = reverse, i1 = t1,
                                radius = kmax > 0 and 1 / kmax or huge, drivable = kmax <= kLim * 1.08,
                                steerable = kmax <= 1.08 / (o.steerRadius or R), limited = limited }
        end
    end
    return n
end

local function nodeDist(g, a, b)
    local A, B = g.byId[a], g.byId[b]
    return sqrt((B.x - A.x) ^ 2 + (B.z - A.z) ^ 2)
end

--- the section from the line in W (n points) from where the start node `nd` is (projected onto it, near `lead` m
--- along) on: -> section, the index of the point before that place
local function from(W, n, nd, lead, o)
    local xs, zs = W.xs, W.zs
    local k0 = math.floor(lead / o.spacing) + 1
    local w = math.ceil(4 * o.maxCut / o.spacing) + 10
    local bd, bk, bx, bz = huge, 1, xs[1], zs[1]
    for k = max(1, k0 - w), min(n - 1, k0 + w) do
        local ax, az = xs[k], zs[k]
        local dx, dz = xs[k + 1] - ax, zs[k + 1] - az
        local l2 = dx * dx + dz * dz
        local u = 0
        if l2 > 1e-12 then
            u = ((nd.x - ax) * dx + (nd.z - az) * dz) / l2
            if u < 0 then u = 0 elseif u > 1 then u = 1 end
        end
        local px, pz = ax + dx * u, az + dz * u
        local d = (px - nd.x) ^ 2 + (pz - nd.z) ^ 2
        if d < bd then bd, bk, bx, bz = d, k, px, pz end
    end
    if W.yield then announce(W, (n - bk + 1) * SECTION_KB) end
    local ox, oz, m = newArray(n - bk + 1), newArray(n - bk + 1), 1
    if W.yield then worked(W, 0, (n - bk + 1) * SECTION_KB, true) end
    ox[1], oz[1] = bx, bz
    local yield = W.yield
    for k = bk + 1, n do
        if (xs[k] - bx) ^ 2 + (zs[k] - bz) ^ 2 > 1e-6 or k == n then
            m = m + 1
            ox[m], oz[m] = xs[k], zs[k]
        end
        if yield then worked(W, WORK.copy) end
    end
    return { xs = ox, zs = oz, n = m }, bk
end

--- the whole line in W (n points) as a section
local function whole(W, n)
    if W.yield then announce(W, n * SECTION_KB) end
    local xs, zs, ox, oz = W.xs, W.zs, newArray(n), newArray(n)
    if W.yield then worked(W, 0, n * SECTION_KB, true) end
    local yield = W.yield
    for i = 1, n do
        ox[i], oz[i] = xs[i], zs[i]
        if yield then worked(W, WORK.copy) end
    end
    return { xs = ox, zs = oz, n = n }
end

function RouteCourse.build(g, nodes, opts)
    local o = {}
    for key, v in pairs(RouteCourse.DEFAULTS) do o[key] = v end
    for key, v in pairs(opts or {}) do o[key] = v end
    local R = o.minRadius
    local Rrev = o.reverseMinRadius or R * o.reverseFactor
    local AD = require("network.ADNetwork")
    local sections, cuts = {}, {}
    local W = acquire()
    -- (opts.yield(work, kb): called every yieldEvery steps of work and at the end with the rest, to hand the time on;
    -- work: about distances worked out, kb: KB made meanwhile)
    W.o, W.yield, W.every, W.work, W.kb = o, o.yield, o.yieldEvery or 2000, 0, 0
    local yield = W.yield
    local i = 1
    while i < #nodes do
        local rev = AD.edgeKind(g, nodes[i], nodes[i + 1]) == "reverse"
        local j = i
        while j < #nodes and (AD.edgeKind(g, nodes[j], nodes[j + 1]) == "reverse") == rev do
            j = j + 1
            if yield then worked(W, WORK.edge) end
        end
        -- (the nodes of this section, in the work arrays: W.ids, nIds)
        local ids, nIds = W.ids, 0
        local lead = 0
        if i == 1 and not rev and o.before and #o.before > 0 then
            -- the way it came along (it stands at the start): a corner right at the start is rounded too
            for _, id in ipairs(o.before) do nIds = nIds + 1 ids[nIds] = id end
            for q = 2, #o.before do lead = lead + nodeDist(g, o.before[q - 1], o.before[q]) end
            lead = lead + nodeDist(g, o.before[#o.before], nodes[1])
        end
        for q = i, j do nIds = nIds + 1 ids[nIds] = nodes[q] end
        local first = #cuts + 1
        local n = smooth(g, ids, nIds, rev and Rrev or R, o, rev, cuts, W)
        local sec
        if lead > 0 then
            local bk
            sec, bk = from(W, n, g.byId[nodes[1]], lead, o)
            -- (corners wholly on the way it came along are behind it: not its business)
            for q = #cuts, first, -1 do
                if cuts[q].i1 < bk then table.remove(cuts, q) end
            end
        else
            sec = whole(W, n)
        end
        sec.reverse = rev
        sections[#sections + 1] = setmetatable(sec, Section)
        i = j
    end
    if yield and (W.work > 0 or W.kb > 0) then yield(W.work, W.kb) end
    release(W)
    local maxCut = 0
    for _, c in ipairs(cuts) do maxCut = max(maxCut, c.cut) end
    return { sections = sections, cuts = cuts, maxCut = maxCut }
end

return RouteCourse
