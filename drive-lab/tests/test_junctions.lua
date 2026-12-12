--[[
traffic.Junctions on its own (rule D at the stop lines of the junction areas, features/right_of_way.feature and
features/tours.feature): the parts the whole runs use, each with a few vehicles put where the case needs them.

  - who counts for a vehicle at its line (the priority order, and the held-up rule: whoever waits at its own stop
    line is no reason to wait);
  - the time check (is it through the conflict box before a counted one comes with rule A's gap);
  - the safe point: room for its whole length + 5 m beyond the area, no one standing (or about to stand) there;
  - the chained check (the user's choice B, 2026-12-10, "don't block the box"): a vehicle enters a junction area only
    if beyond it there is a place to stop for its whole length + 5 m that is not itself inside the next junction area,
    or it can go through the next one too (and so on, to a place to stop).

Fixtures from network.ADBuild (x east, z south): the 4-way crossing (arms S, W, N, E; lanes 4 m apart, each inbound
lane splits 12 m from the centre) and two such crossings on one north-south road, 56 or 66 m apart.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local ADBuild = require("network.ADBuild")
local Traffic = require("traffic.Traffic")
local Junctions = require("traffic.Junctions")
local Vehicles = require("sim.Vehicles")
local Course = require("drive.Course")
local Driver = require("drive.Driver")

local function crossing()
    local g = ADBuild.crossing()
    AD.prepare(g)
    return g
end

--- two 4-way crossings on one north-south road, their centres D m apart (crossing 1 at the origin, crossing 2 D m to
--- the north): markers "Süd 1", "von Süd 1", "West 1", ... and "West 2", "Nord 2", ...
local function twoCrossings(D)
    local A = D / 2 - 1
    local c1, c2 = ADBuild.crossing({ arm = A }), ADBuild.crossing({ arm = A })
    local g = ADBuild.graph("DriveLab_ZweiKreuzungen")
    local m1, m2 = {}, {}
    for _, n in ipairs(c1.nodes) do m1[n.id] = g.add(n.x, n.z, n.flags) end
    for _, n in ipairs(c2.nodes) do m2[n.id] = g.add(n.x, n.z - D, n.flags) end
    for _, n in ipairs(c1.nodes) do for _, o in ipairs(n.out) do g.link(m1[n.id], m1[o]) end end
    for _, n in ipairs(c2.nodes) do for _, o in ipairs(n.out) do g.link(m2[n.id], m2[o]) end end
    -- the road between them: crossing 1's arm N is crossing 2's arm S
    g.link(m1[c1.arm.N.outEnd.id], m2[c2.arm.S.inStart.id])
    g.link(m2[c2.arm.S.outEnd.id], m1[c1.arm.N.inStart.id])
    -- the outer arms 100 m longer (room to come and go), their ends the markers
    local names = { S = "Süd", W = "West", N = "Nord", E = "Ost" }
    local phi = { S = 0, W = math.pi / 2, N = math.pi, E = -math.pi / 2 }
    local function arms(c, m, keys, suffix)
        for _, k in ipairs(keys) do
            local ox, oz = -math.sin(phi[k]), math.cos(phi[k])        -- outwards
            local inStart, outEnd = m[c.arm[k].inStart.id], m[c.arm[k].outEnd.id]
            local a = g.add(inStart.x + ox * 100, inStart.z + oz * 100, 2)
            g.link(a, inStart)
            local b = g.add(outEnd.x + ox * 100, outEnd.z + oz * 100, 2)
            g.link(outEnd, b)
            g.marker(b, names[k] .. suffix)
            g.marker(a, "von " .. names[k] .. suffix)
        end
    end
    arms(c1, m1, { "S", "W", "E" }, " 1")
    arms(c2, m2, { "W", "N", "E" }, " 2")
    local out = g.plain()
    AD.prepare(out)
    out.centre2 = { x = 0, z = -D }
    return out
end

--- the area whose nodes are nearest to (x, z)
local function areaAt(g, areas, x, z)
    local best, bd
    for _, a in ipairs(areas) do
        for _, id in ipairs(a.nodes) do
            local n = g.byId[id]
            local d = (n.x - x) ^ 2 + (n.z - z) ^ 2
            if bd == nil or d < bd then best, bd = a, d end
        end
    end
    return best
end

local function node(g, name)
    if type(name) == "number" then return name end
    return assert(AD.markerByName(g, name), "no marker " .. name).id
end

--- vehicles on the network as Traffic sees them. Each spec: from, to (marker names), and where it is: before = d (its
--- front d m before the stop line of its n-th junction area, n = spec.area or 1), or past = d (its front d m past that
--- area's exit), or at = s (its reference point s m along its route); speed (m/s, default 0); tractor, trailer.
--- -> Traffic, its vehicle records (Traffic's) by spec index
local function world(g, specs, params)
    local T = Traffic.new(params)
    local areas = AD.junctionAreas(g, { mode = "area" })
    T:setNetwork(g, areas)
    for _, sp in ipairs(specs) do
        local route = assert(AD.route(g, node(g, sp.from), node(g, sp.to)), sp.from .. " -> " .. sp.to).nodes
        local pts = {}
        for _, id in ipairs(route) do pts[#pts + 1] = { x = g.byId[id].x, z = g.byId[id].z } end
        local course = Course.new({ { points = pts } })
        local probe = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = sp.tractor or "fendt1050",
                                                               trailer = sp.trailer or "cargos760" })
        local s = sp.at
        if s == nil then
            -- the route's n-th junction area: its entry and stop line, its exit (s along the polyline)
            local acc, ss = 0, { 0 }
            for i = 2, #route do
                local a, b = g.byId[route[i - 1]], g.byId[route[i]]
                acc = acc + math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
                ss[i] = acc
            end
            local nth = 0
            for i = 2, #route do
                local hit = areas.byApproachEdge[route[i - 1] * AD.KEY + route[i]]
                if hit then nth = nth + 1 end
                if hit and nth == (sp.area or 1) then
                    local j = i
                    while j < #route and hit.area.nodeSet[route[j + 1]] do j = j + 1 end
                    local ap = hit.area.approaches[hit.approach]
                    if sp.before then
                        s = ss[i] - (ap.stop and ap.stop.dist or 0) - sp.before - probe.tractorFront
                    else
                        s = ss[j] + sp.past - probe.tractorFront
                    end
                    break
                end
            end
        end
        local sec = course.sections[1]
        local p = sec.points[1]
        for _, q in ipairs(sec.points) do
            if q.s <= s then p = q end
        end
        local v = Vehicles.rig({ x = p.x, z = p.z, yaw = p.yaw, speed = sp.speed or 0 },
                { tractor = sp.tractor or "fendt1050", trailer = sp.trailer or "cargos760" })
        local d = Driver.new(v, course, { speed = 5 })
        T:add(v, d, { route = route })
    end
    T:update(0.05)
    return T, T.vehicles
end

--- one frame in which every vehicle is checked (not only those whose round-robin turn it is)
local function checkAll(T)
    for _, r in ipairs(T.vehicles) do r.due = true end
    T:update(0.05)
end

local function passage(r, area)
    for _, P in ipairs(r.passages) do
        if P.area == area then return P end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- who counts for a vehicle at its line: the priority order

TestJunctionPriority = {}

--- right before left at equal roads: the one coming from my right counts, I do not count for it
function TestJunctionPriority:testTheOneFromTheRightCountsNotTheOneFromTheLeft()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 1 },
                             { from = "von Ost", to = "West", before = 20, speed = 5 } })
    local S, E = vs[1], vs[2]
    local P, Q = S.passages[1], E.passages[1]
    S.passages[1].state, E.passages[1].state = "approach", "approach"
    lu.assertTrue(Junctions.counts(T, S, P, E, Q), "E (from S's right) counts for S")
    lu.assertFalse(Junctions.counts(T, E, Q, S, P), "S does not count for E")
end

--- one that goes or is committed counts always, even from my left
function TestJunctionPriority:testOneThatGoesOrIsCommittedCountsAlways()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 1 },
                             { from = "von Ost", to = "West", before = 20, speed = 5 } })
    local S, E = vs[1], vs[2]
    for _, st in ipairs({ "go", "committed" }) do
        S.passages[1].state = st
        lu.assertTrue(Junctions.counts(T, E, E.passages[1], S, S.passages[1]), st)
    end
