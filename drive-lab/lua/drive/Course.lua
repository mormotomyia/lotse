--[[
drive-lab - Course
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What the user draws: sections, each a polyline driven in one direction; where two sections meet the vehicle stops and
changes direction (a cusp). tests/test_course.lua describes it.

Course.new(sections, { spacing = 0.5, roundCorners = r, yield, yieldEvery = 2000 })
    -> { sections = { { reverse, points, length } }, length }
  yield(points): called every yieldEvery points made (a planner in time slices hands the time on)
  sections[i] = { reverse = bool, points = { {x, z}, ... } }
  points after resampling: { x, z, s (m from the section's start), yaw (direction of travel), curvature (1/m, > 0
  left in the direction of travel) }
  roundCorners: every corner of a polyline is replaced by a circular arc of that radius (as far as the neighbouring
  segments allow), so no vehicle has to drive a sharp corner.
Course.project(section, x, z, hint) -> { s, lateral (m, > 0 left of the direction of travel), index, yaw, curvature }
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

--- resampled every `spacing` m along the polyline (tick(): once per point made, or nil)
local function resample(pts, spacing, tick)
    local out = { { x = pts[1].x, z = pts[1].z, s = 0 } }
    local s, nextS = 0, spacing
    for i = 2, #pts do
        local a, b = pts[i - 1], pts[i]
        local len = dist(a, b)
        if len > 1e-9 then
            while nextS <= s + len - 1e-9 do
                local f = (nextS - s) / len
                table.insert(out, { x = a.x + (b.x - a.x) * f, z = a.z + (b.z - a.z) * f, s = nextS })
                nextS = nextS + spacing
                if tick then tick() end
            end
            s = s + len
        end
    end
    local last = pts[#pts]
    if dist(out[#out], last) > 1e-6 then
        table.insert(out, { x = last.x, z = last.z, s = s })
    end
    return out, s
end

--- heading (direction of travel) and curvature at every point (curvature: from the circle through the points
--- `reach` m before and after it: drawn arcs are chords, their resampled points are not quite on the circle)
local function annotate(pts, spacing, tick)
    local n = #pts
    local k = math.max(1, math.floor(1.5 / spacing + 0.5))
    for i = 1, n do
        if tick then tick() end
        local a = pts[math.max(1, i - 1)]
        local b = pts[math.min(n, i + 1)]
        pts[i].yaw = math.atan2(b.x - a.x, b.z - a.z)
    end
    for i = 1, n do
        if i - k < 1 or i + k > n then
            pts[i].curvature = nil
        else
            local a, b, c = pts[i - k], pts[i], pts[i + k]
            local ab, bc, ca = dist(a, b), dist(b, c), dist(c, a)
            local cross = (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
            -- facing +z the left is +x: a left turn has a negative cross product in this (x, z) order
            local k = (ab * bc * ca) > 1e-12 and (2 * -cross / (ab * bc * ca)) or 0
            pts[i].curvature = k
        end
    end
    -- the ends: as the nearest point that has one
    local first, last
    for i = 1, n do
        if pts[i].curvature then first = first or i; last = i end
    end
    for i = 1, n do
        if pts[i].curvature == nil then
            pts[i].curvature = first and pts[i < first and first or last].curvature or 0
        end
    end
end

function Course.new(sections, opts)
    opts = opts or {}
    local spacing = opts.spacing or 0.5
    local course = { sections = {}, length = 0 }
    local tick
    if opts.yield then
        local every, count, yield = opts.yieldEvery or 2000, 0, opts.yield
        tick = function()
            count = count + 1
            if count >= every then yield(count) count = 0 end
        end
    end
    for _, sec in ipairs(sections) do
        local pts = rounded(sec.points, opts.roundCorners)
        local samples, length = resample(pts, spacing, tick)
        annotate(samples, spacing, tick)
        table.insert(course.sections, { reverse = sec.reverse == true, points = samples, length = length })
        course.length = course.length + length
    end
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
    return { s = s, lateral = lateral, index = bestI, yaw = yaw, curvature = curvature, x = bestX, z = bestZ }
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
