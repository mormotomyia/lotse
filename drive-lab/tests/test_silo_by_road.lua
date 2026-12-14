--[[
The full one by road to a silo of the user's network and back to its crew (features/silo_by_road.feature): team.Trips, with
team.RowTeam and team.Alone on the field and traffic.Junctions on the road. A field laid beside a road of the savegame3
snapshot, some 45 m off it; the silo: the marker "Silage-1".
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")
local Lab = require("Lab")
local AD = require("network.ADNetwork")
local Crews, RowTeam = require("team.Crews"), require("team.RowTeam")
local Round = require("team.Round")
local Trips = require("team.Trips")
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Traffic = require("traffic.Traffic")
local Vehicles = require("sim.Vehicles")

local NETWORK, SILO = "networks/savegame3-snapshot.xml", "Silage-1"
-- two places by a road of it: { x, z (on the road), yaw (from the field to the road) }
local BY_THE_SILO, FURTHER_OFF = { 1000, -1263, 0 }, { 1403, -1399, math.pi / 2 }

--- where the field's frame lies on the map: the middle of its far side `off` m before the place on the road
local function besideTheRoad(field, place, off)
    local s, c = math.sin(place[3]), math.cos(place[3])
    local mid, deep = (field.width - field.across) / 2, off + field.length + field.headland + field.strip
    return { x = place[1] - mid * c - deep * s, z = place[2] + mid * s - deep * c, yaw = place[3] }
end

local runs = {}
--- more: field's values; choppers (1), unloaders (2 each), place, others (vehicles on the road), maxTime
local function drive(across, length, more)
    more = more or {}
    local key = { across, length }
    for _, k in ipairs({ "unload", "choppers", "unloaders", "place", "others", "roadSpeeds" }) do key[#key + 1] = k .. tostring(more[k]) end
    key = table.concat(key, " ")
    if runs[key] then return runs[key] end
    local n = more.choppers or 1
    local field = { pattern = n == 1 and "spiral" or nil, beds = n > 1 and n or nil, across = across, length = length, width = 7.5, headland = 22.5,
                    strip = 4, litresPerSquareMetre = 10, unload = more.unload or 60, silo = SILO }
    field.at = besideTheRoad(field, more.place or BY_THE_SILO, 45)
    local vehicles = {}
    for c = 1, n do
        vehicles[c] = { name = "H" .. c, vehicle = "chopper", headerWidth = 7.5, speed = F.CHOPPER, bed = n > 1 and c or nil }
    end
    for i = 1, more.unloaders or 2 * n do
        vehicles[#vehicles + 1] = { name = string.char(64 + i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                                    roadSpeed = more.roadSpeeds and more.roadSpeeds[i], beside = { of = "H" .. ((i - 1) % n + 1) } }
    end
    for _, v in ipairs(more.others or {}) do vehicles[#vehicles + 1] = v end
    runs[key] = Lab.runMany({ network = NETWORK, field = field, vehicles = vehicles, maxTime = more.maxTime or 2500 })
    return runs[key]
end

local function named(r, name) for _, v in ipairs(r.vehicles) do if v.name == name then return v end end end
local function unloader(r, k) return named(r, string.char(64 + k)) end
local function distance(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end
local function beyondGate(r, s) return (s.x - r.field.gate.x) * math.sin(r.field.gate.yaw) + (s.z - r.field.gate.z) * math.cos(r.field.gate.yaw) end

--- a marker as the field sees it
local function marker(r, name)
    local g = Lab.network(NETWORK)
    local n, at = g.byId[AD.markerByName(g, name).id], r.field.at
    local dx, dz, s, c = n.x - at.x, n.z - at.z, math.sin(at.yaw), math.cos(at.yaw)
    return { x = dx * c - dz * s, z = dx * s + dz * c }
end

TestSiloByRoad = {}

function TestSiloByRoad:testThereAndBack()
    local r = drive(120, 130)
    F.assertAllInTheWagons(r)
    local silo, whole = marker(r, SILO), 0
    for _, t in ipairs(r.trips) do
        if t.there then
            whole = whole + 1
            local samples = unloader(r, t.k).samples
            local emptied, took = false, false
            for _, s in ipairs(samples) do
                -- it unloads at the marker, nowhere else
                if s.t > t.silo + 1 and s.t < t.empty then
                    lu.assertTrue(distance(s, silo) < 1, "unloads " .. distance(s, silo) .. " m off")
                end
                if s.t > t.empty then emptied = emptied or s.pipe.fill == 0 end
                if s.t > t.there and s.pipe.fill > 0.1 then took = true end
            end
            lu.assertTrue(emptied)
            lu.assertTrue(took, "it never took over again")
        end
    end
    lu.assertTrue(whole >= 2, whole .. " trips there and back")
end

--- its crew has no place for it yet: it waits on the track, before the gate
function TestSiloByRoad:testItWaitsBeforeTheGate()
    local r = drive(120, 130)
    local t, waits, stood = r.trips[1], Round.waits(r.field.gate), 0
    for _, s in ipairs(unloader(r, t.k).samples) do
        if s.t > t.there and s.pipe.job == "road" and s.speed < 0.05 then
            stood = stood + 1
            lu.assertTrue(distance(s, waits) < 0.5, "it stands " .. distance(s, waits) .. " m off")
        end
    end
    lu.assertTrue(stood > 0)
end

--- somewhere else by a road that runs across the map the other way, three times as far
function TestSiloByRoad:testAFieldTurnedOnTheMap()
    local r = drive(120, 130, { place = FURTHER_OFF })
    F.assertAllInTheWagons(r)
    lu.assertAlmostEquals(r.field.at.yaw, math.pi / 2, 1e-9)
    lu.assertTrue(r.trips[1].there ~= nil)
    lu.assertTrue(r.trips[1].there - r.trips[1].off > drive(120, 130).trips[1].there - drive(120, 130).trips[1].off + 60)
end

--- its crew finds a place for it on the field while it is far away yet, with the rest of its way by road reckoned in
function TestSiloByRoad:testItsCrewReckonsWithTheWayByRoad()
    for name, r in pairs({ near = drive(120, 130), far = drive(120, 130, { place = FURTHER_OFF, unload = 100 }) }) do
        for _, t in ipairs(r.trips) do
            if t.there then
                local took = t.there - t.sets
                lu.assertTrue(math.abs(took - t.reckoned) < 0.12 * took, string.format("%s: %.0f s, reckoned with %.0f", name, took, t.reckoned))
            end
        end
    end
    local r = drive(120, 130, { place = FURTHER_OFF, unload = 100 })
    F.assertAllInTheWagons(r)
    local t, called = r.trips[1], nil
    for _, s in ipairs(unloader(r, t.k).samples) do
        if s.t > t.sets and s.pipe.job == "coming" then called = s; break end
    end
    lu.assertNotNil(called)
    lu.assertTrue(called.t < t.there - 30, string.format("called %.0f s before it is there", t.there - called.t))
    lu.assertTrue(math.abs(beyondGate(r, called)) > 60)
end

--- it drives from the silo to its crew without a stop on the road or at the gate
function TestSiloByRoad:testItComesInWithoutAStop()
    local r = drive(120, 130, { place = FURTHER_OFF, unload = 100 })
    local t, slowest = r.trips[1], math.huge
    for _, s in ipairs(unloader(r, t.k).samples) do
        if s.t > t.sets + 5 and s.t < t.there + 10 then slowest = math.min(slowest, s.speed) end
    end
    lu.assertTrue(slowest > 1.5, "down to " .. slowest .. " m/s")
    slowest = math.huge
    for _, s in ipairs(unloader(r, t.k).samples) do
        if s.t > t.off and s.t < t.silo - 10 then slowest = math.min(slowest, s.speed) end
    end
    lu.assertTrue(slowest > 1.5, "out: down to " .. slowest .. " m/s")
end

function TestSiloByRoad:testAsFastAsSetInAutoDrive()
    local set = { 63 / 3.6, 25 / 3.6 }
    local r = drive(120, 130, { place = FURTHER_OFF, roadSpeeds = set })
    F.assertAllInTheWagons(r)
    local whole = {}
    for _, t in ipairs(r.trips) do
        if t.there then
            local fastest = 0
            for _, s in ipairs(unloader(r, t.k).samples) do
                if s.t > t.off and s.t < t.there then fastest = math.max(fastest, s.speed) end
            end
            lu.assertTrue(fastest < set[t.k] + 0.3, string.format("%d drives %.1f m/s", t.k, fastest))
            lu.assertTrue(fastest > 0.85 * set[t.k], string.format("%d only drives %.1f m/s", t.k, fastest))
            -- (reckoned with its own speed; has it to wait it takes longer)
            local took = t.there - t.sets
            lu.assertTrue(t.reckoned > 0.85 * took - 10 and t.reckoned < 1.15 * took, string.format("%d: %.0f s, reckoned %.0f", t.k, took, t.reckoned))
            whole[t.k] = took
        end
    end
    lu.assertNotNil(whole[1])
    lu.assertNotNil(whole[2])
    lu.assertTrue(whole[1] < whole[2])
end

--- does not come in time: the chopper waits, nothing is lost
function TestSiloByRoad:testTheNextOneIsNotBackYet()
    local r = drive(120, 130, { unload = 400 })
    F.assertAllInTheWagons(r)
    local waited = 0
    for k = 1, 2 do waited = waited + unloader(r, k).metrics.beside.waited end
    lu.assertTrue(waited > 100, "waited " .. waited)
    -- (it stands at the silo so long, not somewhere on the way)
    lu.assertTrue(r.trips[1].empty - r.trips[1].silo > 350)
end

function TestSiloByRoad:testSeveralChoppers()
    local r = drive(160, 200, { choppers = 2, unloaders = 5 })
    F.assertAllInTheWagons(r)
    local each = {}
    for _, t in ipairs(r.trips) do each[t.k] = true end
    lu.assertEquals(#each, 5)
end

--- empty ones nobody needs any more: they leave the silo to the next full one and stand where they are in nobody's way
function TestSiloByRoad:testTheyRestWhereTheyAreInNobodysWay()
    local r = drive(160, 200, { choppers = 2, unloaders = 5 })
    local silo, places = marker(r, SILO), {}
    for k = 1, 5 do
        local samples = unloader(r, k).samples
        local e = samples[#samples]
        if e.pipe.job == "road" then
            places[#places + 1] = e
            lu.assertTrue(distance(e, silo) > 15, "it stands at the silo")
        end
        -- nobody ever stands empty on the map's roads (its lanes: flag 2)
        for _, s in ipairs(samples) do
            if s.pipe.job == "road" and s.speed < 0.05 and not s.junction and distance(s, silo) > 5 then
                for _, l in ipairs(r.network) do
                    if l[5] == 2 then
                        local dx, dz = l[3] - l[1], l[4] - l[2]
                        local u = math.max(0, math.min(1, ((s.x - l[1]) * dx + (s.z - l[2]) * dz) / math.max(1e-9, dx * dx + dz * dz)))
                        lu.assertTrue(distance(s, { x = l[1] + dx * u, z = l[2] + dz * u }) > 3, string.format("%s at t=%.0f on the road", k, s.t))
                    end
                end
            end
        end
    end
    lu.assertTrue(#places >= 2, #places .. " of them stand empty in the end")
    for i = 1, #places do for j = i + 1, #places do lu.assertTrue(distance(places[i], places[j]) > 15) end end
end

--- on the road the network's right of way holds: the road goes before the track from the field
function TestSiloByRoad:testTheRoadGoesFirst()
    local g = Lab.network(NETWORK)
    local others = {}
    -- (along the road past the gate, one behind the other, for as long as the first trip takes)
    local nodes = AD.findRoute(g, AD.markerByName(g, "Mehrzweck").id, AD.markerByName(g, "Sell-Everything").id).nodes
    local road = {}
    for i, id in ipairs(nodes) do
        local n = g.byId[id]
        if math.abs(n.z + 1263) < 1 and n.x < 1390 and n.x > 1080 then road[#road + 1] = i end
    end
    for i = 1, 6 do
        local at = road[1 + (i - 1) * math.floor((#road - 1) / 5)]
        others[i] = { name = "T" .. i, vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", speed = 5,
                      route = { from = nodes[at], prev = nodes[at - 1] }, tour = { "Sell-Everything" }, startDelay = 285, dwell = 5 }
    end
    local r = drive(120, 130, { others = others, maxTime = 470 })
    for _, f in ipairs(r.failures) do lu.assertNil(f:find("touched"), f) end
    for _, b in ipairs(r.metrics.breaches) do
        lu.assertFalse(b.vehicle:match("^[AB]$") ~= nil or b.ahead ~= nil and b.ahead:match("^[AB]$") ~= nil,
                string.format("%s at t=%.0f: gap %.1f m < %.1f m to %s", b.vehicle, b.t, b.gap, b.required, tostring(b.ahead)))
    end
    local waited, passed
    for _, j in ipairs(named(r, "A").junctions or {}) do
        if j.waitFrom and j.stopZ < r.field.gate.z + 45 then waited = j end
    end
    lu.assertNotNil(waited, "A waits before the road")
    lu.assertTrue(#waited.waitedFor > 0)
    for _, id in ipairs(waited.waitedFor) do passed = passed or r.vehicles[id].name:match("^T") end
    lu.assertNotNil(passed)
    -- it waits on the track, clear of the road and out of the gate
    lu.assertTrue(waited.stopZ > r.field.gate.z + 20)
    lu.assertTrue(r.trips[1] and r.trips[1].silo ~= nil, "it got there")
end

--- what takes long is done a little each frame by road too (steps of Lua's machine, as in tests/test_no_stutter.lua)
function TestSiloByRoad:testNoLongFrame()
    -- (the order of a turn of two crews takes up to 1.03 million of them on the second field, with a yard too)
    local EVERY, MOST = 500, 5.5 * 200000
    for class, run in pairs({ [RowTeam] = function() return drive(90, 130, { place = FURTHER_OFF }) end,
                              [Crews] = function() return drive(120, 200, { choppers = 2, unloaders = 4 }) end }) do
        local update, steps, most, at, over, time = class.update, 0, 0, 0, 0, 0
        function class:update(fills, dt)
            steps, time = 0, time + dt
            debug.sethook(function() steps = steps + EVERY end, "", EVERY)
            local a, b = update(self, fills, dt)
            debug.sethook()
            if steps > most then most, at = steps, time end
            if steps > MOST then over = over + 1 end
            return a, b
        end
        jit.off()
        jit.flush()
        local ok, r = pcall(run)
        jit.on()
        debug.sethook()
        class.update = update
        if not ok then error(r, 0) end
        F.assertAllInTheWagons(r)
        lu.assertEquals(over, 0, string.format("%d steps at %.0f s", most, at))
    end
end

---------------------------------------------------------------------------------------------------------------------
-- team.Trips on its own

local FIELD = { pattern = "spiral", across = 120, length = 130, width = 7.5, headland = 22.5, strip = 4 }

local function tripsFor(n)
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local g = Lab.network(NETWORK)
    local q = assert(Trips.connect(g, FIELD, besideTheRoad(FIELD, BY_THE_SILO, 45), AD.markerByName(g, SILO).id, rig))
    local makeRigs = {}
    for k = 1, n do makeRigs[k] = function(p) return Vehicles.rig(p, { tractor = "fendt1050", trailer = "cargos750" }) end end
    local pool = RowTeam.newPool(makeRigs, {})
    local traffic = Traffic.new()
    traffic:setNetwork(q.g, AD.junctionAreas(q.g, { mode = "area" }))
    traffic:add(rig, Driver.new(rig, Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 10 } } } })))
    local trips = Trips.new(pool, q, { areas = traffic.network.areas,
                                       prepare = function(_, sec, nodes, tick) return traffic:prepareRoad(1, sec, nodes, tick) end })
    local frames, most = 0, 0
    while #pool.thinking.jobs > 0 do
        pool.thinking:run(1 / 60)
        frames, most = frames + 1, math.max(most, pool.thinking.spent)
    end
    lu.assertNil(trips.why)
    return trips, rig, frames, most
end

TestTrips = {}

function TestTrips:testTheWaysAreWorkedOutALittleEachFrame()
    local trips, _, frames, most = tripsFor(2)
    lu.assertTrue(frames > 5, "in " .. frames .. " frames")
    lu.assertTrue(most < 2 * 12000 / 60, most .. " units in one")
    -- (once for two alike)
    lu.assertTrue(trips.ways[1] == trips.ways[2])
end

function TestTrips:testPlacesToRestOffTheRoad()
    local trips, rig = tripsFor(1)
    local back = trips.ways[1].back
    lu.assertTrue(#back.rests >= 2)
    local long = rig.tractorFront + rig.hitchOffset + rig.trailerSpec.pivot + rig.trailerRear
    for i, at in ipairs(back.rests) do
        lu.assertTrue(back.course.length - at > long + 5 and at > long + 5)
        if i > 1 then lu.assertTrue(back.rests[i - 1] - at > long + 5) end
        for n, s in ipairs(back.routeS) do
            if s > at - long and s < at + rig.tractorFront + 20 then
                lu.assertTrue(trips.g.byId[back.nodes[n]].flags < 2, "on a road")
                lu.assertNil(trips.areas.byNode[back.nodes[n]], "in a junction")
            end
        end
    end
end

--- the parts of a way put together are the way, its route too
function TestTrips:testThePartsAreTheWholeWay()
    local back = tripsFor(1).ways[1].back
    lu.assertEquals(#back.parts, #back.rests + 1)
    local length, nodes = 0, {}
    for i, part in ipairs(back.parts) do
        lu.assertAlmostEquals(part.from, length, 1e-6)
        local first = part.section.points[1]
        if i > 1 then
            local before = back.parts[i - 1].section.points
            lu.assertTrue(distance(first, before[#before]) < 1e-9)
        end
        for n, id in ipairs(part.nodes) do
            if nodes[#nodes] ~= id then nodes[#nodes + 1] = id end
            lu.assertTrue(part.routeS[n] > -30 and part.routeS[n] < part.section.course.length + 1)
        end
        length = length + part.section.course.length
    end
    lu.assertAlmostEquals(length, back.course.length, 1e-6)
    lu.assertEquals(nodes, back.nodes)
end

function TestTrips:testASiloNobodyGetsTo()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local g = Lab.network(NETWORK)
    local q, why = Trips.connect(g, FIELD, besideTheRoad(FIELD, BY_THE_SILO, 45), AD.markerByName(g, "Straw").id, rig)
    lu.assertNil(q)
    lu.assertStrContains(why, "silo")
end
