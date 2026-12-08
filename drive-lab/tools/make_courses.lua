--[[
drive-lab - make_courses
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Writes the drawn-course challenges of stage 1 of the user's scenario catalogue (challenges/s1-*.json): waves for the
rig and the chopper, tighter waves, a wavy lane between walls, and waves backwards. Each rig challenge is written
once per rig of RIGS: the lab's placeholder rig ("s1-1-waves-rig") and the user's real tractors and trailers
("s1-1-waves-fendt1050-cargos750"), with the challenge's "tractor" and "trailer".

  cd drive-lab && luajit tools/make_courses.lua [name ...]           writes the challenges (no name: all of them; a
                                                                     rig challenge's base, e.g. s1-1-waves: all rigs)
  cd drive-lab && luajit tools/make_courses.lua measure [name ...]   also runs each one (Lab.run) and prints what it
                                                                     achieved, for the lane the swept width left and
                                                                     right of its centre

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

--- the rigs each rig challenge is made with: the lab's placeholder rig (the files "...-rig", as they were) and the
--- user's real rigs (decided by the user 2026-12-08: he drives the Cargos 750 and looks at the 760, behind a Fendt 1050
--- or a Claas Axion 960)
local RIGS = {
    { key = "rig", label = "Rig" },
    { key = "fendt1050-cargos750", tractor = "fendt1050", trailer = "cargos750",
      label = "Rig (Fendt 1050 Vario + Claas Cargos 750)" },
    { key = "fendt1050-cargos760", tractor = "fendt1050", trailer = "cargos760",
      label = "Rig (Fendt 1050 Vario + Claas Cargos 760)" },
    { key = "axion960-cargos760", tractor = "axion960", trailer = "cargos760",
      label = "Rig (Claas Axion 960 + Claas Cargos 760)" },
}

local function make(c, vehicle, reverse, limits, description, obstacles, rig)
    local a = anchors(c)
    local section = { reverse = reverse, anchors = a, points = sample(a) }
    return {
        vehicle = vehicle,
        tractor = rig and rig.tractor,
        trailer = rig and rig.trailer,
        drawn = { section },
        sections = { section },
        limits = limits,
        obstacles = obstacles or {},
        waypoints = {},
        gap = 1,
        description = description,
    }, c
end

--- the rig's data (its tractor and trailer worked out)
local function rigData(rig)
    local Vehicles = require("sim.Vehicles")
    return Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = rig and rig.tractor, trailer = rig and rig.trailer })
end

local WALL_THICKNESS = 1.0

-- the lane, per rig: half its width from the centre line to each wall, found with `measure` (the swept width of the
-- rig on this course, the bigger side, plus 0.5 m spare; driven without walls, the driver does not see them), and
-- what the trailer cuts inside (its axle / pivot off the centre line) and the swept width, named in its description
local LANE = {
    rig = { halfWidth = 2.65,
            cutIn = "In the bends the trailer cuts inside by up to 0.64 m (its axle off the centre line), so the rig "
                    .. "(3 m wide) sweeps 2.14 m to each side of the centre line: 4.3 m wide at least, plus 0.5 m "
                    .. "spare on each side." },
    ["fendt1050-cargos750"] = { halfWidth = 2.40, trailerOff = 0.44, left = 1.88, right = 1.87 },
    ["fendt1050-cargos760"] = { halfWidth = 2.60, trailerOff = 0.66, left = 2.06, right = 2.06 },
    ["axion960-cargos760"] = { halfWidth = 2.60, trailerOff = 0.67, left = 2.07, right = 2.07 },
}

--- the lane's width explained, for its description
local function laneCutIn(rig)
    local l = LANE[rig.key]
    if l.cutIn then return l.cutIn end
    local v = rigData(rig)
    return string.format("In the bends the trailer cuts inside by up to %.2f m (its pivot between the axles off the "
            .. "centre line), so the rig (tractor %.2f m, trailer %.2f m wide) sweeps %.2f m left and %.2f m right of "
            .. "the centre line: the bigger side plus 0.5 m spare to each wall.", l.trailerOff, v.tractorWidth,
            v.trailerWidth, l.left, l.right)
end

