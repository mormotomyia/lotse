-- Step definitions for abfahrer_wechsel.feature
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
    assert(world.coordinator == nil, "Einstellungen müssen vor den Abfahrern kommen")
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
    error(name .. " wird bei " .. rate .. " l/s gar nicht gerufen")
end

Steps:define("^ein Abfahrer fasst (%d+) Liter$", function(world, l)
    world.capacity = tonumber(l)
end)
Steps:define("^der Häcksler füllt (%d+) Liter pro Sekunde$", function(world, l)
    world.rate = tonumber(l)
end)
Steps:define("^diese Abfahrer:$", function(world, tbl)
    for i = 2, #tbl do
        addUnloader(world, tbl[i][1], tonumber(tbl[i][2]), tonumber(tbl[i][3]))
    end
end)
Steps:define("^die Abfahrer verteilt werden$", function(world)
    distribute(world)
end)
Steps:define("^(%a) begleitet bereits den Häcksler$", function(world, name)
    addUnloader(world, name, 0, 0, true)
    distribute(world)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) ist leer und braucht (%d+) Sekunden bis zum Häcksler$", function(world, name, s)
    addUnloader(world, name, 0, tonumber(s))
    distribute(world)
end)
Steps:define("^(%a) wartet schon hinter dem Häcksler$", function(world, name)
    addUnloader(world, name, 0, 0, true)
    distribute(world)
end)
Steps:define("^(%a) zu (%d+) Prozent voll ist$", function(world, name, p)
    world.units[name].fill = tonumber(p) / 100
    distribute(world)
end)
Steps:define("^(%a) voll ist$", function(world, name)
    world.units[name].fill = 1
    distribute(world)
end)
Steps:define("^(%a) ist voll und fährt zum Abladen$", function(world, name)
    world.units[name].fill = 1
    distribute(world)
    lu.assertEquals(role(world, name), "leaving")
end)
Steps:define("^(%a) wieder leer ist$", function(world, name)
    world.units[name].fill = 0
    distribute(world)
end)

Steps:define("^begleitet (%a) den Häcksler$", function(world, name)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) begleitet den Häcksler$", function(world, name)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) wartet$", function(world, name)
    lu.assertEquals(role(world, name), "idle")
end)
Steps:define("^wartet (%a) noch$", function(world, name)
    lu.assertEquals(role(world, name), "idle")
end)
Steps:define("^fährt (%a) zum Häcksler$", function(world, name)
    lu.assertEquals(role(world, name), "approaching")
end)
Steps:define("^fährt (%a) zum Abladen$", function(world, name)
    lu.assertEquals(role(world, name), "leaving")
end)
Steps:define("^der Häcksler muss nicht anhalten$", function(world)
    lu.assertFalse(world.out.harvesterMustWait)
end)
Steps:define("^der Häcksler muss anhalten$", function(world)
    lu.assertTrue(world.out.harvesterMustWait)
end)

-- when the second unloader is called
Steps:define("^der zweite Abfahrer wird spätestens bei (%d+) Prozent gerufen$", function(world, p)
    setParam(world, "callAtFill", tonumber(p) / 100)
end)
Steps:define("^der zweite Abfahrer wird bei (%d+) Prozent gerufen$", function(world, p)
    setParam(world, "callAtFill", tonumber(p) / 100)
end)
Steps:define("^(%a) braucht (%d+) Sekunden zum Aufholen und Einstellen$", function(world, name, s)
    world.units[name].prepTime = tonumber(s)
end)
Steps:define("^der Häcksler hat in den letzten (%d+) Sekunden (%d+) Liter pro Sekunde geerntet$",
        function(world, s, l)
            local estimator = FillRateEstimator.new()
            for t = 0, tonumber(s) do
                estimator:add(t, t * tonumber(l))
            end
            world.rate = estimator:rate()
        end)
Steps:define("^wird (%a) früher gerufen als bei (%d+) Litern pro Sekunde$", function(world, name, l)
    local measured = callFill(world, name, world.rate)
    local reference = callFill(world, name, tonumber(l))
    lu.assertTrue(measured < reference, string.format("gerufen bei %d %% (gemessen) und %d %% (%s l/s)",
            measured, reference, l))
end)

-- waiting and handover
Steps:define("^(%a) wartet danach hinter dem Häcksler, bis (%a) voll ist$", function(world, name, active)
    world.units[name].inPosition = true
    distribute(world)
    lu.assertEquals(role(world, name), "standby")
    for _, percent in ipairs({ 50, 90, 97 }) do
        world.units[active].fill = percent / 100
        distribute(world)
        lu.assertEquals(role(world, active), "active", "bei " .. percent .. " %")
        lu.assertEquals(role(world, name), "standby", "bei " .. percent .. " %")
    end
    world.units[active].fill = 1
    distribute(world)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) fährt an die Position am Rohr$", function(world, name)
    lu.assertEquals(role(world, name), "active")
end)
Steps:define("^(%a) in Reichweite des Rohrs ist$", function(world, name)
    world.units[name].inPosition = true
    distribute(world)
end)
Steps:define("^es gibt keinen zweiten Abfahrer$", function(world)
    lu.assertEquals(#world.order, 1)
end)

-- harvester speed
Steps:define("^fährt der Häcksler mit voller Geschwindigkeit$", function(world)
    lu.assertEquals(world.out.harvesterSpeedFactor, 1)
end)
Steps:define("^fährt der Häcksler langsamer$", function(world)
    local f = world.out.harvesterSpeedFactor
    lu.assertTrue(f > 0 and f < 1, "Geschwindigkeitsfaktor " .. tostring(f))
end)
Steps:define("^steht der Häcksler$", function(world)
    lu.assertEquals(world.out.harvesterSpeedFactor, 0)
end)
local function harvesterGoesOn(world)
    lu.assertTrue(world.out.harvesterSpeedFactor > 0)
end
Steps:define("^der Häcksler fährt weiter$", harvesterGoesOn)
Steps:define("^fährt der Häcksler weiter$", harvesterGoesOn)
