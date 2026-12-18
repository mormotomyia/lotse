--[[
FS25_Lotse - WayShow
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Shows the player where the rig they sit in will drive (drive-lab/features/way_shown.feature): a line in the terrain, the next
100 m of it, and its whole way on the big map and the minimap; forwards in one colour, backwards in another. What is shown is
work.Crews' wayOf (work.Way); nothing is decided here. drive-lab/tests/test_game_way.lua.

  WayShow.load()          when the map is loaded: hooks into the game's map
  WayShow.update(dt)      each frame (ms): asks for the way anew a few times a second
  WayShow.draw()          each frame: the line in the terrain
  WayShow.delete()

In the terrain: the game's debug lines (drawDebugLine, as DebugUtil draws), not hidden by the crop. On the map: after the
map is drawn and before its icons (IngameMapElement:draw: ingameMap:drawMapOnly, then drawHotspotsOnly), each piece of
the way a thin image turned along it, at the places IngameMap:drawHotspot puts the icons; the minimap after its fields, as
Courseplay draws its course there (hud.ingameMap.drawFields).
]]

local WayShow = {}
Lotse.WayShow = WayShow

WayShow.LINE = { metres = 100, step = 1 }       -- the line in the terrain
WayShow.MAP = { step = 5 }                      -- the whole way, on the map
WayShow.LINE_EVERY = 0.2                        -- s: how often the line is asked for anew
WayShow.MAP_EVERY = 1                           -- s
WayShow.FORWARDS = { 0.05, 0.8, 1 }             -- light blue
WayShow.BACKWARDS = { 1, 0.35, 0 }              -- orange
WayShow.ABOVE = 0.3                             -- m above the ground
WayShow.BAND = 0.15                             -- m: two more lines that far to each side, so it is seen from afar
WayShow.PIXELS = 3                              -- on the map: how thick (screen pixels)
WayShow.IMAGE = "dataS/menu/base/graph_pixel.dds"

local line, onMap, sitsIn, sinceLine, sinceMap, image = nil, nil, nil, 0, 0, nil