end

--- an approach with priority (no stop line: the ring, the road before a yard path) counts always
function TestJunctionPriority:testOneOnAnApproachWithPriorityCountsAlways()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 1 },
                             { from = "von West", to = "Ost", before = 20, speed = 5 } })
    local S, W = vs[1], vs[2]
    W.passages[1].state = "priority"
    lu.assertTrue(Junctions.counts(T, S, S.passages[1], W, W.passages[1]))
end

--- where the network leaves it open (two opposing left-turners): the first to arrive at its line
function TestJunctionPriority:testWhereTheNetworkLeavesItOpenTheFirstToArriveCounts()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "West", before = 2 },
                             { from = "von Nord", to = "Ost", before = 40, speed = 5 } })
    local S, N = vs[1], vs[2]
    local P, Q = S.passages[1], N.passages[1]
    lu.assertEquals(AD.pathPriority(P.area, P.path, Q.path), 0)
    P.state, Q.state = "approach", "approach"
    P.arrivedAt, Q.arrivedAt = nil, nil
    lu.assertFalse(Junctions.counts(T, S, P, N, Q), "N arrives later: it does not count for S")
    lu.assertTrue(Junctions.counts(T, N, Q, S, P), "S arrives first: it counts for N")
end

---------------------------------------------------------------------------------------------------------------------
-- the held-up rule: whoever waits at its own stop line is no reason to wait

TestJunctionHeldUp = {}

function TestJunctionHeldUp:testOneWaitingAtItsOwnLineNeverCounts()
    local g = crossing()
    local T, vs = world(g, { { from = "von West", to = "Ost", before = 1 },
                             { from = "von Süd", to = "Nord", before = 1 } })
    local W, S = vs[1], vs[2]
    -- S comes from W's right: it would count, but it waits at its line (for another one)
    S.passages[1].state = "wait"
    lu.assertFalse(Junctions.counts(T, W, W.passages[1], S, S.passages[1]))
end

function TestJunctionHeldUp:testOneHeldUpStandingBeforeItsLineDoesNotCountOneStillMovingDoes()
    local g = crossing()
    local T, vs = world(g, { { from = "von West", to = "Ost", before = 1 },
                             { from = "von Süd", to = "Nord", before = 15 } })
    local W, S = vs[1], vs[2]
    S.passages[1].state = "held"
    S.vehicle.speed = 0
    lu.assertFalse(Junctions.counts(T, W, W.passages[1], S, S.passages[1]), "standing in the queue")
    S.vehicle.speed = 3
    lu.assertTrue(Junctions.counts(T, W, W.passages[1], S, S.passages[1]), "a queue that still moves")
end

