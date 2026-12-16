--[[
Many vehicles on the user's real AutoDrive network (lesson 4: "learning to drive"; the user, 2026-12-10: "you must
be able to manoeuvre 50 vehicles on such a course at once").

Fixture: tests/data/savegame3_ad.xml, a snapshot (2026-12-10) of the user's savegame3 network (Flat_Acres_4X_map,
9907 nodes, 40 markers). The user edits the live file while playing; the snapshot keeps the ids stable.

  - routes as AutoDrive weighs them, but fast (A*), and the turn rule at the start too (where it came from);
  - a route as a course a rig can drive: reverse connections driven backwards, corners too sharp for the vehicle
    rounded to the radius it can drive (cutting the corner, as far as needed and no more);
  - tours: on arrival it waits a moment and drives on to its next marker (traffic.Fleet), the routes planned in
    time slices so no frame takes long;
  - the scenario's properties: everyone arrives, no deadlock, rule A, no touching, the mod's time per frame.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")

local SNAPSHOT = LAB .. "/tests/data/savegame3_ad.xml"

local snapshot
local function real()
    snapshot = snapshot or AD.load(SNAPSHOT)
    return snapshot
end

local function marker(g, name)
    return assert(AD.markerByName(g, name), "no marker " .. name).id
end

---------------------------------------------------------------------------------------------------------------------
-- routes

TestRealRoutes = {}

--- the same route cost as AutoDrive's own search (ADNetwork.route), for marker pairs all over the map
function TestRealRoutes:testTheFastSearchFindsRoutesAsCheapAsAutoDrivesOwn()
    local g = real()
    local names = { "Feld13", "Mehrzweck", "Silage", "Feld12", "GeräteLaden", "Feld 25", "Feld9-real", "Feld 22",
                    "OpenSilo", "Sell-Everything", "Fiel16", "Feld 24", "14-innen", "Feld 6" }
    for _, a in ipairs(names) do
        for _, b in ipairs(names) do
            if a ~= b then
                local slow = AD.route(g, marker(g, a), marker(g, b))
                local fast = AD.findRoute(g, marker(g, a), marker(g, b))
                lu.assertNotNil(slow, a .. " -> " .. b)
                lu.assertNotNil(fast, a .. " -> " .. b .. ": the fast search found none")
                lu.assertAlmostEquals(fast.cost, slow.cost, 1e-6, a .. " -> " .. b)
                lu.assertEquals(fast.nodes[1], marker(g, a))
                lu.assertEquals(fast.nodes[#fast.nodes], marker(g, b))
            end
        end
    end
end

--- no route where AutoDrive has none (Feld 1: no way in)
function TestRealRoutes:testNoRouteWhereAutoDriveHasNone()
    local g = real()
    lu.assertNil(AD.findRoute(g, marker(g, "Feld13"), marker(g, "Feld 1")))
end

--- coming from prev, the start obeys AutoDrive's turn rule (no 180 degree turn on the spot): every turn of the route
--- is at most 80 degrees, the first one too, unless onto or off a reverse connection
function TestRealRoutes:testTheTurnRuleHoldsAtTheStartWhenItIsKnownWhereItCameFrom()
    local g = real()
    local arrive = AD.findRoute(g, marker(g, "Feld13"), marker(g, "Mehrzweck"))
    local prev = arrive.nodes[#arrive.nodes - 1]
    local leave = AD.findRoute(g, marker(g, "Mehrzweck"), marker(g, "Feld13"), { prev = prev })
    lu.assertNotNil(leave)
    local ids = { prev }
    for _, id in ipairs(leave.nodes) do ids[#ids + 1] = id end
    for i = 2, #ids - 1 do
        local p, n, o = g.byId[ids[i - 1]], g.byId[ids[i]], g.byId[ids[i + 1]]
        local ax, az, bx, bz = n.x - p.x, n.z - p.z, o.x - n.x, o.z - n.z
        local turn = math.deg(math.acos(math.max(-1, math.min(1, (ax * bx + az * bz)
                / math.sqrt((ax * ax + az * az) * (bx * bx + bz * bz))))))
        local rev = AD.edgeKind(g, ids[i - 1], ids[i]) == "reverse" or AD.edgeKind(g, ids[i], ids[i + 1]) == "reverse"
        lu.assertTrue(turn <= 80 + 1e-6 or rev, string.format("%.0f deg at %d", turn, ids[i]))
    end
end

--- the search in time slices: a job that expands at most n states per call gives the same route as one call
function TestRealRoutes:testTheSearchCanRunInTimeSlices()
    local g = real()
    local whole = AD.findRoute(g, marker(g, "Feld9-real"), marker(g, "Feld 25"))
    local job = AD.routeJob(g, marker(g, "Feld9-real"), marker(g, "Feld 25"))
    local calls = 0
    while not job:run(500) do calls = calls + 1 end
    lu.assertTrue(calls >= 2, "several slices")
    lu.assertAlmostEquals(job.result.cost, whole.cost, 1e-9)
    lu.assertEquals(job.result.nodes, whole.nodes)
end

--- across the map (up to 4 km, the pairs the benchmark times: tests/bench_real_network.lua) the fast search finds
--- AutoDrive's route, as cheap, the same way twice (the turn tables cached once per node change nothing)
function TestRealRoutes:testTheFastSearchFindsTheRoutesAcrossTheMap()
    local g = real()
    local pairs_ = { { "Feld9-real", "Feld 25" }, { "Feld 20", "Silo3" }, { "Feld 22", "Feld 7" },
                     { "GeräteLaden", "Geräte" }, { "14-innen", "Feld8" } }
    for _, p in ipairs(pairs_) do
        local a, b = marker(g, p[1]), marker(g, p[2])
        local first = AD.findRoute(g, a, b)
        local again = AD.findRoute(g, a, b)
        local slow = AD.route(g, a, b)
        lu.assertNotNil(first, p[1] .. " -> " .. p[2])
        lu.assertAlmostEquals(first.cost, slow.cost, 1e-6, p[1] .. " -> " .. p[2])
        lu.assertEquals(again.nodes, first.nodes)
    end
end

---------------------------------------------------------------------------------------------------------------------
-- a route as a course the vehicle can drive (drive.RouteCourse)

local ADBuild = require("network.ADBuild")
local Vehicles = require("sim.Vehicles")
local Driver = require("drive.Driver")
local Course = require("drive.Course")
local RouteCourse = require("drive.RouteCourse")

TestRouteCourse = {}

local RIGS = { { "fendt1050", "cargos750" }, { "fendt1050", "cargos760" }, { "fendt930", "cargos750" },
               { "axion960", "cargos760" } }

local function rig(tractor, trailer, pose)
    return Vehicles.rig(pose or { x = 0, z = 0, yaw = 0 }, { tractor = tractor, trailer = trailer })
end

--- a road from the west going east (nodes every 2 m), then a 90 degree corner of radius r (left: towards -z, the
--- north), then on: -> graph, the route's node ids, the corner's middle node
local function corner(r, left)
    local g = ADBuild.graph()
    local a = g.add(-40, 0)
    local pts = ADBuild.line(-40, 0, 0, 0, 2)
    local sgn = left and -1 or 1
    -- the arc round (0, sgn r): from angle -sgn 90 deg to 0 (atan2 in (x, z) as ADBuild.arc: x = cx + r cos)
    ADBuild.arc(0, sgn * r, r, -sgn * math.pi / 2, 0, 1, pts)
    ADBuild.line(r, sgn * r, r, sgn * (r + 40), 2, pts)
    g.chain(a, pts)
    local plain = g.plain()
    local ids = {}
    for i, n in ipairs(plain.nodes) do ids[i] = n.id end
    local mid
    for _, n in ipairs(plain.nodes) do
        local d = math.abs(math.sqrt(n.x ^ 2 + (n.z - sgn * r) ^ 2) - r)
        if d < 0.01 and n.x > 0 and math.abs(n.z) > 0.01 and (mid == nil or math.abs(n.x - math.abs(n.z - sgn * r)) <
                math.abs(mid.x - math.abs(mid.z - sgn * r))) then mid = n end
    end
    return plain, ids, mid
end

local function maxCurvature(sections)
    local k = 0
    for _, sec in ipairs(Course.new(sections).sections) do
        for _, p in ipairs(sec.points) do k = math.max(k, math.abs(p.curvature)) end
    end
    return k
end

--- the radius each vehicle needs: no tighter than it can steer (and 1 m), a rig's trailer in a steady turn no more
--- than its joint's limit less 8 degrees
function TestRouteCourse:testTheRadiusEachVehicleNeeds()
    for _, t in ipairs(RIGS) do
        local v = rig(t[1], t[2])
        local R = RouteCourse.minRadius(v)
        lu.assertTrue(R >= v.minTurningRadius + 1 - 1e-9, t[1] .. ": " .. R)
        local art = Driver.steadyArticulation(1 / R, v.drawbarLength, v.hitchOffset)
        lu.assertTrue(art <= v.maxArticulation - math.rad(8) + 1e-6, string.format("%s %s: R %.1f m, %.1f deg",
                t[1], t[2], R, math.deg(art)))
        lu.assertTrue(art >= v.maxArticulation - math.rad(8) - math.rad(0.5) or R == v.minTurningRadius + 1,
                "no larger than needed")
    end
    local ch = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    lu.assertAlmostEquals(RouteCourse.minRadius(ch), ch.minTurningRadius + 1, 1e-9)
end

--- a gentle curve stays as AutoDrive has it
function TestRouteCourse:testAGentleRouteStaysAsItIs()
    local g, ids = corner(30)
    local c = RouteCourse.build(g, ids, { minRadius = 11 })
    lu.assertEquals(#c.sections, 1)
    lu.assertFalse(c.sections[1].reverse)
    lu.assertEquals(#c.cuts, 0)
    lu.assertTrue(c.maxCut < 0.05, "max cut " .. c.maxCut)
    local pts = c.sections[1].points
    lu.assertAlmostEquals(pts[1].x, -40, 1e-9)
    lu.assertAlmostEquals(pts[#pts].z, 70, 1e-9)
end

--- a corner of 4 m radius: rounded to the vehicle's radius, cutting the corner, the cut reported with its node
function TestRouteCourse:testASharpCornerIsRoundedToTheRadiusTheVehicleNeeds()
    for _, left in ipairs({ false, true }) do
        local g, ids, mid = corner(4, left)
        local c = RouteCourse.build(g, ids, { minRadius = 11 })
        lu.assertEquals(#c.sections, 1)
        lu.assertTrue(maxCurvature(c.sections) <= 1 / 11 * 1.08, "radius " .. 1 / maxCurvature(c.sections))
        lu.assertEquals(#c.cuts, 1)
        local cut = c.cuts[1]
        -- an arc of 11 m instead of 4 m: (11 - 4) (sqrt 2 - 1) = 2.9 m at the corner's middle
        lu.assertTrue(cut.cut > 2.5 and cut.cut < 3.5, "cut " .. cut.cut)
        lu.assertTrue(cut.drivable)
        lu.assertTrue(math.abs(cut.x - mid.x) < 3 and math.abs(cut.z - mid.z) < 3, "at the corner")
        lu.assertNotNil(cut.node)
        -- the ends stay where they are
        local pts = c.sections[1].points
        lu.assertAlmostEquals(pts[1].x, -40, 1e-9)
        lu.assertAlmostEquals(pts[#pts].x, 4, 1e-9)
    end
end

--- a corner it cannot round within maxCut: as far as it may, reported as not drivable
function TestRouteCourse:testACornerTooSharpToRoundWithinTheCutIsReported()
    local g, ids = corner(4)
    local c = RouteCourse.build(g, ids, { minRadius = 30, maxCut = 2 })
    lu.assertEquals(#c.cuts, 1)
    lu.assertFalse(c.cuts[1].drivable)
    lu.assertTrue(c.cuts[1].cut <= 2 + 1e-6)
    lu.assertTrue(c.cuts[1].radius < 30)
end

--- inside a junction area it cuts less (the right of way there is worked out on AutoDrive's lines): maxCutAt; a
--- corner it cannot round to its radius there is still one it can steer (steerRadius: its own turning radius)
function TestRouteCourse:testInAJunctionItCutsLess()
    local g, ids = corner(4)
    local c = RouteCourse.build(g, ids, { minRadius = 11, steerRadius = 7,
                                          maxCutAt = function(x, z) return 2.5 end })
    lu.assertEquals(#c.cuts, 1)
    lu.assertTrue(c.cuts[1].cut <= 2.5 + 1e-6, "cut " .. c.cuts[1].cut)
    lu.assertFalse(c.cuts[1].drivable)
    lu.assertTrue(c.cuts[1].steerable, "radius " .. c.cuts[1].radius)
    lu.assertTrue(maxCurvature(c.sections) <= 1 / 7 * 1.08, "smooth: radius " .. 1 / maxCurvature(c.sections))
    local tight = RouteCourse.build(g, ids, { minRadius = 11, steerRadius = 7,
                                              maxCutAt = function(x, z) return 1 end })
    lu.assertTrue(tight.cuts[1].cut <= 1 + 1e-6)
    lu.assertFalse(tight.cuts[1].steerable)
end

--- each rig drives the rounded 4 m corner without jackknifing, close to its course
function TestRouteCourse:testEveryRigDrivesTheRoundedCorner()
    local g, ids = corner(4, true)
    for _, t in ipairs(RIGS) do
        local v = rig(t[1], t[2], { x = -40, z = 0, yaw = math.pi / 2 })
        local c = RouteCourse.build(g, ids, { minRadius = RouteCourse.minRadius(v) })
        local course = Course.new(c.sections)
        local d = Driver.new(v, course, { speed = 5 })
        local worstArt, worstLat = 0, 0
        for _ = 1, 2000 do
            if d:isFinished() then break end
            local cmd = d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() })
            v:step(0.05, cmd)
            lu.assertFalse(v:isJackknifed(), t[1] .. " " .. t[2] .. " jackknifed")
            worstArt = math.max(worstArt, math.abs(v:articulation()))
            local q = Course.project(course.sections[1], v.x, v.z)
            if q.s > 1 and q.s < course.sections[1].length - 1 then worstLat = math.max(worstLat, math.abs(q.lateral)) end
        end
        lu.assertTrue(d:isFinished(), t[1])
        lu.assertTrue(worstArt < v.maxArticulation - math.rad(3), string.format("%s: %.0f deg", t[1], math.deg(worstArt)))
        lu.assertTrue(worstLat < 0.5, string.format("%s: %.2f m off", t[1], worstLat))
    end
end

--- a corner right at the start (where it stands: the marker it arrived at): with the nodes it came along, the corner
--- is rounded there too; the course starts beside the start node (at most maxCut off), in the direction it stands,
--- not with a kink
function TestRouteCourse:testACornerAtTheStartIsRoundedWithTheWayItCameAlong()
    local g, ids = corner(4, true)
    -- it stands in the middle of the corner and came along the straight before it
    local k = 25                                     -- the middle of the arc (ids 22..28; 21 is (0, 0))
    local before, rest = {}, {}
    for i = 1, k - 1 do before[#before + 1] = ids[i] end
    for i = k, #ids do rest[#rest + 1] = ids[i] end
    -- the direction it stands in: along the arc at its middle (45 deg, towards x and -z)
    local s0, s1 = g.byId[before[#before]], g.byId[rest[1]]
    local standYaw = math.atan2(s1.x - s0.x, s1.z - s0.z)
    local function startYaw(c)
        local pts = Course.new(c.sections).sections[1].points
        return math.deg(math.abs(Vehicles.normalise(pts[3].yaw - standYaw)))
    end
    local plain = RouteCourse.build(g, rest, { minRadius = 11 })
    lu.assertTrue(startYaw(plain) > 20, "without: a kink at the start: " .. startYaw(plain))
    local c = RouteCourse.build(g, rest, { minRadius = 11, before = before })
    lu.assertTrue(startYaw(c) < 12, "with: " .. startYaw(c))
    lu.assertTrue(maxCurvature(c.sections) <= 1 / 11 * 1.08, "radius " .. 1 / maxCurvature(c.sections))
    local p1 = c.sections[1].points[1]
    local start = g.byId[rest[1]]
    local off = math.sqrt((p1.x - start.x) ^ 2 + (p1.z - start.z) ^ 2)
    lu.assertTrue(off <= 4 + 1e-6, "starts beside where it stands: " .. off)
    local pts = c.sections[1].points
    lu.assertAlmostEquals(pts[#pts].x, 4, 1e-9)
end

--- reverse connections are driven backwards: a section of their own (the user's OpenSilo: backed in)
function TestRouteCourse:testReverseConnectionsAreDrivenBackwards()
    local g = real()
    local r = AD.findRoute(g, marker(g, "Sell-Everything"), marker(g, "OpenSilo"))
    local c = RouteCourse.build(g, r.nodes, { minRadius = 11 })
    lu.assertTrue(#c.sections >= 2)
    lu.assertFalse(c.sections[1].reverse)
    lu.assertTrue(c.sections[#c.sections].reverse)
    local last = c.sections[#c.sections].points
    local silo = g.byId[marker(g, "OpenSilo")]
    lu.assertAlmostEquals(last[#last].x, silo.x, 1e-6)
    lu.assertAlmostEquals(last[#last].z, silo.z, 1e-6)
    -- the cusp at the node where the reverse connections start (9224 in the snapshot)
    local cusp = c.sections[1].points[#c.sections[1].points]
    lu.assertAlmostEquals(cusp.x, c.sections[2].points[1].x, 1e-9)
end

--- a transition can be forbidden (prev -> node -> next: a corner the vehicle cannot drive): the route goes round it
function TestRealRoutes:testAForbiddenTurnIsAvoided()
    local g = real()
    local from, to = marker(g, "Feld13"), marker(g, "Sell-Everything")
    local r = AD.findRoute(g, from, to)
    -- the turn at the middle node of the route
    local i = math.floor(#r.nodes / 2)
    local p, n, o = r.nodes[i - 1], r.nodes[i], r.nodes[i + 1]
    local forbid = { [p * AD.KEY + n] = { [o] = true } }
    local r2 = AD.findRoute(g, from, to, { forbid = forbid })
    lu.assertNotNil(r2)
    lu.assertTrue(r2.cost > r.cost)
    for k = 2, #r2.nodes - 1 do
        lu.assertFalse(r2.nodes[k - 1] == p and r2.nodes[k] == n and r2.nodes[k + 1] == o, "forbidden turn used")
    end
end

---------------------------------------------------------------------------------------------------------------------
-- tours: on arrival it waits a moment and drives on to its next marker (traffic.Fleet, run by Lab.runMany)

local Lab = require("Lab")
local SNAPSHOT_REL = "tests/data/savegame3_ad.xml"

TestTours = {}

--- where a vehicle stands at marker `at`, having come from marker `from`: { from = at, prev = the node before }
local function startAt(g, at, from)
    local r = AD.findRoute(g, marker(g, from), marker(g, at))
    return { from = at, prev = r.nodes[#r.nodes - 1] }
end

local function tourRig(g, name, at, cameFrom, tour, extra)
    local v = { name = name, vehicle = "rig", tractor = "axion960", trailer = "cargos760", speed = 5,
                route = startAt(g, at, cameFrom), tour = tour }
    for k, val in pairs(extra or {}) do v[k] = val end
    return v
end

--- on arrival it waits (dwell), then plans and drives on to its next marker; the tour starts again at its end
function TestTours:testOnArrivalItWaitsAndDrivesOnToItsNextMarker()
    local g = real()
    local r = Lab.runMany({ network = SNAPSHOT_REL, dwell = 10, maxTime = 330,
                            vehicles = { tourRig(g, "A", "Grain-silo-unload", "Silo-Raps",
                                                 { "Silo-Raps", "Grain-silo-unload" }) } },
                          { sampleEvery = 1 })
    local v = r.vehicles[1]
    lu.assertTrue(#v.arrivals >= 2, "arrivals: " .. #v.arrivals)
    lu.assertEquals(v.arrivals[1].marker, "Silo-Raps")
    lu.assertEquals(v.arrivals[2].marker, "Grain-silo-unload")
    -- it left after dwelling (and planning, a few frames)
    lu.assertTrue(v.arrivals[1].left >= v.arrivals[1].t + 10 - 1e-6, "left after 10 s")
    lu.assertTrue(v.arrivals[1].left <= v.arrivals[1].t + 11, "and not much later")
    lu.assertTrue(v.arrivals[2].t > v.arrivals[1].left)
    lu.assertEquals(#v.legs, #v.arrivals + (v.arrivals[#v.arrivals].left and 1 or 0))
    lu.assertTrue(r.passed, table.concat(r.failures, "; "))
end

--- backed into the OpenSilo along its reverse connections, out again forwards: no jackknife, close to its course
function TestTours:testItBacksIntoTheSiloAndDrivesOutAgain()
    local g = real()
    local r = Lab.runMany({ network = SNAPSHOT_REL, dwell = 5, maxTime = 300,
                            vehicles = { tourRig(g, "A", "Silo-1", "Silage-1", { "OpenSilo", "Silage-1" }) } },
                          { sampleEvery = 1 })
    local v = r.vehicles[1]
    lu.assertTrue(#v.arrivals >= 2, "arrivals: " .. #v.arrivals)
    lu.assertEquals(v.arrivals[1].marker, "OpenSilo")
    lu.assertEquals(v.arrivals[2].marker, "Silage-1")
    lu.assertFalse(v.metrics.jackknifed)
    local leg = v.legs[1]
    lu.assertTrue(leg.reverse, "the leg into the silo has a reverse section")
    lu.assertTrue(r.passed, table.concat(r.failures, "; "))
end

--- the routes are planned in time slices: no frame spends more than the budget on planning
function TestTours:testRoutesArePlannedInTimeSlices()
    local g = real()
    local r = Lab.runMany({ network = SNAPSHOT_REL, dwell = 1, maxTime = 80, planBudget = 300,
                            vehicles = { tourRig(g, "A", "Grain-silo-unload", "Silo-Raps", { "Silo-Raps", "Feld 20" }) } },
                          { sampleEvery = 1 })
    local P = r.metrics.planning
    lu.assertNotNil(P)
    lu.assertTrue(P.plans >= 1)
    lu.assertTrue(P.maxUnitsPerFrame <= 300 + 600, "slices: " .. P.maxUnitsPerFrame)
    lu.assertTrue(P.maxFrames >= 5, "a long route over several frames: " .. P.maxFrames)
end

--- a corner the vehicle cannot drive is never driven: the turn is forbidden and the way planned again; with no
--- other way the marker is skipped (the Axion 960 with a Cargos 760 from Silo-1 to Sell-Everything: only through the
--- turnaround loop at the map's junction, 899 - 905 / 2925, radius about 2 m)
function TestTours:testAnUndrivableCornerIsNeverDriven()
    local g = real()
    local r = Lab.runMany({ network = SNAPSHOT_REL, dwell = 1, maxTime = 150,
                            vehicles = { tourRig(g, "A", "Silo-1", "Silage-1", { "Sell-Everything", "Silage-1" }) } },
                          { sampleEvery = 1 })
    local v = r.vehicles[1]
    lu.assertEquals(v.skipped[1].marker, "Sell-Everything")
    lu.assertStrContains(v.skipped[1].why, "corner too tight")
    lu.assertTrue(#v.legs >= 1)
    for _, leg in ipairs(v.legs) do lu.assertEquals(leg.undrivable, 0, "leg to " .. leg.to) end
    lu.assertFalse(v.metrics.jackknifed)
end

--- a marker it cannot reach (Feld 1: no way in) is skipped and noted
function TestTours:testAMarkerItCannotReachIsSkipped()
    local g = real()
    local r = Lab.runMany({ network = SNAPSHOT_REL, dwell = 1, maxTime = 60,
                            vehicles = { tourRig(g, "A", "Grain-silo-unload", "Silo-Raps", { "Feld 1", "Silo-Raps" }) } },
                          { sampleEvery = 1 })
    local v = r.vehicles[1]
    lu.assertEquals(v.arrivals[1].marker, "Silo-Raps")
    lu.assertTrue(#v.skipped >= 1)
    lu.assertEquals(v.skipped[1].marker, "Feld 1")
end

---------------------------------------------------------------------------------------------------------------------
-- the scenarios (tools/make_real_network.lua writes them; the full runs: `luajit tools/make_real_network.lua run
-- <name>`): their properties, on shorter runs here

local Json = require("Json")

local function scenario(name, maxTime)
    local f = assert(io.open(LAB .. "/challenges/" .. name .. ".json", "rb"))
    local c = Json.decode(f:read("*a"))
    f:close()
    c.network = SNAPSHOT_REL            -- (the same file as networks/savegame3-snapshot.xml)
    if maxTime then c.maxTime = maxTime end
    return c
end

local function touches(r)
    local out = {}
    for _, f in ipairs(r.failures) do if f:find("touched", 1, true) then out[#out + 1] = f end end
    return out
end

TestRealScenarios = {}

--- the files: 50 vehicles (choppers among them, header folded), 10 in the farmyard; on the snapshot; judged here
function TestRealScenarios:testTheScenarioFiles()
    local c = scenario("l4-1-echtes-netz-50")
    lu.assertEquals(#c.vehicles, 50)
    lu.assertEquals(c.maxTime, 1200)
    lu.assertEquals(c.suite, "tests/test_real_network.lua")
    local choppers = 0
    for _, v in ipairs(c.vehicles) do
        lu.assertNotNil(v.tour, v.name)
        lu.assertTrue(#v.tour >= 2, v.name)
        lu.assertNotNil(v.route.from)
        if v.vehicle == "chopper" then
            choppers = choppers + 1
            lu.assertEquals(v.header, "folded")
        end
    end
    lu.assertTrue(choppers >= 3 and choppers <= 10)
    lu.assertEquals(#scenario("l4-2-hof-10").vehicles, 10)
    -- the page's copy of the network is the snapshot
    local function read(p) local f = assert(io.open(LAB .. "/" .. p, "rb")) local s = f:read("*a") f:close() return s end
    lu.assertTrue(read("networks/savegame3-snapshot.xml") == read(SNAPSHOT_REL), "networks/savegame3-snapshot.xml")
end

--- the farmyard, 10 rigs for its 15 minutes: everyone arrives, no deadlock, rule A, no touching (its time per frame:
--- tests/bench_real_network.lua)
function TestRealScenarios:testTheFarmyardTenRigs()
    local r = Lab.runMany(scenario("l4-2-hof-10"))
    for _, v in ipairs(r.vehicles) do
        lu.assertTrue(#v.arrivals >= 1, v.name .. " never arrived")
        lu.assertFalse(v.metrics.jackknifed, v.name .. " jackknifed")
    end
    lu.assertEquals(#r.deadlocks, 0, table.concat(r.failures, "; "))
    lu.assertEquals(#r.metrics.breaches, 0, table.concat(r.failures, "; "))
    lu.assertEquals(#touches(r), 0, table.concat(touches(r), "; "))
    lu.assertTrue(r.passed, table.concat(r.failures, "; "))
end

--- the last sample of v at or before t
local function sampleAt(v, t)
    local best = v.samples[1]
    for _, s in ipairs(v.samples) do
        if s.t <= t + 1e-6 then best = s else break end
    end
    return best
end

--- the marker v drives to at t (its leg then), or nil
local function goalAt(v, t)
    for i = #v.legs, 1, -1 do
        local L = v.legs[i]
        if L.start <= t + 1e-6 then return L.to end
    end
end

--- the marker v stands at (dwelling or planning) at t, or nil
local function atMarker(v, t)
    for i = #v.arrivals, 1, -1 do
        local a = v.arrivals[i]
        if a.t <= t + 1e-6 then
            if a.left == nil or a.left > t then return a.marker end
            return nil
        end
    end
end

--- the lock-ups of a run: every deadlock (Lab.findDeadlocks: a circle of waits lasting deadlockTime s, or standing
--- deadlockTime s until the end), unless at its end the
--- vehicle only queued for its own marker (the ones before it in the queue drive to the same marker, the first of
--- them stands at it: waiting there 10-30 s each is no lock-up) -> a list of lines
local function lockUps(r)
    local out = {}
    for _, st in ipairs(r.deadlocks) do
        local t = st.to
        local goal = goalAt(r.vehicles[st.index], t)
        local k, queue = st.index, false
        for _ = 1, #r.vehicles do
            local s = sampleAt(r.vehicles[k], t)
            if goal == nil or s.yieldTo or s.ahead == nil then break end     -- (waiting at a line: not a queue)
            local o = r.vehicles[s.ahead]
            local at = atMarker(o, t)
            if at then
                queue = at == goal
                break
            end
            if goalAt(o, t) ~= goal then break end
            k = s.ahead
        end
        if not queue then
            out[#out + 1] = string.format("%s stood %.0f s from t=%.0f at (%.0f, %.0f) node %s, waiting for %s (%s)",
                    st.vehicle, st.duration, st.from, st.x, st.z, tostring(st.node), tostring(st.waitsForName),
                    tostring(st.junction))
        end
    end
    return out
end

--- the whole map, 50 vehicles, the scenario's 20 minutes (once, for the tests below; ~1-2 min of wall time)
local fifty
local function fiftyRun()
    fifty = fifty or Lab.runMany(scenario("l4-1-echtes-netz-50"))
    return fifty
end

--- no lock-up: no lasting circle of waits and no one standing on its way until the end, except in the queue at its
--- own marker. Long waits are no fault (the user, 2026-12-12: 50 vehicles to one farm is no realistic load; the waits
--- are information in tests/bench_real_network.lua). Until 2026-12-10 the
--- corridor round the map's crossing at (773..777, -1260) and the road z -1263 (silo area, Feld 6, Sell-Everything)
--- locked up within 1-3 minutes: junction areas there are closer together than a rig and rule A's gap
--- (features/tours.feature: "No one enters a junction without a place to stop beyond it")
function TestRealScenarios:testFiftyVehiclesDoNotLockUp()
    local r = fiftyRun()
    local locks = lockUps(r)
    lu.assertEquals(#locks, 0, #locks .. " lock-ups:\n  " .. table.concat(locks, "\n  "))
end

--- every one of the 50 arrives at a marker of its tour within the 20 minutes (the longest first legs are 5 km)
function TestRealScenarios:testFiftyVehiclesEachArrive()
    local r = fiftyRun()
    local never = {}
    for _, v in ipairs(r.vehicles) do
        if #v.arrivals == 0 then never[#never + 1] = v.name end
    end
    lu.assertEquals(#never, 0, "never arrived: " .. table.concat(never, ", "))
end

--- the 50: rule A, no touching, no jackknife (the mod's time per frame: tests/bench_real_network.lua)
function TestRealScenarios:testFiftyVehiclesOnTheWholeMap()
    local r = fiftyRun()
    for _, v in ipairs(r.vehicles) do lu.assertFalse(v.metrics.jackknifed, v.name .. " jackknifed") end
    lu.assertEquals(#r.metrics.breaches, 0, table.concat(r.failures, "; "))
    lu.assertEquals(#touches(r), 0, table.concat(touches(r), "; "))
end

--- focused: the 13 of the 50 that locked up in the silo corridor (2026-12-10), alone, 400 s. There the junction area
--- round the crossing at (773..777, -1260) and the one north of it (x 773/777, z -1201..-1074) lie so close that
--- between the northern one's exit and the southern one's stop line (x 777, z -1214 .. -1219) not even 6 m are left,
--- and the T at x 824 on the road z -1263 is 37 m on; vehicles come from five approaches. Without a place to stop
--- beyond an area they entered it anyway and stood in it, waiting for the next one: a circle of waits.
function TestRealScenarios:testTheSiloCorridorDoesNotLockUp()
    local c = scenario("l4-1-echtes-netz-50", 400)
    local want = {}
    for _, name in ipairs({ "G 4", "G 6", "G 11", "G 15", "G 17", "G 19", "G 24", "G 28", "H 30", "G 31", "G 33",
                            "G 34", "G 44" }) do
        want[name] = true
    end
    local vs = {}
    for _, v in ipairs(c.vehicles) do
        if want[v.name] then vs[#vs + 1] = v end
    end
    lu.assertEquals(#vs, 13)
    c.vehicles = vs
    local r = Lab.runMany(c)
    local locks = lockUps(r)
    lu.assertEquals(#locks, 0, #locks .. " lock-ups:\n  " .. table.concat(locks, "\n  "))
    lu.assertEquals(#touches(r), 0, table.concat(touches(r), "; "))
end

---------------------------------------------------------------------------------------------------------------------
-- the conflict boxes of the junction areas, worked out faster (the first time one is needed is in a frame)

TestRealConflictBoxes = {}

--- the fast box is the same box (how much faster: tests/bench_real_network.lua)
function TestRealConflictBoxes:testTheFastBoxIsTheSameBox()
    local g = real()
    local areas = AD.junctionAreas(g, { mode = "area" })
    local n = 0
    for ai = 1, #areas, 5 do
        local area = areas[ai]
        local paths = area.paths
        for i = 1, #paths, 3 do
            for j = 1, #paths, 4 do
                local p, q = paths[i], paths[j]
                if p ~= q then
                    for _, D in ipairs({ 4.8, 5.3 }) do
                        local key = p.id * 4096 + q.id
                        area.boxes[key] = nil
                        local fast = AD.conflictBoxFast(area, p, q, D)
                        area.boxes[key] = nil
                        local slow = AD.conflictBox(area, p, q, D)
                        n = n + 1
                        lu.assertEquals(fast, slow, string.format("area %d paths %d %d D %.1f", ai, i, j, D))
                    end
                end
            end
        end
    end
    lu.assertTrue(n > 50, "pairs " .. n)
end

---------------------------------------------------------------------------------------------------------------------
-- forwards a rig never steers tighter than its trailer's joint allows (a course that starts beside it)

TestJointLimit = {}

--- a rig starting 3 m beside its course, facing 30 degrees away from it, its trailer at 10 degrees (a corner cut right where it stood, the
--- user's Feld 6: G 48 jackknifed there): it gets onto it without jackknifing
function TestJointLimit:testARigStartingBesideItsCourseDoesNotJackknife()
    for _, t in ipairs(RIGS) do
        local v = rig(t[1], t[2], { x = 3, z = 0, yaw = math.rad(30), articulation = math.rad(-10) })
        local course = Course.new({ { points = { { x = 0, z = 0 }, { x = 0, z = 60 } } } })
        local d = Driver.new(v, course, { speed = 5 })
        local worst = 0
        for _ = 1, 1000 do
            if d:isFinished() then break end
            local cmd = d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() })
            v:step(0.05, cmd)
            worst = math.max(worst, math.abs(v:articulation()))
            lu.assertFalse(v:isJackknifed(), t[1] .. " " .. t[2] .. " jackknifed")
        end
        lu.assertTrue(d:isFinished(), t[1])
        lu.assertTrue(worst <= v.maxArticulation - math.rad(4), string.format("%s %s: %.1f deg", t[1], t[2],
                math.deg(worst)))
    end
end

---------------------------------------------------------------------------------------------------------------------
-- proposed (lesson 4): a vehicle whose course through a junction area is off AutoDrive's line (a corner cut, or
-- tighter than its trailer allows: it swings out) is "wide" there: for it and for the others the whole of both
-- paths through the area conflict, not only where AutoDrive's lines come close

TestWideTurners = {}

function TestWideTurners:testARigOffAutoDrivesLineInAJunctionIsWide()
    local g = real()
    local r = Lab.runMany({ network = SNAPSHOT_REL, dwell = 1, maxTime = 5,
                            vehicles = { tourRig(g, "A", "Silo-1", "Silage-1", { "Silo3" },
                                                 { tractor = "fendt1050", trailer = "cargos760" }) } },
                          { sampleEvery = 1 })
    local wide, narrow = 0, 0
    for _, J in ipairs(r.vehicles[1].junctions) do
        if J.wide then wide = wide + 1 else narrow = narrow + 1 end
    end
    lu.assertTrue(wide >= 1, "wide passages: " .. wide)
    lu.assertTrue(narrow >= 1, "and passages on AutoDrive's line: " .. narrow)
end

---------------------------------------------------------------------------------------------------------------------
-- the junction areas of the whole map, worked out faster: the same areas, stop lines and paths

TestRealJunctionAreas = {}

--- what junctionAreas finds on the whole map, written down as the reference has it
local function written(areas)
    local out = {}
    for _, a in ipairs(areas) do
        out[#out + 1] = string.format("area %d %s nodes %s", a.id, a.kind, table.concat(a.nodes, ","))
        for i, ap in ipairs(a.approaches) do
            local s = ap.stop
            out[#out + 1] = string.format("  ap %d %d-%d prio %s stop %s", i, ap.edge[1], ap.edge[2], tostring(ap.priority),
                s and string.format("%.17g %.17g %.17g %s", s.dist, s.x, s.z, tostring(s.clear)) or "-")
        end
        for i, p in ipairs(a.paths) do out[#out + 1] = string.format("  path %d %d %s %.17g", i, p.approach, p.turn, p.length) end
    end
    return out
end

--- the stop lines of the approaches look only at the other paths near them (a grid): to the last digit what looking at all
--- of them found. The reference (tests/data/savegame3_junction_areas.txt) was written before, by looking at all
function TestRealJunctionAreas:testTheSameAsLookingAtAllPaths()
    local f = assert(io.open(LAB .. "/tests/data/savegame3_junction_areas.txt", "rb"))
    local want = {}
    for line in f:read("*a"):gmatch("([^\n]*)\n") do want[#want + 1] = (line:gsub("\r$", "")) end
    f:close()
    local g = AD.load(SNAPSHOT)
    local got = written(AD.junctionAreas(g, { mode = "area" }))
    lu.assertEquals(#got, #want)
    for i = 1, #want do lu.assertEquals(got[i], want[i], "line " .. i) end
end
