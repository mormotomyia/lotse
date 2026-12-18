--[[
The network editor (network.ADEdit): drawing roads into an AutoDrive network, connecting them, editing nodes and
links, repairing tight corners, saving with AutoDrive's dense ids.

Coordinates as the game's: x east, z south. Facing +z, the left is +x, so on a road drawn along +z the lane driving
with the drawing (right-hand traffic) lies at -x and the one driving against it at +x.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local ADCheck = require("network.ADCheck")
local ADEdit = require("network.ADEdit")

local SNAPSHOT = LAB .. "/tests/data/savegame3_ad.xml"

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

---------------------------------------------------------------------------------------------------------------------
-- building networks (as XML, read by ADNetwork: the editor works on what AutoDrive's file gives)
---------------------------------------------------------------------------------------------------------------------

local Net = {}
Net.__index = Net

local function net()
    return setmetatable({ nodes = {}, markers = {}, nextId = 1 }, Net)
end

function Net:node(x, z, flags)
    local id = self.nextId
    self.nextId = id + 1
    self.nodes[id] = { id = id, x = x, z = z, out = {}, incoming = {}, flags = flags or 0 }
    return id
end

--- a -> b one way
function Net:link(a, b)
    table.insert(self.nodes[a].out, b)
    table.insert(self.nodes[b].incoming, a)
end

--- a <-> b both ways (a dual road)
function Net:dual(a, b)
    self:link(a, b)
    self:link(b, a)
end

--- nodes at the points, linked one way in order; ids
function Net:lane(points, flags)
    local ids = {}
    for i, p in ipairs(points) do
        ids[i] = self:node(p[1], p[2], flags)
        if i > 1 then self:link(ids[i - 1], ids[i]) end
    end
    return ids
end

function Net:marker(id, name)
    self.markers[#self.markers + 1] = { id = id, name = name }
end

function Net:xml()
    local idT, xT, yT, zT, oT, iT, fT = {}, {}, {}, {}, {}, {}, {}
    for id = 1, self.nextId - 1 do
        local n = self.nodes[id]
        idT[id], xT[id], yT[id], zT[id] = id, string.format("%.3f", n.x), "5.000", string.format("%.3f", n.z)
        oT[id] = #n.out > 0 and table.concat(n.out, ",") or "-1"
        iT[id] = #n.incoming > 0 and table.concat(n.incoming, ",") or "-1"
        fT[id] = tostring(n.flags)
    end
    local mm = {}
    for i, m in ipairs(self.markers) do
        mm[i] = string.format("<mm%d><id>%d.000000</id><name>%s</name><group>All</group></mm%d>", i, m.id, m.name, i)
    end
    return "<AutoDrive><version>3.0.1.4</version><MapName>Edit</MapName><someSetting>7.000000</someSetting><waypoints><id>"
            .. table.concat(idT, ",") .. "</id><x>"
            .. table.concat(xT, ",") .. "</x><y>" .. table.concat(yT, ",") .. "</y><z>" .. table.concat(zT, ",")
            .. "</z><out>" .. table.concat(oT, ";") .. "</out><incoming>" .. table.concat(iT, ";")
            .. "</incoming><flags>" .. table.concat(fT, ",") .. "</flags></waypoints><mapmarker>"
            .. table.concat(mm) .. "</mapmarker></AutoDrive>"
end

--- the network as the editor gets it: a copy of the loaded graph
function Net:graph()
    return ADEdit.copy(AD.parse(self:xml()))
end

--- points along a straight from (x, z) towards (x2, z2) every ds m (both ends included)
local function line(x, z, x2, z2, ds)
    local len = math.sqrt((x2 - x) ^ 2 + (z2 - z) ^ 2)
    local n = math.max(1, math.floor(len / ds + 0.5))
    local pts = {}
    for i = 0, n do pts[#pts + 1] = { x + (x2 - x) * i / n, z + (z2 - z) * i / n } end
    return pts
end

--- a straight anchor (no handles)
local function A(x, z)
    return { x = x, z = z, ix = x, iz = z, ox = x, oz = z }
end

--- an anchor with handles: the out handle at (ox, oz), the in handle mirrored
local function H(x, z, ox, oz)
    return { x = x, z = z, ix = 2 * x - ox, iz = 2 * z - oz, ox = ox, oz = oz }
end

local function dist(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

local function has(list, v)
    for _, x in ipairs(list) do if x == v then return true end end
    return false
end

--- the nodes of a lane (ids) as positions
local function positions(g, ids)
    local out = {}
    for i, id in ipairs(ids) do out[i] = g.byId[id] end
    return out
end

--- the radius of the circle through three nodes
local function circumradius(a, b, c)
    local abx, abz, acx, acz = b.x - a.x, b.z - a.z, c.x - a.x, c.z - a.z
    local cross = abx * acz - abz * acx
    if math.abs(cross) < 1e-9 then return math.huge end
    return dist(b, c) * dist(a, c) * dist(a, b) / (2 * math.abs(cross))
end

local GEOMETRY = { radius = true, kink = true, zigzag = true, spacing = true, laneGap = true, speed = true }

--- the findings (errors and warnings) that involve any of the ids; geometryOnly: not reach (a road's free end is a
--- dead end) nor strays
local function findingsOn(r, ids, geometryOnly)
    local set = {}
    for _, id in ipairs(ids) do set[id] = true end
    local out = {}
    for _, f in ipairs(r.findings) do
        if f.severity ~= "info" and (not geometryOnly or GEOMETRY[f.kind]) then
            for _, id in ipairs(f.nodes) do
                if set[id] then out[#out + 1] = f; break end
            end
        end
    end
    return out
end

local function texts(list)
    local t = {}
    for i, f in ipairs(list) do t[i] = f.kind .. ": " .. (f.text or "") .. " @" .. (f.nodes and f.nodes[1] or "") end
    return table.concat(t, " | ")
end

--- a re-read graph: the edited one saved (dense ids) and loaded again, as AutoDrive would get it
local function reload(g)
    return AD.load(AD.save(ADEdit.compacted(g)))
end

---------------------------------------------------------------------------------------------------------------------
-- nodes, links, markers
---------------------------------------------------------------------------------------------------------------------

TestEditBasics = {}

function TestEditBasics:testTheCopyIsItsOwn()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 10 } })
    local orig = AD.parse(n:xml())
    local g = ADEdit.copy(orig)
    ADEdit.moveNode(g, ids[1], 5, 5)
    ADEdit.unlink(g, ids[1], ids[2])
    lu.assertEquals(orig.byId[ids[1]].x, 0)
    lu.assertEquals(orig.byId[ids[1]].out, { ids[2] })
end

function TestEditBasics:testNewNodesGetIdsAfterTheLargestNeverReused()
    local n = net()
    n:lane({ { 0, 0 }, { 0, 10 }, { 0, 20 } })
    local g = n:graph()
    local a = ADEdit.addNode(g, 1, 1, 0)
    lu.assertEquals(a, 4)
    ADEdit.deleteNodes(g, { a })
    lu.assertEquals(ADEdit.addNode(g, 2, 2, 0), 5)
    lu.assertEquals(g.byId[5].y, -1, "a new node goes onto the terrain when AutoDrive loads it (y = -1)")
end

function TestEditBasics:testLinkKindsAsAutoDriveStoresThem()
    local n = net()
    local a, b, c, d = n:node(0, 0), n:node(10, 0), n:node(20, 0), n:node(30, 0)
    local g = n:graph()
    ADEdit.link(g, a, b, "one")
    ADEdit.link(g, b, c, "dual")
    ADEdit.link(g, c, d, "reverse")
    lu.assertEquals(AD.edgeKind(g, a, b), "one")
    lu.assertNil(AD.edgeKind(g, b, a))
    lu.assertEquals(AD.edgeKind(g, b, c), "dual")
    lu.assertEquals(AD.edgeKind(g, c, b), "dual")
    lu.assertEquals(AD.edgeKind(g, c, d), "reverse")
end

function TestEditBasics:testEdgeKindChanges()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 10 } })
    local a, b = ids[1], ids[2]
    local g = n:graph()
    ADEdit.setEdgeKind(g, a, b, "dual")
    lu.assertEquals(AD.edgeKind(g, a, b), "dual")
    ADEdit.setEdgeKind(g, b, a, "one")
    lu.assertEquals(AD.edgeKind(g, b, a), "one")
    lu.assertNil(AD.edgeKind(g, a, b))
    ADEdit.setEdgeKind(g, a, b, "reverse")
    lu.assertEquals(AD.edgeKind(g, a, b), "reverse")
    lu.assertNil(AD.edgeKind(g, b, a))
    -- no duplicates however often
    ADEdit.setEdgeKind(g, a, b, "dual")
    ADEdit.setEdgeKind(g, a, b, "dual")
    lu.assertEquals(g.byId[a].out, { b })
    lu.assertEquals(g.byId[b].incoming, { a })
end

function TestEditBasics:testDeletingANodeTakesItsLinksAndMarker()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 10 }, { 0, 20 } })
    n:marker(ids[2], "Hof")
    local g = n:graph()
    ADEdit.deleteNodes(g, { ids[2] })
    lu.assertNil(g.byId[ids[2]])
    lu.assertEquals(#g.nodes, 2)
    lu.assertEquals(g.byId[ids[1]].out, {})
    lu.assertEquals(g.byId[ids[3]].incoming, {})
    lu.assertEquals(#g.markers, 0)
end

function TestEditBasics:testDeletingALinkTakesBothDirections()
    local n = net()
    local a, b = n:node(0, 0), n:node(0, 10)
    n:dual(a, b)
    local g = n:graph()
    ADEdit.unlink(g, a, b)
    lu.assertEquals(g.byId[a].out, {})
    lu.assertEquals(g.byId[a].incoming, {})
    lu.assertEquals(g.byId[b].out, {})
    lu.assertEquals(g.byId[b].incoming, {})
end

function TestEditBasics:testMarkersSetRenamedRemoved()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 10 } })
    local g = n:graph()
    ADEdit.setMarker(g, ids[2], "Feld 1")
    lu.assertEquals(AD.markerByName(g, "Feld 1").id, ids[2])
    lu.assertEquals(AD.markerByName(g, "Feld 1").group, "All")
    ADEdit.setMarker(g, ids[2], "Feld 2")
    lu.assertEquals(#g.markers, 1, "a node has one marker: renamed")
    lu.assertEquals(g.markers[1].name, "Feld 2")
    ADEdit.removeMarker(g, ids[2])
    lu.assertEquals(#g.markers, 0)
end

function TestEditBasics:testMovingANodeKeepsItsHeight()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 10 } })
    local g = n:graph()
    ADEdit.moveNode(g, ids[2], 3, 12)
    lu.assertEquals(g.byId[ids[2]].x, 3)
    lu.assertEquals(g.byId[ids[2]].z, 12)
    lu.assertEquals(g.byId[ids[2]].y, 5)
