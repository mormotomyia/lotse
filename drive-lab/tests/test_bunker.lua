--[[
The bunker silo (features/bunker_silo.feature): team.Bunker on its own. The silo as the game has it, the lanes and places
to tip, the speed, the ways in and out (driven by the lab with the silo's walls as obstacles), who may go in.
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
local ONE_END, BOTH = { front = true, back = false }, { front = true, back = true }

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
    local silo = Bunker.fromArea(a, ONE_END)
    lu.assertAlmostEquals(silo.length, 58, 1e-9)
    lu.assertAlmostEquals(silo.width, 13, 1e-9)
    lu.assertTrue(silo.open.front)
    lu.assertFalse(silo.open.back)
    -- the front: the middle of the start corner's edge, into the silo along "height" (here -z)
    lu.assertAlmostEquals(silo.ends.front.x, 100, 1e-9)
    lu.assertAlmostEquals(silo.ends.front.z, 229, 1e-9)
    lu.assertAlmostEquals(math.cos(silo.ends.front.yaw), -1, 1e-9)
    lu.assertAlmostEquals(silo.ends.back.z, 171, 1e-9)
    lu.assertAlmostEquals(math.cos(silo.ends.back.yaw), 1, 1e-9)
    -- seen from a field that lies at (100, 200) on the map, turned by 30 degrees (network.FieldAccess.inFrame)
    yaw = math.rad(30)
    local at = { x = 100, z = 200, yaw = yaw }
    local seen = Bunker.fromArea(a, ONE_END, at)
    local dx, dz = 0, 29
    lu.assertAlmostEquals(seen.ends.front.x, dx * math.cos(yaw) - dz * math.sin(yaw), 1e-9)
    lu.assertAlmostEquals(seen.ends.front.z, dx * math.sin(yaw) + dz * math.cos(yaw), 1e-9)
    lu.assertAlmostEquals(seen.length, 58, 1e-9)
    local along, across = Bunker.place(seen, seen.ends.front.x, seen.ends.front.z)
    lu.assertAlmostEquals(along, 0, 1e-9)
    lu.assertAlmostEquals(across, 0, 1e-9)
end

-- Scenario: The silo as the game has it
function TestBunker:testTheMarkerLiesBeforeAnOpenEnd()
    local one, through = Bunker.fromArea(area(11.5, 58), ONE_END), Bunker.fromArea(area(11.5, 58), BOTH)
    lu.assertEquals((Bunker.entry(one, 0, -20)), "front")
    lu.assertEquals((Bunker.entry(one, 12, -30)), "front", "before it, a little aside")
    local no, why = Bunker.entry(one, 0, 70)
    lu.assertNil(no, "behind its back wall")
    lu.assertStrContains(why, "open end")
    no, why = Bunker.entry(one, 0, 20)
    lu.assertNil(no)
    lu.assertStrContains(why, "inside")
    lu.assertNil((Bunker.entry(one, 0, -200)), "far off")
    lu.assertEquals((Bunker.entry(through, 0, 80)), "back")
    lu.assertEquals((Bunker.entry(through, 0, -15)), "front")
end

-- Scenario: Lanes across the width
function TestBunker:testLanesAcrossTheWidth()
    local r = rig()
    lu.assertEquals(Bunker.lanes(Bunker.fromArea(area(3.9, 31), BOTH), r), { 0 }, "room for one only")
    for _, case in ipairs({ { 5.5, 2 }, { 7.5, 3 }, { 11.5, 5 } }) do
        local silo = Bunker.fromArea(area(case[1], 39), BOTH)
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
    local silo = Bunker.fromArea(area(11.5, 58), ONE_END)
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
    local silo = Bunker.fromArea(area(11.5, 58), ONE_END)
    local places = Bunker.new(silo, rig(), "front").places
    local lanes = #Bunker.lanes(silo, rig())
    for i, p in ipairs(places) do
        if i > 1 then
            local before = places[i - 1]
            if i % lanes == 1 then
                lu.assertTrue(p.to <= before.from + 1e-9, "the next piece is nearer the open end")
            else
                lu.assertAlmostEquals(p.to, before.to, 1e-9)
                lu.assertTrue(p.offset > before.offset, "the lanes in turn, from one side to the other")
            end
        end
    end
    -- entered from the back, the far end is the front
    local through = Bunker.fromArea(area(7.5, 39), BOTH)
    local first = Bunker.new(through, rig(), "back").places[1]
    lu.assertAlmostEquals(first.to, 39, 1e-9, "along from the open end it comes in at")
end

-- Scenario: The heap grows evenly
function TestBunker:testOnlyAsFarAsTheWagonReaches()
    local r = rig()
    local most = Bunker.DEFAULTS.tipSpeed * r.trailerSpec.load.capacity / r.trailerSpec.drop.rate
    lu.assertAlmostEquals(most, 8 / 3.6 * 44500 / 3178, 1e-9)
    for _, case in ipairs({ { ONE_END, 58 - Bunker.DEFAULTS.backGap - r.tractorFront - backOf(r) }, { BOTH, 58 } }) do
        local places = Bunker.new(Bunker.fromArea(area(11.5, 58), case[1]), r, "front").places
        local reach, length = 0, nil
        for _, p in ipairs(places) do
            reach = math.max(reach, p.to)
            lu.assertTrue(p.from >= -1e-9)
            lu.assertTrue(p.to - p.from <= most + 1e-9, "a load covers it")
            length = length or p.to - p.from
            lu.assertAlmostEquals(p.to - p.from, length, 1e-9, "equal pieces")
        end
        lu.assertAlmostEquals(reach, case[2], 1e-9)
    end
    -- a silo too short for the rig to reach in driving forwards
    local none, why = Bunker.new(Bunker.fromArea(area(11.5, 15), ONE_END), r, "front")
    lu.assertNil(none)
    lu.assertStrContains(why, "short")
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

--- one open end: a road passes before it, 35 m off, from +x to -x; its marker 25 m to +x of the silo's middle
local function oneOpenEnd(offset)
    local r = rig()
    local silo = Bunker.fromArea(area(11.5, 58), ONE_END)
    local from = { x = 25, z = -35, yaw = -math.pi / 2 }
    local to = { x = -45, z = -35, yaw = -math.pi / 2 }
    local course, why = Bunker.course(silo, r, "front", offset, from, to)
    lu.assertNotNil(course, why)
    return r, silo, course, from, to
end

-- Scenario: One open end: in forwards, straight back out
function TestBunker:testOneOpenEndStraightBackOut()
    local lanes = Bunker.lanes(Bunker.fromArea(area(11.5, 58), ONE_END), rig())
    for _, offset in ipairs({ lanes[1], lanes[#lanes] }) do
        local r, silo, course, from, to = oneOpenEnd(offset)
        local secs = course.sections
        local lane, back = secs[course.lane], secs[course.back]
        lu.assertFalse(lane.reverse)
        lu.assertTrue(back.reverse)
        lu.assertEquals(course.back, course.lane + 1)
        -- in straight along its lane to the back wall (the tractor's front 1 m before it), out straight along it
        for _, p in ipairs(lane.points) do lu.assertAlmostEquals(p.x, -offset, 1e-6) end
        for _, p in ipairs(back.points) do lu.assertAlmostEquals(p.x, -offset, 1e-6) end
        local clear = r.tractorFront + Bunker.DEFAULTS.clear
        lu.assertAlmostEquals(lane.points[1].z, -clear, 1e-6, "it comes onto its lane before the silo")
        lu.assertAlmostEquals(lane.points[#lane.points].z, 58 - 1 - r.tractorFront, 1e-6)
        -- (backwards: the wagon's axle is on its way; there the tractor's front is clear of the silo again)
        local toAxle = r.hitchOffset + r.trailerSpec.pivot
        lu.assertAlmostEquals(back.points[#back.points].z + toAxle, -clear, 1e-6)
        -- driven: no wall touched, nor the one that waits at the marker; it ends on the road
        local walls = Bunker.walls(silo)
        lu.assertEquals(#walls, 3)
        local run = drive(r, course, from, walls)
        lu.assertTrue(run.passed, failures(run))
        local last = run.samples[#run.samples]
        lu.assertTrue((last.x - to.x) ^ 2 + (last.z - to.z) ^ 2 < 1, "on the road again")
        -- from where it backs out on: clear of the next one, that waits at the marker meanwhile
        local out = { sections = {} }
        for i = course.back, #secs do out.sections[#out.sections + 1] = secs[i] end
        local waits = { walls[1], walls[2], walls[3], Bunker.footprint(r, from) }
        run = drive(r, out, nil, waits)
        lu.assertTrue(run.passed, failures(run))
    end
end

-- Scenario: Two open ends: drive through
function TestBunker:testTwoOpenEndsDriveThrough()
    local r = rig()
    local silo = Bunker.fromArea(area(7.5, 39), BOTH)
    -- the marker on the network's lane 30 m before the silo, the road going on straight through it
    local from, to = { x = 0, z = -30, yaw = 0 }, { x = 0, z = 39 + 45, yaw = 0 }
    for _, offset in ipairs(Bunker.lanes(silo, r)) do
        local course, why = Bunker.course(silo, r, "front", offset, from, to)
        lu.assertNotNil(course, why)
        lu.assertNil(course.back, "it does not back out")
        for _, sec in ipairs(course.sections) do lu.assertFalse(sec.reverse) end
        local lane = course.sections[course.lane]
        lu.assertTrue(lane.points[#lane.points].z - backOf(r) >= 39 + Bunker.DEFAULTS.clear - 1e-6, "all of it out of the far end")
        local walls = Bunker.walls(silo)
        lu.assertEquals(#walls, 2)
        local run = drive(r, course, from, walls)
        lu.assertTrue(run.passed, failures(run))
    end
end

-- Scenario: It waits outside while its lane is taken
function TestBunker:testItWaitsOutsideWhileTheLaneIsTaken()
    local r = rig()
    local silo = Bunker.fromArea(area(11.5, 58), ONE_END)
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
    local silo = Bunker.fromArea(area(11.5, 58), ONE_END)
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
    local b = Bunker.new(Bunker.fromArea(area(11.5, 58), ONE_END), rig(), "front")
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
    lu.assertEquals(Trips.siloKind({ silo = 7, bunker = Bunker.fromArea(area(7.5, 39), BOTH) }).kind, "bunker")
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
    local silo = Bunker.fromArea(area(11.5, 58), ONE_END)
    local thinking = Thinking.new()
    local job = thinking:start(function()
        return Bunker.course(silo, r, "front", 0, { x = 25, z = -35, yaw = -math.pi / 2 }, { x = -45, z = -35, yaw = -math.pi / 2 })
    end)
    local frames, most = 0, 0
    while not job.done do
        thinking:run(1 / 60)
        frames, most = frames + 1, math.max(most, thinking.spent)
    end
    lu.assertNotNil(job.result[1], job.result[2])
    lu.assertTrue(frames > 5, "in " .. frames .. " frames")
    lu.assertTrue(most < 2 * 12000 / 60, most .. " units in one")
end
