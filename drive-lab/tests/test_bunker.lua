--[[
The bunker silo (features/bunker_silo.feature): team.Bunker on its own. The silo as the game has it, the lanes and places
to tip, the speed, the ways in and through (driven by the lab with the silo's walls as obstacles), who may go in.
Only silos open at both ends are used (the user, 2026-12-15): team.SiloEnds, tests/test_silo_ends.lua.
The game's silos (drive-lab/notes/bunker-silo.md): medium 7.5 m wide inside and 39 m long, large 11.5 m by 58 m, small
5.5 m by 31 m. The rig: a Fendt 1050 with a Cargos 750 (44,500 l, 3178 l/s while tipping).
]]
local lu = require("luaunit")
local Bunker = require("team.Bunker")
local Trips = require("team.Trips")
local Thinking = require("team.Thinking")
local Vehicles = require("sim.Vehicles")
local Lab = require("Lab")

local function rig() return Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }) end
local function backOf(r) return r.hitchOffset + r.trailerSpec.pivot + r.trailerRear end
local function rigWidth(r) return math.max(r.tractorWidth, r.trailerSpec.width) end

--- a silo of the game's kind whose front (its start corner's end) lies across z = 0, inside it +z: the game's three corners
local function area(width, length)
    return { sx = width / 2, sz = 0, wx = -width / 2, wz = 0, hx = width / 2, hz = length }
end

