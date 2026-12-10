--[[
drive-lab - make_network_scenarios
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Writes the road networks of lesson 3 (networks/kreuzung.xml, networks/einmuendung.xml, networks/hofweg.xml, built by
network.ADBuild) and the scenarios on them (challenges/l3-*.json, features/right_of_way.feature) in the multi-vehicle
format the web page saves and loads (as tools/make_following.lua), with on top of it:
  "network": "networks/<name>.xml"           the road network (the page shows it under the run)
  per vehicle "route": { from, to }          marker names or node ids; its course runs through the route's nodes
                                             (network.ADBuild.anchors, sampled as the page does)
  "junctionMode": "area" | "merge"           where the stop lines are (l3-7: the comparison the user asked for)

Vehicles that leave by the same exit end one behind the other (30 m apart, the first to leave the junction furthest
out): which one leaves first is found by running the scenario once with all of them ending at the arm's end.

  cd drive-lab && luajit tools/make_network_scenarios.lua [name ...]           writes them (no name: all)
  cd drive-lab && luajit tools/make_network_scenarios.lua measure [name ...]   also runs each and prints the numbers
]]

local script = (arg and arg[0] or "tools/make_network_scenarios.lua"):gsub("\\", "/")
local toolsDir = script:match("^(.*)/[^/]*$") or "."
local LAB = toolsDir:gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local AD = require("network.ADNetwork")
local ADBuild = require("network.ADBuild")
local Lab = require("Lab")

local MEASURE = arg and arg[1] == "measure"

local Scenarios = {}

---------------------------------------------------------------------------------------------------------------------
-- networks

Scenarios.NETWORKS = {
    kreuzung = function() return ADBuild.crossing() end,
    einmuendung = function() return ADBuild.crossing({ arms = { "S", "W", "E" } }) end,
    hofweg = function() return ADBuild.yard() end,
}

function Scenarios.writeNetworks()
    for _, name in ipairs({ "kreuzung", "einmuendung", "hofweg" }) do
        local path = LAB .. "/networks/" .. name .. ".xml"
        AD.saveFile(Scenarios.NETWORKS[name](), path)
        print("wrote " .. path)
    end
end

---------------------------------------------------------------------------------------------------------------------
-- vehicles

local PALETTE = { "#1f6fd1", "#7b3fb0", "#0f8b8d", "#8d5a2b", "#c2185b", "#2e7d32", "#ef6c00", "#5d4037",
                  "#00838f", "#ad1457", "#6a1b9a", "#283593" }
local RIGS = {
    { vehicle = "rig", tractor = "fendt1050", trailer = "cargos750" },
    { vehicle = "rig", tractor = "fendt1050", trailer = "cargos760" },
    { vehicle = "rig", tractor = "axion960", trailer = "cargos760" },
}
local SPEED = 5             -- m/s (18 km/h)

-- the arms of the crossing (network.ADBuild): angle, German name
local ARM = { S = 0, W = math.pi / 2, N = math.pi, E = -math.pi / 2 }
local NAME = { S = "Süd", W = "West", N = "Nord", E = "Ost" }
local FROM = { S = "Süden", W = "Westen", N = "Norden", E = "Osten" }

local function turn(x, z, phi)
    local c, s = math.cos(phi), math.sin(phi)
    return x * c - z * s, x * s + z * c
end

--- the node nearest to (x, z)
local function nodeAt(g, x, z)
    local best, bestD
    for _, n in ipairs(g.nodes) do
        local d = (n.x - x) ^ 2 + (n.z - z) ^ 2
        if bestD == nil or d < bestD then best, bestD = n, d end
    end
    return best.id
end

--- the node of arm k's inbound lane (in) or outbound lane (out) nearest to d m from the centre
local function laneNode(g, k, side, d)
    local x, z = turn(side == "in" and ADBuild.LANE or -ADBuild.LANE, d, ARM[k])
    return nodeAt(g, x, z)
