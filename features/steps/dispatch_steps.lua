-- Step definitions for "Choosing the next unloader" in field_logistics.feature: the mod's FieldLogistics with one
-- chopper (fill rate 1 l/s, unloaders of 100 l) and counting eta functions; the traffic lookup of HarvestOperation;
-- the mod's update time in LogisticsSim (os.clock around HarvestOperation:update only).
-- traffic_steps.lua loads the mod's scripts.
--   world.dispatch = { fl, chopper, unloaders, calls (id -> count), perUpdate (max calls in one update), out }
local lu = require("luaunit")

local UPDATES_PER_SECOND = 20

local function dispatch(world)
    world.dispatch = world.dispatch or { fl = FieldLogistics.new(), unloaders = {}, calls = {}, log = {} }
    return world.dispatch
end

local function countingEta(d, id, value)
    return function()
        d.calls[id] = (d.calls[id] or 0) + 1
        table.insert(d.log, { update = d.updates or 0, id = id })
        return value
    end
end

--- the chopper has its active unloader "pipe" at `fill`
local function withActive(world, fill)
    local d = dispatch(world)
    d.chopper = { id = "a", fillRate = 1, finished = false, x = 0, z = 0 }
    d.fl:update({ d.chopper }, { { id = "pipe", fill = 0, capacity = 100, eta = 0 } })
    d.active = { id = "pipe", fill = fill, capacity = 100, eta = 0 }
    table.insert(d.unloaders, d.active)
end

Steps:define("^a chopper whose unloader at the pipe is (%d+) percent full$", function(world, p)
    withActive(world, tonumber(p) / 100)
end)

Steps:define("^a chopper whose unloader at the pipe reaches its reserve in (%d+) seconds$", function(world, s)
    -- (0.9 - fill) * 100 l / (1 l/s * 2) = s
    withActive(world, 0.9 - tonumber(s) * 2 / 100)
end)

Steps:define("^a chopper without any unloader$", function(world)
    local d = dispatch(world)
    d.chopper = { id = "a", fillRate = 1, finished = false, x = 0, z = 0 }
end)