--- one waiting at an earlier junction of its route comes after that one: it does not count here yet
function TestJunctionHeldUp:testOneWaitingAtAnEarlierJunctionDoesNotCount()
    local g = twoCrossings(60)
    local areas = AD.junctionAreas(g, { mode = "area" })
    local a2 = areaAt(g, areas, 0, -60)
    local T, vs = world(g, { { from = "von West 2", to = "Ost 2", before = 1 },
                             { from = "von Süd 1", to = "Nord 2", before = 1 } })
    local W, S = vs[1], vs[2]
    local Q = passage(S, a2)
    lu.assertNotNil(Q)
    S.passages[1].state = "wait"
    lu.assertFalse(Junctions.counts(T, W, W.passages[1], S, Q))
end

--- one that has me ahead on its own way (it follows me, or the one ahead of it does, ...) cannot come before me,
--- wherever its front is (on the user's map a route passes an area twice, its second stop line inside the area, on
--- its own first path: the queue behind it was "in the box")
function TestJunctionHeldUp:testOneFollowingMeIsNoReasonToWait()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Ost", to = "West", past = -12 },
                             { from = "von West", to = "Ost", at = 0 } })
    local S, E, X = vs[1], vs[2], vs[3]
    local P = S.passages[1]
    E.passages[1].state = "committed"
    local ok, who = Junctions.free(T, S, P)
    lu.assertFalse(ok, "E in the box")
    lu.assertEquals(who, E.id)
    E.ahead, S.ahead = S.id, nil
    lu.assertTrue(Junctions.free(T, S, P), "E behind S on E's way")
    E.ahead, X.ahead = X.id, S.id
    lu.assertTrue(Junctions.free(T, S, P), "E behind X behind S")
    E.ahead, X.ahead = S.id, nil
    S.ahead = E.id
    lu.assertFalse(Junctions.free(T, S, P), "unless E is on S's way too")
end

--- a route through the same area twice: the others check its later passage too, not only the first (it is present
--- there with its first passage until that is done; on the user's map, 2026-12-12: G 43 went chained through area 37
--- two more times, G 28 checked only its first pass there, which did not cross its way, and went: rule A broken)
function TestJunctionHeldUp:testARoutesLaterPassageThroughTheSameAreaCounts()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Ost", to = "West", before = 5, speed = 5 } })
    local S, E = vs[1], vs[2]
    local P, Q = S.passages[1], E.passages[1]
    local D = S.hw + E.hw + T.params.mergeMargin
    -- E's first pass (as if it came through before): a path that keeps clear of S's way
    local clear
    for _, p in ipairs(Q.area.paths) do
        if p.approach ~= P.approach and AD.conflictBoxFast(Q.area, P.path, p, D) == nil then clear = p end
    end
    lu.assertNotNil(clear, "a path clear of S's way")
    local first = { area = Q.area, approach = clear.approach, path = clear, entryS = E.s - 200, exitS = E.s - 180,
                    safeS = E.s - 180, state = "committed", vehicle = E.id, index = 1, fits = true, wide = false }
    E.passages = { first, Q }
    Q.index, E.pi = 2, 1
    first.chainTo = 2
    Q.state = "committed"
    T.present[Q.area.id][E.id] = first
    local ok, who = Junctions.free(T, S, P)
    lu.assertFalse(ok, "E's second pass crosses S's way")
    lu.assertEquals(who, E.id)
end

---------------------------------------------------------------------------------------------------------------------
-- the time check

TestJunctionTimeCheck = {}

local function crossingBox(T, r, o)
    local P, Q = r.passages[1], o.passages[1]
    return AD.conflictBoxFast(P.area, P.path, Q.path, r.hw + o.hw + T.params.mergeMargin)
end

function TestJunctionTimeCheck:testOneFarAwayLetsItThrough()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Ost", to = "West", at = 0 } })
    local S, E = vs[1], vs[2]
    local box = crossingBox(T, S, E)
    lu.assertNotNil(box)
    lu.assertTrue(Junctions.clearOf(T, S, S.passages[1], E, E.passages[1], box), "E stands 130 m away")
end

function TestJunctionTimeCheck:testOneComingFastIsWaitedFor()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Ost", to = "West", before = 10, speed = 5 } })
    local S, E = vs[1], vs[2]
    lu.assertFalse(Junctions.clearOf(T, S, S.passages[1], E, E.passages[1], crossingBox(T, S, E)))
end

function TestJunctionTimeCheck:testOneInTheBoxIsWaitedForOneThroughItIsNot()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Ost", to = "West", past = -12 } })
    local S, E = vs[1], vs[2]
    local box = crossingBox(T, S, E)
    lu.assertFalse(Junctions.clearOf(T, S, S.passages[1], E, E.passages[1], box), "its front in the box")
    local T2, vs2 = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                               { from = "von Ost", to = "West", past = 40 } })
    lu.assertTrue(Junctions.clearOf(T2, vs2[1], vs2[1].passages[1], vs2[2], vs2[2].passages[1], box),
            "its rear past the box")
end

---------------------------------------------------------------------------------------------------------------------
-- the safe point: room for its whole length + 5 m beyond the area

TestJunctionSafePoint = {}

local function placeOf(T, r, P)
    return P.safeS, P.safeS + r.front + r.back + T.params.standstillGap
end

function TestJunctionSafePoint:testOneStandingJustBeyondTheExitLeavesNoRoom()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Süd", to = "Nord", past = 18 } })
    local S, X = vs[1], vs[2]
    local ok, who = Junctions.room(T, S, placeOf(T, S, S.passages[1]))
    lu.assertFalse(ok)
    lu.assertEquals(who, X.id)
end

