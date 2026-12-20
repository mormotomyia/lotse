--[[
A destination on each part of a field, on a way of its own from and to the road (features/field_targets.feature):
network.FieldTargets.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local ADBuild = require("network.ADBuild")
local FieldTargets = require("network.FieldTargets")
local Places = require("order.Places")
local AutoDrive = dofile(LAB .. "/tests/fixture_autodrive.lua")

TestFieldTargets = {}

local function outline(list)
    local out = {}
    for i, q in ipairs(list) do out[i] = { x = q[1], z = q[2] } end
    return out
end
local function field(name, part, x0, x1, z0, z1)
    return { id = name, name = name, part = part, points = outline({ { x0, z0 }, { x1, z0 }, { x1, z1 }, { x0, z1 } }) }
end

--- three parts of field 13, one below the other, a road round all of them, its nearer lane 8 m from the edge
local function parts()
    return { field("13a", true, 0, 200, 0, 140), field("13b", true, 0, 200, 150, 290), field("13c", true, 0, 200, 300, 440) }
end
local function network(oneWay)
    local g = ADBuild.graph()
    AutoDrive.road(g, -8, 208, -8, 448, not oneWay and 3 or nil)
    return g, AutoDrive.new(g)
end

local function nameOf(f) return "Feld " .. f.name end
local function plan(g, fields, made, isFree)
    return FieldTargets.plan(g, fields, { made = made or {}, nameOf = nameOf, isFree = isFree or function() return true end })
end
local function apply(A, g, p) return FieldTargets.apply(A, g, p, "Felder", function() return 0 end) end

--- plans and does it until nothing is left to do, as the game part does -> what was made, the last plan
local function settle(g, A, fields, made, isFree)
    for _ = 1, 4 do
        local p = plan(g, fields, made, isFree)
        made = p.made
        if not p.changes then return made, p end
        lu.assertTrue(apply(A, g, p))
    end
    lu.fail("there is always something left to do")
end

local function markers(g)
    local out = {}
    for i, m in ipairs(g.markers) do out[i] = m.group .. "/" .. m.name end
    return out
end
local function names(list)
    local out = {}
    for i, a in ipairs(list) do out[i] = a.name end
    return out
end
--- the network as text, whatever the order of the links
local function text(g)
    local out = {}
    for i, n in ipairs(g.nodes) do
        local o, c = { unpack(n.out) }, { unpack(n.incoming) }
        table.sort(o)
        table.sort(c)
        out[i] = string.format("%d %.3f %.3f %s / %s", n.id, n.x, n.z, table.concat(o, ","), table.concat(c, ","))
    end
    return table.concat(out, "\n")
end
local function isOn(f, x, z) return Places.distance(f, x, z) == 0 end
local function isNear(a, b, most) return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 < most ^ 2 end

--- the points of a destination's way: { [id] = true }
local function wayOf(g, m)
    local out, count = {}, 0
    for _, n in ipairs(g.nodes) do
        for _, p in ipairs(m.points) do if isNear(n, p, 0.01) then out[n.id], count = true, count + 1 end end
    end
    lu.assertEquals(count, #m.points)
    return out
end

--- the headings of the road where one comes onto the way to the destination, and where one leaves it coming from there, by
--- AutoDrive's rule for turns
local function sides(g, m, node)
    local own, from, onto = wayOf(g, m), {}, {}
    local function heading(a, b) return math.atan2(b.x - a.x, b.z - a.z) end
    local function has(list, id)
        for _, v in ipairs(list) do if v == id then return true end end
        return false
    end
    for _, n in ipairs(g.nodes) do
        if not own[n.id] then
            for _, id in ipairs(n.out) do
                -- (coming along the lane)
                local before = g.byId[n.incoming[1]]
                if own[id] and has(AD.turns(g, n, before.id), id) and AD.route(g, id, node) then from[#from + 1] = heading(before, n) end
            end
            for _, id in ipairs(n.incoming) do
                local on = own[id] and AD.turns(g, n, id)[1]
                if on and AD.route(g, node, id) then onto[#onto + 1] = heading(n, g.byId[on]) end
            end
        end
    end
    return from, onto
end
--- two headings that point against each other
local function against(list) return #list == 2 and math.cos(list[1] - list[2]) < -0.7 end

-- Scenario: Each part has its destination
function TestFieldTargets:testEachPartHasOne()
    local g, A = network()
    local made, last = settle(g, A, parts())
    lu.assertEquals(markers(g), { "Felder/Feld 13a", "Felder/Feld 13b", "Felder/Feld 13c" })
    lu.assertEquals(names(made), { "Feld 13a", "Feld 13b", "Feld 13c" })
    lu.assertEquals(last.without, {})
    for i, m in ipairs(made) do lu.assertTrue(isNear(m, g.byId[g.markers[i].id], 0.01)) end
end

function TestFieldTargets:testOnlyPartsOfAField()
    local g = network()
    local p = plan(g, { field("5", nil, 0, 200, 0, 140), field("N1", nil, 0, 200, 150, 290), field("1+2", nil, 0, 200, 300, 440) })
    lu.assertFalse(p.changes)
    lu.assertEquals(p.add, {})
end

-- Scenario: A rig stands there with all of it on the field
function TestFieldTargets:testOnTheField()
    local g, A = network()
    settle(g, A, parts())
    for i, m in ipairs(g.markers) do
        local f, n = parts()[i], g.byId[m.id]
        lu.assertTrue(isOn(f, n.x, n.z))
        lu.assertTrue(FieldTargets.toEdge(f, n.x, n.z) > 5)
        -- 18 m back along the way
        local left, at, heading = 18, n, nil
        while left > 0.01 do
            lu.assertEquals(#at.incoming, 1)
            local before = g.byId[at.incoming[1]]
            local dx, dz = at.x - before.x, at.z - before.z
            lu.assertTrue(isOn(f, before.x, before.z))
            local h = math.atan2(dx, dz)
            lu.assertTrue(heading == nil or math.cos(h - heading) > math.cos(math.rad(1)), "straight")
            heading, at, left = h, before, left - math.sqrt(dx * dx + dz * dz)
        end
    end
end

-- Scenario: From both sides, to both sides
function TestFieldTargets:testFromBothSidesToBothSides()
    local g, A = network()
    for i, m in ipairs(settle(g, A, parts())) do
        local from, onto = sides(g, m, g.markers[i].id)
        lu.assertTrue(against(from), m.name .. ": from both sides")
        lu.assertTrue(against(onto), m.name .. ": to both sides")
    end
end

function TestFieldTargets:testAOneWayRoad()
    local g, A = network(true)
    local made = settle(g, A, parts())
    lu.assertEquals(#made, 3)
    for i, m in ipairs(made) do
        local from, onto = sides(g, m, g.markers[i].id)
        lu.assertEquals({ #from, #onto }, { 1, 1 })
    end
end

-- Scenario: It is drawn properly
local function checkBends(g, m)
    local own = wayOf(g, m)
    for id in pairs(own) do
        local n = g.byId[id]
        lu.assertEquals(n.flags, AD.FLAG_SUBPRIO)
        for _, a in ipairs(n.incoming) do
            for _, b in ipairs(n.out) do
                if own[a] and own[b] then
                    local p, q = g.byId[a], g.byId[b]
                    local x1, z1, x2, z2 = n.x - p.x, n.z - p.z, q.x - n.x, q.z - n.z
                    local l1, l2 = math.sqrt(x1 ^ 2 + z1 ^ 2), math.sqrt(x2 ^ 2 + z2 ^ 2)
                    local turn = math.acos(math.max(-1, math.min(1, (x1 * x2 + z1 * z2) / (l1 * l2))))
                    lu.assertTrue(math.deg(turn) < 16, string.format("%s: %.1f degrees at once", m.name, math.deg(turn)))
                    -- (as a rig drives it: the circle that touches both pieces in their middles; the chords of a circle of 13 m)
                    lu.assertTrue(turn < 0.02 or math.max(l1, l2) / 2 / math.tan(turn / 2) > 12.5,
                                  string.format("%s: radius %.1f m", m.name, math.max(l1, l2) / 2 / math.tan(turn / 2)))
                end
            end
        end
    end
    -- along the lanes, where it leaves one and where it joins one
    local function along(n, list, what)
        local way, road
        for _, id in ipairs(list) do if own[id] then way = g.byId[id] else road = g.byId[id] end end
        if not way or not road then return end
        local turned = math.atan2(way.x - n.x, way.z - n.z) - math.atan2(road.x - n.x, road.z - n.z)
        lu.assertTrue(math.cos(turned) > math.cos(math.rad(16)), m.name .. ": " .. what .. " along the lane")
    end
    for _, n in ipairs(g.nodes) do
        if not own[n.id] then
            along(n, n.out, "leaves")
            along(n, n.incoming, "joins")
        end
    end
end

function TestFieldTargets:testGentleBends()
    local g, A = network()
    for _, m in ipairs(settle(g, A, parts())) do checkBends(g, m) end
end

function TestFieldTargets:testBesideWhatIsThere()
    local g, A = network()
    local first = settle(g, A, { parts()[1] })[1]
    -- a way of his own where it would be
    local his = { { first.x - 20, first.z }, { first.x, first.z }, { first.x + 20, first.z } }
    local h, B = network()
    h.chain(h.nodes[1], his, 0)
    local made = settle(h, B, parts())
    lu.assertEquals(#made, 3)
    for _, q in ipairs(his) do
        for _, p in ipairs(made[1].points) do lu.assertFalse(isNear(p, { x = q[1], z = q[2] }, 5)) end
    end
    -- and none of them over another part
    for i, m in ipairs(made) do
        for k, f in ipairs(parts()) do
            if k ~= i then for _, p in ipairs(m.points) do lu.assertFalse(isOn(f, p.x, p.z)) end end
        end
    end
end

-- Scenario: Something is in the way
function TestFieldTargets:testSomethingInTheWay()
    local g, A = network()
    local tree = settle(g, A, { parts()[1] })[1]
    local function isFree(x, z, _, long) return not isNear({ x = x, z = z }, tree, long / 2 + 2) end
    local h, B = network()
    local made = settle(h, B, { parts()[1] }, nil, isFree)
    lu.assertEquals(#made, 1)
    for _, p in ipairs(made[1].points) do lu.assertFalse(isNear(p, tree, 2)) end
    -- nowhere free: none
    h, B = network()
    local _, last = settle(h, B, { parts()[1] }, nil, function() return false end)
    lu.assertEquals(last.without, { "13a" })
    lu.assertEquals(h.markers, {})
end

-- Scenario: No place for it
function TestFieldTargets:testNoRoadNear()
    local g = ADBuild.graph()
    AutoDrive.road(g, -8, 208, -150, -8, 3)
    local A = AutoDrive.new(g)
    local made, last = settle(g, A, { parts()[1], parts()[2], field("13d", true, 100, 130, -135, -110) })
    lu.assertEquals(names(made), { "Feld 13a" })
    lu.assertEquals(last.without, { "13b", "13d" })
end

-- Scenario: At the user's fields
function TestFieldTargets:testTheUsersNetwork()
    local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
    local g = AD.parse(f:read("*a"))
    f:close()
    local A = AutoDrive.new(g)
    local function part(name, list) return { id = name, name = name, part = true, points = outline(list) } end
    local fields = {
        part("11a", { { -1043, -1250 }, { -879, -1250 }, { -879, -606 }, { -1150, -606 }, { -1150, -1141 }, { -1043, -1142 } }),
        part("13a", { { 172, -1248 }, { 625, -1248 }, { 624, -594 }, { 172, -594 } }),
        part("19b", { { 1311, 112 }, { 1572, 112 }, { 1572, 332 }, { 1914, 331 }, { 1915, 549 }, { 1311, 549 } }),
    }
    local before = #g.markers
    local made = settle(g, A, fields)
    lu.assertEquals(names(made), { "Feld 11a", "Feld 13a", "Feld 19b" })
    local silo = AD.markerByName(g, "Silage-1").id
    for i, m in ipairs(made) do
        local node = g.markers[before + i].id
        lu.assertTrue(isOn(fields[i], m.x, m.z))
        checkBends(g, m)
        local from, onto = sides(g, m, node)
        lu.assertTrue(against(from) and against(onto), m.name)
        lu.assertNotNil(AD.route(g, silo, node))
        lu.assertNotNil(AD.route(g, node, silo))
    end
end

-- Scenario: A destination the player has made himself
function TestFieldTargets:testHisOwn()
    local g, A = network()
    A:createMapMarker(1, "Feld 13c", false)
    local made = settle(g, A, parts())
    lu.assertEquals(markers(g), { "Felder/Feld 13c", "Felder/Feld 13a", "Felder/Feld 13b" })
    lu.assertEquals(g.markers[1].id, 1)
    lu.assertEquals(names(made), { "Feld 13a", "Feld 13b" })
    -- the field is put together again: his stays, the others go
    made = settle(g, A, { field("13", nil, 0, 200, 0, 440) }, made)
    lu.assertEquals(markers(g), { "Felder/Feld 13c" })
    lu.assertEquals(made, {})
end

function TestFieldTargets:testHisOwnInAFolder()
    local g, A = network()
    A:createMapMarker(1, "feld13C", false)
    g.markers[1].group = "Mais"
    settle(g, A, parts())
    lu.assertEquals(markers(g), { "Mais/feld13C", "Felder/Feld 13a", "Felder/Feld 13b" })
    -- one the Lotse had made, deleted by him, and made anew somewhere else: his now, and the way of the old one goes
    g, A = network()
    local bare = text(g)
    local made = settle(g, A, { parts()[1] })
    g.markers[1].id = 1
    made = settle(g, A, { parts()[1] }, made)
    lu.assertEquals(made, {})
    lu.assertEquals({ #g.markers, g.markers[1].id }, { 1, 1 })
    lu.assertEquals(text(g), bare)
end

-- Scenario: The field is parted in another way, or put together again
function TestFieldTargets:testPutTogetherAgain()
    local g, A = network()
    A:createMapMarker(1, "Hof", false)
    local bare = text(g)
    local made = settle(g, A, parts())
    lu.assertNotEquals(text(g), bare)
    made = settle(g, A, { parts()[1], field("13b", true, 0, 200, 150, 440) }, made)
    lu.assertEquals(markers(g), { "All/Hof", "Felder/Feld 13a", "Felder/Feld 13b" })
    made = settle(g, A, { field("13", nil, 0, 200, 0, 440) }, made)
    lu.assertEquals(markers(g), { "All/Hof" })
    lu.assertEquals(made, {})
    lu.assertEquals(text(g), bare, "the network is as it was")
end

function TestFieldTargets:testPartedInAnotherWay()
    local g, A = network()
    local made = settle(g, A, { field("13a", true, 0, 200, 0, 290), field("13b", true, 0, 200, 300, 440) })
    -- now 13b is another piece, and what was 13b is 13c
    made = settle(g, A, parts(), made)
    lu.assertEquals(names(made), { "Feld 13a", "Feld 13b", "Feld 13c" })
    for i, m in ipairs(made) do lu.assertTrue(isOn(parts()[i], m.x, m.z)) end
    lu.assertEquals(#g.markers, 3)
end

function TestFieldTargets:testItStaysWhereItIs()
    local g, A = network()
    local made = settle(g, A, parts())
    -- he has worked the edge a bit further out: no reason to make it anew
    local now = parts()
    now[1] = field("13a", true, -2, 203, -2, 140)
    lu.assertFalse(plan(g, now, made).changes)
end

-- Scenario: The player draws on
function TestFieldTargets:testHeDrewOn()
    local g, A = network()
    local made = settle(g, A, parts())
    local n = A:createWayPointWithConnections(100, 0, 60, {}, {}, 0, false, false, false, nil, false)
    A:toggleConnectionBetween(g.byId[g.markers[1].id], n, false, false, false)
    local all = #g.nodes
    made = settle(g, A, { parts()[2], parts()[3] }, made)
    lu.assertEquals(markers(g), { "Felder/Feld 13b", "Felder/Feld 13c" })
    lu.assertEquals(names(made), { "Feld 13b", "Feld 13c" })
    lu.assertEquals(#g.nodes, all)
end

-- Scenario: The network or the list changes meanwhile
function TestFieldTargets:testChangedMeanwhile()
    for _, change in ipairs({
        function(A) A:removeWayPoint(1, false) end,
        function(A) A:createMapMarker(3, "Hof", false) end,
        function(A) A:createWayPointWithConnections(0, 0, 0, {}, {}, 0, false, false, false, nil, false) end,
    }) do
        local g, A = network()
        -- (what was planned for is AutoDrive's own list: the markers as they were then)
        local seen = { nodes = g.nodes, byId = g.byId, markers = { unpack(g.markers) } }
        local p = plan(seen, parts())
        change(A)
        local now, calls = text(g), A.calls
        lu.assertFalse(apply(A, seen, p))
        lu.assertEquals({ text(g), A.calls }, { now, calls })
    end
end

-- Scenario: The fields are not known
function TestFieldTargets:testNoFieldsKnown()
    local g, A = network()
    local made = settle(g, A, parts())
    local p = plan(g, {}, made)
    lu.assertFalse(p.changes)
    lu.assertEquals(p.made, made)
end

-- Scenario: The crews do not take it for a road
function TestFieldTargets:testHiddenFromTheCrews()
    local g, A = network()
    A:createMapMarker(1, "Hof", false)
    local bare = text(g)
    local made = settle(g, A, parts())
    local whole = text(g)
    local seen = FieldTargets.without(g, made)
    lu.assertEquals(text(seen), bare)
    lu.assertEquals(names(seen.markers), { "Hof" })
    lu.assertEquals(text(g), whole, "AutoDrive's own network stays as it is")
end
