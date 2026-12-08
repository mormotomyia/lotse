--[[
drive-lab - make_following
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Writes the ready-to-watch challenges of lesson 2, following with a safe gap (challenges/l2-*.json,
features/following.feature): several vehicles at once in the multi-vehicle format the web page saves and loads
({ vehicles = [ { name, color, vehicle, tractor, trailer, drawn, sections, speed, reverseSpeed, startDelay, limits,
waypoints }, ... ], obstacles, gap, description }). Each vehicle has its own drawn course (Bezier anchors and the
points sampled from them as the page does), so the page shows and drives exactly what the Lab drives.

Where vehicles queue at the end, each follower's course ends `back` m before the one ahead of it ends, as the page's
"wie A (dahinter)" does: back = the leader's length behind its reference point + rule A's 5 m at a standstill + the
follower's length ahead of its reference point + 1 m. So at the end they stand 6 m apart.

  cd drive-lab && luajit tools/make_following.lua [name ...]           writes the challenges (no name: all)
  cd drive-lab && luajit tools/make_following.lua measure [name ...]   also runs each one (Lab.runMany) and prints
                                                                       what it achieved
]]

local script = (arg and arg[0] or "tools/make_following.lua"):gsub("\\", "/")
local toolsDir = script:match("^(.*)/[^/]*$") or "."
local LAB = toolsDir:gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local Vehicles = require("sim.Vehicles")

local MEASURE = arg and arg[1] == "measure"

local function r4(v)
    return math.floor(v * 10000 + 0.5) / 10000
end

---------------------------------------------------------------------------------------------------------------------
-- courses: anchors (with handles) and the page's sampling
---------------------------------------------------------------------------------------------------------------------

--- a centre line along +z: straight, `waves` waves of swing A and length lambda from z0 on, straight
local function centreLine(swing, lambda, waves, z0)
    local z1 = z0 + waves * lambda
    local k = 2 * math.pi / lambda
    local line = { z0 = z0, z1 = z1, perWave = 8, lambda = lambda, waves = waves }
    function line.x(u)
        if u <= z0 or u >= z1 then return 0 end
        return swing / 2 * (1 - math.cos(k * (u - z0)))
    end
    function line.dx(u)
        if u <= z0 or u >= z1 then return 0 end
        return swing / 2 * k * math.sin(k * (u - z0))
    end
    return line
end

--- the anchors of the centre line from z = from to z = to (from < z0, to > z1 or no waves): an anchor every
--- lambda / 8 along the waves, handles along the tangent at a third of the knot spacing (cubic Hermite)
local function lineAnchors(line, from, to, dx0)
    dx0 = dx0 or 0
    local knots = { from }
    if line.waves > 0 then
        for i = 0, line.waves * line.perWave do
            table.insert(knots, line.z0 + line.lambda * i / line.perWave)
        end
    end
    table.insert(knots, to)
    local out = {}
    for i, u in ipairs(knots) do
        local x, dx = line.x(u) + dx0, line.dx(u)
        local before = i > 1 and (u - knots[i - 1]) / 3 or 0
        local after = i < #knots and (knots[i + 1] - u) / 3 or 0
        table.insert(out, { x = r4(x), z = r4(u), ix = r4(x - dx * before), iz = r4(u - before),
                            ox = r4(x + dx * after), oz = r4(u + after) })
    end
    return out
end

--- a straight from (x, z0) to (x, z1) along +z: two anchors, handles a third of the way
local function straightAnchors(x, z0, z1)
    local third = (z1 - z0) / 3
    return { { x = x, z = z0, ix = x, iz = z0, ox = x, oz = r4(z0 + third) },
             { x = x, z = z1, ix = x, iz = r4(z1 - third), ox = x, oz = z1 } }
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

---------------------------------------------------------------------------------------------------------------------
-- vehicles
---------------------------------------------------------------------------------------------------------------------

local PALETTE = { "#1f6fd1", "#7b3fb0", "#0f8b8d", "#8d5a2b", "#c2185b" }

