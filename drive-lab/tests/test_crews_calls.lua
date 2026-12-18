--[[
The table of calls the order window has for whoever drives (order.Desk's CREWS; features/crew_in_game.feature): work.Crews,
with simulated vehicles (fixture_work.lua) as the game part would hand them over.
]]
local lu = require("luaunit")
local Work = dofile(LAB .. "/tests/fixture_work.lua")
local Crews = require("work.Crews")
local Order = require("order.Order")
local FieldShape = require("work.FieldShape")

TestCrewsCalls = {}

--- a bunker silo as order.Places has it, its near end at (x, z), 45 m long along +x, 11.5 m wide; closed: the end whose
--- wall the game's ray hits (team.SiloEnds)
local function bunkerSilo(x, z, closed)
    local area = { sx = x, sz = z, wx = x, wz = z - 11.5, hx = x + 45, hz = z }
    return { id = "b", name = "Fahrsilo", x = x + 22.5, z = z - 5.75, kind = "bunker",
             bunker = { area = area, hitsItself = function(ray) return closed ~= nil and ray.closes == closed end } }
end

--- the user's network (savegame3)
local userNetwork
local function theNetwork()
    if not userNetwork then
        local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
        userNetwork = require("network.ADNetwork").parse(f:read("*a"))
        f:close()
    end
    return userNetwork
end

--- the silo of lesson 6 (a bunker silo open at both ends beyond the marker "Silage-2" of the user's network), or the user's
--- unloading trigger at the marker "Silage-1"
local function theSilo(kind)
    local AD = require("network.ADNetwork")
    if kind == "bunker" then
        local Lab = require("Lab")
        local world6 = { area = { sx = 895, sz = -1137.25, wx = 895, wz = -1148.75, hx = 940, hz = -1137.25 }, open = { front = true, back = true } }
        return { id = "b", name = "Fahrsilo", x = 917.5, z = -1143, kind = "bunker", bunker = { area = world6.area, hitsItself = Lab.bunkerRay(world6) } }
    end
    local n = theNetwork().byId[AD.markerByName(theNetwork(), "Silage-1").id]
    return { id = "s", name = "Silage", x = n.x, z = n.z, kind = "trigger" }
end

--- the field of the fixture as the map has it (TestFieldWork.testAFieldOfTheMap)
local function mapOf(at)
    local points = {}
    for i, p in ipairs({ { 26.25, -22.5 }, { 26.25, 82.5 }, { -63.75, 82.5 }, { -63.75, -22.5 } }) do
        points[i] = {}
        points[i].x, points[i].z = FieldShape.onMap(at, p[1], p[2])
    end
    return { points = points, width = 7.5, litres = 10, from = at, isFree = function() return true end,
             stands = function(x, z) x, z = FieldShape.seenFrom(at, x, z); return x < 3.75 and x > -41.25 and z > 0 and z < 60 end }
end

--- a world of the fixture, an order for its field with its rigs, and the crews: -> w, order, crews, game
local function world(q)
    q = q or {}
    local at = q.place or { x = -700, z = 400, yaw = 2 }
    local w = Work.new({ across = 45, length = 60, unloaders = q.unloaders or 2, later = true, place = at, fills = q.fills })
    local game = { let = {}, hired = {}, paused = {} }
    function game.hire(r)
        if q.hireFails == r.id then return false, "as many helpers as the game allows are at work" end
        game.hired[#game.hired + 1] = r.id
        return true
    end
    function game.pauses(r) game.paused[#game.paused + 1] = r.id end
    function game.rig(id)
        if id == "X" then return nil, "it is not a vehicle that drives itself" end
        return w.byId[id]
    end
    function game.field(order) return order.field.map end
    function game.network() return q.network end
    function game.seenFrom(_, from) w.seenAt = from end
    function game.letGo(id) game.let[#game.let + 1] = id end
    local crews = Crews.new(game)
    local order = Order.new({ field = { id = 7, name = "7", map = q.map or mapOf(at) }, work = q.work or "chop" })
    order:add({ id = "H", kind = q.harvester or "chopper", capacity = 0 })
    for k = 1, q.unloaders or 2 do order:add({ id = string.char(64 + k), kind = "loaderWagon", capacity = 32000 }) end
    order.silo = q.silo
    return w, order, crews, game
end

--- started through the table: the fixture runs what crews.start made
local function started(w, order, crews)
    lu.assertTrue(order:start())
    local ok, why = crews.start(order)
    lu.assertTrue(ok, why)
    w.work, w.tick = crews.workOf(order), crews.update
end

function TestCrewsCalls:testStartedItWorksTheField()
    local w, order, crews, game = world()
    started(w, order, crews)
    local said = {}
    w:run(1200, function()
        for _, id in ipairs({ "H", "A", "B" }) do said[tostring(crews.stateOf(order, id))] = true end
        return crews.isDone(order)
    end)
    lu.assertTrue(crews.isDone(order), w:explain() .. " seen from " .. tostring(w.seenAt))
    lu.assertNil(w.touched)
    lu.assertEquals(w.lost, 0)
    lu.assertTrue(w.crop:share() > 0.99, w.crop:share() .. " " .. w.work.field.at.x .. " " .. w.work.field.at.z .. " " .. w.work.field.at.yaw)
    lu.assertEquals(said, { waits = true, toField = true, works = true, ["nil"] = true })
    w:run(1)
    lu.assertEquals(game.let, { "H", "A", "B" })
    lu.assertEquals(game.hired, { "H", "A", "B" })
    lu.assertNil(crews.stateOf(order, "A"))
end

--- a helper of the game for each rig: one that cannot be hired, and none is
function TestCrewsCalls:testAHelperCannotBeHired()
    local _, order, crews, game = world({ hireFails = "B" })
    lu.assertTrue(order:start())
    local ok, why = crews.start(order)
    lu.assertFalse(ok)
    lu.assertEquals(why, "B: as many helpers as the game allows are at work")
    lu.assertEquals(game.let, { "H", "A", "B" })
    lu.assertFalse(crews.isDone(order))
end

function TestCrewsCalls:testWhatItDoesNotStart()
    local function why(q, more)
        local _, order, crews = world(q)
        if more then more(order) end
        local ok, because = crews.start(order)
        lu.assertFalse(ok)
        return because
    end
    lu.assertEquals(why({ harvester = "combine", work = "thresh" }), "only forage harvesters are driven so far")
    -- (features/mowing.feature: one mower so far, no rakes)
    lu.assertEquals(why({ harvester = "rake", work = "mow" }), "rakes are not driven yet")
    lu.assertEquals(why({ harvester = "mower", work = "mow" }, function(order) order:add({ id = "M2", kind = "mower" }) end),
            "only one mower is driven so far")
    lu.assertEquals(why({}, function(order) order:remove("H") end), "noHarvesterChop")
    lu.assertEquals(why({}, function(order) order:remove("A"); order:remove("B") end), "noUnloader")
    lu.assertEquals(why({}, function(order) order:remove("B"); order:add({ id = "X", kind = "tipper", capacity = 20000 }) end),
            "X: it is not a vehicle that drives itself")
    -- a bunker silo: where its walls stand is not known, or it is closed at one end (features/bunker_silo_ends.feature)
    lu.assertEquals(why({ silo = { id = "b", name = "Fahrsilo", x = 0, z = 0, kind = "bunker" } }), "Fahrsilo: where its walls stand is not known")
    lu.assertEquals(why({ silo = bunkerSilo(0, 0, "back") }),
            "the bunker silo is closed at one end: the Lotse only drives through bunker silos open at both ends")
end

function TestCrewsCalls:testPauseGoOnReplaceStop()
    local w, order, crews, game = world()
    started(w, order, crews)
    w:run(600, function() return w.crop:share() > 0.15 end)
    local ok, why = crews.pause(order, "H")
    lu.assertFalse(ok)
    lu.assertEquals(why, "the chopper cannot be paused yet")
    lu.assertTrue(crews.pause(order, "B"))
    lu.assertEquals(game.paused, { "B" })
    lu.assertNil(crews.stateOf(order, "B"))
    lu.assertEquals(crews.stateOf(order, "A"), "works")
    -- (no silo: nobody can take over; it keeps its place)
    crews.replace(order, "B")
    w:run(20)
    lu.assertTrue(crews.goOn(order, "B", "asBefore"))
    lu.assertEquals(game.hired, { "H", "A", "B", "B" })
    w:run(20)
    lu.assertNotNil(crews.stateOf(order, "B"))
    crews.stop(order)
    lu.assertEquals(game.let, { "H", "A", "B" })
    lu.assertNil(crews.stateOf(order, "A"))
    lu.assertFalse(crews.isDone(order))
    for _ = 1, 10 / w.dt do w:step() end
    for _, r in ipairs(w.vehicles) do lu.assertNil(r.command); lu.assertAlmostEquals(r.vehicle.speed, 0, 0.05) end
end

function TestCrewsCalls:testWhichSilosItReaches()
    local AD = require("network.ADNetwork")
    local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
    local network = AD.parse(f:read("*a"))
    f:close()
    local _, _, crews = world({ network = network })
    local silage = network.byId[AD.markerByName(network, "Silage-1").id]
    lu.assertNil(crews.reaches({ id = 7 }, { id = "s", name = "Silage", x = silage.x + 10, z = silage.z }))
    lu.assertFalse(crews.reaches({ id = 7 }, { id = "f", name = "Far off", x = 1e5, z = 1e5 }))
    -- a bunker silo beyond the marker: open at both ends it may be reached, closed at one end it is not
    lu.assertNil(crews.reaches({ id = 7 }, bunkerSilo(silage.x + 36, silage.z + 5.75)))
    lu.assertFalse(crews.reaches({ id = 7 }, bunkerSilo(silage.x + 36, silage.z + 5.75, "front")))
    local _, _, without = world()
    lu.assertFalse(without.reaches({ id = 7 }, { id = "s", name = "Silage", x = silage.x, z = silage.z }))
    -- and why not, in words for the window
    lu.assertEquals({ without.reaches({ id = 7 }, { id = "s", name = "Silage", x = silage.x, z = silage.z }) },
                    { false, "no AutoDrive network" })
    lu.assertEquals({ crews.reaches({ id = 7 }, { id = "f", name = "Far off", x = 1e5, z = 1e5 }) },
                    { false, "AutoDrive has no marker near Far off: set one where the crop is unloaded" })
    lu.assertEquals({ crews.reaches({ id = 7 }, bunkerSilo(silage.x + 36, silage.z + 5.75, "front")) },
                    { false, "the bunker silo is closed at one end: the Lotse only drives through bunker silos open at both ends" })
end

--- a rig put into a running order (the user, 2026-12-15); joining at work by road: TestFieldWork.testOneMoreJoinsTheCrewAtWork
function TestCrewsCalls:testARigPutIntoARunningOrder()
    local w, order, crews = world()
    order:remove("B")
    started(w, order, crews)
    w:step()
    order:add({ id = "B", kind = "loaderWagon", capacity = 32000 })
    lu.assertTrue(crews.add(order, "B"))
    lu.assertTrue(crews.add(order, "B"))
    order:add({ id = "C", kind = "chopper", capacity = 0 })
    local ok, why = crews.add(order, "C")
    lu.assertFalse(ok)
    lu.assertEquals(why, "only unloaders can join a crew at work so far")
    w:run(1200, function() return crews.isDone(order) end)
    lu.assertTrue(crews.isDone(order), w:explain())
    lu.assertNil(w.touched)
    lu.assertEquals(w.lost, 0)
    -- (at work, without a silo, there is no way it could come to the crew)
    local w2, order2, crews2 = world()
    order2:remove("B")
    started(w2, order2, crews2)
    w2:run(600, function() return w2.crop:share() > 0.05 end)
    order2:add({ id = "B", kind = "loaderWagon", capacity = 32000 })
    ok, why = crews2.add(order2, "B")
    lu.assertFalse(ok)
    lu.assertEquals(why, "a crew at work takes one more only if there is a silo")
end

--- an order whose silo is a bunker silo open at both ends: the full ones drive through it and tip while they drive; meanwhile the
--- window says they unload (the lab's silo of lesson 6, beyond the marker "Silage-2" of the user's network)
function TestCrewsCalls:testAnOrderWithABunkerSilo()
    local w, order, crews = world({ network = theNetwork(), silo = theSilo("bunker"), place = { x = 1026.25, z = -1424.5, yaw = 0 } })
    started(w, order, crews)
    local tipped, said = 0, {}
    w:run(1500, function()
        for _, u in ipairs(w.unloaders) do
            if u.wants.tip then
                tipped = tipped + 1
                said[tostring(crews.stateOf(order, u.id))] = true
            end
        end
        return crews.isDone(order)
    end)
    lu.assertTrue(crews.isDone(order), w:explain() .. "\n" .. tostring(crews.why(order, "A")))
    lu.assertTrue(tipped > 0)
    lu.assertEquals(said, { unloads = true })
    lu.assertNil(w.touched)
    lu.assertEquals(w.lost, 0)
end

--- why a crew or a rig stands, in words for the window (crews.why): what work.FieldWork says
function TestCrewsCalls:testWhyItStands()
    local w, order, crews = world()
    lu.assertNil(crews.why(order, "A"), "not at work: nothing to say")
    started(w, order, crews)
    lu.assertNil(crews.why(order, "A"))
    w:run(600, function() return w.crop:share() > 0.05 end)
    -- a rig of its own
    w.work:rig("B").trouble = "nothing takes the crop where it stands"
    lu.assertEquals(crews.why(order, "B"), "nothing takes the crop where it stands")
    lu.assertNil(crews.why(order, "A"))
    -- the crew: for each of them
    w.work.why = "nobody gets on"
    lu.assertEquals(crews.why(order, "A"), "nobody gets on")
    lu.assertEquals(crews.why(order, "B"), "nothing takes the crop where it stands", "its own first")
    -- failed: nobody drives
    w.work:fail("the field and the road: no way")
    lu.assertEquals(crews.why(order, "H"), "the field and the road: no way")
    crews.stop(order)
    lu.assertNil(crews.why(order, "H"))
end

-- Scenario: An empty unloader still on the field at the end of an order
function TestCrewsCalls:testAnEmptyOneOnTheFieldAtTheEnd()
    for _, kind in ipairs({ "trigger", "bunker" }) do
        -- (the last is cut while the one behind the chopper is empty: it is still on the field)
        local w, order, crews = world({ network = theNetwork(), silo = theSilo(kind), place = { x = 1026.25, z = -1424.5, yaw = 0 } })
        started(w, order, crews)
        local onField
        w:run(1500, function()
            local team = w.work.team
            if team and team.over and not onField then
                for k, u in ipairs(w.unloaders) do
                    local Rows = require("team.Rows")
                    if (u.reads.fill or 0) == 0 and Rows.isInside(Rows.edge(w.work.field), u.vehicle) then onField = k end
                end
            end
            return crews.isDone(order)
        end)
        lu.assertNotNil(onField, kind .. ": an empty one is on the field when the last is cut")
        lu.assertTrue(crews.isDone(order), kind .. "\n" .. w:explain())
        -- both rest by the silo, beside the way in, off the field
        local Rows = require("team.Rows")
        for k, u in ipairs(w.unloaders) do
            lu.assertEquals(w.work.team.state[k], "parked", kind .. " " .. u.id .. "\n" .. w:explain())
            lu.assertEquals(u.reads.fill, 0)
            lu.assertFalse(Rows.isInside(Rows.edge(w.work.field), u.vehicle), kind .. " " .. u.id)
        end
        lu.assertNil(w.touched, kind)
        lu.assertEquals(w.lost, 0)
    end
end
