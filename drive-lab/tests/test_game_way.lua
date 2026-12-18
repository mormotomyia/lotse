--[[
The way of the rig the player sits in, drawn in the game (features/way_shown.feature): the mod as it is built
(scripts/WayShow.lua), loaded with the game's scripts (game/check). What is shown comes from work.Crews' wayOf
(test_way.lua); here: that the mod asks for it for the rig the player sits in, and draws it in the terrain and on the map
the way the game draws its own lines and icons.

Skipped where there is no game: tools/build-lotse.ps1 unpacks its scripts into build/.
]]
local lu = require("luaunit")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Game, Gui, Farm = require("game"), require("gui"), require("farm")

local SOURCE, FOLDER = Game.source(), Game.folder()

local function needs()
    if not SOURCE then lu.skip("the game's scripts are not in build/gamesource (tools/build-lotse.ps1)") end
    if not FOLDER then lu.skip("no installed game") end
end

local files
local function modFiles()
    files = files or Build.files(ROOT)
    return files
end

--- a map of the game as IngameMap:drawHotspot reads it: 2048 m wide, its screen position the place's share of it
local function aMap()
    local asked = {}
    local layout = { asked = asked }
    function layout:getMapObjectPosition(u, v, _, _, _, _)
        asked[#asked + 1] = { u, v }
        return u, 1 - v, 0, u >= 0 and u <= 1 and v >= 0 and v <= 1
    end
    function layout:getMapRotation() return 0 end
    return { layout = layout, worldCenterOffsetX = 1024, worldCenterOffsetZ = 1024, worldSizeX = 2048, worldSizeZ = 2048,
             mapExtensionScaleFactor = 1, mapExtensionOffsetX = 0, mapExtensionOffsetZ = 0 }
end

--- the game with the mod, its map loaded; the crews say `ways` (by rig id: { line = pieces, map = pieces }); every
--- line drawn in the terrain is in lab.lines, what the map draws is in lab.game.gui's drawn list
local function play(ways)
    local game = Game.new(SOURCE)
    Gui.install(game, { folder = FOLDER, files = modFiles() })
    Farm.install(game, FOLDER)
    local G = game.G
    -- (the zip of the game's scripts leaves out IngameMap's drawing: its element calls it, ingameMap:drawMapOnly)
    G.IngameMap.drawMapOnly = function() end
    G.g_currentMission.hud = G.g_currentMission.hud or {}
    local hudMap = aMap()
    hudMap.drawFields = function() end
    G.g_currentMission.hud.ingameMap = hudMap
    local lab = { game = game, G = G, lines = {}, asked = {}, hudMap = hudMap }
    function G.drawDebugLine(x1, y1, z1, r1, g1, b1, x2, y2, z2)
        lab.lines[#lab.lines + 1] = { x1 = x1, y1 = y1, z1 = z1, x2 = x2, y2 = y2, z2 = z2, color = { r1, g1, b1 } }
    end
    local env = game.loadMod("FS25_Lotse", modFiles())
    lab.env = env
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    env.Lotse.crews.wayOf = function(id, q)
        lab.asked[#lab.asked + 1] = { id = id, metres = q.metres, step = q.step }
        local way = ways[id]
        if way == nil then return nil end
        return q.metres ~= nil and way.line or way.map
    end
    function lab.frame(ms)
        for _, listener in ipairs(game.listeners) do
            if listener.update then listener:update(ms or 16) end
            if listener.draw then listener:draw() end
        end
    end
    function lab.sit(id)
        G.g_localPlayer.vehicle = id and { getUniqueId = function() return id end } or nil
        if G.g_localPlayer.vehicle then G.g_localPlayer.vehicle.rootVehicle = G.g_localPlayer.vehicle end
    end
    return lab
end

--- forwards 10 m along +z, then 5 m back
local function aWay()
    local fx, fz, bx, bz = {}, {}, {}, {}
    for i = 0, 10 do fx[i + 1], fz[i + 1] = 100, 200 + i end
    for i = 0, 5 do bx[i + 1], bz[i + 1] = 100, 210 - i end
    return { { reverse = false, xs = fx, zs = fz, n = 11 }, { reverse = true, xs = bx, zs = bz, n = 6 } }
end

TestGameWay = {}

function TestGameWay:testItIsDrawn()
    needs()
    local lab = play({ v1 = { line = aWay(), map = aWay() } })
    lab.sit("v1")
    lab.frame()
    lu.assertEquals(lab.asked[1], { id = "v1", metres = 100, step = 1 })
    lu.assertEquals(lab.asked[2], { id = "v1", step = 5 })
    -- in the terrain: each metre of it, forwards in one colour, backwards in another, a little above the ground
    lu.assertTrue(#lab.lines >= 15, #lab.lines)
    local forwards, backwards = lab.lines[1].color, lab.lines[#lab.lines].color
    lu.assertNotEquals(forwards, backwards)
    for _, l in ipairs(lab.lines) do
        lu.assertTrue(l.y1 > 0 and l.y1 < 1, l.y1)
        lu.assertTrue(math.abs(l.x1 - 100) < 0.5 and l.z1 >= 200 - 1e-9 and l.z1 <= 210 + 1e-9, l.x1 .. " " .. l.z1)
    end
    -- on the map: the game's map draws itself, then the way on it
    local gui = lab.game.gui
    local before = #gui.drawn
    local map = aMap()
    lab.G.IngameMap.drawMapOnly(map)
    local pieces = {}
    for i = before + 1, #gui.drawn do
        local d = gui.drawn[i]
        if d.kind == "image" then pieces[#pieces + 1] = d end
    end
    lu.assertTrue(#pieces >= 2, #pieces)
    lu.assertTrue(#map.layout.asked >= 4)
    -- (where the game puts its icon for that place: (x + 1024) / 2048)
    lu.assertAlmostEquals(map.layout.asked[1][1], (100 + 1024) / 2048, 1e-9)
    lu.assertAlmostEquals(map.layout.asked[1][2], (200 + 1024) / 2048, 1e-9)
    -- the minimap draws it too
    local asked = #lab.hudMap.layout.asked
    lab.hudMap:drawFields()
    lu.assertTrue(#lab.hudMap.layout.asked > asked)
end

function TestGameWay:testTheGameDrawsItsMapSo()
    needs()
    local game = Game.new(SOURCE)
    -- (the map element draws the map, then its icons: the way goes between them)
    lu.assertTrue(game.calls("self.ingameMap", "drawMapOnly"))
    lu.assertTrue(game.calls("self.ingameMap", "drawHotspotsOnly"))
    lu.assertTrue(game.defines("IngameMap", "drawHotspot"))
end

function TestGameWay:testNothingWhereNothingIsDriven()
    needs()
    local lab = play({ v1 = { line = aWay(), map = aWay() } })
    -- on foot
    lab.frame()
    lu.assertEquals(#lab.asked, 0)
    lu.assertEquals(#lab.lines, 0)
    -- in a vehicle the Lotse does not drive
    lab.sit("v2")
    lab.frame()
    lu.assertEquals(lab.asked[1].id, "v2")
    lu.assertEquals(#lab.lines, 0)
    local map = aMap()
    lab.G.IngameMap.drawMapOnly(map)
    lu.assertEquals(#map.layout.asked, 0)
    -- it got out of the one that is driven: nothing is left of its way
    lab.sit("v1")
    lab.frame()
    lu.assertTrue(#lab.lines > 0)
    lab.sit(nil)
    lab.lines = {}
    lab.frame()
    lu.assertEquals(#lab.lines, 0)
end

function TestGameWay:testOnlyAFewTimesASecond()
    needs()
    local lab = play({ v1 = { line = aWay(), map = aWay() } })
    lab.sit("v1")
    for _ = 1, 60 do lab.frame(16) end
    -- one second: the line a few times, the map once or twice
    local line, map = 0, 0
    for _, a in ipairs(lab.asked) do if a.metres then line = line + 1 else map = map + 1 end end
    lu.assertTrue(line >= 3 and line <= 10, line)
    lu.assertTrue(map >= 1 and map <= 2, map)
end