Steps:define("^one unloader full on its way to the silo, one on the road back that is not ready yet and two empty ones waiting beside the field$",
        function(world)
            local d = dispatch(world)
            for _, u in ipairs({ { id = "full", fill = 1 }, { id = "road", fill = 0, available = false },
                                 { id = "w1", fill = 0 }, { id = "w2", fill = 0 } }) do
                table.insert(d.unloaders, { id = u.id, fill = u.fill, available = u.available, capacity = 100,
                                            x = 10 * #d.unloaders, z = 0, eta = countingEta(d, u.id, 300) })
            end
            d.calls.pipe = nil
        end)

Steps:define("^waiting unloaders in this order of the straight line to the chopper, needing ([%d, ]+) seconds$",
        function(world, list)
            local d = dispatch(world)
            local i = 0
            for s in list:gmatch("%d+") do
                i = i + 1
                table.insert(d.unloaders, { id = "u" .. s, fill = 0, capacity = 100, x = 10 * i, z = 0,
                                            eta = countingEta(d, "u" .. s, tonumber(s)) })
            end
        end)

local function runUpdates(world, n)
    local d = world.dispatch
    d.updates = d.updates or 0
    d.perUpdate = d.perUpdate or 0
    for _ = 1, n do
        local before = #d.log
        d.updates = d.updates + 1
        d.out = d.fl:update({ d.chopper }, d.unloaders)
        d.perUpdate = math.max(d.perUpdate, #d.log - before)
    end
end

Steps:define("^the dispatcher has run for (%d+) seconds$", function(world, s)
    runUpdates(world, tonumber(s) * UPDATES_PER_SECOND)
end)

Steps:define("^the dispatcher chooses the next unloader$", function(world)
    local d = world.dispatch
    -- until the choice shows: it is called (without an active one at once) or, with one, chosen and kept
    for _ = 1, 20 do
        runUpdates(world, 1)
        if d.out.choppers.a.activeId ~= (d.active and d.active.id) or d.out.choppers.a.nextId or d.fl.choices.a then
            break
        end
    end
end)

Steps:define("^the time to the chopper was only estimated for the two waiting ones$", function(world)
    local d = world.dispatch
    lu.assertNil(d.calls.full, "full one")
    lu.assertNil(d.calls.road, "the one on the road")
    lu.assertNil(d.calls.pipe, "the one at the pipe")
    lu.assertTrue((d.calls.w1 or 0) + (d.calls.w2 or 0) > 0)
end)

Steps:define("^it takes the one needing (%d+) seconds$", function(world, s)
    local d = world.dispatch
    local c = d.out.choppers.a
    local chosen = d.active and (c.nextId or (d.fl.choices.a and d.fl.choices.a.id)) or c.activeId
    lu.assertEquals(chosen, "u" .. s)
end)

Steps:define("^it did not estimate the time of the one needing (%d+) seconds$", function(world, s)
    lu.assertNil(world.dispatch.calls["u" .. s])
end)

Steps:define("^it estimated at most (%d+) times per frame$", function(world, n)
    lu.assertTrue(world.dispatch.perUpdate <= tonumber(n), world.dispatch.perUpdate .. " in one frame")
end)

Steps:define("^after its choice it estimated only the chosen one again, at most every (%d+) seconds$", function(world, s)
    local d = world.dispatch
    local choice = d.fl.choices.a
    lu.assertNotNil(choice, "no choice")
    -- the last estimate of another one is the end of the choosing
    local done = 0
    for _, e in ipairs(d.log) do
        if e.id ~= choice.id then done = math.max(done, e.update) end
    end
    local last
    for _, e in ipairs(d.log) do
        if e.update > done then
            lu.assertEquals(e.id, choice.id)
            if last then
                lu.assertTrue(e.update - last >= tonumber(s) * UPDATES_PER_SECOND, "estimated again too soon")
            end
            last = e.update
        end
    end
end)

-- traffic ------------------------------------------------------------------------------------------------------

Steps:define("^unloaders at ([%d%.]+), ([%d%.]+) and ([%d%.]+), ([%d%.]+) and ([%d%.]+), ([%d%.]+) and a chopper at ([%d%.]+), ([%d%.]+)$",
        function(world, ...)
            local v = { ... }
            local op = setmetatable({ drivers = {} }, HarvestOperation)
            for k, val in pairs(HarvestOperation.DEFAULTS) do op[k] = val end
            local vehicles = {}
            for i = 1, 3 do
                local id = "U" .. v[2 * i - 1] .. "," .. v[2 * i]
                op.drivers[id] = UnloaderDriver.new(id)
                op.drivers[id].state = "toWaiting"
                table.insert(vehicles, { key = id, pose = { x = tonumber(v[2 * i - 1]), z = tonumber(v[2 * i]), dirX = 0, dirZ = 1 } })
            end
            table.insert(vehicles, { key = "c1", pose = { x = tonumber(v[7]), z = tonumber(v[8]), dirX = 0, dirZ = 1 } })
            op:indexVehicles(vehicles)
            world.trafficOp = op
        end)

Steps:define("^the traffic of the unloader at ([%d%.]+), ([%d%.]+) only contains the one at ([%d%.]+), ([%d%.]+)$",
        function(world, x, z, ox, oz)
            local traffic = world.trafficOp:trafficFor("U" .. x .. "," .. z)
            lu.assertEquals(#traffic, 1)
            lu.assertEquals(traffic[1].id, "U" .. ox .. "," .. oz)
        end)

-- the mod's frame time -------------------------------------------------------------------------------------------

Steps:define("^(%d+) choppers and (%d+) unloaders on a field of ([%d%.]+) m by ([%d%.]+) m$", function(world, nc, nu, w, h)
    world.perf = { nChoppers = tonumber(nc), nUnloaders = tonumber(nu), width = tonumber(w), height = tonumber(h) }
end)

Steps:define("^the simulation has run for (%d+) seconds$", function(world, s)
    if LogisticsSim == nil then
        dofile(ROOT .. "/tests/sim/LogisticsSim.lua")
    end
    local p = world.perf
    local update = HarvestOperation.update
    local spent, frames = 0, 0
    HarvestOperation.update = function(...)
        local t0 = os.clock()
        local out = update(...)
        spent, frames = spent + os.clock() - t0, frames + 1
        return out
    end
    local ok, err = pcall(LogisticsSim.run, { width = p.width, height = p.height, nChoppers = p.nChoppers,
                                               nUnloaders = p.nUnloaders, maxTime = tonumber(s) })
    HarvestOperation.update = update
    assert(ok, err)
    p.msPerFrame = spent / frames * 1000
end)

Steps:define("^the mod's update took less than ([%d%.]+) ms per frame on average$", function(world, ms)
    local p = world.perf
    lu.assertTrue(p.msPerFrame < tonumber(ms), string.format("%.3f ms per frame", p.msPerFrame))
end)

-- The next unloaders are called by how long the one at the pipe lasts (the mod's defaults)
Steps:define("^a chopper harvesting (%d+) litres per second with unloader A of (%d+) litres at its pipe, (%d+) percent full$",
        function(world, rate, cap, fill)
    local fl = FieldLogistics.new()
    local chopper = { id = "c", fillRate = tonumber(rate), finished = false, x = 0, z = 0 }
    local a = { id = "A", fill = 0, capacity = tonumber(cap), eta = 0, inPosition = true }
    fl:update({ chopper }, { a })
    a.fill = tonumber(fill) / 100
    world.call = { fl = fl, chopper = chopper, list = { a }, capacity = tonumber(cap) }
end)
Steps:define("^empty unloaders B (%d+) seconds, C (%d+) seconds and D (%d+) seconds away$", function(world, b, c, d)
    for _, u in ipairs({ { "B", b }, { "C", c }, { "D", d } }) do
        table.insert(world.call.list, { id = u[1], fill = 0, capacity = world.call.capacity, eta = tonumber(u[2]) })
    end
end)
Steps:define("^the dispatcher has decided$", function(world)
    local c = world.call
    for _ = 1, 20 do
        c.out = c.fl:update({ c.chopper }, c.list)
    end
end)
Steps:define("^([A-Z]) is called to the chopper$", function(world, id)
    lu.assertEquals(world.call.out.unloaders[id].role, "approaching")
    lu.assertEquals(world.call.out.unloaders[id].chopperId, "c")
end)
Steps:define("^([A-Z]) is reserved for the chopper$", function(world, id)
    lu.assertEquals(world.call.out.unloaders[id].role, "reserved")
    lu.assertEquals(world.call.out.unloaders[id].chopperId, "c")
end)
Steps:define("^([A-Z]) is not called$", function(world, id)
    lu.assertEquals(world.call.out.unloaders[id].role, "idle")
end)
