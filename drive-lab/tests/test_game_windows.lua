--[[
The order window and the list of rigs in the game's own GUI (features/orders.feature, "The windows in the game"): the mod
as it is built, its windows loaded, laid out and drawn by the game's GUI scripts (game/check/gui.lua), a farm with a
field, silos and real vehicles from their own files (game/check/farm.lua). What the windows show is order.Desk's
(test_order_desk.lua); here: that the game part reads the game right, shows it and passes on what is pressed.

Skipped where there is no game: tools/build-lotse.ps1 unpacks its scripts and the user's Claas Cargos 750 into build/.
LOTSE_MOD=<folder>: the mod as it was built there, instead of one put together here (the build checks itself so).
]]
local lu = require("luaunit")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Game, Gui, Farm, Vehicle = require("game"), require("gui"), require("farm"), require("vehicle")

local SOURCE, FOLDER = Game.source(), Game.folder()
local CARGOS = ROOT .. "/build/vehicles/cargos750"
local FENDT = "/data/vehicles/fendt/vario1000/vario1000"
local JAGUAR = "/data/vehicles/claas/jaguar990TT/jaguar990TT"
local GMD = "/data/vehicles/kuhn/gmd8730/gmd8730"                   -- a mower, 8.3 m
local FRONT = "/data/vehicles/kuhn/gmd3123F/gmd3123F"               -- a front mower, 3.1 m
local TOP = "/data/vehicles/poettinger/top1403/top1403"             -- a rake, 14 m

