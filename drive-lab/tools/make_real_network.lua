--[[
drive-lab - make_real_network
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Many vehicles on the user's real AutoDrive network (lesson 4). The network: a snapshot of the user's savegame3
(tests/data/savegame3_ad.xml; the page shows it as networks/savegame3-snapshot.xml, the same file).

  luajit tools/make_real_network.lua matrix            which markers each kind of vehicle can drive between
  luajit tools/make_real_network.lua write             writes challenges/l4-1-echtes-netz-50.json, l4-2-hof-10.json
  luajit tools/make_real_network.lua run <name> [s]    runs a challenge (default its maxTime) and prints the report
                                                       (arrivals, deadlocks, rule A, touching, driving errors, mod
                                                       time per frame, route times, the JSON's size)

The scenario (the user, 2026-12-10: "you must be able to manoeuvre 50 vehicles on such a course at once"):
  - the user's rigs (Fendt 1050 / 930, Axion 960 with Cargos 750 / 760) and some choppers (header folded on the road);
  - each starts on the network on a straight stretch of a way between two markers, at least `spacing` m from every
    other one (room for rule A, no overlap), outside the junction areas;
  - each has a tour of markers it can drive between (traffic.Fleet: plans, waits 10-30 s at each, drives on);
    markers AutoDrive cannot reach or leave, or only through a corner the vehicle cannot drive, are left out (the
    matrix);
  - choppers only drive between fields.
]]

local script = (arg and arg[0] or "tools/make_real_network.lua"):gsub("\\", "/")
local toolsDir = script:match("^(.*)/[^/]*$") or "."
local LAB = toolsDir:gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local AD = require("network.ADNetwork")
local Lab = require("Lab")
local Fleet = require("traffic.Fleet")
local Vehicles = require("sim.Vehicles")

local Real = {}

Real.NETWORK = "tests/data/savegame3_ad.xml"
Real.PAGE_NETWORK = "networks/savegame3-snapshot.xml"   -- the same file, where the page lists networks

Real.KINDS = {
    { key = "F1050-C750", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750" },
    { key = "F1050-C760", vehicle = "rig", tractor = "fendt1050", trailer = "cargos760" },
    { key = "F930-C750", vehicle = "rig", tractor = "fendt930", trailer = "cargos750" },
    { key = "A960-C760", vehicle = "rig", tractor = "axion960", trailer = "cargos760" },
    { key = "Häcksler", vehicle = "chopper", header = "folded" },
}

local PALETTE = { "#1f6fd1", "#7b3fb0", "#0f8b8d", "#8d5a2b", "#c2185b", "#2e7d32", "#ef6c00", "#5d4037",
                  "#00838f", "#ad1457", "#6a1b9a", "#283593" }

function Real.graph()
    return Lab.network(Real.NETWORK)
end

local function probe(kind)
    if kind.vehicle == "chopper" then
        return Vehicles.chopper({ x = 0, z = 0, yaw = 0 },
                kind.header == "folded" and { headerWidth = Lab.MANY.foldedHeaderWidth } or nil)
    end
    return Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = kind.tractor, trailer = kind.trailer })
end