-- the limits of each rig challenge per rig, set from `measure`: a little above what the rig achieves, not so loose
-- that they hide bad driving
local LIMITS = {
    ["s1-1-waves"] = {
        -- achieved 2026-12-08: 0.14 m, 24.7 deg, 70 s; real rigs 0.14 m, 20.5 / 22.8 / 22.6 deg, 70 s
        rig = { lateral = 0.2, articulation = 30, endPosition = 0.3, endHeading = 1, maxTime = 90 },
        ["fendt1050-cargos750"] = { lateral = 0.2, articulation = 25, endPosition = 0.3,
                                    endHeading = 1, maxTime = 90 },
        ["fendt1050-cargos760"] = { lateral = 0.2, articulation = 27, endPosition = 0.3,
                                    endHeading = 1, maxTime = 90 },
        ["axion960-cargos760"] = { lateral = 0.2, articulation = 27, endPosition = 0.3,
                                    endHeading = 1, maxTime = 90 },
    },
    ["s1-3-tight-waves"] = {
        -- achieved: 0.26 m, 31.3 deg, 55 s; real rigs 0.26 m, 26.5 / 29.0 / 28.7 deg (joints 50 / 50 / 45 deg), 55 s
        rig = { lateral = 0.35, articulation = 35, endPosition = 0.3, endHeading = 1, maxTime = 75 },
        ["fendt1050-cargos750"] = { lateral = 0.35, articulation = 31, endPosition = 0.3,
                                    endHeading = 1, maxTime = 75 },
        ["fendt1050-cargos760"] = { lateral = 0.35, articulation = 34, endPosition = 0.3,
                                    endHeading = 1, maxTime = 75 },
        ["axion960-cargos760"] = { lateral = 0.35, articulation = 34, endPosition = 0.3,
                                    endHeading = 1, maxTime = 75 },
    },
    ["s1-4-wavy-lane"] = {
        -- achieved: 0.09 m, 15.3 deg, 78 s, 0.51 m clearance; real rigs 0.09 m, 12.5 / 14.1 / 13.9 deg, 78 s,
        -- 0.53 / 0.54 / 0.53 m clearance
        rig = { lateral = 0.15, articulation = 20, endPosition = 0.3, endHeading = 1, maxTime = 100 },
        ["fendt1050-cargos750"] = { lateral = 0.15, articulation = 16, endPosition = 0.3,
                                    endHeading = 1, maxTime = 100 },
        ["fendt1050-cargos760"] = { lateral = 0.15, articulation = 18, endPosition = 0.3,
                                    endHeading = 1, maxTime = 100 },
        ["axion960-cargos760"] = { lateral = 0.15, articulation = 18, endPosition = 0.3,
                                    endHeading = 1, maxTime = 100 },
    },
    ["s1-5-waves-backwards"] = {
        -- achieved: the trailer 0.06 m off, 13.7 deg, 152 s; real rigs 0.025 / 0.025 / 0.022 m, 14.7 / 15.7 / 15.5 deg,
        -- 152 s
        rig = { trailerLateral = 0.15, articulation = 20, endPosition = 0.3, endHeading = 1, maxTime = 180 },
        ["fendt1050-cargos750"] = { trailerLateral = 0.1, articulation = 20, endPosition = 0.3, endHeading = 1,
                                    maxTime = 180 },
        ["fendt1050-cargos760"] = { trailerLateral = 0.1, articulation = 20, endPosition = 0.3, endHeading = 1,
                                    maxTime = 180 },
        ["axion960-cargos760"] = { trailerLateral = 0.1, articulation = 20, endPosition = 0.3, endHeading = 1,
                                   maxTime = 180 },
    },
}

local function limitsOf(base, rig)
    return assert(LIMITS[base][rig.key], "no limits for " .. base .. " with " .. rig.key)
end

--- m, as short as it reads: 6 or 6.10
local function metres(v)
    return v == math.floor(v) and string.format("%d", v) or string.format("%.2f", v)
end

local lane = waveCourse(8, 60, 3, 20, 8)