function TestJunctionSafePoint:testOneStandingFartherOnLeavesRoom()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Süd", to = "Nord", past = 45 } })
    lu.assertTrue(Junctions.room(T, vs[1], placeOf(T, vs[1], vs[1].passages[1])))
end

function TestJunctionSafePoint:testOneDrivingOnLeavesRoom()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Süd", to = "Nord", past = 18, speed = 5 } })
    lu.assertTrue(Junctions.room(T, vs[1], placeOf(T, vs[1], vs[1].passages[1])))
end

--- one still rolling up to stand there (behind one standing farther on) leaves no room either
function TestJunctionSafePoint:testOneClosingUpOnAStandingOneLeavesNoRoom()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 },
                             { from = "von Süd", to = "Nord", past = 18, speed = 2 },
                             { from = "von Süd", to = "Nord", past = 45 } })
    local ok, who = Junctions.room(T, vs[1], placeOf(T, vs[1], vs[1].passages[1]))
    lu.assertFalse(ok)
    lu.assertEquals(who, vs[2].id)
end

---------------------------------------------------------------------------------------------------------------------
-- the chained check (the user's choice B, 2026-12-10)

TestJunctionChain = {}

-- two crossings 56 m apart: 32 m of road between their areas (more than the 30 m that would make them one area);
-- crossing 2's line on it lies 14 m before its entry: 18 m between crossing 1's exit and that line, less than a rig of
-- 16.6 m + 5 m. 66 m apart: 28 m, a place to stop.
local NEAR, FAR = 56, 66

--- the two crossings D m apart, the vehicles of specs on them -> Traffic, its vehicles, the areas of crossing 1 and 2
local function chainWorld(specs, D, params)
    local g = twoCrossings(D or NEAR)
    local areas = AD.junctionAreas(g, { mode = "area" })
    local a1, a2 = areaAt(g, areas, 0, 0), areaAt(g, areas, 0, -(D or NEAR))
    local T, vs = world(g, specs, params)
    return T, vs, a1, a2
end

function TestJunctionChain:testTwoCrossingsAreTwoAreas()
    for _, D in ipairs({ NEAR, FAR }) do
        local g = twoCrossings(D)
        local areas = AD.junctionAreas(g, { mode = "area" })
        lu.assertEquals(#areas, 2, D)
        lu.assertNotIs(areaAt(g, areas, 0, 0), areaAt(g, areas, 0, -D))
    end
end

--- a place to stop beyond an area holds the whole vehicle + 5 m before the next area's line, or the area is chained
--- to the next one
function TestJunctionChain:testAPlaceToStopBetweenTwoAreasMustHoldTheWholeVehicle()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 30 } }, FAR)
    local r = vs[1]
    local P1, P2 = passage(r, a1), passage(r, a2)
    local need = r.front + r.back + 5
    lu.assertTrue(P2.stopS - P1.safeS >= need, string.format("%.1f m between", P2.stopS - P1.safeS))
    lu.assertTrue(P1.fits)
    local T2, vs2, b1, b2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 30 } }, NEAR)
    local Q1, Q2 = passage(vs2[1], b1), passage(vs2[1], b2)
    lu.assertTrue(Q2.stopS - Q1.safeS < need, string.format("%.1f m between", Q2.stopS - Q1.safeS))
    lu.assertFalse(Q1.fits)
    lu.assertTrue(Q2.fits, "beyond the second: the open road")
end

--- no place to stop between: it waits at the first line for a vehicle with priority at the second crossing (from
--- its right there), although the first crossing is free
function TestJunctionChain:testItWaitsAtTheFirstLineForTheSecondCrossing()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 0.3 },
                                       { from = "von Ost 2", to = "West 2", before = 5, speed = 5 } })
    local r, E = vs[1], vs[2]
    local P1 = passage(r, a1)
    local ok, who, full, last = Junctions.free(T, r, P1)
    lu.assertFalse(ok)
    lu.assertEquals(who, E.id)
    lu.assertIs(last, passage(r, a2), "the check went on to the second crossing")
    -- and Traffic holds it at the first line
    T:update(0.05)
    lu.assertEquals(P1.state, "wait")
    lu.assertEquals(r.yieldTo, E.id)
end

--- with a place to stop between, the second crossing is checked at its own line: the first does not wait for it
function TestJunctionChain:testWithAPlaceBetweenTheSecondIsCheckedAtItsOwnLine()
    local T, vs, a1 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 0.3 },
                                   { from = "von Ost 2", to = "West 2", before = 5, speed = 5 } }, FAR)
    local r = vs[1]
    local ok, _, _, last = Junctions.free(T, r, passage(r, a1))
    lu.assertTrue(ok)
    lu.assertIs(last, passage(r, a1))
end

--- still in the first area (its rear in it, committed there), with a place to stop before the second: the second's
--- line is checked already, not only once its rear has left the first (on the user's map, 2026-12-12: areas 50 and 21
--- are that close, G 17 came to area 21's line too fast to stop and went past G 15, waiting there 3 min)
function TestJunctionChain:testTheNextLineIsCheckedWhileItIsStillInTheAreaBefore()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", area = 2, before = 12, speed = 3 },
                                       { from = "von Ost 2", to = "West 2", before = 5, speed = 5 } }, FAR)
    local r, E = vs[1], vs[2]
    local P1, P2 = passage(r, a1), passage(r, a2)
    lu.assertTrue(P1.fits)
    r.pi, P1.state, P2.state = P1.index, "committed", "approach"
    checkAll(T)
    lu.assertEquals(P2.state, "wait", "it waits at the second line for E (from its right)")
    lu.assertEquals(r.yieldTo, E.id)
