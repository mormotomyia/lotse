--[[
drive-lab - make_courses
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Writes the drawn-course challenges of stage 1 of the user's scenario catalogue (challenges/s1-*.json): waves for the
rig and the chopper, tighter waves, a wavy lane between walls, and waves backwards.

  cd drive-lab && luajit tools/make_courses.lua            writes the challenges
  cd drive-lab && luajit tools/make_courses.lua measure    also runs each one (Lab.run) and prints what it achieved,
                                                           for the lane the swept width left and right of its centre

A wave is x = (A/2)(1 - cos(2 pi u / lambda)) along z (A the swing, lambda the wave length); it starts and ends on
x = 0 heading +z. Every course starts at (0, 0) heading +z with a 20 m straight and ends with one.
The courses are cubic Bezier curves as the web page draws them (anchors with in and out handles, absolute
positions): an anchor every lambda/8 with its handles along the tangent (the cubic Hermite curve, which follows the
wave within a few mm). "points" are the curves sampled exactly as the page does it (function sample in
web/index.html), so the page shows what the Lab drives.
]]

local script = (arg and arg[0] or "tools/make_courses.lua"):gsub("\\", "/")
local toolsDir = script:match("^(.*)/[^/]*$") or "."
local LAB = toolsDir:gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path

local Json = require("Json")

local MEASURE = arg and arg[1] == "measure"

---------------------------------------------------------------------------------------------------------------------
-- the centre line: straight, waves, straight
---------------------------------------------------------------------------------------------------------------------

--- a course along z: { length, x(u), dx(u) (dx/du), knots (u of the anchors) }
local function waveCourse(swing, lambda, waves, straight, perWave)
    local z0, z1 = straight, straight + waves * lambda
    local k = 2 * math.pi / lambda
    local function x(u)
        if u <= z0 or u >= z1 then return 0 end
        return swing / 2 * (1 - math.cos(k * (u - z0)))
    end
    local function dx(u)
        if u <= z0 or u >= z1 then return 0 end
        return swing / 2 * k * math.sin(k * (u - z0))
    end
    local knots = { 0 }
    for i = 0, waves * perWave do
        table.insert(knots, z0 + lambda * i / perWave)
    end
    table.insert(knots, z1 + straight)
    return { length = z1 + straight, x = x, dx = dx, knots = knots, swing = swing, lambda = lambda }
end

local function r4(v)
    return math.floor(v * 10000 + 0.5) / 10000
end

--- Bezier anchors through the curve at its knots, handles along the tangent at a third of the knot spacing
local function anchors(c)
    local out = {}
    local ks = c.knots
    for i, u in ipairs(ks) do
        local x, dx = c.x(u), c.dx(u)
        local before = i > 1 and (u - ks[i - 1]) / 3 or 0
        local after = i < #ks and (ks[i + 1] - u) / 3 or 0
        table.insert(out, { x = r4(x), z = r4(u),
                            ix = r4(x - dx * before), iz = r4(u - before),
                            ox = r4(x + dx * after), oz = r4(u + after) })
    end
    return out
end

--- the page's function sample (web/index.html): every Bezier in max(8, ceil(chord / 0.5)) steps
local function sample(a)
    local out = { { x = a[1].x, z = a[1].z } }
    for i = 2, #a do
        local p0, p3 = a[i - 1], a[i]
        local n = math.max(8, math.ceil(math.sqrt((p3.x - p0.x) ^ 2 + (p3.z - p0.z) ^ 2) / 0.5))
        for k = 1, n do
            local t = k / n
            local u = 1 - t
            table.insert(out, { x = r4(u * u * u * p0.x + 3 * u * u * t * p0.ox + 3 * u * t * t * p3.ix + t * t * t * p3.x),
                                z = r4(u * u * u * p0.z + 3 * u * u * t * p0.oz + 3 * u * t * t * p3.iz + t * t * t * p3.z) })
        end
    end
    return out
end

--- how far the sampled Bezier is off the true curve at most (m)
local function bezierError(c, pts)
    local worst = 0
    for _, p in ipairs(pts) do
        -- the curve is a function of z with a gentle slope: the x difference over sqrt(1 + slope^2) is the distance
        local slope = c.dx(p.z)
        worst = math.max(worst, math.abs(p.x - c.x(p.z)) / math.sqrt(1 + slope * slope))
    end
    return worst
end

---------------------------------------------------------------------------------------------------------------------
-- the lane's walls
---------------------------------------------------------------------------------------------------------------------

--- one wall: a polygon `thickness` m thick, its inner edge `offset` m beside the centre line (> 0 left, i.e. +x),
--- from z = from to z = to (straight on beyond the course), a vertex every `step` m
local function wall(c, offset, thickness, from, to, step)
    local side = offset > 0 and 1 or -1
    local inner, outer = {}, {}
    local n = math.ceil((to - from) / step)
    for i = 0, n do
        local u = from + (to - from) * i / n
        local x, dx = c.x(u), c.dx(u)
        local l = math.sqrt(1 + dx * dx)
        local nx, nz = 1 / l, -dx / l              -- left of +z travel: (cos yaw, -sin yaw)
        table.insert(inner, { x = r4(x + nx * offset), z = r4(u + nz * offset) })
        local o = offset + side * thickness
        table.insert(outer, { x = r4(x + nx * o), z = r4(u + nz * o) })
    end
    local poly = {}
    for i = 1, #inner do table.insert(poly, inner[i]) end
    for i = #outer, 1, -1 do table.insert(poly, outer[i]) end
    return poly
