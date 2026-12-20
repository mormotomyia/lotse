--[[
The destinations of the fields in the running AutoDrive (features/field_targets.feature): game/FS25_Lotse/scripts/FieldTargets.lua
and Network.lua in the game's own scripts (game/check), with an AutoDrive that makes, sorts and deletes destinations as the real one
does (3.0.1.4, scripts/Manager/GraphManager.lua:360-548). Skipped where there is no game (as test_game_code.lua).
]]
local lu = require("luaunit")
local ADBuild = require("network.ADBuild")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Game, Gui, Farm = require("game"), require("gui"), require("farm")

local SOURCE, FOLDER = Game.source(), Game.folder()
local SAVEGAME = "savegames/savegame3"

TestGameFieldTargets = {}

local files
--- the game with the mod, a map loaded, field 12 (200 x 200 m)
local function play(q)
    if not SOURCE then lu.skip("the game's scripts are not in build/gamesource (tools/build-lotse.ps1)") end
    if not FOLDER then lu.skip("no installed game (its font, for the mod's windows)") end
    files = files or Build.files(ROOT)
    local game = Game.new(SOURCE)
    game.language = q.language or "de"
    Gui.install(game, { folder = FOLDER, files = files, saved = q.saved })
    local farm = Farm.install(game, FOLDER)
    game.G.g_currentMission.missionInfo.savegameDirectory = SAVEGAME
    local env = game.loadMod("FS25_Lotse", files)
    if q.autoDrive then rawset(env, "FS25_AutoDrive", { ADGraphManager = q.autoDrive }) end
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    farm:field(12, { x = 0, z = 0, size = 200 })
    return { game = game, G = game.G, env = env, farm = farm, Office = env.Lotse.Office }
end

--- a road round field 12, 8 m from its edge, in an AutoDrive with the functions the Lotse uses
local function autoDrive()
    local g = ADBuild.graph()
    local points = {}
    for x = -100, 100, 10 do points[#points + 1] = { x, -108 } end
    for z = -100, 100, 10 do points[#points + 1] = { 108, z } end
    for x = 100, -100, -10 do points[#points + 1] = { x, 108 } end
    for z = 100, -100, -10 do points[#points + 1] = { -108, z } end
    local first = g.add(points[1][1], points[1][2])
    g.link(g.chain(first, { unpack(points, 2) }), first)
    local A = { groups = { All = 1 }, markers = { { id = 5, name = "Hof", group = "All", markerIndex = 1 } }, calls = 0 }
    function A:getWayPoints() return g.nodes end
    function A:getMapMarkers() return self.markers end
    function A:getGroupByName(name) return self.groups[name] end
    function A:addGroup(name)
        self.calls = self.calls + 1
        self.groups[name] = 2
    end
    function A:createMapMarker(id, name)
        self.calls = self.calls + 1
        self.markers[#self.markers + 1] = { id = id, markerIndex = #self.markers + 1, name = name, group = "All" }
    end
    function A:changeMapMarkerGroup(group, index)
        self.calls = self.calls + 1
        if self.groups[group] ~= nil then self.markers[index].group = group end
    end
    function A:removeMapMarker(index)
        self.calls = self.calls + 1
        table.remove(self.markers, index)
        for i, m in ipairs(self.markers) do m.markerIndex = i end
    end
    return A
end

local function waits(lab, s) for _ = 1, s * 20 do lab.Office.update(50) end end

--- the player has changed the fields, and the Lotse looks at them anew
local function lookAnew(lab)
    waits(lab, 11)
    lab.Office.look()
    waits(lab, 10)
end

local function list(A)
    local out = {}
    for i, m in ipairs(A.markers) do out[i] = m.group .. "/" .. m.name end
    return out
end

function TestGameFieldTargets:testAFieldParted()
    local A = autoDrive()
    local lab = play({ autoDrive = A })
    waits(lab, 10)
    lu.assertEquals(list(A), { "All/Hof" }, "a whole field gets none")
    lu.assertEquals(A.calls, 0)
    lab.farm:noField(-5, 5, -100, 100)
    lookAnew(lab)
    lu.assertEquals(list(A), { "All/Hof", "Felder/Feld 12a", "Felder/Feld 12b" })
    lu.assertTrue(A:getWayPoints()[A.markers[2].id].x < -5)
    lu.assertTrue(A:getWayPoints()[A.markers[3].id].x > 5)
    -- nothing more to do, however often it looks
    local calls = A.calls
    lookAnew(lab)
    lu.assertEquals(A.calls, calls)
    -- (none of them is a place to unload)
    local graph = lab.env.Lotse.Network.graph()
    lu.assertEquals({ graph.markers[1].ofField, graph.markers[2].ofField }, { nil, true })
    -- put together again: they go
    for i in ipairs(lab.farm.without) do lab.farm.without[i] = nil end
    lookAnew(lab)
    lu.assertEquals(list(A), { "All/Hof" })
end

function TestGameFieldTargets:testSavedAndLoaded()
    local A = autoDrive()
    local lab = play({ autoDrive = A })
    lab.farm:noField(-5, 5, -100, 100)
    waits(lab, 10)
    lu.assertEquals(#A.markers, 3)
    lab.G.FSCareerMissionInfo.saveToXMLFile(lab.G.g_currentMission.missionInfo)
    local made = lab.env.Lotse.FieldTargets.made()
    lu.assertEquals(#made, 2)
    -- loaded again, the field whole by now: it knows them for its own, and only them
    A.markers[#A.markers + 1] = { id = 30, name = "Feld 12c", group = "Felder", markerIndex = 4 }
    local again = play({ autoDrive = A, saved = lab.game.gui.saved })
    lu.assertEquals(again.env.Lotse.FieldTargets.made(), made)
    waits(again, 10)
    lu.assertEquals(list(A), { "All/Hof", "Felder/Feld 12c" })
    lu.assertEquals(again.env.Lotse.FieldTargets.made(), {})
end

function TestGameFieldTargets:testInEnglish()
    local A = autoDrive()
    local lab = play({ autoDrive = A, language = "en" })
    lab.farm:noField(-5, 5, -100, 100)
    waits(lab, 10)
    lu.assertEquals(list(A), { "All/Hof", "Fields/Field 12a", "Fields/Field 12b" })
end

--- AutoDrive does what it is told a moment later only
function TestGameFieldTargets:testDoneLater()
    local A = autoDrive()
    local create = A.createMapMarker
    local later = {}
    function A:createMapMarker(id, name) later[#later + 1] = { id, name } end
    local lab = play({ autoDrive = A })
    lab.farm:noField(-5, 5, -100, 100)
    for _ = 1, 200 do
        lab.Office.update(50)
        for _, m in ipairs(later) do create(A, m[1], m[2]) end
        later = {}
    end
    lu.assertEquals(list(A), { "All/Hof", "Felder/Feld 12a", "Felder/Feld 12b" })
end

function TestGameFieldTargets:testWithoutAutoDriveOrNotTheHost()
    local lab = play({})
    lab.farm:noField(-5, 5, -100, 100)
    waits(lab, 10)
    lu.assertEquals(lab.env.Lotse.FieldTargets.made(), {})
    local A = autoDrive()
    lab = play({ autoDrive = A })
    lab.farm:noField(-5, 5, -100, 100)
    rawset(lab.G, "g_server", nil)
    waits(lab, 10)
    lu.assertEquals(A.calls, 0)
end