end

--- both free: it goes, and through both without stopping between: committed at the first and, chained, at the second
--- (the second's line is no place to wait: it would stand in the first; the others count it as committed there)
function TestJunctionChain:testWhenBothAreFreeItIsCommittedToBoth()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 0.1 } })
    local r = vs[1]
    local P1, P2 = passage(r, a1), passage(r, a2)
    lu.assertEquals(P1.state, "committed")
    lu.assertEquals(P1.chainTo, P2.index)
    lu.assertEquals(P2.state, "committed")
    lu.assertTrue(P2.chained)
end

--- the place to stop at the end of the chain: one standing just beyond the second crossing keeps it at the first line
function TestJunctionChain:testOneStandingBeyondTheSecondKeepsItAtTheFirst()
    local T, vs, a1 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 0.3 },
                                   { from = "von Süd 1", to = "Nord 2", area = 2, past = 18 } })
    local r, X = vs[1], vs[2]
    local ok, who, full = Junctions.free(T, r, passage(r, a1))
    lu.assertFalse(ok)
    lu.assertEquals(who, X.id)
    lu.assertTrue(full)
end

--- one standing between the two crossings (waiting at the second's line) keeps it at the first line
function TestJunctionChain:testOneWaitingAtTheSecondLineKeepsItAtTheFirst()
    local T, vs, a1 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 0.3 },
                                   { from = "von Süd 1", to = "Nord 2", area = 2, before = 0.3 } }, FAR)
    local r, X = vs[1], vs[2]
    lu.assertTrue(passage(r, a1).fits)
    local ok, who = Junctions.free(T, r, passage(r, a1))
    lu.assertFalse(ok)
    lu.assertEquals(who, X.id)
end

--- one that goes through the first crossing chained to the second counts at the second as going
function TestJunctionChain:testOneGoingThroughTheChainCountsAtTheSecond()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 20 },
                                       { from = "von Ost 2", to = "West 2", before = 1 } })
    local r, E = vs[1], vs[2]
    local P1, P2 = passage(r, a1), passage(r, a2)
    -- at the second crossing r comes from E's left: by the network E goes first
    P1.state, P1.chainTo, P2.state = "approach", nil, "approach"
    lu.assertFalse(Junctions.counts(T, E, E.passages[1], r, P2), "approaching the first: not yet")
    P1.state, P1.chainTo = "go", P2.index
    lu.assertTrue(Junctions.counts(T, E, E.passages[1], r, P2), "going through both")
end

---------------------------------------------------------------------------------------------------------------------
-- whoever has waited long gets priority (the user, 2026-12-10): one that has waited at its stop line longer than
-- longWait s (60) goes before the vehicles that have not entered yet; they yield to it as if it had the higher rank.
-- The one waiting longest first; whoever is inside (committed, going, on an approach with priority: the ring) still
-- counts, and so does one that cannot stop before its line any more.

TestJunctionLongWait = {}

--- S (from the south) has E (from the east, its right) before it by the network; S waited `waited` s at its line,
--- E comes along at 5 m/s, `before` m before its line
local function longWaitWorld(waited, before, specE)
    local g = crossing()
    local E = specE or { from = "von Ost", to = "West", before = before or 20, speed = 5 }
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.5 }, E })
    local S, O = vs[1], vs[2]
    local P, Q = S.passages[1], O.passages[1]
    P.state, P.waitFrom, P.waitTo = "wait", T.time - waited, nil
    if Q.state ~= "wait" then Q.state = "approach" end
    return T, S, P, O, Q
end

function TestJunctionLongWait:testTheThresholdIsSixtySecondsAParameter()
    lu.assertEquals(Junctions.DEFAULTS.longWait, 60)
    local T = Traffic.new({ junctions = { longWait = 30 } })
    lu.assertEquals(T.jparams.longWait, 30)
end

--- after a short wait the network's order holds: E (from S's right) counts for S, S (waiting) not for E
function TestJunctionLongWait:testAShortWaitChangesNothing()
    local T, S, P, E, Q = longWaitWorld(30)
    lu.assertTrue(Junctions.counts(T, S, P, E, Q), "E from S's right")
    lu.assertFalse(Junctions.counts(T, E, Q, S, P), "S waits at its line: no reason to wait")
end

--- after 60 s at its line S goes first: it counts for E, E (not entered yet) does not count for S
function TestJunctionLongWait:testOneWhoWaitedLongGoesBeforeOneArriving()
    local T, S, P, E, Q = longWaitWorld(61)
    lu.assertFalse(Junctions.counts(T, S, P, E, Q), "E yields to the long waiter")
    lu.assertTrue(Junctions.counts(T, E, Q, S, P), "the long waiter counts for E")
end

--- the long waiter is as good as in the box: one coming waits even when it would be through before the long waiter,
--- starting now, could reach it (on the user's map, 2026-12-12: G 15 waited 3 min with its line 30 m before its
--- area, each one coming was "through in time" and went)
function TestJunctionLongWait:testOneComingWaitsEvenIfItWouldBeThroughInTime()
    local T, S, P, E, Q = longWaitWorld(61, nil, { from = "von Ost", to = "West", before = 0.5, speed = 3 })
    Q.state = "approach"
    -- S stands 60 m before its line: far back from the crossing
    S.s = S.s - 60
    local box = AD.conflictBoxFast(Q.area, Q.path, P.path, S.hw + E.hw + T.params.mergeMargin)
    lu.assertTrue(Junctions.clearOf(T, E, Q, S, P, box), "E would be through before S could come")
    local ok, who = Junctions.free(T, E, Q)
    lu.assertFalse(ok, "it waits for the long waiter all the same")
    lu.assertEquals(who, S.id)