-- the user's rigs (decided 2026-12-08) and the chopper
local FENDT_750 = { vehicle = "rig", tractor = "fendt1050", trailer = "cargos750" }
local FENDT_760 = { vehicle = "rig", tractor = "fendt1050", trailer = "cargos760" }
local AXION_760 = { vehicle = "rig", tractor = "axion960", trailer = "cargos760" }
local CHOPPER = { vehicle = "chopper" }

local NAMES = {
    fendt1050 = "Fendt 1050", axion960 = "Axion 960", cargos750 = "Cargos 750", cargos760 = "Cargos 760",
}

local function label(kind)
    if kind.vehicle == "chopper" then return "Häcksler" end
    return NAMES[kind.tractor] .. " + " .. NAMES[kind.trailer]
end

--- m from the vehicle's reference point back to its rear end / ahead to its front end (the page's lengthBehind and
--- lengthAhead, from the lab's own data)
local function lengthBehind(kind)
    if kind.vehicle == "chopper" then return Vehicles.CHOPPER and Vehicles.CHOPPER.bodyRear or 6.5 end
    local v = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = kind.tractor, trailer = kind.trailer })
    return v.hitchOffset + v.drawbarLength + v.trailerRear
end

local function lengthAhead(kind)
    if kind.vehicle == "chopper" then
        local c = Vehicles.CHOPPER
        return c and (c.headerAhead + c.headerDepth) or 4.0
    end
    local v = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = kind.tractor, trailer = kind.trailer })
    return v.tractorFront
end

--- how far a follower's course ends (starts, for a convoy at a standstill) before its leader's: rule A's 5 m at a
--- standstill between them and 1 m more ("wie A (dahinter)" in the page)
local function back(leader, follower)
    return lengthBehind(leader) + 5 + lengthAhead(follower) + 1
end

--- one vehicle of a challenge: its sections drawn from anchors (one forward section)
local function vehicle(name, color, kind, anchors, speed, limits, startDelay)
    local section = { reverse = false, anchors = anchors, points = sample(anchors) }
    return {
        name = name, color = color, vehicle = kind.vehicle, tractor = kind.tractor, trailer = kind.trailer,
        drawn = { section }, sections = { section }, speed = speed, reverseSpeed = 1.5,
        startDelay = startDelay or 0, limits = limits, waypoints = {},
    }
end

local function challenge(vehicles, description, obstacles)
    return { vehicles = vehicles, obstacles = obstacles or {}, gap = 1, description = description }
end

---------------------------------------------------------------------------------------------------------------------
-- the limits: the page applies the first vehicle's limits (its panel) to every vehicle when it runs a challenge, so
-- all vehicles of a challenge get the same; set from `measure` a little above what was achieved
---------------------------------------------------------------------------------------------------------------------