end

function TestEditBasics:testSplittingAOneWayLink()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 20 } })
    local g = n:graph()
    local s = ADEdit.splitEdge(g, ids[1], ids[2], 0.5, 8)
    local node = g.byId[s]
    lu.assertAlmostEquals(node.x, 0, 1e-9, "projected onto the link")
    lu.assertAlmostEquals(node.z, 8, 1e-9)
    lu.assertEquals(node.y, 5, "the height between its neighbours")
    lu.assertEquals(AD.edgeKind(g, ids[1], s), "one")
    lu.assertEquals(AD.edgeKind(g, s, ids[2]), "one")
    lu.assertNil(AD.edgeKind(g, ids[1], ids[2]))
end

function TestEditBasics:testSplittingADualAndAReverseLinkKeepsTheKind()
    local n = net()
    local a, b, c = n:node(0, 0), n:node(0, 20), n:node(0, 40)
    n:dual(a, b)
    table.insert(n.nodes[b].out, c)          -- b -> c backwards (c lacks b as incoming)
    local g = n:graph()
    local s1 = ADEdit.splitEdge(g, a, b, 0, 10)
    lu.assertEquals(AD.edgeKind(g, a, s1), "dual")
    lu.assertEquals(AD.edgeKind(g, s1, b), "dual")
    local s2 = ADEdit.splitEdge(g, b, c, 0, 30)
    lu.assertEquals(AD.edgeKind(g, b, s2), "reverse")
    lu.assertEquals(AD.edgeKind(g, s2, c), "reverse")
