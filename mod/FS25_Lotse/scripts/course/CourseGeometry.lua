--[[
FS25_Lotse - CourseGeometry
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Plain 2D helpers for the field course generator: polygons as lists of { x =, z = }, no engine calls.
tests/test_course_geometry.lua describes the behaviour.

Conventions (GIANTS): a vehicle facing +z has its left side at +x, so the left of a direction
(dx, dz) is (dz, -dx).
Row frame: u along the rows (direction r), w across them, growing toward the left of r.
]]

CourseGeometry = {}

local EPS = 1e-9

--- shoelace area, positive when the points run counter-clockwise in a plot with x right and z up
function CourseGeometry.signedArea(poly)
    local a = 0
    local n = #poly
    for i = 1, n do
        local p, q = poly[i], poly[i % n + 1]
        a = a + p.x * q.z - q.x * p.z
    end
    return a / 2
end

--- even-odd ray casting
function CourseGeometry.isInside(poly, x, z)
    local inside = false
    local n = #poly
    local j = n
    for i = 1, n do
        local a, b = poly[i], poly[j]
        if (a.z > z) ~= (b.z > z) then
            local xCross = a.x + (z - a.z) / (b.z - a.z) * (b.x - a.x)
            if x < xCross then
                inside = not inside
            end
        end
        j = i
    end
    return inside
end

--- GIANTS left of a direction
function CourseGeometry.leftOf(dx, dz)
    return dz, -dx
end

--- direction change at b when going a -> b -> c, 0..pi
function CourseGeometry.deflection(ax, az, bx, bz, cx, cz)
    local h1 = math.atan2(bz - az, bx - ax)
    local h2 = math.atan2(cz - bz, cx - bx)
    local d = math.abs(h2 - h1)
    if d > math.pi then
        d = 2 * math.pi - d
    end
    return d
end

--- distance of b from the line through a and c
local function deviation(a, b, c)
    local ex, ez = c.x - a.x, c.z - a.z
    local len = math.sqrt(ex * ex + ez * ez)
    if len < EPS then
        return math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    end
    return math.abs(ex * (b.z - a.z) - ez * (b.x - a.x)) / len
end