-- achieved 2026-12-08 (the slowest vehicle's time; worst lateral): l2-1 115 s, 0.00 m; l2-2 112 s, 0.00 m; l2-3
-- 106 s, 0.14 m; l2-4 92 s, 0.02 m; l2-5 69 s (each alone as fast), 0.00 m; l2-6 72 s, 0.26 m
local LIMITS = {
    ["l2-1-aufholen"] = { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 130 },
    ["l2-2-stop-and-go"] = { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 125 },
    ["l2-3-kolonne-wellen"] = { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 120 },
    ["l2-4-einmuendung"] = { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 105 },
    ["l2-4b-einmuendung-gleichzeitig"] = { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 105 },
    ["l2-5-nachbarspur"] = { lateral = 0.2, endPosition = 0.3, endHeading = 1, maxTime = 72 },
    ["l2-6-kolonne-echte-gespanne"] = { lateral = 0.35, endPosition = 0.3, endHeading = 1, maxTime = 85 },
}

local function limitsOf(name)
    local out = {}
    for k, v in pairs(assert(LIMITS[name], "no limits for " .. name)) do out[k] = v end
    return out
end

--- a number as the page writes it: 0,35 / 120
local function de(v)
    local s = v == math.floor(v) and string.format("%d", v) or string.format("%.2f", v):gsub("0$", "")
    return (s:gsub("%.", ","))
end

--- what the lab checks, for the descriptions (endNote: where the end is, e.g. "B 6 m hinter A")
local function checked(L, endNote)
    return "Geprüft: Regel A zu jedem Zeitpunkt, keine Berührung, höchstens " .. de(L.lateral) .. " m neben dem "
            .. "Kurs, Endpunkt auf " .. de(L.endPosition) .. " m" .. (endNote and " (" .. endNote .. ")" or "")
            .. ", höchstens " .. de(L.maxTime) .. " s."
end

---------------------------------------------------------------------------------------------------------------------
-- the challenges
---------------------------------------------------------------------------------------------------------------------

local CHALLENGES = {}
local ORDER = {}

local function add(name, make)
    CHALLENGES[name] = make
    table.insert(ORDER, name)
end

-- l2-1: catching up on a straight of 300 m. A (2 m/s) starts with a gap of 60 m between its trailer's rear and B's
-- front; B (4 m/s) catches up and follows; A ends at z = 300, B `back` m before it.
add("l2-1-aufholen", function(name)
    local A, B = FENDT_750, FENDT_750
    local L = limitsOf(name)
    local aStart = 60 + lengthBehind(A) + lengthAhead(B)
    local aEnd = 300
    local bEnd = aEnd - back(A, B)
    return challenge({
        vehicle("A", PALETTE[1], A, straightAnchors(0, aStart, aEnd), 2, L),
        vehicle("B", PALETTE[2], B, straightAnchors(0, 0, bEnd), 4, L),
    }, "Gerade, etwa 300 m. A (" .. label(A) .. ") fährt 2 m/s und hat 60 m Vorsprung, B (" .. label(B)
            .. ") fährt 4 m/s. B holt auf, bremst rechtzeitig auf 2 m/s und bleibt mit dem Abstand nach Regel A "
            .. "dahinter (5 m + Reaktionsweg 1 s + Bremsweg), nicht viel mehr. Am Ende steht B 6 m hinter A. "
            .. checked(L))
end)

-- l2-2: stop and go. C stands at z = 100 and starts after 40 s; A and B come from behind, one after the other,
-- queue behind C and follow when it drives off. Ends: C at 300, A `back` before, B `back` before A.
add("l2-2-stop-and-go", function(name)
    local A, B, C = FENDT_750, FENDT_750, FENDT_750
    local L = limitsOf(name)
    local cStart, cEnd = 100, 300
    local aEnd = cEnd - back(C, A)
    local bEnd = aEnd - back(A, B)
    local bStart = -back(A, B)
    return challenge({
        vehicle("C", PALETTE[3], C, straightAnchors(0, cStart, cEnd), 3, L, 40),
        vehicle("A", PALETTE[1], A, straightAnchors(0, 0, aEnd), 3, L),
        vehicle("B", PALETTE[2], B, straightAnchors(0, bStart, bEnd), 3, L),
    }, "Stop and Go auf einer Geraden. C steht in der Mitte und fährt erst nach 40 s los. A und B kommen "
            .. "hintereinander von hinten (alle " .. label(A) .. ", 3 m/s), halten in der Schlange hinter C "
            .. "(5 bis 6 m Lücke) und fahren hinterher, sobald C losfährt. Am Ende stehen alle mit 6 m Lücke "
            .. "hintereinander. " .. checked(L))
end)

-- l2-3: a convoy of three through the waves of s1-1 (swing 10 m, wave length 50 m): rig, chopper, rig, the rear
-- ones faster; 20 m between them at the start. The waves start at z = 40; the straight after them is long enough
-- for everyone's end.
add("l2-3-kolonne-wellen", function(name)
    local A, B, C = FENDT_750, CHOPPER, FENDT_760
    local L = limitsOf(name)
    local line = centreLine(10, 50, 3, 40)
    local aEnd = line.z1 + 60
    local bEnd = aEnd - back(A, B)
    local cEnd = bEnd - back(B, C)
    local aStart = 10
    local bStart = aStart - lengthBehind(A) - 20 - lengthAhead(B)
    local cStart = bStart - lengthBehind(B) - 20 - lengthAhead(C)
    return challenge({
        vehicle("A", PALETTE[1], A, lineAnchors(line, aStart, aEnd), 2.5, L),
        vehicle("B", PALETTE[2], B, lineAnchors(line, bStart, bEnd), 3, L),
        vehicle("C", PALETTE[3], C, lineAnchors(line, cStart, cEnd), 3.5, L),
    }, "Kolonne aus drei durch die Wellen (Ausschlag 10 m, Wellenlänge 50 m): A (" .. label(A) .. ", 2,5 m/s), "
            .. "B (Häcksler, 3 m/s), C (" .. label(C) .. ", 3,5 m/s), anfangs je 20 m Lücke. Die hinteren sind "
            .. "schneller, holen auf und bleiben mit dem Abstand nach Regel A dahinter, auch in den Kurven. Am Ende "
            .. "stehen alle mit 6 m Lücke hintereinander. " .. checked(L))
end)

-- the Y: two branches 50 m apart that join at (0, MERGE) heading +z, then one way on to z = TRUNK_END
local MERGE, TRUNK_END, BRANCH_DX = 100, 260, 25

--- a branch from (side * BRANCH_DX, z0) straight on to z = 0, then curving into the merge point, then the trunk
local function branchAnchors(side, z0, endZ)
    local x0 = side * BRANCH_DX
    local out = {}
    if z0 < 0 then
        table.insert(out, { x = x0, z = z0, ix = x0, iz = z0, ox = x0, oz = r4(z0 * 2 / 3) })
    end
    table.insert(out, { x = x0, z = 0, ix = x0, iz = z0 < 0 and r4(z0 / 3) or 0, ox = x0, oz = 40 })
    table.insert(out, { x = 0, z = MERGE, ix = 0, iz = MERGE - 40, ox = 0, oz = r4(MERGE + (endZ - MERGE) / 3) })
    table.insert(out, { x = 0, z = endZ, ix = 0, iz = r4(endZ - (endZ - MERGE) / 3), ox = 0, oz = endZ })
    return out
end

-- l2-4: A on the left branch, B on the right one starting 20 m further back: A reaches the merge point about 7 s
-- earlier, goes first; B falls in behind it with rule A's gap.
add("l2-4-einmuendung", function(name)
    local A, B = FENDT_750, FENDT_750
    local L = limitsOf(name)
    local bEnd = TRUNK_END - back(A, B)
    return challenge({
        vehicle("A", PALETTE[1], A, branchAnchors(-1, 0, TRUNK_END), 3, L),
        vehicle("B", PALETTE[2], B, branchAnchors(1, -20, bEnd), 3, L),
    }, "Einmündung (Y): zwei Wege laufen zusammen. A (" .. label(A) .. ") kommt von links, B (" .. label(B)
            .. ") von rechts, beide 3 m/s; B startet 20 m weiter hinten und ist etwa 7 s später an der Einmündung. "
            .. "A fährt zuerst, B wartet bzw. bremst und reiht sich mit dem Abstand nach Regel A dahinter ein. "
            .. checked(L, "B 6 m hinter A"))
end)

-- l2-4b: the same Y, both start at the same distance; A is 1 m nearer so that it is first by a hair: A goes first.
add("l2-4b-einmuendung-gleichzeitig", function(name)
    local A, B = FENDT_750, FENDT_750
    local L = limitsOf(name)
    local bEnd = TRUNK_END - back(A, B)
    return challenge({
        vehicle("A", PALETTE[1], A, branchAnchors(-1, 0, TRUNK_END), 3, L),
        vehicle("B", PALETTE[2], B, branchAnchors(1, -1, bEnd), 3, L),
    }, "Einmündung (Y), beide fast gleichzeitig: A (" .. label(A) .. ") von links und B (" .. label(B)
            .. ") von rechts, beide 3 m/s, A nur 1 m näher an der Einmündung (etwa 0,3 s früher). Wer zuerst "
            .. "ankommt, fährt zuerst: A. B wartet vor der Einmündung und reiht sich mit dem Abstand nach Regel A "
            .. "dahinter ein. " .. checked(L, "B 6 m hinter A"))
end)

-- l2-5: two parallel straights 8 m apart, side by side, same speed: neither brakes (the time limit catches it)
add("l2-5-nachbarspur", function(name)
    local A, B = FENDT_750, FENDT_750
    local L = limitsOf(name)
    return challenge({
        vehicle("A", PALETTE[1], A, straightAnchors(0, 0, 200), 3, L),
        vehicle("B", PALETTE[2], B, straightAnchors(8, 0, 200), 3, L),
    }, "Nachbarspur: zwei parallele Geraden 8 m auseinander, A und B (" .. label(A) .. ") fahren nebeneinander "
            .. "mit 3 m/s. Wer neben dem eigenen Weg fährt, ist kein Grund zu bremsen: keiner wird langsamer. "
            .. checked(L) .. " Die Zeitgrenze ist knapp: wer bremst, ist zu spät.")
end)

-- l2-6: the user's three real rigs in a convoy through the tight waves of s1-3 (swing 8 m, wave length 36 m),
-- all at 3 m/s, starting at a standstill 6 m apart ("wie A (dahinter)")
add("l2-6-kolonne-echte-gespanne", function(name)
    local A, B, C = FENDT_750, FENDT_760, AXION_760
    local L = limitsOf(name)
    local line = centreLine(8, 36, 3, 50)
    local aEnd = line.z1 + 60
    local bEnd = aEnd - back(A, B)
    local cEnd = bEnd - back(B, C)
    local aStart = 30
    local bStart = aStart - back(A, B)
    local cStart = bStart - back(B, C)
    return challenge({
        vehicle("A", PALETTE[1], A, lineAnchors(line, aStart, aEnd), 3, L),
        vehicle("B", PALETTE[2], B, lineAnchors(line, bStart, bEnd), 3, L),
        vehicle("C", PALETTE[3], C, lineAnchors(line, cStart, cEnd), 3, L),
    }, "Kolonne der echten Gespanne durch die engen Wellen (Ausschlag 8 m, Wellenlänge 36 m): A " .. label(A)
            .. ", B " .. label(B) .. ", C " .. label(C) .. ", alle 3 m/s. Sie stehen anfangs mit 6 m Lücke "
            .. "hintereinander; die hinteren fahren erst an, wenn der Abstand nach Regel A es erlaubt, und halten "
            .. "ihn auch in den Kurven. Am Ende stehen alle mit 6 m Lücke hintereinander. " .. checked(L))
end)

---------------------------------------------------------------------------------------------------------------------
-- writing: readable JSON (objects one key per line, small flat objects such as points four on a line)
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

local function write(name, c)
    local path = LAB .. "/challenges/" .. name .. ".json"
    local f = assert(io.open(path, "wb"))
    f:write(pretty(c), "\n")
    f:close()
    local g = assert(io.open(path, "rb"))
    local back = Json.decode(g:read("*a"))
    g:close()
    assert(#back.vehicles == #c.vehicles, name .. ": did not read back")
    for i, v in ipairs(c.vehicles) do
        assert(#back.vehicles[i].sections[1].points == #v.sections[1].points, name .. ": did not read back")
    end
    print("wrote " .. path)
end

---------------------------------------------------------------------------------------------------------------------
-- measuring
---------------------------------------------------------------------------------------------------------------------

--- the gap between the follower's front and the leader's rear at their last samples (on a straight end)
local function endGap(c, r, fi, li)
    local f, l = r.vehicles[fi], r.vehicles[li]
    local fs, ls = f.samples[#f.samples], l.samples[#l.samples]
    local fx, fz = fs.x + math.sin(fs.yaw) * lengthAhead(c.vehicles[fi]),
                   fs.z + math.cos(fs.yaw) * lengthAhead(c.vehicles[fi])
    local lx, lz = ls.x - math.sin(ls.yaw) * lengthBehind(c.vehicles[li]),
                   ls.z - math.cos(ls.yaw) * lengthBehind(c.vehicles[li])
    return math.sqrt((fx - lx) ^ 2 + (fz - lz) ^ 2)
end

local function measure(name, c)
    local Lab = require("Lab")
    local r = Lab.runMany(c)
    print(string.format("%s: passed=%s time=%.1f s minGapMargin=%s", name, tostring(r.passed), r.time,
            r.metrics.minGapMargin and string.format("%.2f m", r.metrics.minGapMargin) or "-"))
    for _, f in ipairs(r.failures) do print("  FAILURE: " .. f) end
    for i, v in ipairs(r.vehicles) do
        local m, own = v.metrics, c.vehicles[i].speed
        -- following: Traffic holds it at (or below) its own speed, as fast as the one ahead; the margin over rule A
        -- then (the feature: at most 3 m); standing in a queue (not at its end); the slowest after it was up to speed
        local maxExcess, steady, queue, upToSpeed, slowest = -math.huge, 0, nil, false, math.huge
        for _, s in ipairs(v.samples) do
            local o = s.ahead and r.vehicles[s.ahead].samples[math.min(#r.vehicles[s.ahead].samples,
                    math.floor(s.t / 0.2 + 0.5) + 1)]
            if s.gap and o and s.cap and s.cap <= own + 0.01 and math.abs(s.speed) > 0.5
                    and math.abs(o.speed - s.speed) < 0.05 then
                steady = steady + 1
                maxExcess = math.max(maxExcess, s.gap - s.requiredGap)
            end
            if s.gap and math.abs(s.speed) < 0.01 and s.t > 1 and s.t < m.time - 0.5 then
                queue = queue or { from = s.t, min = math.huge, max = -math.huge, ahead = s.ahead }
                queue.to, queue.min, queue.max = s.t, math.min(queue.min, s.gap), math.max(queue.max, s.gap)
            end
            if math.abs(s.speed - own) < 0.01 then upToSpeed = true end
            if upToSpeed and s.t < m.time - 5 then slowest = math.min(slowest, s.speed) end
        end
        print(string.format("  %s %-22s finished=%s time=%.1f s lateral=%.3f m end=%.3f m %.2f deg maxSpeed=%.2f "
                .. "slowest after up to speed=%.2f minGapMargin=%s following=%d samples, max over rule A %s%s",
                v.name, label(c.vehicles[i]), tostring(v.finished), m.time, m.sections[1].worstLateral,
                m.endPosition, m.endHeading, m.maxSpeed, slowest,
                m.minGapMargin and string.format("%.2f m", m.minGapMargin) or "-", steady,
                steady > 0 and string.format("%.2f m", maxExcess) or "-",
                queue and string.format("; queued %.1f..%.1f s behind %s, gap %.2f..%.2f m", queue.from, queue.to,
                        r.vehicles[queue.ahead].name, queue.min, queue.max) or ""))
    end
    return r
end

-- which vehicle queues behind which at the end (follower index -> leader index), for the end gaps
local QUEUES = {
    ["l2-1-aufholen"] = { { 2, 1 } },
    ["l2-2-stop-and-go"] = { { 2, 1 }, { 3, 2 } },
    ["l2-3-kolonne-wellen"] = { { 2, 1 }, { 3, 2 } },
    ["l2-4-einmuendung"] = { { 2, 1 } },
    ["l2-4b-einmuendung-gleichzeitig"] = { { 2, 1 } },
    ["l2-6-kolonne-echte-gespanne"] = { { 2, 1 }, { 3, 2 } },
}

local wanted = {}
for i = MEASURE and 2 or 1, #arg do wanted[arg[i]] = true end

for _, name in ipairs(ORDER) do
    if next(wanted) == nil or wanted[name] then
        local c = CHALLENGES[name](name)
        write(name, c)
        if MEASURE then
            local r = measure(name, c)
            for _, q in ipairs(QUEUES[name] or {}) do
                print(string.format("  end: %s stands %.2f m behind %s", r.vehicles[q[1]].name,
                        endGap(c, r, q[1], q[2]), r.vehicles[q[2]].name))
            end
        end
    end
end
