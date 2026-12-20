--[[
FS25_Lotse - Network
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The road network of the running AutoDrive as network.ADNetwork has it. AutoDrive keeps it in memory in the same form as in its
file: ADGraphManager:getWayPoints() a list by id of { id, x, y, z, out, incoming, flags }, getMapMarkers() { id, name, group }
(AutoDrive 3.0.1.4, scripts/Manager/GraphManager.lua:35, 62). It is only read: the modules copy what they change. But
for the destinations on the fields and their ways (network.FieldTargets): they are made and deleted, through AutoDrive's own
functions (GraphManager.lua:243, 360, 385, 444, 486, 568, 643).
drive-lab/tests/test_game_network.lua, test_game_field_targets.lua.

  Lotse.Network.graph(whole) -> graph, or nil, why     without what the Lotse has made on the fields, whole: with that
  Lotse.Network.markers() -> { { id, name, group } ... }, in AutoDrive's order: the silos to choose from
                                        ofField: it is in the folder of the fields
  Lotse.Network.marker(name) -> its waypoint's id, or nil
  Lotse.Network.folder() -> the name of that folder, in the player's language
  Lotse.Network.change(graph, plan) -> true     does what a plan of network.FieldTargets for this (whole) graph says; false:
                                        nothing is done, AutoDrive's list or its network is another one by now

(Every mod's globals are in a table of the mod's name; that AutoDrive's is there was seen in the user's log of 2026-12-14:
PerfProbe hooked its functions through it.)
]]

local Network = {}
Lotse.Network = Network

local function manager()
    local mod = FS25_AutoDrive
    local graphs = mod ~= nil and mod.ADGraphManager or nil
    return graphs ~= nil and graphs.getWayPoints ~= nil and graphs or nil
end

function Network.graph(whole)
    local graphs = manager()
    if graphs == nil then return nil, "AutoDrive is not running" end
    local nodes = graphs:getWayPoints()
    if nodes == nil or #nodes == 0 then return nil, "AutoDrive has no road network on this map" end
    local markers = {}
    for i, m in ipairs(Network.markers()) do markers[i] = m end
    -- (a waypoint's id is its place in the list)
    local graph = { nodes = nodes, byId = nodes, markers = markers }
    return whole and graph or Lotse.require("network.FieldTargets").without(graph, Lotse.FieldTargets.made())
end

function Network.folder() return g_i18n:getText("lotse_targetsFolder") end

function Network.markers()
    local graphs, out = manager(), {}
    if graphs == nil then return out end
    local folder = Network.folder()
    for _, m in ipairs(graphs:getMapMarkers() or {}) do
        out[#out + 1] = { id = m.id, name = m.name, group = m.group or "All", ofField = m.group == folder or nil }
    end
    return out
end

function Network.change(graph, plan)
    local graphs = manager()
    local function height(x, z) return getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) end
    return graphs ~= nil and Lotse.require("network.FieldTargets").apply(graphs, graph, plan, Network.folder(), height)
end

function Network.marker(name)
    for _, m in ipairs(Network.markers()) do
        if m.name == name then return m.id end
    end
    return nil
end