end

--- several have waited long: the one waiting longest goes first
function TestJunctionLongWait:testTheLongestWaiterGoesFirst()
    local T, S, P, E, Q = longWaitWorld(90, 1)
    Q.state, Q.waitFrom = "wait", T.time - 70
    lu.assertFalse(Junctions.counts(T, S, P, E, Q), "E waited 70 s, S 90 s: S first")
    lu.assertTrue(Junctions.counts(T, E, Q, S, P))
    Q.waitFrom = T.time - 120
    lu.assertTrue(Junctions.counts(T, S, P, E, Q), "E waited 120 s: E first")
    lu.assertFalse(Junctions.counts(T, E, Q, S, P))
end

--- whoever is inside keeps going: one committed, going, or on an approach with priority (the ring) still counts
function TestJunctionLongWait:testWhoeverIsInsideStillCounts()
    for _, st in ipairs({ "committed", "go", "priority" }) do
        local T, S, P, E, Q = longWaitWorld(61)
        Q.state = st
        lu.assertTrue(Junctions.counts(T, S, P, E, Q), st)
    end
end

--- one that cannot stop before its line any more comes anyway: it counts (rule D's safety)
function TestJunctionLongWait:testOneThatCannotStopAnyMoreStillCounts()
    local T, S, P, E, Q = longWaitWorld(61, 2)
    lu.assertTrue(Junctions.counts(T, S, P, E, Q), "5 m/s, 2 m before its line")
end

--- a long waiter that has no room beyond (it waits for the place to stop) keeps its priority over those that have not
--- waited long (else they fill its place again and again or pass it as soon as it waits for room a moment: on the
--- user's map, 2026-12-12, G 15 and G 43 waited 3-5 min), not over another long waiter: one standing in its place may
--- be waiting for that one (a circle)
function TestJunctionLongWait:testALongWaiterWithoutRoomHasNoPriorityOverAnotherLongWaiter()
    local T, S, P, E, Q = longWaitWorld(61)
    P.full = true
    lu.assertFalse(Junctions.counts(T, S, P, E, Q), "E has not waited long: it yields")
    lu.assertTrue(Junctions.counts(T, E, Q, S, P))
    local T2, S2, P2, E2, Q2 = longWaitWorld(90, 1)
    P2.full = true
    Q2.state, Q2.waitFrom = "wait", T2.time - 70
    lu.assertTrue(Junctions.counts(T2, S2, P2, E2, Q2), "E waited long too: S (90 s, but no room) does not go first")
    lu.assertFalse(Junctions.counts(T2, E2, Q2, S2, P2))
end

--- on a road with priority (no stop line; here the road before a yard path) one coming along stops where its line
--- would be when one on the yard path has waited long, and lets it go; then it goes on with priority again
function TestJunctionLongWait:testOneOnARoadWithPriorityYieldsToALongWaiter()
    for _, waited in ipairs({ 30, 61 }) do
        local g = ADBuild.yard()
        AD.prepare(g)
        local T, vs = world(g, { { from = "Hof", to = "Straße Ende", before = 0.5 },
                                 { from = "Straße Anfang", to = "Straße Ende", before = 25, speed = 5 } })
        local Y, R = vs[1], vs[2]
        local P, Q = Y.passages[1], R.passages[1]
        lu.assertNil(Q.stopS, "the road has no line")
        P.state, P.waitFrom, P.waitTo = "wait", T.time - waited, nil
        checkAll(T)
        if waited < 60 then
            lu.assertEquals(Q.state, "priority", "after 30 s nothing changes")
            lu.assertEquals(P.state, "wait")
        else
            lu.assertEquals(Q.state, "wait", "the road yields")
            lu.assertEquals(R.yieldTo, Y.id)
            lu.assertTrue(Q.yieldS < Q.entryS and Q.yieldS > R.s + R.front, "its line before the area")
            checkAll(T)
            lu.assertTrue(P.state == "go" or P.state == "committed", "the long waiter goes: " .. P.state)
            lu.assertEquals(Q.state, "wait", "the road waits until it is through")
        end
    end
end

--- the ring never yields: one in the ring passing an entry where one has waited long goes on
function TestJunctionLongWait:testTheRingDoesNotYield()
    local g = AD.load(LAB .. "/networks/roundabout.xml")
    AD.prepare(g)
    -- the routes of l3-1-kreisverkehr: one going round past another's entry
    local routes = { { 85, 155 }, { 82, 194 }, { 127, 197 }, { 124, 68 }, { 169, 71 }, { 166, 110 }, { 211, 113 },
                     { 208, 152 } }
    local specs = {}
    for _, rt in ipairs(routes) do specs[#specs + 1] = { from = rt[1], to = rt[2], at = 0 } end
    local _, all = world(g, specs)
    local found
    for a = 1, #all do
        for k, P in ipairs(all[a].passages) do
            if P.ring then
                for b = 1, #all do
                    local Q = all[b].passages[1]
                    if b ~= a and Q.area == P.area and Q.stopS then found = { a, k, b } end
                end
            end
        end
    end
    lu.assertNotNil(found, "one in the ring passing another's entry")
    local a, k, b = found[1], found[2], found[3]
    local T, vs = world(g, { { from = routes[a][1], to = routes[a][2], area = k, before = 25, speed = 0.5 },
                             { from = routes[b][1], to = routes[b][2], before = 0.5 } })
    local R, E = vs[1], vs[2]
    local P, Q = R.passages[k], E.passages[1]
    lu.assertTrue(P.ring)
    Q.state, Q.waitFrom = "wait", T.time - 61
    checkAll(T)
    checkAll(T)
    lu.assertEquals(P.state, "priority", "the ring goes on")
    lu.assertNotEquals(R.yieldTo, E.id)
end

--- in the frames: S, waiting 61 s, goes; E stops at its line and waits for it. After 30 s S would still wait for E.
function TestJunctionLongWait:testTheLongWaiterGoesAndTheOtherWaitsAtItsLine()
    local T, S, P, E, Q = longWaitWorld(30, 15)
    checkAll(T)
    lu.assertEquals(P.state, "wait", "after 30 s: S still waits")
    lu.assertEquals(S.yieldTo, E.id)
    local T2, S2, P2, E2, Q2 = longWaitWorld(61, 15)
    checkAll(T2)
    lu.assertTrue(P2.state == "go" or P2.state == "committed", "after 61 s: S goes, " .. P2.state)
    lu.assertTrue(P2.longWait, "noted in the log: it went by its long wait")
    checkAll(T2)
    lu.assertEquals(Q2.state, "wait", "E waits at its line")
    lu.assertEquals(E2.yieldTo, S2.id)
end

--- the long waiter waits for one coming with priority until that one has seen it: that is no reason for the one
--- coming to go first (on the user's map, 2026-12-12: G 15 waited 3 min at (823, -1263), each one coming saw it
--- waiting for itself and went)
function TestJunctionLongWait:testALongWaiterWaitingForOneComingIsStillAReasonForIt()
    local T, S, P, E, Q = longWaitWorld(61)
    S.yieldTo = E.id
    local ok, who = Junctions.free(T, E, Q)
    lu.assertFalse(ok)
    lu.assertEquals(who, S.id)
end

--- one going through an area chained to the long waiter's (decided at its line before), but not past that line yet:
--- it can still stop there, so it yields; once committed it comes
function TestJunctionLongWait:testOneGoingChainedThatCanStillStopYields()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 25, speed = 5 },
                                       { from = "von Ost 2", to = "West 2", before = 0.5 } })
    local r, E = vs[1], vs[2]
    local P1, P2 = passage(r, a1), passage(r, a2)
    local QE = E.passages[1]
    QE.state, QE.waitFrom = "wait", T.time - 61
    P1.state, P1.chainTo, P2.state = "go", P2.index, "approach"
    lu.assertFalse(Junctions.counts(T, E, QE, r, P2), "it can stop at its first line: it yields")
    P1.state = "committed"
    lu.assertTrue(Junctions.counts(T, E, QE, r, P2), "committed: it comes")
