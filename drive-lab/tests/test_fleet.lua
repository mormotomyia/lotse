--[[
traffic.Fleet on its own (lesson 4: tours on the road network): what it decides, without the lab around it.

  - the tour: the markers in turn, from the first again after the last;
  - on arrival it waits (dwell) and plans its next leg meanwhile; it leaves when both are done (the plan not ready
    when the dwell is over: it waits for it, state "planning");
  - plans are served first come, first served: the plan started first gets the frame's budget first;
  - a marker it cannot reach is skipped and the next one taken; a marker it cannot leave (no way to any of its
    markers) leaves it standing ("idle");
  - the planning in time slices is honest: a frame's planning stops when its budget of work (units, about a
    microsecond each) or of memory (KB made) is used, a slice does not run on past it; a leg start counts against
    the frame's budget, at most `startsPerFrame` legs start in a frame.

A small network of its own: a one-way ring road, markers on it, a spur off it into a dead end, a marker on its own.
The real network (tests/data/savegame3_ad.xml) for the long routes.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local ADBuild = require("network.ADBuild")
local Fleet = require("traffic.Fleet")
local Course = require("drive.Course")
local RouteCourse = require("drive.RouteCourse")

local pi, cos, sin = math.pi, math.cos, math.sin
local DT = 0.05

--- a one-way ring road (radius 120 m, a node every ~5 m, counter-clockwise in x, z), markers A, B, C a third of
--- the way round each; a spur leaving the ring straight on at node 26 into a dead end D (no way out); E a node on
--- its own. -> g, the nodes by name (and ring = the ring's nodes)
local function network()
    local g = ADBuild.graph("FleetTest")
    local R, N = 120, 150
    local ring = {}
    for i = 0, N - 1 do
        local a = 2 * pi * i / N
        ring[i + 1] = g.add(R * cos(a), R * sin(a), 2)
    end
    for i = 1, N do g.link(ring[i], ring[i % N + 1]) end
    -- the spur: straight on along the ring's tangent at node 26, 60 m, into D
    local s = ring[26]
    local a = 2 * pi * 25 / N
    local tx, tz = -sin(a), cos(a)
    local pts = {}
    for k = 1, 12 do pts[k] = { s.x + tx * 5 * k, s.z + tz * 5 * k } end
    local D = g.chain(s, pts, 2)
    local E = g.add(1000, 1000, 2)
    g.marker(ring[1], "A")
    g.marker(ring[51], "B")
    g.marker(ring[101], "C")
    g.marker(D, "D")
    g.marker(E, "E")
    local plain = g.plain()
    return plain, { A = ring[1], B = ring[51], C = ring[101], D = D, E = E, ring = ring }
end

--- a driver as Fleet sees it: it is told its course and says when it is at its end
local function fakeDriver()
    return {
        finished = false,
        isFinished = function(self) return self.finished end,
        setCourse = function(self, course)
            self.course = course
            self.finished = false
        end,
    }
end

--- a vehicle as Fleet sees it (its radius: turning radius + 1 m)
local function vehicle()
    return { kind = "chopper", minTurningRadius = 6 }
end

--- a fleet on the ring and a member at `at` (coming along the ring), its tour by marker names
local function fleetWith(opts, at, tour, n)
    local g, N = network()
    local fleet = Fleet.new(g, nil, opts)
    local members = {}
    for id = 1, n or 1 do
        local ids, names = {}, {}
        for k, name in ipairs(tour) do ids[k], names[k] = N[name].id, name end
        local start = N[at]
        local prev = start.incoming[1]
        members[id] = fleet:add(id, { vehicle = vehicle(), driver = fakeDriver(), tour = ids, names = names,
                                      at = start.id, prev = prev })
    end
    return fleet, members, N, g
end

--- frames until cond() holds (at most `max`): -> frames run
local function runUntil(fleet, cond, max)
    for f = 1, max or 2000 do
        if cond() then return f - 1 end
        fleet:update(DT)
    end
    return max or 2000
end

---------------------------------------------------------------------------------------------------------------------
-- the tour

TestFleetTour = {}

--- it drives to its tour's markers in turn and starts again at the first after the last
function TestFleetTour:testItDrivesToItsMarkersInTurnAndStartsAgain()
    local fleet, M = fleetWith({ dwell = 1 }, "A", { "B", "C", "A" })
    local m = M[1]
    fleet:planNow(m)
    lu.assertEquals(m.state, "driving")
    local seen = { m.legs[1].to }
    for _ = 1, 4 do
        m.driver.finished = true                  -- (it arrives)
        runUntil(fleet, function() return m.state == "driving" and not m.driver.finished end)
        seen[#seen + 1] = m.legs[#m.legs].to
    end
    lu.assertEquals(seen, { "B", "C", "A", "B", "C" })
    lu.assertEquals(m.arrivals[1].marker, "B")
    lu.assertEquals(m.arrivals[3].marker, "A")
    lu.assertEquals(#m.skipped, 0)
end

--- each leg's course is the vehicle's: it starts where it stands and ends on the marker
function TestFleetTour:testEachLegEndsOnItsMarker()
    local fleet, M, N = fleetWith({ dwell = 1 }, "A", { "B", "C" })
    local m = M[1]
    fleet:planNow(m)
    local sec = m.course.sections[#m.course.sections]
    local last = sec.points[#sec.points]
    lu.assertAlmostEquals(last.x, N.B.x, 1e-6)
    lu.assertAlmostEquals(last.z, N.B.z, 1e-6)
    lu.assertEquals(m.route[1], N.A.id)
    lu.assertEquals(m.route[#m.route], N.B.id)
end

---------------------------------------------------------------------------------------------------------------------
-- planning while it waits

TestFleetWaiting = {}

--- on arrival it waits its dwell and plans meanwhile; the plan done in time, it leaves when the dwell is over
function TestFleetWaiting:testItPlansWhileItWaitsAndLeavesWhenTheDwellIsOver()
    local fleet, M = fleetWith({ dwell = 10 }, "A", { "B", "C" })
    local m = M[1]
    fleet:planNow(m)
    m.driver.finished = true
    fleet:update(DT)
    lu.assertEquals(m.state, "dwell")
    lu.assertNotNil(m.plan, "planning started on arrival")
    local arrived = m.arrivals[1].t
    runUntil(fleet, function() return m.ready ~= nil end, 100)
    lu.assertNotNil(m.ready, "the plan is done within a few frames")
    lu.assertEquals(m.state, "dwell", "it still waits")
    runUntil(fleet, function() return m.state == "driving" end)
    local leg = m.legs[#m.legs]
    lu.assertTrue(math.abs(leg.start - (arrived + 10)) <= DT + 1e-9, "left when the dwell was over: " .. leg.start)
    lu.assertEquals(m.arrivals[1].left, leg.start)
end

--- the plan not done when the dwell is over: it waits for it ("planning") and leaves when it is done
function TestFleetWaiting:testThePlanNotReadyItWaitsForIt()
    local fleet, M = fleetWith({ dwell = 0.1, budget = 15 }, "A", { "B", "C" })
    local m = M[1]
    fleet:planNow(m)
    m.driver.finished = true
    fleet:update(DT)
    local arrived = m.arrivals[1].t
    runUntil(fleet, function() return m.state ~= "dwell" end)
    lu.assertEquals(m.state, "planning")
    runUntil(fleet, function() return m.state == "driving" end)
    local leg = m.legs[#m.legs]
    lu.assertTrue(leg.start > arrived + 0.1 + DT, "it left after its plan was done: " .. leg.start - arrived)
    lu.assertTrue(leg.planFrames > 2, "planned over several frames: " .. leg.planFrames)
    lu.assertEquals(leg.to, "C")
end

---------------------------------------------------------------------------------------------------------------------
-- first come, first served

TestFleetQueue = {}

--- two arrive in the same frame: the plan started first gets the budget first; the second's is worked on once the
--- first's is done
function TestFleetQueue:testThePlanStartedFirstIsServedFirst()
    local fleet, M = fleetWith({ dwell = 30, budget = 40 }, "A", { "B", "C" }, 2)
    local a, b = M[1], M[2]
    fleet:planNow(a)
    fleet:planNow(b)
    a.driver.finished, b.driver.finished = true, true
    fleet:update(DT)
    lu.assertNotNil(a.plan)
    lu.assertNotNil(b.plan)
    lu.assertEquals(fleet.queue[1], a)
    lu.assertEquals(fleet.queue[2], b)
    local frames = 0
    while a.plan and frames < 2000 do
        lu.assertEquals(b.plan.units, 0, "the second waits while the first is planned")
        fleet:update(DT)
        frames = frames + 1
    end
    lu.assertNotNil(a.ready)
    runUntil(fleet, function() return b.ready ~= nil end)
    lu.assertNotNil(b.ready)
    lu.assertTrue(b.lastPlan.started == a.lastPlan.started)
    lu.assertTrue(b.lastPlan.frames >= 1)
end

---------------------------------------------------------------------------------------------------------------------
-- markers it cannot reach or leave

TestFleetSkipping = {}

--- a marker it cannot reach is skipped (noted, why) and the next one taken
function TestFleetSkipping:testAMarkerItCannotReachIsSkipped()
    local fleet, M = fleetWith({ dwell = 1 }, "A", { "E", "B" })
    local m = M[1]
    repeat fleet:planNow(m) until m.state ~= "dwell"
    lu.assertEquals(m.state, "driving")
    lu.assertEquals(m.skipped[1].marker, "E")
    lu.assertEquals(m.skipped[1].why, "no route")
    lu.assertEquals(m.legs[1].to, "B")
end

--- in a dead end (AutoDrive's turn rule: no turn on the spot) it cannot leave: every marker skipped, it stands
function TestFleetSkipping:testAMarkerItCannotLeaveLeavesItStanding()
    local fleet, M = fleetWith({ dwell = 1 }, "D", { "A", "B" })
    local m = M[1]
    repeat fleet:planNow(m) until m.state ~= "dwell"
    lu.assertEquals(m.state, "idle")
    lu.assertEquals(#m.skipped, 2)
    lu.assertEquals(m.skipped[1].marker, "A")
    lu.assertEquals(m.skipped[2].marker, "B")
    lu.assertEquals(#m.legs, 0)
    -- and it stays so: no plans for it any more
    for _ = 1, 50 do fleet:update(DT) end
    lu.assertEquals(m.state, "idle")
    lu.assertNil(m.plan)
end

--- having arrived at a marker it cannot leave towards the next one: that one skipped in the frames, the one after
--- taken
function TestFleetSkipping:testOnTheWayAMarkerItCannotReachIsSkippedAndTheNextTaken()
    local fleet, M = fleetWith({ dwell = 1 }, "A", { "B", "E", "C" })
    local m = M[1]
    fleet:planNow(m)
    m.driver.finished = true
    runUntil(fleet, function() return #m.legs == 2 end)
    lu.assertEquals(m.skipped[1].marker, "E")
    lu.assertEquals(m.legs[2].to, "C")
    lu.assertEquals(m.state, "driving")
end

---------------------------------------------------------------------------------------------------------------------
-- the planning budget, honestly: work (units) and memory (KB) per frame

local SNAPSHOT = LAB .. "/tests/data/savegame3_ad.xml"
local snapshot
local function real()
    snapshot = snapshot or AD.load(SNAPSHOT)
    return snapshot
end

--- a member of a fleet on the real network standing at marker `at` (having come from `from`), its tour `tour`
local function realFleet(opts, at, from, tour)
    local g = real()
    local fleet = Fleet.new(g, nil, opts)
    local A, F = AD.markerByName(g, at).id, AD.markerByName(g, from).id
    local came = AD.findRoute(g, F, A)
    local ids = {}
    for k, name in ipairs(tour) do ids[k] = AD.markerByName(g, name).id end
    local v = { kind = "chopper", minTurningRadius = 8 }
    local m = fleet:add(1, { vehicle = v, driver = fakeDriver(), tour = ids, names = tour, at = A,
                             prev = came.nodes[#came.nodes - 1] })
    return fleet, m, g
end

TestFleetBudget = {}

--- a long leg (across the map, 7.4 km) planned in frames: a frame's planning stops as soon as its budget of units or
--- of KB is used (before its last step it was within both), the steps are small (at most about 100 units), and the
--- KB it counts are the KB it makes (the garbage collector stopped: what is allocated), frame by frame - lumps too
--- (a list made at its size, a table growing by doubling); a lump it knows of beforehand (a list made at its size)
--- starts a frame, it is not made on top of the frame's budget
function TestFleetBudget:testAFramesPlanningStopsWhenItsBudgetIsUsed()
    local budget, allocBudget = 600, 32
    local fleet, m = realFleet({ budget = budget, allocBudget = allocBudget, dwell = 0 }, "Feld 20", "Mehrzweck",
            { "Geräte" })
    -- (a plan before: drive.RouteCourse's work arrays are made once, when the first route is planned)
    local warm, w = realFleet({}, "Feld 20", "Mehrzweck", { "Geräte" })
    warm:planNow(w)
    fleet:startPlan(m)
    m.state, m.dwellUntil = "planning", math.huge
    local frames, totalKB, totalReal, lumps = 0, 0, 0, 0
    -- (only its own allocations: a full collection first, and LuaJIT's compiler off while it is measured. Compiling a
    -- trace allocates on the same heap; which traces get compiled in which frame depends on the tests run before:
    -- in the whole suite a frame "made 53 KB, counted 0 KB", alone it passed, 2026-12-12)
    collectgarbage("collect")
    local jitWasOn = jit and jit.status and jit.status()
    if jit then jit.off() end
    local ok, err = pcall(function()
    while m.plan and frames < 5000 do
        collectgarbage("stop")
        local k0 = collectgarbage("count")
        fleet:update(DT)
        local made = collectgarbage("count") - k0
        collectgarbage("restart")
        frames = frames + 1
        local f = fleet.lastFrame
        lu.assertTrue(f.units - f.lastUnits < budget, string.format("frame %d: %.0f units before its last step",
                frames, f.units - f.lastUnits))
        lu.assertTrue(f.kb - f.lastKB < allocBudget, string.format("frame %d: %.0f KB before its last step",
                frames, f.kb - f.lastKB))
        lu.assertTrue(made <= 1.25 * f.kb + 32, string.format("frame %d: made %.0f KB, counted %.0f KB", frames,
                made, f.kb))
        if f.lastKB > allocBudget and f.lastPhase ~= "route" then           -- (the search's tables: not known before)
            lumps = lumps + 1
            lu.assertTrue(f.kb - f.lastKB < 1, string.format("frame %d: a lump of %.0f KB after %.0f KB", frames,
                    f.lastKB, f.kb - f.lastKB))
        end
        totalKB, totalReal = totalKB + f.kb, totalReal + made
    end
    end)
    collectgarbage("restart")
    if jit and jitWasOn then jit.on() end
    if not ok then error(err, 0) end
    lu.assertTrue(lumps >= 1, "the course's list of points: a lump")
    lu.assertNil(m.plan, "planned")
    lu.assertNotNil(m.ready[1], "a route")
    lu.assertTrue(frames >= 20, "over many frames: " .. frames)
    lu.assertTrue(fleet.stats.maxStepUnits <= 100, "steps: " .. fleet.stats.maxStepUnits)
    lu.assertTrue(totalReal <= 1.25 * totalKB and totalReal >= 0.6 * totalKB,
            string.format("counted %.0f KB, made %.0f KB", totalKB, totalReal))
end

--- planned in slices it is the same plan as at once: the same route, the same course
function TestFleetBudget:testPlannedInSlicesItIsTheSamePlan()
    local fleet, m = realFleet({ budget = 600, allocBudget = 64 }, "Feld 20", "Mehrzweck", { "Geräte" })
    fleet:planNow(m)
    local whole = m.course
    local fleet2, m2 = realFleet({ budget = 600, allocBudget = 64 }, "Feld 20", "Mehrzweck", { "Geräte" })
    fleet2:startPlan(m2)
    m2.state, m2.dwellUntil = "planning", math.huge
    runUntil(fleet2, function() return m2.plan == nil end, 5000)
    local route, built, _, course = unpack(m2.ready, 1, 5)
    lu.assertEquals(route.nodes, m.route)
    lu.assertEquals(#built.cuts, #m.legs[1].cuts)
    lu.assertEquals(course, whole)
end

--- the speed profiles of the next leg's course are worked out while planning (a driver that has them), not in the
--- frame it starts in
function TestFleetBudget:testTheDriversProfilesAreWorkedOutWhilePlanning()
    local fleet, m = realFleet({ budget = 600, allocBudget = 64 }, "Feld 20", "Mehrzweck", { "Geräte" })
    local prepared
    m.driver.prepareProfiles = function(self, course, tick)
        for _, sec in ipairs(course.sections) do
            for _ = 1, #sec.points do tick() end
        end
        prepared = course
    end
    fleet:startPlan(m)
    m.state, m.dwellUntil = "planning", math.huge
    runUntil(fleet, function() return m.plan == nil end, 5000)
    lu.assertNotNil(prepared)
    lu.assertEquals(prepared, m.ready[4])
    lu.assertNotNil(fleet.stats.phases.profile, "counted as planning work")
end

--- a leg start counts against the frame's budget (Traffic's switch to the new way: about legStartUnits), and at most
--- startsPerFrame legs start in a frame: the others the next frame
function TestFleetBudget:testALegStartCountsAgainstTheFramesBudget()
    local fleet, M = fleetWith({ dwell = 1, budget = 600, legStartUnits = 450, startsPerFrame = 1 }, "A",
            { "B", "C" }, 3)
    for _, m in ipairs(M) do
        fleet:planNow(m)
        m.driver.finished = true
    end
    fleet:update(DT)
    runUntil(fleet, function() return M[1].ready and M[2].ready and M[3].ready end)
    -- all three ready; the dwell over in the same frame: one starts per frame
    local starts = {}
    runUntil(fleet, function()
        local n = 0
        for _, m in ipairs(M) do if m.state == "driving" then n = n + 1 end end
        starts[#starts + 1] = n
        return n == 3
    end)
    local before = 0
    for _, n in ipairs(starts) do
        lu.assertTrue(n - before <= 1, "at most one start a frame: " .. table.concat(starts, " "))
        before = n
    end
    lu.assertEquals(before, 3)
    -- a frame with a leg start: the planning in it had the rest of the budget
    local m = M[1]
    m.driver.finished = true
    fleet:update(DT)                                   -- (arrives: plans)
    for _, x in ipairs(M) do x.driver.finished = false end
    local seen = false
    for _ = 1, 400 do
        fleet:update(DT)
        local f = fleet.lastFrame
        if f.starts > 0 then
            seen = true
            lu.assertTrue(f.units <= 600 + 100, "units with a leg start: " .. f.units)
            lu.assertTrue(f.units >= 450, "the start counted: " .. f.units)
        end
        if m.state == "driving" then break end
    end
    lu.assertTrue(seen)
end
