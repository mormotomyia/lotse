--[[
The mod with the game's own scripts (features/game_link.feature): game/check runs the scripts the installed game ships
for modders (sdk/debugger/gameSource.zip), the mod is loaded as its modDesc.xml says, vehicles are built from real
vehicles' files, and what the mod and the game's code tell the engine moves them.

Skipped where there is no game: tools/build-lotse.ps1 unpacks its scripts (and the user's Claas Cargos 750, from his
mods folder) into build/. What of the game's code is not in that zip is rebuilt and only assumed: game/check/game.lua,
Game.REBUILT. LOTSE_MOD=<folder>: the mod as it was built there, instead of one put together here.
]]
local lu = require("luaunit")
local Vehicles = require("sim.Vehicles")
local Course = require("drive.Course")
local Driver = require("drive.Driver")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Luau = require("luau")
local Game = require("game")
local Gui = require("gui")
local Farm = require("farm")
local Vehicle = require("vehicle")

local DT = 16           -- ms a frame

local SOURCE, FOLDER = Game.source(), Game.folder()
local CARGOS = ROOT .. "/build/vehicles/cargos750"

local function readable(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

local function needs(...)
    if not SOURCE then lu.skip("the game's scripts are not in build/gamesource (tools/build-lotse.ps1)") end
    -- (its windows need the game's font and profiles, from the installed game)
    if not FOLDER then lu.skip("no installed game") end
    for _, what in ipairs({ ... }) do
        if what == "cargos" and not readable(CARGOS .. ".xml") then lu.skip("no Claas Cargos 750 in build/vehicles") end
    end
end

--- the mod's files: { [path in the mod] = text }
local files
local function modFiles()
    if files then return files end
    local dir = os.getenv("LOTSE_MOD")
    if not dir then
        files = Build.files(ROOT)
        return files
    end
    files = {}
    local pipe = io.popen('dir /s /b /a-d "' .. dir:gsub("/", "\\") .. '"')
    for line in pipe:lines() do
        local path = line:gsub("%s+$", ""):gsub("\\", "/")
        files[path:sub(#dir + 2)] = Game.read(path)
    end
    pipe:close()
    return files
end

--- the game with the mod in it, a map loaded (with its GUI and the farm: the mod's windows load with the map)
local function play()
    local game = Game.new(SOURCE)
    Gui.install(game, { folder = FOLDER, files = modFiles() })
    Farm.install(game, FOLDER)
    local env = game.loadMod("FS25_Lotse", modFiles())
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    return game, env
end

local function problems(game)
    local out = {}
    for _, l in ipairs(game.log) do
        if l.level:lower():find("warning") or l.level:lower():find("error") then out[#out + 1] = l.level .. ": " .. l.text end
    end
    return out
end

local function base(game, path, more)
    local files = { xml = FOLDER .. "/data/vehicles/" .. path .. ".xml", i3d = FOLDER .. "/data/vehicles/" .. path .. ".i3d" }
    for k, v in pairs(more or {}) do files[k] = v end
    return Vehicle.load(game, files)
end

--- the user's Fendt 1050 with his Cargos 750: what the mod sees, and how it really moves (the lab's numbers of both,
--- read from their files by hand on 2026-12-08)
local function rig(pose)
    local game, env = play()
    local tractor = base(game, "fendt/vario1000/vario1000")
    local wagon = Vehicle.load(game, { xml = CARGOS .. ".xml", i3d = CARGOS .. ".i3d" })
    Vehicle.attach(game, tractor, wagon, "trailerLow")
    local truth = Vehicles.rig(pose, { tractor = "fendt1050", trailer = "cargos750" })
    return game, env, tractor, Vehicle.Motion.new(game, tractor, truth, pose)
end

--- plays until no helper is at work any more (or `seconds`): each frame the job, then the motion, then look(t)
local function watch(game, motion, seconds, look)
    local ai = game.G.g_currentMission.aiSystem
    local t = 0
    while #ai.activeJobs > 0 and t < seconds do
        ai:update(DT)
        motion:step(DT)
        t = t + DT / 1000
        if look then look(t) end
    end
    return t
end

--- how far the truth gets off the course: -> worst on each section, over all but its first and last metre
local function offCourse(course, truth)
    local worst, at, hints = {}, 1, {}
    return worst, function()
        for i = at, math.min(at + 1, #course.sections) do
            local section = course.sections[i]
            local p = section.reverse and truth.trailerPose and truth:trailerPose() or truth:pose()
            local backwards = truth.speed < -0.05
            if (section.reverse == backwards) and math.abs(truth.speed) > 0.05 then
                at = i
                local q = Course.project(section, p.x, p.z, hints[i] or 1)
                hints[i] = q.index
                if q.s > 1 and q.s < section.length - 1 then worst[i] = math.max(worst[i] or 0, math.abs(q.lateral)) end
            end
        end
    end
end

--- how far the lab's own vehicle gets off its first section (forwards), driven by the lab's own driver
local function offInTheLab(vehicle, sections)
    local course = Course.new(sections)
    local worst, look = offCourse(course, vehicle)
    local driver = Driver.new(vehicle, course)
    while driver:sectionIndex() == 1 do
        vehicle:step(DT / 1000, driver:update(DT / 1000, { pose = vehicle:pose(),
                                                           trailer = vehicle.trailerPose and vehicle:trailerPose() }))
        look()
    end
    return worst[1]
end

TestGameMod = {}

-- Scenario: The mod loads without an error
function TestGameMod:testItLoads()
    needs()
    local game, env = play()
    lu.assertEquals(problems(game), {})
    lu.assertEquals(#env.Lotse.moduleNames(), #env.Lotse.moduleFiles)
    for _, name in ipairs(env.Lotse.moduleNames()) do lu.assertEquals(type(env.Lotse.require(name)), "table", name) end
    local manager = game.G.g_currentMission.aiJobTypeManager
    local index = manager:getJobTypeIndexByName("LOTSE_COURSE")
    lu.assertEquals(manager:getJobTypeByIndex(index).title, "Drive a course")
    -- the modules the mod runs are not those of this Lua
    lu.assertNotIs(env.Lotse.require("drive.Driver"), require("drive.Driver"))
end

function TestGameMod:testWhatItsDescriptionNamesIsThere()
    local desc = require("giants_xml").parse(Build.read(ROOT .. "/game/FS25_Lotse/modDesc.xml")).children[1]
    local files, texts, named = modFiles(), {}, {}
    for _, c in ipairs(desc.children) do
        if c.name == "extraSourceFiles" then
            for _, f in ipairs(c.children) do
                lu.assertNotNil(files[f.attrs.filename], f.attrs.filename)
                named[f.attrs.filename] = true
            end
        elseif c.name == "l10n" then
            for _, t in ipairs(c.children) do texts[t.attrs.name] = #t.children end
        end
    end
    -- and no script is left out there; every text of its own is there in English and German (the game's own ones, as
    -- button_ok, it has itself)
    for path, text in pairs(files) do
        if path:match("^scripts/") then
            lu.assertTrue(named[path], path)
            for key in text:gmatch('getText%("(lotse_[%w_]+)"%)') do lu.assertEquals(texts[key], 2, key) end
            for key in text:gmatch('words%("([%w_]+)"%)') do lu.assertEquals(texts["lotse_" .. key], 2, key) end
        elseif path:match("^gui/") then
            for key in text:gmatch('%$l10n_(lotse_[%w_]+)') do lu.assertEquals(texts[key], 2, path .. ": " .. key) end
        end
    end
end

--- everything the mod's scripts call by name is something the game has (a typo would only show when that line runs)
function TestGameMod:testItOnlyUsesWhatTheGameHas()
    needs()
    local game, env = play()
    local ours = { g_currentModDirectory = true, addModEventListener = true, coroutine = true }
    local function has(global)
        return Luau.BASE[global] or Luau.LIBRARY[global] or ours[global] or rawget(env, global) ~= nil or game.knows(global)
                or Game.OF_OTHER_MODS[global]
            or Gui.NOT_IN_THE_ZIP[global] ~= nil
    end
    for _, name in ipairs(Build.list(ROOT .. "/game/FS25_Lotse/scripts")) do
        local source = Build.read(ROOT .. "/game/FS25_Lotse/scripts/" .. name .. ".lua")
        lu.assertEquals(Luau.problems(source, name), {})
        for global, line in pairs(Luau.globals(source, name)) do
            lu.assertTrue(has(global) and true or false, name .. ":" .. line .. ": the game has no " .. global)
        end
        local code = Luau.bare(source)
        for _, object in ipairs({ "vehicle", "object", "trailerObject" }) do
            for field in code:gmatch("%f[%w_]" .. object .. "[%.:]([%a_][%w_]*)") do
                lu.assertTrue(game.vehicleHas(field) or Vehicle.OF_OTHER_MODS[field] ~= nil, name .. ": the game's vehicles have no " .. field)
            end
        end
    end
end

--- the class of the game's managers, where the game's scripts have it
local MANAGERS = { g_gui = "Gui", g_fieldManager = "FieldManager", g_fillTypeManager = "FillTypeManager",
                   g_fruitTypeManager = "FruitTypeManager", g_farmlandManager = "FarmlandManager", g_missionManager = "MissionManager",
                   g_helperManager = "HelperManager", ["g_currentMission.aiSystem"] = "AISystem",
                   ["g_currentMission.aiJobTypeManager"] = "AIJobTypeManager",
                   ["g_currentMission.placeableSystem"] = "PlaceableSystem", ["g_currentMission.vehicleSystem"] = "VehicleSystem" }

--- every function the mod calls on one of the game's objects (g_..., also through a local of it) is one the game's
--- scripts call on it too, or that the class of that manager has (a manager the check rebuilds would hide a typo)
function TestGameMod:testItOnlyCallsWhatTheGamesManagersHave()
    needs()
    local game = Game.new(SOURCE)
    lu.assertTrue(game.calls("g_currentMission.aiSystem", "startJob"))
    lu.assertFalse(game.calls("g_fieldManager", "getFieldz"))
    local checked = 0
    for _, name in ipairs(Build.list(ROOT .. "/game/FS25_Lotse/scripts")) do
        local code = Luau.bare(Build.read(ROOT .. "/game/FS25_Lotse/scripts/" .. name .. ".lua"))
        local aliases = {}
        for alias, object in code:gmatch("local ([%a_][%w_]*) = (g_[%w_%.]+)[ \t]*[\r\n]") do aliases[alias] = object end
        for receiver, method in code:gmatch("%f[%w_]([%a_][%w_%.]*):([%a_][%w_]*)%(") do
            receiver = aliases[receiver] or receiver
            if receiver:match("^g_") then
                checked = checked + 1
                local class = MANAGERS[receiver]
                lu.assertTrue(game.calls(receiver, method) or class ~= nil and game.defines(class, method),
                              name .. ": the game's scripts never call " .. receiver .. ":" .. method)
            end
        end
    end
    lu.assertTrue(checked > 30, checked)
end

function TestGameMod:testTheGamesMenuDoesNotOfferItWithoutACourse()
    needs("vehicles")
    local game = play()
    local manager = game.G.g_currentMission.aiJobTypeManager
    local job = manager:createJob(manager:getJobTypeIndexByName("LOTSE_COURSE"))
    local tractor = base(game, "fendt/vario1000/vario1000")
    lu.assertFalse(job:getIsAvailableForVehicle(tractor))
    -- (the key for "helper, go on" starts a vehicle's last job anew)
    job:applyCurrentState(tractor, game.G.g_currentMission, 1, true)
    lu.assertFalse((job:validate(1)))
    lu.assertFalse((job:getIsStartable(nil)))
    game.G.g_currentMission.aiSystem:startJob(job, 1)
    game.G.g_currentMission.aiSystem:update(DT)
    game.G.g_currentMission.aiSystem:update(DT)
    lu.assertEquals(#game.G.g_currentMission.aiSystem.activeJobs, 0)
end

TestGameRealVehicles = {}

local function assertNear(model, lab, names, within)
    for _, name in ipairs(names) do
        lu.assertAlmostEquals(model[name], lab[name], within, name .. " (the game's files, by the mod; by hand)")
    end
end

-- Scenario: The user's own vehicles, read from their files
function TestGameRealVehicles:testTheUsersTractorAndWagon()
    needs("vehicles", "cargos")
    local _, env, tractor = rig({ x = 0, z = 0, yaw = 0 })
    local model = assert(env.Lotse.VehicleReader.new(tractor)).model
    local lab = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    assertNear(model, lab, { "wheelbase", "minTurningRadius", "steeringRate", "maxSpeed", "hitchOffset",
                             "maxArticulation", "tractorFront", "tractorRear", "tractorWidth", "drawbarLength",
                             "trailerRear", "trailerWidth" }, 0.02)
    for i, axle in ipairs(lab.trailerSpec.axles) do
        assertNear(model.trailerSpec.axles[i], axle, { "distance", "steerScale", "rotMax" }, 0.01)
    end
    lu.assertEquals(#model.trailerSpec.axles, #lab.trailerSpec.axles)
    assertNear(model.trailerSpec.load, lab.trailerSpec.load, { "first", "last", "startFill", "capacity" }, 0.01)
    assertNear(model.trailerSpec.steering, lab.trailerSpec.steering, { "startSpeed", "endSpeed", "rate" }, 1e-6)
end

function TestGameRealVehicles:testOtherTractorsOfTheUser()
    needs("vehicles")
    local game, env = play()
    local model = assert(env.Lotse.VehicleReader.new(base(game, "fendt/vario900/vario900"))).model
    assertNear(model, Vehicles.TRACTORS.fendt930, { "wheelbase", "minTurningRadius", "steeringRate", "tractorFront",
                                                    "tractorRear", "tractorWidth" }, 0.02)
end

-- Scenario: A chopper steers with its rear wheels
function TestGameRealVehicles:testChoppers()
    needs("vehicles")
    for path, expected in pairs({ ["claas/jaguar990TT/jaguar990TT"] = { 2.5, 4.5 }, ["fendt/katana/katana"] = { 2.5, 4.5 } }) do
        local game, env = play()
        local chopper = base(game, path, { specs = { "spec_combine" } })
        local model = assert(env.Lotse.VehicleReader.new(chopper)).model
        lu.assertEquals(model.kind, "chopper")
        lu.assertTrue(model.wheelbase > expected[1] and model.wheelbase < expected[2], path .. " " .. model.wheelbase)
        lu.assertTrue(model.minTurningRadius > 3 and model.minTurningRadius < 8, path .. " " .. model.minTurningRadius)
    end
end

-- Scenario: The wheels turn it as much as asked for
function TestGameRealVehicles:testTheWheelsTurnItAsAskedFor()
    needs("vehicles")
    local game, env = play()
    for path, own in pairs({ ["fendt/vario1000/vario1000"] = 0.95, ["claas/jaguar990TT/jaguar990TT"] = 0.8,
                             ["fendt/katana/katana"] = 0.9 }) do
        local vehicle = base(game, path)
        local reader = assert(env.Lotse.VehicleReader.new(vehicle))
        local wheels = { game = game, vehicle = vehicle }
        local full = 1 / vehicle.maxTurningRadius
        for _, k in ipairs({ 0.02, 0.05, -0.05, 0.1, -0.15, full, -full }) do
            vehicle.rotatedTime = reader:steeringFor(k)
            lu.assertAlmostEquals(Vehicle.Motion.curvature(wheels) / k, 1, 0.05, path .. " " .. k)
            lu.assertAlmostEquals(reader:curvatureAt(vehicle.rotatedTime), k, 1e-9)
        end
        lu.assertAlmostEquals(reader:steeringFor(1), vehicle.maxRotTime, 1e-9)
        lu.assertAlmostEquals(reader:steeringFor(-1), vehicle.minRotTime, 1e-9)
        -- (the game's own function asks for less than it takes: why it is not used)
        vehicle.rotatedTime = vehicle:getSteeringRotTimeByCurvature(0.05)
        lu.assertTrue(Vehicle.Motion.curvature(wheels) < own * 0.05, path)
    end
end

TestGameDrives = {}

-- Scenario: A helper drives a course
function TestGameDrives:testTheUsersRigAlongACourse()
    needs("vehicles", "cargos")
    local game, env, tractor, motion = rig({ x = 10, z = 20, yaw = 0.7 })
    local mission = game.G.g_currentMission
    local sections = env.Lotse.example(assert(env.Lotse.VehicleReader.new(tractor)))
    local ok, why = env.Lotse.drive(tractor, sections)
    lu.assertTrue(ok, why)
    lu.assertTrue(tractor.spec_motorized.started)                     -- (the game starts the engine for a helper)
    lu.assertIs(mission.aiSystem.activeJobVehicles[1], tractor)

    local truth = motion.truth
    local worst, look = offCourse(Course.new(sections), truth)
    local fastest, bent = 0, 0
    local seconds = watch(game, motion, 120, function()
        look()
        fastest = math.max(fastest, math.abs(truth.speed))
        bent = math.max(bent, math.abs(truth:articulation()))
    end)
    lu.assertTrue(seconds < 60, seconds)
    lu.assertEquals(#mission.aiSystem.activeJobs, 0)
    lu.assertEquals(mission.notes, { "ai_messageSuccessFinishedJob" })
    -- as exactly as in the lab (the example's bends change over at once: that costs some 30 cm there too)
    local lab = offInTheLab(Vehicles.rig({ x = 10, z = 20, yaw = 0.7 }, { tractor = "fendt1050", trailer = "cargos750" }), sections)
    lu.assertTrue(worst[1] < lab + 0.05, "off the course forwards: " .. worst[1] .. ", in the lab " .. lab)
    lu.assertTrue(worst[2] < 0.15, "off the course backwards: " .. worst[2])
    lu.assertTrue(fastest > 2.9 and fastest < 3.1, fastest)
    lu.assertTrue(bent > math.rad(10), "it bent " .. math.deg(bent))
    -- it stands where the course ends: the wagon's axles on the last point
    local last = sections[2].points[#sections[2].points]
    lu.assertTrue(math.sqrt((truth.tx - last.x) ^ 2 + (truth.tz - last.z) ^ 2) < 0.4)
    lu.assertEquals(truth.speed, 0)
    lu.assertFalse(tractor.spec_motorized.started)
    lu.assertEquals(tractor:getCruiseControlState(), game.G.Drivable.CRUISECONTROL_STATE_OFF)
    lu.assertTrue(mission.money < 0)                                  -- (the helper is paid)
    lu.assertEquals(#mission.aiSystem.activeJobVehicles, 0)
    lu.assertEquals(problems(game), {})
end

function TestGameDrives:testAChopperWithRearWheelSteering()
    needs("vehicles")
    local game, env = play()
    local chopper = base(game, "claas/jaguar990TT/jaguar990TT", { specs = { "spec_combine" } })
    local model = assert(env.Lotse.VehicleReader.new(chopper)).model
    local pose = { x = -30, z = 5, yaw = -2 }
    local truth = Vehicles.chopper(pose, { wheelbase = model.wheelbase, minTurningRadius = model.minTurningRadius })
    local motion = Vehicle.Motion.new(game, chopper, truth, pose)
    local sections = env.Lotse.example(assert(env.Lotse.VehicleReader.new(chopper)))
    lu.assertEquals({ env.Lotse.drive(chopper, sections) }, { true })
    local worst, look = offCourse(Course.new(sections), truth)
    lu.assertTrue(watch(game, motion, 120, look) < 60)
    lu.assertEquals(game.G.g_currentMission.notes, { "ai_messageSuccessFinishedJob" })
    local lab = offInTheLab(Vehicles.chopper(pose, { wheelbase = model.wheelbase, steeringRate = model.steeringRate,
                                                     minTurningRadius = model.minTurningRadius }), sections)
    lu.assertTrue(worst[1] < lab + 0.05, "off the course forwards: " .. worst[1] .. ", in the lab " .. lab)
    lu.assertTrue(worst[2] < 0.15, "off the course backwards: " .. worst[2])
end

-- Scenario: The player sends the helper away
function TestGameDrives:testDismissed()
    needs("vehicles", "cargos")
    local game, env, tractor, motion = rig({ x = 0, z = 0, yaw = 0 })
    local ai = game.G.g_currentMission.aiSystem
    lu.assertTrue((env.Lotse.drive(tractor, env.Lotse.example(assert(env.Lotse.VehicleReader.new(tractor))))))
    watch(game, motion, 4)
    lu.assertTrue(motion.truth.speed > 2)
    ai:stopJob(ai.activeJobs[1], game.G.AIMessageSuccessStoppedByUser.new())
    for _ = 1, 100 do
        ai:update(DT)
        motion:step(DT)
    end
    lu.assertEquals(#ai.activeJobs, 0)
    lu.assertEquals(motion.truth.speed, 0)
end

-- Scenario: It does not get on
function TestGameDrives:testBlocked()
    needs("vehicles", "cargos")
    local game, env, tractor, motion = rig({ x = 0, z = 0, yaw = 0 })
    lu.assertTrue((env.Lotse.drive(tractor, env.Lotse.example(assert(env.Lotse.VehicleReader.new(tractor))))))
    local wall = { step = function() tractor.lastSpeedReal = 0 end }
    local seconds = watch(game, wall, 30)
    lu.assertTrue(seconds > 10 and seconds < 12, seconds)
    lu.assertEquals(game.G.g_currentMission.notes, { "ai_messageErrorBlockedByObject" })
    lu.assertNotNil(motion)
end

function TestGameDrives:testAToolThatDoesNotFold()
    needs("vehicles", "cargos")
    local game, env, tractor, motion = rig({ x = 0, z = 0, yaw = 0 })
    tractor.ready = false
    lu.assertTrue((env.Lotse.drive(tractor, env.Lotse.example(assert(env.Lotse.VehicleReader.new(tractor))))))
    local seconds = watch(game, motion, 60)
    lu.assertTrue(rawget(tractor, "prepared"))
    lu.assertTrue(seconds > 20 and seconds < 22, seconds)
    lu.assertEquals(motion.truth.distance, 0)
    lu.assertEquals(#game.G.g_currentMission.notes, 1)
end

function TestGameDrives:testTheTrailerIsUnhitchedOnTheWay()
    needs("vehicles", "cargos")
    local game, env, tractor, motion = rig({ x = 0, z = 0, yaw = 0 })
    lu.assertTrue((env.Lotse.drive(tractor, env.Lotse.example(assert(env.Lotse.VehicleReader.new(tractor))))))
    watch(game, motion, 3)
    motion.trailer.spec_attachable.attacherVehicle = nil
    lu.assertTrue(watch(game, motion, 10) < 0.1)
end

-- Scenario: What it does not start, and why
function TestGameDrives:testWhatItDoesNotStart()
    needs("vehicles", "cargos")
    local game, env, tractor = rig({ x = 0, z = 0, yaw = 0 })
    local drive = env.Lotse.drive
    local function straight(x) return { { points = { { x = x, z = 0 }, { x = x, z = 30 } } } } end
    local function why(...)
        local ok, reason = drive(...)
        lu.assertFalse(ok)
        return reason
    end
    lu.assertStrContains(why(tractor, straight(20)), "begins somewhere else")
    lu.assertStrContains(why(tractor, {}), "empty")
    game.G.g_currentMission.maxNumHirables = 0
    lu.assertStrContains(why(tractor, straight(0)), "no helper drive it")
    game.G.g_currentMission.maxNumHirables = 10
    tractor.spec_drivable.reverserDirection = -1
    lu.assertStrContains(why(tractor, straight(0)), "turned round")
    tractor.spec_drivable.reverserDirection = 1
    game.G.g_server = nil
    lu.assertStrContains(why(tractor, straight(0)), "hosts the game")
    lu.assertEquals(#game.G.g_currentMission.aiSystem.activeJobs, 0)
end

-- Scenario: The player sits in a rig of the order
function TestGameDrives:testThePlayerSitsInIt()
    needs("vehicles", "cargos")
    local game, env, tractor = rig({ x = 0, z = 0, yaw = 0 })
    local straight = { { points = { { x = 0, z = 0 }, { x = 0, z = 30 } } } }
    Vehicle.seat(game, tractor, { "another player" }, false)
    lu.assertEquals({ env.Lotse.drive(tractor, straight) }, { false, "somebody else uses the vehicle" })
    Vehicle.seat(game, tractor, { "the player" }, true)
    lu.assertEquals({ env.Lotse.drive(tractor, straight) }, { true })
end

function TestGameDrives:testTheDevelopersCommands()
    needs("vehicles", "cargos")
    local game, _, tractor = rig({ x = 0, z = 0, yaw = 0 })
    local function say(name)
        local c = game.consoleCommands[name]
        return c.target[c.fn](c.target)
    end
    lu.assertEquals(say("lotseDrive"), "Sit in a vehicle first")
    game.G.g_localPlayer.vehicle = tractor
    lu.assertEquals(say("lotseShow"), "Written to log.txt")
    lu.assertEquals(say("lotseDrive"), "It drives")
    lu.assertEquals(#game.G.g_currentMission.aiSystem.activeJobs, 1)
    game.listeners[1]:deleteMap()
    lu.assertEquals(game.consoleCommands, {})
end