end

--- one coming out of the area before (committed there, not chained: a place to stop between) can still stop at its
--- own line here: it yields, though it has the higher rank (on the user's map, 2026-12-12: G 1 out of area 50 went on past G 15, waiting long at
--- area 21, as if it could not stop any more)
function TestJunctionLongWait:testOneOutOfTheAreaBeforeYieldsAtItsOwnLine()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", area = 2, before = 20, speed = 5 },
                                       { from = "von West 2", to = "Ost 2", before = 0.5 } }, FAR)
    local r, E = vs[1], vs[2]
    local P1, P2 = passage(r, a1), passage(r, a2)
    lu.assertTrue(P1.fits)
    -- (its rear still in the first area: that passage is its current one, committed)
    r.pi, P1.state, P2.state = P1.index, "committed", "approach"
    local QE = E.passages[1]
    QE.state, QE.waitFrom = "wait", T.time - 61
    lu.assertTrue(r.s + r.front < P2.stopS - 10, "20 m before its line")
    lu.assertFalse(Junctions.counts(T, E, QE, r, P2), "it can stop at its line at the second crossing")
end

--- chained areas: one waiting long at the first line for the second crossing has priority at the second one too
function TestJunctionLongWait:testItHasPriorityAtTheChainedAreaToo()
    local T, vs, a1, a2 = chainWorld({ { from = "von Süd 1", to = "Nord 2", before = 0.3 },
                                       { from = "von Ost 2", to = "West 2", before = 20, speed = 5 } })
    local r, E = vs[1], vs[2]
    local P1, P2 = passage(r, a1), passage(r, a2)
    lu.assertFalse(P1.fits)
    P1.state, P1.waitFrom, P1.chainTo = "wait", T.time - 61, nil
    P2.state = "approach"
    E.passages[1].state = "approach"
    lu.assertTrue(Junctions.counts(T, E, E.passages[1], r, P2), "the long waiter counts at the second crossing")
    lu.assertFalse(Junctions.counts(T, r, P2, E, E.passages[1]), "E yields to it there")
    P1.waitFrom = T.time - 30
    lu.assertFalse(Junctions.counts(T, E, E.passages[1], r, P2), "after 30 s not yet")
end

---------------------------------------------------------------------------------------------------------------------
-- a route that starts inside a junction area (a marker in it: on the user's map Feld 6, inside the area at x 661..712
-- on the road z -1260; a rig leaving it pulled out in front of one on the road and touched it)

TestJunctionStartInside = {}