local function readable(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

local function needs()
    if not SOURCE then lu.skip("the game's scripts are not in build/gamesource (tools/build-lotse.ps1)") end
    if not FOLDER then lu.skip("no installed game") end
    if not readable(CARGOS .. ".xml") then lu.skip("no Claas Cargos 750 in build/vehicles") end
end

--- the mod's files: { [path in the mod] = text }; LOTSE_MOD=<folder>: the mod as it was built there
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

--- crews that do what they are told and write it down
local function crews(Lotse)
    local said = {}
    for _, name in ipairs({ "start", "stop", "pause", "replace", "goOn", "add" }) do
        Lotse.crews[name] = function(_, id, how)
            said[#said + 1] = table.concat({ name, id, how }, " ")
            return true
        end
    end
    Lotse.crews.reaches = function() return nil end
    Lotse.crews.isDone = function() return false end
    return said
end

--- the fields are read from the ground, as they are now, all at once
local function readFields(Lotse)
    Lotse.FieldReader.forget()
    Lotse.FieldReader.look(1)
    for _ = 1, 10000 do if Lotse.FieldReader.update(0.1) then return end end
    error("the fields are not read")
end

--- the game with the mod, a map loaded: field 12 with ripe maize, a bunker silo open at both ends and one closed at its
--- back (nearer: the Lotse does not use it, features/bunker_silo_ends.feature), a biogas plant, and the player's
--- vehicles: a Jaguar 990, two Fendt 1050 with a Cargos 750 each, a Fendt 1050 alone.
--- q: language ("en"), saved (files of a savegame, as gui.saved has them), savegame (its folder), field (false: none
--- chosen on the map yet; otherwise field 12 is)
local function play(q)
    q = q or {}
    local game = Game.new(SOURCE)
    game.language = q.language or "en"
    Gui.install(game, { folder = FOLDER, files = modFiles(), saved = q.saved })
    local farm = Farm.install(game, FOLDER)
    game.G.g_currentMission.missionInfo.savegameDirectory = q.savegame
    local env = game.loadMod("FS25_Lotse", modFiles())
    game.texts.button_ok = "OK"
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    -- (the game registers the player's keys when he is on foot or gets into a vehicle)
    game.G.PlayerInputComponent.registerGlobalPlayerActionEvents({})

    farm:field(12, { x = 0, z = 0, size = 200, fruit = "MAIZE" })
    farm:bunker("bunker", "Fahrsilo Hof", { x = 400, z = 0 })
    farm:bunker("closed", "Fahrsilo Alt", { x = 380, z = 0, closed = "back" })
    farm:silo("biogas", "Biogasanlage", { x = -800, z = 0, fills = "CHAFF" })
    farm:silo("grain", "Getreidesilo", { x = 300, z = 0, fills = "WHEAT MAIZE" })
    local lab = { game = game, env = env, farm = farm, G = game.G, Office = env.Lotse.Office, said = not q.realCrews and crews(env.Lotse) or nil }
    local function load(path, specs)
        local v = Vehicle.load(game, { xml = path .. ".xml", i3d = path .. ".i3d", specs = specs })
        farm:abilities(v, path .. ".xml")
        return v
    end
    lab.jaguar = farm:vehicle("jaguar", load(FOLDER .. JAGUAR, { "spec_combine" }))
    farm:place(lab.jaguar, -20, 0)
    for i, x in ipairs({ 10, 20 }) do
        local tractor = load(FOLDER .. FENDT)
        Vehicle.attach(game, tractor, load(CARGOS), "trailerLow")
        lab["fendt" .. i] = farm:vehicle("fendt" .. i, tractor)
        farm:place(tractor, x, 10)
    end
    lab.alone = farm:vehicle("alone", load(FOLDER .. FENDT))
    farm:place(lab.alone, 30, 10)
    if not q.unread then readFields(env.Lotse) end
    if q.field ~= false then
        lab.Office.look()
        assert(lab.Office.desk:chooseField("12"))
    end
    lab.load = load
    lab.env = env
    return lab
end

--- the player in a vehicle (nil: on foot)
local function sit(lab, vehicle) lab.G.g_localPlayer.vehicle = vehicle end

--- the key of the mod, then the window that is open on top
local function key(lab)
    lab.game.gui:key("LOTSE_OPEN")
    lab.game.gui:wait(300)
    return lab.game.gui:top()
end

local function isA(window, class) return window ~= nil and getmetatable(window).__index == class end

--- a key of the menus -> the button it pressed
local function press(lab, action)
    lab.game.gui:press(action)
    return lab.game.gui.lastPressed
end

local function click(lab, element)
    lab.game.gui:click(element)
    lab.game.gui:wait(300)
end

local function shown(w)
    return { name = w.rigName.text, machine = w.rigMachine.text, doing = w.rigDoing.text, field = w.fieldName.text,
             with = w.orderWith.text, notes = w.notes.text }
end

local function visible(element)
    while element ~= nil do
        if not element.visible then return false end
        element = element.parent
    end
    return true
end

--- the buttons below that can be pressed: { [id] = text }
local function pressable(w)
    local out = {}
    for _, id in ipairs({ "first", "start", "replace", "rename", "rigs", "field" }) do
        local b = w[id .. "Button"]
        if visible(b) and not b.disabled then out[id] = b.text end
    end
    return out
end

TestGameWindows = {}

-- Scenario: The windows in the game
function TestGameWindows:testTheKeyInARigAndOnFoot()
    needs()
    local lab = play()
    lu.assertTrue(lab.game.actions.LOTSE_OPEN)
    sit(lab, lab.fendt1)
    lu.assertTrue(isA(key(lab), lab.env.LotseOrderWindow))
    -- open, the key opens nothing more
    key(lab)
    lu.assertEquals(#lab.G.g_gui.dialogs, 1)
    press(lab, "MENU_BACK")
    lu.assertNil(lab.game.gui:top())
    -- on foot: the list
    sit(lab, nil)
    lu.assertTrue(isA(key(lab), lab.env.LotseRigList))
    -- (in a tool hung on to a vehicle: the window of the whole rig)
    lab.G.g_gui:closeAllDialogs()
    sit(lab, lab.fendt1.childVehicles[2])
    lu.assertEquals(shown(key(lab)).machine, "1000 Vario + CARGOS 750")
end

function TestGameWindows:testWhatItReadsOfTheGame()
    needs()
    local lab = play()
    local rigs = {}
    for _, rig in ipairs(lab.env.Lotse.Rigs.all(1)) do rigs[rig.id] = rig end
    lu.assertEquals({ rigs.jaguar.kind, rigs.jaguar.machine }, { "chopper", "JAGUAR 990 TERRA TRAC" })
    lu.assertEquals({ rigs.fendt1.kind, rigs.fendt1.machine, rigs.fendt1.plain }, { "loaderWagon", "1000 Vario + CARGOS 750", "1000 Vario" })
    lu.assertTrue(rigs.fendt1.capacity > 40000, rigs.fendt1.capacity)
    lu.assertNil(rigs.alone.kind)
    lu.assertNil(rigs.jaguar.trouble)
    lu.assertNil(rigs.fendt1.trouble)
    -- a name given in AutoDrive
    rawset(lab.fendt2, "ad", { stateModule = { getName = function() return "Max" end } })
    lu.assertEquals(lab.env.Lotse.Rigs.all(1)[3].known, "Max")

    local fields = lab.env.Lotse.Places.fields()
    lu.assertEquals(#fields, 1)
    lu.assertEquals({ fields[1].id, fields[1].crop.name, fields[1].crop.chopped, fields[1].crop.threshed }, { "12", "MAIZE", "CHAFF", "MAIZE" })
    local silos = {}
    lab.farm.rays = {}
    for _, silo in ipairs(lab.env.Lotse.Places.silos(1)) do silos[silo.name] = silo end
    lu.assertTrue(silos["Fahrsilo Hof"].takes("CHAFF"))
    lu.assertFalse(silos["Fahrsilo Hof"].takes("WHEAT"))
    lu.assertNil(silos["Fahrsilo Alt"], "a bunker silo closed at one end is not among them")
    -- (the game's rays along their middles, two each, 2 m above the ground: one hit the back wall of the closed one)
    lu.assertEquals(#lab.farm.rays, 4)
    local hit = {}
    for _, ray in ipairs(lab.farm.rays) do
        lu.assertAlmostEquals(ray.y, 2, 1e-9)
        if ray.hit then hit[#hit + 1] = ray.hit end
    end
    lu.assertEquals(hit, { "closed" })
    lu.assertTrue(silos["Biogasanlage"].takes("CHAFF"))
    lu.assertFalse(silos["Getreidesilo"].takes("CHAFF"))
    -- a bunker silo that is closed takes nothing
    lab.farm.bunkers[1].spec_bunkerSilo.bunkerSilo.state = lab.G.BunkerSilo.STATE_CLOSED
    for _, silo in ipairs(lab.env.Lotse.Places.silos(1)) do
        if silo.name == "Fahrsilo Hof" then lu.assertFalse(silo.takes("CHAFF")) end
    end
    -- what the crews need of a bunker silo comes with it (Lotse.BunkerSilos): its kind, its inner area, the rays
    local hof = silos["Fahrsilo Hof"]
    lu.assertEquals(hof.kind, "bunker")
    lu.assertEquals(hof.bunker.area, { sx = 405.75, sz = 0, wx = 394.25, wz = 0, hx = 405.75, hz = 58 })
    lu.assertFalse(hof.bunker.hitsItself(lab.env.Lotse.require("team.SiloEnds").rays(hof.bunker.area)[1]))
    lu.assertEquals({ hof.x, hof.z }, { 400, 29 }, "its middle")
    lu.assertNil(silos["Biogasanlage"].bunker)
end

-- Scenario: A mower and a rake get their roles by what they are
function TestGameWindows:testMowersRakesAndGrass()
    needs()
    local lab = play()
    --- a Fendt with these tools of the game, by their own files
    local function rig(id, x, ...)
        local tractor = lab.load(FOLDER .. FENDT)
        for _, tool in ipairs({ ... }) do Vehicle.attach(lab.game, tractor, lab.load(FOLDER .. tool), "implement") end
        lab.farm:vehicle(id, tractor)
        lab.farm:place(tractor, x, 30)
    end
    rig("mower", 40, GMD)
    rig("both", 60, FRONT, GMD)
    rig("rake", 80, TOP)
    local rigs = {}
    for _, r in ipairs(lab.env.Lotse.Rigs.all(1)) do rigs[r.id] = r end
    lu.assertEquals({ rigs.mower.kind, rigs.both.kind, rigs.rake.kind }, { "mower", "mower", "rake" })
    lu.assertEquals(rigs.jaguar.kind, "chopper", "what it harvests decides first")

    -- grass to mow; grass that lies mown; wheat, which the game's mowers would cut to straw: not mowing
    lab.farm:field(14, { x = 600, z = 0, size = 200, fruit = "GRASS" })
    lab.farm:field(15, { x = 900, z = 0, size = 200, lying = "GRASS_WINDROW" })
    lab.farm:field(16, { x = 600, z = 400, size = 200, fruit = "WHEAT" })
    readFields(lab.env.Lotse)
    local fields = {}
    for _, f in ipairs(lab.env.Lotse.Places.fields()) do fields[tonumber(f.id)] = f end
    lu.assertEquals({ fields[14].crop.name, fields[14].crop.mown, fields[14].lying }, { "GRASS", "GRASS_WINDROW", nil })
    lu.assertEquals({ fields[15].crop, fields[15].lying }, { nil, "GRASS_WINDROW" })
    lu.assertNil(fields[16].crop.mown)
    lu.assertNil(fields[12].crop.mown)
end

--- whoever drives in the mod (Lotse.crews, work.Crews) is the one the window talks to: without AutoDrive nobody gets to a
--- silo, and the window says so
function TestGameWindows:testTheCrewsOfTheMod()
    needs()
    local lab = play({ realCrews = true })
    lu.assertIs(lab.Office.desk.crews, lab.env.Lotse.crews)
    lu.assertNotNil(lab.env.Lotse.crews.why, "the crews of work.Crews, not a stand-in")
    sit(lab, lab.jaguar)
    press(lab, key(lab) and "MENU_ACCEPT")
    lab.G.g_gui:closeAllDialogs()
    sit(lab, lab.fendt1)
    local w = key(lab)
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(shown(w).with, "Chopper 1, Unloader 1")
    lu.assertEquals(shown(w).notes, "AutoDrive is not running.", "in the words of the mod")
    lu.assertNil(pressable(w).start, "it cannot start")
end

--- each button by mouse and by its key; Enter, Space, Backspace, X, C, Esc
function TestGameWindows:testEachButtonByMouseAndByKey()
    needs()
    local lab = play()
    local desk = lab.Office.desk
    sit(lab, lab.jaguar)
    local w = key(lab)
    lu.assertEquals(shown(w), { name = "Chopper 1", machine = "JAGUAR 990 TERRA TRAC", doing = "This rig would chop",
                                field = "Field 12 · Mais, ripe · 4.0 ha", with = "", notes = "" })
    lu.assertEquals(pressable(w), { first = "MAKE ORDER", field = "CHOOSE FIELD", rename = "RENAME", rigs = "RIGS" })
    click(lab, w.firstButton)
    lu.assertEquals(shown(w).with, "Chopper 1")
    lu.assertIs(press(lab, "MENU_ACCEPT"), w.firstButton)
    lu.assertNil(desk.order, "taken out again: no order")
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(shown(w).doing, "In the order, not started yet: chop")
    lu.assertEquals(shown(w).notes, "Somebody to haul the crop away is missing.")
    press(lab, "MENU_BACK")

    -- the wagons
    sit(lab, lab.fendt1)
    w = key(lab)
    lu.assertEquals(shown(w).doing, "This rig would haul the crop away")
    click(lab, w.firstButton)
    sit(lab, lab.fendt2)
    lab.G.g_gui:closeAllDialogs()
    w = key(lab)
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(shown(w).with, "Chopper 1, Unloader 1, Unloader 2")
    lu.assertEquals(shown(w).notes, "")

    -- started by Space, paused by Enter, replaced by Backspace, on again, stopped
    lu.assertIs(press(lab, "MENU_ACTIVATE"), w.startButton)
    lu.assertEquals(desk.order.state, "running")
    lu.assertEquals(pressable(w), { first = "PAUSE", start = "END IT", rigs = "RIGS" })
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(shown(w).doing, "paused, replaced in 30 s")
    lu.assertIs(press(lab, "MENU_CANCEL"), w.replaceButton)
    lu.assertEquals(shown(w).doing, "paused, replaced")
    click(lab, w.firstButton)
    click(lab, w.startButton)
    lab.game.gui.questions[1].yes()
    lu.assertEquals(desk.order.state, "ready")
    lu.assertEquals(lab.said, { "start", "pause fendt2", "replace fendt2", "goOn fendt2 next", "stop" })

    -- X: another name, C: the list, Esc back to the window
    lu.assertIs(press(lab, "MENU_EXTRA_1"), w.renameButton)
    lu.assertEquals(#lab.game.gui.asked, 1)
    lab.game.gui.asked[1].no()
    lu.assertIs(press(lab, "MENU_EXTRA_2"), w.rigsButton)
    lu.assertTrue(isA(lab.game.gui:top(), lab.env.LotseRigList))
    press(lab, "MENU_BACK")
    lu.assertIs(lab.game.gui:top(), w)
    click(lab, w.rigsButton)
    lu.assertTrue(isA(lab.game.gui:top(), lab.env.LotseRigList))
end

--- the left button down and up at a place of the screen (0 to 1, from the lower left corner)
local function clickAt(lab, x, y)
    lab.game.gui:move(x, y)
    lab.G.g_gui:mouseEvent(x, y, true, false, "MOUSE_BUTTON_LEFT")
    lab.game.gui:wait(50)
    lab.G.g_gui:mouseEvent(x, y, false, true, "MOUSE_BUTTON_LEFT")
    lab.game.gui:wait(300)
end

--- where a place of the world is on the big map (as the check lays it out: the whole map on the screen)
local function onMap(lab, x, z)
    local size = lab.G.g_currentMission.terrainSize
    return (x + size / 2) / size, (size / 2 - z) / size
end

-- Scenario: The player chooses the field on the map
function TestGameWindows:testChoosingTheField()
    needs()
    local lab = play({ field = false })
    lab.farm:field(5, { x = -600, z = 0, size = 100, fruit = "WHEAT", owner = 2 })
    readFields(lab.env.Lotse)
    sit(lab, lab.jaguar)
    local w = key(lab)
    lu.assertEquals(shown(w).field, "-")
    lu.assertEquals(shown(w).notes, "Choose the field on the map.")
    lu.assertEquals(pressable(w), { field = "CHOOSE FIELD", rename = "RENAME", rigs = "RIGS" })
    -- the big map; back with Esc, nothing chosen
    click(lab, w.fieldButton)
    local map = lab.game.gui:top()
    lu.assertTrue(isA(map, lab.env.LotseFieldPicker))
    lu.assertTrue(lab.game.gui.map.fullscreen, "the game's map, on the whole screen")
    lu.assertEquals(#lab.G.g_gui.dialogs, 1, "nothing of the window stays beside the map")
    lu.assertNotNil(lab.game.gui.events.AXIS_MAP_ZOOM_OUT, "it can be zoomed")
    lu.assertEquals(map.info.text, "Choose the field on the map.")
    press(lab, "MENU_BACK")
    lu.assertIs(lab.game.gui:top(), w)
    lu.assertFalse(lab.game.gui.map.fullscreen)
    lu.assertNil(lab.game.gui.events.AXIS_MAP_ZOOM_OUT)
    lu.assertNil(lab.Office.desk:chosenField())

    click(lab, w.fieldButton)
    map = lab.game.gui:top()
    -- above the map it says what is under the mouse
    lab.game.gui:move(onMap(lab, 500, 0))
    lab.game.gui:wait(100)
    lu.assertEquals(map.info.text, "There is no field here.")
    lab.game.gui:move(onMap(lab, -600, 10))
    lab.game.gui:wait(100)
    lu.assertEquals(map.info.text, "You may not work on field 5.")
    lab.game.gui:move(onMap(lab, 30, -40))
    lab.game.gui:wait(100)
    lu.assertEquals(map.info.text, "Field 12 · Mais, ripe · 4.0 ha")
    -- zoomed in this window too (the game zooms its map only while no dialog is open)
    map.map.accumZoomInput = -1
    lab.game.gui:wait(50)
    lu.assertTrue(map.map.mapZoom > 1, map.map.mapZoom)
    -- a click beside the fields chooses nothing
    clickAt(lab, onMap(lab, -600, 10))
    lu.assertIs(lab.game.gui:top(), map)
    lu.assertEquals(map.info.text, "You may not work on field 5.")
    clickAt(lab, onMap(lab, 500, 0))
    lu.assertIs(lab.game.gui:top(), map)
    -- a click on field 12: back in the window, with the field
    clickAt(lab, onMap(lab, 30, -40))
    lu.assertIs(lab.game.gui:top(), w)
    lu.assertEquals(shown(w).field, "Field 12 · Mais, ripe · 4.0 ha")
    lu.assertEquals(shown(w).notes, "")
    lu.assertEquals(pressable(w), { first = "MAKE ORDER", field = "CHOOSE FIELD", rename = "RENAME", rigs = "RIGS" })
    lu.assertFalse(lab.game.gui.map.fullscreen)
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(shown(w).with, "Chopper 1")
    lu.assertEquals(lab.Office.desk.order.field.id, "12")
end

--- waits with the windows open, the mod at work
local function waits(lab, ms)
    for _ = 1, ms / 50 do
        lab.Office.update(50)
        lab.game.gui:wait(50)
    end
end

-- Scenario: A field parted while he plays
function TestGameWindows:testAFieldParted()
    needs()
    local lab = play()
    sit(lab, lab.jaguar)
    local w = key(lab)
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(shown(w).field, "Field 12 · Mais, ripe · 4.0 ha")
    press(lab, "MENU_BACK")
    waits(lab, 15000)
    -- he parts it: a track of 10 m through it, the larger part is where its middle was
    lab.farm:noField(-60, -50, -100, 100)
    w = key(lab)
    waits(lab, 3000)
    lu.assertEquals(shown(w).field, "Field 12b · Mais, ripe · 3.0 ha", "the order is for the part where its place lies")
    lu.assertEquals(shown(w).with, "Chopper 1")
    -- on the map: both parts, and what is between them is none
    click(lab, w.fieldButton)
    local map = lab.game.gui:top()
    for _, at in ipairs({ { -80, "Field 12a · Mais, ripe · 0.8 ha" }, { -55, "There is no field here." }, { 0, "Field 12b · Mais, ripe · 3.0 ha" } }) do
        lab.game.gui:move(onMap(lab, at[1], 10))
        lab.game.gui:wait(100)
        lu.assertEquals(map.info.text, at[2])
    end
    clickAt(lab, onMap(lab, -80, 10))
    lu.assertEquals(lab.Office.desk.order.field.id, "12a")
    -- what the crew gets of it is the part, not the field the map has
    local x0, x1 = math.huge, -math.huge
    for _, p in ipairs(lab.Office.desk.order.field.points) do x0, x1 = math.min(x0, p.x), math.max(x1, p.x) end
    lu.assertAlmostEquals(x0, -100, 1)
    lu.assertAlmostEquals(x1, -60, 1)
end

-- Scenario: The fields are still being read
function TestGameWindows:testWhileTheFieldsAreRead()
    needs()
    local folder = "savegames/savegame3"
    local before = play({ savegame = folder })
    sit(before, before.jaguar)
    press(before, key(before) and "MENU_ACCEPT")
    before.G.FSCareerMissionInfo.saveToXMLFile(before.G.g_currentMission.missionInfo)
    local lab = play({ savegame = folder, saved = before.game.gui.saved, unread = true, field = false })
    sit(lab, lab.jaguar)
    local w = key(lab)
    lu.assertEquals(shown(w).notes, "The fields are still being read.")
    lu.assertNil(lab.Office.desk.order)
    click(lab, w.fieldButton)
    lu.assertEquals(lab.game.gui:top().info.text, "The fields are still being read.")
    press(lab, "MENU_BACK")
    -- then the order of the savegame is there again
    waits(lab, 3000)
    lu.assertEquals(shown(lab.game.gui:top()).field, "Field 12 · Mais, ripe · 4.0 ha")
    lu.assertEquals(shown(lab.game.gui:top()).with, "Chopper 1")
end

-- Scenario: Rigs are added to a running order
function TestGameWindows:testAddedToARunningOrder()
    needs()
    local lab = play()
    sit(lab, lab.jaguar)
    press(lab, key(lab) and "MENU_ACCEPT")
    lab.G.g_gui:closeAllDialogs()
    sit(lab, lab.fendt1)
    local w = key(lab)
    press(lab, "MENU_ACCEPT")
    press(lab, "MENU_ACTIVATE")
    lab.G.g_gui:closeAllDialogs()
    sit(lab, lab.fendt2)
    w = key(lab)
    lu.assertEquals(pressable(w), { first = "PUT IT IN", start = "END IT", rigs = "RIGS" })
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(lab.said, { "start", "add fendt2" })
    lu.assertEquals(shown(w).with, "Chopper 1, Unloader 1, Unloader 2")
    lu.assertEquals(pressable(w).first, "PAUSE")
end

-- Scenario: Started, stopped, done
function TestGameWindows:testEndingIsAskedOnce()
    needs()
    for _, language in ipairs({ "en", "de" }) do
        local lab = play({ language = language })
        sit(lab, lab.jaguar)
        local w = key(lab)
        press(lab, "MENU_ACCEPT")
        sit(lab, lab.fendt1)
        press(lab, "MENU_ACCEPT")
        press(lab, "MENU_ACTIVATE")
        lu.assertEquals(lab.Office.desk.order.state, "running")
        -- Space again: the game's yes/no dialog asks, nothing has ended yet
        lu.assertIs(press(lab, "MENU_ACTIVATE"), w.startButton)
        local asked = lab.game.gui.questions
        lu.assertEquals(#asked, 1)
        lu.assertEquals(asked[1].text, language == "de" and "Auftrag wirklich beenden?" or "Really end the order?")
        lu.assertEquals(lab.Office.desk.order.state, "running")
        asked[1].no()
        lu.assertEquals(lab.Office.desk.order.state, "running")
        lu.assertEquals(lab.said, { "start" })
        click(lab, w.startButton)
        asked[2].yes()
        lu.assertEquals(lab.Office.desk.order.state, "ready")
        lu.assertEquals(lab.said, { "start", "stop" })
        lu.assertEquals(pressable(w).start, "START", "the window shows it at once")
    end
end

function TestGameWindows:testChoosingTheSilo()
    needs()
    local lab = play()
    sit(lab, lab.jaguar)
    local w = key(lab)
    press(lab, "MENU_ACCEPT")
    local option = w.siloOption
    lu.assertTrue(visible(option))
    -- the bunker silo, the nearest, and the plant; not the grain silo, nor the bunker silo closed at one end (nearer still)
    lu.assertEquals(#option.texts, 2)
    lu.assertEquals(option.texts[1], "Fahrsilo Hof - 400 m")
    lu.assertEquals(option.texts[2], "Biogasanlage - 800 m")
    lu.assertEquals(lab.Office.desk.order.silo.id, "bunker")
    click(lab, option.rightButtonElement)
    lu.assertEquals(lab.Office.desk.order.silo.id, "biogas")
    lu.assertEquals(option.state, 2)
    -- a running order keeps its silo
    sit(lab, lab.fendt1)
    lab.G.g_gui:closeAllDialogs()
    w = key(lab)
    press(lab, "MENU_ACCEPT")
    press(lab, "MENU_ACTIVATE")
    lu.assertTrue(w.siloOption.disabled)
    lu.assertEquals(#w.siloOption.texts, 1)
    lu.assertStrContains(w.siloOption.texts[1], "Biogasanlage")
end

function TestGameWindows:testRenaming()
    needs()
    local lab = play()
    sit(lab, lab.fendt1)
    local w = key(lab)
    click(lab, w.renameButton)
    local asked = lab.game.gui.asked[1]
    lu.assertEquals({ asked.text, asked.most }, { "Unloader 1", 30 })
    asked.ok("Hansi")
    lu.assertEquals(shown(w).name, "Hansi")
    -- in the list: the selected row
    click(lab, w.rigsButton)
    local list = lab.game.gui:top()
    lu.assertEquals(list:chosenRow().name, "Chopper 1")
    lab.game.gui:press("MENU_AXIS_UP_DOWN", -1)
    lu.assertEquals(list:chosenRow().name, "Hansi")
    press(lab, "MENU_EXTRA_1")
    lab.game.gui.asked[2].ok("Max")
    lu.assertEquals(list:chosenRow().name, "Max")
    lab.game.gui.asked[2].no()
    -- that is no name
    press(lab, "MENU_EXTRA_1")
    lab.game.gui.asked[3].ok("   ")
    lu.assertEquals(list:chosenRow().name, "Max")
end

function TestGameWindows:testGettingIn()
    needs()
    local lab = play()
    sit(lab, nil)
    local list = key(lab)
    local names = {}
    for i, row in ipairs(list.rows) do names[i] = row.name end
    lu.assertEquals(names, { "Chopper 1", "Unloader 1", "Unloader 2" }, "the tractor alone is none")
    -- the button of a row
    local cells = list.rigList.elements
    lu.assertEquals(#cells, 3)
    lu.assertEquals(cells[2]:getAttribute("name").text, "Unloader 1")
    click(lab, cells[2]:getAttribute("enter"))
    lu.assertIs(lab.farm.entered, lab.fendt1)
    lu.assertNil(lab.game.gui:top(), "all of its windows are closed")
    -- in a rig: not into that one again; the button below, and Enter, for the selected row
    sit(lab, lab.fendt1)
    list = key(lab) and (press(lab, "MENU_EXTRA_2") and lab.game.gui:top())
    lu.assertTrue(isA(list, lab.env.LotseRigList))
    click(lab, list.rigList.elements[2]:getAttribute("machine"))          -- (the row is chosen by a click on it)
    lu.assertEquals(list:chosenRow().name, "Unloader 1")
    lu.assertTrue(list.rigList.elements[2]:getAttribute("enter").disabled)
    lu.assertTrue(list.enterButton.disabled)
    lab.game.gui:press("MENU_AXIS_UP_DOWN", -1)
    lu.assertIs(press(lab, "MENU_ACCEPT"), list.enterButton)
    lu.assertIs(lab.farm.entered, lab.fendt2)
    lu.assertEquals(#lab.G.g_gui.dialogs, 0)
end

-- Scenario: The order seen and started from outside
function TestGameWindows:testStartedOnFoot()
    needs()
    local lab = play()
    local function seen(list)
        return { list.orderTitle.text, list.orderState.text, list.orderWith.text, list.orderSilo.text, list.notes.text }
    end
    sit(lab, nil)
    local list = key(lab)
    lu.assertEquals(seen(list), { "No order yet", "", "", "", "Get into a rig and make an order there." })
    lu.assertFalse(visible(list.startButton) or visible(list.withLabel) or visible(list.siloLabel))
    for _, vehicle in ipairs({ lab.jaguar, lab.fendt1 }) do
        lab.G.g_gui:closeAllDialogs()
        sit(lab, vehicle)
        key(lab)
        press(lab, "MENU_ACCEPT")
    end
    lab.G.g_gui:closeAllDialogs()
    sit(lab, nil)
    list = key(lab)
    lu.assertEquals(seen(list), { "Field 12 · chop Mais", "not started yet", "Chopper 1, Unloader 1", "Fahrsilo Hof - 400 m", "" })
    lu.assertEquals(list.rigList.elements[1]:getAttribute("doing").text, "not started yet")
    -- by its key, then ended by the mouse: asked once
    lu.assertIs(press(lab, "MENU_ACTIVATE"), list.startButton)
    lu.assertEquals(lab.said, { "start" })
    lu.assertEquals(seen(list)[2], "running")
    lu.assertEquals(list.startButton.text, "END IT")
    lu.assertIs(lab.game.gui:top(), list)
    click(lab, list.startButton)
    local asked = lab.game.gui.questions
    lu.assertEquals({ #asked, asked[1].text }, { 1, "Really end the order?" })
    asked[1].no()
    lu.assertEquals(lab.Office.desk.order.state, "running")
    click(lab, list.startButton)
    asked[2].yes()
    lu.assertEquals(lab.said, { "start", "stop" })
    lu.assertEquals({ seen(list)[2], list.startButton.text }, { "not started yet", "START" })
end

--- the components' masses (kg) of a vehicle's .xml, as Vehicle:loadComponentFromXML reads them
local function xmlMass(path)
    local kg = 0
    local base = Game.read(path):match("<base>(.-)</base>")
    for mass in base:match("<components[^>]*>(.-)</components>"):gmatch('<component [^>]-mass="([%d%.]+)"') do kg = kg + tonumber(mass) end
    return kg / 1000
end

--- the first Fendt's wagon with chopped maize in it
local function fill(lab, litres)
    local G, wagon = lab.G, lab.fendt1.childVehicles[2]
    local unit = wagon.spec_fillUnit.fillUnits[1]
    unit.fillLevel, unit.fillType = litres, G.FillType.CHAFF
    if litres > 0 then unit.lastValidFillType = G.FillType.CHAFF end
    return unit.capacity
end

-- Scenario: What it reads of the game
function TestGameWindows:testLoadAndPowerFromTheGame()
    needs()
    local lab = play()
    local capacity = fill(lab, 32400)
    local rigs = {}
    for _, rig in ipairs(lab.env.Lotse.Rigs.all(1)) do rigs[rig.id] = rig end
    -- (the first motor configuration of each: a Fendt 1038 Vario with 396 hp, the Jaguar 990 with 925 hp, as the shop says)
    lu.assertAlmostEquals(rigs.fendt1.kw * 1.35962, 396, 1)
    lu.assertAlmostEquals(rigs.jaguar.kw * 1.35962, 925, 1)
    lu.assertAlmostEquals(rigs.fendt1.emptyMass, xmlMass(FOLDER .. FENDT .. ".xml") + xmlMass(CARGOS .. ".xml"), 1e-9)
    lu.assertAlmostEquals(rigs.jaguar.emptyMass, xmlMass(FOLDER .. JAGUAR .. ".xml"), 1e-9)
    lu.assertEquals({ rigs.fendt1.capacity, rigs.fendt1.filled, rigs.fendt1.fill, rigs.fendt1.lastFill },
                    { capacity, 32400, "CHAFF", "CHAFF" })
    lu.assertEquals({ rigs.fendt2.filled, rigs.fendt2.fill, rigs.fendt2.lastFill }, { 0, nil, nil }, "nothing in it, ever")
    lu.assertAlmostEquals(lab.env.Lotse.Rigs.perLiter().CHAFF, 0.0003, 1e-12)
    lu.assertAlmostEquals(lab.env.Lotse.Rigs.perLiter().WHEAT, 0.00078, 1e-12)
    -- a vehicle of some mod with no motor the game knows: no hp per tonne, the window still opens
    rawset(lab.fendt2.spec_motorized, "motor", nil)
    for _, rig in ipairs(lab.env.Lotse.Rigs.all(1)) do rigs[rig.id] = rig end
    lu.assertNil(rigs.fendt2.kw)
    sit(lab, lab.fendt2)
    lu.assertEquals(key(lab).rigPower.text, "hp per tonne not known")
end

-- Scenario: Every rig in the list
-- Scenario: What the unloaders of the order take together
function TestGameWindows:testLoadAndPowerInTheWindows()
    needs()
    local lab = play()
    local capacity = fill(lab, 32400)
    local Desk = lab.env.Lotse.require("order.Desk")
    local function say(text) return lab.Office.say(text) end
    sit(lab, lab.fendt1)
    local w = key(lab)
    local percent = math.floor(32400 / capacity * 100 + 0.5)
    lu.assertEquals(w.rigLoad.text, say({ "loadOf", 32400, capacity, percent, 10 }))
    lu.assertStrContains(w.rigLoad.text, "32,400 of ")
    lu.assertStrContains(w.rigPower.text, " hp per tonne")
    lu.assertTrue(visible(w.loadBar) and visible(w.powerBar))
    lu.assertAlmostEquals(w.loadBar.size[1], w.loadBarBack.size[1] * 32400 / capacity, 1e-9)
    lu.assertTrue(w.powerBar.size[1] > 0)
    local good = lab.env.Lotse.require("order.Loads").LIMITS.good
    lu.assertNotNil(good)
    -- the chopper: no tank, no bar of a load
    press(lab, "MENU_BACK")
    sit(lab, lab.jaguar)
    w = key(lab)
    lu.assertEquals(w.rigLoad.text, "no tank")
    lu.assertFalse(visible(w.loadBar))
    lu.assertTrue(visible(w.powerBar))
    -- an order with the chopper and both Fendt; the list
    press(lab, "MENU_ACCEPT")
    for _, fendt in ipairs({ lab.fendt1, lab.fendt2 }) do
        press(lab, "MENU_BACK")
        sit(lab, fendt)
        key(lab)
        press(lab, "MENU_ACCEPT")
    end
    local list = press(lab, "MENU_EXTRA_2") and lab.game.gui:top()
    lu.assertTrue(isA(list, lab.env.LotseRigList))
    local loads, powers = {}, {}
    for i, cell in ipairs(list.rigList.elements) do
        loads[i], powers[i] = cell:getAttribute("load").text, cell:getAttribute("power").text
        lu.assertTrue(visible(cell:getAttribute("powerBar")))
    end
    lu.assertEquals(loads, { "no tank", say({ "loadShort", 32400, capacity }), say({ "loadShort", 0, capacity }) })
    for _, p in ipairs(powers) do lu.assertStrMatches(p, "%d+ hp/t") end
    lu.assertEquals(list.sumText.text, say({ "orderSum", "12", 2, 2 * capacity }))
    lu.assertTrue(visible(list.sumText))
    lu.assertNotNil(Desk)
end

-- Scenario: Order and names are kept with the savegame
function TestGameWindows:testSavedAndLoaded()
    needs()
    local folder = "savegames/savegame3"
    local lab = play({ savegame = folder })
    sit(lab, lab.jaguar)
    local w = key(lab)
    press(lab, "MENU_ACCEPT")
    click(lab, w.siloOption.rightButtonElement)
    sit(lab, lab.fendt1)
    press(lab, "MENU_ACCEPT")
    sit(lab, lab.fendt2)
    press(lab, "MENU_ACCEPT")
    press(lab, "MENU_EXTRA_1")
    lab.game.gui.asked[1].ok("Max")
    press(lab, "MENU_ACTIVATE")
    press(lab, "MENU_ACCEPT")
    lu.assertEquals(shown(w).doing, "paused, replaced in 30 s")
    -- the game saves
    local missionInfo = lab.G.g_currentMission.missionInfo
    lab.G.FSCareerMissionInfo.saveToXMLFile(missionInfo)
    lu.assertNotNil(lab.game.gui.saved[folder .. "/FS25_Lotse.xml"])

    -- and loads: the order goes on, the paused one is paused again
    local again = play({ savegame = folder, saved = lab.game.gui.saved })
    lu.assertEquals(again.said, {})
    again.Office.update(16)
    lu.assertEquals(again.said, { "start", "pause fendt2" })
    sit(again, again.fendt2)
    w = key(again)
    lu.assertEquals(shown(w), { name = "Max", machine = "1000 Vario + CARGOS 750", doing = "paused, replaced in 30 s",
                                field = "Field 12 · Mais, ripe · 4.0 ha", with = "Chopper 1, Unloader 1, Max", notes = "" })
    lu.assertStrContains(w.siloOption.texts[w.siloOption.state], "Biogasanlage")
    -- nothing saved: a game without the file
    local none = play({ savegame = "savegames/savegame4" })
    none.Office.update(16)
    lu.assertNil(none.Office.desk.order)
end

TestGameWindowNames = {}

--- the names the game's dialogs have, of their own or through their classes: the fields and functions of
--- DialogElement, ScreenElement, FrameElement, GuiElement
local function namesOfTheGamesDialogs()
    local out = {}
    for _, class in ipairs({ "DialogElement", "ScreenElement", "FrameElement", "GuiElement" }) do
        local text = Game.read(SOURCE .. "/dataS/scripts/gui/elements/" .. class .. ".lua")
        for name in text:gmatch("self%.([%a_][%w_]*)") do out[name] = class end
        for name in text:gmatch("function " .. class .. "[:.]([%a_][%w_]*)") do out[name] = class end
    end
    return out
end

--- what the game calls on a dialog of a mod, meant to be given by it
local OVERRIDES = { new = true, onCreate = true, onOpen = true, onClose = true, update = true, onClickBack = true }

--- no method, field or id of the mod's windows has a name the game's dialogs use (the window's "selected" was one: it
--- broke the game's own one)
function TestGameWindowNames:testNoNameOfTheGamesDialogs()
    needs()
    local game = namesOfTheGamesDialogs()
    lu.assertEquals(game.selected, "GuiElement")
    for _, window in ipairs({ { "OrderWindow", "LotseOrderWindow", "orderWindow" }, { "RigList", "LotseRigList", "rigList" } }) do
        local script = Build.read(ROOT .. "/game/FS25_Lotse/scripts/" .. window[1] .. ".lua")
        local names = {}
        for name in script:gmatch("function " .. window[2] .. "[:.]([%a_][%w_]*)") do names[name] = "function" end
        for name in script:gmatch("self%.([%a_][%w_]*)%s*=") do names[name] = "field" end
        for name in Build.read(ROOT .. "/game/FS25_Lotse/gui/" .. window[3] .. ".xml"):gmatch('%sid="([%w_]+)"') do names[name] = "id" end
        lu.assertNotNil(names.refresh, window[1])
        for name, what in pairs(names) do
            if not OVERRIDES[name] then
                lu.assertNil(game[name], window[1] .. ": the " .. what .. " " .. name .. " is one of " .. tostring(game[name]))
            end
        end
    end
end

TestGameWindowsFit = {}

--- what of a window is too big for its place: texts cut off or made smaller, buttons beyond the window's edge
local function tooBig(window)
    local out, box = {}, nil
    local function walk(element)
        if not element.visible then return end
        if element.profile == "fs25_dialogBg" then box = element end
        if element.sourceText ~= nil and element.sourceText ~= "" then
            if element.text ~= element.sourceText or element.textSize < element.defaultTextSize - 1e-9 then
                out[#out + 1] = "cut: " .. element.sourceText .. " -> " .. tostring(element.text)
            end
        end
        for _, child in ipairs(element.elements) do walk(child) end
    end
    for _, element in ipairs(window.elements) do walk(element) end
    local left, right = box.absPosition[1], box.absPosition[1] + box.absSize[1]
    for _, button in ipairs(window.buttonBox.elements) do
        if button.visible then
            local x1, x2 = button.absPosition[1], button.absPosition[1] + button.absSize[1]
            if x1 < left - 1e-6 or x2 > right + 1e-6 then
                out[#out + 1] = string.format("beyond the window: %s (%d px)", tostring(button.sourceText or button.profile),
                                              math.floor(math.max(left - x1, x2 - right) * 1920 + 0.5))
            end
        end
    end
    return out
end

--- no text wider than its place, no row of buttons wider than the window, in English and German: a new order, one with
--- a rig that would join it, one at work with a paused rig, the list
function TestGameWindowsFit:testEverythingFitsItsPlace()
    needs()
    for _, language in ipairs({ "en", "de" }) do
        local lab = play({ language = language })
        local seen = {}
        local function look(name)
            local w = lab.game.gui:top()
            lab.game.gui:wait(300)
            for _, problem in ipairs(tooBig(w)) do seen[#seen + 1] = language .. ", " .. name .. ": " .. problem end
        end
        sit(lab, nil)
        key(lab)
        look("the list without an order")
        press(lab, "MENU_BACK")
        sit(lab, lab.jaguar)
        key(lab)
        look("new order")
        press(lab, "MENU_ACCEPT")
        look("the chopper in it")
        press(lab, "MENU_EXTRA_2")
        look("the list, not started")
        press(lab, "MENU_BACK")
        sit(lab, lab.fendt1)
        press(lab, "MENU_BACK")
        key(lab)
        look("one that would join")
        press(lab, "MENU_ACCEPT")
        press(lab, "MENU_ACTIVATE")
        look("at work")
        press(lab, "MENU_ACCEPT")
        look("paused")
        press(lab, "MENU_EXTRA_2")
        look("the list")
        lu.assertEquals(seen, {})
    end
end

--- nothing on the screen is the whole atlas of the game's pictures, as an image without a slice of it is (a smear of
--- text, as the bar above the map was): the order window, the big map, the list
function TestGameWindowsFit:testNoImageIsTheWholeAtlas()
    needs()
    local lab = play({ field = false })
    local seen = {}
    local function look(name)
        lab.game.gui:wait(300)
        for _, d in ipairs(lab.game.gui:draw()) do
            if d.kind == "image" and d.slice == Gui.WHOLE_ATLAS and d.color[4] > 0 then
                seen[#seen + 1] = string.format("%s: %d x %d px at %d, %d", name, d.w, d.h, d.x, d.y)
            end
        end
    end
    sit(lab, lab.jaguar)
    local w = key(lab)
    look("the order window")
    click(lab, w.fieldButton)
    look("the map")
    press(lab, "MENU_BACK")
    press(lab, "MENU_EXTRA_2")
    look("the list")
    lu.assertEquals(seen, {})
end

--- what whoever drives says why (order.Reasons): each fits, in the chopper's window at work, under the line why it has no
--- pause, in English and German
function TestGameWindowsFit:testEveryReasonFitsItsPlace()
    needs()
    local Reasons = require("order.Reasons")
    local all = {}
    for why in pairs(Reasons.WORDS) do all[#all + 1] = why end
    table.sort(all)
    for _, why in ipairs(Reasons.EXAMPLES) do all[#all + 1] = why end
    for _, language in ipairs({ "en", "de" }) do
        local lab = play({ language = language })
        local now
        lab.env.Lotse.crews.why = function() return now end
        sit(lab, lab.jaguar)
        key(lab)
        press(lab, "MENU_ACCEPT")
        sit(lab, lab.fendt1)
        press(lab, "MENU_BACK")
        key(lab)
        press(lab, "MENU_ACCEPT")
        press(lab, "MENU_ACTIVATE")
        press(lab, "MENU_BACK")
        sit(lab, lab.jaguar)
        local w = key(lab)
        local seen = {}
        for _, why in ipairs(all) do
            now = why
            lab.game.gui:wait(300)
            local lines = select(2, w.notes.text:gsub("\n", "")) + 1
            if lines ~= 2 then seen[#seen + 1] = string.format("%s: %d notes: %s", why, lines, w.notes.text) end
            if language == "de" and w.notes.text:find(why, 1, true) then seen[#seen + 1] = "in English: " .. why end
            for _, problem in ipairs(tooBig(w)) do seen[#seen + 1] = language .. ", " .. why .. ": " .. problem end
        end
        -- and in the list, above the rigs: of the whole crew, and of one rig by its name
        press(lab, "MENU_EXTRA_2")
        local list = lab.game.gui:top()
        for _, whose in ipairs({ "all", "fendt1" }) do
            lab.env.Lotse.crews.why = function(_, id) return (whose == "all" or id == whose) and now or nil end
            for _, why in ipairs(all) do
                now = why
                list:refresh()
                lab.game.gui:wait(50)
                lu.assertNotEquals(list.notes.text, "")
                for _, problem in ipairs(tooBig(list)) do seen[#seen + 1] = language .. ", list, " .. why .. ": " .. problem end
            end
        end
        lu.assertEquals(seen, {})
    end
end

TestGamePicture = {}

local function sRGB(v) return v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055 end

--- the pictures of the windows (game/check/picture.lua): a dark text on the green of a selected row is as dark as on
--- the screen, not a faint olive (its edges blended as light made it so)
function TestGamePicture:testADarkTextOnALightRow()
    needs()
    local Picture, Font = require("picture"), require("font")
    local green = { 0.2, 0.45, 0.01, 1 }
    local picture = Picture.new(200, 40, Font.load(FOLDER))
    picture:each(0, 0, 200, 40, green)
    picture:draw({ { kind = "text", text = "Abfahrer 2", x = 10, y = 14, size = 16, bold = false, align = "left",
                     color = { 0.00439, 0.00478, 0.00368, 1 } } })
    local darkest = 1
    for i = 0, 200 * 40 - 1 do darkest = math.min(darkest, sRGB(picture.data[i * 3 + 1])) end
    lu.assertTrue(darkest < 0.35 * sRGB(green[2]), "the darkest of the text: " .. darkest .. " of " .. sRGB(green[2]))
end
