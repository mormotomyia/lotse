--[[
A destination in AutoDrive for each part of a field (features/field_targets.feature): network.FieldTargets.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local ADBuild = require("network.ADBuild")
local FieldTargets = require("network.FieldTargets")

TestFieldTargets = {}

local function box(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
local function field(name, part, ...) return { id = name, name = name, part = part, points = box(...) } end

--- a ring of one-way road round (x0 .. x1, z0 .. z1), a point every 10 m: one gets from everywhere to everywhere. Its corners are
--- cut off, so that no turn is sharper than AutoDrive takes
local function ring(g, x0, x1, z0, z1)
    local points = {}
    local function side(ax, az, bx, bz)
        local n = math.floor(math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2) / 10 + 0.5)
        for i = 0, n do points[#points + 1] = { ax + (bx - ax) * i / n, az + (bz - az) * i / n } end
    end
    side(x0 + 10, z0, x1 - 10, z0)
    side(x1, z0 + 10, x1, z1 - 10)
    side(x1 - 10, z1, x0 + 10, z1)
    side(x0, z1 - 10, x0, z0 + 10)
    local first = g.add(points[1][1], points[1][2])
    local last = g.chain(first, { unpack(points, 2) })
    g.link(last, first)
end

--- three parts of field 13, one below the other, 200 m wide, a road round all of them 8 m from the edge
local function parts()
    return { field("13a", true, 0, 200, 0, 100), field("13b", true, 0, 200, 110, 210), field("13c", true, 0, 200, 220, 320) }
end
local function network()
    local g = ADBuild.graph()
    ring(g, -8, 208, -8, 328)
    return g
end

local function plan(g, fields, made)
    return FieldTargets.plan(g.plain and g.plain() or g, fields, { folder = "Felder", made = made or {},
                                                                  nameOf = function(f) return "Feld " .. f.name end })
end

--- does what the plan says, as the game part does
local function apply(g, p)
    for _, i in ipairs(p.sort) do g.markers[i].group = "Felder" end
    for _, i in ipairs(p.remove) do table.remove(g.markers, i) end
    for _, a in ipairs(p.add) do g.markers[#g.markers + 1] = { id = a.node, name = a.name, group = "Felder" } end
end

--- the point of the road along the upper edge that is nearest to x
local function onRoad(g, x)
    local best
    for _, n in ipairs(g.nodes) do if n.z == -8 and (not best or math.abs(n.x - x) < math.abs(best.x - x)) then best = n end end
    return best
end

local function names(list)
    local out = {}
    for i, a in ipairs(list) do out[i] = a.name end
    return out
end

--- m from a place to the edge of a box
local function toEdge(b, n)
    local dx, dz = math.max(b[1].x - n.x, n.x - b[2].x), math.max(b[1].z - n.z, n.z - b[3].z)
    if dx <= 0 and dz <= 0 then return math.min(-dx, -dz) end
    return math.sqrt(math.max(dx, 0) ^ 2 + math.max(dz, 0) ^ 2)
end

-- Scenario: Each part has its destination
function TestFieldTargets:testEachPartHasOne()
    local g = network()
    local p = plan(g, parts())
    lu.assertEquals(names(p.add), { "Feld 13a", "Feld 13b", "Feld 13c" })
    lu.assertEquals({ p.remove, p.sort, p.without }, { {}, {}, {} })
    lu.assertEquals(names(p.made), names(p.add))
    for i, a in ipairs(p.add) do
        local n = g.byId[a.node]
        lu.assertAlmostEquals(toEdge(parts()[i].points, n), 8, 0.1)
        lu.assertEquals({ p.made[i].x, p.made[i].z }, { n.x, n.z })
    end
    -- and once they are there, there is nothing to do
    apply(g, p)
    lu.assertFalse(plan(g, parts(), p.made).changes)
    lu.assertTrue(p.changes)
end

function TestFieldTargets:testOnlyPartsOfAField()
    local g = network()
    local p = plan(g, { field("5", nil, 0, 200, 0, 100), field("N1", nil, 0, 200, 110, 210), field("1+2", nil, 0, 200, 220, 320) })
    lu.assertEquals(p.add, {})
    lu.assertFalse(p.changes)
end

-- Scenario: Where it lies
function TestFieldTargets:testNearestToTheEdge()
    local g = network()
    -- a track from the road onto the first part and back onto the road: a point of it lies right at the edge
    local from, to = onRoad(g, 51), onRoad(g, 110)
    g.chain(from, { { 60, -1 }, { 68, 12 }, { 78, 16 }, { 88, 12 }, { 95, 2 } }, 0, nil)
    g.link(g.nodes[#g.nodes], to)
    local p = plan(g, parts())
    lu.assertEquals({ g.byId[p.add[1].node].x, g.byId[p.add[1].node].z }, { 60, -1 })
end

function TestFieldTargets:testNoDeadEnd()
    local g = network()
    -- a track onto the field that ends there, one way and both ways: AutoDrive does not get away again
    local road = onRoad(g, 51)
    g.chain(road, { { 58, -3 }, { 64, 0 } })
    local last = g.chain(road, { { 59, -4 } })
    g.link(last, road)
    -- and one nobody gets to
    local alone = g.add(100, 0)
    g.link(alone, road)
    local p = plan(g, parts())
    lu.assertAlmostEquals(toEdge(parts()[1].points, g.byId[p.add[1].node]), 8, 0.1)
end

function TestFieldTargets:testNotOnAnotherField()
    local g = ADBuild.graph()
    -- the only road leads over the second part, 10 m from the first one and more
    ring(g, 20, 180, 112, 200)
    local p = plan(g, { parts()[1], parts()[2] })
    lu.assertEquals(names(p.add), { "Feld 13b" })
    lu.assertEquals(p.without, { "13a" })
end

function TestFieldTargets:testOneForEachPoint()
    local g = network()
    local first = plan(g, parts())
    g.marker(g.byId[first.add[1].node], "Hof")
    local p = plan(g, parts())
    lu.assertNotEquals(p.add[1].node, first.add[1].node)
    lu.assertAlmostEquals(toEdge(parts()[1].points, g.byId[p.add[1].node]), 8, 0.1)
    local seen = {}
    for _, a in ipairs(p.add) do
        lu.assertNil(seen[a.node])
        seen[a.node] = true
    end
end

--- the user's network, and two of his parts (11a is an L)
function TestFieldTargets:testTheUsersNetwork()
    local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
    local g = AD.parse(f:read("*a"))
    f:close()
    local function outline(list)
        local out = {}
        for i, q in ipairs(list) do out[i] = { x = q[1], z = q[2] } end
        return out
    end
    local fields = {
        { id = "11a", name = "11a", part = true, points = outline({ { -1043, -1250 }, { -879, -1250 }, { -879, -606 }, { -1150, -606 }, { -1150, -1141 }, { -1043, -1142 } }) },
        { id = "19b", name = "19b", part = true, points = outline({ { 1311, 112 }, { 1572, 112 }, { 1572, 332 }, { 1914, 331 }, { 1915, 549 }, { 1311, 549 } }) },
    }
    local nodes = #g.nodes
    local p = plan(g, fields)
    lu.assertEquals(names(p.add), { "Feld 11a", "Feld 19b" })
    local silo = AD.markerByName(g, "Silage-1").id
    for i, a in ipairs(p.add) do
        lu.assertTrue(FieldTargets.toEdge(fields[i], g.byId[a.node].x, g.byId[a.node].z) < 12)
        local there = assert(AD.route(g, silo, a.node))
        -- (on from where it came from: AutoDrive's rule for turns counts there too)
        local before = there.nodes[#there.nodes - 1]
        lu.assertEquals(AD.edgeKind(g, before, a.node) ~= "reverse", true)
        local away = false
        for _, id in ipairs(AD.turns(g, g.byId[a.node], before)) do away = away or AD.route(g, id, silo) ~= nil end
        lu.assertTrue(away)
    end
    lu.assertEquals(#g.nodes, nodes)
end

-- Scenario: No road near a part
function TestFieldTargets:testNoRoadNear()
    local g = ADBuild.graph()
    ring(g, -8, 208, -120, -8)
    local p = plan(g, parts())
    lu.assertEquals(names(p.add), { "Feld 13a" })
    lu.assertEquals(p.without, { "13b", "13c" })
end

-- Scenario: A destination the player has made himself
function TestFieldTargets:testHisOwn()
    local g = network()
    g.marker(g.nodes[1], "Feld 13c")
    local p = plan(g, parts())
    lu.assertEquals(names(p.add), { "Feld 13a", "Feld 13b" })
    lu.assertEquals(p.sort, { 1 })
    lu.assertEquals(names(p.made), { "Feld 13a", "Feld 13b" })
    apply(g, p)
    lu.assertEquals(g.markers[1], { id = g.nodes[1].id, name = "Feld 13c", group = "Felder" })
    lu.assertFalse(plan(g, parts(), p.made).changes)
    -- the field is put together again: his stays, the others go
    p = plan(g, { field("13", nil, 0, 200, 0, 320) }, p.made)
    apply(g, p)
    lu.assertEquals(names(g.markers), { "Feld 13c" })
end

function TestFieldTargets:testHisOwnInAFolder()
    local g = network()
    g.marker(g.nodes[1], "feld13C")
    g.markers[1].group = "Mais"
    local p = plan(g, parts())
    lu.assertEquals(names(p.add), { "Feld 13a", "Feld 13b" })
    lu.assertEquals(p.sort, {})
    -- one the Lotse had made, deleted by him, and made anew somewhere else: his now
    g = network()
    p = plan(g, parts())
    apply(g, p)
    g.markers[2].id = g.nodes[1].id
    p = plan(g, parts(), p.made)
    lu.assertFalse(p.changes)
    lu.assertEquals(names(p.made), { "Feld 13a", "Feld 13c" })
end

-- Scenario: The field is parted in another way, or put together again
function TestFieldTargets:testPutTogetherAgain()
    local g = network()
    g.marker(g.nodes[1], "Hof")
    local p = plan(g, parts())
    apply(g, p)
    p = plan(g, { field("13a", true, 0, 200, 0, 100), field("13b", true, 0, 200, 110, 320) }, p.made)
    lu.assertEquals(p.add, {})
    lu.assertEquals(p.remove, { 4 })
    lu.assertEquals(names(p.made), { "Feld 13a", "Feld 13b" })
    apply(g, p)
    p = plan(g, { field("13", nil, 0, 200, 0, 320) }, p.made)
    lu.assertEquals(p.remove, { 3, 2 }, "the last one first: the places of the others in the list stay")
    apply(g, p)
    lu.assertEquals(names(g.markers), { "Hof" })
    lu.assertEquals(p.made, {})
end

function TestFieldTargets:testPartedInAnotherWay()
    local g = network()
    local p = plan(g, { field("13a", true, 0, 200, 0, 250), field("13b", true, 0, 200, 260, 320) })
    apply(g, p)
    -- now 13b is another piece, and what was 13b is 13c
    local now = parts()
    local q = plan(g, now, p.made)
    lu.assertEquals(names(q.add), { "Feld 13b", "Feld 13c" })
    lu.assertEquals(q.remove, { 2 })
    apply(g, q)
    for _, m in ipairs(g.markers) do
        for _, f in ipairs(now) do
            if m.name == "Feld " .. f.name then lu.assertAlmostEquals(toEdge(f.points, g.byId[m.id]), 8, 0.1) end
        end
    end
    lu.assertFalse(plan(g, now, q.made).changes)
end

function TestFieldTargets:testItStaysWhereItIs()
    local g = network()
    local p = plan(g, parts())
    apply(g, p)
    -- another point is a little nearer now (he has worked the edge a bit further out): no reason to move it
    local now = parts()
    now[1] = field("13a", true, 0, 203, 0, 100)
    lu.assertFalse(plan(g, now, p.made).changes)
    -- he drew a road nearer to another part than to its own: the only one there is, so it stays too
    local h = ADBuild.graph()
    ring(h, 210, 400, 0, 320)
    local two = { field("13a", true, 0, 170, 0, 320), field("13b", true, 180, 205, 0, 320) }
    p = plan(h, two)
    lu.assertEquals(#p.add, 2)
    apply(h, p)
    lu.assertFalse(plan(h, two, p.made).changes)
end

-- Scenario: The fields are not known
function TestFieldTargets:testNoFieldsKnown()
    local g = network()
    local p = plan(g, parts())
    apply(g, p)
    local q = plan(g, {}, p.made)
    lu.assertFalse(q.changes)
    lu.assertEquals(q.made, p.made)
end
