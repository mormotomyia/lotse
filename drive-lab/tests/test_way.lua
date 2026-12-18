--[[
What the player is shown of the way of the rig they sit in (features/way_shown.feature): work.Way, and work.Crews' wayOf as the
mod's scripts/WayShow.lua asks for it.
]]
local lu = require("luaunit")
local Way = require("work.Way")
local Course = require("drive.Course")
local FieldShape = require("work.FieldShape")

TestWay = {}

--- a course along +z: `forwards` m, then (if given) `backwards` m back along the same line
local function course(forwards, backwards)
    local sections = { { reverse = false, points = { { x = 0, z = 0 }, { x = 0, z = forwards } } } }
    if backwards then
        sections[2] = { reverse = true, points = { { x = 0, z = forwards }, { x = 0, z = forwards - backwards } } }
    end
    return Course.new(sections)
end

--- a driver as drive.Driver keeps it: its course, the section it is on, the point of it it is at
local function driver(c, index, hint)
    return { course = c, index = index or 1, hint = hint or 1, isFinished = function(self) return self.index > #self.course.sections end }
end

--- the length of the pieces, and how many points they have
local function measure(pieces)
    local length, points = 0, 0
    for _, p in ipairs(pieces) do
        points = points + p.n
        for i = 2, p.n do length = length + math.sqrt((p.xs[i] - p.xs[i - 1]) ^ 2 + (p.zs[i] - p.zs[i - 1]) ^ 2) end
    end
    return length, points
end

function TestWay:testTheLineIsTheNext100m()
    local pieces = Way.ahead(driver(course(300)), { metres = 100, step = 1 })
    lu.assertEquals(#pieces, 1)
    lu.assertFalse(pieces[1].reverse)
    local length = measure(pieces)
    lu.assertAlmostEquals(length, 100, 0.5)
    lu.assertAlmostEquals(pieces[1].zs[pieces[1].n], 100, 0.5)
end

function TestWay:testItBeginsWhereTheRigIs()
    local c = course(300)
    -- (at the 121st point of the section: 60 m along it, the points are 0.5 m apart)
    local pieces = Way.ahead(driver(c, 1, 121), { metres = 100, step = 1 })
    lu.assertAlmostEquals(pieces[1].zs[1], 60, 1e-6)
    lu.assertAlmostEquals(pieces[1].zs[pieces[1].n], 160, 0.5)
end

function TestWay:testBackwardsIsAPieceOfItsOwn()
    local pieces = Way.ahead(driver(course(20, 30)), { metres = 100, step = 1 })
    lu.assertEquals(#pieces, 2)
    lu.assertFalse(pieces[1].reverse)
    lu.assertTrue(pieces[2].reverse)
    -- (the backwards piece begins where the forwards one ends: no gap at the stop)
    lu.assertAlmostEquals(pieces[2].zs[1], pieces[1].zs[pieces[1].n], 1e-6)
    lu.assertAlmostEquals(measure(pieces), 50, 0.5)
    -- on the second section, it is only that one
    pieces = Way.ahead(driver(course(20, 30), 2, 1), { metres = 100, step = 1 })
    lu.assertEquals(#pieces, 1)
    lu.assertTrue(pieces[1].reverse)
end

function TestWay:testTheMapHasTheWholeWay()
    local c = Course.new({ { reverse = false, points = { { x = 0, z = 0 }, { x = 0, z = 400 }, { x = 300, z = 400 } } },
                           { reverse = true, points = { { x = 300, z = 400 }, { x = 280, z = 400 } } } })
    local pieces = Way.ahead(driver(c, 1, 201), { step = 5 })
    lu.assertEquals(#pieces, 2)
    lu.assertAlmostEquals(measure(pieces), c.length - 100, 1)
    local last = pieces[2]
    lu.assertAlmostEquals(last.xs[last.n], 280, 1e-6)
    lu.assertAlmostEquals(last.zs[last.n], 400, 1e-6)
end

function TestWay:testTheWayToItsPlace()
    local toPlace, after = driver(course(50)), driver(course(300))
    lu.assertIs(Way.driverOf({ driver = after, way = { driver = toPlace } }), toPlace)
    lu.assertIs(Way.driverOf({ driver = after }), after)
    -- (its way to its place is still being worked out: it stands, nothing is shown)
    lu.assertNil(Way.driverOf({ driver = after, way = { job = {} } }))
end

function TestWay:testFewPoints()
    local c = Course.new({ { reverse = false, points = { { x = 0, z = 0 }, { x = 0, z = 1000 }, { x = 1000, z = 1000 } } } })
    local _, points = measure(Way.ahead(driver(c), { metres = 100, step = 1 }))
    lu.assertTrue(points <= 102, points)
    _, points = measure(Way.ahead(driver(c), { step = 5 }))
    lu.assertTrue(points <= 2000 / 5 + 2, points)
    lu.assertTrue(points >= 2000 / 5, points)
end

function TestWay:testItLiesOnTheMap()
    local pieces = Way.ahead(driver(course(20)), { metres = 100, step = 10 })
    -- (the field's frame begins at (100, 50) and is turned a quarter: its +x lies towards the map's -z)
    Way.onMap(pieces, { x = 100, z = 50, yaw = math.pi / 2 })
    lu.assertAlmostEquals(pieces[1].xs[1], 100, 1e-9)
    lu.assertAlmostEquals(pieces[1].zs[1], 50, 1e-9)
    lu.assertAlmostEquals(pieces[1].xs[pieces[1].n], 120, 1e-9)
    lu.assertAlmostEquals(pieces[1].zs[pieces[1].n], 50, 1e-9)
    -- with no frame the course already is on the map
    pieces = Way.onMap(Way.ahead(driver(course(20)), { metres = 100, step = 10 }), nil)
    lu.assertAlmostEquals(pieces[1].zs[pieces[1].n], 20, 1e-9)
end

function TestWay:testNothingWhereNothingIsDriven()
    lu.assertNil(Way.driverOf(nil))
    lu.assertNil(Way.driverOf({}))
    lu.assertNil(Way.driverOf({ driver = driver(course(50)), paused = true }))
    lu.assertNil(Way.driverOf({ driver = driver(course(50), 2) }))
    lu.assertEquals(Way.ahead(driver(course(50), 2), { metres = 100 }), {})
end

---------------------------------------------------------------------------------------------------------------------
-- through work.Crews, with simulated vehicles, as the mod asks
---------------------------------------------------------------------------------------------------------------------

local Work = dofile(LAB .. "/tests/fixture_work.lua")
local Crews = require("work.Crews")
local Order = require("order.Order")

local function mapOf(at)
    local points = {}
    for i, p in ipairs({ { 26.25, -22.5 }, { 26.25, 82.5 }, { -63.75, 82.5 }, { -63.75, -22.5 } }) do
        points[i] = {}
        points[i].x, points[i].z = FieldShape.onMap(at, p[1], p[2])
    end
    return { points = points, width = 7.5, litres = 10, from = at, isFree = function() return true end,
             stands = function(x, z) x, z = FieldShape.seenFrom(at, x, z); return x < 3.75 and x > -41.25 and z > 0 and z < 60 end }
end

--- the fixture's field, turned on the map, its order started, run until the chopper works: -> w, order, crews, at
local function atWork()
    local at = { x = -700, z = 400, yaw = 2 }
    local w = Work.new({ across = 45, length = 60, unloaders = 2, later = true, place = at })
    local game = {}
    function game.rig(id) return w.byId[id] end
    function game.field(order) return order.field.map end
    function game.network() return nil end
    function game.seenFrom() end
    local crews = Crews.new(game)
    local order = Order.new({ field = { id = 7, name = "7", map = mapOf(at) }, work = "chop" })
    order:add({ id = "H", kind = "chopper", capacity = 0 })
    order:add({ id = "A", kind = "loaderWagon", capacity = 32000 })
    order:add({ id = "B", kind = "loaderWagon", capacity = 32000 })
    lu.assertTrue(order:start())
    lu.assertTrue(crews.start(order))
    w.work, w.tick = crews.workOf(order), crews.update
    w:run(600, function() return crews.stateOf(order, "H") == "works" end)
    lu.assertEquals(crews.stateOf(order, "H"), "works", w:explain())
    w:run(5)
    return w, order, crews, at
end

--- how far the first point of a way is from where the rig is on the map
local function fromTheRig(pieces, rig, at)
    local x, z = FieldShape.onMap(at, rig.vehicle.x, rig.vehicle.z)
    return math.sqrt((pieces[1].xs[1] - x) ^ 2 + (pieces[1].zs[1] - z) ^ 2)
end

function TestWay:testOnlyTheRigTheySitIn()
    local w, _, crews, at = atWork()
    local chopper = crews.wayOf("H", { metres = 100, step = 1 })
    local unloader = crews.wayOf("A", { metres = 100, step = 1 })
    lu.assertNotNil(chopper)
    lu.assertNotNil(unloader)
    -- each begins where its own rig is (on the map: the field lies turned), not at the other's
    lu.assertTrue(fromTheRig(chopper, w.byId.H, at) < 3, fromTheRig(chopper, w.byId.H, at))
    lu.assertTrue(fromTheRig(unloader, w.byId.A, at) < 3, fromTheRig(unloader, w.byId.A, at))
    lu.assertTrue(fromTheRig(chopper, w.byId.A, at) > 3)
    lu.assertAlmostEquals(measure(chopper), 100, 1)
    -- one that is in no order
    lu.assertNil(crews.wayOf("X", { metres = 100 }))
end

function TestWay:testNothingForAPausedRig()
    local _, order, crews = atWork()
    lu.assertTrue(crews.pause(order, "B"))
    lu.assertNil(crews.wayOf("B", { metres = 100 }))
    crews.stop(order)
    lu.assertNil(crews.wayOf("H", { metres = 100 }))
end
