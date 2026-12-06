-- Step definitions for features/field_traffic.feature: a few vehicles on open ground, each wanting to drive a
-- straight line (PathFollower at 3 m/s), FieldTraffic (the mod's) hands out the room. Only the movement (SimVehicle)
-- is simulated; the outlines are measured with the simulator's own bodies (tests/sim/Bodies.lua).
--   world.ft = { traffic, vehicles (id -> {v, kind, rank, path, follower, goal}), order, log }
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/drive/PathFollower.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/FieldTraffic.lua")
dofile(ROOT .. "/tests/sim/Vehicle.lua")
dofile(ROOT .. "/tests/sim/Loss.lua")
dofile(ROOT .. "/tests/sim/Bodies.lua")

local DT = 0.05
local SPEED = 3
local DIR = { north = { 0, 1 }, south = { 0, -1 }, east = { 1, 0 }, west = { -1, 0 } }
local ROLE = {
    ["a chopper"] = { kind = "chopper", rank = FieldTraffic.RANK.chopper },
    ["a full unloader"] = { kind = "unloader", rank = FieldTraffic.RANK.toSilo },
    ["the unloader at the pipe"] = { kind = "unloader", rank = FieldTraffic.RANK.pipe },
    ["a called unloader"] = { kind = "unloader", rank = FieldTraffic.RANK.called },
    ["an unloader going to park"] = { kind = "unloader", rank = FieldTraffic.RANK.park },
}

local function ft(world)
    if world.ft == nil then
        local t = FieldTraffic.new()
        world.ft = { traffic = t, vehicles = {}, order = {}, log = {}, held = {}, waitedFor = {}, events = {} }
        t.onEvent = function(id, e) table.insert(world.ft.events, { id = id, e = e }) end
    end
    return world.ft
end

local function straight(x, z, dx, dz, length)
    local path = {}
    for s = 0, length, 1 do
        table.insert(path, { x = x + dx * s, z = z + dz * s })
    end
    return path
end

local function add(world, id, role, x, z, facing, came, from, length, towards)
    local w = ft(world)
    local r = assert(ROLE[role], "unknown role: " .. role)
    local f = assert(DIR[facing], facing)
    x, z = tonumber(x), tonumber(z)
    local v = SimVehicle.new({ x = x, z = z, yaw = math.atan2(f[1], f[2]), speed = 0 })
    local entry = { id = id, v = v, kind = r.kind, rank = r.rank, track = { { x = x, z = z } } }
    if came then
        local d = assert(DIR[from], from)
        local track = {}
        for s = tonumber(came), 0, -1 do
            w.traffic:remember(id, x + d[1] * s, z + d[2] * s)
            table.insert(track, { x = x + d[1] * s, z = z + d[2] * s })
        end
        entry.track = track
    end
    if length then
        local t = assert(DIR[towards], towards)
        entry.path = straight(x, z, t[1], t[2], tonumber(length))
        entry.goal = entry.path[#entry.path]
        entry.length = tonumber(length)
        entry.follower = PathFollower.new(entry.path, { speed = SPEED, stopAtEnd = true })
    end
    w.vehicles[id] = entry
    table.insert(w.order, id)
end

Steps:define("^vehicle (%a+), (.-), at ([%-%d%.]+), ([%-%d%.]+) facing (%a+) wants to drive ([%d%.]+) m (%a+)$",
        function(world, id, role, x, z, facing, length, towards)
            add(world, id, role, x, z, facing, nil, nil, length, towards)
        end)

Steps:define("^vehicle (%a+), (.-), at ([%-%d%.]+), ([%-%d%.]+) facing (%a+), having come ([%d%.]+) m from the (%a+), wants to drive ([%d%.]+) m (%a+)$",
        function(world, id, role, x, z, facing, came, from, length, towards)
            add(world, id, role, x, z, facing, came, from, length, towards)
        end)

Steps:define("^vehicle (%a+), (.-), stands at ([%-%d%.]+), ([%-%d%.]+) facing (%a+)$",
        function(world, id, role, x, z, facing)
            add(world, id, role, x, z, facing)
        end)

Steps:define("^vehicle (%a+), (.-), stands at ([%-%d%.]+), ([%-%d%.]+) facing (%a+), having come ([%d%.]+) m from the (%a+)$",
        function(world, id, role, x, z, facing, came, from)
            add(world, id, role, x, z, facing, came, from)
        end)

local STOP = { localX = 0, localZ = 1, speed = 0, moveForwards = true, allowedToDrive = false }

local function boxesOf(e)
    local v = e.v
    local p = { x = v.x, z = v.z, yaw = v.yaw, speed = v.speed }
    if e.kind == "chopper" then
        return SimBodies.chopper(p)
    end
    return SimBodies.unloader(p, e.track)
end

local function grown(boxes, g)
    local out = {}
    for _, b in ipairs(boxes) do
        table.insert(out, { x = b.x, z = b.z, yaw = b.yaw, front = b.front + g, rear = b.rear + g,
                            width = b.width + 2 * g })
    end
    return out
end

Steps:define("^they drive for (%d+) seconds$", function(world, seconds)
    local w = ft(world)
    w.minGap = math.huge
    for _ = 1, math.floor(tonumber(seconds) / DT + 0.5) do
        local list = {}
        for _, id in ipairs(w.order) do
            local e = w.vehicles[id]
            local v = e.v
            local p = { x = v.x, z = v.z, dirX = math.sin(v.yaw), dirZ = math.cos(v.yaw), speed = v.speed }
            local cmd = STOP
            if e.follower and not e.follower:isFinished() then
                cmd = e.follower:update(p)
            end
            table.insert(list, { id = id, kind = e.kind, rank = e.rank, pose = p, cmd = cmd,
                                 path = e.follower and e.path, pathIndex = e.follower and e.follower:getIndex() })
        end
        local out = w.traffic:update(DT, list)
        for _, id in ipairs(w.order) do
            local e, o = w.vehicles[id], out[id]
            if o.waitsFor then
                w.held[id] = true
                w.waitedFor[id .. ">" .. o.waitsFor] = true
            end
            if o.released and e.goal then
                -- its driver plans again: straight to where it wanted to go
                local v = e.v
                local dx, dz = e.goal.x - v.x, e.goal.z - v.z
                local len = math.sqrt(dx * dx + dz * dz)
                if len > 1 then
                    e.path = straight(v.x, v.z, dx / len, dz / len, math.floor(len))
                    e.follower = PathFollower.new(e.path, { speed = SPEED, stopAtEnd = true })
                end
            end
            e.v:step(DT, o.cmd)
            local last = e.track[#e.track]
            if e.v.speed < -0.05 then
                while #e.track >= 2 do
                    local a, b = e.track[#e.track - 1], e.track[#e.track]
                    if (e.v.x - b.x) * (b.x - a.x) + (e.v.z - b.z) * (b.z - a.z) < 0 then
                        table.remove(e.track)
                    else
                        break
                    end
                end
            elseif (e.v.x - last.x) ^ 2 + (e.v.z - last.z) ^ 2 >= 1 then
                table.insert(e.track, { x = e.v.x, z = e.v.z })
            end
        end
        -- the closest two outlines came (in steps of 0.1 m up to 2 m)
        for i = 1, #w.order do
            for j = i + 1, #w.order do
                local a, b = boxesOf(w.vehicles[w.order[i]]), boxesOf(w.vehicles[w.order[j]])
                for g = 0, 2, 0.1 do
                    if g >= w.minGap then break end
                    if SimBodies.overlapAny(grown(a, g / 2), grown(b, g / 2)) then
                        w.minGap = math.min(w.minGap, g)
                        break
                    end
                end
            end
        end
    end
end)

Steps:define("^(%a+) was never held up by another vehicle$", function(world, id)
    lu.assertNil(ft(world).held[id], id .. " was held up")
end)

Steps:define("^(%a+) waited for (%a+)$", function(world, a, b)
    lu.assertTrue(ft(world).waitedFor[a .. ">" .. b] == true, a .. " never waited for " .. b)
end)

Steps:define("^(%a+) has driven its ([%d%.]+) m$", function(world, id)
    local e = ft(world).vehicles[id]
    local d = math.sqrt((e.v.x - e.goal.x) ^ 2 + (e.v.z - e.goal.z) ^ 2)
    lu.assertTrue(d <= 2, string.format("%s is %.1f m from the end of its way (at %.1f, %.1f)", id, d, e.v.x, e.v.z))
end)

Steps:define("^no two outlines ever came closer than ([%d%.]+) m$", function(world, m)
    local g = ft(world).minGap
    lu.assertTrue(g >= tonumber(m) - 0.05, string.format("%.1f m", g))
end)

local function madeWay(world, id, forId)
    for _, ev in ipairs(ft(world).events) do
        if ev.id == id and ev.e.kind == "makeWay" and (forId == nil or ev.e.to == forId) then
            return true
        end
    end
    return false
end

Steps:define("^(%a+) made way for (%a+)$", function(world, a, b)
    lu.assertTrue(madeWay(world, a, b), a .. " did not make way for " .. b)
end)

Steps:define("^(%a+) did not make way$", function(world, id)
    lu.assertFalse(madeWay(world, id), id .. " made way")
end)

Steps:define("^(%d+) vehicles spread over a field of ([%d%.]+) m by ([%d%.]+) m, each wanting to drive ([%d%.]+) m$",
        function(world, n, width, height, length)
            local w = ft(world)
            local nx = math.ceil(math.sqrt(tonumber(n) * 2))
            local i = 0
            for k = 0, tonumber(n) - 1 do
                i = i + 1
                local x = (k % nx + 0.5) * tonumber(width) / nx
                local z = (math.floor(k / nx) + 0.5) * tonumber(height) / math.ceil(tonumber(n) / nx)
                local facing = ({ "north", "east", "south", "west" })[k % 4 + 1]
                add(world, "V" .. i, k % 3 == 0 and "a full unloader" or "a called unloader", x, z, facing, nil, nil,
                        length, facing)
            end
        end)

Steps:define("^the room is handed out (%d+) times$", function(world, n)
    local w = ft(world)
    local list = {}
    for _, id in ipairs(w.order) do
        local e = w.vehicles[id]
        local v = e.v
        local p = { x = v.x, z = v.z, dirX = math.sin(v.yaw), dirZ = math.cos(v.yaw), speed = SPEED }
        table.insert(list, { id = id, kind = e.kind, rank = e.rank, pose = p, cmd = e.follower:update(p),
                             path = e.path, pathIndex = 1 })
    end
    local t0 = os.clock()
    for _ = 1, tonumber(n) do
        w.traffic:update(DT, list)
    end
    w.msPerFrame = (os.clock() - t0) * 1000 / tonumber(n)
end)

Steps:define("^handing out the room took less than ([%d%.]+) ms per frame on average$", function(world, ms)
    lu.assertTrue(ft(world).msPerFrame < tonumber(ms), string.format("%.3f ms", ft(world).msPerFrame))
end)
