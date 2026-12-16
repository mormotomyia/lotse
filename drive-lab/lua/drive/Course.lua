--[[
drive-lab - Course
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What the user draws: sections, each a polyline driven in one direction; where two sections meet the vehicle stops and
changes direction (a cusp). tests/test_course.lua describes it.

Course.new(sections, { spacing = 0.5, roundCorners = r, yield, yieldEvery = 2000 })
    -> { sections = { { reverse, points, length } }, length }
  yield(steps, kb, ahead): called every yieldEvery steps of work and at the end with the rest (a planner in time
  slices hands the time on): a step is a point made, its heading or its curvature worked out (3 per point); kb: KB
  made since the last call (Course.POINT_KB a point); ahead: the KB the next step makes at once (a section's list of
  points made at its size), so the planner may hand on before it
  sections[i] = { reverse = bool, points = { {x, z}, ... } } or { reverse = bool, xs = { x... }, zs = { z... }, n }
  (flat: drive.RouteCourse's sections, read without a table per point)
  points after resampling: { x, z, s (m from the section's start), yaw (direction of travel), curvature (1/m, > 0
  left in the direction of travel) }
  roundCorners: every corner of a polyline is replaced by a circular arc of that radius (as far as the neighbouring
  segments allow), so no vehicle has to drive a sharp corner.
Course.project(section, x, z, hint) -> { s, lateral (m, > 0 left of the direction of travel), index, yaw (of the piece it is
  on), heading (the course's where it is: between its points' headings), curvature }
]]

local Course = {}

local function dist(a, b)
    return math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
end

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end

--- the polyline with its corners replaced by arcs of radius r (as far as the segments allow)
local function rounded(pts, r)
    if r == nil or r <= 0 or #pts < 3 then
        return pts
    end
    local out = { pts[1] }
    for i = 2, #pts - 1 do
        local a, b, c = pts[i - 1], pts[i], pts[i + 1]
        local la, lc = dist(a, b), dist(b, c)
        if la < 1e-9 or lc < 1e-9 then
            table.insert(out, b)
        else
            local ux, uz = (a.x - b.x) / la, (a.z - b.z) / la     -- from the corner back along the first segment
            local vx, vz = (c.x - b.x) / lc, (c.z - b.z) / lc     -- from the corner on along the second
            local cosTheta = math.max(-1, math.min(1, ux * vx + uz * vz))
            local theta = math.acos(cosTheta)                     -- the angle at the corner
            if theta > math.pi - 1e-3 then
                table.insert(out, b)                              -- (almost) straight on
            else
                local t = r / math.tan(theta / 2)                 -- the arc's tangent points from the corner
                local maxT = math.min(la / 2, lc / 2)
                local rr = r
                if t > maxT then
                    t = maxT
                    rr = t * math.tan(theta / 2)
                end
                local p1 = { x = b.x + ux * t, z = b.z + uz * t }
                local p2 = { x = b.x + vx * t, z = b.z + vz * t }
                -- the centre along the bisector
                local bx, bz = ux + vx, uz + vz
                local bl = math.sqrt(bx * bx + bz * bz)
                local d = rr / math.sin(theta / 2)
                local cx, cz = b.x + bx / bl * d, b.z + bz / bl * d
                local a1 = math.atan2(p1.x - cx, p1.z - cz)
                local a2 = math.atan2(p2.x - cx, p2.z - cz)
                local da = normalise(a2 - a1)
                local n = math.max(2, math.ceil(math.abs(da) * rr / 0.25))
                for k = 0, n do
                    local ang = a1 + da * k / n
                    table.insert(out, { x = cx + math.sin(ang) * rr, z = cz + math.cos(ang) * rr })
                end
            end
        end
    end
    table.insert(out, pts[#pts])
    return out
end

-- (Allocation, lesson 4: a course of a tour across the map has up to 13000 points; a planner makes it in time slices
-- while the game runs, so what it makes is made once: each point is one table with all its fields from the start
-- (a field added later makes the table grow: twice the memory work, and the garbage collector's work that comes
-- with it lands in the frame), the polyline it is made from is read from flat arrays.)

local sqrt, atan2, max, min = math.sqrt, math.atan2, math.max, math.min
-- (an array made at its full size at once where LuaJIT allows it: no growing by doubling, no copies)
local okNew, tableNew = pcall(require, "table.new")
local newArray = okNew and function(n) return tableNew(n, 0) end or function() return {} end

--- a section's polyline as flat arrays xs, zs and its number of points: drive.RouteCourse gives them so (xs, zs, n),
--- drawn sections as points (rounded first if asked)
local function polyline(sec, r)
    if sec.xs and (r == nil or r <= 0) then return sec.xs, sec.zs, sec.n or #sec.xs end
    local pts = rounded(sec.points, r)
    local xs, zs = {}, {}
    for i = 1, #pts do xs[i], zs[i] = pts[i].x, pts[i].z end
    return xs, zs, #pts
end

--- the planner's hand-over (y: { yield, every, count, kb }): `steps` steps of work done, `kb` KB made; yields
--- every y.every steps (now: at once): y.yield(steps, kb) (a step: a point made, or one worked out once more)
local function step(y, steps, kb, now)
    local c, k = y.count + steps, y.kb + kb
    if c >= y.every or now then
        y.yield(c, k)
        c, k = 0, 0
    end
    y.count, y.kb = c, k
end

--- the course's points: resampled every `spacing` m along the polyline (xs, zs, np points) -> points, n, length.
--- Each point { x, z, s, yaw, curvature } (yaw and curvature filled in by annotate).
local function resample(xs, zs, np, spacing, y)
    -- (the list at its size: the polyline's length over the spacing, the ends)
    local total = 0
    for i = 2, np do total = total + sqrt((xs[i] - xs[i - 1]) ^ 2 + (zs[i] - zs[i - 1]) ^ 2) end
    local size = math.floor(total / spacing) + 2
    -- (a lump: announced before (the planner may hand on first), counted at once)
    if y then
        y.yield(y.count + np / 20, y.kb, size * 0.008)
        y.count, y.kb = 0, 0
    end
    local out = newArray(size)
    if y then step(y, 0, size * 0.008, true) end
    out[1] = { x = xs[1], z = zs[1], s = 0, yaw = 0, curvature = 0 }
    local n = 1
    local s, nextS = 0, spacing
    local kb = Course.POINT_KB
    for i = 2, np do
        local ax, az, bx, bz = xs[i - 1], zs[i - 1], xs[i], zs[i]
        local len = sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
        if len > 1e-9 then
            while nextS <= s + len - 1e-9 do
                local f = (nextS - s) / len
                n = n + 1
                out[n] = { x = ax + (bx - ax) * f, z = az + (bz - az) * f, s = nextS, yaw = 0, curvature = 0 }
                nextS = nextS + spacing
                if y then step(y, 1, kb) end
            end
            s = s + len
        end
    end
    local lx, lz, p = xs[np], zs[np], out[n]
    if sqrt((lx - p.x) ^ 2 + (lz - p.z) ^ 2) > 1e-6 then
        n = n + 1
        out[n] = { x = lx, z = lz, s = s, yaw = 0, curvature = 0 }
    end
    return out, n, s
end

--- heading (direction of travel) and curvature at every point (curvature: from the circle through the points
--- `reach` m before and after it: drawn arcs are chords, their resampled points are not quite on the circle)
local function annotate(pts, n, spacing, y)
    local k = max(1, math.floor(1.5 / spacing + 0.5))
    for i = 1, n do
        if y then step(y, 1, 0) end
        local a = pts[max(1, i - 1)]
        local b = pts[min(n, i + 1)]
        pts[i].yaw = atan2(b.x - a.x, b.z - a.z)
    end
    -- the points k each way: the circle through them; the ends (fewer than k points beyond): as the nearest that has
    -- one (none: 0)
    local first, last = 1 + k, n - k
    for i = first, last do
        if y then step(y, 1, 0) end
        local a, b, c = pts[i - k], pts[i], pts[i + k]
        local ab, bc, ca = dist(a, b), dist(b, c), dist(c, a)
        local cross = (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
        -- facing +z the left is +x: a left turn has a negative cross product in this (x, z) order
        b.curvature = (ab * bc * ca) > 1e-12 and (2 * -cross / (ab * bc * ca)) or 0
    end
    if first <= last then
        local kFirst, kLast = pts[first].curvature, pts[last].curvature
        for i = 1, first - 1 do pts[i].curvature = kFirst end
        for i = last + 1, n do pts[i].curvature = kLast end
    end
    -- (else every point keeps 0)
end

--- KB a point of a course takes (a table with its five fields, LuaJIT 2.1; its place in the list: 8 bytes more)
Course.POINT_KB = 0.25

function Course.new(sections, opts)
    opts = opts or {}
    local spacing = opts.spacing or 0.5
    local course = { sections = {}, length = 0 }
    local y = opts.yield and { yield = opts.yield, every = opts.yieldEvery or 2000, count = 0, kb = 0 } or nil
    for i, sec in ipairs(sections) do
        local xs, zs, np = polyline(sec, opts.roundCorners)
        local samples, n, length = resample(xs, zs, np, spacing, y)
        annotate(samples, n, spacing, y)
        course.sections[i] = { reverse = sec.reverse == true, points = samples, length = length }
        course.length = course.length + length
    end
    if y and y.count > 0 then y.yield(y.count, y.kb) end
    return course
end
--- the nearest point of the section to (x, z) (from `hint` on, searching `window` points each way)
function Course.project(section, x, z, hint, window)
    local pts = section.points
    local from, to = 1, #pts - 1
    if hint then
        window = window or 40
        from, to = math.max(1, hint - window), math.min(#pts - 1, hint + window)
    end
    -- (the best so far in locals, not a table per better point: this runs for every vehicle every frame)
    local bestD2, bestI, bestU, bestX, bestZ
    for i = from, math.max(from, to) do
        local a, b = pts[i], pts[i + 1] or pts[i]
        local ax, az = a.x, a.z
        local dx, dz = b.x - ax, b.z - az
        local l2 = dx * dx + dz * dz
        local u = 0
        if l2 > 1e-12 then
            u = ((x - ax) * dx + (z - az) * dz) / l2
            if u < 0 then u = 0 elseif u > 1 then u = 1 end
        end
        local px, pz = ax + dx * u, az + dz * u
        local ex, ez = x - px, z - pz
        local d2 = ex * ex + ez * ez
        if bestI == nil or d2 < bestD2 then
            bestD2, bestI, bestU, bestX, bestZ = d2, i, u, px, pz
        end
    end
    local a, b = pts[bestI], pts[bestI + 1] or pts[bestI]
    local yaw = math.atan2(b.x - a.x, b.z - a.z)
    if b == a then yaw = a.yaw end
    -- left of the direction of travel: facing +z the left is +x, i.e. (cos yaw, -sin yaw)
    local lx, lz = math.cos(yaw), -math.sin(yaw)
    local lateral = (x - bestX) * lx + (z - bestZ) * lz
    local s = a.s + (b.s - a.s) * bestU
    local curvature = a.curvature + (b.curvature - a.curvature) * bestU
    -- (on a bend the piece's heading jumps at every point: the heading where it is goes on smoothly between them)
    local heading = yaw
    if b ~= a and a.yaw and b.yaw then heading = a.yaw + normalise(b.yaw - a.yaw) * bestU end
    return { s = s, lateral = lateral, index = bestI, yaw = yaw, heading = heading, curvature = curvature, x = bestX, z = bestZ }
end

--- the curvature of the section at s
function Course.curvatureAt(section, s)
    local pts = section.points
    if s <= 0 then return pts[1].curvature end
    if s >= section.length then return pts[#pts].curvature end
    local lo, hi = 1, #pts
    while hi - lo > 1 do
        local mid = math.floor((lo + hi) / 2)
        if pts[mid].s <= s then lo = mid else hi = mid end
    end
    local a, b = pts[lo], pts[hi]
    local f = (b.s - a.s) > 1e-12 and (s - a.s) / (b.s - a.s) or 0
    return a.curvature + (b.curvature - a.curvature) * f
end

return Course
