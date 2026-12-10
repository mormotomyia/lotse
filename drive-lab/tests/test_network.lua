--[[
The road network of AutoDrive (FS25 mod): its waypoint graph as AutoDrive stores it in AutoDrive_config.xml, loaded,
saved, its junctions (AutoDrive's own rules), stop lines before merges, routes (AutoDrive's pathfinding rules), the
command line for the web page (network.lua) and the roundabout as an AutoDrive network.

Fixture tests/data/ad_small.xml (x east, z south):

      6 (-10,-30)
        \
         5 (10,-10)
          \
  1 -> 2 -> 3 -> 4 -> 7 <=> 9 (subprio)       merge at 3 (from 2 and 5), split at 4 (to 7 and 8)
  (-20,0) (10,0) (20,0) (30,0) (40,0) (50,0)   7 <=> 9 dual, 8 -> 10 reverse (10's incoming lacks 8)
                        \
                         8 (40,10) -> 10 (35,15)
]]
local lu = require("luaunit")
local Json = require("Json")
local AD = require("network.ADNetwork")
local ADRoundabout = require("network.ADRoundabout")

local SMALL = LAB .. "/tests/data/ad_small.xml"
local ROUNDABOUT = LAB .. "/tests/data/roundabout_ad.xml"
local USER_FILE = (os.getenv("USERPROFILE") or "") ..
        "/Documents/My Games/FarmingSimulator2025/savegame3/AutoDrive_config.xml"

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function ids(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = v end
    table.sort(out)
    return out
end

--- a small AutoDrive XML from a list of { id, x, z, out = {..}, incoming = {..}, flags }
local function xmlOf(nodes)
    local idT, xT, yT, zT, oT, iT, fT = {}, {}, {}, {}, {}, {}, {}
    for i, n in ipairs(nodes) do
        idT[i], xT[i], yT[i], zT[i] = n[1], string.format("%.3f", n[2]), "0.000", string.format("%.3f", n[3])
        oT[i] = #(n.out or {}) > 0 and table.concat(n.out, ",") or "-1"
        iT[i] = #(n.incoming or {}) > 0 and table.concat(n.incoming, ",") or "-1"
        fT[i] = tostring(n.flags or 0)
    end
    return "<AutoDrive><MapName>Inline</MapName><waypoints><id>" .. table.concat(idT, ",") .. "</id><x>"
            .. table.concat(xT, ",") .. "</x><y>" .. table.concat(yT, ",") .. "</y><z>" .. table.concat(zT, ",")
            .. "</z><out>" .. table.concat(oT, ";") .. "</out><incoming>" .. table.concat(iT, ";")
            .. "</incoming><flags>" .. table.concat(fT, ",") .. "</flags></waypoints></AutoDrive>"
end

---------------------------------------------------------------------------------------------------------------------
-- loading, saving, connection kinds
---------------------------------------------------------------------------------------------------------------------

TestNetworkLoad = {}

function TestNetworkLoad:testLoadsWaypointsAsAutoDriveStoresThem()
    local g = AD.load(SMALL)
    lu.assertEquals(g.mapName, "Test_Map")
    lu.assertEquals(g.version, "3.0.1.4")
    lu.assertEquals(#g.nodes, 10)
    local n3 = g.byId[3]
    lu.assertEquals({ n3.id, n3.x, n3.y, n3.z, n3.flags }, { 3, 20, 100.5, 0, 2 })
    lu.assertEquals(n3.out, { 4 })
    lu.assertEquals(n3.incoming, { 2, 5 })
    lu.assertEquals(g.byId[1].incoming, {}, "-1 means none")
    lu.assertEquals(g.byId[10].out, {})
    lu.assertEquals(g.byId[9].flags, 1)
end

function TestNetworkLoad:testLoadsMapMarkersWithEntitiesAndUmlauts()
    local g = AD.load(SMALL)
    lu.assertEquals(#g.markers, 2)
    lu.assertEquals(g.markers[1], { id = 1, name = "Start", group = "All" })
    lu.assertEquals(g.markers[2], { id = 9, name = "Ende & Ziel", group = "Höfe" })
end

function TestNetworkLoad:testLoadsFromAStringToo()
    local g = AD.load(readFile(SMALL))
    lu.assertEquals(#g.nodes, 10)
end

function TestNetworkLoad:testConnectionKindsByAutoDrivesRules()
    local g = AD.load(SMALL)
    lu.assertEquals(AD.edgeKind(g, 1, 2), "one")
    lu.assertEquals(AD.edgeKind(g, 5, 3), "one")
    lu.assertEquals(AD.edgeKind(g, 7, 9), "dual")
    lu.assertEquals(AD.edgeKind(g, 9, 7), "dual")
    lu.assertEquals(AD.edgeKind(g, 8, 10), "reverse", "out without the matching incoming: driven backwards")
    lu.assertNil(AD.edgeKind(g, 2, 1), "no connection that way")
    local kinds = {}
    for _, e in ipairs(AD.edges(g)) do
        kinds[e.a .. ">" .. e.b] = e.kind .. (e.subPrio and "/sub" or "")
    end
    lu.assertEquals(kinds, { ["1>2"] = "one", ["2>3"] = "one", ["3>4"] = "one", ["4>7"] = "one", ["4>8"] = "one",
                             ["5>3"] = "one", ["6>5"] = "one", ["7>9"] = "dual/sub", ["9>7"] = "dual",
                             ["8>10"] = "reverse" })
end

function TestNetworkLoad:testSaveLoadGivesTheSameGraph()
    local g = AD.load(SMALL)
    local again = AD.load(AD.save(g))
    lu.assertEquals(again.mapName, g.mapName)
    lu.assertEquals(again.version, g.version)
    lu.assertEquals(again.markers, g.markers)
    lu.assertEquals(#again.nodes, #g.nodes)
    for i, n in ipairs(g.nodes) do
        local m = again.nodes[i]
        lu.assertEquals({ m.id, m.x, m.y, m.z, m.flags, m.out, m.incoming },
                { n.id, n.x, n.y, n.z, n.flags, n.out, n.incoming })
    end
end

function TestNetworkLoad:testSaveWritesAutoDrivesFormat()
    local xml = AD.save(AD.load(SMALL))
    lu.assertStrContains(xml, '<?xml version="1.0" encoding="utf-8" standalone="no"?>\r\n<AutoDrive>\r\n')
    lu.assertStrContains(xml, "    <version>3.0.1.4</version>\r\n    <MapName>Test_Map</MapName>\r\n")
    lu.assertStrContains(xml, "        <id>1,2,3,4,5,6,7,8,9,10</id>\r\n")
    lu.assertStrContains(xml, "        <x>-20.000,10.000,20.000,30.000,10.000,-10.000,40.000,40.000,50.000,35.000</x>")
    lu.assertStrContains(xml, "        <out>2;3;4;7,8;3;5;9;10;7;-1</out>\r\n")
    lu.assertStrContains(xml, "        <incoming>-1;1;2,5;3;6;-1;4,9;4;7;-1</incoming>\r\n")
    lu.assertStrContains(xml, "        <flags>0,2,2,2,0,0,0,0,1,0</flags>\r\n")
    lu.assertStrContains(xml, "        <mm2>\r\n            <id>9.000000</id>\r\n            <name>Ende &amp; Ziel</name>"
            .. "\r\n            <group>Höfe</group>\r\n        </mm2>\r\n")
    lu.assertStrContains(xml, "    </mapmarker>\r\n</AutoDrive>\r\n")
end

function TestNetworkLoad:testSaveWritesTheUsersNetworkByteForByte()
    local raw = readFile(USER_FILE)
    if not raw then
        print("  (skipped: the user's AutoDrive_config.xml is not there)")
        return
    end
    local xml = AD.save(AD.load(raw))
    for _, tag in ipairs({ "waypoints", "mapmarker" }) do
        local pattern = "    <" .. tag .. ">.-</" .. tag .. ">\r\n"
        lu.assertEquals(xml:match(pattern), raw:match(pattern), tag .. " as AutoDrive wrote it")
    end
end

---------------------------------------------------------------------------------------------------------------------
-- junctions
---------------------------------------------------------------------------------------------------------------------

TestNetworkJunctions = {}

function TestNetworkJunctions:testMergeAndSplitByAutoDrivesRules()
    local g = AD.load(SMALL)
    local found = {}
    for _, j in ipairs(AD.junctions(g)) do
        table.insert(found, j.kind .. " " .. j.node)
    end
    -- 7 has incoming {4, 9} but is "single to dual" (Specialization.lua getWayPointsInRange): no merge
    lu.assertEquals(found, { "merge 3", "split 4" })
end

function TestNetworkJunctions:testAJunctionKnowsItsBranches()
    local g = AD.load(SMALL)
    local js = AD.junctions(g)
    lu.assertEquals({ js[1].node, js[1].x, js[1].z, ids(js[1].incoming), ids(js[1].outgoing) }, { 3, 20, 0, { 2, 5 }, { 4 } })
    lu.assertEquals({ js[2].node, ids(js[2].incoming), ids(js[2].outgoing) }, { 4, { 3 }, { 7, 8 } })
end

function TestNetworkJunctions:testADualRoadTJunctionIsMergeAndSplit()
    local g = AD.load(xmlOf({
        { 1, 0, 0, out = { 2 }, incoming = { 2 } },
        { 2, 10, 0, out = { 1, 3, 4 }, incoming = { 1, 3, 4 } },
        { 3, 20, 0, out = { 2 }, incoming = { 2 } },
        { 4, 10, 10, out = { 2 }, incoming = { 2 } },
    }))
    local found = {}
    for _, j in ipairs(AD.junctions(g)) do
        table.insert(found, j.kind .. " " .. j.node)
    end
    lu.assertEquals(found, { "merge 2", "split 2" })
end

function TestNetworkJunctions:testAStraightDualRoadHasNoJunctions()
    local g = AD.load(xmlOf({
        { 1, 0, 0, out = { 2 }, incoming = { 2 } },
        { 2, 10, 0, out = { 1, 3 }, incoming = { 1, 3 } },
        { 3, 20, 0, out = { 2 }, incoming = { 2 } },
    }))
    lu.assertEquals(AD.junctions(g), {})
end

---------------------------------------------------------------------------------------------------------------------
-- stop lines
---------------------------------------------------------------------------------------------------------------------

TestNetworkStopLines = {}

local function byBranch(lines)
    local out = {}
    for _, s in ipairs(lines) do out[s.branch] = s end
    return out
end

function TestNetworkStopLines:testAYMergeHasAStopLineOnEachBranch()
    -- both branches meet at 45 deg: a 3 m wide front stays 1.5 + 1.5 + 0.5 m off the other one 3.5 / sin 45 m back
    local g = AD.load(SMALL)
    local lines = byBranch(AD.stopLines(g, { width = 3, front = 4, swing = 0.5 }))
    lu.assertNotNil(lines[2])
    lu.assertNotNil(lines[5])
    local want = 3.5 / math.sin(math.rad(45))
    lu.assertAlmostEquals(lines[2].dist, want, 0.05)
    lu.assertAlmostEquals(lines[5].dist, want, 0.05)
    lu.assertEquals(lines[2].node, 3)
    lu.assertAlmostEquals(lines[2].x, 20 - want, 0.05)
    lu.assertAlmostEquals(lines[2].z, 0, 1e-6)
    lu.assertAlmostEquals(lines[5].x, 20 - want * math.cos(math.rad(45)), 0.05)
    lu.assertAlmostEquals(lines[5].z, -want * math.sin(math.rad(45)), 0.05)
    lu.assertAlmostEquals(lines[2].refDist, want + 4, 0.05, "where the vehicle's reference point stops")
    lu.assertTrue(lines[2].clear)
end

function TestNetworkStopLines:testAWiderVehicleWaitsFurtherBack()
    local g = AD.load(SMALL)
    local lines = byBranch(AD.stopLines(g, { width = 5 }))
    lu.assertAlmostEquals(lines[2].dist, (2.5 + 2.5 + 0.5) / math.sin(math.rad(45)), 0.05)
end

function TestNetworkStopLines:testTheyAreComputedAtLoad()
    local g = AD.load(SMALL)
    lu.assertEquals(#g.junctions, 2)
    lu.assertEquals(#g.stopLines, 2)
end

---------------------------------------------------------------------------------------------------------------------
-- routes
---------------------------------------------------------------------------------------------------------------------

TestNetworkRoute = {}

function TestNetworkRoute:testARouteFollowsTheOneWays()
    local g = AD.load(SMALL)
    local r = AD.route(g, 1, 9)
    lu.assertEquals(r.nodes, { 1, 2, 3, 4, 7, 9 })
    lu.assertEquals(r.points[1], { x = -20, z = 0 })
    lu.assertAlmostEquals(r.length, 70, 1e-6)
    lu.assertNil(AD.route(g, 9, 1), "against the one-ways there is none")
end

function TestNetworkRoute:testAReverseConnectionMayTurnSharply()
    -- 4 -> 8 -> 10 turns 90 deg at 8: allowed because 8 -> 10 is driven backwards (GraphManager prepareWayPoints)
    local g = AD.load(SMALL)
    lu.assertEquals(AD.route(g, 1, 10).nodes, { 1, 2, 3, 4, 8, 10 })
end

function TestNetworkRoute:testNoTurnSharperThan80DegAtANode()
    local function tee(x4, z4)
        return AD.load(xmlOf({
            { 1, 0, 0, out = { 2 }, incoming = { 2 } },
            { 2, 10, 0, out = { 1, 3, 4 }, incoming = { 1, 3, 4 } },
            { 3, 20, 0, out = { 2 }, incoming = { 2 } },
            { 4, x4, z4, out = { 2 }, incoming = { 2 } },
        }))
    end
    lu.assertNil(AD.route(tee(10, 10), 1, 4), "90 deg at node 2")
    lu.assertEquals(AD.route(tee(20, 8), 1, 4).nodes, { 1, 2, 4 }, "39 deg")
end

function TestNetworkRoute:testSubPrioRoadsCost20Times()
    local function net()
        return AD.load(xmlOf({
            { 1, 0, 0, out = { 2, 5 } },
            { 2, 10, 0, out = { 3 }, incoming = { 1 }, flags = 1 },
            { 3, 20, 0, out = { 4 }, incoming = { 2 }, flags = 1 },
            { 4, 30, 0, incoming = { 3, 6 } },
            { 5, 10, 5, out = { 6 }, incoming = { 1 } },
            { 6, 20, 5, out = { 4 }, incoming = { 5 } },
        }))
    end
    lu.assertEquals(AD.route(net(), 1, 4).nodes, { 1, 5, 6, 4 }, "round the subprio road")
    lu.assertEquals(AD.route(net(), 1, 4, { subPrioFactor = 1 }).nodes, { 1, 2, 3, 4 })
end

---------------------------------------------------------------------------------------------------------------------
-- the command line for the page
---------------------------------------------------------------------------------------------------------------------

TestNetworkCli = {}

local function luajit()
    local candidates = { (os.getenv("LOCALAPPDATA") or "") .. "/Programs/LuaJIT/bin/luajit.exe", "luajit" }
    for _, c in ipairs(candidates) do
        local f = io.open(c, "rb")
        if f then f:close(); return c end
    end
    return "luajit"
end

local function runNetworkCli(argsText)
    local cmd = '"' .. luajit() .. '" "' .. LAB .. '/network.lua" ' .. argsText
    if package.config:sub(1, 1) == "\\" then
        cmd = '"' .. cmd .. '"'
    end
    local pipe = io.popen(cmd)
    local out = pipe:read("*a")
    pipe:close()
    return out
end

function TestNetworkCli:testWritesThePagesJson()
    local r = Json.decode(runNetworkCli('"' .. SMALL .. '"'))
    lu.assertEquals(r.mapName, "Test_Map")
    lu.assertEquals(#r.nodes, 10)
    lu.assertEquals(r.nodes[3], { id = 3, x = 20, z = 0, flags = 2 })
    lu.assertEquals(#r.edges, 9, "the dual pair once")
    local dual = 0
    for _, e in ipairs(r.edges) do
        if e.kind == "dual" then
            dual = dual + 1
            lu.assertEquals({ e.a, e.b }, { 7, 9 })
        end
    end
    lu.assertEquals(dual, 1)
    lu.assertEquals(r.markers[2], { id = 9, name = "Ende & Ziel", group = "Höfe", x = 50, z = 0 })
    lu.assertEquals(#r.junctions, 2)
    lu.assertEquals(r.junctions[1], { node = 3, kind = "merge", x = 20, z = 0 })
    lu.assertEquals(#r.stopLines, 2)
    lu.assertEquals(r.stopLines[1].node, 3)
    lu.assertNotNil(r.stopLines[1].dist)
    lu.assertEquals(r.bounds, { minX = -20, maxX = 50, minZ = -30, maxZ = 15 })
end

function TestNetworkCli:testShowsTheJunctionAreasAndTheirStopLines()
    -- lesson 3: the junction areas (stop lines before them, decided by tests 2026-12-10), for the page to draw
    local r = Json.decode(runNetworkCli('"' .. LAB .. '/networks/kreuzung.xml"'))
    lu.assertEquals(#r.junctionAreas, 1)
    local a = r.junctionAreas[1]
    lu.assertEquals(a.id, 1)
    lu.assertEquals(a.kind, "area")
    lu.assertTrue(#a.nodes > 8)
    lu.assertTrue(#a.polygon >= 3)
    lu.assertNotNil(a.bounds.minX)
    lu.assertEquals(#r.areaStopLines, 4)
    for _, s in ipairs(r.areaStopLines) do
        lu.assertEquals(s.area, 1)
        lu.assertTrue(math.max(math.abs(s.x), math.abs(s.z)) > 12, "before the crossing")
        lu.assertNotNil(s.dist)
        lu.assertNotNil(s.node)
    end
    -- today's stop lines stay as they were
    lu.assertEquals(#r.stopLines, 12)
end

function TestNetworkCli:testReadsStdin()
    local r = Json.decode(runNetworkCli('< "' .. SMALL .. '"'))
    lu.assertEquals(#r.nodes, 10)
end

function TestNetworkCli:testBrokenInputComesBackAsAnError()
    local path = os.tmpname()
    if package.config:sub(1, 1) == "\\" and path:sub(1, 1) == "\\" then
        path = (os.getenv("TEMP") or ".") .. path
    end
    local f = assert(io.open(path, "wb"))
    f:write("<AutoDrive><waypoints></AutoDrive>")
    f:close()
    local r = Json.decode(runNetworkCli('"' .. path .. '"'))
    os.remove(path)
    lu.assertNotNil(r.error)
end

---------------------------------------------------------------------------------------------------------------------
-- the roundabout as an AutoDrive network
---------------------------------------------------------------------------------------------------------------------

TestNetworkRoundabout = {}

function TestNetworkRoundabout:testTheFileIsWhatTheToolWrites()
    lu.assertEquals(readFile(ROUNDABOUT), AD.save(ADRoundabout.build()))
    lu.assertEquals(readFile(LAB .. "/networks/roundabout.xml"), readFile(ROUNDABOUT))
end

function TestNetworkRoundabout:testFourEntriesMergeAndFourExitsSplit()
    local g = AD.load(ROUNDABOUT)
    local merges, splits = 0, 0
    for _, j in ipairs(g.junctions) do
        local r = math.sqrt(j.x * j.x + j.z * j.z)
        lu.assertAlmostEquals(r, 20, 0.01, "on the ring")
        if j.kind == "merge" then merges = merges + 1 else splits = splits + 1 end
        lu.assertEquals(#j.incoming + #j.outgoing, 3)
    end
    lu.assertEquals(merges, 4)
    lu.assertEquals(splits, 4)
end

function TestNetworkRoundabout:testEveryConnectionIsOneWay()
    for _, e in ipairs(AD.edges(AD.load(ROUNDABOUT))) do
        lu.assertEquals(e.kind, "one")
    end
end

function TestNetworkRoundabout:testTheRingRunsCounterClockwiseOnTheMap()
    -- at the east point (x > 0, z ~ 0) the ring goes north (-z)
    local g = AD.load(ROUNDABOUT)
    local best
    for _, n in ipairs(g.nodes) do
        local r = math.sqrt(n.x * n.x + n.z * n.z)
        if math.abs(r - 20) < 0.01 and n.x > 0 and (best == nil or math.abs(n.z) < math.abs(best.z)) then
            best = n
        end
    end
    local nxt = g.byId[best.out[1]]
    lu.assertTrue(nxt.z < best.z)
end

function TestNetworkRoundabout:testWaypointsAreCloseOnCurves()
    local g = AD.load(ROUNDABOUT)
    for _, e in ipairs(AD.edges(g)) do
        local a, b = g.byId[e.a], g.byId[e.b]
        local l = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
        local onArmLine = (math.abs(a.x) > 29.6 or math.abs(a.z) > 29.6) and (math.abs(b.x) > 29.6 or math.abs(b.z) > 29.6)
        lu.assertTrue(l > 0.5 and l <= (onArmLine and 12 or 3.01), string.format("%d->%d %.2f m", e.a, e.b, l))
    end
end

function TestNetworkRoundabout:testMarkersAtTheArmEnds()
    local g = AD.load(ROUNDABOUT)
    local at = {}
    for _, m in ipairs(g.markers) do
        local n = g.byId[m.id]
        at[m.name] = { n.x, n.z }
    end
    -- the outbound lane's end, 3.5 m right of the arm's centre line (x east, z south)
    lu.assertEquals(at, { Ost = { 140, 3.5 }, Nord = { 3.5, -140 }, West = { -140, -3.5 }, ["Süd"] = { -3.5, 140 } })
end

function TestNetworkRoundabout:testAStopLineOnEveryEntry()
    local g = AD.load(ROUNDABOUT)
    local onEntries = 0
    for _, s in ipairs(g.stopLines) do
        local r = math.sqrt(s.x * s.x + s.z * s.z)
        if r > 21 then
            -- on the entry curve: before the merge, clear of the ring (its middle line 20 m round the centre)
            onEntries = onEntries + 1
            lu.assertTrue(s.dist > 2 and s.dist < 16, "inside the entry curve: " .. s.dist)
            lu.assertTrue(r - 20 >= 3.5 - 0.05, "clear of the ring: " .. r)
            lu.assertTrue(s.clear)
        end
    end
    lu.assertEquals(onEntries, 4)
end

function TestNetworkRoundabout:testSouthToNorthGoesTheRightWayRound()
    local g = AD.load(ROUNDABOUT)
    local r = AD.route(g, AD.markerByName(g, "Süd").id, AD.markerByName(g, "Nord").id)
    lu.assertNotNil(r)
    -- counter-clockwise on the map: from the south past the east to the north, never west
    local east, west = false, false
    local lastTheta
    for _, p in ipairs(r.points) do
        local rr = math.sqrt(p.x * p.x + p.z * p.z)
        if math.abs(rr - 20) < 0.01 then
            if p.x > 15 then east = true end
            if p.x < -15 then west = true end
            local theta = math.atan2(p.z, p.x)
            if lastTheta then
                local d = theta - lastTheta
                if d > math.pi then d = d - 2 * math.pi elseif d < -math.pi then d = d + 2 * math.pi end
                lu.assertTrue(d < 0, "theta falls round the ring")
            end
            lastTheta = theta
        end
    end
    lu.assertTrue(east)
    lu.assertFalse(west)
    local last = r.points[#r.points]
    lu.assertAlmostEquals(last.z, -140, 0.01)
end

---------------------------------------------------------------------------------------------------------------------
-- the user's network (skipped when the file is not there)
---------------------------------------------------------------------------------------------------------------------

TestNetworkUserFile = {}

function TestNetworkUserFile:testLoadsTheUsersNetworkFast()
    local raw = readFile(USER_FILE)
    if not raw then
        print("  (skipped: the user's AutoDrive_config.xml is not there)")
        return
    end
    local t0 = os.clock()
    local g = AD.load(raw)
    local seconds = os.clock() - t0
    lu.assertEquals(g.mapName, "Flat_Acres_4X_map")
    -- (the user keeps playing and editing the network: no exact counts)
    lu.assertTrue(#g.nodes >= 9000, "nodes: " .. #g.nodes)
    lu.assertTrue(#g.markers >= 40, "markers: " .. #g.markers)
    local merges, splits = 0, 0
    for _, j in ipairs(g.junctions) do
        if j.kind == "merge" then merges = merges + 1 else splits = splits + 1 end
    end
    print(string.format("  user network: %d nodes, %d markers, %d merges, %d splits, %d stop lines, load %.3f s",
            #g.nodes, #g.markers, merges, splits, #g.stopLines, seconds))
    lu.assertTrue(merges > 0 and splits > 0)
    lu.assertTrue(#g.stopLines > 0)
    lu.assertTrue(seconds < 1.0, string.format("load with junctions and stop lines took %.3f s", seconds))
end
