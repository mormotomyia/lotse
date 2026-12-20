--[[
Pictures of the mod's windows with example data, in German, to judge how they look before they are in the game: the mod as
it is, in the game's own GUI (gui.lua), drawn by picture.lua.

  luajit game/check/pictures.lua <folder for the pictures>        (it must exist; needs what tools/build-lotse.ps1 unpacks)
]]
local root = (arg[0]:gsub("\\", "/"):match("^(.*)/game/check/[^/]*$")) or "."
package.path = root .. "/game/check/?.lua;" .. package.path
local Build = dofile(root .. "/game/build.lua")
local Game, Gui, Farm, Picture = require("game"), require("gui"), require("farm"), require("picture")

local OUT = assert(arg[1], "which folder?"):gsub("\\", "/")

local files = Build.files(root)

--- the game with the mod, its windows ready; the desk sees `world` instead of what is on the map; field 12 chosen on
--- the map, unless field is false
local function play(world, field)
    local game = Game.new(assert(Game.source(), "no gamesource: tools/build-lotse.ps1"))
    game.language = "de"
    Gui.install(game, { folder = Game.folder(), files = files })
    Farm.install(game, Game.folder())
    local env = game.loadMod("FS25_Lotse", files)
    game.texts.button_ok = "OK"
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    local Office = env.Lotse.Office
    Office.look = function() Office.desk:look(world) end
    for name in pairs(env.Lotse.crews) do env.Lotse.crews[name] = function() return true end end
    env.Lotse.crews.reaches = function() return nil end
    env.Lotse.crews.isDone = function() return false end
    env.Lotse.crews.why = function() return nil end         -- (nobody stands: no note why)
    env.Lotse.crews.stateOf = function(_, id) return world.states and world.states[id] end
    Office.look()
    if field ~= false then Office.desk:chooseField(field or 12) end
    return game, env, Office
end

local function field(id, x, crop)
    return { id = id, name = tostring(id), x = x, z = 0, crop = crop, area = 8.4, points = { { x = x - 90, z = -90 }, { x = x + 90, z = -90 },
             { x = x + 90, z = 90 }, { x = x - 90, z = 90 } } }
end

local function silo(id, name, x, ...)
    local fills = {}
    for _, f in ipairs({ ... }) do fills[f] = true end
    return { id = id, name = name, x = x, z = 0, takes = function(fill) return fills[fill] == true end }
end

