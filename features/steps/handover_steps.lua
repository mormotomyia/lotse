-- Step definitions for unloader_handover.feature
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/UnloaderCoordinator.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/FillRateEstimator.lua")

local function fleet(world)
    if not world.coordinator then
        world.coordinator = UnloaderCoordinator.new(world.params)
        world.units, world.order = {}, {}
    end
    return world
end

local function setParam(world, key, value)
    assert(world.coordinator == nil, "settings must come before the unloaders")
    world.params = world.params or {}
    world.params[key] = value
end

local function addUnloader(world, name, fillPercent, eta, inPosition)
    fleet(world)
    if not world.units[name] then
        table.insert(world.order, name)
    end
    world.units[name] = { id = name, fill = fillPercent / 100, capacity = world.capacity, eta = eta,
                          inPosition = inPosition or false }
end

local function distribute(world)
    local list = {}
    for _, name in ipairs(world.order) do
        table.insert(list, world.units[name])
    end
    world.out = world.coordinator:update({ fillRate = world.rate }, list)
    return world.out
end

local function role(world, name)
    return world.out.roles[name]
end

local function activeName(world)
    for name, r in pairs(world.out.roles) do
        if r == "active" then
            return name
        end
    end
end

--- with a fresh coordinator and copies of the unloaders: at which fill level of the active one is `name`
--- called, when the harvester fills `rate` litres per second?
local function callFill(world, name, rate)
    local active = activeName(world)
    local c = UnloaderCoordinator.new(world.params)
    local list, copies = {}, {}
    for _, n in ipairs(world.order) do
        local copy = {}
        for k, v in pairs(world.units[n]) do
            copy[k] = v
        end
        copies[n] = copy
        table.insert(list, copy)
    end
    copies[active].fill = 0
    assert(c:update({ fillRate = rate }, list).roles[active] == "active")
    for percent = 0, 100 do
        copies[active].fill = percent / 100
        if c:update({ fillRate = rate }, list).roles[name] == "approaching" then
            return percent
        end
    end
    error(name .. " is never called at " .. rate .. " l/s")
end

Steps:define("^an unloader holds (%d+) litres$", function(world, l)
    world.capacity = tonumber(l)
end)
Steps:define("^the chopper fills (%d+) litres per second$", function(world, l)
    world.rate = tonumber(l)
end)
Steps:define("^these unloaders:$", function(world, tbl)
    for i = 2, #tbl do
        addUnloader(world, tbl[i][1], tonumber(tbl[i][2]), tonumber(tbl[i][3]))
    end
end)
Steps:define("^the unloaders are assigned$", function(world)
    distribute(world)
end)
Steps:define("^(%a) is already escorting the chopper$", function(world, name)
    addUnloader(world, name, 0, 0, true)
    distribute(world)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) is empty and needs (%d+) seconds to reach the chopper$", function(world, name, s)
    addUnloader(world, name, 0, tonumber(s))
    distribute(world)
end)
Steps:define("^(%a) is already waiting behind the chopper$", function(world, name)
    addUnloader(world, name, 0, 0, true)
    distribute(world)
end)
Steps:define("^(%a) is (%d+) percent full$", function(world, name, p)
    world.units[name].fill = tonumber(p) / 100
    distribute(world)
end)
Steps:define("^(%a) is full$", function(world, name)
    world.units[name].fill = 1
    distribute(world)
end)
Steps:define("^(%a) is full and drives off to unload$", function(world, name)
    world.units[name].fill = 1
    distribute(world)
    lu.assertEquals(role(world, name), "leaving")
end)
Steps:define("^(%a) is empty again$", function(world, name)
    world.units[name].fill = 0
    distribute(world)
end)

Steps:define("^(%a) escorts the chopper$", function(world, name)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) waits$", function(world, name)
    lu.assertEquals(role(world, name), "idle")
end)
Steps:define("^(%a) is still waiting$", function(world, name)
    lu.assertEquals(role(world, name), "idle")
end)
Steps:define("^(%a) drives to the chopper$", function(world, name)
    lu.assertEquals(role(world, name), "approaching")
end)
Steps:define("^(%a) drives off to unload$", function(world, name)
    lu.assertEquals(role(world, name), "leaving")
end)
Steps:define("^the chopper does not have to stop$", function(world)
    lu.assertFalse(world.out.harvesterMustWait)
end)
Steps:define("^the chopper has to stop$", function(world)
    lu.assertTrue(world.out.harvesterMustWait)
end)

-- when the second unloader is called
Steps:define("^the second unloader is called at (%d+) percent at the latest$", function(world, p)
    setParam(world, "callAtFill", tonumber(p) / 100)
end)
Steps:define("^the second unloader is called at (%d+) percent$", function(world, p)
    setParam(world, "callAtFill", tonumber(p) / 100)
end)
Steps:define("^(%a) needs (%d+) seconds to catch up and get into position$", function(world, name, s)
    world.units[name].prepTime = tonumber(s)
end)
Steps:define("^over the last (%d+) seconds the chopper has harvested (%d+) litres per second$",
        function(world, s, l)
            local estimator = FillRateEstimator.new()
            for t = 0, tonumber(s) do
                estimator:add(t, t * tonumber(l))
            end
            world.rate = estimator:rate()
        end)
Steps:define("^(%a) is called earlier than at (%d+) litres per second$", function(world, name, l)
    local measured = callFill(world, name, world.rate)
    local reference = callFill(world, name, tonumber(l))
    lu.assertTrue(measured < reference, string.format("called at %d %% (measured) and %d %% (%s l/s)",
            measured, reference, l))
end)

-- waiting and handover
Steps:define("^(%a) then waits behind the chopper until (%a) is full$", function(world, name, active)
    world.units[name].inPosition = true
    distribute(world)
    lu.assertEquals(role(world, name), "standby")
    for _, percent in ipairs({ 50, 90, 97 }) do
        world.units[active].fill = percent / 100
        distribute(world)
        lu.assertEquals(role(world, active), "active", "at " .. percent .. " %")
        lu.assertEquals(role(world, name), "standby", "at " .. percent .. " %")
    end
    world.units[active].fill = 1
    distribute(world)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) moves to the position at the pipe$", function(world, name)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) is within reach of the pipe$", function(world, name)
    world.units[name].inPosition = true
    distribute(world)
end)
Steps:define("^there is no second unloader$", function(world)
    lu.assertEquals(#world.order, 1)
end)

-- harvester speed
Steps:define("^the chopper drives at full speed$", function(world)
    lu.assertEquals(world.out.harvesterSpeedFactor, 1)
end)
Steps:define("^the chopper slows down$", function(world)
    local f = world.out.harvesterSpeedFactor
    lu.assertTrue(f > 0 and f < 1, "speed factor " .. tostring(f))
end)
Steps:define("^the chopper stops$", function(world)
    lu.assertEquals(world.out.harvesterSpeedFactor, 0)
end)
Steps:define("^the chopper drives on$", function(world)
    lu.assertTrue(world.out.harvesterSpeedFactor > 0)
end)