--- the course driven by the lab, with the silo's walls (and more) as obstacles
local function drive(r, course, start, more)
    local obstacles = {}
    for _, p in ipairs(more or {}) do obstacles[#obstacles + 1] = p end
    return Lab.run({ vehicle = "rig", tractor = r.tractor, trailer = r.trailer, sections = course.sections, obstacles = obstacles,
                     start = start, maxTime = 600 })
end

local function failures(run) return table.concat(run.failures, "; ") end

TestBunker = {}

-- Scenario: The silo as the game has it
function TestBunker:testTheSiloFromTheGamesArea()
    -- the game's large silo, turned on the map and seen from a field's frame
    local a, yaw = { sx = 106.5, sz = 229, wx = 93.5, wz = 229, hx = 106.5, hz = 171 }, 0
    local silo = Bunker.fromArea(a)
    lu.assertAlmostEquals(silo.length, 58, 1e-9)
    lu.assertAlmostEquals(silo.width, 13, 1e-9)
    -- the front: the middle of the start corner's edge, into the silo along "height" (here -z)
    lu.assertAlmostEquals(silo.ends.front.x, 100, 1e-9)
    lu.assertAlmostEquals(silo.ends.front.z, 229, 1e-9)
    lu.assertAlmostEquals(math.cos(silo.ends.front.yaw), -1, 1e-9)
    lu.assertAlmostEquals(silo.ends.back.z, 171, 1e-9)
    lu.assertAlmostEquals(math.cos(silo.ends.back.yaw), 1, 1e-9)
    -- seen from a field that lies at (100, 200) on the map, turned by 30 degrees (network.FieldAccess.inFrame)
    yaw = math.rad(30)
    local at = { x = 100, z = 200, yaw = yaw }
    local seen = Bunker.fromArea(a, at)
    local dx, dz = 0, 29
    lu.assertAlmostEquals(seen.ends.front.x, dx * math.cos(yaw) - dz * math.sin(yaw), 1e-9)
    lu.assertAlmostEquals(seen.ends.front.z, dx * math.sin(yaw) + dz * math.cos(yaw), 1e-9)
    lu.assertAlmostEquals(seen.length, 58, 1e-9)
    local along, across = Bunker.place(seen, seen.ends.front.x, seen.ends.front.z)
    lu.assertAlmostEquals(along, 0, 1e-9)
    lu.assertAlmostEquals(across, 0, 1e-9)
end

-- Scenario: The silo as the game has it
function TestBunker:testTheMarkerLiesBeforeAnEnd()
    local silo = Bunker.fromArea(area(11.5, 58))
    lu.assertEquals((Bunker.entry(silo, 0, -20)), "front")
    lu.assertEquals((Bunker.entry(silo, 12, -30)), "front", "before it, a little aside")
    lu.assertEquals((Bunker.entry(silo, 0, 80)), "back")
    local no, why = Bunker.entry(silo, 0, 20)
    lu.assertNil(no)
    lu.assertStrContains(why, "inside")
    no, why = Bunker.entry(silo, 0, -200)
    lu.assertNil(no, "far off")
    lu.assertStrContains(why, "before no end")
end

-- Scenario: A silo closed at one end is not used
function TestBunker:testASiloClosedAtOneEndIsRefused()
    -- the game's ray from its front along its middle hits the silo itself: a back wall (team.SiloEnds)
    local backWall = function(ray) return ray.closes == "back" end
    local q, why = Trips.connect(nil, nil, { x = 0, z = 0, yaw = 0 }, 7, rig(), { area = area(11.5, 58), hitsItself = backWall })
    lu.assertNil(q)
    lu.assertStrContains(why, "closed at one end")
    -- (nothing of the one-ended silo is left in team.Bunker: no back wall, no way backwards out of it)
    lu.assertNil(Bunker.reach)
    lu.assertNil(Bunker.DEFAULTS.backGap)
end

-- Scenario: Lanes across the width
function TestBunker:testLanesAcrossTheWidth()
    local r = rig()
    lu.assertEquals(Bunker.lanes(Bunker.fromArea(area(3.9, 31)), r), { 0 }, "room for one only")
    for _, case in ipairs({ { 5.5, 2 }, { 7.5, 3 }, { 11.5, 5 } }) do
        local silo = Bunker.fromArea(area(case[1], 39))
        local lanes = Bunker.lanes(silo, r)
        lu.assertEquals(#lanes, case[2], case[1] .. " m")
        for i, off in ipairs(lanes) do
            lu.assertTrue(math.abs(off) + rigWidth(r) / 2 <= case[1] / 2 - 0.5 + 1e-9, "0.5 m to the wall")
            if i > 1 then
                lu.assertTrue(off > lanes[i - 1], "from one side to the other")
                lu.assertTrue(off - lanes[i - 1] <= 2.5 + 1e-9, "the discharge (2.5 m) covers what lies between")
            end
        end
        lu.assertAlmostEquals(lanes[#lanes], case[1] / 2 - 0.5 - rigWidth(r) / 2, 1e-9, "the outer ones at the walls")
    end
end

-- Scenario: The heap grows evenly
function TestBunker:testEveryPlaceOnceARound()
    local silo = Bunker.fromArea(area(11.5, 58))
    local b = Bunker.new(silo, rig(), "front")
    local n = #b.places
    lu.assertEquals(n, 5 * 2, "five lanes, two pieces")
    for load = 1, 3 * n do
        local p = b:next(function() return true end)
        lu.assertNotNil(p)
        b:tipped(p)
        local lo, hi = math.huge, 0
        for _, c in ipairs(b.count) do lo, hi = math.min(lo, c), math.max(hi, c) end
        lu.assertTrue(hi - lo <= 1, "load " .. load)
        if load % n == 0 then lu.assertEquals(lo, hi, "a whole round") end
    end
end

-- Scenario: The heap grows evenly
function TestBunker:testTheFarthestInFirst()
    local silo = Bunker.fromArea(area(11.5, 58))
    local places = Bunker.new(silo, rig(), "front").places
    local lanes = #Bunker.lanes(silo, rig())
    for i, p in ipairs(places) do
        if i > 1 then
            local before = places[i - 1]
            if i % lanes == 1 then
                lu.assertTrue(p.to <= before.from + 1e-9, "the next piece is nearer the end it comes in at")
            else
                lu.assertAlmostEquals(p.to, before.to, 1e-9)
                lu.assertTrue(p.offset > before.offset, "the lanes in turn, from one side to the other")
            end
        end
    end
    -- entered from the back, the far end is the front
    local first = Bunker.new(Bunker.fromArea(area(7.5, 39)), rig(), "back").places[1]
    lu.assertAlmostEquals(first.to, 39, 1e-9, "along from the end it comes in at")
end

-- Scenario: The heap grows evenly
function TestBunker:testThePiecesCoverTheWholeLength()
    local r = rig()
    local most = Bunker.DEFAULTS.tipSpeed * r.trailerSpec.load.capacity / r.trailerSpec.drop.rate
    lu.assertAlmostEquals(most, 8 / 3.6 * 44500 / 3178, 1e-9)
    for _, length in ipairs({ 31, 39, 58 }) do
        local places = Bunker.new(Bunker.fromArea(area(11.5, length)), r, "front").places
        local from, to, piece = math.huge, 0, nil
        for _, p in ipairs(places) do
            from, to = math.min(from, p.from), math.max(to, p.to)
            lu.assertTrue(p.to - p.from <= most + 1e-9, "a load covers it")
            piece = piece or p.to - p.from
            lu.assertAlmostEquals(p.to - p.from, piece, 1e-9, "equal pieces")
        end
        lu.assertAlmostEquals(from, 0, 1e-9, length .. " m: from the end it comes in at")
        lu.assertAlmostEquals(to, length, 1e-9, length .. " m: to the far end")
    end
end

-- Scenario: As fast as spreads the load
function TestBunker:testTheSpeedSpreadsTheLoad()
    local place, rate = { from = 0, to = 19.5 }, 3178
    lu.assertAlmostEquals(Bunker.speed(place, 44500, rate), 19.5 * rate / 44500, 1e-9)
    lu.assertAlmostEquals(Bunker.speed({ from = 0, to = 40 }, 44500, rate), 8 / 3.6, 1e-9, "at most 8 km/h")
    lu.assertAlmostEquals(Bunker.speed(place, 0, rate), 8 / 3.6, 1e-9)
    local v = Bunker.speed(place, 44500, rate)
    -- it tips over its piece while it drives at least half that speed; what is left it tips on further along
    lu.assertTrue(Bunker.tips(place, 5, v, v, 1))
    lu.assertTrue(Bunker.tips(place, 5, v / 2, v, 1))
    lu.assertFalse(Bunker.tips(place, 5, v / 3, v, 1), "standing it would pile up")
    lu.assertFalse(Bunker.tips(place, -1, v, v, 1), "before its piece")
    lu.assertTrue(Bunker.tips(place, 25, 0, v, 0.1), "the rest at the end of the lane")
    lu.assertFalse(Bunker.tips(place, 25, v, v, 0), "empty")
end

--- a medium silo; the marker on the network's lane 30 m before it, the road going on straight through it
local function throughTheSilo()
    return Bunker.fromArea(area(7.5, 39)), { x = 0, z = -30, yaw = 0 }, { x = 0, z = 39 + 45, yaw = 0 }
end

-- Scenario: Drive through
function TestBunker:testItDrivesThrough()
    local r = rig()
    local silo, from, to = throughTheSilo()
    for _, offset in ipairs(Bunker.lanes(silo, r)) do
        local course, why = Bunker.course(silo, r, "front", offset, from, to)
        lu.assertNotNil(course, why)
        lu.assertNil(course.back, "it does not back out")
        for _, sec in ipairs(course.sections) do lu.assertFalse(sec.reverse) end
        local lane = course.sections[course.lane]
        -- in straight along its lane, from before the silo until all of it is out of the far end
        for _, p in ipairs(lane.points) do lu.assertAlmostEquals(p.x, -offset, 1e-6) end
        lu.assertAlmostEquals(lane.points[1].z, -(r.tractorFront + Bunker.DEFAULTS.clear), 1e-6, "it comes onto its lane before the silo")
        lu.assertTrue(lane.points[#lane.points].z - backOf(r) >= 39 + Bunker.DEFAULTS.clear - 1e-6, "all of it out of the far end")
        local walls = Bunker.walls(silo)
        lu.assertEquals(#walls, 2, "its side walls")
        local run = drive(r, course, from, walls)
        lu.assertTrue(run.passed, failures(run))
    end
end

-- Scenario: It waits outside while its lane is taken
function TestBunker:testItWaitsOutsideWhileTheLaneIsTaken()
    local r = rig()
    local silo = Bunker.fromArea(area(11.5, 58))
    local b = Bunker.new(silo, r, "front")
    local lanes = Bunker.lanes(silo, r)
    -- a roller (2.4 m wide, 8 m long) in the middle lane, 30 m in
    local compactor = { { x = -1.2, z = 26 }, { x = 1.2, z = 26 }, { x = 1.2, z = 34 }, { x = -1.2, z = 34 } }
    lu.assertFalse(b:laneFree(lanes[3], { compactor }))
    lu.assertFalse(b:laneFree(lanes[2], { compactor }), "its body reaches into the next lane too")
    lu.assertTrue(b:laneFree(lanes[1], { compactor }))
    lu.assertTrue(b:laneFree(lanes[5], { compactor }))
    -- before the silo, on its approach
    local before = { { x = -1.2, z = -8 }, { x = 1.2, z = -8 }, { x = 1.2, z = -3 }, { x = -1.2, z = -3 } }
    lu.assertFalse(b:laneFree(lanes[3], { before }))
    -- no lane free: nothing to take
    local wide = { { x = -6, z = 26 }, { x = 6, z = 26 }, { x = 6, z = 34 }, { x = -6, z = 34 } }
    lu.assertNil(b:next(function(p) return b:laneFree(p.offset, { wide }) end))
end

-- Scenario: It waits outside while its lane is taken
function TestBunker:testAnotherPlaceWhoseLaneIsFree()
    local r = rig()
    local silo = Bunker.fromArea(area(11.5, 58))
    local b = Bunker.new(silo, r, "front")
    local firstLane = b.places[1].offset
    local p = b:next(function(q) return q.offset ~= firstLane end)
    lu.assertEquals(b.places[p].offset, b.places[2].offset, "the next one of the round")
    b:tipped(p)
    -- the first one comes when its lane is free again, before any place gets a second load
    lu.assertEquals(b:next(function() return true end), 1)
end

-- Scenario: One in the silo at a time
function TestBunker:testOneInTheSiloAtATime()
    local b = Bunker.new(Bunker.fromArea(area(11.5, 58)), rig(), "front")
    lu.assertTrue(b:mayEnter(1))
    b:enter(1)
    lu.assertTrue(b:mayEnter(1))
    lu.assertFalse(b:mayEnter(2))
    b:left(1)
    lu.assertTrue(b:mayEnter(2))
end

-- Scenario: An unloading trigger as before
function TestBunker:testATriggerAsBefore()
    lu.assertEquals(Trips.siloKind({ silo = 7 }).kind, "trigger")
    lu.assertEquals(Trips.siloKind({ silo = 7, bunker = Bunker.fromArea(area(7.5, 39)) }).kind, "bunker")
    -- at an unloading trigger it unloads standing at the marker
    local pool = { state = { "yard", "yard", "road" }, rigs = { { speed = 0 }, { speed = 1 }, { speed = 0 } } }
    local kind = Trips.siloKind({ silo = 7 })
    local trips = { pool = pool, trip = { {}, {}, {} } }
    lu.assertTrue(kind.unloads(trips, 1))
    lu.assertFalse(kind.unloads(trips, 2), "not while it drives")
    lu.assertFalse(kind.unloads(trips, 3), "not on its way back")
end

-- Scenario: Nothing takes long in one frame
function TestBunker:testTheWaysAreWorkedOutALittleEachFrame()
    local r = rig()
    local silo, from, to = throughTheSilo()
    -- (the marker beside the silo's lane: the way in has a bend in it)
    from = { x = 25, z = -35, yaw = -math.pi / 2 }
    local thinking = Thinking.new()
    local job = thinking:start(function() return Bunker.course(silo, r, "front", 0, from, to) end)
    local frames, most = 0, 0
    while not job.done do
        thinking:run(1 / 60)
        frames, most = frames + 1, math.max(most, thinking.spent)
    end
    lu.assertNotNil(job.result[1], job.result[2])
    lu.assertTrue(frames > 5, "in " .. frames .. " frames")
    lu.assertTrue(most < 2 * 12000 / 60, most .. " units in one")
end
