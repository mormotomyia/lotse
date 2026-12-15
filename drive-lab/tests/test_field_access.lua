--[[
Where a field and the road network meet (features/silo_by_road.feature): network.FieldAccess finds the place, the gate and
the track between the two; the track becomes part of the network, so its junction rules hold where it meets the road.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local ADBuild = require("network.ADBuild")
local FieldAccess = require("network.FieldAccess")
local Round = require("team.Round")
local Rows = require("team.Rows")
local RouteCourse = require("drive.RouteCourse")
local Vehicles = require("sim.Vehicles")

local function rig() return Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }) end
local function distance(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

TestRoundByRoad = {}

local EDGE = { x0 = -71, x1 = 26, z0 = -26, z1 = 226 }
local GATE = { x = -20, z = 226, yaw = 0, road = 24 }
local BLOCK = { x0 = -45, x1 = 0, z0 = 0, z1 = 200 }

function TestRoundByRoad:testOffTheFieldToWhereTheRoadBegins()
    local points = Round.off(rig(), { edge = EDGE, gate = GATE, standing = BLOCK, from = { x = 8, z = 150, yaw = 0 }, place = 2 })
    local e, b = points[#points], points[#points - 4]
    lu.assertAlmostEquals(e.x, -20 - 3.5, 0.01)            -- (on the right)
    lu.assertAlmostEquals(e.z, 226 + 24, 0.01)
    lu.assertAlmostEquals(b.x, e.x, 0.01)                  -- (straight)
end

function TestRoundByRoad:testBackFromWhereItWaits()
    local to = { x = 8, z = 60, yaw = 0 }
    local points = Round.back(rig(), { edge = EDGE, gate = GATE, standing = BLOCK, to = to, place = 2 })
    local w = Round.waits(GATE)
    lu.assertAlmostEquals(w.yaw, math.pi, 1e-9)
    lu.assertTrue(distance(points[1], w) < 0.01)
    lu.assertTrue(distance(points[#points], to) < 0.01)
end

--- one that drives on by road does not stay at the end of its way off the field
function TestRoundByRoad:testWhoHasDrivenOnIsInNobodysWay()
    local q = { edge = EDGE, gate = GATE, standing = BLOCK, to = { x = 8, z = 60, yaw = 0 } }
    local _, _, _, trace = Round.back(rig(), q)
    local there = { trace[1], trace[1] }
    q.others = { { trace = there, at = 60 } }
    local stays, met = Round.back(rig(), q)
    lu.assertNil(stays)
    lu.assertTrue(met)
    q.others[1].drivesOn = true
    lu.assertNotNil(Round.back(rig(), q))
end

---------------------------------------------------------------------------------------------------------------------

local R = RouteCourse.minRadius(rig())
local FIELD = { pattern = "spiral", across = 120, length = 130, width = 7.5, headland = 22.5, strip = 4 }
local E = Rows.edge(FIELD)
local BACK = 15                 -- m from a rig's point on its way to its rear end

--- a two-way road `off` m beyond the field's far edge, both ways round to a silo beside it
local function besideARoad(off)
    local b = ADBuild.graph()
    local function lane(points)
        local first = b.add(points[1][1], points[1][2], 2)
        local pts = {}
        for i = 2, #points do
            for _, p in ipairs(ADBuild.line(points[i - 1][1], points[i - 1][2], points[i][1], points[i][2], 10)) do pts[#pts + 1] = p end
        end
        return first, b.chain(first, pts, 2)
    end
    local z = E.z1 + off
    -- (seen from the field: on the near lane one drives to the right, towards -x)
    local _, w = lane({ { 300, z }, { -300, z } })
    lane({ { -300, z + 3.5 }, { 300, z + 3.5 } })
    local e
    for _, n in ipairs(b.nodes) do if n.x == -160 and n.z == z + 3.5 then e = n end end
    b.chain(w, ADBuild.arc(-300, z + 30, 30, -math.pi / 2, -3 * math.pi / 2, 3), 2)
    local silo = b.chain(b.nodes[#b.nodes], ADBuild.line(-300, z + 60, -280, z + 60, 5), 2)
    b.marker(silo, "Silo")
    b.chain(b.chain(silo, ADBuild.line(-280, z + 60, -250, z + 60, 5), 2), ADBuild.line(-250, z + 60, -160, z + 3.5, 10), 2, e)
    return b.plain(), silo.id
end

local function query(silo, more)
    local q = { edge = E, silo = silo, radius = R, back = BACK }
    for k, v in pairs(more or {}) do q[k] = v end
    return q
end

TestFieldAccess = {}

--- the gate in the side by the road, the track from its straight piece onto the near lane and in from the far one
function TestFieldAccess:testAGateAndATrackToTheRoad()
    local g, silo = besideARoad(45)
    local a = assert(FieldAccess.find(g, query(silo)))
    lu.assertEquals(a.gate.z, E.z1)
    lu.assertEquals(a.gate.yaw, 0)
    lu.assertTrue(a.gate.road >= 19)
    local out, back = a.out.points, a.back.points
    lu.assertTrue(distance(out[1], Round.yard(a.gate)) < 0.01)
    lu.assertTrue(distance(out[#out], g.byId[a.out.node]) < 0.01)
    lu.assertTrue(distance(back[#back], Round.waits(a.gate)) < 0.01)
    lu.assertTrue(distance(back[1], g.byId[a.back.node]) < 0.01)
    lu.assertAlmostEquals(g.byId[a.out.node].z, E.z1 + 45, 0.01)           -- (the near lane leads to the silo)
    lu.assertAlmostEquals(g.byId[a.back.node].z, E.z1 + 48.5, 0.01)        -- (the far one comes from it)
end

--- no bend of the track is tighter than the rig can drive
function TestFieldAccess:testTheRigCanDriveTheTrack()
    local g, silo = besideARoad(45)
    local a = assert(FieldAccess.find(g, query(silo)))
    local j = FieldAccess.join(g, a)
    for name, ends in pairs({ out = { a.out.first, silo }, back = { silo, a.back.last } }) do
        local route = assert(AD.findRoute(j, ends[1], ends[2]), name)
        local built = RouteCourse.build(j, route.nodes, { minRadius = R })
        for _, c in ipairs(built.cuts) do
            if c.z < E.z1 + 50 and c.x > -290 then
                lu.assertTrue(c.drivable and c.cut < 1, string.format("%s: at %.0f %.0f cut %.1f m", name, c.x, c.z, c.cut))
            end
        end
    end
end

--- turning onto the near lane its front stays out of the oncoming one's way: 3.3 m beside it, as on the map's roads, where
--- what does not face it squarely (14 deg) has to keep half a metre more (traffic.Traffic)
function TestFieldAccess:testItsFrontStaysOnItsLane()
    local g, silo = besideARoad(45)
    local a = assert(FieldAccess.find(g, query(silo)))
    local j = FieldAccess.join(g, a)
    local built = RouteCourse.build(j, assert(AD.findRoute(j, a.out.first, silo)).nodes, { minRadius = R })
    local course = require("drive.Course").new(built.sections)
    local G, v = a.gate, nil
    local p = course.sections[1].points[1]
    v = Vehicles.rig({ x = p.x, z = p.z, yaw = G.yaw }, { tractor = "fendt1050", trailer = "cargos750" })
    local d = require("drive.Driver").new(v, course, { speed = 11, lateralAcceleration = 1, strictJoint = true })
    local lane, worst = g.byId[a.out.node].z, -math.huge
    for _ = 1, 600 do
        v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() }))
        if v.x < a.gate.x - 60 then break end
        for _, b in ipairs(v:outline()) do
            local against = math.abs(math.sin(b.yaw - math.pi / 2)) < math.sin(math.rad(14))
            local margin = against and 0 or 0.5
            for _, side in ipairs({ 1, -1 }) do
                worst = math.max(worst, b.z + math.cos(b.yaw) * b.front - math.sin(b.yaw) * side * b.width / 2 + margin)
            end
        end
    end
    lu.assertTrue(worst > lane, "it came onto the lane")
    lu.assertTrue(worst < lane + 3.3 - 1.45, string.format("%.2f m beyond the middle of its lane", worst - lane))
end

--- one that waits for its crew stands off the road with all of it
function TestFieldAccess:testRoomToWaitOffTheRoad()
    local g, silo = besideARoad(45)
    local a = assert(FieldAccess.find(g, query(silo)))
    local left, points = BACK, a.back.points
    for i = #points, 2, -1 do
        if left <= 0 then break end
        lu.assertTrue(points[i].z < E.z1 + 45 - 3.5, "its rear at " .. points[i].z - E.z1)
        left = left - distance(points[i], points[i - 1])
    end
    -- (a road too close for that: it says so)
    local near, silo2 = besideARoad(12)
    local none, why = FieldAccess.find(near, query(silo2, { gate = { x = -20, z = E.z1, yaw = 0 } }))
    lu.assertNil(none)
    lu.assertStrContains(why, "track")
end

function TestFieldAccess:testTheGateTheUserHas()
    local g, silo = besideARoad(45)
    local a = assert(FieldAccess.find(g, query(silo, { gate = { x = -20, z = E.z1, yaw = 0, width = 14 } })))
    lu.assertEquals({ a.gate.x, a.gate.z, a.gate.width }, { -20, E.z1, 14 })
    lu.assertNil((FieldAccess.find(g, query(silo, { gate = { x = -20, z = E.z0, yaw = math.pi } }))))
end

function TestFieldAccess:testNoRoadNoWay()
    local g, silo = besideARoad(400)
    local a, why = FieldAccess.find(g, query(silo))
    lu.assertNil(a)
    lu.assertStrContains(why, "no road")
    -- a silo nobody gets to
    local g2 = besideARoad(45)
    local lost = { id = #g2.nodes + 1, x = 900, y = 0, z = 900, out = {}, incoming = {}, flags = 0 }
    g2.nodes[lost.id], g2.byId[lost.id] = lost, lost
    a, why = FieldAccess.find(g2, query(lost.id))
    lu.assertNil(a)
    lu.assertStrContains(why, "silo")
end

--- the track is a recorded one in the network, where it meets the road there is a junction, and the road goes first
function TestFieldAccess:testTheRoadGoesBeforeTheTrack()
    local g, silo = besideARoad(45)
    local nodes, outs = #g.nodes, {}
    for i, n in ipairs(g.nodes) do outs[i] = #n.out end
    local a = assert(FieldAccess.find(g, query(silo)))
    local j = FieldAccess.join(g, a)
    lu.assertEquals(#g.nodes, nodes)                     -- (the network given stays as it is)
    for i, n in ipairs(g.nodes) do lu.assertEquals(#n.out, outs[i]) end
    for i, n in ipairs(j.nodes) do lu.assertEquals(n.id, i) end
    local areas = AD.junctionAreas(j, { mode = "area" })
    local area = areas.byNode[a.out.node]
    lu.assertNotNil(area)
    local track, road
    for _, ap in ipairs(area.approaches) do
        if ap.edge[1] > nodes then track = ap elseif ap.entry == a.out.node or ap.rank == 2 then road = ap end
    end
    lu.assertNotNil(track)
    lu.assertNotNil(track.stop)
    lu.assertTrue(track.rank < road.rank)
end

--- a field anywhere on the map, at any angle: the network seen from it
function TestFieldAccess:testAFieldAtAnAngle()
    local g, silo = besideARoad(45)
    local straight = assert(FieldAccess.find(g, query(silo)))
    -- the same place somewhere else on the map, turned by 35 deg
    local at = { x = 700, z = -300, yaw = math.rad(35) }
    local map = { nodes = {}, byId = {}, markers = g.markers }
    local s, c = math.sin(at.yaw), math.cos(at.yaw)
    for i, n in ipairs(g.nodes) do
        local m = { id = n.id, x = at.x + n.x * c + n.z * s, y = 0, z = at.z - n.x * s + n.z * c, out = n.out, incoming = n.incoming,
                    flags = n.flags }
        map.nodes[i], map.byId[n.id] = m, m
    end
    local seen = FieldAccess.inFrame(map, at)
    for i, n in ipairs(g.nodes) do lu.assertTrue(distance(n, seen.nodes[i]) < 1e-6) end
    local a = assert(FieldAccess.find(seen, query(silo)))
    lu.assertEquals(a.out.node, straight.out.node)
    lu.assertEquals(a.back.node, straight.back.node)
end

--- of a whole map only what lies near the ways to the silo and back: the ways are the same, the rest is not worked out
function TestFieldAccess:testOnlyWhatLiesNearTheWays()
    local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
    local g = AD.parse(f:read("*a"))
    f:close()
    local from, to = g.nodes[1], AD.markerByName(g, "Silage-1").id
    for _, n in ipairs(g.nodes) do
        -- (some 600 m from the silo)
        if math.abs(distance(n, g.byId[to]) - 600) < 5 and AD.findRoute(g, n.id, to) and AD.findRoute(g, to, n.id) then from = n break end
    end
    local near = FieldAccess.near(g, { { from.id, to }, { to, from.id } }, 150)
    lu.assertTrue(#near.nodes > 100 and #near.nodes < #g.nodes / 2, #near.nodes)
    for _, way in ipairs({ { from.id, to }, { to, from.id } }) do
        lu.assertEquals(AD.findRoute(near, way[1], way[2]).nodes, AD.findRoute(g, way[1], way[2]).nodes)
    end
    for _, n in ipairs(near.nodes) do
        for _, list in ipairs({ n.out, n.incoming }) do for _, id in ipairs(list) do lu.assertNotNil(near.byId[id]) end end
    end
    -- its junctions near the ways are those of the whole network
    local all, some = AD.junctionAreas(g, { mode = "area" }), AD.junctionAreas(near, { mode = "area" })
    lu.assertTrue(#some > 3 and #some < #all, #some .. " of " .. #all)
    for _, id in ipairs(AD.findRoute(g, from.id, to).nodes) do
        lu.assertEquals(some.byNode[id] ~= nil, all.byNode[id] ~= nil, "node " .. id)
    end
    lu.assertNil(FieldAccess.near(g, { { from.id, -1 } }, 150))
end
