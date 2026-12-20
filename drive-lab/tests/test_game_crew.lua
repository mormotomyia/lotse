--[[
A crew of real vehicles driven through the game's own helper jobs (game/FS25_Lotse/scripts/Crew.lua, CrewJob.lua, CrewTask.lua;
features/game_link.feature): Lotse.crews starts an order, a helper is hired for each rig, the crew decides each frame in
Main:update and each helper steers and drives its vehicle. The game's scripts in game/check, with the check's vehicles: a Claas
Jaguar 990 and the user's Fendt 1050 with his Cargos 750, moved by what the game's code tells the engine (game/check Motion).
What the zip cannot run is put in place: the chopper's header and pipe and the wagon (Machines, they say the header is down and
the pipe over a wagon), the field (FieldReader: a field of 45 x 60 m with its headland cut). Skipped where there is no game.
]]
local lu = require("luaunit")
local Vehicles = require("sim.Vehicles")
local FieldShape = require("work.FieldShape")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Game = require("game")
local Vehicle = require("vehicle")
local Gui, Farm = require("gui"), require("farm")

local DT = 16
local SOURCE, FOLDER = Game.source(), Game.folder()
local CARGOS = ROOT .. "/build/vehicles/cargos750"

TestGameCrew = {}

local function readable(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

--- the game with the mod, a chopper and a rig at their places on the headland -> game, env, { chopper, rig }, motions
local function crew()
    if not SOURCE or not FOLDER then lu.skip("no game (tools/build-lotse.ps1)") end
    if not readable(CARGOS .. ".xml") then lu.skip("no Claas Cargos 750 in build/vehicles") end
    local game = Game.new(SOURCE)
    -- (with its GUI and the farm: the mod's windows load with the map)
    Gui.install(game, { folder = FOLDER, files = Build.files(ROOT) })
    Farm.install(game, FOLDER)
    local env = game.loadMod("FS25_Lotse", Build.files(ROOT))
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    local function base(path, more)
        local files = { xml = FOLDER .. "/data/vehicles/" .. path .. ".xml", i3d = FOLDER .. "/data/vehicles/" .. path .. ".i3d" }
        for k, v in pairs(more or {}) do files[k] = v end
        return Vehicle.load(game, files)
    end
    local chopper = base("claas/jaguar990TT/jaguar990TT", { specs = { "spec_combine" } })
    local tractor = base("fendt/vario1000/vario1000")
    Vehicle.attach(game, tractor, Vehicle.load(game, { xml = CARGOS .. ".xml", i3d = CARGOS .. ".i3d" }), "trailerLow")
    local model = assert(env.Lotse.VehicleReader.new(chopper)).model
    local motions = {
        Vehicle.Motion.new(game, chopper, Vehicles.chopper({ x = 10, z = -14, yaw = 0 }, { wheelbase = model.wheelbase, minTurningRadius = model.minTurningRadius,
                                                                                       headerWidth = 7.5 }), { x = 10, z = -14, yaw = 0 }),
        Vehicle.Motion.new(game, tractor, Vehicles.rig({ x = 19, z = -18, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }), { x = 19, z = -18, yaw = 0 }),
    }
    local vehicles = game.G.g_currentMission.vehicleSystem.vehicles
    for _, v in ipairs({ chopper, tractor }) do
        local listed = false
        for _, w in ipairs(vehicles) do listed = listed or w == v end
        if not listed then vehicles[#vehicles + 1] = v end
    end
    -- what the zip cannot run
    local function noop() end
    env.Lotse.Crew.machines = {
        chopper = function() return { speed = 10 / 3.6, header = {}, work = noop, rest = noop,
                                      read = function(_, reads) reads.headerDown, reads.loads = true, true end } end,
        wagon = function() return { work = noop, rest = noop, read = function(_, reads) reads.fill, reads.can = 0, false end } end,
    }
    local at = { x = 0, z = 0, yaw = 0 }
    env.Lotse.FieldReader.map = function()
        local points = {}
        for i, p in ipairs({ { 26.25, -22.5 }, { 26.25, 82.5 }, { -63.75, 82.5 }, { -63.75, -22.5 } }) do
            points[i] = {}
            points[i].x, points[i].z = FieldShape.onMap(at, p[1], p[2])
        end
        return { points = points, width = 7.5, litres = 10, from = at, isFree = function() return true end,
                 stands = function(x, z) return x < 3.75 and x > -41.25 and z > 0 and z < 60 end }
    end
    return game, env, { chopper, tractor }, motions
end

--- frames: the helpers, the motion, the crews (Main:update)
local function play(game, motions, seconds, until_)
    local ai = game.G.g_currentMission.aiSystem
    local t = 0
    while t < seconds do
        for _, listener in ipairs(game.listeners) do if listener.update then listener:update(DT) end end
        ai:update(DT)
        for _, m in ipairs(motions) do m:step(DT) end
        t = t + DT / 1000
        if until_ and until_() then break end
    end
    return t
end

function TestGameCrew:testAnOrderDrivesRealVehicles()
    local game, env, vehicles, motions = crew()
    local Order = env.Lotse.require("order.Order")
    local order = Order.new({ field = { id = 1, name = "1" }, work = "chop" })
    order:add({ id = vehicles[1]:getUniqueId(), kind = "chopper", capacity = 0 })
    order:add({ id = vehicles[2]:getUniqueId(), kind = "loaderWagon", capacity = 32000 })
    lu.assertTrue(order:start())
    local ok, why = env.Lotse.crews.start(order)
    lu.assertTrue(ok, why)
    local mission = game.G.g_currentMission
    lu.assertEquals(#mission.aiSystem.activeJobs, 2)
    local work = env.Lotse.crews.workOf(order)
    local from = { x = motions[1].truth.x, z = motions[1].truth.z }
    play(game, motions, 300, function() return work.phase == "work" and work:does(vehicles[1]:getUniqueId()) == "harvests" end)
    lu.assertEquals(work.phase, "work", tostring(work.why))
    lu.assertEquals(work:does(vehicles[1]:getUniqueId()), "harvests")
    lu.assertEquals(env.Lotse.crews.stateOf(order, vehicles[2]:getUniqueId()), "works")
    -- (the chopper has driven to where its first row begins)
    lu.assertTrue((motions[1].truth.x - from.x) ^ 2 + (motions[1].truth.z - from.z) ^ 2 > 25)
    -- the player sends the unloader's helper away: it is paused in its order
    mission.aiSystem:stopJob(vehicles[2]:getJob(), game.G.AIMessageSuccessStoppedByUser.new())
    play(game, motions, 0.1)
    lu.assertEquals(work:does(vehicles[2]:getUniqueId()), "paused")
    lu.assertEquals(#mission.aiSystem.activeJobs, 1)
    -- stopped: every helper goes
    env.Lotse.crews.stop(order)
    play(game, motions, 0.1)
    lu.assertEquals(#mission.aiSystem.activeJobs, 0)
    local problems = {}
    for _, l in ipairs(game.log) do
        if l.level:lower():find("warning") or l.level:lower():find("error") then problems[#problems + 1] = l.level .. ": " .. l.text end
    end
    lu.assertEquals(problems, {})
end

--- features/mowing.feature: a Fendt 1000 Vario with a Kuhn GMD 8730 behind it, an order to mow a field of 120 x 200 m; what the zip
--- cannot run in place: the mower (Machines: down when asked, folded at once) and the grass (FieldReader.grass)
-- Scenario: One mower: the headland first, then lanes back and forth
function TestGameCrew:testAnOrderToMowDrivesARealMower()
    if not SOURCE or not FOLDER then lu.skip("no game (tools/build-lotse.ps1)") end
    local game = Game.new(SOURCE)
    Gui.install(game, { folder = FOLDER, files = Build.files(ROOT) })
    Farm.install(game, FOLDER)
    local env = game.loadMod("FS25_Lotse", Build.files(ROOT))
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    local function base(path, specs)
        return Vehicle.load(game, { xml = FOLDER .. "/data/vehicles/" .. path .. ".xml", i3d = FOLDER .. "/data/vehicles/" .. path .. ".i3d",
                                    specs = specs })
    end
    local tractor = base("fendt/vario1000/vario1000")
    Vehicle.attach(game, tractor, base("kuhn/gmd8730/gmd8730", { "spec_mower" }), "implement")
    local reader = assert(env.Lotse.VehicleReader.new(tractor))
    lu.assertEquals(reader.model.kind, "mower")
    -- (as wide as the shop says: 8.3 m, not the 3.15 m it is folded for the road)
    lu.assertAlmostEquals(reader.model.tools[1].width, 8.3, 1e-9)
    local pose = { x = 75, z = -20, yaw = 0 }
    local motion = Vehicle.Motion.new(game, tractor, Vehicles.mower(pose, { tractor = "fendt1050", tools = reader.model.tools }), pose)
    local down = {}
    env.Lotse.Crew.machines = {
        mower = function() return { speed = 15 / 3.6, tools = {}, rest = function() end,
                                    work = function(_, wants) down.lower, down.fold = wants.lower, wants.fold end,
                                    read = function(_, reads) reads.down, reads.folded = down.lower == true, down.fold == true end } end,
    }
    env.Lotse.FieldReader.grass = function(_, _, from)
        return { points = { { x = -60, z = 0 }, { x = 60, z = 0 }, { x = 60, z = 200 }, { x = -60, z = 200 } }, from = from,
                 isFree = function() return true end, stands = function(x, z) return x > -60 and x < 60 and z > 0 and z < 200 end }
    end
    local Order = env.Lotse.require("order.Order")
    local order = Order.new({ field = { id = 1, name = "1" }, work = "mow" })
    order:add({ id = tractor:getUniqueId(), kind = "mower", capacity = 0 })
    lu.assertTrue(order:start())
    local ok, why = env.Lotse.crews.start(order)
    lu.assertTrue(ok, why)
    lu.assertEquals(#game.G.g_currentMission.aiSystem.activeJobs, 1)
    local work = env.Lotse.crews.workOf(order)
    local id = tractor:getUniqueId()
    local from = { x = motion.truth.x, z = motion.truth.z }
    play(game, { motion }, 300, function() return work:does(id) == "mows" end)
    lu.assertEquals(work:does(id), "mows", tostring(work.why))
    lu.assertEquals(env.Lotse.crews.stateOf(order, id), "works")
    lu.assertTrue(down.lower, "its mower is down")
    lu.assertTrue((motion.truth.x - from.x) ^ 2 + (motion.truth.z - from.z) ^ 2 > 25, "it has driven to where it begins")
    env.Lotse.crews.stop(order)
    play(game, { motion }, 0.1)
    lu.assertEquals(#game.G.g_currentMission.aiSystem.activeJobs, 0)
    local problems = {}
    for _, l in ipairs(game.log) do
        if l.level:lower():find("warning") or l.level:lower():find("error") then problems[#problems + 1] = l.level .. ": " .. l.text end
    end
    lu.assertEquals(problems, {})
end

--- a rig's id is the vehicle's unique id on both sides: the windows' (Lotse.Rigs) and the crews' (Lotse.Crew)
function TestGameCrew:testTheWindowsAndTheCrewsKnowARigByTheSameId()
    local game, env, vehicles = crew()
    for _, v in ipairs(vehicles) do
        rawset(v, "getOwnerFarmId", function() return 1 end)
        rawset(v, "spec_enterable", rawget(v, "spec_enterable") or {})
    end
    local ids = {}
    for _, rig in ipairs(env.Lotse.Rigs.all(1)) do ids[#ids + 1] = rig.id end
    lu.assertEquals(ids, { vehicles[1]:getUniqueId(), vehicles[2]:getUniqueId() })
    for n, id in ipairs(ids) do
        lu.assertIs(env.Lotse.Crew.vehicleOf(id), vehicles[n])
        lu.assertIs(env.Lotse.Rigs.vehicle(id), vehicles[n])
    end
    lu.assertNil(env.Lotse.Crew.vehicleOf("nobody"))
    -- the crews find it by that id
    local Order = env.Lotse.require("order.Order")
    local order = Order.new({ field = { id = 1, name = "1" }, work = "chop" })
    local rig = assert(env.Lotse.crewGame.rig(ids[2], order))
    lu.assertIs(rig.game.vehicle, vehicles[2])
    lu.assertNotNil(game)
end

-- Scenario: The player sits in a rig of the order
function TestGameCrew:testThePlayerSitsInARigOfTheOrder()
    local game, env, vehicles, motions = crew()
    local crews, jobs = env.Lotse.crews, game.G.g_currentMission.aiSystem.activeJobs
    local chopper, rig = vehicles[1]:getUniqueId(), vehicles[2]:getUniqueId()
    local order = env.Lotse.require("order.Order").new({ field = { id = 1, name = "1" }, work = "chop" })
    order:add({ id = chopper, kind = "chopper", capacity = 0 })
    order:add({ id = rig, kind = "loaderWagon", capacity = 32000 })
    lu.assertTrue(order:start())
    -- another player in it: that one is not driven away under him
    Vehicle.seat(game, vehicles[2], { "another player" }, false)
    local ok, why = crews.start(order)
    lu.assertFalse(ok)
    lu.assertStrContains(why, "somebody else uses the vehicle")
    play(game, motions, 0.1)
    lu.assertEquals(#jobs, 0)
    -- the player himself
    Vehicle.seat(game, vehicles[2], { "the player" }, true)
    lu.assertEquals({ crews.start(order) }, { true })
    lu.assertEquals(#jobs, 2)
    play(game, motions, 300, function() return crews.workOf(order).phase == "work" end)
    lu.assertEquals(crews.workOf(order).phase, "work")
    -- paused and let go on, he still sits in it
    lu.assertTrue((crews.pause(order, rig)))
    play(game, motions, 0.1)
    lu.assertEquals(#jobs, 1)
    lu.assertEquals({ crews.goOn(order, rig, "asBefore") }, { true })
    lu.assertEquals(#jobs, 2)
    lu.assertTrue(vehicles[2]:getIsEntered())
    crews.stop(order)
end

--- the others near a crew (the player's compactor in the bunker silo, a stranger on the way) are what the crew sees of them:
--- their outline as boxes in the field's frame (work.FieldWork's others: work.Ahead, and whether a lane of the silo is free).
--- Not the crew's own rigs, nor what hangs on them; nothing far off
function TestGameCrew:testTheOthersNearACrew()
    local game, env, vehicles, motions = crew()
    local other = Vehicle.load(game, { xml = FOLDER .. "/data/vehicles/fendt/vario1000/vario1000.xml",
                                       i3d = FOLDER .. "/data/vehicles/fendt/vario1000/vario1000.i3d" })
    game.farm:place(other, 40, 5, math.pi / 2)
    local far = Vehicle.load(game, { xml = FOLDER .. "/data/vehicles/fendt/vario1000/vario1000.xml",
                                     i3d = FOLDER .. "/data/vehicles/fendt/vario1000/vario1000.i3d" })
    game.farm:place(far, 2000, 0, 0)
    local Order = env.Lotse.require("order.Order")
    local order = Order.new({ field = { id = 1, name = "1" }, work = "chop" })
    order:add({ id = vehicles[1]:getUniqueId(), kind = "chopper", capacity = 0 })
    order:add({ id = vehicles[2]:getUniqueId(), kind = "loaderWagon", capacity = 32000 })
    lu.assertTrue(order:start())
    lu.assertTrue(env.Lotse.crews.start(order))
    local work = env.Lotse.crews.workOf(order)
    play(game, motions, 60, function() return work.field ~= nil end)
    play(game, motions, 0.1)
    lu.assertEquals(#work.others, 1, "only the one near, not the crew's own")
    local box, at = work.others[1], work.field.at
    local x, z = FieldShape.seenFrom(at, 40, 5)
    lu.assertAlmostEquals(box.x, x, 0.01)
    lu.assertAlmostEquals(box.z, z, 0.01)
    lu.assertAlmostEquals(box.yaw, math.pi / 2 - at.yaw, 0.01)
    lu.assertAlmostEquals(box.width, other.size.width, 1e-9)
    lu.assertAlmostEquals(box.front + box.rear, other.size.length, 1e-9)
    lu.assertAlmostEquals(box.front - box.rear, 2 * other.size.lengthOffset, 1e-9)
    env.Lotse.crews.stop(order)
end
