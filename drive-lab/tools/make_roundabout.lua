--[[
drive-lab - make_roundabout
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Writes the roundabout challenge of lesson 2 (challenges/l2-7-kreisverkehr.json, features/roundabout.feature) in the
multi-vehicle format the web page saves and loads (as tools/make_following.lua): each vehicle has its own drawn course
(Bezier anchors and the points sampled from them as the page does), so the page shows and drives exactly what the Lab
drives.

The geometry (x east = right, z south = down on the screen, north up; facing +z the left is +x):
  - the ring's middle line: a circle of RING_R m round (0, 0), driven counter-clockwise as seen on the map: at its east
    point a vehicle moves north (-z). As a ring angle theta (point RING_R (cos theta, sin theta)) it is theta falling.
  - 4 arms E, N, W, S (arm angle phi 0, -90, 180, 90 deg), each a road ARM_END m from the centre, one lane each way,
    right-hand: the lanes LANE m either side of the arm's centre line.
  - entry: the inbound lane, then an arc of CURVE_R m turning right, tangent to the lane and to the ring; exit: the
    same mirrored (tangent to the ring, turning right onto the outbound lane). Ring and curves meet without a straight
    between (an S: right into the ring, then left round it).
  - every arc as cubic Bezier pieces of at most 45 deg, handles 4/3 tan(theta / 4) R long; straights with handles a
    third of the way.
  - obstacles: the central island (a circle of ISLAND_R m) and four corners between the arms, CURB m to the right of
    the way that turns right from one arm into the next (out to CORNER_REACH m from the centre).
The exits counted from the own arm: the 1st the next arm the ring comes to (a right turn), the 2nd straight on, the
3rd left.

  cd drive-lab && luajit tools/make_roundabout.lua            writes the challenge
  cd drive-lab && luajit tools/make_roundabout.lua measure    also runs it (Lab.runMany) and prints what happened
]]

local script = (arg and arg[0] or "tools/make_roundabout.lua"):gsub("\\", "/")
local toolsDir = script:match("^(.*)/[^/]*$") or "."
local LAB = toolsDir:gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local Vehicles = require("sim.Vehicles")

local MEASURE = arg and arg[1] == "measure"

local RING_R = 20          -- m: the ring's middle line
local LANE = 3.5           -- m: a lane's middle off the arm's centre line
local CURVE_R = 15         -- m: entry and exit curves
local ARM_END = 140        -- m from the centre: the arms' ends (120 m from the ring's middle line)
local ISLAND_R = 15        -- m: the central island
local CURB = 4.5           -- m from a lane's middle to the corner obstacles (half a rig, its trailer cutting in)
local CORNER_REACH = 45    -- m from the centre the corner obstacles reach out
local SPEED = 3            -- m/s
local DRIVEWAY_AT = 80     -- m from the centre: where the field driveways leave the outbound lanes
local DRIVEWAY = 40        -- m off the lane the driveways end

local rad, deg, sin, cos, tan, sqrt, atan2 = math.rad, math.deg, math.sin, math.cos, math.tan, math.sqrt, math.atan2

local function r4(v)
    return math.floor(v * 10000 + 0.5) / 10000
end

---------------------------------------------------------------------------------------------------------------------
-- the geometry
---------------------------------------------------------------------------------------------------------------------

-- the entry curve of the east arm (phi = 0): its centre, its tangent point on the lane (x = CX), its ring angle
local CX = sqrt((RING_R + CURVE_R) ^ 2 - (LANE + CURVE_R) ^ 2)
local CZ = -(LANE + CURVE_R)
local THETA_IN = atan2(CZ, CX)                 -- the ring angle where the entry meets the ring (< 0)
local ALPHA_IN = atan2(-CZ, -CX)               -- the angle on the entry circle where it meets the ring (90..180 deg)

--- a point (x, z) of the east arm's frame turned to the arm at angle phi
local function turn(x, z, phi)
    local c, s = cos(phi), sin(phi)
    return x * c - z * s, x * s + z * c
end

--- an anchor at (x, z) whose path goes on in direction (dx, dz) (unit): handles hin back, hout ahead
local function anchor(x, z, dx, dz, hin, hout)
    return { x = r4(x), z = r4(z), ix = r4(x - dx * hin), iz = r4(z - dz * hin), ox = r4(x + dx * hout),
             oz = r4(z + dz * hout) }
end