local function example()
    local maize = { name = "MAIZE", title = "Mais", chopped = "CHAFF", threshed = "MAIZE" }
    local wheat = { name = "WHEAT", title = "Weizen", chopped = "CHAFF", threshed = "WHEAT" }
    local cargos = "1050 Vario + CARGOS 750"
    -- (how much is in each, what it weighs empty (t), its motor's peak power (kW: metric hp / 1.35962); examples)
    local function kw(hp) return hp / 1.35962 end
    return {
        rigs = {
            { id = "j1", machine = "JAGUAR 990 TT", kind = "chopper", capacity = 0, x = 20, z = 0, emptyMass = 19.6, kw = kw(925) },
            { id = "f1", machine = cargos, kind = "loaderWagon", capacity = 44500, x = 100, z = 0, filled = 32400, fill = "CHAFF",
              emptyMass = 25, kw = kw(517) },
            { id = "f2", machine = cargos, kind = "loaderWagon", capacity = 44500, x = 110, z = 0, filled = 44500, fill = "CHAFF",
              emptyMass = 25, kw = kw(517) },
            { id = "f3", machine = cargos, plain = "1050 Vario", known = "Max", kind = "loaderWagon", capacity = 44500, x = 120, z = 0,
              filled = 0, lastFill = "CHAFF", emptyMass = 25, kw = kw(517) },
            { id = "a1", machine = "AXION 960 + CARGOS 760", kind = "loaderWagon", capacity = 50000, x = 130, z = 0, filled = 0,
              emptyMass = 23, kw = kw(445) },
            { id = "l1", machine = "LEXION 8900 TT", kind = "combine", capacity = 18000, x = 900, z = 0, filled = 6200, fill = "WHEAT",
              emptyMass = 24, kw = kw(790) },
            { id = "u1", machine = "1050 Vario + GTW 330", kind = "augerWagon", capacity = 33000, x = 910, z = 0, filled = 0,
              emptyMass = 24, kw = kw(517) },
            { id = "u2", machine = "930 Vario + ULW 5000", kind = "augerWagon", capacity = 92000, x = 920, z = 0, filled = 0,
              emptyMass = 30, kw = kw(300) },
            { id = "t1", machine = "TGX 18.500 + SKS 30/1050", kind = "tipper", capacity = 59400, x = 930, z = 0, filled = 0,
              emptyMass = 18, kw = kw(500) },
            { id = "t2", machine = "724 Vario + HW 80 + HW 80", kind = "tipper", capacity = 36000, x = 100, z = 0, filled = 0,
              emptyMass = 14, kw = kw(246), trouble = { "troubleTrailers" } },
        },
        perLiter = { CHAFF = 0.00030, WHEAT = 0.00078, MAIZE = 0.00072 },
        fields = { field(12, 0, maize), field(27, 900, wheat) },
        silos = { silo("b", "Fahrsilo Hof", 420, "CHAFF"), silo("g", "Biogasanlage Nord", -1460, "CHAFF"), silo("w", "Getreidesilo", 500, "WHEAT", "MAIZE") },
    }
end

--- the order of field 12 with these rigs in it
local function with(office, world, ...)
    for _, id in ipairs({ ... }) do
        world.sitsIn = id
        office.look()
        office.desk:press("first")
    end
end

--- draws what is open now and saves the part of the screen that is around it
local function save(game, name, whole)
    local picture = Picture.new(game.gui.width, game.gui.height, game.gui.font)
    local list = game.gui:draw()
    picture:draw(list)
    local x1, y1, x2, y2 = math.huge, math.huge, 0, 0
    for _, d in ipairs(list) do
        if d.kind == "image" and d.slice:match("dialogue_box") then
            x1, y1, x2, y2 = math.min(x1, d.x), math.min(y1, d.y), math.max(x2, d.x + d.w), math.max(y2, d.y + d.h)
        end
    end
    local margin = 24
    picture:save(OUT .. "/" .. name .. ".bmp", not whole and { x = math.floor(x1) - margin, y = math.floor(game.gui.height - y2) - margin,
                                                               w = math.floor(x2 - x1) + 2 * margin, h = math.floor(y2 - y1) + 2 * margin } or nil)
    for _, l in ipairs(game.log) do print(name, l.level, l.text) end
    print("  " .. name)
end

local function window(name, prepare, whole, field)
    local world = example()
    local game, env, office = play(world, field)
    prepare(world, office, game)
    game.G.g_localPlayer.vehicle = { rootVehicle = { getUniqueId = function() return world.sitsIn end } }
    game.G.g_gui:showDialog(env.LotseOrderWindow.NAME)
    game.gui:wait(50)
    save(game, name, whole)
end

window("1-neuer-auftrag", function(world) world.sitsIn = "j1" end, false, false)
window("1b-feld-gewaehlt", function(world) world.sitsIn = "j1" end)
window("1c-arbeit-waehlen", function(world) world.sitsIn = "t1" end, false, 27)
window("2-dazu", function(world, office)
    with(office, world, "j1", "f1")
    world.sitsIn = "f3"
end, true)
window("3-warum-nicht", function(world, office)
    with(office, world, "f1", "f2")
    world.rigs[3].trouble = { "troubleTrailers" }
    world.sitsIn = "f1"
end)
window("4-laeuft", function(world, office)
    with(office, world, "j1", "f1", "f2", "f3")
    office.desk:press("start")
    world.states = { j1 = "works", f1 = "works", f2 = "toSilo", f3 = "waits" }
    world.sitsIn = "f2"
end)
window("5-pause", function(world, office)
    with(office, world, "j1", "f1", "f2", "f3")
    office.desk:press("start")
    world.sitsIn = "f2"
    office.look()
    office.desk:press("first")
    office.desk:update(6.4)
end)
window("7-dazu-waehrend-es-laeuft", function(world, office)
    with(office, world, "j1", "f1", "f2")
    office.desk:press("start")
    world.states = { j1 = "works", f1 = "works", f2 = "toSilo" }
    world.sitsIn = "a1"
end)
window("8-haecksler-laeuft", function(world, office)
    with(office, world, "j1", "f1", "f2")
    office.desk:press("start")
    world.states = { j1 = "works", f1 = "works", f2 = "toSilo" }
    world.sitsIn = "j1"
end)

-- the big map: the check draws no map (the game's IngameMap is not in the zip), only what lies over it
do
    local world = example()
    local game, env, office = play(world, false)
    world.sitsIn = "j1"
    game.G.g_localPlayer.vehicle = { rootVehicle = { getUniqueId = function() return world.sitsIn end } }
    env.Lotse.FieldReader.at = function(x) return x < 100 and 12 or nil end
    game.G.g_gui:showDialog(env.LotseOrderWindow.NAME)
    game.gui:wait(50)
    game.gui:click(game.gui:top().fieldButton)
    game.gui:move(0.5, 0.5)
    game.gui:wait(100)
    save(game, "9-karte", true)
end

do
    local world = example()
    local game, env, office = play(world)
    with(office, world, "j1", "f1", "f2", "f3")
    office.desk:press("start")
    world.states = { j1 = "works", f1 = "works", f2 = "toSilo", f3 = "waits" }
    world.sitsIn = "f2"
    game.G.g_localPlayer.vehicle = { rootVehicle = { getUniqueId = function() return world.sitsIn end } }
    game.G.g_gui:showDialog(env.LotseRigList.NAME)
    game.gui:wait(50)
    game.gui:press("MENU_AXIS_UP_DOWN", -1)
    save(game, "6-alle-gespanne", true)
end

--- the list on foot: no order; one that lacks something; one that can be started
for name, rigs in pairs({ ["6b-zu-fuss-kein-auftrag"] = {}, ["6c-zu-fuss-es-fehlt-was"] = { "f1", "f2" }, ["6d-zu-fuss-startbereit"] = { "j1", "f1", "f2", "f3" } }) do
    local world = example()
    local game, env, office = play(world)
    with(office, world, unpack(rigs))
    world.sitsIn = nil
    game.G.g_gui:showDialog(env.LotseRigList.NAME)
    game.gui:wait(50)
    save(game, name, true)
end
