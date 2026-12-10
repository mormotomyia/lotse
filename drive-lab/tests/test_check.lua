--[[
The network check ("Netzprüfung") of an AutoDrive road network (network.ADCheck): what is bad in a network drawn with
AutoDrive's drawing tool, as findings { kind, severity, x, z, nodes, text (German), value } and a summary per kind.

  radius   too tight corners: the circle through a node and the points ~4 m along the lane each side
  kink     an angle without a curve: a sharp turn at one node, its neighbours straight
  zigzag   a node jumping sideways off the line of its neighbours
  spacing  points too close (< 0.3 m) or too far apart (> 30 m on a curve, > 60 m straight)
  laneGap  the two directions of one road: their spacing differs from the road's typical one or jumps
  stray    points far outside the map or far from everything else
  reach    by AutoDrive's own turn rule (at most 80 deg): no way out, never reached, dead ends
  speed    AutoDrive's angle-based speed against what the curve allows (too fast; needlessly slow: info)
  data     incoming without the matching out, links to missing nodes, two nodes at the same place

The networks here are built in code (x east, z south): lanes of one-way connections.
]]
local lu = require("luaunit")
local Json = require("Json")
local AD = require("network.ADNetwork")
local ADCheck = require("network.ADCheck")

local USER_FILE = (os.getenv("USERPROFILE") or "") ..
        "/Documents/My Games/FarmingSimulator2025/savegame3/AutoDrive_config.xml"

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

---------------------------------------------------------------------------------------------------------------------
-- building networks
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

--- a one-way connection a -> b
function Net:link(a, b)
    table.insert(self.nodes[a].out, b)
    table.insert(self.nodes[b].incoming, a)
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
        idT[id], xT[id], yT[id], zT[id] = id, string.format("%.3f", n.x), "0.000", string.format("%.3f", n.z)
        oT[id] = #n.out > 0 and table.concat(n.out, ",") or "-1"
        iT[id] = #n.incoming > 0 and table.concat(n.incoming, ",") or "-1"
        fT[id] = tostring(n.flags)
    end
    local mm = {}
    for i, m in ipairs(self.markers) do
        mm[i] = string.format("<mm%d><id>%d.000000</id><name>%s</name><group>All</group></mm%d>", i, m.id, m.name, i)
    end
    return "<AutoDrive><MapName>Check</MapName><waypoints><id>" .. table.concat(idT, ",") .. "</id><x>"
            .. table.concat(xT, ",") .. "</x><y>" .. table.concat(yT, ",") .. "</y><z>" .. table.concat(zT, ",")
            .. "</z><out>" .. table.concat(oT, ";") .. "</out><incoming>" .. table.concat(iT, ";")
            .. "</incoming><flags>" .. table.concat(fT, ",") .. "</flags></waypoints><mapmarker>"
            .. table.concat(mm) .. "</mapmarker></AutoDrive>"
end

function Net:check(opts)
    local xml = self:xml()
    local o = { xml = xml }
    for k, v in pairs(opts or {}) do o[k] = v end
    return ADCheck.check(AD.load(xml), o), AD.load(xml)
end