function TestJunctionStartInside:testItWaitsWhereItStandsUntilTheAreaIsFree()
    local g = crossing()
    -- a marker on the south arm's split, inside the crossing's area
    g.markers[#g.markers + 1] = { id = g.arm.S.split.id, name = "Mitte Süd", group = "All" }
    local T, vs = world(g, { { from = "Mitte Süd", to = "Nord", at = 0 },
                             { from = "von Ost", to = "West", before = 5, speed = 5 } })
    local S, E = vs[1], vs[2]
    local P = S.passages[1]
    lu.assertNotNil(P, "a passage through the area it starts in")
    lu.assertTrue(P.startsInside)
    lu.assertTrue(math.abs(P.stopS - (S.s + S.front)) < 0.5, "its line where its front is")
    checkAll(T)
    lu.assertEquals(P.state, "wait")
    lu.assertEquals(S.yieldTo, E.id)
end

--- one standing where it started, at a marker inside the area or past its line (its line is where its front is): its
--- front nearer to the others' lanes than rule A's gap. One coming along a lane through that gap waits at its own
--- line for it, as for one inside the area; then the one standing goes first (the user's map, 2026-12-11: G 14 stood
--- at its marker beside the road at (782, 1135), past its line, G 49 passed 0.88 m from its front, rule A asks 5 m)
function TestJunctionStartInside:testOneComingThroughTheFrontGapOfOneStandingWhereItStartedWaitsForIt()
    local g = crossing()
    -- a marker on the south arm's split, 12 m from the centre: the front of one standing there 0.7 m from the lane
    -- going east (z = 2), 4.7 m from the one going west
    g.markers[#g.markers + 1] = { id = g.arm.S.split.id, name = "Mitte Süd", group = "All" }
    local T, vs = world(g, { { from = "Mitte Süd", to = "Nord", at = 0 },
                             { from = "von Ost", to = "West", before = 8, speed = 5 },
                             { from = "von West", to = "Ost", before = 20, speed = 5 } })
    local S, E, W = vs[1], vs[2], vs[3]
    local P, QE, QW = S.passages[1], E.passages[1], W.passages[1]
    lu.assertTrue(P.startsInside)
    lu.assertTrue(Junctions.inFrontGap(T, W, QW, S, P), "W's way through S's front gap")
    lu.assertFalse(Junctions.inFrontGap(T, E, QE, S, P), "E's way 4.7 m from it")
    checkAll(T)
    lu.assertEquals(P.state, "wait", "S waits for E (from its right)")
    lu.assertEquals(S.yieldTo, E.id)
    lu.assertEquals(QW.state, "wait", "W waits at its line for S, although S waits itself")
    lu.assertEquals(W.yieldTo, S.id)
end

--- one standing at its line (the line keeps rule A's gap to the others' lanes) is no reason to wait, as before
function TestJunctionStartInside:testOneStandingAtItsLineIsNoReasonToWait()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 0.3 },
                             { from = "von Ost", to = "West", before = 20, speed = 5 } })
    local S, E = vs[1], vs[2]
    S.passages[1].state, S.passages[1].waitFrom = "wait", T.time
    checkAll(T)
    lu.assertNotEquals(E.passages[1].state, "wait")
    lu.assertNotEquals(E.yieldTo, S.id)
end

---------------------------------------------------------------------------------------------------------------------
-- the stop line on the vehicle's own course: AutoDrive's line is where the area's stop line lies, but a course that
-- leaves AutoDrive's line (a corner rounded at the start beside a marker, a corner cut) may bring its corridor nearer
-- to another lane. Where rule A's gap from its front at the line to the others' lanes (their paths through the area
-- and up to 30 m before it, their trailers' traces) does not fit on its own course, its line is moved back until it
-- does (the user's map, 2026-12-11: G 27 waited at its line at (1394, -1508), the lane of G 34 was 4.1 m ahead of its
-- front on its course; at 1.1 m/s, 5.74 m < 6.36 m)

TestJunctionOwnLine = {}

function TestJunctionOwnLine:testALineTooNearAnotherLaneOnItsCourseIsMovedBack()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 15 } })
    local S = vs[1]
    local P = S.passages[1]
    -- the crossing lane (2 m west of the centre) is reached by a rig's corridor and another's body (3.6 m) 6.5 m into
    -- the area; the line as if it were 4 m into the area: its front there 2.5 m from it
    P.stopS, P.seen, P.ownLine = P.entryS + 4, nil, nil
    checkAll(T)
    lu.assertTrue(P.ownLine, "worked out on its own course")
    lu.assertTrue(P.stopS <= P.entryS + 1.6, string.format("moved back to %.2f (entry %.2f)", P.stopS, P.entryS))
    lu.assertTrue(P.stopS >= P.entryS - 0.5, string.format("not farther than needed: %.2f", P.stopS))
end

function TestJunctionOwnLine:testALineThatKeepsTheGapStays()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = 15 } })
    local P = vs[1].passages[1]
    local line = P.stopS
    P.seen, P.ownLine = nil, nil
    checkAll(T)
    lu.assertTrue(P.ownLine)
    lu.assertTrue(math.abs(P.stopS - line) < 0.6, string.format("%.2f vs %.2f", P.stopS, line))
end

--- a route that starts between an approach's stop line and the area (a marker there; on the user's map at x 1676..1690,
--- z -1677: a rig leaving it went without a check and touched one on the road): its line where its front is
function TestJunctionStartInside:testOneStartingPastItsLineWaitsWhereItStands()
    local g = crossing()
    local T, vs = world(g, { { from = "von Süd", to = "Nord", before = -1 },
                             { from = "von Ost", to = "West", before = 5, speed = 5 } })
    local S, E = vs[1], vs[2]
    local P = S.passages[1]
    lu.assertTrue(math.abs(P.stopS - (S.s + S.front)) < 0.5, "its line where its front is")
    T:update(0.05)
    lu.assertEquals(P.state, "wait")
    lu.assertEquals(S.yieldTo, E.id)
end
