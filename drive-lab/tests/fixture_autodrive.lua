--[[
What the Lotse uses of the running AutoDrive to make and delete destinations and ways, as the real one does it (AutoDrive 3.0.1.4,
scripts/Manager/GraphManager.lua: 243 removeWayPoint, 360 createMapMarker, 385 addGroup, 444 changeMapMarkerGroup, 486
removeMapMarker, 568 toggleConnectionBetween, 643 createWayPointWithConnections), on a network of network.ADBuild or ADNetwork.

AutoDrive.new(g) -> A                       A.markers, A.groups, A.calls (how often something was changed)
AutoDrive.road(g, x0, x1, z0, z1, apart)    a road round that box, a lane each way (right-hand traffic), `apart` m from each other;
                                            nil: only the inner one, the box on its right. At two corners one can turn round
]]
local AutoDrive = {}

local function without(list, value)
    for i = #list, 1, -1 do if list[i] == value then table.remove(list, i) end end
end

local function has(list, value)
    for _, v in ipairs(list) do if v == value then return true end end
    return false
end

function AutoDrive.new(g)
    local A = { groups = { All = 1 }, markers = g.markers, calls = 0 }
    for i, m in ipairs(A.markers) do m.markerIndex = i end
    local function changes(sendEvent)
        assert(sendEvent == false, "by an event: it would be done later")
        A.calls = A.calls + 1
    end
    function A:getWayPoints() return g.nodes end
    function A:getWayPointsCount() return #g.nodes end
    function A:getWayPointById(id) return g.nodes[id] end
    function A:getMapMarkers() return self.markers end
    function A:getGroupByName(name) return self.groups[name] end
    function A:addGroup(name, sendEvent)
        changes(sendEvent)
        self.groups[name] = 2
    end
    function A:createMapMarker(id, name, sendEvent)
        changes(sendEvent)
        self.markers[#self.markers + 1] = { id = id, markerIndex = #self.markers + 1, name = name, group = "All" }
    end
    function A:changeMapMarkerGroup(group, index, sendEvent)
        changes(sendEvent)
        if self.groups[group] ~= nil then self.markers[index].group = group end
    end
    function A:removeMapMarker(index, sendEvent)
        changes(sendEvent)
        table.remove(self.markers, index)
        for i, m in ipairs(self.markers) do m.markerIndex = i end
    end
    function A:createWayPointWithConnections(x, y, z, out, incoming, flags, connect, _, _, _, sendEvent)
        changes(sendEvent)
        assert(not connect)
        local n = { id = #g.nodes + 1, x = x, y = y, z = z, out = out, incoming = incoming, flags = flags }
        g.nodes[n.id] = n
        g.byId[n.id] = n
        return n
    end
    function A:toggleConnectionBetween(a, b, reverse, dual, sendEvent)
        changes(sendEvent)
        assert(not reverse and not dual)
        if has(a.out, b.id) or has(b.incoming, a.id) then
            without(a.out, b.id)
            without(b.incoming, a.id)
        else
            table.insert(a.out, b.id)
            table.insert(b.incoming, a.id)
        end
    end
    function A:removeWayPoint(id, sendEvent)
        changes(sendEvent)
        for i = #self.markers, 1, -1 do if self.markers[i].id == id then self:removeMapMarker(i, false) end end
        table.remove(g.nodes, id)
        for _, n in ipairs(g.nodes) do
            if n.id > id then n.id = n.id - 1 end
            for _, list in ipairs({ n.out, n.incoming }) do
                without(list, id)
                for i, other in ipairs(list) do if other > id then list[i] = other - 1 end end
            end
        end
        for _, m in ipairs(self.markers) do if m.id > id then m.id = m.id - 1 end end
        if g.byId ~= g.nodes then for i = 1, #g.nodes + 1 do g.byId[i] = g.nodes[i] end end
    end
    return A
end

--- points every 10 m or so round a box with its corners cut off, the box on the right
local function round(x0, x1, z0, z1)
    local points = {}
    local function side(ax, az, bx, bz)
        local n = math.floor(math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2) / 10 + 0.5)
        for i = 0, n do points[#points + 1] = { ax + (bx - ax) * i / n, az + (bz - az) * i / n } end
    end
    -- (z grows to the south: first along the upper side to the east)
    side(x0 + 10, z0, x1 - 10, z0)
    side(x1, z0 + 10, x1, z1 - 10)
    side(x1 - 10, z1, x0 + 10, z1)
    side(x0, z1 - 10, x0, z0 + 10)
    return points
end

local function lane(g, points)
    local first = g.add(points[1][1], points[1][2])
    g.link(g.chain(first, { unpack(points, 2) }), first)
end

function AutoDrive.road(g, x0, x1, z0, z1, apart)
    local before = #g.nodes
    lane(g, round(x0, x1, z0, z1))
    if not apart then return end
    local inner = #g.nodes
    local out, back = round(x0 - apart, x1 + apart, z0 - apart, z1 + apart), {}
    for i = #out, 1, -1 do back[#back + 1] = out[i] end
    lane(g, back)
    local outer = #g.nodes
    local function nearest(from, to, x, z)
        local best, least = nil, math.huge
        for i = from, to do
            local n = g.nodes[i]
            local d = (n.x - x) ^ 2 + (n.z - z) ^ 2
            if d < least then best, least = n, d end
        end
        return best
    end
    local function turn(from, points, to)
        g.link(g.chain(from, points, 0), to)
    end
    -- wide loops beyond the corners at the right: from the inner lane onto the outer one, and from that onto the inner one
    turn(nearest(before + 1, inner, x1 - 10, z0),
         { { x1 + 20, z0 }, { x1 + 45, z0 - 5 }, { x1 + 60, z0 - 25 }, { x1 + 50, z0 - 45 }, { x1 + 30, z0 - 45 }, { x1 + 12, z0 - 25 } },
         nearest(inner + 1, outer, x1 + apart - 10, z0 - apart))
    turn(nearest(inner + 1, outer, x1 + apart - 10, z1 + apart),
         { { x1 + 20, z1 + apart }, { x1 + 45, z1 + 8 }, { x1 + 60, z1 + 28 }, { x1 + 50, z1 + 48 }, { x1 + 30, z1 + 48 }, { x1 + 12, z1 + 28 } },
         nearest(before + 1, inner, x1 - 10, z1))
end

return AutoDrive
