--[[
FS25_Lotse - Network
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The road network of the running AutoDrive as network.ADNetwork has it. AutoDrive keeps it in memory in the same form as in its
file: ADGraphManager:getWayPoints() a list by id of { id, x, y, z, out, incoming, flags }, getMapMarkers() { id, name, group }
(AutoDrive 3.0.1.4, scripts/Manager/GraphManager.lua:35, 62). It is only read: the modules copy what they change.
drive-lab/tests/test_game_network.lua.

  Lotse.Network.graph() -> graph, or nil, why
  Lotse.Network.markers() -> { { id, name, group } ... }, in AutoDrive's order: the silos to choose from
  Lotse.Network.marker(name) -> its waypoint's id, or nil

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

function Network.graph()
    local graphs = manager()
    if graphs == nil then return nil, "AutoDrive is not running" end
    local nodes = graphs:getWayPoints()
    if nodes == nil or #nodes == 0 then return nil, "AutoDrive has no road network on this map" end
    local markers = {}
    for i, m in ipairs(Network.markers()) do markers[i] = m end
    -- (a waypoint's id is its place in the list)
    return { nodes = nodes, byId = nodes, markers = markers }
end

function Network.markers()
    local graphs, out = manager(), {}
    if graphs == nil then return out end
    for _, m in ipairs(graphs:getMapMarkers() or {}) do out[#out + 1] = { id = m.id, name = m.name, group = m.group or "All" } end
    return out
end

function Network.marker(name)
    for _, m in ipairs(Network.markers()) do
        if m.name == name then return m.id end
    end
    return nil
end
