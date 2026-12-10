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
    T:update(0.05)
    lu.assertEquals(P.state, "wait")
    lu.assertEquals(S.yieldTo, E.id)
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