end

--- a vehicle on route from -> to (node ids)
local function vehicleOn(g, name, i, from, to, extra)
    local r = assert(AD.route(g, from, to), name .. ": no route")
    local anchors = ADBuild.anchors(g, r.nodes)
    local section = { reverse = false, anchors = anchors, points = ADBuild.sample(anchors) }
    local kind = RIGS[(i - 1) % #RIGS + 1]
    local v = { name = name, color = PALETTE[(i - 1) % #PALETTE + 1], vehicle = kind.vehicle, tractor = kind.tractor,
                trailer = kind.trailer, drawn = { section }, sections = { section }, speed = SPEED,
                reverseSpeed = 1.5, startDelay = 0, waypoints = {}, route = { from = from, to = to } }
    for k, val in pairs(extra or {}) do v[k] = val end
    return v
end

---------------------------------------------------------------------------------------------------------------------
-- the crossing's scenarios: each vehicle { name, from = arm, at = m from the centre, to = arm }

local TURN = { left = "links", straight = "geradeaus", right = "rechts" }

local function turnOf(from, to)
    local d = (ARM[to] - ARM[from]) % (2 * math.pi)
    if math.abs(d - math.pi) < 0.1 then return "straight" end
    -- S (0) to W (pi/2): left
    return math.abs(d - math.pi / 2) < 0.1 and "left" or "right"
end

--- the challenge on the crossing: the vehicles, ends found by a first run (ends: { [name] = m from the centre })
local function crossingChallenge(spec, mode, ends)
    local g = Lab.network("networks/" .. spec.network .. ".xml")
    local vehicles = {}
    for i, v in ipairs(spec.vehicles) do
        local from = laneNode(g, v.from, "in", v.at)
        local to = laneNode(g, v.to, "out", (ends and ends[v.name]) or ADBuild.ARM)
        vehicles[i] = vehicleOn(g, v.name, i, from, to, { startDelay = v.delay or 0 })
    end
    local c = { vehicles = vehicles, obstacles = {}, gap = 1, network = "networks/" .. spec.network .. ".xml",
                junctionMode = mode, maxTime = spec.maxTime or 300 }
    return c
end

--- the order in which the vehicles leave the junction by each exit (from a run): { [exit arm] = { names } }
local function exitOrder(spec, r)
    local order = {}
    for i, v in ipairs(spec.vehicles) do
        local t = math.huge
        -- the first moment it is 25 m out on its exit's lane
        local phi = ARM[v.to]
        for _, s in ipairs(r.vehicles[i].samples) do
            local x, z = turn(s.x, s.z, -phi)         -- in the exit arm's frame: out along +z
            if z > 25 and math.abs(x + ADBuild.LANE) < 3 then t = s.t break end
        end
        order[v.to] = order[v.to] or {}
        table.insert(order[v.to], { name = v.name, t = t })
    end
    for _, list in pairs(order) do
        table.sort(list, function(a, b) return a.t < b.t end)
    end
    return order
end

--- the ends: by each exit the first one out at the arm's end, the next 30 m nearer, ...
local function endsFrom(order)
    local ends = {}
    for _, list in pairs(order) do
        for k, e in ipairs(list) do ends[e.name] = ADBuild.ARM - (k - 1) * 30 end
    end
    return ends
end

local function describe(spec, mode)
    local parts = {}
    for _, v in ipairs(spec.vehicles) do
        parts[#parts + 1] = v.name .. " aus dem " .. FROM[v.from] .. " " .. TURN[turnOf(v.from, v.to)]
    end
    local where = mode == "area"
            and ("Haltelinien VOR der Kreuzung (a): jede Zufahrt hält 26 m vor der Mitte, 14 m vor ihrer Aufteilung "
                .. "(die Anhänger der Abbieger schneiden die Ecken).")
            or "Haltelinien wie bisher IN der Kreuzung (b): vor jeder Zusammenführung, auf dem Abbiegeast."
    return spec.title .. ". " .. table.concat(parts, ", ") .. ". " .. where .. " Vorfahrt: rechts vor links, "
            .. "Linksabbieger lassen den Gegenverkehr durch; Regel D (frei bis zum sicheren Punkt). Gespanne mit "
            .. "5 m/s, Kreuzung aus zwei Straßen mit je einer Spur pro Richtung (4 m Abstand)."
end

Scenarios.CROSSING = {
    {
        key = "1", network = "kreuzung", title = "Zwei Linksabbieger von gegenüber",
        vehicles = {
            { name = "A", from = "S", at = 60, to = "W" },
            { name = "B", from = "N", at = 60, to = "E" },
        },
    },
    {
        key = "2", network = "kreuzung", title = "Zwei Linksabbieger von gegenüber, dazu Geradeausverkehr von "
                .. "links und rechts",
        vehicles = {
            { name = "A", from = "S", at = 60, to = "W" },
            { name = "B", from = "N", at = 60, to = "E" },
            { name = "C1", from = "W", at = 55, to = "E" },
            { name = "C2", from = "W", at = 85, to = "E" },
            { name = "D1", from = "E", at = 55, to = "W" },
            { name = "D2", from = "E", at = 85, to = "W" },
        },
    },
    {
        key = "3", network = "kreuzung", title = "Verkehr aus allen vier Richtungen: links, geradeaus, rechts gemischt",
        vehicles = {
            { name = "S1", from = "S", at = 50, to = "W" },
            { name = "S2", from = "S", at = 80, to = "N" },
            { name = "S3", from = "S", at = 110, to = "E" },
            { name = "W1", from = "W", at = 55, to = "E" },
            { name = "W2", from = "W", at = 85, to = "S" },
            { name = "W3", from = "W", at = 115, to = "N" },
            { name = "N1", from = "N", at = 60, to = "W" },
            { name = "N2", from = "N", at = 90, to = "E" },
            { name = "N3", from = "N", at = 120, to = "S" },
            { name = "E1", from = "E", at = 45, to = "S" },
            { name = "E2", from = "E", at = 75, to = "N" },
            { name = "E3", from = "E", at = 105, to = "W" },
        },
    },
    {
        key = "4", network = "kreuzung", title = "Drei Linksabbieger hintereinander gegen Geradeausverkehr von vorn",
        vehicles = {
            { name = "L1", from = "S", at = 50, to = "W" },
            { name = "L2", from = "S", at = 80, to = "W" },
            { name = "L3", from = "S", at = 110, to = "W" },
            { name = "G1", from = "N", at = 55, to = "S" },
            { name = "G2", from = "N", at = 85, to = "S" },
            { name = "G3", from = "N", at = 115, to = "S" },
        },
    },
}

Scenarios.STUCK = 60          -- s nobody moves: a deadlock (the run ends there)

local function de(v, fmt)
    return (string.format(fmt or "%.1f", v):gsub("%.", ","))
end

--- what happened, for the description (German, for the user)
local function result(n, r)
    local parts = {}
    if n.deadlock then
        parts[#parts + 1] = string.format("VERKLEMMUNG: nur %d von %d kommen an, ab t=%s s bewegt sich niemand mehr",
                n.arrived, n.vehicles, de(r.time - Scenarios.STUCK, "%.0f"))
    else
        parts[#parts + 1] = string.format("alle %d kommen an, nach %s s", n.vehicles, de(n.time))
    end
    parts[#parts + 1] = n.breaches == 0 and "Regel A immer eingehalten"
            or string.format("Regel A %d-mal verletzt", n.breaches)
    local touches = {}
    for _, f in ipairs(r.failures) do
        local a, b, t = f:match("vehicle (%S+) touched (%S+) at t=([%d%.]+) s")
        if a then touches[#touches + 1] = a .. " berührt " .. b .. " bei t=" .. de(tonumber(t)) .. " s" end
    end
    parts[#parts + 1] = #touches == 0 and "keine Berührung" or table.concat(touches, ", ")
    parts[#parts + 1] = string.format("längste Wartezeit %s s (%s)", de(n.longestWait), tostring(n.longestWho or "-"))
    return "Ergebnis: " .. table.concat(parts, "; ") .. "."
end

--- the l3-7 challenge for scenario spec in mode ("area" -> a, "merge" -> b), ends found by a first run; run once
--- more to say in its description what happened (and to keep it "open" when it fails: shown, not judged)
function Scenarios.comparison(spec, mode)
    local first = crossingChallenge(spec, mode)
    local r = Lab.runMany(first, { judge = "light", maxTime = first.maxTime, stuckTime = Scenarios.STUCK })
    local c = crossingChallenge(spec, mode, endsFrom(exitOrder(spec, r)))
    local run = Lab.runMany(c, { stuckTime = Scenarios.STUCK })
    local n = Scenarios.numbers(run)
    c.description = describe(spec, mode) .. " " .. result(n, run)
    if not run.passed then
        c.open = "comparison (b), kept to show what goes wrong: " .. table.concat(run.failures, "; ", 1,
                math.min(4, #run.failures))
    end
    return c, n, run
end

---------------------------------------------------------------------------------------------------------------------
-- measuring: what the comparison asks for

--- the numbers of one run: deadlock (someone never arrives), rule A breaches, touching, total time, longest wait
function Scenarios.numbers(r)
    local touched, longest, who = 0, 0, nil
    for _, f in ipairs(r.failures) do
        if f:find("touched", 1, true) then touched = touched + 1 end
    end
    local arrived = 0
    for _, v in ipairs(r.vehicles) do
        if v.finished then arrived = arrived + 1 end
        -- standing before it arrived (after the start), in one stretch
        local from, worst = nil, 0
        for _, s in ipairs(v.samples) do
            if math.abs(s.speed) < 0.05 and s.t > 1 and (not v.finished or s.t < v.metrics.time - 0.5) then
                from = from or s.t
                worst = math.max(worst, s.t - from)
            else
                from = nil
            end
        end
        if worst > longest then longest, who = worst, v.name end
    end
    return { deadlock = arrived < #r.vehicles or r.stuck == true, arrived = arrived, vehicles = #r.vehicles,
             breaches = #r.metrics.breaches, touched = touched, time = r.time, longestWait = longest,
             longestWho = who, minGapMargin = r.metrics.minGapMargin }
end

function Scenarios.format(name, n)
    return string.format("%-24s %s arrived %d/%d, rule A breaches %d, touched %d, time %.1f s, longest wait %.1f s"
            .. " (%s), min gap margin %s", name, n.deadlock and "DEADLOCK" or "ok      ", n.arrived, n.vehicles,
            n.breaches, n.touched, n.time, n.longestWait, tostring(n.longestWho),
            n.minGapMargin and string.format("%.2f m", n.minGapMargin) or "-")
end

---------------------------------------------------------------------------------------------------------------------
-- writing: readable JSON (as tools/make_following.lua)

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

function Scenarios.write(name, c)
    local path = LAB .. "/challenges/" .. name .. ".json"
    local f = assert(io.open(path, "wb"))
    f:write(pretty(c), "\n")
    f:close()
    print("wrote " .. path)
end

---------------------------------------------------------------------------------------------------------------------
-- the scenarios of features/right_of_way.feature (l3-1 .. l3-6b): each vehicle { name, from = { x, z } (the node
-- nearest), to = { x, z } or a group (an exit: those of a group end one behind the other, the first out furthest out),
-- delay (s) }

-- the roundabout (network.ADRoundabout): arms E, N, W, S (counter-clockwise on the map), lanes 3.5 m off the arm's
-- centre line, the arms' ends 140 m out
local RB = { E = 0, N = -math.pi / 2, W = -math.pi, S = -3 * math.pi / 2 }
local RB_ORDER = { "E", "N", "W", "S" }
local RB_LANE, RB_END = 3.5, 140

local function rbIn(k, d) return { turn(d, -RB_LANE, RB[k]) } end
local function rbOut(k, d) return { turn(d, RB_LANE, RB[k]) } end
--- the arm of the n-th exit from arm k (counter-clockwise)
local function rbExit(k, n)
    for i, a in ipairs(RB_ORDER) do
        if a == k then return RB_ORDER[(i - 1 + n) % 4 + 1] end
    end
end

local function xIn(k, d) return { turn(ADBuild.LANE, d, ARM[k]) } end
local function xOut(k, d) return { turn(-ADBuild.LANE, d, ARM[k]) } end

--- the challenge: def = { network, mode, vehicles, groups = { [group] = { points of its lane: first, last, step } } }
local function build(def, ends)
    local g = Lab.network("networks/" .. def.network .. ".xml")
    local vehicles = {}
    for i, v in ipairs(def.vehicles) do
        local from = type(v.from) == "table" and nodeAt(g, v.from[1], v.from[2]) or v.from
        local to
        if v.group then
            local p = def.groups[v.group]((ends and ends[v.name]) or 0)
            to = nodeAt(g, p[1], p[2])
        elseif type(v.to) == "table" then
            to = nodeAt(g, v.to[1], v.to[2])
        else
            to = v.to
        end
        vehicles[i] = vehicleOn(g, v.name, i, from, to, { startDelay = v.delay or 0, speed = v.speed or SPEED })
    end
    return { vehicles = vehicles, obstacles = {}, gap = 1, network = "networks/" .. def.network .. ".xml",
             junctionMode = def.mode or "area", maxTime = def.maxTime or 300 }
end

--- by group, the order in which they pass the group's check point (within 3 m): k-th -> k - 1 (places back)
local function groupEnds(def, r)
    local order = {}
    for i, v in ipairs(def.vehicles) do
        if v.group then
            local p = def.check[v.group]
            local t = math.huge
            for _, s in ipairs(r.vehicles[i].samples) do
                if (s.x - p[1]) ^ 2 + (s.z - p[2]) ^ 2 < 9 then t = s.t break end
            end
            order[v.group] = order[v.group] or {}
            table.insert(order[v.group], { name = v.name, t = t })
        end
    end
    local ends = {}
    for _, list in pairs(order) do
        table.sort(list, function(a, b) return a.t < b.t end)
        for k, e in ipairs(list) do ends[e.name] = k - 1 end
    end
    return ends
end

--- the challenge with its ends found by a first run, its description with what was measured
function Scenarios.scenario(def)
    local c = build(def)
    if def.groups then
        local r = Lab.runMany(c, { judge = "light", stuckTime = Scenarios.STUCK })
        c = build(def, groupEnds(def, r))
    end
    local run = Lab.runMany(c, { stuckTime = Scenarios.STUCK })
    local n = Scenarios.numbers(run)
    c.description = def.description .. " " .. result(n, run)
    if not run.passed then
        c.open = "not solved yet: " .. table.concat(run.failures, "; ", 1, math.min(4, #run.failures))
    end
    return c, n, run
end

-- l3-1: eight on the roundabout, two on every arm, all starting at once: the front one of each arm straight on (2nd
-- exit), the one behind it left (3rd exit). Every exit gets two: they end 30 m apart.
Scenarios.DEFS = {}
Scenarios.DEFS["l3-1-kreisverkehr"] = (function()
    local vs, groups, check = {}, {}, {}
    for _, k in ipairs(RB_ORDER) do
        vs[#vs + 1] = { name = k .. "1", from = rbIn(k, 60), group = rbExit(k, 2) }
        vs[#vs + 1] = { name = k .. "2", from = rbIn(k, 88), group = rbExit(k, 3) }
        groups[k] = function(back) return rbOut(k, RB_END - 30 * back) end
        check[k] = rbOut(k, 50)
    end
    return { network = "roundabout", vehicles = vs, groups = groups, check = check,
             description = "Kreisverkehr (networks/roundabout.xml: Ring 20 m Radius, vier Arme mit je einer Spur pro "
                .. "Richtung), acht Gespanne, zwei auf jedem Arm, alle fahren gleichzeitig los: das vordere jedes Arms "
                .. "fährt geradeaus (2. Ausfahrt), das hintere links (3. Ausfahrt). Wer im Ring ist, hat Vorfahrt; "
                .. "wer einfahren will, wartet an seiner Haltelinie, bis er frei bis hinter seine Ausfahrt kommt "
                .. "(Regel D), ohne dass einer im Ring bremsen muss." }
end)()

-- l3-2: one in the ring (from S to W, past the east entry) and one at the east entry that would reach the merge a
-- little earlier: the one at the entry waits and goes in behind the one in the ring
Scenarios.DEFS["l3-2-ring-zuerst"] = {
    network = "roundabout",
    vehicles = {
        { name = "R", from = rbIn("S", 45), to = rbOut("W", RB_END) },
        { name = "E", from = rbIn("E", 45), to = rbOut("W", RB_END - 30) },
    },
    description = "Kreisverkehr: R kommt aus dem Süden und fährt im Ring an der Ost-Einfahrt vorbei nach Westen. E "
        .. "will im Osten einfahren und wäre etwas früher an der Einmündung. Der Ring hat Vorfahrt: E wartet an "
        .. "seiner Haltelinie und fährt hinter R ein; R bremst nicht.",
}

-- l3-3: one entering in the east to go straight on (west), the one opposite entering in the west to the 3rd exit
-- (north): their ways do not meet in time, both go at once
Scenarios.DEFS["l3-3-beide-zugleich"] = {
    network = "roundabout",
    vehicles = {
        { name = "A", from = rbIn("E", 45), to = rbOut("W", RB_END) },
        { name = "B", from = rbIn("W", 45), to = rbOut("N", RB_END) },
    },
    description = "Kreisverkehr: A fährt im Osten ein und geradeaus (Westen), B gegenüber im Westen ein zur 3. "
        .. "Ausfahrt (Norden). Beide sind gleichzeitig an ihrer Haltelinie. Ihre Wege treffen sich nicht "
        .. "rechtzeitig: beide fahren ohne aufeinander zu warten (nichts wird reserviert).",
}

-- l3-4: X stands just behind the north exit (it drives off after 40 s); A from the east to the north (1st exit)
-- would stand in the ring: it waits at its entry's stop line
Scenarios.DEFS["l3-4-kreisel-voll"] = {
    network = "roundabout",
    vehicles = {
        { name = "X", from = rbOut("N", 42), to = rbOut("N", RB_END), delay = 40 },
        { name = "A", from = rbIn("E", 45), to = rbOut("N", RB_END - 30) },
    },
    description = "Kreisverkehr: X steht direkt hinter der Nord-Ausfahrt (es fährt erst nach 40 s los). A kommt "
        .. "von Osten und will dort hinaus (1. Ausfahrt). Hinter seiner Ausfahrt ist kein Platz für seine ganze "
        .. "Länge + 5 m: A wartet an seiner Haltelinie, statt einzufahren und im Ring stehen zu bleiben, und fährt "
        .. "erst, wenn X Platz gemacht hat.",
}

-- l3-5: A turns left from the south and waits for the oncoming N1, N2; W comes from the west (A's left: A would go
-- first) while A waits: W goes without waiting for A
Scenarios.DEFS["l3-5-wer-wartet"] = {
    network = "kreuzung",
    vehicles = {
        { name = "A", from = xIn("S", 45), to = xOut("W", 150) },
        { name = "N1", from = xIn("N", 58), to = xOut("S", 150) },
        { name = "N2", from = xIn("N", 88), to = xOut("S", 120) },
        { name = "W", from = xIn("W", 75), to = xOut("E", 150) },
    },
    description = "Kreuzung (Haltelinien vor der Kreuzung): A biegt aus dem Süden links ab und wartet auf den "
        .. "Gegenverkehr N1, N2 (geradeaus). W kommt von Westen geradeaus; A käme von rechts und hätte Vorfahrt "
        .. "vor W, aber A wartet selbst: wer selbst wartet, ist für niemanden ein Grund zu warten. W fährt durch.",
}

-- l3-6: road before yard path (networks/hofweg.xml)
Scenarios.DEFS["l3-6-hofweg"] = {
    network = "hofweg",
    vehicles = {
        { name = "S", from = { -70, 0 }, to = { 150, 0 } },
        { name = "H", from = { -15, 60 }, to = { 120, 0 } },
    },
    description = "Ein Gespann H kommt aus einem Hofweg (aufgezeichnet, ohne Verkehrssystem-Flag) auf eine Straße "
        .. "des Verkehrssystems; S kommt auf der Straße. Straße vor Hofweg: H wartet an seiner Haltelinie, bis die "
        .. "Straße bis zu seinem sicheren Punkt frei ist, und reiht sich hinter S ein.",
}

-- l3-6b: right before left at equal roads: A from the south straight on, B from the east (A's right) straight on, at
-- the same time
Scenarios.DEFS["l3-6b-rechts-vor-links"] = {
    network = "kreuzung",
    vehicles = {
        { name = "A", from = xIn("S", 50), to = xOut("N", 150) },
        { name = "B", from = xIn("E", 50), to = xOut("W", 150) },
    },
    description = "Kreuzung gleichrangiger Straßen (Haltelinien vor der Kreuzung): A kommt von Süden, B von Osten, "
        .. "beide geradeaus und gleichzeitig. B kommt von rechts: B fährt zuerst, A wartet an seiner Haltelinie.",
}

---------------------------------------------------------------------------------------------------------------------
-- the scenarios by name

Scenarios.ORDER, Scenarios.MAKE = {}, {}

local function add(name, make)
    Scenarios.MAKE[name] = make
    table.insert(Scenarios.ORDER, name)
end

for _, spec in ipairs(Scenarios.CROSSING) do
    for _, m in ipairs({ { "a", "area" }, { "b", "merge" } }) do
        add("l3-7-kreuzung-" .. spec.key .. "-" .. m[1], function() return Scenarios.comparison(spec, m[2]) end)
    end
end
for _, name in ipairs({ "l3-1-kreisverkehr", "l3-2-ring-zuerst", "l3-3-beide-zugleich", "l3-4-kreisel-voll",
                        "l3-5-wer-wartet", "l3-6-hofweg", "l3-6b-rechts-vor-links" }) do
    add(name, function() return Scenarios.scenario(Scenarios.DEFS[name]) end)
end

if not (arg and arg[0] and arg[0]:find("make_network_scenarios")) then
    return Scenarios
end

Scenarios.writeNetworks()
local wanted = {}
for i = MEASURE and 2 or 1, #arg do wanted[arg[i]] = true end
local rows = {}
for _, name in ipairs(Scenarios.ORDER) do
    if next(wanted) == nil or wanted[name] then
        local c, n, r = Scenarios.MAKE[name]()
        if MEASURE then
            if n == nil then
                r = Lab.runMany(c, { stuckTime = Scenarios.STUCK })
                n = Scenarios.numbers(r)
            end
            rows[#rows + 1] = Scenarios.format(name, n)
            print(rows[#rows])
            for _, f in ipairs(r.failures) do print("    " .. f) end
        end
        Scenarios.write(name, c)
    end
end
if #rows > 0 then
    print("\n" .. table.concat(rows, "\n"))
end