--- the rig the player sits in: its id (Lotse.Rigs: the root vehicle's unique id); nil on foot
local function seat()
    local vehicle = g_localPlayer ~= nil and g_localPlayer:getCurrentVehicle() or nil
    if vehicle == nil then return nil end
    return (vehicle.rootVehicle or vehicle):getUniqueId()
end

--- the line's heights, worked out once each time it is asked for
local function onTheGround(pieces)
    if pieces == nil then return nil end
    for _, p in ipairs(pieces) do
        p.ys = {}
        for i = 1, p.n do p.ys[i] = getTerrainHeightAtWorldPos(g_terrainNode, p.xs[i], 0, p.zs[i]) + WayShow.ABOVE end
    end
    return pieces
end

function WayShow.update(dt)
    local crews = Lotse.crews
    local id = crews ~= nil and crews.wayOf ~= nil and seat() or nil
    if id ~= sitsIn then
        sitsIn, line, onMap = id, nil, nil
        sinceLine, sinceMap = WayShow.LINE_EVERY, WayShow.MAP_EVERY
    end
    if id == nil then return end
    sinceLine, sinceMap = sinceLine + dt / 1000, sinceMap + dt / 1000
    if sinceLine >= WayShow.LINE_EVERY then
        line, sinceLine = onTheGround(crews.wayOf(id, WayShow.LINE)), 0
    end
    if sinceMap >= WayShow.MAP_EVERY then
        onMap, sinceMap = crews.wayOf(id, WayShow.MAP), 0
    end
end

function WayShow.draw()
    if line == nil then return end
    local band = WayShow.BAND
    for _, p in ipairs(line) do
        local c = p.reverse and WayShow.BACKWARDS or WayShow.FORWARDS
        local r, g, b = c[1], c[2], c[3]
        local xs, ys, zs = p.xs, p.ys, p.zs
        for i = 2, p.n do
            local x0, y0, z0, x1, y1, z1 = xs[i - 1], ys[i - 1], zs[i - 1], xs[i], ys[i], zs[i]
            local dx, dz = x1 - x0, z1 - z0
            local length = math.sqrt(dx * dx + dz * dz)
            if length > 1e-6 then
                local sx, sz = -dz / length * band, dx / length * band
                drawDebugLine(x0, y0, z0, r, g, b, x1, y1, z1, r, g, b)
                drawDebugLine(x0 + sx, y0, z0 + sz, r, g, b, x1 + sx, y1, z1 + sz, r, g, b)
                drawDebugLine(x0 - sx, y0, z0 - sz, r, g, b, x1 - sx, y1, z1 - sz, r, g, b)
            end
        end
    end
end

--- a place on the map -> where on the screen, and whether it is on the map shown (as IngameMap:drawHotspot)
local function onScreen(map, x, z)
    local u = (x + map.worldCenterOffsetX) / map.worldSizeX * map.mapExtensionScaleFactor + map.mapExtensionOffsetX
    local v = (z + map.worldCenterOffsetZ) / map.worldSizeZ * map.mapExtensionScaleFactor + map.mapExtensionOffsetZ
    local sx, sy, _, visible = map.layout:getMapObjectPosition(u, v, 0, 0, 0, false)
    return sx, sy, visible
end

--- the way on a map of the game (the big map, the minimap)
function WayShow.drawOnMap(map)
    if onMap == nil or image == nil or map == nil or map.layout == nil then return end
    local thickness = WayShow.PIXELS / g_screenHeight
    local turned = map.layout:getMapRotation()
    for _, p in ipairs(onMap) do
        local c = p.reverse and WayShow.BACKWARDS or WayShow.FORWARDS
        setOverlayColor(image, c[1], c[2], c[3], 0.9)
        local xs, zs = p.xs, p.zs
        local ax, ay, aOn = onScreen(map, xs[1], zs[1])
        for i = 2, p.n do
            local bx, by, bOn = onScreen(map, xs[i], zs[i])
            if aOn and bOn then
                local dx, dy = bx - ax, (by - ay) / g_screenAspectRatio
                local width = math.sqrt(dx * dx + dy * dy)
                if width > 0 then
                    local rotation = math.atan2(xs[i] - xs[i - 1], zs[i] - zs[i - 1]) - math.pi / 2 + turned
                    setOverlayRotation(image, rotation, 0, thickness / 2)
                    renderOverlay(image, ax, ay, width, thickness)
                end
            end
            ax, ay, aOn = bx, by, bOn
        end
    end
    setOverlayRotation(image, 0, 0, 0)
end

-- the hooks: once per game, whichever savegame is loaded (they find the WayShow of the moment through Lotse)
local inMap = false
local function drawOn(map)
    local show = Lotse ~= nil and Lotse.WayShow or nil
    if show ~= nil then show.drawOnMap(map) end
end

function WayShow.load()
    image = createImageOverlay(WayShow.IMAGE)
    if IngameMap ~= nil and IngameMap.drawMapOnly ~= nil and not IngameMap.lotseDrawsTheWay then
        IngameMap.lotseDrawsTheWay = true
        local drawMapOnly = IngameMap.drawMapOnly
        IngameMap.drawMapOnly = function(map, ...)
            inMap = true
            drawMapOnly(map, ...)
            inMap = false
            drawOn(map)
        end
    end
    local hud = g_currentMission ~= nil and g_currentMission.hud or nil
    local minimap = hud ~= nil and hud.ingameMap or nil
    if minimap ~= nil and minimap.drawFields ~= nil then
        local drawFields = minimap.drawFields
        minimap.drawFields = function(map, ...)
            drawFields(map, ...)
            -- (where the map is drawn as a whole, the way comes after it)
            if not inMap then drawOn(map) end
        end
    end
end

function WayShow.delete()
    if image ~= nil then delete(image) end
    image, line, onMap, sitsIn = nil, nil, nil, nil
end
