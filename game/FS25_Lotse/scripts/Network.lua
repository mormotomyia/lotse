--[[
FS25_Lotse - Network
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The road network of the running AutoDrive as network.ADNetwork has it. AutoDrive keeps it in memory in the same form as in its
file: ADGraphManager:getWayPoints() a list by id of { id, x, y, z, out, incoming, flags }, getMapMarkers() { id, name, group }
(AutoDrive 3.0.1.4, scripts/Manager/GraphManager.lua:35, 62). Its waypoints are only read: the modules copy what they change. Of
its markers those of the fields are made and deleted (network.FieldTargets), through AutoDrive's own functions, which tell the
other players and the vehicles that drive there (GraphManager.lua:360, 385, 444, 486).
drive-lab/tests/test_game_network.lua, test_game_field_targets.lua.

  Lotse.Network.graph() -> graph, or nil, why
  Lotse.Network.markers() -> { { id, name, group } ... }, in AutoDrive's order: the silos to choose from
                                        ofField: it is in the folder of the fields
  Lotse.Network.marker(name) -> its waypoint's id, or nil
  Lotse.Network.folder() -> the name of that folder, in the player's language
  Lotse.Network.change(graph, plan) -> true     does what a plan of network.FieldTargets for this graph says; false: nothing is
                                        done, AutoDrive's list or a waypoint is another one by now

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

--- is all the plan speaks of still as it was when the plan was made (that took some frames)
local function isAsPlanned(graphs, graph, plan)
    local markers, nodes = graphs:getMapMarkers(), graphs:getWayPoints()
    for i, m in ipairs(graph.markers) do
        if markers[i] == nil or markers[i].id ~= m.id or markers[i].name ~= m.name then return false end
    end
    for _, a in ipairs(plan.add) do
        local n = nodes[a.node]
        if n == nil or n.x ~= a.x or n.z ~= a.z then return false end
    end
    return #markers == #graph.markers
end

function Network.change(graph, plan)
    local graphs = manager()
    if graphs == nil or not isAsPlanned(graphs, graph, plan) then return false end
    local folder = Network.folder()
    if #plan.add + #plan.sort > 0 and graphs:getGroupByName(folder) == nil then graphs:addGroup(folder) end
    for _, i in ipairs(plan.sort) do graphs:changeMapMarkerGroup(folder, i) end
    for _, i in ipairs(plan.remove) do graphs:removeMapMarker(i) end
    for _, a in ipairs(plan.add) do
        graphs:createMapMarker(a.node, a.name)
        -- (AutoDrive makes it in no folder; should it not be there yet, it is sorted in the next time)
        local markers = graphs:getMapMarkers()
        local last = markers[#markers]
        if last ~= nil and last.id == a.node and last.name == a.name then graphs:changeMapMarkerGroup(folder, #markers) end
    end
    return true
end

function Network.marker(name)
    for _, m in ipairs(Network.markers()) do
        if m.name == name then return m.id end
    end
    return nil
end