--- remove (closing) duplicates and nearly collinear vertices, as delivered by dense game field boundaries
---@param minDist number|nil m, closer points are merged (default 0.5)
---@param maxDeviation number|nil m, a vertex this close to the line through its neighbours is dropped (default 0.05)
function CourseGeometry.simplify(poly, minDist, maxDeviation)
    minDist = minDist or 0.5
    maxDeviation = maxDeviation or 0.05
    local pts = {}
    for _, p in ipairs(poly) do
        local last = pts[#pts]
        if last == nil or math.sqrt((p.x - last.x) ^ 2 + (p.z - last.z) ^ 2) >= minDist then
            table.insert(pts, { x = p.x, z = p.z })
        end
    end
    while #pts > 3 and math.sqrt((pts[1].x - pts[#pts].x) ^ 2 + (pts[1].z - pts[#pts].z) ^ 2) < minDist do
        table.remove(pts)
    end
    local changed = true
    while changed and #pts > 3 do
        changed = false
        local n = #pts
        for i = 1, n do
            local a, b, c = pts[(i - 2) % n + 1], pts[i], pts[i % n + 1]
            if deviation(a, b, c) < maxDeviation then
                table.remove(pts, i)
                changed = true
                break
            end
        end
    end
    return pts
end

--- intersection of the lines p + s * d and q + t * e, nil if parallel
local function intersectLines(px, pz, dx, dz, qx, qz, ex, ez)
    local den = dx * ez - dz * ex
    if math.abs(den) < EPS then
        return nil
    end
    local s = ((qx - px) * ez - (qz - pz) * ex) / den
    return px + s * dx, pz + s * dz
end

--- polygon shrunk by d metres (miter joins), grown for d < 0. Fails when an edge would vanish or flip.
---@return table|nil polygon, string|nil error
function CourseGeometry.offsetInward(poly, d)
    local n = #poly
    local out = {}
    if d == 0 then
        for i = 1, n do
            out[i] = { x = poly[i].x, z = poly[i].z }
        end
        return out
    end
    local ccw = CourseGeometry.signedArea(poly) > 0
    -- offset lines: base point and direction per edge
    local lines = {}
    for i = 1, n do
        local a, b = poly[i], poly[i % n + 1]
        local ex, ez = b.x - a.x, b.z - a.z
        local len = math.sqrt(ex * ex + ez * ez)
        ex, ez = ex / len, ez / len
        local nx, nz
        if ccw then
            nx, nz = -ez, ex
        else
            nx, nz = ez, -ex
        end
        lines[i] = { x = a.x + d * nx, z = a.z + d * nz, ex = ex, ez = ez }
    end
    for i = 1, n do
        local l1, l2 = lines[(i - 2) % n + 1], lines[i]
        local x, z = intersectLines(l1.x, l1.z, l1.ex, l1.ez, l2.x, l2.z, l2.ex, l2.ez)
        if x == nil then
            x, z = l2.x, l2.z
        end
        out[i] = { x = x, z = z }
    end
    for i = 1, n do
        local a, b = out[i], out[i % n + 1]
        local dot = (b.x - a.x) * lines[i].ex + (b.z - a.z) * lines[i].ez
        if dot <= EPS then
            return nil, string.format("field too small for an offset of %.1f m", d)
        end
    end
    if (CourseGeometry.signedArea(out) > 0) ~= ccw then
        return nil, string.format("field too small for an offset of %.1f m", d)
    end
    return out
end

--- heading (atan2(dz, dx)) of the longest edge
function CourseGeometry.longestEdgeAngle(poly)
    local best, angle = -1, 0
    local n = #poly
    for i = 1, n do
        local a, b = poly[i], poly[i % n + 1]
        local len = (b.x - a.x) ^ 2 + (b.z - a.z) ^ 2
        if len > best then
            best = len
            angle = math.atan2(b.z - a.z, b.x - a.x)
        end
    end
    return angle
end

--- row frame for rows with heading `angle` (direction (cos, sin) in x, z)
function CourseGeometry.frame(angle)
    local rx, rz = math.cos(angle), math.sin(angle)
    local px, pz = CourseGeometry.leftOf(rx, rz)
    return { rx = rx, rz = rz, px = px, pz = pz }
end

function CourseGeometry.toFrame(f, x, z)
    return x * f.rx + z * f.rz, x * f.px + z * f.pz
end

function CourseGeometry.fromFrame(f, u, w)
    return u * f.rx + w * f.px, u * f.rz + w * f.pz
end

--- where the line w = const crosses the polygon outline, sorted by u: { u, edge, t, x, z }
--- (edge = index of the edge's start vertex, t = 0..1 along it)
function CourseGeometry.lineHits(poly, f, w)
    local hits = {}
    local n = #poly
    for i = 1, n do
        local a, b = poly[i], poly[i % n + 1]
        local ua, wa = CourseGeometry.toFrame(f, a.x, a.z)
        local ub, wb = CourseGeometry.toFrame(f, b.x, b.z)
        if (wa > w) ~= (wb > w) then
            local t = (w - wa) / (wb - wa)
            table.insert(hits, { u = ua + t * (ub - ua), edge = i, t = t,
                                 x = a.x + t * (b.x - a.x), z = a.z + t * (b.z - a.z) })
        end
    end
    table.sort(hits, function(h1, h2)
        return h1.u < h2.u
    end)
    return hits
end

--- pieces of the line w = const inside the polygon, as sorted { u0, u1 } pairs
function CourseGeometry.lineIntervals(poly, f, w)
    local hits = CourseGeometry.lineHits(poly, f, w)
    local intervals = {}
    for i = 1, #hits - 1, 2 do
        if hits[i + 1].u - hits[i].u > EPS then
            table.insert(intervals, { hits[i].u, hits[i + 1].u })
        end
    end
    return intervals
end

--- closest point on the polygon outline: x, z, edge (index of its start vertex), t (0..1 along the edge), dist
function CourseGeometry.nearestOnPolygon(poly, x, z)
    local best
    local n = #poly
    for i = 1, n do
        local a, b = poly[i], poly[i % n + 1]
        local ex, ez = b.x - a.x, b.z - a.z
        local len2 = ex * ex + ez * ez
        local t = 0
        if len2 > 0 then
            t = math.max(0, math.min(1, ((x - a.x) * ex + (z - a.z) * ez) / len2))
        end
        local px, pz = a.x + t * ex, a.z + t * ez
        local dist = math.sqrt((x - px) ^ 2 + (z - pz) ^ 2)
        if best == nil or dist < best.dist - EPS then
            best = { x = px, z = pz, edge = i, t = t, dist = dist }
        end
    end
    return best
end

--- points from a (exclusive) to b (inclusive), at most maxStep apart, evenly spaced
function CourseGeometry.densify(ax, az, bx, bz, maxStep)
    local len = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
    local pts = {}
    if len < EPS then
        return pts
    end
    local n = math.ceil(len / maxStep - 1e-9)
    for i = 1, n do
        local s = i / n
        table.insert(pts, { x = ax + s * (bx - ax), z = az + s * (bz - az) })
    end
    return pts
end
