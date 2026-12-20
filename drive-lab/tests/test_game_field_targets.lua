--[[
The destinations of the fields in the running AutoDrive (features/field_targets.feature): game/FS25_Lotse/scripts/FieldTargets.lua
and Network.lua in the game's own scripts (game/check), with an AutoDrive that makes, sorts and deletes destinations as the real one
does (tests/fixture_autodrive.lua). Skipped where there is no game (as test_game_code.lua).
]]
local lu = require("luaunit")
local ADBuild = require("network.ADBuild")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Game, Gui, Farm = require("game"), require("gui"), require("farm")

local Fixture = dofile(LAB .. "/tests/fixture_autodrive.lua")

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
    -- (of the engine: what stands in a box; here trees, q.trees = { { x, z } ... })
    game.G.overlapBox = function(x, _, z, _, yaw, _, across, _, along, callback, target)
        for _, tree in ipairs(q.trees or {}) do
            local dx, dz = tree[1] - x, tree[2] - z
            local u, v = dx * math.cos(yaw) - dz * math.sin(yaw), dx * math.sin(yaw) + dz * math.cos(yaw)
            if math.abs(u) < across and math.abs(v) < along then target[callback](target) end
        end
    end
    return { game = game, G = game.G, env = env, farm = farm, Office = env.Lotse.Office }
end

--- a road round field 12, 8 m from its edge, a lane each way
local function autoDrive()
    local g = ADBuild.graph()
    Fixture.road(g, -108, 108, -108, 108, 3)
    g.marker(g.nodes[5], "Hof")
    return Fixture.new(g)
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
    local roads = #A:getWayPoints()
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
    -- the crews see neither of them, nor their ways
    local graph = lab.env.Lotse.Network.graph()
    lu.assertEquals({ #graph.nodes, #graph.markers }, { roads, 1 })
    lu.assertTrue(#A:getWayPoints() > roads)
    -- put together again: they go
    for i in ipairs(lab.farm.without) do lab.farm.without[i] = nil end
    lookAnew(lab)
    lu.assertEquals(list(A), { "All/Hof" })
    lu.assertEquals(#A:getWayPoints(), roads)
end

function TestGameFieldTargets:testSavedAndLoaded()
    local A = autoDrive()
    local roads = #A:getWayPoints()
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
    local loaded = again.env.Lotse.FieldTargets.made()
    lu.assertEquals(#loaded, 2)
    for i, m in ipairs(made) do
        lu.assertEquals({ loaded[i].name, loaded[i].joins, #loaded[i].points }, { m.name, m.joins, #m.points })
        for k, p in ipairs(m.points) do
            lu.assertAlmostEquals(loaded[i].points[k].x, p.x, 0.001)
            lu.assertAlmostEquals(loaded[i].points[k].z, p.z, 0.001)
        end
    end
    waits(again, 10)
    lu.assertEquals(list(A), { "All/Hof", "Felder/Feld 12c" })
    lu.assertEquals(again.env.Lotse.FieldTargets.made(), {})
    lu.assertEquals(#A:getWayPoints(), roads)
end

function TestGameFieldTargets:testATreeInTheWay()
    local function targets(trees)
        local A = autoDrive()
        local lab = play({ autoDrive = A, trees = trees })
        lab.farm:noField(-5, 5, -100, 100)
        waits(lab, 10)
        return lab.env.Lotse.FieldTargets.made()
    end
    local free = targets()
    local tree = { free[1].x, free[1].z }
    local made = targets({ tree })
    lu.assertEquals(#made, 2)
    for _, p in ipairs(made[1].points) do lu.assertTrue((p.x - tree[1]) ^ 2 + (p.z - tree[2]) ^ 2 > 2 ^ 2) end
    lu.assertEquals({ made[2].x, made[2].z }, { free[2].x, free[2].z })
end

function TestGameFieldTargets:testInEnglish()
    local A = autoDrive()
    local lab = play({ autoDrive = A, language = "en" })
    lab.farm:noField(-5, 5, -100, 100)
    waits(lab, 10)
    lu.assertEquals(list(A), { "All/Hof", "Fields/Field 12a", "Fields/Field 12b" })
end

function TestGameFieldTargets:testWithoutAutoDriveOrWithSeveralPlayers()
    local lab = play({})
    lab.farm:noField(-5, 5, -100, 100)
    waits(lab, 10)
    lu.assertEquals(lab.env.Lotse.FieldTargets.made(), {})
    local A = autoDrive()
    lab = play({ autoDrive = A })
    lab.farm:noField(-5, 5, -100, 100)
    lab.G.g_currentMission.missionDynamicInfo = { isMultiplayer = true }
    waits(lab, 10)
    lu.assertEquals(A.calls, 0)
end