--- points along a straight from (x, z) in direction deg (0: +z, 90: +x) for len m every ds m (the start included)
local function straight(x, z, deg, len, ds)
    local pts = {}
    local ux, uz = math.sin(math.rad(deg)), math.cos(math.rad(deg))
    local n = math.floor(len / ds + 0.5)
    for i = 0, n do pts[#pts + 1] = { x + ux * ds * i, z + uz * ds * i } end
    return pts
end

--- a straight lead-in along +z to (0, 0), a curve of radius r turning `angle` deg to the +x side, a straight out;
--- points every ds m on the curve and every dsStraight m on the straights
local function curve(r, angle, ds, dsStraight, lead)
    lead = lead or 36
    local pts = straight(0, -lead, 0, lead, dsStraight)
    -- the centre at (r, 0): the curve bends towards +x
    local arc = math.rad(angle) * r
    local n = math.max(1, math.floor(arc / ds + 0.5))
    for i = 1, n do
        local a = math.rad(angle) * i / n
        pts[#pts + 1] = { r - r * math.cos(a), r * math.sin(a) }
    end
    local last = pts[#pts]
    local outPts = straight(last[1], last[2], angle, lead, dsStraight)
    for i = 2, #outPts do pts[#pts + 1] = outPts[i] end
    return pts
end

local function ofKind(findings, kind)
    local out = {}
    for _, f in ipairs(findings) do
        if f.kind == kind then out[#out + 1] = f end
    end
    return out
end

local function hasNode(f, id)
    for _, n in ipairs(f.nodes) do
        if n == id then return true end
    end
    return false
end

local function near(f, x, z, d)
    return math.sqrt((f.x - x) ^ 2 + (f.z - z) ^ 2) <= d
end

---------------------------------------------------------------------------------------------------------------------
-- the result
---------------------------------------------------------------------------------------------------------------------

TestCheckResult = {}

function TestCheckResult:testEveryFindingHasItsFieldsAndAGermanText()
    local N = net()
    N:lane(curve(5, 90, 1, 6))
    local r = N:check()
    lu.assertTrue(#r.findings > 0)
    for _, f in ipairs(r.findings) do
        lu.assertIsString(f.kind)
        lu.assertTrue(f.severity == "error" or f.severity == "warn" or f.severity == "info", f.severity)
        lu.assertIsNumber(f.x)
        lu.assertIsNumber(f.z)
        lu.assertIsTable(f.nodes)
        lu.assertTrue(#f.nodes > 0)
        lu.assertIsString(f.text)
        lu.assertTrue(#f.text > 5)
        lu.assertIsNumber(f.value)
    end
end

function TestCheckResult:testSummaryCountsPerKind()
    local N = net()
    N:lane(curve(5, 90, 1, 6))
    local r = N:check()
    local count = {}
    for _, f in ipairs(r.findings) do
        local c = count[f.kind] or { count = 0, errors = 0, warns = 0, infos = 0 }
        c.count = c.count + 1
        if f.severity == "error" then c.errors = c.errors + 1
        elseif f.severity == "warn" then c.warns = c.warns + 1
        else c.infos = c.infos + 1 end
        count[f.kind] = c
    end
    lu.assertEquals(r.summary, count)
end

function TestCheckResult:testACleanRingRoadHasNoFindings()
    -- a one-way ring of radius 60, a point every 11.25 deg (11.8 m)
    local N = net()
    local ids = {}
    for i = 0, 31 do
        local a = math.rad(11.25 * i)
        ids[i] = N:node(60 * math.cos(a), 60 * math.sin(a))
    end
    for i = 0, 31 do N:link(ids[i], ids[(i + 1) % 32]) end
    N:marker(ids[0], "Hof")
    local r = N:check()
    lu.assertEquals(r.findings, {})
    lu.assertEquals(r.summary, {})
end

---------------------------------------------------------------------------------------------------------------------
-- 1. too tight corners
---------------------------------------------------------------------------------------------------------------------

TestCheckRadius = {}

function TestCheckRadius:testACurveNoTractorCanDriveIsAnError()
    local N = net()
    N:lane(curve(4, 90, 1, 6))
    local r = N:check()
    local f = ofKind(r.findings, "radius")
    lu.assertEquals(#f, 1, "one finding for the whole curve, not one per point")
    lu.assertEquals(f[1].severity, "error")
    lu.assertAlmostEquals(f[1].value, 4, 0.3)
    lu.assertStrContains(f[1].text, "4 m")
end

function TestCheckRadius:testACurveTooTightForTheRigIsAWarning()
    local N = net()
    N:lane(curve(8, 90, 1, 6))
    local f = ofKind(N:check().findings, "radius")
    lu.assertEquals(#f, 1)
    lu.assertEquals(f[1].severity, "warn")
    lu.assertAlmostEquals(f[1].value, 8, 0.4)
    lu.assertStrContains(f[1].text, "8 m")
    lu.assertStrContains(f[1].text, "11 m")
    lu.assertTrue(#f[1].nodes >= 8, "the curve's points")
end

function TestCheckRadius:testTheRigRadiusIsAnOption()
    local N = net()
    N:lane(curve(8, 90, 1, 6))
    lu.assertEquals(#ofKind(N:check({ rigRadius = 7 }).findings, "radius"), 0)
end

function TestCheckRadius:testAWideCurveIsFine()
    local N = net()
    N:lane(curve(20, 90, 2, 6))
    lu.assertEquals(#ofKind(N:check().findings, "radius"), 0)
end

function TestCheckRadius:testDensePointsWithSmallNoiseDoNotFakeATightRadius()
    local N = net()
    local pts = straight(0, 0, 0, 60, 0.5)
    for i, p in ipairs(pts) do p[1] = p[1] + ((i % 2 == 0) and 0.03 or -0.03) end
    N:lane(pts)
    lu.assertEquals(#ofKind(N:check().findings, "radius"), 0)
end

function TestCheckRadius:testTheMapsOwnRoadIsOneHintPerJunction()
    -- the map's traffic system (flag 2): its 90 deg corners of R 4 m at a junction are the game's roads, not the user's
    local N = net()
    N:lane(curve(4, 90, 1, 6), 2)
    -- a second turn of the same junction, 6 m beside it
    local other = curve(4, 90, 1, 6)
    for _, p in ipairs(other) do p[1] = p[1] + 6 end
    N:lane(other, 2)
    local r = N:check()
    lu.assertEquals(#ofKind(r.findings, "radius"), 0, "not the user's corners")
    lu.assertEquals(#ofKind(r.findings, "speed"), 0)
    local f = ofKind(r.findings, "map")
    lu.assertEquals(#f, 1, "one for the junction")
    lu.assertEquals(f[1].severity, "info")
    lu.assertStrContains(f[1].text, "Karte")
    lu.assertStrContains(f[1].text, "4 m")
end

function TestCheckRadius:testACornerOfTheUsersOwnPointsStaysAnError()
    local N = net()
    N:lane(curve(4, 90, 1, 6), 0)
    lu.assertEquals(#ofKind(N:check().findings, "map"), 0)
    lu.assertEquals(ofKind(N:check().findings, "radius")[1].severity, "error")
end

function TestCheckRadius:testTheTextSaysWhatToDo()
    local N = net()
    N:lane(curve(7, 90, 1, 6))
    local f = ofKind(N:check().findings, "radius")[1]
    lu.assertStrContains(f.text, "7 m")
    lu.assertStrContains(f.text, "11 m")
    lu.assertStrContains(f.fix, "Bogen")
end

function TestCheckRadius:testARadiusJustBelowTheLimitIsNotRoundedUpToIt()
    local N = net()
    N:lane(curve(5.6, 90, 1, 6))
    local f = ofKind(N:check().findings, "radius")[1]
    lu.assertEquals(f.severity, "error")
    lu.assertNotStrContains(f.text, "mit 6 m")
end

---------------------------------------------------------------------------------------------------------------------
-- 2. kinks
---------------------------------------------------------------------------------------------------------------------

TestCheckKink = {}

function TestCheckKink:testASharpCornerWithoutACurveIsAKink()
    local N = net()
    local pts = straight(0, 0, 0, 36, 12)
    local after = straight(0, 36, 40, 36, 12)
    for i = 2, #after do pts[#pts + 1] = after[i] end
    local ids = N:lane(pts)
    local f = ofKind(N:check().findings, "kink")
    lu.assertEquals(#f, 1)
    lu.assertAlmostEquals(f[1].value, 40, 0.5)
    lu.assertTrue(hasNode(f[1], ids[4]))
    lu.assertStrContains(f[1].text, "40°")
end

function TestCheckKink:testAKinkBetweenDensePointsIsNotAlsoATightCurve()
    local N = net()
    local pts = straight(0, 0, 0, 20, 1)
    local after = straight(0, 20, 40, 20, 1)
    for i = 2, #after do pts[#pts + 1] = after[i] end
    N:lane(pts)
    local r = N:check()
    lu.assertEquals(#ofKind(r.findings, "kink"), 1)
    lu.assertEquals(#ofKind(r.findings, "radius"), 0)
end

function TestCheckKink:testACoarselyDrawnCurveIsNoKink()
    -- points 12 m apart turning 20 deg each: a curve of some 35 m radius
    local N = net()
    local pts, x, z, deg = { { 0, 0 } }, 0, 0, 0
    for i = 1, 8 do
        if i > 2 and i < 7 then deg = deg + 20 end
        x, z = x + 12 * math.sin(math.rad(deg)), z + 12 * math.cos(math.rad(deg))
        pts[#pts + 1] = { x, z }
    end
    N:lane(pts)
    local r = N:check()
    lu.assertEquals(#ofKind(r.findings, "kink"), 0)
    lu.assertEquals(#ofKind(r.findings, "radius"), 0)
end

function TestCheckKink:testABranchLeavingAtASharpAngleIsAKink()
    local N = net()
    local main = N:lane(straight(0, 0, 0, 48, 12))
    -- the branch leaves the main lane's node at z 24
    local bp = straight(0, 24, 50, 36, 12)
    table.remove(bp, 1)
    local branch = N:lane(bp)
    N:link(main[3], branch[1])
    local f = ofKind(N:check().findings, "kink")
    lu.assertEquals(#f, 1)
    lu.assertTrue(hasNode(f[1], main[3]))
    lu.assertAlmostEquals(f[1].value, 50, 0.5)
end

---------------------------------------------------------------------------------------------------------------------
-- 3. point spacing and zig-zag
---------------------------------------------------------------------------------------------------------------------

TestCheckSpacing = {}

function TestCheckSpacing:testPointsAlmostOnTopOfEachOther()
    local N = net()
    local ids = N:lane({ { 0, 0 }, { 0, 12 }, { 0, 12.15 }, { 0, 24 }, { 0, 36 } })
    local f = ofKind(N:check().findings, "spacing")
    lu.assertEquals(#f, 1)
    lu.assertTrue(hasNode(f[1], ids[2]) and hasNode(f[1], ids[3]))
    lu.assertAlmostEquals(f[1].value, 0.15, 0.01)
end

function TestCheckSpacing:testPointsTooFarApartOnAStraight()
    local N = net()
    N:lane({ { 0, 0 }, { 0, 12 }, { 0, 92 }, { 0, 104 } })
    local f = ofKind(N:check().findings, "spacing")
    lu.assertEquals(#f, 1)
    lu.assertAlmostEquals(f[1].value, 80, 0.01)
end

function TestCheckSpacing:testFortyMetresAreFineOnAStraightButNotOnACurve()
    local N = net()
    N:lane({ { 0, 0 }, { 0, 12 }, { 0, 52 }, { 0, 64 } })
    lu.assertEquals(#ofKind(N:check().findings, "spacing"), 0)
    local C = net()
    -- 40 m between two points where the lane turns 20 deg at both ends
    C:lane({ { 0, 0 }, { 0, 12 }, { 40 * math.sin(math.rad(20)), 12 + 40 * math.cos(math.rad(20)) },
             { 40 * math.sin(math.rad(20)) + 12 * math.sin(math.rad(40)),
               12 + 40 * math.cos(math.rad(20)) + 12 * math.cos(math.rad(40)) } })
    lu.assertEquals(#ofKind(C:check().findings, "spacing"), 1)
end

function TestCheckSpacing:testAPointJumpingSidewaysIsAZigZag()
    local N = net()
    local pts = straight(0, 0, 0, 30, 2)
    pts[8][1] = 0.8
    local ids = N:lane(pts)
    local r = N:check()
    local f = ofKind(r.findings, "zigzag")
    lu.assertEquals(#f, 1)
    lu.assertTrue(hasNode(f[1], ids[8]))
    lu.assertAlmostEquals(f[1].value, 0.8, 0.05)
    lu.assertEquals(#ofKind(r.findings, "kink"), 0, "the zig-zag explains it")
    lu.assertEquals(#ofKind(r.findings, "radius"), 0)
end

---------------------------------------------------------------------------------------------------------------------
-- 4. the two directions of one road
---------------------------------------------------------------------------------------------------------------------

TestCheckLaneGap = {}

--- a road along +x: there at z 0, back at z = gap(x)
local function road(N, gapAt)
    local there = {}
    for x = 0, 240, 12 do there[#there + 1] = { x, 0 } end
    local back = {}
    for x = 240, 0, -12 do back[#back + 1] = { x, gapAt(x) } end
    return N:lane(there), N:lane(back)
end

function TestCheckLaneGap:testAnEvenRoadIsFine()
    local N = net()
    road(N, function() return 4.5 end)
    lu.assertEquals(#ofKind(N:check().findings, "laneGap"), 0)
end

function TestCheckLaneGap:testWhereTheDirectionsDrawApart()
    local N = net()
    road(N, function(x) return (x >= 108 and x <= 132) and 6.5 or 4.5 end)
    local f = ofKind(N:check().findings, "laneGap")
    lu.assertEquals(#f, 1, "one finding for the stretch")
    lu.assertTrue(f[1].x >= 96 and f[1].x <= 144, "at x " .. f[1].x)
    lu.assertAlmostEquals(f[1].value, 6.5, 0.1)
    lu.assertStrContains(f[1].text, "6,5 m")
    lu.assertStrContains(f[1].text, "4,5 m")
end

function TestCheckLaneGap:testOneMetreOffIsStillFine()
    local N = net()
    road(N, function(x) return (x >= 108 and x <= 132) and 5.3 or 4.5 end)
    lu.assertEquals(#ofKind(N:check().findings, "laneGap"), 0)
end

---------------------------------------------------------------------------------------------------------------------
-- 5. strays
---------------------------------------------------------------------------------------------------------------------

TestCheckStray = {}

function TestCheckStray:testAPointFarFromEverythingElse()
    local N = net()
    local ids = N:lane(straight(0, 0, 0, 240, 12))
    local far = N:node(-3700, 100)
    N:link(far, ids[1])
    local r = N:check()
    local f = ofKind(r.findings, "stray")
    lu.assertEquals(#f, 1)
    lu.assertEquals(f[1].nodes, { far })
    lu.assertEquals(f[1].severity, "error")
    lu.assertEquals(#ofKind(r.findings, "spacing"), 0, "its long link is not a spacing problem as well")
end

function TestCheckStray:testAPointOutsideTheMap()
    local N = net()
    N:lane(straight(1900, 0, 0, 240, 12))
    local out = N:lane({ { 2100, 0 }, { 2100, 12 } })
    local f = ofKind(N:check({ mapSize = 4096 }).findings, "stray")
    lu.assertEquals(#f, 1, "the two linked points are one place")
    lu.assertTrue(hasNode(f[1], out[1]) and hasNode(f[1], out[2]))
    lu.assertStrContains(f[1].text, "außerhalb der Karte")
end

---------------------------------------------------------------------------------------------------------------------
-- 6. reachability, by AutoDrive's own turn rule
---------------------------------------------------------------------------------------------------------------------

TestCheckReach = {}

--- a one-way ring of radius 40 (24 points, 15 deg each, counter-clockwise in x-z) with
---   A on the ring; B at the end of a spur (no way out); E before a turn of 85 deg that AutoDrive refuses (no way
---   out though there is a link back); D on a lane into the ring that nothing leads to; F a dead end (no marker)
local function ringNetwork()
    local N = net()
    local ring = {}
    for i = 0, 23 do
        local a = math.rad(15 * i)
        ring[i] = N:node(40 * math.cos(a), 40 * math.sin(a))
    end
    for i = 0, 23 do N:link(ring[i], ring[(i + 1) % 24]) end
    N:marker(ring[3], "A")
    -- the tangent at ring node i points to angle 15 i + 90 (in x-z); leave outwards 15 deg off it
    local function spur(i, n, outward)
        local a = math.rad(15 * i)
        local px, pz = 40 * math.cos(a), 40 * math.sin(a)
        local ta = a + math.pi / 2 - math.rad(outward)
        local ids, prev = {}, ring[i]
        for k = 1, n do
            ids[k] = N:node(px + 12 * k * math.cos(ta), pz + 12 * k * math.sin(ta))
            N:link(prev, ids[k])
            prev = ids[k]
        end
        return ids, ta
    end
    local b = spur(0, 3, 15)
    N:marker(b[3], "B")
    -- E: two points out from ring node 6, then a turn of 85 deg, then back into ring node 10
    local e, ta = spur(6, 2, 15)
    N:marker(e[1], "E")
    local turn = ta + math.rad(85)
    local ex, ez = N.nodes[e[2]].x + 12 * math.cos(turn), N.nodes[e[2]].z + 12 * math.sin(turn)
    local e3 = N:node(ex, ez)
    N:link(e[2], e3)
    N:link(e3, ring[10])
    -- D: a lane leading into ring node 14 from outside, nothing leads to it
    local a14 = math.rad(15 * 14)
    local tx, tz = -math.sin(a14), math.cos(a14)
    local d1 = N:node(40 * math.cos(a14) - 24 * tx + 6 * math.cos(a14), 40 * math.sin(a14) - 24 * tz + 6 * math.sin(a14))
    local d2 = N:node(40 * math.cos(a14) - 12 * tx + 3 * math.cos(a14), 40 * math.sin(a14) - 12 * tz + 3 * math.sin(a14))
    N:link(d1, d2)
    N:link(d2, ring[14])
    N:marker(d1, "D")
    local f = spur(18, 2, 15)
    -- H: a spur leaving ring node 21 at a turn of about 92 deg (AutoDrive refuses it), the marker at its end: neither
    -- reached nor left (as Feld 10 on the user's map)
    local h = spur(21, 2, 100)
    N:marker(h[2], "H")
    -- J: a spur leaving ring node 9 at about 92 deg, then a second turn of 90 deg two points on, the marker after it
    local j, tj = spur(9, 2, 100)
    local tj2 = tj - math.rad(90)
    local j3 = N:node(N.nodes[j[2]].x + 12 * math.cos(tj2), N.nodes[j[2]].z + 12 * math.sin(tj2))
    N:link(j[2], j3)
    N:marker(j3, "J")
    return N, { ring = ring, b = b, e = e, e3 = e3, d1 = d1, f = f, h = h, j = j, j3 = j3 }
end

local function findingWith(list, id)
    for _, f in ipairs(list) do
        if hasNode(f, id) then return f end
    end
    return nil
end

function TestCheckReach:testAMarkerAtTheEndOfASpurHasNoWayOut()
    local N, ids = ringNetwork()
    local f = findingWith(ofKind(N:check().findings, "reach"), ids.b[3])
    lu.assertNotNil(f)
    lu.assertEquals(f.severity, "error")
    lu.assertStrContains(f.text, "„B“")
    lu.assertStrContains(f.text, "kein Weg hinaus")
end

function TestCheckReach:testATurnAutoDriveRefusesTrapsAMarker()
    local N, ids = ringNetwork()
    local r, g = N:check()
    lu.assertNil(AD.route(g, ids.e[1], ids.ring[3]), "AutoDrive finds no way from E back")
    local f = findingWith(ofKind(r.findings, "reach"), ids.e[1])
    lu.assertNotNil(f)
    lu.assertEquals(f.severity, "error")
    lu.assertStrContains(f.text, "„E“")
    lu.assertStrContains(f.text, "85°")
    lu.assertStrContains(f.text, tostring(ids.e[2]))
end

function TestCheckReach:testAMarkerNothingLeadsTo()
    local N, ids = ringNetwork()
    local f = findingWith(ofKind(N:check().findings, "reach"), ids.d1)
    lu.assertNotNil(f)
    lu.assertEquals(f.severity, "error")
    lu.assertStrContains(f.text, "„D“")
    lu.assertStrContains(f.text, "nicht erreichbar")
end

function TestCheckReach:testADeadEndWithoutAMarker()
    local N, ids = ringNetwork()
    local f = findingWith(ofKind(N:check().findings, "reach"), ids.f[2])
    lu.assertNotNil(f)
    lu.assertEquals(f.severity, "warn")
    lu.assertStrContains(f.text, "Sackgasse")
end

function TestCheckReach:testAMarkerBehindARefusedTurnIsOneFindingNamingTheTurn()
    local N, ids = ringNetwork()
    local r, g = N:check()
    lu.assertNil(AD.route(g, ids.ring[3], ids.h[2]), "AutoDrive finds no way to H")
    local reach = ofKind(r.findings, "reach")
    local f = findingWith(reach, ids.h[2])
    lu.assertNotNil(f)
    lu.assertStrContains(f.text, "„H“")
    lu.assertStrContains(f.text, "nicht erreichbar")
    lu.assertStrContains(f.text, "bei " .. ids.ring[21] .. " ")
    lu.assertStrContains(f.text, "kein Weg hinaus")
    -- the spur's first point is part of it, not a trap of its own
    lu.assertTrue(hasNode(f, ids.h[1]))
    local count = 0
    for _, x in ipairs(reach) do
        if hasNode(x, ids.h[1]) then count = count + 1 end
    end
    lu.assertEquals(count, 1, "one finding for H")
end

function TestCheckReach:testEveryRefusedTurnOnTheWayIsNamed()
    local N, ids = ringNetwork()
    local f = findingWith(ofKind(N:check().findings, "reach"), ids.j3)
    lu.assertNotNil(f)
    lu.assertStrContains(f.text, "„J“")
    lu.assertStrContains(f.text, "bei " .. ids.ring[9] .. " ")
    lu.assertStrContains(f.text, "bei " .. ids.j[2] .. " ")
    lu.assertStrContains(f.text, "90°")
end

function TestCheckReach:testTheMarkerOnTheRingIsFine()
    local N, ids = ringNetwork()
    lu.assertNil(findingWith(ofKind(N:check().findings, "reach"), ids.ring[3]))
end

---------------------------------------------------------------------------------------------------------------------
-- 7. speed
---------------------------------------------------------------------------------------------------------------------

TestCheckSpeed = {}

function TestCheckSpeed:testDensePointsMakeAutoDriveTooFastForACurve()
    -- R 14 m (wide enough for a rig), a point every metre: 4.1 deg each, AutoDrive 30 km/h; the curve allows
    -- sqrt(1.5 * 14) = 4.6 m/s, 16 km/h
    local N = net()
    N:lane(curve(14, 90, 1, 6))
    local r = N:check()
    lu.assertEquals(#ofKind(r.findings, "radius"), 0)
    local f = ofKind(r.findings, "speed")
    lu.assertEquals(#f, 1)
    lu.assertEquals(f[1].severity, "warn")
    lu.assertStrContains(f[1].text, "30 km/h")
    lu.assertIsString(f[1].fix)
end

function TestCheckSpeed:testTooFastInATightCurveIsPartOfTheCurvesFinding()
    -- R 9 m, a point every metre: 6.4 deg each, AutoDrive 27 km/h; the curve allows sqrt(1.5 * 9) = 3.7 m/s, 13 km/h
    local N = net()
    N:lane(curve(9, 90, 1, 6))
    local r = N:check()
    lu.assertEquals(#ofKind(r.findings, "speed"), 0)
    local f = ofKind(r.findings, "radius")
    lu.assertEquals(#f, 1)
    lu.assertStrContains(f[1].text, "27 km/h")
    lu.assertStrContains(f[1].text, "13 km/h")
end

function TestCheckSpeed:testCoarsePointsMakeAutoDriveCrawlNeedlessly()
    -- points 12 m apart turning 22 deg each: AutoDrive 7 km/h, the curve (R about 31 m) allows 24 km/h
    local N = net()
    local pts, x, z, deg = { { 0, 0 } }, 0, 0, 0
    for i = 1, 8 do
        if i > 2 and i < 7 then deg = deg + 22 end
        x, z = x + 12 * math.sin(math.rad(deg)), z + 12 * math.cos(math.rad(deg))
        pts[#pts + 1] = { x, z }
    end
    N:lane(pts)
    local f = ofKind(N:check().findings, "speed")
    lu.assertEquals(#f, 1)
    lu.assertEquals(f[1].severity, "info")
    lu.assertStrContains(f[1].text, "7 km/h")
end

---------------------------------------------------------------------------------------------------------------------
-- 8. data errors
---------------------------------------------------------------------------------------------------------------------

TestCheckData = {}

function TestCheckData:testIncomingWithoutTheMatchingOut()
    local N = net()
    local ids = N:lane(straight(0, 0, 0, 48, 12))
    table.insert(N.nodes[ids[2]].incoming, ids[4])        -- 4 does not lead to 2
    local f = ofKind(N:check().findings, "data")
    lu.assertEquals(#f, 1)
    lu.assertTrue(hasNode(f[1], ids[2]) and hasNode(f[1], ids[4]))
end

function TestCheckData:testALinkToAMissingNode()
    local N = net()
    local ids = N:lane(straight(0, 0, 0, 48, 12))
    local xml = N:xml():gsub("<out>2;", "<out>2,99;")
    local f = ofKind(ADCheck.check(AD.load(xml), { xml = xml }).findings, "data")
    lu.assertEquals(#f, 1)
    lu.assertTrue(hasNode(f[1], ids[1]))
    lu.assertStrContains(f[1].text, "99")
end

function TestCheckData:testTwoNodesAtTheSamePlace()
    local N = net()
    local ids = N:lane(straight(0, 0, 0, 48, 12))
    local twin = N:node(0, 24)
    N:link(twin, ids[4])
    local f = ofKind(N:check().findings, "data")
    lu.assertEquals(#f, 1)
    lu.assertTrue(hasNode(f[1], ids[3]) and hasNode(f[1], twin))
end

function TestCheckData:testTheMapsOwnPointsAtTheSamePlaceAreNoFinding()
    -- the map's traffic system splits a lane into two at one place: two nodes there, both after the same node
    local N = net()
    local ids = N:lane(straight(0, 0, 0, 48, 12), 2)
    local a = N:node(0, 60, 2)
    local b = N:node(0, 60, 2)
    N:link(ids[5], a)
    N:link(ids[5], b)
    N:lane({ { 0, 60 } }, 2)
    lu.assertEquals(#ofKind(N:check().findings, "data"), 0)
end

function TestCheckSpacing:testASmallZigZagIsOnlyAHint()
    local N = net()
    local pts = straight(0, 0, 0, 30, 2)
    pts[8][1] = 0.35
    N:lane(pts)
    local f = ofKind(N:check().findings, "zigzag")
    lu.assertEquals(#f, 1)
    lu.assertEquals(f[1].severity, "info")
end

function TestCheckResult:testEveryWarningAndErrorSaysWhatToDo()
    local nets = {}
    local A = net(); A:lane(curve(4, 90, 1, 6)); nets[#nets + 1] = A
    local B = net()
    local pts = straight(0, 0, 0, 36, 12)
    local after = straight(0, 36, 40, 36, 12)
    for i = 2, #after do pts[#pts + 1] = after[i] end
    B:lane(pts); nets[#nets + 1] = B
    nets[#nets + 1] = (ringNetwork())
    local seen = 0
    for _, N in ipairs(nets) do
        for _, f in ipairs(N:check().findings) do
            if f.severity ~= "info" then
                seen = seen + 1
                lu.assertIsString(f.fix, f.kind .. ": " .. f.text)
                lu.assertTrue(#f.fix > 5, f.text)
            end
        end
    end
    lu.assertTrue(seen >= 5)
end

---------------------------------------------------------------------------------------------------------------------
-- the command line (drive-lab/check.lua) and the user's network
---------------------------------------------------------------------------------------------------------------------

local function luajit()
    local candidates = { (os.getenv("LOCALAPPDATA") or "") .. "/Programs/LuaJIT/bin/luajit.exe", "luajit" }
    for _, c in ipairs(candidates) do
        local f = io.open(c, "rb")
        if f then f:close(); return c end
    end
    return "luajit"
end

--- cmd.exe strips the outer quotes of a command that starts with one: the whole command quoted once more
local function cliCommand(path)
    local cmd = '"' .. luajit() .. '" "' .. LAB .. '/check.lua" "' .. path .. '"'
    if package.config:sub(1, 1) == "\\" then cmd = '"' .. cmd .. '"' end
    return cmd
end

TestCheckCli = {}

function TestCheckCli:testPrintsTheFindingsAsJson()
    local path = LAB .. "/tests/data/check_small.xml"
    local pipe = io.popen(cliCommand(path))
    local out = pipe:read("*a")
    pipe:close()
    local r = Json.decode(out)
    lu.assertNil(r.error, r.error)
    lu.assertEquals(r.mapName, "Check_Map")
    lu.assertIsNumber(r.seconds)
    lu.assertTrue(#r.findings >= 3)
    local kinds = {}
    for _, f in ipairs(r.findings) do kinds[f.kind] = true end
    lu.assertTrue(kinds.radius and kinds.data and kinds.reach, out)
    lu.assertEquals(r.summary.data.count, 1)
end

function TestCheckCli:testAnErrorAsJson()
    local path = LAB .. "/tests/data/does_not_exist.xml"
    local pipe = io.popen(cliCommand(path))
    local out = pipe:read("*a")
    pipe:close()
    lu.assertNotNil(Json.decode(out).error)
end

TestCheckUserNetwork = {}

function TestCheckUserNetwork:testFindsWhatTheUserSees()
    local raw = readFile(USER_FILE)
    if not raw then
        print("  (skipped: the user's AutoDrive_config.xml is not there)")
        return
    end
    local t0 = os.clock()
    local g = AD.load(raw)
    local r = ADCheck.check(g, { xml = raw })
    local seconds = os.clock() - t0
    lu.assertTrue(seconds < 5, "took " .. seconds .. " s")
    -- the two points at x -3700
    local strays = ofKind(r.findings, "stray")
    lu.assertNotNil(findingWith(strays, 6015))
    lu.assertNotNil(findingWith(strays, 9334))
    -- Feld 10 (marker at 9907, reached over 9906 only by a turn of 104 deg) and Feld 11 (9905): no way out
    local reach = ofKind(r.findings, "reach")
    local feld10 = findingWith(reach, 9907)
    lu.assertStrContains(feld10.text, "„Feld 10“")
    lu.assertStrContains(feld10.text, "kein Weg hinaus")
    lu.assertEquals(findingWith(reach, 9906), feld10, "9906 belongs to Feld 10's finding")
    local feld11 = findingWith(reach, 9905)
    lu.assertStrContains(feld11.text, "„Feld 11“")
    lu.assertStrContains(feld11.text, "kein Weg hinaus")
    -- Feld 1 (9030): left only by the 85 deg turn at 9049; reached only over two refused turns, 105 deg at 8995 onto
    -- the road east (9032) and 84 deg at 9043 onto the field's lane (9025). ADNetwork.route agrees: no way in or out.
    lu.assertNil(AD.route(g, 8994, 9030))
    lu.assertNil(AD.route(g, 9030, 8994))
    local feld1 = findingWith(reach, 9030)
    lu.assertStrContains(feld1.text, "„Feld 1“")
    lu.assertStrContains(feld1.text, "bei 9049 ")
    lu.assertStrContains(feld1.text, "bei 8995 ")
    lu.assertStrContains(feld1.text, "bei 9043 ")
    -- the map's own roads (its traffic system, ids up to about 8600) are hints, one per junction: the corners of the
    -- junction at (779, 1061) are one
    local onMap = ofKind(r.findings, "map")
    lu.assertTrue(#onMap > 0)
    local near779 = 0
    for _, f in ipairs(onMap) do
        lu.assertEquals(f.severity, "info")
        if near(f, 779, 1061, 30) then near779 = near779 + 1 end
    end
    lu.assertEquals(near779, 1)
    -- its 66 pairs of points at one place (where it starts two lanes) are none
    lu.assertNil(r.summary.data)
    -- the speed at a tight corner is part of the corner's finding
    for _, f in ipairs(ofKind(r.findings, "speed")) do
        lu.assertNil(findingWith(ofKind(r.findings, "radius"), f.nodes[1]))
    end
    -- a list a human can work through: errors and warnings well below 200 (435 findings before the tuning)
    local work = 0
    for _, f in ipairs(r.findings) do
        if f.severity ~= "info" then work = work + 1 end
    end
    lu.assertTrue(work < 200, work .. " errors and warnings")
    lu.assertTrue(#r.findings < 300, #r.findings .. " findings")
end
