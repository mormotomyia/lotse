--[[
A field with corners missing is worked in parts (features/field_in_parts.feature): work.FieldShape.parts and next, and the crew
that goes from one part to the next (work.FieldWork, work.Crews; a mower: work.Mowing).
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local FieldAccess = require("network.FieldAccess")
local FieldShape = require("work.FieldShape")
local Places = require("order.Places")
local Rows = require("team.Rows")

TestFieldParts = {}

local function polygon(list, yaw)
    local out, s, c = {}, math.sin(yaw or 0), math.cos(yaw or 0)
    for i, p in ipairs(list) do out[i] = { x = p[1] * c + p[2] * s, z = -p[1] * s + p[2] * c } end
    return out
end

local function areaOf(points)
    local a = 0
    for i, p in ipairs(points) do
        local q = points[i % #points + 1]
        a = a + p.x * q.z - q.x * p.z
    end
    return math.abs(a) / 2
end

--- the parts' sizes, narrow side first, the narrowest part first; together they are the whole field
local function sizes(points)
    local parts, why = FieldShape.parts(points)
    lu.assertNotNil(parts, why)
    local out, area = {}, 0
    for n, part in ipairs(parts) do
        local r = assert(FieldShape.rectangle(part))
        out[n] = { math.floor(r.across + 0.5), math.floor(r.length + 0.5) }
        area = area + areaOf(part)
    end
    table.sort(out, function(a, b) return a[1] * a[2] < b[1] * b[2] end)
    -- (but for a tip a metre wide where an edge is a little askew)
    lu.assertAlmostEquals(area, areaOf(points), 0.003 * areaOf(points))
    return out
end

local L = { { 0, 0 }, { 200, 0 }, { 200, 300 }, { 80, 300 }, { 80, 120 }, { 0, 120 } }

-- Scenario: Cut where a corner comes in
function TestFieldParts:testAnL()
    -- (the other way: 80 x 120 and 120 x 300)
    lu.assertEquals(sizes(polygon(L)), { { 120, 180 }, { 120, 200 } })
    lu.assertEquals(sizes(polygon({ { 0, 0 }, { 200, 0 }, { 200, 300 }, { 0, 300 } })), { { 200, 300 } })
end

function TestFieldParts:testTurned()
    for _, yaw in ipairs({ 0.5, 1.4, -2 }) do lu.assertEquals(sizes(polygon(L, yaw)), { { 120, 180 }, { 120, 200 } }) end
end

--- fields of the user's game (Flat Acres 4X, savegame3), as they lie on the ground
local FIELD_11A = { { -1043, -1238 }, { -1042, -1250 }, { -879, -1250 }, { -879, -606 }, { -1150, -606 }, { -1150, -1141 }, { -1043, -1142 } }
local FIELD_14A = { { 1029, -1238 }, { 1029, -1252 }, { 1395, -1251 }, { 1395, -772 }, { 786, -772 }, { 786, -1059 }, { 1028, -1060 } }
local FIELD_19B = { { 1311, 122 }, { 1311, 112 }, { 1572, 112 }, { 1572, 332 }, { 1914, 331 }, { 1915, 549 }, { 1311, 549 } }
local FIELD_22 = { { -370, 1082 }, { -370, 1075 }, { 51, 1075 }, { 52, 1175 }, { 150, 1175 }, { 150, 1912 }, { -471, 1912 }, { -471, 1174 }, { -370, 1174 } }
function TestFieldParts:testTheUsersFields()
    for _, f in ipairs({ FIELD_11A, FIELD_14A, FIELD_19B, FIELD_22 }) do
        local parts = assert(FieldShape.parts(polygon(f)))
        lu.assertEquals(#parts, 2)
        for _, p in ipairs(parts) do lu.assertTrue(assert(FieldShape.rectangle(p)).across > 95) end
    end
end

-- Scenario: Several corners missing
function TestFieldParts:testTwoCorners()
    lu.assertEquals(sizes(polygon({ { 80, 0 }, { 300, 0 }, { 300, 100 }, { 400, 100 }, { 400, 400 }, { 0, 400 }, { 0, 101 }, { 80, 101 } })),
                    { { 100, 220 }, { 299, 400 } })
end

function TestFieldParts:testAStep()
    lu.assertEquals(#sizes(polygon({ { 0, 0 }, { 100, 0 }, { 100, 100 }, { 200, 100 }, { 200, 200 }, { 300, 200 }, { 300, 320 }, { 0, 320 } })), 3)
    -- (a U: the two legs and what joins them)
    lu.assertEquals(#sizes(polygon({ { 0, 0 }, { 100, 0 }, { 100, 200 }, { 200, 200 }, { 200, 0 }, { 300, 0 }, { 300, 300 }, { 0, 300 } })), 3)
end

-- Scenario: What cannot be cut into rectangles
function TestFieldParts:testNotCut()
    for _, list in ipairs({ { { 0, 0 }, { 300, 0 }, { 0, 300 } }, { { 0, 0 }, { 200, 0 }, { 200, 300 }, { 160, 300 }, { 160, 40 }, { 0, 40 } } }) do
        local parts, why, code = FieldShape.parts(polygon(list))
        lu.assertNil(parts)
        lu.assertStrContains(why, "the field is not a rectangle")
        lu.assertEquals(code, "notRectangular")
    end
end

--- the maize of the L on the map, looked at
local function mapOf(q)
    local points = polygon(L)
    return { points = points, width = 7.5, litres = 10, from = q.from, isFree = q.isFree or function() return true end,
             stands = function(x, z) return Places.distance({ points = points }, x, z) == 0 and not (q.cut and q.cut(x, z)) end }
end

-- Scenario: The nearest part first
function TestFieldParts:testTheNearestFirst()
    for _, at in ipairs({ { 190, 310, 290 }, { -10, 10, 10 } }) do
        local field, rest = FieldShape.next(mapOf({ from = { x = at[1], z = at[2] } }))
        lu.assertNotNil(field, rest)
        lu.assertEquals(#rest, 1)
        lu.assertEquals({ field.roundsCut, field.openAround, field.strip }, { 0, 20, 4 })
        -- (a place of that part, seen from its frame, is on it)
        local E = Rows.edge(field)
        local x, z = FieldShape.seenFrom(field.at, 150, at[3])
        lu.assertTrue(Rows.isInside(E, { x = x, z = z }))
        x, z = FieldShape.seenFrom(field.at, 150, 300 - at[3])
        lu.assertFalse(Rows.isInside(E, { x = x, z = z }))
    end
end

function TestFieldParts:testWhatIsCutAlready()
    -- (the leg is harvested)
    local map = mapOf({ from = { x = 190, z = 310 }, cut = function(_, z) return z > 119 end })
    local field, rest = FieldShape.next(map)
    lu.assertNotNil(field, rest)
    lu.assertEquals(rest, {})
    lu.assertEquals(field.beside, {}, "nothing stands there any more")
    map.stands = function() return false end
    local none, _, code = FieldShape.next(map)
    lu.assertNil(none)
    lu.assertEquals(code, "nothingStands")
end

-- Scenario: The part beside it still stands
function TestFieldParts:testWhatStandsBeside()
    -- a hut beyond the edge at x = 200, beside the leg
    local map = mapOf({ from = { x = 190, z = 310 }, isFree = function(x, z) return not (x > 205 and x < 222 and z > 200 and z < 230) end })
    local field = assert(FieldShape.next(map))
    lu.assertEquals(field.openAround, 20, "open all the same")
    local E = Rows.edge(field)
    local function isBeside(x, z)
        x, z = FieldShape.seenFrom(field.at, x, z)
        for _, p in ipairs(field.beside) do if Places.distance({ points = p }, x, z) == 0 then return true end end
        return false
    end
    lu.assertTrue(isBeside(150, 60), "the other part")
    lu.assertTrue(isBeside(212, 215), "the hut")
    lu.assertFalse(isBeside(212, 290))
    lu.assertFalse(isBeside(150, 118), "the strip round this part is driven on")
    for _, p in ipairs(field.beside) do
        for _, c in ipairs(p) do
            lu.assertFalse(c.x > E.x0 + 0.01 and c.x < E.x1 - 0.01 and c.z > E.z0 + 0.01 and c.z < E.z1 - 0.01, "on the part itself")
        end
    end
    -- no gate with a track through what lies there: a road round the whole field
    local function ring()
        local g, n = { nodes = {}, byId = {}, markers = {} }, 0
        -- (its corners rounded: a vehicle has to get round them)
        local corners = {}
        for _, c in ipairs({ { 225, -25, -90 }, { 225, 325, 0 }, { -25, 325, 90 }, { -25, -25, 180 } }) do
            for a = 0, 90, 15 do
                corners[#corners + 1] = { c[1] + 35 * math.cos(math.rad(c[3] + a)), c[2] + 35 * math.sin(math.rad(c[3] + a)) }
            end
        end
        for i, a in ipairs(corners) do
            local b = corners[i % #corners + 1]
            local long = math.max(10, math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2))
            for k = 0, math.floor(long / 10 + 0.5) - 1 do
                n = n + 1
                local node = { id = n, x = a[1] + (b[1] - a[1]) * k / math.floor(long / 10 + 0.5), y = 0, z = a[2] + (b[2] - a[2]) * k / math.floor(long / 10 + 0.5), out = {}, incoming = {}, flags = 0 }
                g.nodes[n], g.byId[n] = node, node
            end
        end
        for i, node in ipairs(g.nodes) do
            node.out[1], node.incoming[1] = i % n + 1, (i - 2) % n + 1
            node.out[2], node.incoming[2] = node.incoming[1], node.out[1]
        end
        return g
    end
    local g = FieldAccess.inFrame(ring(), field.at)
    local hx, hz = FieldShape.seenFrom(field.at, 200, 215)
    local q = { edge = E, silo = 1, near = { x = hx, z = hz }, radius = 8, back = 12 }
    local free = assert(FieldAccess.find(g, q))
    q.beside = field.beside
    local clear = assert(FieldAccess.find(g, q))
    local function onMap(G) local x, z = FieldShape.onMap(field.at, G.x + 12 * math.sin(G.yaw), G.z + 12 * math.cos(G.yaw)) return x, z end
    lu.assertTrue(isBeside(onMap(free.gate)), "nearest the hut, if nobody minds it")
    lu.assertFalse(isBeside(onMap(clear.gate)))
end

-- Scenario: A whole L by road
function TestFieldParts:testAWholeLByRoad()
    local Parts = dofile(LAB .. "/tests/fixture_parts.lua")
    local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
    local network = AD.parse(f:read("*a"))
    f:close()
    local n = network.byId[AD.markerByName(network, "Silage-1").id]
    -- 260 m by 200 m, the corner at x = 800, z = -1534.5 missing (120 m by 70 m); the rigs on the side of the smaller part
    local points = {}
    for i, p in ipairs({ { 800, -1464.5 }, { 920, -1464.5 }, { 920, -1534.5 }, { 1060, -1534.5 }, { 1060, -1334.5 }, { 800, -1334.5 } }) do
        points[i] = { x = p[1], z = p[2] }
    end
    local quarter = math.pi / 2
    local w, _, crews, game = Parts.new({ points = points, network = network, silo = { id = "s", name = "Silage", x = n.x, z = n.z, kind = "trigger" },
                                          starts = { { x = 782, z = -1399.5, yaw = quarter }, { x = 760, z = -1403.5, yaw = quarter }, { x = 755, z = -1449.5, yaw = quarter } } })
    w:run(6000, function() return w.work.phase == "done" end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    lu.assertEquals(#w.works, 2)
    lu.assertNil(w.touched)
    lu.assertEquals(w.lost, 0)
    lu.assertTrue(w.crop:share() > 0.99, w.crop:share())
    lu.assertEquals(game.hired, { "H", "A", "B" }, "once")
    w:run(1)
    table.sort(game.let)
    lu.assertEquals(game.let, { "A", "B", "H" }, "at the end")
    lu.assertTrue(w.chopper.wants.fold)
    lu.assertNotNil(crews)
    -- what was driven down of the other part: nothing but where the first round comes out onto the strip before its corner
    lu.assertTrue(w.drivenDown < 30, w.drivenDown .. " " .. table.concat(w.log, "; "))
end

-- Scenario: To their places at the next part
function TestFieldParts:testToTheirPlacesAtAPart()
    local Around, Vehicles = require("work.Around"), require("sim.Vehicles")
    local function rig(p) return Vehicles.rig(p, { tractor = "fendt1050", trailer = "cargos750" }) end
    local function chopper(p) return Vehicles.chopper(p, { headerWidth = 7.5 }) end
    local function box(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
    local function corners(b)
        local s, c, h, out = math.sin(b.yaw), math.cos(b.yaw), b.width / 2, {}
        for i, q in ipairs({ { b.front, h }, { b.front, -h }, { -b.rear, -h }, { -b.rear, h } }) do
            out[i] = { x = b.x + s * q[1] + c * q[2], z = b.z + c * q[1] - s * q[2] }
        end
        return out
    end
    --- the way of a vehicle round the part `c` to a place, another one standing there
    local function way(c, make, at, goal, other, room)
        local v, boxes, ground = make(at), {}, { c.maize, c.beside }
        for _, b in ipairs(v:outline()) do boxes[#boxes + 1] = b end
        for _, b in ipairs(make(goal):outline()) do boxes[#boxes + 1] = b end
        for _, b in ipairs(other:outline()) do ground[#ground + 1] = corners(b) end
        for _, b in ipairs(Around.walls(c.edge, 20, c.gate, boxes, room)) do ground[#ground + 1] = b end
        return (Around.find(v, make, goal, { edge = c.edge, open = 20, ground = ground, gap = 0.4 }))
    end
    local quarter = math.pi / 2
    -- 130 m by 119 m, the other part beyond z = 123; the gate 30 m from the corner one comes round
    local c = { edge = { x0 = -130, x1 = 7.75, z0 = -4, z1 = 123 }, maize = box(-126, 3.75, 0, 119), beside = box(-126, 74, 123.5, 260),
                gate = { x = 7.75, z = 26, yaw = quarter, road = 30 } }
    local place, its = { x = 38.75, z = 26, yaw = -quarter }, { x = 9.5, z = 22, yaw = -quarter }
    local stands, waits = { x = -57, z = -40.5, yaw = 0 }, { x = -57, z = -18, yaw = 0 }
    lu.assertNil(way(c, rig, stands, place, chopper(its)), "not while the chopper stands in the track")
    lu.assertNotNil(way(c, rig, stands, place, chopper(waits)))
    lu.assertNotNil(way(c, chopper, waits, its, rig(place)), "the chopper after it")
    -- the last part, the one harvested before lies beyond z = -4: the rig stands on that, 69 m off
    c = { edge = { x0 = -140.25, x1 = 7.75, z0 = -4, z1 = 134 }, maize = box(-136.25, 3.75, 0, 130), gate = { x = -34.75, z = 134, yaw = 0, road = 30 } }
    place, stands, waits = { x = -34.75, z = 164.5, yaw = math.pi }, { x = -38, z = -73, yaw = quarter }, { x = -23, z = -60, yaw = 0 }
    lu.assertNil(way(c, rig, stands, place, chopper(waits)), "as if a wall were beside it")
    lu.assertNotNil(way(c, rig, stands, place, chopper(waits), 15))
end

-- Scenario: A road on the other side of the field
function TestFieldParts:testARoadBehindTheField()
    local Alone = require("team.Alone")
    local field = { across = 130, length = 130, width = 7.5, headland = 0, strip = 4, pattern = "spiral", gate = { x = -35, z = 134, yaw = 0, road = 30 } }
    --- it stands there: may it look for another way from where it is
    local function from(x, z, yaw)
        local crew = { field = field, rigs = { { x = x, z = z, yaw = yaw } }, rigDrivers = { { sectionIndex = function() return 1 end, isFinished = function() return false end, s = 3 } },
                       ways = { { course = { sections = { { length = 100 } } } } } }
        return Alone.from(crew, 1)
    end
    lu.assertNotNil(from(-60, 60, 0), "on the field")
    lu.assertNotNil(from(-35 + require("team.Round").DEFAULTS.roadLane, 150, math.pi), "in its lane before the gate")
    lu.assertNil(from(-133, -201, math.pi / 2), "on a road beyond the other side: it drives on")
end

-- Scenario: A meadow with a corner missing
function TestFieldParts:testAMeadow()
    local Crews, Order, Vehicles, Grass = require("work.Crews"), require("order.Order"), require("sim.Vehicles"), require("world.Grass")
    local points = polygon({ { 0, 0 }, { 300, 0 }, { 300, 500 }, { 140, 500 }, { 140, 200 }, { 0, 200 } })
    local onMap = Vehicles.mower({ x = 320, z = -15, yaw = 0 })
    local grass = { Grass.new({ x0 = 0, x1 = 300, z0 = 0, z1 = 200 }), Grass.new({ x0 = 140, x1 = 300, z0 = 200, z1 = 500 }) }
    local frame
    local rig = { id = "M", name = "M", speed = 15 / 3.6, state = {}, reads = {}, make = function(pose) return Vehicles.mower(pose) end }
    rig.vehicle = Vehicles.mower(onMap:pose())
    local function read()
        local x, z, yaw = onMap.x, onMap.z, onMap.yaw
        if frame then x, z = FieldShape.seenFrom(frame, x, z); yaw = yaw - frame.yaw end
        rig.vehicle:place({ x = x, z = z, yaw = yaw, speed = onMap.speed })
        rig.state.pose = rig.vehicle:pose()
    end
    read()
    local game, lowered, folds, works = { let = {} }, nil, 0, {}
    function game.rig() return rig end
    function game.letGo(id) game.let[#game.let + 1] = id end
    function game.field() return { points = points, stands = function(x, z) return grass[1]:stands(x, z) or grass[2]:stands(x, z) end } end
    function game.seenFrom(_, at) frame = at; read() end
    function game.read(r, dt)
        read()
        if r.wants and r.wants.lower then lowered = (lowered or 0) + dt else lowered = nil end
        r.reads.down = lowered ~= nil and lowered >= 1
    end
    function game.apply(r, dt)
        if r.command then onMap:step(dt, r.command) end
        if r.reads.down then for _, b in ipairs(onMap:toolBoxes()) do grass[1]:mow(b) grass[2]:mow(b) end end
    end
    local crews = Crews.new(game)
    local order = Order.new({ field = { id = "9", name = "9" }, work = "mow" })
    order:add({ id = "M", kind = "mower" })
    lu.assertTrue(order:start())
    lu.assertEquals({ crews.start(order) }, { true })
    local t = 0
    while not crews.isDone(order) and t < 3 * 3600 do
        local work = crews.workOf(order)
        if works[#works] ~= work then works[#works + 1] = work end
        local folded = rig.wants and rig.wants.fold
        crews.update(0.05)
        if rig.wants and rig.wants.fold and not folded then folds = folds + 1 end
        t = t + 0.05
        lu.assertNil(crews.why(order, "M"))
    end
    lu.assertTrue(crews.isDone(order), "after " .. t .. " s")
    lu.assertEquals({ #works, folds, #grass[1]:uncut(), #grass[2]:uncut() }, { 2, 1, 0, 0 })
    lu.assertEquals(game.let, { "M" })
end
