-- Step definitions for the field traffic and waiting scenarios of field_logistics.feature.
-- Traffic: a few unloaders (UnloaderDriver, the mod's drivers) on the field of the Background with the road around
-- it (tests/sim/Roads.lua), planned by the mod's UnloaderNavigator, their traffic from HarvestOperation.trafficFor;
-- only the vehicles (SimVehicle) and the harvested ground are simulated here.
-- Waiting: HarvestOperation:waitingSpotFor with the field courses of the Background.
--   world.traffic = { drivers, units (id -> {v, role, fill, spot}), choppers ({x, z, yaw}), log }
local lu = require("luaunit")
for _, f in ipairs({ "course/CourseGeometry", "course/HeadlandPlan", "course/CourseCoverage", "course/ConflictChecker",
                     "course/FieldCourse", "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath",
                     "drive/HarvesterDriver", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "drive/PathFollower", "drive/FieldPathPlanner", "harvest/UnloaderTurnPlanner",
                     "harvest/HarvestTeam", "harvest/FieldCoordinator", "harvest/FillRateEstimator",
                     "harvest/UnloaderCoordinator", "harvest/FieldLogistics", "road/RoadNetwork", "road/RoadDriver",
                     "harvest/NarrowPassages", "harvest/UnloaderNavigator", "harvest/ParkingLot", "harvest/ApproachStrategies", "harvest/UnloaderDriver", "harvest/FieldTraffic", "drive/TrailerReverser",
                     "harvest/HarvestOperation" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")
dofile(ROOT .. "/tests/sim/Roads.lua")

local DT = 0.05
local UNLOADER_TURNING_RADIUS = 6
local WORKING_WIDTH, N_HEADLANDS = 7.5, 3

local function fieldSize(world)
    local l = world.logistics or {}
    return l.fieldWidth or 600, l.fieldHeight or 200, l.roadDistance or 5, l.choppers or 3
end

local function headlandWidth(world)
    local _, _, _, n = fieldSize(world)
    return HeadlandPlan.adjustHeadlandCount(N_HEADLANDS, n) * WORKING_WIDTH
end

local function outside(world, x, z)
    local W, H = fieldSize(world)
    return math.max(0 - x, x - W, 0 - z, z - H, 0)
end

local function point(s)
    local x, z = s:match("^%s*([%-%d%.]+)%s*,%s*([%-%d%.]+)%s*$")
    return tonumber(x), tonumber(z)
end

local YAW = { north = 0, east = math.pi / 2, south = math.pi, west = -math.pi / 2 }

---------------------------------------------------------------------------------------------------------------------
-- traffic
---------------------------------------------------------------------------------------------------------------------

local function traffic(world)
    if world.traffic then
        return world.traffic
    end
    local W, H, strip = fieldSize(world)
    local roads = SimRoads.ring(W, H, { strip = strip, siloDistance = 300 })
    local roadBand = strip + 7
    local edge = roadBand + roads.shoulder      -- the outer edge of the shoulder outside the ring road
    local harvested = world.isHarvested or function() return true end
    local nav = UnloaderNavigator.new({
        network = roads.network, siloTargets = roads.siloBays, candidates = roads.ringNodes,
        isNearLane = roads.isNearLane, turningRadius = UNLOADER_TURNING_RADIUS,
        isDrivable = function(x, z)
            local out = outside(world, x, z)
            return (out > 0 and out <= roadBand) or (out == 0 and harvested(x, z)) or roads.isShoulder(x, z)
        end,
        isOnFieldOrStrip = function(x, z) return outside(world, x, z) <= strip end,
        bounds = { minX = -edge - 1, minZ = -edge - 1, maxX = W + edge + 1, maxZ = H + edge + 1 },
    })
    local op = setmetatable({ drivers = {} }, HarvestOperation)
    for k, v in pairs(HarvestOperation.DEFAULTS) do
        op[k] = v
    end
    world.traffic = { nav = nav, op = op, units = {}, order = {}, choppers = {}, time = 0, roads = roads,
                      minDistance = math.huge, stood = {}, maxStood = {}, gaveWay = {}, backedOff = {},
                      minChopperGap = math.huge, onRoad = {}, cars = {}, roadDist = {}, wrongWay = {},
                      standOnRoad = {}, maxStandOnRoad = {}, minSameLane = math.huge, start = {}, maxFromStart = {},
                      onSiloRoad = {} }
    -- road nodes in a 5 m grid: is a point on the road, and which way does its lane go (as LogisticsSim measures)
    local grid, net = {}, roads.network
    for id, n in pairs(net.nodes) do
        local k = math.floor(n.x / 5) * 100000 + math.floor(n.z / 5)
        grid[k] = grid[k] or {}
        table.insert(grid[k], id)
    end
    world.traffic.laneAt = function(x, z)
        local best, bestD = nil, 9
        local cx, cz = math.floor(x / 5), math.floor(z / 5)
        for ix = cx - 1, cx + 1 do
            for iz = cz - 1, cz + 1 do
                for _, id in ipairs(grid[ix * 100000 + iz] or {}) do
                    local n = net.nodes[id]
                    local d = (n.x - x) ^ 2 + (n.z - z) ^ 2
                    if d < bestD then best, bestD = id, d end
                end
            end
        end
        if best == nil then return nil end
        local out = net.outEdges[best] and net.outEdges[best][1]
        local a, b = net.nodes[best], out and net.nodes[out.to]
        if b == nil then
            local into = net.inEdges[best][1]
            a, b = net.nodes[into.from], net.nodes[best]
        end
        local l = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        return (b.x - a.x) / l, (b.z - a.z) / l
    end
    return world.traffic
end

local function addUnloader(world, id, x, z, yaw, role, fill, spot)
    local t = traffic(world)
    local d = UnloaderDriver.new(id)
    t.op.drivers[id] = d
    t.units[id] = { v = SimVehicle.new({ x = x, z = z, yaw = yaw, wheelbase = 3,
                                         maxSteeringAngle = math.atan(3 / UNLOADER_TURNING_RADIUS),
                                         maxSpeed = 40 / 3.6, acceleration = 1.5, deceleration = 3 }),
                    role = role, fill = fill or 0, spot = spot }
    table.insert(t.order, id)
    return d
end

local function poseOf(v)
    return { x = v.x, z = v.z, dirX = math.sin(v.yaw), dirZ = math.cos(v.yaw), speed = v.speed }
end

--- corners of a rectangle around a pose: `back` m behind to `front` m ahead, `width` wide
local function outline(x, z, yaw, back, front, width)
    local fx, fz = math.sin(yaw), math.cos(yaw)
    local rx, rz = -fz, fx
    local h = width / 2
    return { { x = x - fx * back - rx * h, z = z - fz * back - rz * h }, { x = x + fx * front - rx * h, z = z + fz * front - rz * h },
             { x = x + fx * front + rx * h, z = z + fz * front + rz * h }, { x = x - fx * back + rx * h, z = z - fz * back + rz * h } }
end

local function segmentDistance(p, a, b)
    local ex, ez = b.x - a.x, b.z - a.z
    local t = math.max(0, math.min(1, ((p.x - a.x) * ex + (p.z - a.z) * ez) / (ex * ex + ez * ez)))
    return math.sqrt((a.x + t * ex - p.x) ^ 2 + (a.z + t * ez - p.z) ^ 2)
end

local function inside(poly, p)
    local sign = nil
    for i = 1, #poly do
        local a, b = poly[i], poly[i % #poly + 1]
        local c = (b.x - a.x) * (p.z - a.z) - (b.z - a.z) * (p.x - a.x)
        if sign == nil then sign = c > 0 elseif (c > 0) ~= sign then return false end
    end
    return true
end

--- distance between two convex outlines, 0 if they overlap
local function outlineGap(p, q)
    for _, v in ipairs(p) do if inside(q, v) then return 0 end end
    for _, v in ipairs(q) do if inside(p, v) then return 0 end end
    local best = math.huge
    for _, pair in ipairs({ { p, q }, { q, p } }) do
        local a, b = pair[1], pair[2]
        for _, v in ipairs(a) do
            for i = 1, #b do
                best = math.min(best, segmentDistance(v, b[i], b[i % #b + 1]))
            end
        end
    end
    return best
end

Steps:define("^the whole field has been harvested$", function(world)
    world.isHarvested = function() return true end
end)

Steps:define("^unloader (%a+) waits on the headland at (.-) facing (%a+)$", function(world, id, at, facing)
    local x, z = point(at)
    local d = addUnloader(world, id, x, z, YAW[facing], "idle", 0, { x = x, z = z, yaw = YAW[facing] })
    d.state, d.spot = "waiting", { x = x, z = z, yaw = YAW[facing] }
end)

-- on a shoulder of the road (tests/sim/Roads.lua): it waits there (as on a waiting spot)
Steps:define("^unloader (%a+) stands on the grass beside the road at (.-) facing (%a+)$", function(world, id, at, facing)
    local x, z = point(at)
    lu.assertTrue(traffic(world).roads.isShoulder(x, z), string.format("(%.1f, %.1f) is no shoulder", x, z))
    local d = addUnloader(world, id, x, z, YAW[facing], "idle", 0, { x = x, z = z, yaw = YAW[facing] })
    d.state, d.spot = "waiting", { x = x, z = z, yaw = YAW[facing] }
end)

Steps:define("^(%a+) still stands on the grass beside the road$", function(world, id)
    local t = world.traffic
    local v = t.units[id].v
    lu.assertTrue(t.roads.isShoulder(v.x, v.z), string.format("%s is at (%.1f, %.1f)", id, v.x, v.z))
    lu.assertTrue(math.abs(v.speed) < 0.1, string.format("%s drives at %.1f m/s", id, v.speed))
end)

Steps:define("^unloader (%a+) drives (%a+) from (.-) to a place at ([%-%d%., ]-)$", function(world, id, facing, from, to)
    local x, z = point(from)
    local gx, gz = point(to)
    addUnloader(world, id, x, z, YAW[facing], "idle", 0, { x = gx, z = gz, yaw = YAW[facing] })
end)
Steps:define("^unloader (%a+) drives (%a+) from (.-) to a place at (.-) facing (%a+)$", function(world, id, facing, from, to, goalFacing)
    local x, z = point(from)
    local gx, gz = point(to)
    addUnloader(world, id, x, z, YAW[facing], "idle", 0, { x = gx, z = gz, yaw = YAW[goalFacing] })
end)
-- a place on the headland, on the field or in the strip: like a waiting spot it may face either way along yaw
Steps:define("^unloader (%a+) drives (%a+) from (.-) to a place at (.-) [io]n the (%a+)$", function(world, id, facing, from, to)
    local x, z = point(from)
    local gx, gz = point(to)
    addUnloader(world, id, x, z, YAW[facing], "idle", 0, { x = gx, z = gz, yaw = YAW[facing], anyHeading = true })
end)

Steps:define("^the field has been harvested only on a headland ([%d%.]+) m wide and in a lane ([%d%.]+) m wide from (.-) to (.-)$",
        function(world, depth, width, from, to)
            local W, H = fieldSize(world)
            depth, width = tonumber(depth), tonumber(width)
            local x0, z0 = point(from)
            local x1, z1 = point(to)
            local lane = { minX = math.min(x0, x1) - width / 2, maxX = math.max(x0, x1) + width / 2,
                           minZ = math.min(z0, z1), maxZ = math.max(z0, z1) }
            if x0 ~= x1 then
                lane = { minX = math.min(x0, x1), maxX = math.max(x0, x1),
                         minZ = math.min(z0, z1) - width / 2, maxZ = math.max(z0, z1) + width / 2 }
            end
            world.lane = lane
            world.isHarvested = function(x, z)
                return math.min(x, z, W - x, H - z) < depth
                        or (x >= lane.minX and x <= lane.maxX and z >= lane.minZ and z <= lane.maxZ)
            end
        end)

Steps:define("^there was never more than one unloader in the lane$", function(world)
    local t = world.traffic
    lu.assertTrue((t.maxInLane or 0) <= 1, string.format("%d unloaders in the lane at %.1f s", t.maxInLane or 0,
            t.maxInLaneAt or 0))
end)

Steps:define("^only the outermost headland ring along the bottom has been harvested$", function(world)
    world.isHarvested = function(x, z) return z <= 7.5 end
end)

Steps:define("^an empty unloader (%a+) at the silo goes to a place at (.-) facing (%a+)$", function(world, id, to, facing)
    local t = traffic(world)
    local bay = t.nav:nodePose(t.roads.siloBays[1])
    local gx, gz = point(to)
    addUnloader(world, id, bay.x, bay.z, bay.yaw, "idle", 0, { x = gx, z = gz, yaw = YAW[facing] })
end)

Steps:define("^(%a+) never drove round the field$", function(world, id)
    local t = world.traffic
    local W, H = fieldSize(world)
    local f = t.farthest[id]
    local s = t.start[id]
    lu.assertTrue(s.z + f.north < H / 2, string.format("%s got to z = %.0f", id, s.z + f.north))
end)

-- a vehicle the mod does not drive: straight on at constant speed (physics only)
Steps:define("^a car drives (%a+) on the near lane below the field from (.-) at ([%d%.]+) km/h$", function(world, facing, from, kmh)
    local x, z = point(from)
    table.insert(traffic(world).cars, { x = x, z = z, yaw = YAW[facing], speed = tonumber(kmh) / 3.6 })
end)

Steps:define("^a full unloader (%a+) leaves for the silo from (.-) facing (%a+)$", function(world, id, from, facing)
    local x, z = point(from)
    addUnloader(world, id, x, z, YAW[facing], "leaving", 1)
end)
Steps:define("^a full unloader (%a+) leaves for the silo from (.-) facing (%a+), ([%d%.]+) m behind the chopper$",
        function(world, id, from, facing)
            local x, z = point(from)
            addUnloader(world, id, x, z, YAW[facing], "leaving", 1)
        end)

Steps:define("^unloader (%a+) stands ([%d%.]+) m ahead on (%a+)'s way, facing %a+, on its way to a place at (.-) on the headland$",
        function(world, id, m, other, to)
            local t = traffic(world)
            local u, d = t.units[other], t.op.drivers[other]
            -- where the other one is going: its first update plans its trip
            d:update({ pose = poseOf(u.v), fill = u.fill, role = u.role, nav = t.nav, traffic = {}, dt = DT })
            local path = d.legs[1].path
            local s, p, q = 0, nil, nil
            for i = 2, #path do
                s = s + math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].z - path[i - 1].z) ^ 2)
                if s >= tonumber(m) then
                    p, q = path[i], path[i - 1]
                    break
                end
            end
            local gx, gz = point(to)
            addUnloader(world, id, p.x, p.z, math.atan2(q.x - p.x, q.z - p.z), "idle", 0, { x = gx, z = gz, yaw = 0 })
        end)

Steps:define("^a chopper stands on the outer headland lane at (.-) facing (%a+)$", function(world, at, facing)
    local x, z = point(at)
    table.insert(traffic(world).choppers, { x = x, z = z, yaw = YAW[facing] })
end)

Steps:define("^a chopper harvests at the end of the lane at (.-) facing (%a+)$", function(world, at, facing)
    local x, z = point(at)
    table.insert(traffic(world).choppers, { x = x, z = z, yaw = YAW[facing] })
end)

Steps:define("^(%a+) backed out of the lane$", function(world, id)
    local t = world.traffic
    lu.assertTrue((t.backedOutOfLane or {})[id] == true, id .. " did not leave the lane backwards")
end)

local function stepTraffic(world)
    local t = world.traffic
    local vehicles = {}
    for i, c in ipairs(t.choppers) do
        table.insert(vehicles, { key = "c" .. i, pose = { x = c.x, z = c.z, dirX = math.sin(c.yaw), dirZ = math.cos(c.yaw), speed = 0 } })
    end
    for i, car in ipairs(t.cars) do
        table.insert(vehicles, { key = "car" .. i, pose = { x = car.x, z = car.z, dirX = math.sin(car.yaw),
                                                            dirZ = math.cos(car.yaw), speed = car.speed } })
    end
    for _, id in ipairs(t.order) do
        table.insert(vehicles, { key = id, pose = poseOf(t.units[id].v) })
    end
    local cmds = {}
    for _, id in ipairs(t.order) do
        local u, d = t.units[id], t.op.drivers[id]
        local trafficList, obstacles = t.op:trafficFor(id, vehicles)
        t.nav:setObstacles(obstacles, id)
        local avoidBefore = #d.avoid
        t.passages = t.passages or NarrowPassages.new()
        cmds[id] = d:update({ pose = poseOf(u.v), fill = u.fill, role = u.role, nav = t.nav, traffic = trafficList,
                              dt = DT, waitingSpot = function() return u.spot end, passages = t.passages })
        if #d.avoid > avoidBefore then
            t.gaveWay[id] = true
        end
        if d.backOff then
            t.backedOff[id] = true
        end
    end
    local before = {}
    for _, id in ipairs(t.order) do
        local v = t.units[id].v
        before[id] = { x = v.x, z = v.z }
        t.start[id] = t.start[id] or { x = v.x, z = v.z }
        v:step(DT, cmds[id])
    end
    for _, car in ipairs(t.cars) do
        car.x, car.z = car.x + math.sin(car.yaw) * car.speed * DT, car.z + math.cos(car.yaw) * car.speed * DT
    end
    t.time = t.time + DT
    -- how many unloaders are in the lane only one wide (their pose inside it)
    if world.lane then
        local l, n = world.lane, 0
        t.inLane, t.backedOutOfLane = t.inLane or {}, t.backedOutOfLane or {}
        for _, id in ipairs(t.order) do
            local v = t.units[id].v
            local now = v.x >= l.minX and v.x <= l.maxX and v.z >= l.minZ and v.z <= l.maxZ
            if now then
                n = n + 1
            elseif t.inLane[id] and v.speed < -0.1 then
                t.backedOutOfLane[id] = true        -- it left the lane reversing
            end
            t.inLane[id] = now
        end
        if n > (t.maxInLane or 0) then
            t.maxInLane, t.maxInLaneAt = n, t.time
        end
    end
    -- on the road: distance, against the lane, standing, same lane gap, how far from the start before the silo road
    -- (a shoulder beside the road is not road)
    local W, H, strip = fieldSize(world)
    local others = {}
    for _, car in ipairs(t.cars) do
        table.insert(others, { x = car.x, z = car.z, yaw = car.yaw })
    end
    for _, id in ipairs(t.order) do
        local v = t.units[id].v
        table.insert(others, { x = v.x, z = v.z, yaw = v.yaw, id = id })
    end
    for _, id in ipairs(t.order) do
        local v = t.units[id].v
        local out = outside(world, v.x, v.z)
        local lx, lz = nil, nil
        if out > strip and not t.roads.isShoulder(v.x, v.z) then
            lx, lz = t.laneAt(v.x, v.z)
        end
        if v.z < -(strip + 7) - 1 then
            t.onSiloRoad[id] = true
        end
        local s = t.start[id]
        t.farthest = t.farthest or {}
        local f = t.farthest[id] or {}
        f.north, f.south = math.max(f.north or 0, v.z - s.z), math.max(f.south or 0, s.z - v.z)
        f.east, f.west = math.max(f.east or 0, v.x - s.x), math.max(f.west or 0, s.x - v.x)
        t.farthest[id] = f
        if lx then
            t.roadDist[id] = (t.roadDist[id] or 0) + math.sqrt((v.x - before[id].x) ^ 2 + (v.z - before[id].z) ^ 2)
            local fx, fz = math.sin(v.yaw), math.cos(v.yaw)
            local sign = v.speed >= 0 and 1 or -1
            -- along a lane the wrong way (within 30 degrees); crossing a lane at a junction is fine
            if math.abs(v.speed) > 1 and (fx * lx + fz * lz) * sign < -0.87 then
                t.wrongWay[id] = (t.wrongWay[id] or 0) + DT
                if os.getenv("TRAFFIC_TRACE") then
                    print(string.format("wrong way t=%.2f %s (%.2f,%.2f) yaw %.0f v %.2f lane (%.2f,%.2f)", t.time, id,
                            v.x, v.z, math.deg(v.yaw), v.speed, lx, lz))
                end
            end
            if math.abs(v.speed) < 0.1 then
                t.standOnRoad[id] = (t.standOnRoad[id] or 0) + DT
                t.maxStandOnRoad[id] = math.max(t.maxStandOnRoad[id] or 0, t.standOnRoad[id])
            else
                t.standOnRoad[id] = 0
            end
            for _, o in ipairs(others) do
                if o.id ~= id and outside(world, o.x, o.z) > strip and not t.roads.isShoulder(o.x, o.z) then
                    local d = math.sqrt((o.x - v.x) ^ 2 + (o.z - v.z) ^ 2)
                    if math.cos(o.yaw - v.yaw) > 0.87 and d < t.minSameLane then
                        t.minSameLane = d
                    end
                end
            end
        else
            t.standOnRoad[id] = 0
        end
    end
    if os.getenv("TRAFFIC_TRACE") and math.floor(t.time / 0.5 + 1e-6) ~= math.floor((t.time - DT) / 0.5 + 1e-6) then
        for _, id in ipairs(t.order) do
            local v, d = t.units[id].v, t.op.drivers[id]
            print(string.format("t=%5.1f %s (%6.1f,%6.1f) yaw %4.0f v %4.1f %-11s blocked %s avoid %d leg %s", t.time, id,
                    v.x, v.z, math.deg(v.yaw), v.speed, d:getState(), tostring(d:blockedBy()), #d.avoid,
                    tostring(d.legs and d.legs[d.legIndex] and d.legs[d.legIndex].kind)))
        end
    end
    -- measured
    for i, a in ipairs(t.order) do
        local va, d = t.units[a].v, t.op.drivers[a]
        for j = i + 1, #t.order do
            local vb = t.units[t.order[j]].v
            t.minDistance = math.min(t.minDistance, math.sqrt((va.x - vb.x) ^ 2 + (va.z - vb.z) ^ 2))
        end
        if d:blockedBy() and math.abs(va.speed) < 0.1 then
            t.stood[a] = (t.stood[a] or 0) + DT
            t.maxStood[a] = math.max(t.maxStood[a] or 0, t.stood[a])
        else
            t.stood[a] = 0
        end
        for _, c in ipairs(t.choppers) do
            -- poses are rear axles: tractor 4 m ahead of it, trailer 9 m behind; chopper 2 m behind, header 7 m ahead
            local gap = outlineGap(outline(va.x, va.z, va.yaw, 9, 4, 3), outline(c.x, c.z, c.yaw, 2, 7, 3.3))
            t.minChopperGap = math.min(t.minChopperGap, gap)
        end
        if d.legs and d.legIndex and d.legs[d.legIndex] and d.legs[d.legIndex].kind == "road" then
            t.onRoad[a] = true
        end
    end
end

Steps:define("^they have driven for ([%d%.]+) seconds$", function(world, s)
    local t = traffic(world)
    local n = math.floor(tonumber(s) / DT + 0.5)
    for _ = 1, n do
        stepTraffic(world)
    end
end)

Steps:define("^(%a+) never stood still because of another vehicle$", function(world, id)
    local t = world.traffic
    lu.assertEquals(t.maxStood[id] or 0, 0, string.format("%s stood %.1f s", id, t.maxStood[id] or 0))
end)

Steps:define("^the two unloaders never came closer than ([%d%.]+) m to each other$", function(world, m)
    local t = world.traffic
    lu.assertTrue(t.minDistance >= tonumber(m) - 1e-6, string.format("%.2f m", t.minDistance))
end)

Steps:define("^(%a+) has reached its place$", function(world, id)
    local t = world.traffic
    local d = t.op.drivers[id]
    lu.assertEquals(d:getState(), "waiting", id .. " is " .. d:getState())
    local v, spot = t.units[id].v, t.units[id].spot
    lu.assertTrue(math.sqrt((v.x - spot.x) ^ 2 + (v.z - spot.z) ^ 2) < 2,
            string.format("%s at %.1f, %.1f", id, v.x, v.z))
end)

Steps:define("^(%a+) gave way to (%a+): it planned its way round %a+ or backed off a little$", function(world, id)
    local t = world.traffic
    lu.assertTrue(t.gaveWay[id] or false, id .. " did not give way")
end)

Steps:define("^(%a+) did not give way$", function(world, id)
    lu.assertFalse(world.traffic.gaveWay[id] or false, id .. " gave way")
end)

Steps:define("^(%a+) did not plan its way round (%a+)$", function(world, id)
    lu.assertFalse(world.traffic.gaveWay[id] or false, id .. " planned round")
end)

Steps:define("^(%a+) is on the road to the silo$", function(world, id)
    local t = world.traffic
    local state = t.op.drivers[id]:getState()
    lu.assertTrue(state == "toSilo" or state == "unloading", id .. " is " .. state)
    lu.assertTrue(t.onRoad[id] or false, id .. " did not get onto the road")
end)

Steps:define("^no unloader stood still because of another one for longer than ([%d%.]+) seconds at a time$",
        function(world, s)
            for id, v in pairs(world.traffic.maxStood) do
                lu.assertTrue(v <= tonumber(s), string.format("%s stood %.1f s", id, v))
            end
        end)

Steps:define("^(%a+) drove at most ([%d%.]+) m along the road$", function(world, id, m)
    local d = world.traffic.roadDist[id] or 0
    lu.assertTrue(d <= tonumber(m), string.format("%s drove %.0f m on the road", id, d))
end)

Steps:define("^(%a+) never drove against the direction of a lane$", function(world, id)
    local s = world.traffic.wrongWay[id] or 0
    lu.assertEquals(s, 0, string.format("%s drove %.1f s against the lane", id, s))
end)

Steps:define("^(%a+) never got more than ([%d%.]+) m further (%a+) than where it started$", function(world, id, m, dir)
    local t = world.traffic
    local farthest = t.farthest[id] and t.farthest[id][dir] or 0
    lu.assertTrue(farthest <= tonumber(m), string.format("%s got %.0f m further %s", id, farthest, dir))
end)

Steps:define("^on the road (%a+) never came closer than ([%d%.]+) m to a vehicle on its lane$", function(world, id, m)
    local t = world.traffic
    lu.assertTrue(t.minSameLane >= tonumber(m), string.format("%.1f m", t.minSameLane))
end)

Steps:define("^(%a+) never stood still on the road for longer than ([%d%.]+) seconds$", function(world, id, s)
    local v = world.traffic.maxStandOnRoad[id] or 0
    lu.assertTrue(v <= tonumber(s), string.format("%s stood %.1f s on the road", id, v))
end)

Steps:define("^(%a+) kept at least ([%d%.]+) m between its outline and the chopper's$", function(world, id, m)
    local t = world.traffic
    lu.assertTrue(t.minChopperGap >= tonumber(m), string.format("%.2f m", t.minChopperGap))
end)

---------------------------------------------------------------------------------------------------------------------
-- waiting
---------------------------------------------------------------------------------------------------------------------

local operations = {}

local function waitingOperation(world)
    local W, H, strip, n = fieldSize(world)
    local key = string.format("%dx%d/%d", W, H, n)
    if not operations[key] then
        local boundary = { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = 0, z = H } }
        local courses = assert(FieldCourse.generate({ boundary = boundary, workingWidth = WORKING_WIDTH,
                                                      headerWidth = WORKING_WIDTH, nVehicles = n,
                                                      nHeadlands = N_HEADLANDS, turningRadius = 3.5 }))
        operations[key] = { courses = courses, boundary = boundary }
    end
    local o = operations[key]
    local ids = { "A1", "A2", "A3", "A4", "A5" }
    return HarvestOperation.new(o.courses, { team = { driver = { turningRadius = 3.5 } }, nav = {}, unloaders = ids,
                                             boundary = o.boundary, stripWidth = strip, headlandWidth = headlandWidth(world),
                                             isHarvested = function(x, z) return world.isHarvested(x, z) end,
                                             parking = world.junctionLot ~= nil, junctionLot = world.junctionLot }), ids
end

Steps:define("^nothing has been harvested yet$", function(world)
    world.isHarvested = function() return false end
end)

Steps:define("^the headland has been harvested all round$", function(world)
    local W, H = fieldSize(world)
    local depth = headlandWidth(world)
    world.isHarvested = function(x, z)
        return math.min(x, z, W - x, H - z) < depth
    end
end)

Steps:define("^the headland has been harvested only along the bottom edge from ([%d%.]+) to ([%d%.]+) m$",
        function(world, a, b)
            local depth = headlandWidth(world)
            a, b = tonumber(a), tonumber(b)
            world.isHarvested = function(x, z)
                return x >= a and x <= b and z >= 0 and z < depth
            end
        end)

Steps:define("^the chopper that calls next works at (.-) facing (%a+)$", function(world, at, facing)
    local x, z = point(at)
    world.caller = { id = 1, x = x, z = z, dirX = math.sin(YAW[facing]), dirZ = math.cos(YAW[facing]), speed = 3,
                     fillRate = 0, finished = false }
end)

Steps:define("^(%d+) unloaders? (%a+) sent to wait$", function(world, n)
    local op, ids = waitingOperation(world)
    world.op, world.spots = op, {}
    for i = 1, tonumber(n) do
        local d = op:getDriver(ids[i])
        d.spot = op:waitingSpotFor(d, { world.caller }, {})
        lu.assertNotNil(d.spot, "no waiting spot for unloader " .. i)
        table.insert(world.spots, d.spot)
    end
end)

-- the car park ----------------------------------------------------------------------------------------------------

-- as in tests/sim/LogisticsSim.lua: beside the ring road, outside it, east of the turn into the road to the silo (the
-- silo road leaves the bottom side at x = 150)
Steps:define("^a car park beside the ring road at the junction of the road to the silo$", function(world)
    world.junctionLot = { origin = { x = 163.75, z = -13 }, along = { x = 1, z = 0 }, inward = { x = 0, z = -1 } }
end)

Steps:define("^meanwhile the headland has been harvested all round$", function(world)
    local W, H = fieldSize(world)
    local depth = headlandWidth(world)
    world.isHarvested = function(x, z)
        return math.min(x, z, W - x, H - z) < depth
    end
    if world.op then
        world.op.time = world.op.time + 60      -- meanwhile: time passes
    end
end)

Steps:define("^(%w+) is sent to wait again$", function(world, id)
    local d = world.op:getDriver(id)
    d.spot = world.op:waitingSpotFor(d, { world.caller }, {})
    world.spots = { d.spot }
end)

Steps:define("^(%w+) is called away$", function(world, id)
    world.op:freeBay(id)
end)

--- the bay of `lot` the unloader at spot s stands in, all of it (tractor unloaderFront m ahead of the pose, wagon
--- unloaderRear m behind it), facing the bay's way
local function bayIn(lot, s)
    local front, rear = HarvestOperation.DEFAULTS.unloaderFront, HarvestOperation.DEFAULTS.unloaderRear
    for _, b in ipairs(lot and lot:bays() or {}) do
        local fx, fz = math.sin(b.yaw), math.cos(b.yaw)
        local along, across = (s.x - b.x) * fx + (s.z - b.z) * fz, (s.x - b.x) * fz - (s.z - b.z) * fx
        local half = ParkingLot.DEFAULTS.bayLength / 2
        if math.abs(across) < 0.5 and along + front <= half + 1e-6 and along - rear >= -half - 1e-6
                and math.cos(s.yaw - b.yaw) > 0.999 then
            return b
        end
    end
    return nil
end

local function ownBays(world, lot, where)
    local seen = {}
    for i, s in ipairs(world.spots) do
        local b = bayIn(lot, s)
        lu.assertNotNil(b, string.format("spot %d (%.1f, %.1f) is not a bay %s", i, s.x, s.z, where))
        lu.assertNil(seen[b.i], "two in bay " .. b.i)
        seen[b.i] = true
    end
end

Steps:define("^every one stands in its own bay of the car park at the junction$", function(world)
    ownBays(world, world.op.junctionLot, "at the junction")
end)

Steps:define("^(%w+) still stands in its bay at the junction$", function(world)
    ownBays(world, world.op.junctionLot, "at the junction")
end)

Steps:define("^the bays are side by side at 45 degrees to the road, driven into forwards from the road$", function(world)
    for i, s in ipairs(world.spots) do
        -- the road runs along x; facing away from it (towards -z), 45 degrees to it
        lu.assertAlmostEquals(math.abs(math.sin(s.yaw)), math.sin(math.pi / 4), 1e-9, "spot " .. i)
        lu.assertTrue(math.cos(s.yaw) < 0, "spot " .. i .. " faces the road")
        lu.assertNil(s.anyHeading, "spot " .. i)
    end
end)

Steps:define("^every one stands in its own bay on the headland of the long side nearest the junction$", function(world)
    ownBays(world, world.op.fieldLot, "on the field")
    for i, s in ipairs(world.spots) do
        lu.assertTrue(s.z > 0 and s.z < headlandWidth(world), string.format("spot %d at z %.1f", i, s.z))
    end
end)

Steps:define("^(%w+) stands in a bay on the headland$", function(world)
    ownBays(world, world.op.fieldLot, "on the field")
end)

Steps:define("^every bay of the car park on the field is at least ([%d%.]+) m beyond the headland at the corners$",
        function(world, m)
            local W = fieldSize(world)
            local depth = headlandWidth(world)
            for _, b in ipairs(world.op.fieldLot:bays()) do
                for _, c in ipairs(b.corners) do
                    lu.assertTrue(c.x >= depth + tonumber(m) - 1e-6 and c.x <= W - depth - tonumber(m) + 1e-6,
                            string.format("bay %d: corner at x %.1f", b.i, c.x))
                end
            end
        end)

Steps:define("^every bay of the car park on the field lies on harvested ground$", function(world)
    lu.assertTrue(world.op.fieldLot:isUsable(world.isHarvested))
end)

local function edgeDistances(world, s)
    local W, H = fieldSize(world)
    return { s.x, s.z, W - s.x, H - s.z }
end

--- is the spot parallel to its nearest edge?
local function parallelToNearestEdge(world, s)
    local d = edgeDistances(world, s)
    local nearest = 1
    for i = 2, 4 do if math.abs(d[i]) < math.abs(d[nearest]) then nearest = i end end
    local alongX = math.abs(math.cos(s.yaw)) < 1e-6
    return (nearest == 2 or nearest == 4) == alongX
end

Steps:define("^every one waits in the middle of the strip between field and road, parallel to the edge$", function(world)
    local _, _, strip = fieldSize(world)
    for i, s in ipairs(world.spots) do
        lu.assertAlmostEquals(outside(world, s.x, s.z), strip / 2, 1e-6, "spot " .. i)
        lu.assertTrue(parallelToNearestEdge(world, s), "spot " .. i)
    end
end)

Steps:define("^every one waits on the harvested headland, parallel to the edge$", function(world)
    for i, s in ipairs(world.spots) do
        lu.assertEquals(outside(world, s.x, s.z), 0, "spot " .. i .. " is not in the field")
        lu.assertTrue(world.isHarvested(s.x, s.z), "spot " .. i .. " is on standing crop")
        local d = edgeDistances(world, s)
        lu.assertTrue(math.min(d[1], d[2], d[3], d[4]) < headlandWidth(world), "spot " .. i .. " is not on the headland")
        lu.assertTrue(parallelToNearestEdge(world, s), "spot " .. i)
    end
end)

Steps:define("^the headland beside every one of them is harvested over its whole width$", function(world)
    local depth = headlandWidth(world)
    for i, s in ipairs(world.spots) do
        local fx, fz = math.sin(s.yaw), math.cos(s.yaw)
        local d = edgeDistances(world, s)
        -- the inward normal of the nearest edge
        local nearest = 1
        for k = 2, 4 do if d[k] < d[nearest] then nearest = k end end
        local nx, nz = ({ 1, 0, -1, 0 })[nearest], ({ 0, 1, 0, -1 })[nearest]
        local edge = d[nearest]
        for along = -8, 8, 2 do
            for across = 0.5, depth - 0.5, 1 do
                local x = s.x + fx * along + nx * (across - edge)
                local z = s.z + fz * along + nz * (across - edge)
                lu.assertTrue(world.isHarvested(x, z), string.format("spot %d: crop at %.1f, %.1f", i, x, z))
            end
        end
    end
end)

Steps:define("^the waiting unloaders are at least ([%d%.]+) m apart$", function(world, m)
    for i = 1, #world.spots do
        for j = i + 1, #world.spots do
            local a, b = world.spots[i], world.spots[j]
            lu.assertTrue(math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) >= tonumber(m) - 1e-6)
        end
    end
end)

Steps:define("^between them and the road a lane of at least ([%d%.]+) m stays free: the strip and the outer part of the headland$",
        function(world, m)
            local _, _, strip = fieldSize(world)
            for i, s in ipairs(world.spots) do
                local d = edgeDistances(world, s)
                local edge = math.min(d[1], d[2], d[3], d[4])
                lu.assertTrue(strip + edge - 1.5 >= tonumber(m), string.format("spot %d: %.1f m", i, strip + edge - 1.5))
            end
        end)

Steps:define("^none of them waits in a corner of the headland, where the headland turns are$", function(world)
    local depth = headlandWidth(world)
    for i, s in ipairs(world.spots) do
        local d = edgeDistances(world, s)
        table.sort(d)
        lu.assertTrue(d[2] >= depth + 8 - 1e-6, string.format("spot %d: %.1f m from the other edge", i, d[2]))
    end
end)

Steps:define("^none of them waits closer than ([%d%.]+) m to a working chopper$", function(world, m)
    local c = world.caller
    for i, s in ipairs(world.spots) do
        lu.assertTrue(math.sqrt((s.x - c.x) ^ 2 + (s.z - c.z) ^ 2) >= tonumber(m), "spot " .. i)
    end
end)
