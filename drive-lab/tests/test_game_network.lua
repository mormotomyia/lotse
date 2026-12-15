--[[
AutoDrive's road network as the mod reads it from the running AutoDrive (game/FS25_Lotse/scripts/Network.lua;
features/game_link.feature), in the game's own scripts (game/check), with an AutoDrive that holds the user's network as
AutoDrive keeps it in memory. Skipped where there is no game (as test_game_code.lua).
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Game, Gui, Farm = require("game"), require("gui"), require("farm")

local SOURCE, FOLDER = Game.source(), Game.folder()

TestGameNetwork = {}

--- the game with the mod, a map loaded (with its GUI and the farm: the mod's windows load with the map)
local function play()
    if not SOURCE then lu.skip("the game's scripts are not in build/gamesource (tools/build-lotse.ps1)") end
    if not FOLDER then lu.skip("no installed game (its font, for the mod's windows)") end
    local game = Game.new(SOURCE)
    Gui.install(game, { folder = FOLDER, files = Build.files(ROOT) })
    Farm.install(game, FOLDER)
    local env = game.loadMod("FS25_Lotse", Build.files(ROOT))
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    return game, env
end

--- the user's network, in AutoDrive's own form (GraphManager.lua:35, 62: a waypoint's id is its place in the list)
local function autoDrive()
    local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
    local g = AD.parse(f:read("*a"))
    f:close()
    local list = {}
    for _, n in ipairs(g.nodes) do list[n.id] = n end
    local markers = {}
    for i, m in ipairs(g.markers) do markers[i] = { id = m.id, name = m.name, group = m.group, markerIndex = i } end
    return { ADGraphManager = { getWayPoints = function() return list end, getMapMarkers = function() return markers end } }, g
end

function TestGameNetwork:testWithoutAutoDrive()
    local _, env = play()
    local graph, why = env.Lotse.Network.graph()
    lu.assertNil(graph)
    lu.assertEquals(why, "AutoDrive is not running")
    lu.assertEquals(env.Lotse.Network.markers(), {})
end

function TestGameNetwork:testTheUsersNetwork()
    local _, env = play()
    local mod, g = autoDrive()
    rawset(env, "FS25_AutoDrive", mod)
    local graph = assert(env.Lotse.Network.graph())
    lu.assertEquals(#graph.nodes, #g.nodes)
    lu.assertEquals(#graph.markers, #g.markers)
    lu.assertEquals(env.Lotse.Network.marker("Silage-1"), AD.markerByName(g, "Silage-1").id)
    -- (what the mod's own modules make of it: the silo by its marker)
    local Silos = env.Lotse.require("work.Silos")
    local node = g.byId[AD.markerByName(g, "Silage-1").id]
    local at = Silos.place(graph, { id = "s", name = "Silage", x = node.x + 5, z = node.z })
    lu.assertEquals(at.marker, "Silage-1")
end
