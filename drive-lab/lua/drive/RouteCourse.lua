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
      -> { sections = { { reverse, points = { {x, z}, ... } } }, cuts = { { x, z, node, cut, radius, drivable,
           reverse } }, maxCut }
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

--- the polyline through the nodes, resampled every `spacing` m: xs, zs, the nearest node of each point
local function resample(g, ids, spacing)
    local xs, zs, near = {}, {}, {}
    local first = g.byId[ids[1]]
    xs[1], zs[1], near[1] = first.x, first.z, first.id
    local n, s, nextS = 1, 0, spacing
    for i = 2, #ids do
        local a, b = g.byId[ids[i - 1]], g.byId[ids[i]]
        local len = sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        if len > 1e-9 then
            while nextS <= s + len - 1e-9 do
                local f = (nextS - s) / len
                n = n + 1
                xs[n], zs[n], near[n] = a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f, f < 0.5 and a.id or b.id
                nextS = nextS + spacing
            end
            s = s + len
        end
    end
    local last = g.byId[ids[#ids]]
    if (xs[n] - last.x) ^ 2 + (zs[n] - last.z) ^ 2 > 1e-12 then
        -- (the last piece: a point closer than half a spacing to the end is dropped, the end kept)
        if n > 1 and (xs[n] - last.x) ^ 2 + (zs[n] - last.z) ^ 2 < (spacing / 2) ^ 2 then n = n - 1 end
        n = n + 1
    end
    xs[n], zs[n], near[n] = last.x, last.z, last.id
    for k = n + 1, #xs do xs[k], zs[k], near[k] = nil, nil, nil end
    return xs, zs, near, n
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

--- one section's line rounded to radius R (at most maxCut off): its points and the corners rounded
local function smooth(g, ids, R, o, reverse, cuts)
    local spacing, k = o.spacing, o.chord
    local xs, zs, near, n = resample(g, ids, spacing)
    local ox, oz = {}, {}
    for i = 1, n do ox[i], oz[i] = xs[i], zs[i] end
    local kLim = 1 / R
    local w = math.ceil(o.maxCut / spacing) + 4         -- (points of the line searched each way)
    -- the corners: stretches where the line is tighter than R (closer than 30 points: one corner)
    local clusters = {}
    -- (opts.yield(work): called every yieldEvery steps of work, to hand the time on; work: distances worked out)
    local yield, every, work = o.yield, o.yieldEvery or 2000, 0
    for i = 1 + k, n - k do
        if yield then
            work = work + 6
            if work >= every then yield(work) work = 0 end
        end
        if abs(curvature(xs, zs, i, k)) > kLim * 1.02 then
            local c = clusters[#clusters]
            if c and i - c[2] <= 30 then c[2] = i else clusters[#clusters + 1] = { i, i } end
        end
    end
    local nx, nz, bad = {}, {}, {}

    --- one corner (points lo..hi too tight) rounded to curvature kl, at most maxCut off: -> the points moved t0..t1
    local function round(lo, hi, kl)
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
            end
            if nlo == nil then break end
            lo, hi = nlo, nhi
            local m0, m1 = max(2, lo - 1), min(n - 1, hi + 1)
            t0, t1 = min(t0, m0), max(t1, m1)
            local moves = 0
            for i = m0, m1 do
                local tx, tz = xs[i], zs[i]
                if bad[i] then
                    moves = moves + 1
                    -- halfway towards the middle of its neighbours, but no more than maxCut off AutoDrive's line
                    tx = tx + 0.5 * ((xs[i - 1] + xs[i + 1]) / 2 - tx)
                    tz = tz + 0.5 * ((zs[i - 1] + zs[i + 1]) / 2 - tz)
                    local px, pz, d = nearestOnLine(ox, oz, n, i, w, tx, tz)
                    if d > o.maxCut then
                        local f = o.maxCut / d
                        tx, tz = px + (tx - px) * f, pz + (tz - pz) * f
                    end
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
            if yield then
                work = work + 6 * (b - a + 1) + moves * (2 * w + 1)
                if work >= every then yield(work) work = 0 end
            end
        end
        return t0, t1
    end

    --- how far over its limit (maxCutAt) the corner t0..t1 is: the largest cut / limit
    local function over(t0, t1)
        local worst = 0
        for i = t0, t1 do
            local dx, dz = xs[i] - ox[i], zs[i] - oz[i]
            local d = sqrt(dx * dx + dz * dz)
            if d > 1e-6 then
                local r = d / max(1e-3, o.maxCutAt(ox[i], oz[i]))
                if r > worst then worst = r end
            end
        end
        return worst
    end

    for _, c in ipairs(clusters) do
        local t0, t1 = round(c[1], c[2], kLim)
        -- where it may cut less (maxCutAt: in junction areas): the largest radius below R whose cut stays within it
        local limited = false
        if o.maxCutAt and t0 <= t1 and over(t0, t1) > 1 + 1e-6 then
            limited = true
            local a0, a1 = max(1, t0 - 40), min(n, t1 + 40)
            local function reset() for i = a0, a1 do xs[i], zs[i] = ox[i], oz[i] end end
            local kmax0 = 0
            for i = max(1 + k, a0), min(n - k, a1) do kmax0 = max(kmax0, abs(curvature(ox, oz, i, k))) end
            local good, lo, hi = kmax0, kLim, kmax0          -- curvature: lo too large a cut ... hi (no cut) fine
            for _ = 1, 6 do
                local mid = (lo + hi) / 2
                reset()
                local s0, s1 = round(c[1], c[2], mid)
                if s0 > s1 or over(s0, s1) <= 1 then hi, good = mid, mid else lo = mid end
            end
            reset()
            t0, t1 = round(c[1], c[2], good)
            if t0 > t1 then t0, t1 = c[1], c[2] end
        end
        -- the report: the point furthest off AutoDrive's line, the tightest radius left
        if t0 <= t1 then
            local best, bi, bx, bz, kmax = -1, nil, nil, nil, 0
            for i = t0, t1 do
                local px, pz, d = nearestOnLine(ox, oz, n, i, w, xs[i], zs[i])
                if d > best then best, bi, bx, bz = d, i, px, pz end
            end
            for i = max(1 + k, t0 - k), min(n - k, t1 + k) do kmax = max(kmax, abs(curvature(xs, zs, i, k))) end
            cuts[#cuts + 1] = { x = bx, z = bz, node = near[bi], cut = best, reverse = reverse, i1 = t1,
                                radius = kmax > 0 and 1 / kmax or huge, drivable = kmax <= kLim * 1.08,
                                steerable = kmax <= 1.08 / (o.steerRadius or R), limited = limited }
        end
    end
    local pts = {}
    for i = 1, n do pts[i] = { x = xs[i], z = zs[i] } end
    if yield and work > 0 then yield(work) end
    return pts
end

local function nodeDist(g, a, b)
    local A, B = g.byId[a], g.byId[b]
    return sqrt((B.x - A.x) ^ 2 + (B.z - A.z) ^ 2)
end

--- the points from where the start node `n` is (projected onto them, near `lead` m along) on
local function from(pts, n, lead, o)
    local k0 = math.floor(lead / o.spacing) + 1
    local w = math.ceil(4 * o.maxCut / o.spacing) + 10
    local bd, bk, bx, bz = huge, 1, pts[1].x, pts[1].z
    for k = max(1, k0 - w), min(#pts - 1, k0 + w) do
        local a, b = pts[k], pts[k + 1]
        local dx, dz = b.x - a.x, b.z - a.z
        local l2 = dx * dx + dz * dz
        local u = 0
        if l2 > 1e-12 then
            u = ((n.x - a.x) * dx + (n.z - a.z) * dz) / l2
            if u < 0 then u = 0 elseif u > 1 then u = 1 end
        end
        local px, pz = a.x + dx * u, a.z + dz * u
        local d = (px - n.x) ^ 2 + (pz - n.z) ^ 2
        if d < bd then bd, bk, bx, bz = d, k, px, pz end
    end
    local out = { { x = bx, z = bz } }
    for k = bk + 1, #pts do
        if (pts[k].x - bx) ^ 2 + (pts[k].z - bz) ^ 2 > 1e-6 or k == #pts then out[#out + 1] = pts[k] end
    end
    return out, bk
end

function RouteCourse.build(g, nodes, opts)
    local o = {}
    for key, v in pairs(RouteCourse.DEFAULTS) do o[key] = v end
    for key, v in pairs(opts or {}) do o[key] = v end
    local R = o.minRadius
    local Rrev = o.reverseMinRadius or R * o.reverseFactor
    local AD = require("network.ADNetwork")
    local sections, cuts = {}, {}
    local i = 1
    while i < #nodes do
        local rev = AD.edgeKind(g, nodes[i], nodes[i + 1]) == "reverse"
        local j = i
        while j < #nodes and (AD.edgeKind(g, nodes[j], nodes[j + 1]) == "reverse") == rev do j = j + 1 end
        local ids = {}
        local lead = 0
        if i == 1 and not rev and o.before and #o.before > 0 then
            -- the way it came along (it stands at the start): a corner right at the start is rounded too
            for _, id in ipairs(o.before) do ids[#ids + 1] = id end
            for q = 2, #o.before do lead = lead + nodeDist(g, o.before[q - 1], o.before[q]) end
            lead = lead + nodeDist(g, o.before[#o.before], nodes[1])
        end
        for q = i, j do ids[#ids + 1] = nodes[q] end
        local first = #cuts + 1
        local pts = smooth(g, ids, rev and Rrev or R, o, rev, cuts)
        if lead > 0 then
            local bk
            pts, bk = from(pts, g.byId[nodes[1]], lead, o)
            -- (corners wholly on the way it came along are behind it: not its business)
            for q = #cuts, first, -1 do
                if cuts[q].i1 < bk then table.remove(cuts, q) end
            end
        end
        sections[#sections + 1] = { reverse = rev, points = pts }
        i = j
    end
    local maxCut = 0
    for _, c in ipairs(cuts) do maxCut = max(maxCut, c.cut) end
    return { sections = sections, cuts = cuts, maxCut = maxCut }
end

return RouteCourse