--- a path of pieces, each { kind = "line", x0, z0, x1, z1 } or { kind = "arc", cx, cz, r, a0, a1 } (angle a: the
--- point c + r (cos a, sin a); a1 < a0: clockwise in (x, z)), joined end to start, as Bezier anchors
local function anchorsOf(pieces)
    local out = {}
    local function put(x, z, dx, dz, hin, hout)
        local last = out[#out]
        if last and math.abs(last.x - r4(x)) < 1e-3 and math.abs(last.z - r4(z)) < 1e-3 then
            -- the joint: the in-handle of the piece before, the out-handle of this one
            last.ox, last.oz = r4(x + dx * hout), r4(z + dz * hout)
        else
            table.insert(out, anchor(x, z, dx, dz, hin, hout))
        end
    end
    for _, p in ipairs(pieces) do
        if p.kind == "line" then
            local dx, dz = p.x1 - p.x0, p.z1 - p.z0
            local l = sqrt(dx * dx + dz * dz)
            dx, dz = dx / l, dz / l
            put(p.x0, p.z0, dx, dz, 0, l / 3)
            table.insert(out, anchor(p.x1, p.z1, dx, dz, l / 3, 0))
        else
            local sweep = p.a1 - p.a0
            local n = math.max(1, math.ceil(math.abs(sweep) / rad(45) - 1e-9))
            local step = sweep / n
            local h = 4 / 3 * tan(math.abs(step) / 4) * p.r
            local sgn = sweep > 0 and 1 or -1
            for k = 0, n do
                local a = p.a0 + step * k
                local x, z = p.cx + p.r * cos(a), p.cz + p.r * sin(a)
                local dx, dz = -sin(a) * sgn, cos(a) * sgn
                if k == 0 then
                    put(x, z, dx, dz, 0, h)
                else
                    table.insert(out, anchor(x, z, dx, dz, h, k < n and h or 0))
                end
            end
        end
    end
    return out
end

local ARMS = { E = 0, N = -math.pi / 2, W = math.pi, S = math.pi / 2 }
local ARM_NAMES = { E = "Osten", N = "Norden", W = "Westen", S = "Süden" }
local ORDER = { "E", "N", "W", "S" }       -- the order the ring comes to them

--- the arm `exit` exits on from arm `from` (exit 1: the next one the ring comes to)
local function exitArm(from, exit)
    for i, a in ipairs(ORDER) do
        if a == from then return ORDER[(i - 1 + exit) % 4 + 1] end
    end
end

--- the way from arm `from` (starting `startD` m from the centre on its inbound lane) to its exit `exit` (1..3), out
--- to `endD` m from the centre on the exit arm's outbound lane: the pieces. With `driveway` it leaves the lane there
--- instead, turning right (CURVE_R) into a field driveway, and ends DRIVEWAY m off the lane.
local function wayPieces(from, exit, startD, endD, driveway)
    local phiI = ARMS[from]
    local to = exitArm(from, exit)
    local phiJ = ARMS[to]
    local pieces = {}
    -- the approach: inbound lane (east arm: z = -LANE, heading -x)
    local x0, z0 = turn(startD, -LANE, phiI)
    local x1, z1 = turn(CX, -LANE, phiI)
    table.insert(pieces, { kind = "line", x0 = x0, z0 = z0, x1 = x1, z1 = z1 })
    -- the entry curve: from the lane (angle 90 deg on its circle) to the ring, turning right (angle rising)
    local cx, cz = turn(CX, CZ, phiI)
    table.insert(pieces, { kind = "arc", cx = cx, cz = cz, r = CURVE_R, a0 = math.pi / 2 + phiI, a1 = ALPHA_IN + phiI })
    -- the ring: theta falling, from the entry to the exit (the exit arm's angle - THETA_IN, `exit` quarters on)
    local thetaIn = THETA_IN + phiI
    local thetaOut = -THETA_IN + phiI - exit * math.pi / 2
    table.insert(pieces, { kind = "arc", cx = 0, cz = 0, r = RING_R, a0 = thetaIn, a1 = thetaOut })
    -- the exit curve (the entry mirrored: centre (CX, -CZ) in the exit arm's frame), turning right onto the lane
    local ex, ez = turn(CX, -CZ, phiJ)
    table.insert(pieces, { kind = "arc", cx = ex, cz = ez, r = CURVE_R, a0 = -ALPHA_IN + phiJ, a1 = -math.pi / 2 + phiJ })
    -- out: the outbound lane (east arm: z = +LANE, heading +x)
    local x2, z2 = turn(CX, LANE, phiJ)
    local x3, z3 = turn(endD, LANE, phiJ)
    table.insert(pieces, { kind = "line", x0 = x2, z0 = z2, x1 = x3, z1 = z3 })
    if driveway then
        -- east arm: centre (endD, LANE + CURVE_R), from heading +x to heading +z, then straight on +z
        local dx, dz = turn(endD, LANE + CURVE_R, phiJ)
        table.insert(pieces, { kind = "arc", cx = dx, cz = dz, r = CURVE_R, a0 = -math.pi / 2 + phiJ, a1 = phiJ })
        local x4, z4 = turn(endD + CURVE_R, LANE + CURVE_R, phiJ)
        local x5, z5 = turn(endD + CURVE_R, LANE + DRIVEWAY, phiJ)
        table.insert(pieces, { kind = "line", x0 = x4, z0 = z4, x1 = x5, z1 = z5 })
    end
    return pieces, to
end

--- the points of a path of pieces, densely (for the obstacles)
local function densePoints(pieces, step)
    local out = {}
    for _, p in ipairs(pieces) do
        if p.kind == "line" then
            local l = sqrt((p.x1 - p.x0) ^ 2 + (p.z1 - p.z0) ^ 2)
            local n = math.max(1, math.ceil(l / step))
            for k = 0, n do
                local f = k / n
                local dx, dz = (p.x1 - p.x0) / l, (p.z1 - p.z0) / l
                table.insert(out, { x = p.x0 + (p.x1 - p.x0) * f, z = p.z0 + (p.z1 - p.z0) * f, dx = dx, dz = dz })
            end
        else
            local n = math.max(1, math.ceil(math.abs(p.a1 - p.a0) * p.r / step))
            local sgn = p.a1 > p.a0 and 1 or -1
            for k = 0, n do
                local a = p.a0 + (p.a1 - p.a0) * k / n
                table.insert(out, { x = p.cx + p.r * cos(a), z = p.cz + p.r * sin(a), dx = -sin(a) * sgn,
                                    dz = cos(a) * sgn })
            end
        end
    end
    return out
end

--- the obstacles: the island and the four corners (each: CURB m right of the way from an arm to the 1st exit)
local function obstacles()
    local out = {}
    local island = {}
    for k = 0, 35 do
        local a = 2 * math.pi * k / 36
        table.insert(island, { x = r4(ISLAND_R * cos(a)), z = r4(ISLAND_R * sin(a)) })
    end
    table.insert(out, island)
    for _, from in ipairs(ORDER) do
        local pieces = wayPieces(from, 1, CORNER_REACH, CORNER_REACH)
        local poly = {}
        for _, p in ipairs(densePoints(pieces, 1)) do
            -- right of the direction of travel: facing +z the left is +x, so the right is (-dz, dx)
            local x, z = p.x - p.dz * CURB, p.z + p.dx * CURB
            if sqrt(x * x + z * z) <= CORNER_REACH + 1e-6 then
                local last = poly[#poly]
                if last == nil or (last.x - x) ^ 2 + (last.z - z) ^ 2 > 0.25 then
                    table.insert(poly, { x = r4(x), z = r4(z) })
                end
            end
        end
        -- closed through the corner between the two arms
        local phi = ARMS[from] - math.pi / 4
        local c = CORNER_REACH
        table.insert(poly, { x = r4(c * sqrt(2) * cos(phi) * 0.75), z = r4(c * sqrt(2) * sin(phi) * 0.75) })
        table.insert(out, poly)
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

---------------------------------------------------------------------------------------------------------------------
-- vehicles
---------------------------------------------------------------------------------------------------------------------

local PALETTE = { "#1f6fd1", "#7b3fb0", "#0f8b8d", "#8d5a2b", "#c2185b", "#34495e", "#b8860b", "#2e7d32" }

local FENDT_750 = { vehicle = "rig", tractor = "fendt1050", trailer = "cargos750" }
local FENDT_760 = { vehicle = "rig", tractor = "fendt1050", trailer = "cargos760" }
local AXION_760 = { vehicle = "rig", tractor = "axion960", trailer = "cargos760" }
local CHOPPER = { vehicle = "chopper" }

local NAMES = { fendt1050 = "Fendt 1050", axion960 = "Axion 960", cargos750 = "Cargos 750", cargos760 = "Cargos 760" }

local function label(kind)
    if kind.vehicle == "chopper" then return "Häcksler" end
    return NAMES[kind.tractor] .. " + " .. NAMES[kind.trailer]
end

--- m from the vehicle's reference point back to its rear end / ahead to its front end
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

--- how far a follower's reference point is behind its leader's, standing: rule A's 5 m at a standstill and 1 m more
local function back(leader, follower)
    return lengthBehind(leader) + 5 + lengthAhead(follower) + 1
end

-- the limits (the page applies the first vehicle's to every vehicle)
local LIMITS = { lateral = 0.5, endPosition = 0.3, endHeading = 1, maxTime = 200 }

--- a number as the page writes it: 0,35 / 120
local function de(v)
    local s = v == math.floor(v) and string.format("%d", v) or string.format("%.2f", v):gsub("0$", "")
    return (s:gsub("%.", ","))
end

-- the eight: per arm two one behind the other (the first `first` m from the centre), each to its exit. The arms'
-- first vehicles start at different distances so that they meet in the ring. Two leave on each arm: one drives to
-- the arm's end, the other (`driveway`) turns right off the lane into a field driveway, so whoever comes out first
-- is never in the other's way at the end.
local SPEC = {
    { name = "A", kind = FENDT_750, from = "E", exit = 2, first = 45 },
    { name = "B", kind = AXION_760, from = "E", exit = 3 },
    { name = "C", kind = FENDT_760, from = "N", exit = 3, first = 55 },
    { name = "D", kind = CHOPPER, from = "N", exit = 2, driveway = true },
    { name = "E", kind = AXION_760, from = "W", exit = 2, first = 50, driveway = true },
    { name = "F", kind = FENDT_750, from = "W", exit = 3, driveway = true },
    { name = "G", kind = FENDT_760, from = "S", exit = 2, first = 60 },
    { name = "H", kind = FENDT_750, from = "S", exit = 3, driveway = true },
}

local function roundabout()
    local vehicles = {}
    -- the start: the first one of an arm at `first`, the second `back` behind it
    for i, s in ipairs(SPEC) do
        if s.first == nil then
            local lead = SPEC[i - 1]
            s.first = lead.first + back(lead.kind, s.kind)
        end
    end
    for i, s in ipairs(SPEC) do
        local pieces, to = wayPieces(s.from, s.exit, s.first,
                s.driveway and DRIVEWAY_AT or ARM_END, s.driveway)
        s.to = to
        -- where on its way it is in the ring (s from its start), for measuring
        local len = {}
        for k, p in ipairs(pieces) do
            len[k] = p.kind == "line" and sqrt((p.x1 - p.x0) ^ 2 + (p.z1 - p.z0) ^ 2) or math.abs(p.a1 - p.a0) * p.r
        end
        s.ringFrom = len[1] + len[2]
        s.ringTo = s.ringFrom + len[3]
        local anchors = anchorsOf(pieces)
        local section = { reverse = false, anchors = anchors, points = sample(anchors) }
        local L = {}
        for k, v in pairs(LIMITS) do L[k] = v end
        vehicles[i] = { name = s.name, color = PALETTE[i], vehicle = s.kind.vehicle, tractor = s.kind.tractor,
                        trailer = s.kind.trailer, drawn = { section }, sections = { section }, speed = SPEED,
                        reverseSpeed = 1.5, startDelay = 0, limits = L, waypoints = {} }
    end
    local who = {}
    for _, s in ipairs(SPEC) do
        table.insert(who, string.format("%s %s→%s%s", s.name, ARM_NAMES[s.from], ARM_NAMES[s.to],
                s.driveway and " (Feldeinfahrt)" or ""))
    end
    local description = "Kreisverkehr (Ring 20 m Radius, gegen den Uhrzeigersinn) mit 4 Zufahrten, je eine Spur pro "
            .. "Richtung, Rechtsverkehr. Aus jeder Richtung 2 Fahrzeuge hintereinander (8, alle " .. de(SPEED)
            .. " m/s), jedes zur 2. (geradeaus) oder 3. Ausfahrt (links): " .. table.concat(who, ", ")
            .. ". Wer \"Feldeinfahrt\" hat, biegt nach der Ausfahrt rechts in eine Feldeinfahrt ab, die anderen fahren "
            .. "bis ans Ende der Straße. Es gelten nur die heutigen Regeln: Regel A (Abstand 5 m + Reaktionsweg 1 s + Bremsweg) und an "
            .. "Treffpunkten \"wer zuerst am Treffpunkt ist, fährt zuerst\". Eine Vorfahrt für den Kreis gibt es "
            .. "noch nicht: hier soll man sehen, was damit schiefgeht. Geprüft: Regel A, keine Berührung, höchstens "
            .. de(LIMITS.lateral) .. " m neben dem Kurs, alle kommen an ihrer Ausfahrt raus (Endpunkt auf "
            .. de(LIMITS.endPosition) .. " m), höchstens " .. de(LIMITS.maxTime) .. " s."
    return { vehicles = vehicles, obstacles = obstacles(), gap = 1, description = description,
             open = "no roundabout priority yet (today's merge rule only): shown to see what goes wrong" }
end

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
    local readBack = Json.decode(g:read("*a"))
    g:close()
    assert(#readBack.vehicles == #c.vehicles, name .. ": did not read back")
    print("wrote " .. path)
end

---------------------------------------------------------------------------------------------------------------------
-- measuring: what happened, for the report
---------------------------------------------------------------------------------------------------------------------

--- where a vehicle is on its way at a sample: "in" (approach and entry curve), "ring", "out" (exit curve and arm)
local function phaseAt(spec, course, q, hint)
    local p = require("drive.Course").project(course.sections[1], q.x, q.z, hint)
    local ph = p.s < spec.ringFrom - 0.5 and "in" or (p.s <= spec.ringTo + 0.5 and "ring" or "out")
    return ph, p.index, p.s
end

local function measure(c)
    local Lab = require("Lab")
    local t0 = os.clock()
    local r = Lab.runMany(c)
    print(string.format("passed=%s finished=%s time=%.1f s minGapMargin=%s (run %.1f s)", tostring(r.passed),
            tostring(r.finished), r.time,
            r.metrics.minGapMargin and string.format("%.2f m", r.metrics.minGapMargin) or "-", os.clock() - t0))
    for _, f in ipairs(r.failures) do
        if not f:match("^vehicle %a: ") then print("  FAILURE: " .. f) end
    end
    -- everyone's phase at every sample
    local phases = {}
    for i, v in ipairs(r.vehicles) do
        local hint
        phases[i] = {}
        for k, q in ipairs(v.samples) do
            local ph, idx = phaseAt(SPEC[i], v.course, q, hint)
            hint = idx
            phases[i][k] = ph
        end
    end
    for i, v in ipairs(r.vehicles) do
        local s, m = SPEC[i], v.metrics
        local lateral = 0
        for _, sec in ipairs(m.sections) do lateral = math.max(lateral, sec.worstLateral) end
        local ringIn, ringOut
        for k, q in ipairs(v.samples) do
            if phases[i][k] == "ring" and ringIn == nil then ringIn = q.t end
            if phases[i][k] == "out" and ringOut == nil then ringOut = q.t end
        end
        print(string.format("  %s %-22s %s->%s (exit %d) finished=%s time=%.1f s, in the ring %s..%s s, worst "
                .. "lateral %.2f m, end %.2f m, minGapMargin %s, minClearance %s", v.name, label(s.kind), s.from,
                s.to, s.exit, tostring(v.finished), m.time, ringIn and string.format("%.1f", ringIn) or "-",
                ringOut and string.format("%.1f", ringOut) or "-", lateral, m.endPosition,
                m.minGapMargin and string.format("%.2f m", m.minGapMargin) or "-",
                m.minClearance and string.format("%.2f m", m.minClearance) or "-"))
        -- the stretches its cap held it below its speed, with why: behind whom (the judge's ahead) or yielding to
        -- whom (Traffic's yieldTo), and where it and the other were
        local cur
        local function flush()
            if cur then
                print(string.format("      %5.1f..%5.1f s capped (min speed %.2f, stood %.1f s) in %s: %s", cur.from,
                        cur.to, cur.minSpeed, cur.stood, cur.phase, cur.why))
            end
            cur = nil
        end
        for k, q in ipairs(v.samples) do
            local limited = q.cap and q.cap < SPEED - 0.05 and not (v.finished and q.t >= m.time - 0.3)
            if limited then
                local why
                if q.yieldTo then
                    why = "yields to " .. r.vehicles[q.yieldTo].name .. " (" .. tostring(phases[q.yieldTo][k]) .. ")"
                elseif q.ahead then
                    why = "behind " .. r.vehicles[q.ahead].name .. " (" .. tostring(phases[q.ahead][k]) .. ")"
                else
                    why = "?"
                end
                local key = phases[i][k] .. why
                if cur == nil or cur.key ~= key then
                    flush()
                    cur = { key = key, from = q.t, phase = phases[i][k], why = why, minSpeed = math.huge, stood = 0 }
                end
                cur.to, cur.minSpeed = q.t, math.min(cur.minSpeed, math.abs(q.speed))
                if math.abs(q.speed) < 0.05 then cur.stood = cur.stood + 0.2 end
            else
                flush()
            end
        end
        flush()
    end
    return r
end

local c = roundabout()
write("l2-7-kreisverkehr", c)
if MEASURE then
    measure(c)
end
