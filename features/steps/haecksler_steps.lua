-- Step definitions for haecksler_begleitung.feature and abfahrer_wechsel.feature
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ChopperEscort.lua")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/UnloaderCoordinator.lua")

local KMH = 1 / 3.6
local STEER = { ["ganz leicht"] = 0.01, ["leicht"] = 0.02, ["deutlich"] = 0.06, ["scharf"] = 0.4 }
local DIRECTION = { links = 1, rechts = -1 }        -- turnRate sign: positive = left
local EPS = 1e-6

---------------------------------------------------------------------------
-- Häcksler begleiten
-- Der Häcksler steht im Ursprung und schaut nach +z, links ist +x, das Rohr zeigt nach rechts (-x).
---------------------------------------------------------------------------
local function escort(world)
    world.result = ChopperEscort.compute(world.h, world.u)
    return world.result
end

local function steer(world, strength, direction)
    local rate = STEER[strength]
    assert(rate, "unbekannte Lenkstärke: " .. strength)
    world.h.turnRate = rate * DIRECTION[direction]
    world.history = world.history or {}
    world.history[strength] = escort(world)
end

Steps:define("^ein Häcksler fährt mit ([%d%.]+) km/h geradeaus$", function(world, kmh)
    world.h = { x = 0, z = 0, dirX = 0, dirZ = 1, speed = tonumber(kmh) * KMH, turnRate = 0,
                pipeSide = "right", distanceToHeadland = 200, isTurning = false }
end)
Steps:define("^das Rohr zeigt nach rechts$", function(world)
    world.h.pipeSide = "right"
end)
Steps:define("^der Abfahrer fährt neben dem Rohr$", function(world)
    local P = ChopperEscort.DEFAULTS
    world.u = { x = -P.pipeLateral, z = P.alongOffset }
end)
Steps:define("^der Abfahrer steht ([%d%.]+) m direkt hinter dem Häcksler$", function(world, m)
    world.u = { x = 0, z = -tonumber(m) }
end)
Steps:define("^der Abfahrer ist ([%d%.]+) m zu weit hinten$", function(world, m)
    world.u.z = world.u.z - tonumber(m)
end)
Steps:define("^der Abfahrer ist ([%d%.]+) m zu weit vorne$", function(world, m)
    world.u.z = world.u.z + tonumber(m)
end)
Steps:define("^der Häcksler steht$", function(world)
    world.h.speed = 0
end)
Steps:define("^auf keiner Seite ist schon geerntet$", function(world)
    world.h.pipeSide = false
end)
Steps:define("^der Häcksler (.-) nach (%a+) lenkt$", function(world, strength, direction)
    steer(world, strength, direction)
end)
Steps:define("^danach (.-) nach (%a+) lenkt$", function(world, strength, direction)
    steer(world, strength, direction)
end)
Steps:define("^das Vorgewende noch ([%d%.]+) m entfernt ist$", function(world, m)
    world.h.distanceToHeadland = tonumber(m)
end)
Steps:define("^der Häcksler am Vorgewende nach (%a+) wendet$", function(world, direction)
    world.h.isTurning = true
    world.h.turnRate = 0.3 * DIRECTION[direction]
end)
Steps:define("^der Häcksler wieder geradeaus fährt$", function(world)
    world.h.isTurning = false
    world.h.turnRate = 0
end)

Steps:define("^fährt der Abfahrer neben dem Häcksler$", function(world)
    lu.assertEquals(escort(world).mode, "beside")
end)
Steps:define("^er fährt ([%d%.]+) m seitlich vom Häcksler$", function(world, m)
    lu.assertAlmostEquals(world.result.sideOffset, tonumber(m), EPS)
end)
Steps:define("^er fährt mindestens ([%d%.]+) m seitlich vom Häcksler$", function(world, m)
    local r = world.result or escort(world)
    lu.assertTrue(r.sideOffset >= tonumber(m) - EPS,
            string.format("seitlich %.2f m, erwartet mindestens %s m", r.sideOffset, m))
end)
Steps:define("^er fährt mindestens ([%d%.]+) m hinter dem Häcksler$", function(world, m)
    local behind = -world.result.longitudinal
    lu.assertTrue(behind >= tonumber(m) - EPS, string.format("hinter %.2f m, erwartet mindestens %s m", behind, m))
end)
Steps:define("^er fährt genauso schnell wie der Häcksler$", function(world)
    lu.assertAlmostEquals(world.result.speed, world.h.speed, EPS)
end)
Steps:define("^weicht der Abfahrer zur Seite aus$", function(world)
    lu.assertEquals(world.result.mode, "yield")
end)
Steps:define("^ist der Abstand beim deutlichen Lenken größer als beim leichten$", function(world)
    lu.assertTrue(world.history["deutlich"].sideOffset > world.history["leicht"].sideOffset)
end)
Steps:define("^lässt sich der Abfahrer hinter den Häcksler zurückfallen$", function(world)
    lu.assertEquals(world.result.mode, "fallBack")
end)
Steps:define("^gibt der Abfahrer vor dem Vorgewende mehr Platz$", function(world)
    lu.assertEquals(escort(world).mode, "headland")
end)
Steps:define("^wartet der Abfahrer schräg hinter dem Häcksler$", function(world)
    local r = escort(world)
    lu.assertEquals(r.mode, "turn")
    lu.assertTrue(r.sideOffset > 1, "nicht schräg: seitlich " .. r.sideOffset .. " m")
end)
Steps:define("^wartet der Abfahrer direkt hinter dem Häcksler$", function(world)
    local r = escort(world)
    lu.assertEquals(r.mode, "turn")
    lu.assertTrue(math.abs(r.sideOffset) < 0.5, "nicht direkt dahinter: seitlich " .. r.sideOffset .. " m")
end)
Steps:define("^fährt der Abfahrer zuerst zur Seite$", function(world)
    local r = escort(world)
    lu.assertEquals(r.mode, "rejoin")
    lu.assertTrue(r.sideOffset >= ChopperEscort.DEFAULTS.pipeLateral - EPS)
end)
Steps:define("^er fährt nicht weiter nach vorne$", function(world)
    lu.assertTrue(world.result.longitudinal <= world.u.z + EPS)
end)
Steps:define("^fährt der Abfahrer hinter dem Häcksler her$", function(world)
    local r = escort(world)
    lu.assertEquals(r.mode, "behind")
    lu.assertTrue(r.longitudinal < 0)
    lu.assertAlmostEquals(r.sideOffset, 0, EPS)
end)
Steps:define("^fährt er schneller als der Häcksler$", function(world)
    lu.assertTrue(escort(world).speed > world.h.speed)
end)
Steps:define("^höchstens ([%d%.]+) km/h schneller als der Häcksler$", function(world, kmh)
    local faster = (world.result.speed - world.h.speed) * 3.6
    lu.assertTrue(faster <= tonumber(kmh) + EPS, string.format("%.2f km/h schneller", faster))
end)
Steps:define("^bleibt er stehen und fährt nicht rückwärts$", function(world)
    lu.assertEquals(escort(world).speed, 0)
end)

---------------------------------------------------------------------------
-- Abfahrer wechseln
---------------------------------------------------------------------------
local function fleet(world)
    if not world.coordinator then
        world.coordinator = UnloaderCoordinator.new()
        world.units, world.order = {}, {}
    end
    return world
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