end

---------------------------------------------------------------------------------------------------------------------
-- writing: readable JSON (objects one key per line, small flat objects such as points on one line)
---------------------------------------------------------------------------------------------------------------------

local function isFlat(v)
    if type(v) ~= "table" then return true end
    for _, e in pairs(v) do
        if type(e) == "table" then return false end
    end
    return true
end

local function pretty(v, indent)
    indent = indent or ""
    if isFlat(v) then
        return Json.encode(v)
    end
    local inner = indent .. "  "
    local parts = {}
    if #v > 0 then
        -- arrays of flat objects (points): several per line
        local allFlat = true
        for _, e in ipairs(v) do
            if not isFlat(e) then allFlat = false end
        end
        if allFlat then
            local line, lines = {}, {}
            for i, e in ipairs(v) do
                table.insert(line, Json.encode(e))
                if #line == 4 or i == #v then
                    table.insert(lines, inner .. table.concat(line, ", "))
                    line = {}
                end
            end
            return "[\n" .. table.concat(lines, ",\n") .. "\n" .. indent .. "]"
        end
        for _, e in ipairs(v) do
            table.insert(parts, inner .. pretty(e, inner))
        end
        return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
    end
    local keys = {}
    for k in pairs(v) do table.insert(keys, k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
        table.insert(parts, inner .. Json.encode(k) .. ": " .. pretty(v[k], inner))
    end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

local function write(name, challenge)
    local path = LAB .. "/challenges/" .. name .. ".json"
    local f = assert(io.open(path, "wb"))
    f:write(pretty(challenge), "\n")
    f:close()
    -- it must read back as it was written
    local g = assert(io.open(path, "rb"))
    local back = Json.decode(g:read("*a"))
    g:close()
    assert(#back.drawn[1].points == #challenge.drawn[1].points, name .. ": did not read back")
    print("wrote " .. path)
end

---------------------------------------------------------------------------------------------------------------------
-- the challenges
---------------------------------------------------------------------------------------------------------------------

local function make(c, vehicle, reverse, limits, description, obstacles)
    local a = anchors(c)
    local section = { reverse = reverse, anchors = a, points = sample(a) }
    return {
        vehicle = vehicle,
        drawn = { section },
        sections = { section },
        limits = limits,
        obstacles = obstacles or {},
        waypoints = {},
        gap = 1,
        description = description,
    }, c
end

-- the lane: half its width from the centre line to each wall (found with `measure`: the swept width of the rig on
-- this course, the bigger side, plus 0.5 m spare)
local LANE_HALF_WIDTH = 2.65
local WALL_THICKNESS = 1.0
-- the trailer's cut-in on the lane (measured with `measure`), named in its description
local LANE_CUT_IN = "In the bends the trailer cuts inside by up to 0.64 m (its axle off the centre line), so the rig "
        .. "(3 m wide) sweeps 2.14 m to each side of the centre line: 4.3 m wide at least, plus 0.5 m spare on each side."

local lane = waveCourse(8, 60, 3, 20, 8)

local CHALLENGES = {
    { name = "s1-1-waves-rig", make = function()
        return make(waveCourse(10, 50, 3, 20, 8), "rig", false,
                { lateral = 0.2, articulation = 30, endPosition = 0.3, endHeading = 1, maxTime = 90 },
                "Rig forwards: 20 m straight, three waves (swing 10 m, wave length 50 m, smallest radius 12.7 m), "
                .. "20 m straight. The tractor's rear axle follows the line.")
    end },
    { name = "s1-2-waves-chopper", make = function()
        return make(waveCourse(10, 50, 3, 20, 8), "chopper", false,
                { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 90 },
                "Chopper forwards on the same waves as s1-1 (swing 10 m, wave length 50 m, smallest radius 12.7 m). "
                .. "Its front axle follows the line.")
    end },
    { name = "s1-3-tight-waves-rig", make = function()
        return make(waveCourse(8, 36, 3, 20, 8), "rig", false,
                { lateral = 0.35, articulation = 35, endPosition = 0.3, endHeading = 1, maxTime = 75 },
                "Rig forwards on tighter waves: swing 8 m, wave length 36 m, smallest radius 8.2 m (the tractor "
                .. "turns 6 m at most). The tractor's rear axle follows the line.")
    end },
    { name = "s1-4-wavy-lane-rig", make = function()
        local from, to = -15, lane.length + 6
        local obstacles = {
            wall(lane, LANE_HALF_WIDTH, WALL_THICKNESS, from, to, 1),
            wall(lane, -LANE_HALF_WIDTH, WALL_THICKNESS, from, to, 1),
        }
        return make(lane, "rig", false,
                { lateral = 0.15, articulation = 20, endPosition = 0.3, endHeading = 1, maxTime = 100 },
                string.format("Rig forwards along the centre of a lane %.1f m wide whose walls follow gentle waves "
                .. "(swing 8 m, wave length 60 m, smallest radius 22.8 m). Touching a wall fails. %s", 2 * LANE_HALF_WIDTH,
                LANE_CUT_IN),
                obstacles)
    end },
    { name = "s1-5-waves-backwards-rig", make = function()
        return make(waveCourse(6, 60, 3, 20, 8), "rig", true,
                { trailerLateral = 0.15, articulation = 20, endPosition = 0.3, endHeading = 1, maxTime = 180 },
                "Rig backwards on gentle waves (swing 6 m, wave length 60 m, smallest radius 30 m). The course is "
                .. "the trailer's way: its axle follows the line.")
    end },
}


---------------------------------------------------------------------------------------------------------------------
-- measuring
---------------------------------------------------------------------------------------------------------------------

local function boxPoints(x, z, yaw, front, rear, width, step)
    local fx, fz = math.sin(yaw), math.cos(yaw)
    local lx, lz = fz, -fx
    local out = {}
    local nl = math.ceil((front + rear) / step)
    local nw = math.ceil(width / step)
    for a = 0, nl do
        local along = -rear + (front + rear) * a / nl
        for w = 0, nw do
            if a == 0 or a == nl or w == 0 or w == nw then
                local across = -width / 2 + width * w / nw
                table.insert(out, { x + fx * along + lx * across, z + fz * along + lz * across })
            end
        end
    end
    return out
end

--- the lateral offset of (x, z) from the centre line of course c (> 0 left), by a search on a fine polyline
local function lateralOf(line, x, z)
    local best, lat = math.huge, 0
    for i = 1, #line - 1 do
        local a, b = line[i], line[i + 1]
        local dx, dz = b[1] - a[1], b[2] - a[2]
        local l2 = dx * dx + dz * dz
        local u = math.max(0, math.min(1, ((x - a[1]) * dx + (z - a[2]) * dz) / l2))
        local px, pz = a[1] + dx * u, a[2] + dz * u
        local d2 = (x - px) ^ 2 + (z - pz) ^ 2
        if d2 < best then
            best = d2
            local l = math.sqrt(l2)
            lat = ((x - px) * dz / l - (z - pz) * dx / l)      -- left of (dx, dz): (dz, -dx)
        end
    end
    return lat
end

local function measure(name, challenge, c)
    local Lab = require("Lab")
    local Vehicles = require("sim.Vehicles")
    local r = Lab.run(challenge, { previewEvery = 1e9 })
    local m = r.metrics
    local lats = {}
    for i, s in ipairs(m.sections) do
        table.insert(lats, string.format("section %d %s %.3f m", i, s.reverse and "backwards" or "forwards", s.worstLateral))
    end
    print(string.format("%s: passed=%s time=%.1f s, %s, articulation %.1f deg, end %.3f m %.2f deg, clearance %s%s",
            name, tostring(r.passed), m.time, table.concat(lats, ", "), m.worstArticulation, m.endPosition,
            m.endHeading, m.minClearance and string.format("%.3f m", m.minClearance) or "-",
            #r.failures > 0 and ("; FAILURES: " .. table.concat(r.failures, "; ")) or ""))
    print(string.format("  Bezier vs true curve: %.4f m", bezierError(c, challenge.drawn[1].points)))
    if challenge.vehicle == "rig" and #challenge.obstacles > 0 then
        -- the swept width left and right of the centre line, and how far the trailer's axle is off it
        local line = {}
        for u = -15, c.length + 6, 0.25 do table.insert(line, { c.x(u), u }) end
        local R = Vehicles.RIG
        local maxL, maxR, trailerOff = 0, 0, 0
        for _, s in ipairs(r.samples) do
            if s.tx then
                local pts = boxPoints(s.x, s.z, s.yaw, R.tractorFront, R.tractorRear, R.tractorWidth, 0.25)
                for _, p in ipairs(boxPoints(s.tx, s.tz, s.tyaw, R.trailerFront, R.trailerRear, R.trailerWidth, 0.25)) do
                    table.insert(pts, p)
                end
                for _, p in ipairs(pts) do
                    local l = lateralOf(line, p[1], p[2])
                    maxL, maxR = math.max(maxL, l), math.max(maxR, -l)
                end
                if s.tz > 0 and s.tz < c.length then
                    trailerOff = math.max(trailerOff, math.abs(lateralOf(line, s.tx, s.tz)))
                end
            end
        end
        print(string.format("  swept: %.3f m left, %.3f m right of the centre line; trailer axle off it up to %.3f m",
                maxL, maxR, trailerOff))
    end
end

for _, ch in ipairs(CHALLENGES) do
    local challenge, c = ch.make()
    write(ch.name, challenge)
    if MEASURE then
        measure(ch.name, challenge, c)
    end
end