--- the markers it is worth trying: every one AutoDrive can reach from another one
function Real.markers(g)
    local out = {}
    for _, m in ipairs(g.markers) do out[#out + 1] = m end
    return out
end

--- for one kind of vehicle: which markers it can drive between, arriving as the route arrives (the node before the
--- marker) -> { [a] = { [b] = { ok, length, why, prev } } } by marker name, and the prev node of each arrival
function Real.matrix(g, kind, fleet)
    fleet = fleet or Fleet.new(g, nil, {})
    local ms = Real.markers(g)
    local v = probe(kind)
    local out, arrivePrev = {}, {}
    -- where each marker is arrived from (the most common node before it)
    for _, b in ipairs(ms) do
        local count = {}
        for _, a in ipairs(ms) do
            if a ~= b then
                local r = AD.findRoute(g, a.id, b.id)
                if r and #r.nodes >= 2 then
                    local p = r.nodes[#r.nodes - 1]
                    count[p] = (count[p] or 0) + 1
                end
            end
        end
        local best, bc
        for p, c in pairs(count) do
            if bc == nil or c > bc or (c == bc and p < best) then best, bc = p, c end
        end
        arrivePrev[b.name] = best
    end
    for _, a in ipairs(ms) do
        out[a.name] = {}
        for _, b in ipairs(ms) do
            if a ~= b then
                local cell = { ok = false }
                if arrivePrev[a.name] then
                    local m = fleet:add(#fleet.order + 1, { vehicle = v, tour = { b.id }, names = { b.name }, at = a.id,
                                                            prev = arrivePrev[a.name] })
                    fleet:planNow(m)
                    if m.state == "driving" then
                        local leg = m.legs[#m.legs]
                        cell = { ok = true, length = leg.length, replans = leg.replans, maxCut = leg.maxCut }
                    else
                        cell = { ok = false, why = m.skipped[#m.skipped] and m.skipped[#m.skipped].why }
                    end
                else
                    cell.why = "not reached"
                end
                out[a.name][b.name] = cell
            end
        end
    end
    return out, arrivePrev
end

--- the markers of a matrix that can be both reached and left (each at least `min` others both ways)
function Real.usable(matrix, min)
    local out = {}
    for a, row in pairs(matrix) do
        local outN, inN = 0, 0
        for b, cell in pairs(row) do
            if cell.ok then outN = outN + 1 end
            if matrix[b][a] and matrix[b][a].ok then inN = inN + 1 end
        end
        if outN >= (min or 1) and inN >= (min or 1) then out[#out + 1] = a end
    end
    table.sort(out)
    return out
end

function Real.printMatrix(g)
    for _, kind in ipairs(Real.KINDS) do
        local c0 = Lab.clock()
        local m = Real.matrix(g, kind)
        local usable = Real.usable(m, 1)
        local set = {}
        for _, n in ipairs(usable) do set[n] = true end
        print(string.format("%s: radius %.1f m, %d of %d markers usable (%.1f s)", kind.key,
                require("drive.RouteCourse").minRadius(probe(kind)), #usable, #g.markers, Lab.clock() - c0))
        local why = {}
        for a, row in pairs(m) do
            for b, cell in pairs(row) do
                if not cell.ok and cell.why and set[a] ~= nil then
                    why[cell.why] = (why[cell.why] or 0) + 1
                end
            end
        end
        local notUsable = {}
        for _, mk in ipairs(g.markers) do if not set[mk.name] then notUsable[#notUsable + 1] = mk.name end end
        print("  not usable: " .. table.concat(notUsable, ", "))
        local list = {}
        for w, c in pairs(why) do list[#list + 1] = { w, c } end
        table.sort(list, function(x, y) return x[2] > y[2] end)
        for i = 1, math.min(12, #list) do print(string.format("  %4d x %s", list[i][2], list[i][1])) end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- the scenario

--- the nodes of the junction areas (a start keeps clear of them)
local function areaPoints(g)
    local pts = {}
    for _, area in ipairs(AD.junctionAreas(g, { mode = "area" })) do
        for id in pairs(area.nodeSet) do
            local n = g.byId[id]
            pts[#pts + 1] = { n.x, n.z }
        end
    end
    return pts
end

local function near(pts, x, z, d)
    for _, p in ipairs(pts) do
        if (p[1] - x) ^ 2 + (p[2] - z) ^ 2 < d * d then return true end
    end
    return false
end

--- the heading change along the route's last `len` m before node index k (deg)
local function bendBefore(g, nodes, k, len)
    local n = g.byId[nodes[k]]
    local s, j = 0, k
    local yaw0
    local worst = 0
    while j > 1 and s < len do
        local a, b = g.byId[nodes[j - 1]], g.byId[nodes[j]]
        local yaw = math.atan2(b.x - a.x, b.z - a.z)
        yaw0 = yaw0 or yaw
        local d = math.abs((yaw - yaw0 + math.pi) % (2 * math.pi) - math.pi)
        if d > worst then worst = d end
        s = s + math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        j = j - 1
    end
    if s < len then return 180 end
    return math.deg(worst), n
end

--- a random walk of `len` markers over what the kind can drive, closing back to its first (-> names or nil)
local function tourOf(matrix, allowed, len)
    local names = {}
    for _, a in ipairs(allowed) do names[#names + 1] = a end
    for _ = 1, 200 do
        local t = { names[math.random(#names)] }
        local ok = true
        for i = 2, len do
            local row, opts = matrix[t[i - 1]], {}
            for _, b in ipairs(names) do
                if row[b] and row[b].ok and b ~= t[i - 1] then opts[#opts + 1] = b end
            end
            if #opts == 0 then ok = false break end
            t[i] = opts[math.random(#opts)]
        end
        if ok and matrix[t[len]][t[1]] and matrix[t[len]][t[1]].ok then return t end
    end
    return nil
end

local function isField(name)
    return name:match("^Feld") or name:match("^Fiel")
end

--- the scenario: { count, choppers (every n-th), seed, region = { x, z, r } (markers and starts within), spacing,
--- tourLength, maxTime, dwell } -> the challenge
function Real.scenario(g, o)
    math.randomseed(o.seed or 1)
    local matrices = {}
    local fleet = Fleet.new(g, nil, {})
    local areas = areaPoints(g)
    local starts = {}
    local vehicles = {}
    for i = 1, o.count do
        local kind
        if o.choppers and i % o.choppers == 0 then kind = Real.KINDS[5] else kind = Real.KINDS[(i - 1) % 4 + 1] end
        local mx = matrices[kind.key]
        if mx == nil then
            mx = Real.matrix(g, kind, fleet)
            matrices[kind.key] = mx
        end
        local allowed = {}
        for _, name in ipairs(Real.usable(mx, 1)) do
            local m = g.byId[AD.markerByName(g, name).id]
            local inRegion = o.region == nil or (m.x - o.region.x) ^ 2 + (m.z - o.region.z) ^ 2 <= o.region.r ^ 2
            if inRegion and (kind.vehicle ~= "chopper" or isField(name)) then allowed[#allowed + 1] = name end
        end
        local tour = assert(tourOf(mx, allowed, math.min(o.tourLength or 6, #allowed)), kind.key .. ": no tour")
        -- the start: on a way it can drive to its first marker, on a straight stretch, clear of the others
        local placed
        for _ = 1, 400 do
            local from = allowed[math.random(#allowed)]
            local cell = mx[from][tour[1]]
            if from ~= tour[1] and cell and cell.ok then
                local r = AD.findRoute(g, AD.markerByName(g, from).id, AD.markerByName(g, tour[1]).id)
                local L = #r.nodes
                if L > 12 then
                    local k = math.random(6, L - 4)
                    local n = g.byId[r.nodes[k]]
                    local toEnd = 0
                    for j = k + 1, L do
                        local a, b = g.byId[r.nodes[j - 1]], g.byId[r.nodes[j]]
                        toEnd = toEnd + math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
                    end
                    local bend = bendBefore(g, r.nodes, k, 30)
                    local inRegion = o.region == nil or (n.x - o.region.x) ^ 2 + (n.z - o.region.z) ^ 2 <= o.region.r ^ 2
                    if inRegion and bend < 12 and toEnd > 40 and not near(areas, n.x, n.z, 25)
                            and not near(starts, n.x, n.z, o.spacing or 60) then
                        placed = { node = n.id, prev = r.nodes[k - 1], x = n.x, z = n.z }
                        break
                    end
                end
            end
        end
        assert(placed, "vehicle " .. i .. ": no place to start")
        starts[#starts + 1] = { placed.x, placed.z }
        local v = { name = string.format("%s %d", kind.vehicle == "chopper" and "H" or "G", i),
                    color = PALETTE[(i - 1) % #PALETTE + 1], vehicle = kind.vehicle, tractor = kind.tractor,
                    trailer = kind.trailer, header = kind.header, speed = 5, reverseSpeed = 1.5, startDelay = 0,
                    route = { from = placed.node, prev = placed.prev }, tour = tour, kind = kind.key,
                    sections = {}, drawn = {}, waypoints = {} }
        vehicles[i] = v
    end
    return { network = Real.PAGE_NETWORK, vehicles = vehicles, obstacles = {}, gap = 1, junctionMode = "area",
             maxTime = o.maxTime or 1200, dwell = o.dwell or { 10, 30 },
             output = { compact = true, sampleEvery = o.sampleEvery or 2, courseStep = o.courseStep or 10 },
             suite = "tests/test_real_network.lua" }
end

Real.SCENARIOS = {
    ["l4-1-echtes-netz-50"] = { count = 50, choppers = 10, seed = 4, spacing = 60, tourLength = 6, maxTime = 1200,
        sampleEvery = 3,
        description = "Das echte Netz (savegame3, Flat_Acres_4X_map, Stand 10.12.2026): 50 Fahrzeuge zugleich, 45 " ..
                "Gespanne (Fendt 1050 / 930, Axion 960 mit Cargos 750 / 760) und 5 Häcksler (Vorsatz auf der Straße " ..
                "eingeklappt). Jedes fährt eine Runde von Markern, die es anfahren und wieder verlassen kann, wartet " ..
                "an jedem 10-30 s und fährt weiter; 20 Minuten." },
    ["l4-2-hof-10"] = { count = 10, choppers = nil, seed = 2, spacing = 35, tourLength = 5, maxTime = 900,
        region = { x = 1700, z = -1700, r = 300 },
        description = "Der Hof (savegame3): 10 Gespanne zwischen den Hof-Markern (Mehrzweck, Grain-silo-unload, " ..
                "Silage, Geräte, Silo-Raps, Silo3), alle zugleich; 15 Minuten." },
}

--- the first leg of each vehicle as its sections (for the page to show where it starts; the lab plans itself)
function Real.withFirstLegs(g, c)
    local fleet = Fleet.new(g, nil, {})
    for i, v in ipairs(c.vehicles) do
        local kind
        for _, k in ipairs(Real.KINDS) do if k.key == v.kind then kind = k end end
        local m = fleet:add(i, { vehicle = probe(kind), tour = { AD.markerByName(g, v.tour[1]).id }, names = { v.tour[1] },
                                 at = v.route.from, prev = v.route.prev })
        fleet:planNow(m)
        if m.course then
            local thin = Lab.thinCourse(m.course, 5)
            local secs = {}
            for k, sec in ipairs(thin.sections) do
                local pts = {}
                for j, p in ipairs(sec.points) do pts[j] = { x = p.x, z = p.z } end
                secs[k] = { reverse = sec.reverse, points = pts }
            end
            v.sections = secs
        end
    end
    return c
end

function Real.write(name)
    local g = Real.graph()
    local def = Real.SCENARIOS[name]
    local c = Real.scenario(g, def)
    c.description = def.description
    Real.withFirstLegs(g, c)
    local path = LAB .. "/challenges/" .. name .. ".json"
    local f = assert(io.open(path, "wb"))
    f:write(Json.encode(c))
    f:close()
    print("wrote " .. path)
end

---------------------------------------------------------------------------------------------------------------------
-- the run and its report

local function readJson(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return Json.decode(s)
end

--- the network check's findings within d m of (x, z): "kind (severity) text"
local function findingsNear(check, x, z, d)
    local out = {}
    for _, fd in ipairs(check.findings) do
        if fd.x and (fd.x - x) ^ 2 + (fd.z - z) ^ 2 <= d * d then
            out[#out + 1] = string.format("%s/%s: %s", fd.kind, fd.severity, fd.text)
        end
    end
    return out
end

--- the run's numbers (-> a table; also printed when `print_` is true)
function Real.report(c, r, g, print_)
    local P = print_ and print or function() end
    local ADCheck = require("network.ADCheck")
    local check = ADCheck.check(g)
    local rep = { vehicles = #r.vehicles, time = r.time }
    -- arrivals
    local minA, maxA, total, never = math.huge, 0, 0, {}
    local perVehicle = {}
    for _, v in ipairs(r.vehicles) do
        local n = v.arrivals and #v.arrivals or 0
        perVehicle[#perVehicle + 1] = string.format("%s:%d", v.name, n)
        minA, maxA, total = math.min(minA, n), math.max(maxA, n), total + n
        if n == 0 then never[#never + 1] = v.name end
    end
    rep.arrivals = { min = minA, max = maxA, total = total, never = never }
    P(string.format("time %.0f s, %d vehicles; arrivals: %d in all, per vehicle %d..%d; never: %s", r.time,
            #r.vehicles, total, minA, maxA, #never > 0 and table.concat(never, ", ") or "none"))
    P("  " .. table.concat(perVehicle, " "))
    -- skipped markers
    local skips = {}
    for _, v in ipairs(r.vehicles) do
        for _, s in ipairs(v.skipped or {}) do skips[#skips + 1] = v.name .. " -> " .. s.marker .. ": " .. s.why end
    end
    rep.skipped = skips
    P(string.format("skipped markers: %d", #skips))
    for i = 1, math.min(10, #skips) do P("  " .. skips[i]) end
    -- deadlocks and long stands
    rep.deadlocks = {}
    P(string.format("stands >= %d s: %d; deadlocks (>= %d s): %d", Lab.MANY.standReport, #r.stands,
            Lab.MANY.deadlockTime, #r.deadlocks))
    for _, st in ipairs(r.stands) do
        local line = string.format("  %s stood %.0f s from t=%.0f%s at (%.0f, %.0f) node %s, waits for %s, junction %s",
                st.vehicle, st.duration, st.from, st.still and " (still)" or "", st.x, st.z, tostring(st.node),
                tostring(st.waitsForName), tostring(st.junction))
        if st.duration >= Lab.MANY.deadlockTime then rep.deadlocks[#rep.deadlocks + 1] = line end
        P(line)
    end
    -- rule A and touching
    rep.breaches = #r.metrics.breaches
    local touches = 0
    for _, f in ipairs(r.failures) do if f:find("touched", 1, true) then touches = touches + 1 end end
    rep.touches = touches
    P(string.format("rule A breaches: %d (min gap margin %.2f m); touches: %d", #r.metrics.breaches,
            r.metrics.minGapMargin or 0, touches))
    for i, b in ipairs(r.metrics.breaches) do
        if i > 15 then break end
        P(string.format("  %s t=%.1f gap %.2f < %.2f at (%.0f, %.0f), ahead %s", b.vehicle, b.t, b.gap, b.required,
                b.x or 0, b.z or 0, tostring(b.ahead)))
    end
    for _, f in ipairs(r.failures) do if f:find("touched", 1, true) then P("  " .. f) end end
    -- driving errors
    local legs = {}
    for _, v in ipairs(r.vehicles) do
        for _, L in ipairs(v.legs or {}) do
            if L.worstLateral then legs[#legs + 1] = { v = v.name, L = L } end
        end
    end
    table.sort(legs, function(a, b) return a.L.worstLateral > b.L.worstLateral end)
    rep.worstLateral = legs[1] and legs[1].L.worstLateral or 0
    P("worst lateral deviations (m, off its own course):")
    for i = 1, math.min(10, #legs) do
        local L = legs[i].L
        local near_ = L.worstLateralX and findingsNear(check, L.worstLateralX, L.worstLateralZ, 15) or {}
        P(string.format("  %.2f %s %s -> %s at (%.0f, %.0f) node %s%s", L.worstLateral, legs[i].v,
                L.worstLateralReverse and "(backwards)" or "", L.to, L.worstLateralX or 0, L.worstLateralZ or 0,
                tostring(L.worstLateralNode), #near_ > 0 and ("; check: " .. near_[1]) or ""))
    end
    local jk = {}
    for _, v in ipairs(r.vehicles) do
        if v.metrics.jackknifed then
            local at = v.metrics.jackknifeAt or {}
            local near_ = at.x and findingsNear(check, at.x, at.z, 15) or {}
            jk[#jk + 1] = string.format("%s at t=%.0f (%.0f, %.0f) node %s%s", v.name, at.t or 0, at.x or 0, at.z or 0,
                    tostring(at.node), #near_ > 0 and ("; check: " .. near_[1]) or "")
        end
    end
    rep.jackknifes = jk
    P(string.format("jackknifed: %d", #jk))
    for _, l in ipairs(jk) do P("  " .. l) end
    -- corners cut
    local cuts, worstCut = 0, nil
    for _, v in ipairs(r.vehicles) do
        for _, L in ipairs(v.legs or {}) do
            for _, ct in ipairs(L.cuts or {}) do
                cuts = cuts + 1
                if worstCut == nil or ct.cut > worstCut.cut then worstCut = ct end
            end
        end
    end
    if worstCut then
        P(string.format("largest corner cut: %.2f m at (%.0f, %.0f) node %s, radius after %.1f m", worstCut.cut,
                worstCut.x, worstCut.z, tostring(worstCut.node), worstCut.radius))
    end
    -- timings
    local M = r.metrics.modTime
    if M then
        rep.modTime = M
        P(string.format("mod time per frame: mean %.3f ms, worst %.2f ms (t=%.1f), frames > 2 ms: %d, > 5 ms: %d of %d",
                M.perFrame, M.worst, M.worstAt or 0, M.over2ms, M.over5ms, M.frames))
        P(string.format("  of it planning: mean %.4f ms, worst %.2f ms", M.planningPerFrame, M.planningWorst))
    end
    local PL = r.metrics.planning
    if PL then
        rep.planning = PL
        P(string.format("planning: %d plans (%d route searches), per plan mean %.2f ms worst %.2f ms of work, at most %d " ..
                "frames, at most %.0f units in a frame; setup %.0f ms", PL.plans, PL.routes, PL.meanMs, PL.worstMs,
                PL.maxFrames, PL.maxUnitsPerFrame, PL.setupMs))
        for name, ph in pairs(PL.phases or {}) do
            P(string.format("  %-9s %6d steps, %.2f us per unit, worst step %.2f ms (%.0f units)", name, ph.steps,
                    ph.units > 0 and ph.ms * 1000 / ph.units or 0, ph.worstMs, ph.worstUnits or 0))
        end
    end
    return rep
end

--- the result as run.lua gives it to the page, its size in bytes
function Real.jsonSize(r)
    local s = Json.encode(r)
    return #s, s
end

function Real.run(name, maxTime)
    local c = readJson(LAB .. "/challenges/" .. name .. ".json")
    if maxTime then c.maxTime = maxTime end
    local g = Lab.network(c.network)
    local c0 = os.clock()
    local r = Lab.runMany(c, { timing = true })
    local wall = os.clock() - c0
    print(string.format("%s: %.0f s simulated in %.0f s", name, r.time, wall))
    local rep = Real.report(c, r, g, true)
    local size = Real.jsonSize(r)
    print(string.format("JSON for the page: %.2f MB", size / 1e6))
    rep.jsonBytes = size
    return r, rep
end
---------------------------------------------------------------------------------------------------------------------

local cmd = arg and arg[1]
if cmd == "matrix" then
    Real.printMatrix(Real.graph())
elseif cmd == "write" then
    for _, name in ipairs({ "l4-1-echtes-netz-50", "l4-2-hof-10" }) do
        if arg[2] == nil or arg[2] == name then Real.write(name) end
    end
elseif cmd == "run" then
    Real.run(arg[2] or "l4-2-hof-10", tonumber(arg[3]))
end

return Real