end

function TestEditBasics:testSnapToANodeThenToALink()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 40 } })
    local g = n:graph()
    local s = ADEdit.snap(g, 1, 1, 3)
    lu.assertEquals(s.node, ids[1])
    s = ADEdit.snap(g, 2, 20, 3)
    lu.assertNil(s.node)
    lu.assertEquals(s.edge, { ids[1], ids[2] })
    lu.assertAlmostEquals(s.x, 0, 1e-9)
    lu.assertAlmostEquals(s.z, 20, 1e-9)
    lu.assertNil(ADEdit.snap(g, 5, 20, 3))
end

---------------------------------------------------------------------------------------------------------------------
-- saving: AutoDrive's ids are its list's indices
---------------------------------------------------------------------------------------------------------------------

TestEditSave = {}

function TestEditSave:testCompactingRenumbersDenselyAndKeepsEveryLink()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 10 }, { 0, 20 }, { 0, 30 }, { 0, 40 } })
    n:marker(ids[5], "Ende")
    local g = n:graph()
    -- a new node after the end, then the second one deleted
    local new = ADEdit.addNode(g, 0, 50, 0)
    ADEdit.link(g, ids[5], new, "one")
    ADEdit.deleteNodes(g, { ids[2] })
    ADEdit.link(g, ids[1], ids[3], "dual")
    local c = ADEdit.compacted(g)
    for i, node in ipairs(c.nodes) do lu.assertEquals(node.id, i) end
    lu.assertEquals(#c.nodes, 5)
    -- by positions: every link is where it was
    local function at(gr, z)
        for _, node in ipairs(gr.nodes) do if math.abs(node.z - z) < 1e-6 then return node.id end end
    end
    local h = reload(g)
    lu.assertEquals(AD.edgeKind(h, at(h, 0), at(h, 20)), "dual")
    lu.assertEquals(AD.edgeKind(h, at(h, 20), at(h, 30)), "one")
    lu.assertEquals(AD.edgeKind(h, at(h, 30), at(h, 40)), "one")
    lu.assertEquals(AD.edgeKind(h, at(h, 40), at(h, 50)), "one")
    lu.assertEquals(AD.markerByName(h, "Ende").id, at(h, 40))
    lu.assertEquals(#g.nodes, 5, "the editing graph keeps its own ids")
    lu.assertNotNil(g.byId[new])
end

function TestEditSave:testSavingIntoTheOriginalKeepsItsSettings()
    local n = net()
    local ids = n:lane({ { 0, 0 }, { 0, 10 } })
    local xml = n:xml()
    local g = ADEdit.copy(AD.parse(xml))
    ADEdit.setMarker(g, ids[2], "Neu")
    local out = ADEdit.saveInto(xml, g)
    lu.assertStrContains(out, "<someSetting>7.000000</someSetting>")
    lu.assertStrContains(out, "<name>Neu</name>")
    local h = AD.load(out)
    lu.assertEquals(#h.nodes, 2)
    lu.assertEquals(AD.markerByName(h, "Neu").id, 2)
end

function TestEditSave:testTheUsersFileUnchangedIsWrittenByteForByte()
    local xml = readFile(SNAPSHOT)
    if not xml then lu.skip("no snapshot of the user's network") end
    local g = ADEdit.copy(AD.parse(xml))
    lu.assertTrue(ADEdit.saveInto(xml, g) == xml)
end

function TestEditSave:testTheUsersNetworkDeleteSaveLoadKeepsEveryOtherLink()
    local xml = readFile(SNAPSHOT)
    if not xml then lu.skip("no snapshot of the user's network") end
    local g = ADEdit.copy(AD.parse(xml))
    -- the links by positions before
    local function key(a, b) return string.format("%.3f,%.3f>%.3f,%.3f", a.x, a.z, b.x, b.z) end
    local victims = { 100, 5000, 9532 }
    local gone = {}
    for _, id in ipairs(victims) do gone[id] = true end
    local before = {}
    for _, e in ipairs(AD.edges(g)) do
        if not gone[e.a] and not gone[e.b] then before[key(g.byId[e.a], g.byId[e.b])] = e.kind end
    end
    ADEdit.deleteNodes(g, victims)
    local h = AD.load(ADEdit.saveInto(xml, g))
    lu.assertEquals(#h.nodes, 9907 - 3)
    local after, count = {}, 0
    for _, e in ipairs(AD.edges(h)) do
        after[key(h.byId[e.a], h.byId[e.b])] = e.kind
        count = count + 1
    end
    local missing = 0
    for k, kind in pairs(before) do if after[k] ~= kind then missing = missing + 1 end end
    lu.assertEquals(missing, 0)
    for _, m in ipairs(h.markers) do lu.assertNotNil(h.byId[m.id], "every marker on a node") end
end

---------------------------------------------------------------------------------------------------------------------
-- road geometry: AutoDrive-like points, lanes, radius
---------------------------------------------------------------------------------------------------------------------

TestEditRoad = {}

function TestEditRoad:testAStraightGetsFewEvenPoints()
    local pts = ADEdit.bezier({ A(0, 0), A(0, 100) })
    local nodes = ADEdit.placeNodes(pts)
    lu.assertAlmostEquals(nodes[1].z, 0, 1e-9)
    lu.assertAlmostEquals(nodes[#nodes].z, 100, 1e-9)
    for i = 2, #nodes do
        local d = dist(nodes[i - 1], nodes[i])
        lu.assertTrue(d <= ADEdit.DEFAULTS.maxStep + 1e-6, "at most maxStep apart: " .. d)
        lu.assertTrue(d >= 10, "a straight is not cut up finely: " .. d)
    end
end

function TestEditRoad:testACurveGetsPointsEveryTwoToThreeMetresOnTheArc()
    -- a quarter circle of radius 20 around (20, 0) from (0, 0) to (20, 20) as one Bezier (handle 4/3 tan(22.5) R)
    local h = 4 / 3 * math.tan(math.rad(22.5)) * 20
    local pts = ADEdit.bezier({ { x = 0, z = 0, ix = 0, iz = 0, ox = 0, oz = h },
                                { x = 20, z = 20, ix = 20 - h, iz = 20, ox = 20, oz = 20 } })
    local nodes = ADEdit.placeNodes(pts)
    for i = 2, #nodes do
        local d = dist(nodes[i - 1], nodes[i])
        lu.assertTrue(d >= 2 and d <= 4.5, "2-4.5 m on a 20 m curve: " .. d)
    end
    for _, p in ipairs(nodes) do
        lu.assertAlmostEquals(math.sqrt((p.x - 20) ^ 2 + p.z ^ 2), 20, 0.05)
    end
end

function TestEditRoad:testOneWayRoadDrivenAsDrawn()
    local g = net():graph()
    local r = ADEdit.road(g, { anchors = { A(0, 0), A(0, 60) }, lanes = 1, flags = 0 })
    lu.assertEquals(#r.lanes, 1)
    local lane = r.lanes[1]
    lu.assertTrue(#lane >= 5)
    for i = 2, #lane do lu.assertEquals(AD.edgeKind(g, lane[i - 1], lane[i]), "one") end
    lu.assertAlmostEquals(g.byId[lane[1]].z, 0, 1e-9)
    lu.assertAlmostEquals(g.byId[lane[#lane]].z, 60, 1e-9)
    for _, id in ipairs(lane) do
        lu.assertEquals(g.byId[id].flags, 0)
        lu.assertEquals(g.byId[id].y, -1)
    end
    lu.assertEquals(#r.warnings, 2, "both ends free: told")
end

function TestEditRoad:testDualRoadAndTrafficSystemFlags()
    local g = net():graph()
    local r = ADEdit.road(g, { anchors = { A(0, 0), A(0, 60) }, lanes = 1, dual = true, flags = 2 })
    local lane = r.lanes[1]
    for i = 2, #lane do lu.assertEquals(AD.edgeKind(g, lane[i - 1], lane[i]), "dual") end
    lu.assertEquals(g.byId[lane[1]].flags, 2)
end

function TestEditRoad:testTwoLanesAtTheSpacingEachItsWay()
    local g = net():graph()
    local r = ADEdit.road(g, { anchors = { A(0, 0), A(0, 100) }, lanes = 2, spacing = 5.4 })
    lu.assertEquals(#r.lanes, 2)
    local right, left = positions(g, r.lanes[1]), positions(g, r.lanes[2])
    -- driving +z, the right lane is at -x; the other one drives -z at +x
    for _, p in ipairs(right) do lu.assertAlmostEquals(p.x, -2.7, 1e-6) end
    for _, p in ipairs(left) do lu.assertAlmostEquals(p.x, 2.7, 1e-6) end
    lu.assertTrue(right[#right].z > right[1].z)
    lu.assertTrue(left[#left].z < left[1].z)
    for i = 2, #r.lanes[1] do lu.assertEquals(AD.edgeKind(g, r.lanes[1][i - 1], r.lanes[1][i]), "one") end
end

function TestEditRoad:testTwoLanesInACurveKeepTheirSpacing()
    local g = net():graph()
    -- a 90 deg left curve (seen driving): from (0, 0) along +z, around centre (40, 0)... R 40 to (40, 40)
    local h = 4 / 3 * math.tan(math.rad(22.5)) * 40
    local r = ADEdit.road(g, { anchors = { { x = 0, z = 0, ix = 0, iz = 0, ox = 0, oz = h },
                                           { x = 40, z = 40, ix = 40 - h, iz = 40, ox = 40, oz = 40 } },
                               lanes = 2, spacing = 5.4 })
    for _, p in ipairs(positions(g, r.lanes[1])) do
        lu.assertAlmostEquals(math.sqrt((p.x - 40) ^ 2 + p.z ^ 2), 42.7, 0.05)
    end
    for _, p in ipairs(positions(g, r.lanes[2])) do
        lu.assertAlmostEquals(math.sqrt((p.x - 40) ^ 2 + p.z ^ 2), 37.3, 0.05)
    end
    lu.assertEquals(#r.warnings, 2, "only the two free ends")
end

function TestEditRoad:testACurveTighterThanTheMinimumIsWarnedWhereItIs()
    local g = net():graph()
    local h = 4 / 3 * math.tan(math.rad(22.5)) * 8
    local r = ADEdit.road(g, { anchors = { A(0, -30), { x = 0, z = 0, ix = 0, iz = -h, ox = 0, oz = h },
                                           { x = 8, z = 8, ix = 8 - h, iz = 8, ox = 8 + h, oz = 8 }, A(40, 8) },
                               lanes = 1, minRadius = 11 })
    local tight
    for _, w in ipairs(r.warnings) do if w.kind == "radius" then tight = w end end
    lu.assertNotNil(tight, "a curve of 8 m against 11 m")
    lu.assertTrue(tight.value < 8.5 and tight.value > 7.5, tostring(tight.value))
    lu.assertTrue(tight.x > 0 and tight.x < 8 and tight.z > 0 and tight.z < 8)
    lu.assertStrContains(tight.text, "11")
end

function TestEditRoad:testTheTypicalSpacingOfTwoDirectionRoads()
    local n = net()
    n:lane(line(-2.7, 0, -2.7, 200, 10))
    n:lane(line(2.7, 200, 2.7, 0, 10))
    n:lane(line(100, 0, 100, 200, 10))     -- a lone one-way lane: no opposite direction
    lu.assertAlmostEquals(ADEdit.typicalSpacing(n:graph()), 5.4, 0.05)
    lu.assertNil(ADEdit.typicalSpacing(net():graph()))
end

function TestEditRoad:testTheUsersTypicalSpacing()
    local xml = readFile(SNAPSHOT)
    if not xml then lu.skip("no snapshot of the user's network") end
    local s = ADEdit.typicalSpacing(AD.parse(xml))
    lu.assertTrue(s > 4.5 and s < 6.5, tostring(s))
end

---------------------------------------------------------------------------------------------------------------------
-- connecting a road to the network
---------------------------------------------------------------------------------------------------------------------

TestEditConnect = {}

--- a two-lane road along x from -100 to 100 (eastbound at z +2.7, westbound at z -2.7), points every 10 m
local function eastWestRoad(n)
    local east = n:lane(line(-100, 2.7, 100, 2.7, 10))
    local west = n:lane(line(100, -2.7, -100, -2.7, 10))
    return east, west
end

function TestEditConnect:testAOneWayRoadContinuesADeadEndLane()
    local n = net()
    local old = n:lane(line(0, -50, 0, 0, 10))
    local g = n:graph()
    local r = ADEdit.road(g, { anchors = { A(0.5, 0.5), A(0, 60) }, lanes = 1, start = { connect = true } })
    local lane = r.lanes[1]
    lu.assertEquals(lane[1], old[#old], "starts at the old lane's last node: no second node there")
    lu.assertEquals(AD.edgeKind(g, old[#old], lane[2]), "one")
    lu.assertNotNil(AD.route(g, old[1], lane[#lane]))
end

function TestEditConnect:testATwoLaneRoadContinuesATwoLaneRoadTheRightWayRound()
    local n = net()
    -- an old two-lane road along +z ending at z = 0: its lane driving +z at x -2.7, the other at +2.7
    local inc = n:lane(line(-2.7, -60, -2.7, 0, 10))
    local outg = n:lane(line(2.7, 0, 2.7, -60, 10))
    local g = n:graph()
    local r = ADEdit.road(g, { anchors = { A(0, 0), A(0, 80) }, lanes = 2, spacing = 5.4, start = { connect = true } })
    local right, left = r.lanes[1], r.lanes[2]
    lu.assertEquals(right[1], inc[#inc], "the old lane driving on into the new one")
    lu.assertEquals(left[#left], outg[1], "the new lane driving back into the old one")
    lu.assertNotNil(AD.route(g, inc[1], right[#right]))
    lu.assertNotNil(AD.route(g, left[1], outg[#outg]))
end

function TestEditConnect:testATwoLaneRoadJoinsATwoLaneRoadAtAnAngle()
    local n = net()
    local east, west = eastWestRoad(n)
    local g = n:graph()
    -- from the south-west, heading north-east at 60 deg to the road; its end on the road's middle
    local tx, tz = math.cos(math.rad(60)), -math.sin(math.rad(60))
    local r = ADEdit.road(g, { anchors = { A(-tx * 80, -tz * 80), A(0, 0) }, lanes = 2, spacing = 5.4,
                               minRadius = 11, ["end"] = { connect = true } })
    local inLane, outLane = r.lanes[1], r.lanes[2]
    -- the lane driving towards the road turns into the eastbound lane (the same direction), the other one is fed by
    -- the westbound lane
    lu.assertNotNil(AD.route(g, inLane[1], east[#east]), "into the eastbound lane")
    lu.assertNil(AD.route(g, inLane[1], west[#west]), "not the other way")
    lu.assertNotNil(AD.route(g, west[1], outLane[#outLane]), "out of the westbound lane")
    lu.assertNil(AD.route(g, east[1], outLane[#outLane]))
    -- the connecting curves keep the radius: no warnings, and AutoDrive takes every turn (80 deg rule)
    for _, w in ipairs(r.warnings) do lu.assertNotEquals(w.kind, "radius", w.text) end
    local c = ADCheck.check(g)
    lu.assertEquals(#findingsOn(c, r.created, true), 0, texts(findingsOn(c, r.created, true)))
end

function TestEditConnect:testJoiningIntoTheMiddleOfALinkSplitsIt()
    local n = net()
    local old = n:lane({ { 0, -100 }, { 0, 100 } })       -- one long link
    local g = n:graph()
    -- a one-way road from the west, joining the old lane heading +z: ends on the link at z = 0
    local r = ADEdit.road(g, { anchors = { A(-60, -40), H(-15, -15, -10, -10), A(0, 0) }, lanes = 1,
                               minRadius = 11, ["end"] = { connect = true } })
    local lane = r.lanes[1]
    local last = g.byId[lane[#lane]]
    lu.assertAlmostEquals(last.x, 0, 1e-6, "the end is a new node on the old link")
    lu.assertTrue(last.id ~= old[1] and last.id ~= old[2])
    lu.assertNil(AD.edgeKind(g, old[1], old[2]), "the link is split")
    lu.assertNotNil(AD.route(g, old[1], old[2]))
    lu.assertNotNil(AD.route(g, lane[1], old[2]))
    for _, w in ipairs(r.warnings) do lu.assertNotEquals(w.kind, "radius", w.text) end
end

function TestEditConnect:testNoRoomForTheRadiusIsWarned()
    local n = net()
    local old = n:lane(line(-100, 0, 100, 0, 10))
    local g = n:graph()
    -- a short one-way road arriving at 90 deg: only 6 m to turn in
    local r = ADEdit.road(g, { anchors = { A(0, 6), A(0, 0) }, lanes = 1, minRadius = 11, ["end"] = { connect = true } })
    local tight
    for _, w in ipairs(r.warnings) do if w.kind == "radius" then tight = w end end
    lu.assertNotNil(tight)
    lu.assertNotNil(AD.route(g, r.lanes[1][1], old[#old]), "connected all the same")
end

---------------------------------------------------------------------------------------------------------------------
-- repairing a tight corner
---------------------------------------------------------------------------------------------------------------------

TestEditRepair = {}

--- a lane along +z to (0, 0), a corner there, then along +x: points every 10 m
local function cornerLane(n)
    local pts = line(0, -60, 0, 0, 10)
    local outPts = line(0, 0, 60, 0, 10)
    for i = 2, #outPts do pts[#pts + 1] = outPts[i] end
    return n:lane(pts)
end

function TestEditRepair:testACornerBecomesAnArcOfTheRadius()
    local n = net()
    local ids = cornerLane(n)
    local corner = ids[7]
    local g = n:graph()
    lu.assertEquals(g.byId[corner].z, 0)
    local r = ADEdit.repairCorner(g, { corner }, 11)
    lu.assertNil(g.byId[corner], "the corner node is gone")
    -- at least 11 m (a little more where there is room: the check measures through the nodes)
    local R = r.radius
    lu.assertTrue(R >= 11 and R <= 11.6, tostring(R))
    -- the arc's centre: R from both legs, at (R, -R)
    local onArc = 0
    for _, id in ipairs(r.created) do
        local p = g.byId[id]
        local d = math.sqrt((p.x - R) ^ 2 + (p.z + R) ^ 2)
        if p.x > 0.01 and p.z < -0.01 then
            onArc = onArc + 1
            lu.assertAlmostEquals(d, R, 0.05)
        end
    end
    lu.assertTrue(onArc >= 5, "the arc has points every 2-3 m: " .. onArc)
    lu.assertNotNil(AD.route(g, ids[1], ids[#ids]))
    local c = ADCheck.check(g)
    for _, f in ipairs(c.findings) do
        lu.assertFalse(f.kind == "radius" or f.kind == "kink", texts({ f }))
    end
end

function TestEditRepair:testNotEnoughRoomGivesTheLargestRadiusThatFits()
    local n = net()
    -- two lanes merge at j (0, -6); from there 6 m south to the corner (0, 0), then east
    local a = n:lane({ { -15, -40 }, { -3, -16 } })
    local b = n:lane({ { 15, -40 }, { 3, -16 } })
    local rest = n:lane({ { 0, -6 }, { 0, 0 }, { 10, 0 }, { 20, 0 }, { 30, 0 }, { 40, 0 } })
    local j = rest[1]
    n:link(a[2], j)
    n:link(b[2], j)
    local g = n:graph()
    local r = ADEdit.repairCorner(g, { rest[2] }, 11)
    lu.assertAlmostEquals(r.radius, 6, 0.01, "the merge 6 m before the corner stays: room for 6 m")
    local warned = false
    for _, w in ipairs(r.warnings) do if w.kind == "radius" then warned = true end end
    lu.assertTrue(warned)
    lu.assertNotNil(g.byId[j], "the junction stays")
    lu.assertNotNil(AD.route(g, a[1], rest[#rest]))
end

function TestEditRepair:testAMarkerOnTheCornerMovesToTheNewArc()
    local n = net()
    local ids = cornerLane(n)
    n:marker(ids[7], "Ecke")
    local g = n:graph()
    local r = ADEdit.repairCorner(g, { ids[7] }, 11)
    local m = AD.markerByName(g, "Ecke")
    lu.assertNotNil(m)
    lu.assertTrue(has(r.created, m.id))
end

function TestEditRepair:testTheUsersFourMetreCornerAtSilage3()
    local xml = readFile(SNAPSHOT)
    if not xml then lu.skip("no snapshot of the user's network") end
    local g = ADEdit.copy(AD.parse(xml))
    local before = ADCheck.check(g)
    local function at9532(r)
        for _, f in ipairs(r.findings) do
            if (f.kind == "radius" or f.kind == "kink") and has(f.nodes, 9532) then return f end
        end
    end
    local f = at9532(before)
    lu.assertNotNil(f, "the corner is a finding")
    local r = ADEdit.repairCorner(g, f.nodes, 11)
    lu.assertTrue(#r.created > 0)
    local after = ADCheck.check(g)
    local still = {}
    for _, x in ipairs(findingsOn(after, r.created)) do
        if x.kind == "radius" or x.kind == "kink" then still[#still + 1] = x end
    end
    -- the arc may be smaller than 11 m where the yard leaves no room, but it is no 4 m corner any more
    for _, x in ipairs(still) do lu.assertTrue(x.value > 6, texts({ x })) end
end

---------------------------------------------------------------------------------------------------------------------
-- a clean drawing passes the check; operations replayed
---------------------------------------------------------------------------------------------------------------------

TestEditClean = {}

--- a two-lane ring road of radius 100 around (0, 0), points every ~5 m: the outer lane clockwise on the screen
local function ringRoad(n)
    local outer, inner = {}, {}
    local k = 120
    for i = 0, k - 1 do
        local a = 2 * math.pi * i / k
        outer[#outer + 1] = n:node(102.7 * math.cos(a), 102.7 * math.sin(a))
        inner[#inner + 1] = n:node(97.3 * math.cos(-a), 97.3 * math.sin(-a))
    end
    for i = 1, k do
        n:link(outer[i], outer[i % k + 1])
        n:link(inner[i], inner[i % k + 1])
    end
    return outer, inner
end

function TestEditClean:testARoadDrawnCleanlyAcrossARingPassesTheCheck()
    local n = net()
    ringRoad(n)
    local g = n:graph()
    local base = ADCheck.check(g)
    lu.assertEquals(#findingsOn(base, (function() local t = {} for _, x in ipairs(g.nodes) do t[#t + 1] = x.id end return t end)()), 0,
            "the ring itself is clean")
    local r = ADEdit.road(g, { anchors = { A(-100, 0), A(100, 0) }, lanes = 2, spacing = 5.4, minRadius = 11,
                               start = { connect = true }, ["end"] = { connect = true } })
    for _, w in ipairs(r.warnings) do lu.assertNotEquals(w.kind, "radius", w.text) end
    local c = ADCheck.check(g)
    lu.assertEquals(#findingsOn(c, r.created), 0, texts(findingsOn(c, r.created)))
    local errors = 0
    for _, f in ipairs(c.findings) do if f.severity == "error" then errors = errors + 1 end end
    lu.assertEquals(errors, 0, texts(c.findings))
    -- and the same after saving and loading again (AutoDrive's dense ids)
    local h = reload(g)
    lu.assertEquals(#h.nodes, #g.nodes)
end

function TestEditClean:testOperationsReplayedGiveTheSameNetwork()
    local n = net()
    eastWestRoad(n)
    local xml = n:xml()
    local ops = {
        { op = "road", anchors = { A(0, 60), A(0, 0) }, lanes = 2, spacing = 5.4, minRadius = 11, ["end"] = { connect = true } },
        { op = "move", id = 3, x = -80, z = 4 },
        { op = "marker", id = 5, name = "Hof" },
        { op = "edgeKind", a = 1, b = 2, kind = "dual" },
        { op = "delete", nodes = { 30 } },
    }
    local g1 = ADEdit.copy(AD.parse(xml))
    local results = ADEdit.replay(g1, ops)
    lu.assertEquals(#results, 5)
    for _, res in ipairs(results) do lu.assertNil(res.error, res.error) end
    local g2 = ADEdit.copy(AD.parse(xml))
    ADEdit.replay(g2, ops)
    lu.assertEquals(AD.save(ADEdit.compacted(g1)), AD.save(ADEdit.compacted(g2)))
    lu.assertEquals(AD.markerByName(g1, "Hof").id, 5)
    lu.assertEquals(AD.edgeKind(g1, 1, 2), "dual")
    lu.assertNil(g1.byId[30])
end

function TestEditClean:testLinkingTwoNodesAndFlags()
    local n = net()
    local a, b = n:node(0, 0), n:node(0, 10)
    local g = n:graph()
    local res = ADEdit.replay(g, { { op = "link", a = a, b = b, kind = "one" }, { op = "flags", nodes = { a, b }, flags = 2 } })
    lu.assertNil(res[1].error)
    lu.assertEquals(AD.edgeKind(g, a, b), "one")
    lu.assertEquals(g.byId[b].flags, 2)
end

function TestEditClean:testABadOperationIsAnErrorNotACrash()
    local g = net():graph()
    local results = ADEdit.replay(g, { { op = "move", id = 99, x = 0, z = 0 }, { op = "nonsense" } })
    lu.assertNotNil(results[1].error)
    lu.assertNotNil(results[2].error)
end

function TestEditClean:testATwoLaneRoadJoinsTheUsersNetwork()
    local xml = readFile(SNAPSHOT)
    if not xml then lu.skip("no snapshot of the user's network") end
    local g = ADEdit.copy(AD.parse(xml))
    local base = ADCheck.check(g)
    -- from the dead end of nothing: a new road from an empty spot onto the road near Silage 3 (x 822, z -1212)
    local s = ADEdit.snap(g, 822, -1212, 30)
    lu.assertNotNil(s)
    local r = ADEdit.road(g, { anchors = { A(s.x - 60, s.z + 60), A(s.x, s.z) }, lanes = 2, minRadius = 11,
                               spacing = ADEdit.typicalSpacing(g), ["end"] = { connect = true } })
    lu.assertEquals(#r.lanes, 2)
    local after = ADCheck.check(g)
    lu.assertTrue(#after.findings >= #base.findings)
    local h = reload(g)
    lu.assertEquals(#h.nodes, #g.nodes)
end

---------------------------------------------------------------------------------------------------------------------
-- the command line the web server calls: luajit drive-lab/edit.lua <network.xml> <request.json> [<out.xml>]
---------------------------------------------------------------------------------------------------------------------

TestEditCli = {}

local Json = require("Json")

local function luajit()
    local candidates = { (os.getenv("LOCALAPPDATA") or "") .. "/Programs/LuaJIT/bin/luajit.exe", "luajit" }
    for _, c in ipairs(candidates) do
        local f = io.open(c, "rb")
        if f then f:close(); return c end
    end
    return "luajit"
end

local function tmpFile(content)
    local path = os.tmpname()
    if package.config:sub(1, 1) == "\\" and path:sub(1, 1) == "\\" then
        path = (os.getenv("TEMP") or ".") .. path
    end
    if content then
        local f = assert(io.open(path, "wb"))
        f:write(content)
        f:close()
    end
    return path
end

local function runEdit(xml, request, outPath)
    local xmlPath, reqPath = tmpFile(xml), tmpFile(Json.encode(request))
    local cmd = '"' .. luajit() .. '" "' .. LAB .. '/edit.lua" "' .. xmlPath .. '" "' .. reqPath .. '"'
    if outPath then cmd = cmd .. ' "' .. outPath .. '"' end
    if package.config:sub(1, 1) == "\\" then cmd = '"' .. cmd .. '"' end
    local pipe = io.popen(cmd)
    local out = pipe:read("*a")
    pipe:close()
    os.remove(xmlPath)
    os.remove(reqPath)
    return Json.decode(out), out
end

function TestEditCli:testTheEditedNetworkWithItsCheck()
    local n = net()
    eastWestRoad(n)
    local r, raw = runEdit(n:xml(), { info = true, check = true, ops = {
        { op = "road", anchors = { A(0, 60), A(0, 0) }, lanes = 2, spacing = 5.4, ["end"] = { connect = true } },
        { op = "move", id = 999, x = 0, z = 0 } } })
    lu.assertNil(r.error, raw:sub(1, 300))
    lu.assertTrue(#r.nodes > 42)
    lu.assertTrue(#r.edges > 40)
    lu.assertEquals(#r.results, 2)
    lu.assertNil(r.results[1].error)
    lu.assertNotNil(r.results[2].error, "a node that is not there")
    lu.assertNotNil(r.check.findings)
    lu.assertAlmostEquals(r.spacing, 5.4, 0.05)
    lu.assertEquals(r.nextId, #r.nodes + 1)
end

function TestEditCli:testSavingWritesAutoDriveXml()
    local n = net()
    local ids = n:lane(line(0, 0, 0, 50, 10))
    local out = tmpFile()
    local r, raw = runEdit(n:xml(), { ops = { { op = "delete", nodes = { ids[1] } },
                                              { op = "marker", id = ids[6], name = "Ende" } } }, out)
    lu.assertTrue(r.saved, raw)
    local xml = readFile(out)
    os.remove(out)
    lu.assertStrContains(xml, "<someSetting>7.000000</someSetting>")
    local h = AD.load(xml)
    lu.assertEquals(#h.nodes, 5)
    lu.assertEquals(AD.markerByName(h, "Ende").id, 5, "ids dense again")
end

function TestEditCli:testABrokenRequestIsAnError()
    local r = runEdit(net():xml(), nil)
    lu.assertNotNil(r.error)
end

---------------------------------------------------------------------------------------------------------------------
-- "Punkte setzen" (asked for by the user 2026-12-18): a click on empty ground puts a node there, linked from the one
-- before it (a chain); features/network_editor_toolbar.feature
---------------------------------------------------------------------------------------------------------------------

TestEditPlacing = {}

function TestEditPlacing:testANodeOnItsOwn()
    local n = net()
    n:lane({ { 0, 0 }, { 0, 10 } })
    local g = n:graph()
    local r = ADEdit.replay(g, { { op = "node", x = 50, z = 60 } })
    lu.assertNil(r[1].error)
    local id = r[1].created[1]
    lu.assertEquals(id, 3)
    lu.assertEquals(g.byId[id].x, 50)
    lu.assertEquals(g.byId[id].z, 60)
    lu.assertEquals(#g.byId[id].out + #g.byId[id].incoming, 0)
end

function TestEditPlacing:testAChainLinkedFromTheOneBefore()
    local n = net()
    local a = n:node(0, 0)
    local g = n:graph()
    local r = ADEdit.replay(g, {
        { op = "node", x = 0, z = 10, from = a, kind = "one" },
        { op = "node", x = 0, z = 20, from = 2, kind = "dual" },
    })
    lu.assertEquals(r[1].created, { 2 })
    lu.assertEquals(r[2].created, { 3 })
    lu.assertEquals(AD.edgeKind(g, a, 2), "one")
    lu.assertNil(AD.edgeKind(g, 2, a))
    lu.assertEquals(AD.edgeKind(g, 2, 3), "dual")
end

function TestEditPlacing:testFromANodeThatIsNotThereChangesNothing()
    local n = net()
    n:node(0, 0)
    local g = n:graph()
    local r = ADEdit.replay(g, { { op = "node", x = 5, z = 5, from = 99 } })
    lu.assertNotNil(r[1].error)
    lu.assertNil(g.byId[2])
end

--- the page does not know a new node's id before the server answers: "prev" is the node the operation before made
function TestEditPlacing:testPrevIsTheNodeTheOperationBeforeMade()
    local n = net()
    local a, b = n:node(0, 0), n:node(100, 0)
    local g = n:graph()
    local r = ADEdit.replay(g, {
        { op = "node", x = 0, z = 10, from = a },
        { op = "node", x = 0, z = 20, from = "prev", kind = "dual" },
        { op = "link", a = "prev", b = b, kind = "one" },
    })
    lu.assertNil(r[2].error)
    lu.assertNil(r[3].error)
    lu.assertEquals(AD.edgeKind(g, 3, 4), "dual")
    lu.assertEquals(AD.edgeKind(g, 4, b), "one")
end

function TestEditPlacing:testPrevWithNothingMadeBeforeChangesNothing()
    local n = net()
    local a = n:node(0, 0)
    local g = n:graph()
    local r = ADEdit.replay(g, { { op = "link", a = "prev", b = a } })
    lu.assertNotNil(r[1].error)
end