-- `base` (a rig challenge): made with each of RIGS, named base .. "-" .. rig key; `name`: one challenge
local CHALLENGES = {
    { base = "s1-1-waves", make = function(rig)
        return make(waveCourse(10, 50, 3, 20, 8), "rig", false, limitsOf("s1-1-waves", rig),
                rig.label .. " forwards: 20 m straight, three waves (swing 10 m, wave length 50 m, smallest radius "
                .. "12.7 m), 20 m straight. The tractor's rear axle follows the line.", nil, rig)
    end },
    { name = "s1-2-waves-chopper", make = function()
        return make(waveCourse(10, 50, 3, 20, 8), "chopper", false,
                { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 90 },
                "Chopper forwards on the same waves as s1-1 (swing 10 m, wave length 50 m, smallest radius 12.7 m). "
                .. "Its front axle follows the line.")
    end },
    { base = "s1-3-tight-waves", make = function(rig)
        return make(waveCourse(8, 36, 3, 20, 8), "rig", false, limitsOf("s1-3-tight-waves", rig),
                rig.label .. " forwards on tighter waves: swing 8 m, wave length 36 m, smallest radius 8.2 m (the "
                .. "tractor turns " .. metres(rigData(rig).minTurningRadius) .. " m at most). The tractor's rear axle "
                .. "follows the line.", nil, rig)
    end },
    { base = "s1-4-wavy-lane", make = function(rig)
        local from, to = -15, lane.length + 6
        local half = LANE[rig.key].halfWidth
        local obstacles = {
            wall(lane, half, WALL_THICKNESS, from, to, 1),
            wall(lane, -half, WALL_THICKNESS, from, to, 1),
        }
        return make(lane, "rig", false, limitsOf("s1-4-wavy-lane", rig),
                string.format("%s forwards along the centre of a lane %.1f m wide whose walls follow gentle waves "
                .. "(swing 8 m, wave length 60 m, smallest radius 22.8 m). Touching a wall fails. %s", rig.label,
                2 * half, laneCutIn(rig)),
                obstacles, rig)
    end },
    { base = "s1-5-waves-backwards", make = function(rig)
        return make(waveCourse(6, 60, 3, 20, 8), "rig", true, limitsOf("s1-5-waves-backwards", rig),
                rig.label .. " backwards on gentle waves (swing 6 m, wave length 60 m, smallest radius 30 m). The "
                .. "course is the trailer's way: its " .. (rig.trailer and "pivot (between its axles)" or "axle")
                .. " follows the line.", nil, rig)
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

local function measure(name, challenge, c, lane)
    local Lab = require("Lab")
    local r = Lab.run(challenge, { previewEvery = 1e9 })
    local m = r.metrics
    local R = rigData(challenge)
    local lats = {}
    for i, s in ipairs(m.sections) do
        table.insert(lats, string.format("section %d %s %.3f m", i, s.reverse and "backwards" or "forwards", s.worstLateral))
    end
    print(string.format("%s: passed=%s time=%.1f s, %s, articulation %.1f deg%s, end %.3f m %.2f deg, clearance %s%s",
            name, tostring(r.passed), m.time, table.concat(lats, ", "), m.worstArticulation,
            challenge.vehicle == "rig" and string.format(" (joint %.0f deg)", math.deg(R.maxArticulation)) or "",
            m.endPosition, m.endHeading, m.minClearance and string.format("%.3f m", m.minClearance) or "-",
            #r.failures > 0 and ("; FAILURES: " .. table.concat(r.failures, "; ")) or ""))
    print(string.format("  Bezier vs true curve: %.4f m", bezierError(c, challenge.drawn[1].points)))
    if lane then
        -- the swept width left and right of the centre line, and how far the trailer's axle (pivot) is off it
        local line = {}
        for u = -15, c.length + 6, 0.25 do table.insert(line, { c.x(u), u }) end
        local maxL, maxR, trailerOff = 0, 0, 0
        for _, s in ipairs(r.samples) do
            if s.tx then
                -- the rig's outline as the Lab checks it against obstacles (tractor, trailer, drawbar ...)
                local Vehicles = require("sim.Vehicles")
                local at = Vehicles.rig({ x = s.x, z = s.z, yaw = s.yaw, articulation = math.rad(s.articulation) },
                        { tractor = challenge.tractor, trailer = challenge.trailer })
                local pts = {}
                for _, b in ipairs(at:outline()) do
                    for _, p in ipairs(boxPoints(b.x, b.z, b.yaw, b.front, b.rear, b.width, 0.25)) do
                        table.insert(pts, p)
                    end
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
        print(string.format("  swept: %.3f m left, %.3f m right of the centre line; trailer axle off it up to %.3f m; "
                .. "half width (bigger side rounded up to 5 cm + 0.5 m): %.2f m", maxL, maxR, trailerOff,
                math.ceil(math.max(maxL, maxR) * 20 - 1e-9) / 20 + 0.5))
    end
end

-- luajit tools/make_courses.lua [measure] [name ...]: only the named challenges (no name: all of them)
local wanted = {}
for i = MEASURE and 2 or 1, #arg do wanted[arg[i]] = true end

local function each(ch)
    if ch.name then return { { name = ch.name } } end
    local out = {}
    for _, rig in ipairs(RIGS) do table.insert(out, { name = ch.base .. "-" .. rig.key, rig = rig }) end
    return out
end

for _, ch in ipairs(CHALLENGES) do
    for _, one in ipairs(each(ch)) do
        if next(wanted) == nil or wanted[one.name] or (ch.base and wanted[ch.base]) then
            local challenge, c = ch.make(one.rig)
            write(one.name, challenge)
            if MEASURE then
                measure(one.name, challenge, c, ch.base == "s1-4-wavy-lane")
            end
        end
    end
end
