--[[
FS25_Lotse - BunkerSilos
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The map's bunker silos and a wagon's tipping, as team.Bunker and team.Trips take them (features/bunker_silo.feature,
scenario "In the game"; drive-lab/notes/bunker-silo.md). Nothing is decided here: team.SiloEnds says whether a silo is
open at both ends, team.Bunker and team.Trips where and when to tip. drive-lab/tests/test_game_bunker.lua.

  BunkerSilos.all() -> { silo ... }      every bunker silo of the map; several of one placeable (spec_multiBunkerSilo)
                                         each on its own
      silo = { placeable, bunkerSilo (the game's object), area = { sx, sz, wx, wz, hx, hz } (its inner area,
               bunkerSiloArea.inner: start corner, the one across, the one along), hitsItself(ray) (team.SiloEnds),
               usable (open at both ends), why (if not) }
  BunkerSilos.near(x, z, most) -> the silo whose inner area's middle is nearest to (x, z), within most m (100); or nil
  BunkerSilos.discharge(object) -> { rate (l/s), width (m, the whole line), behind (m from the wagon's body, along it,
                                     back to the line), node (the game's discharge node) }; or nil, why
  BunkerSilos.tip(object) -> true; or false, why       tips to the ground, as the player's key does
                                                       (Dischargeable.actionEventToggleDischargeToGround): only where
                                                       the game lets it
  BunkerSilos.stop(object)                             stops tipping
  BunkerSilos.isTipping(object)

Where it comes from (names as in the game's scripts):
  bunker silos     g_currentMission.placeableSystem:getBunkerSilos(): placeables (PlaceableBunkerSilo.lua:178,
                   PlaceableMultiBunkerSilo.lua:292); spec_bunkerSilo.bunkerSilo, spec_multiBunkerSilo.bunkerSilos
  inner area       BunkerSilo.lua:106-113, the corners' world positions read once when it is loaded
  open ends        the rays of team.SiloEnds, cast with raycastAll as Courseplay casts them (BunkerSiloWrapper.lua,
                   CpBunkerSilo:initialize): from the terrain's height + 2 m, but with a collision mask; the
                   callbacks come before raycastAll returns (sdk/debugger/scriptBinding.xml); a hit whose node object
                   is the silo's own placeable (g_currentMission:getNodeObject; Placeable:finalizePlacement maps each
                   rigid body of it) closes the far end. Other hits (a vehicle standing in the
                   silo) are passed by: the callback's true goes on to the next hit (as PushHandTool:playerRaycastCallback)
  discharge        Dischargeable:getCurrentDischargeNode(): emptySpeed (l/ms, the file's l/s / 1000 times the
                   platform's dischargeSpeedFactor, Dischargeable.lua:749), info.width (half the file's, line 764),
                   info.node and info.zOffset (the line lies across info.node there, Dischargeable.lua:1031-1032)
  tipping          as the player's key: getCanToggleDischargeToGround, getCanDischargeToGround, getCanDischargeToLand,
                   getCanDischargeAtPosition, then setManualDischargeState(Dischargeable.DISCHARGE_STATE_GROUND); off:
                   DISCHARGE_STATE_OFF (AutoDrive 3.0.1.4 tips into bunker silos while driving by setDischargeState,
                   TrailerModule.lua:701). A trailer starts and stops its tipping animation on that
                   (Trailer:onDischargeStateChanged)
The same lines that cast the rays are in the branch order-window (scripts/Places.lua): the merge makes them one, Places
then asks this file.
]]

local BunkerSilos = {}
Lotse.BunkerSilos = BunkerSilos

local NEAR = 100            -- m from a marker a silo is looked for, at most

--- a ray of team.SiloEnds as the game casts it: did it hit the bunker silo's own placeable
local Ray = {}
Ray.__index = Ray

function Ray:onHit(hitObjectId)
    if g_currentMission:getNodeObject(hitObjectId) == self.placeable then
        self.hit = true
        return false
    end
    return true
end

local function hitsItself(placeable)
    return function(ray)
        local y = getTerrainHeightAtWorldPos(g_terrainNode, ray.x, 0, ray.z) + ray.height
        local probe = setmetatable({ placeable = placeable, hit = false }, Ray)
        -- (what it hits: the silos' walls are buildings, collisionFilterGroup 0x1024 in the game's bunkerSilo*.i3d and
        -- the modular sets; static objects too. Never without a mask: what the engine hits then is not documented)
        raycastAll(ray.x, y, ray.z, ray.dx, 0, ray.dz, ray.length, "onHit", probe,
                   CollisionFlag.BUILDING + CollisionFlag.STATIC_OBJECT)
        return probe.hit
    end
end

function BunkerSilos.all()
    local SiloEnds = Lotse.require("team.SiloEnds")
    local out = {}
    for _, placeable in ipairs(g_currentMission.placeableSystem:getBunkerSilos()) do
        local one, several = placeable.spec_bunkerSilo, placeable.spec_multiBunkerSilo
        for _, bunkerSilo in ipairs(several ~= nil and several.bunkerSilos or one ~= nil and { one.bunkerSilo } or {}) do
            local inner = bunkerSilo.bunkerSiloArea.inner
            local area = { sx = inner.sx, sz = inner.sz, wx = inner.wx, wz = inner.wz, hx = inner.hx, hz = inner.hz }
            local hits = hitsItself(placeable)
            local usable, why = SiloEnds.usable(area, hits)
            out[#out + 1] = { placeable = placeable, bunkerSilo = bunkerSilo, area = area, hitsItself = hits, usable = usable,
                              why = why }
        end
    end
    return out
end

function BunkerSilos.near(x, z, most)
    local best, bestD = nil, most or NEAR
    for _, silo in ipairs(BunkerSilos.all()) do
        local a = silo.area
        local mx, mz = (a.wx + a.hx) / 2, (a.wz + a.hz) / 2
        local d = math.sqrt((mx - x) ^ 2 + (mz - z) ^ 2)
        if d <= bestD then best, bestD = silo, d end
    end
    return best
end

function BunkerSilos.discharge(object)
    if object.spec_dischargeable == nil then return nil, "it has no discharge" end
    local node = object:getCurrentDischargeNode()
    if node == nil then return nil, "it has no discharge node" end
    local info = node.info
    local _, _, z = localToLocal(info.node, object.components[1].node, 0, 0, info.zOffset)
    return { rate = node.emptySpeed * 1000, width = info.width * 2, behind = -z, node = node }
end

function BunkerSilos.isTipping(object)
    return object:getDischargeState() == Dischargeable.DISCHARGE_STATE_GROUND
end

function BunkerSilos.tip(object)
    if BunkerSilos.isTipping(object) then return true end
    local node = object:getCurrentDischargeNode()
    if not object:getCanToggleDischargeToGround() then return false, "the wagon never tips to the ground" end
    if not object:getCanDischargeToGround(node) then return false, "the wagon cannot tip to the ground now" end
    if not object:getCanDischargeToLand(node) then return false, "the farm may not tip on this land" end
    if not object:getCanDischargeAtPosition(node) then return false, "there is no room on the ground here" end
    object:setManualDischargeState(Dischargeable.DISCHARGE_STATE_GROUND)
    return true
end

function BunkerSilos.stop(object)
    if object:getDischargeState() ~= Dischargeable.DISCHARGE_STATE_OFF then
        object:setManualDischargeState(Dischargeable.DISCHARGE_STATE_OFF)
    end
end
