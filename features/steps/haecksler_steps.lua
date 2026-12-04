-- Step definitions for haecksler_begleitung.feature
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ChopperEscort.lua")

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
    world.h.freeLeft, world.h.freeRight = false, false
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
-- Wo fährt der Abfahrer? (abfahrer_position.feature) und Aufholen
---------------------------------------------------------------------------
local SIDE_NAME = { links = "left", rechts = "right", hinten = "behind" }

local function unloaderOrDefault(world)
    world.u = world.u or { x = 0, z = -12 }
    return world.u
end

local function escortAt(world, overrides)
    local h = {}
    for k, v in pairs(world.h) do
        h[k] = v
    end
    for k, v in pairs(overrides or {}) do
        h[k] = v
    end
    return ChopperEscort.compute(h, unloaderOrDefault(world))
end

Steps:define("^er erntet ([%d%.]+) m breit$", function(world, m)
    world.h.workingWidth = tonumber(m)
end)
Steps:define("^(%a+) vom Häcksler ist schon geerntet$", function(world, side)
    world.h["free" .. (side == "links" and "Left" or "Right")] = true
end)
Steps:define("^(%a+) steht noch Bestand$", function(world, side)
    world.h["free" .. (side == "links" and "Left" or "Right")] = false
end)
Steps:define("^auf beiden Seiten ist schon geerntet$", function(world)
    world.h.freeLeft, world.h.freeRight = true, true
end)
Steps:define("^der Häcksler umrundet das Feld im Uhrzeigersinn$", function(world)
    world.h.circling = "clockwise"
end)
Steps:define("^der Häcksler%-Fahrer will den Abfahrer (%a+) haben$", function(world, side)
    world.h.unloaderSide = SIDE_NAME[side]
end)
Steps:define("^der Häcksler fährt ([%d%.]+) km/h$", function(world, kmh)
    world.h.speed = tonumber(kmh) * KMH
end)
Steps:define("^der Häcksler will ([%d%.]+) km/h fahren$", function(world, kmh)
    world.h.speed = tonumber(kmh) * KMH
end)
Steps:define("^der Abfahrer ist ([%d%.]+) m breit$", function(world, m)
    unloaderOrDefault(world).width = tonumber(m)
end)
Steps:define("^der Abfahrer fährt mit Sicherheitsabstand hinter dem Häcksler$", function(world)
    local r = escortAt(world)
    world.u = { x = r.targetX, z = r.targetZ }
end)
Steps:define("^der Häcksler rückwärts fährt$", function(world)
    world.h.reversing = true
    world.h.speed = 1
end)

--- harvester brakes to a stop, the unloader follows the escort with limited acceleration (1-D, along +z)
Steps:define("^der Häcksler bis zum Stillstand bremst$", function(world)
    local P = ChopperEscort.DEFAULTS
    local dt, brake, unloaderAccel = 0.05, 2.5, 2.5
    local hz, hv = 0, world.h.speed
    local uz, uv = world.u.z, hv
    local minGap = math.huge
    for _ = 1, 400 do
        hv = math.max(0, hv - brake * dt)
        hz = hz + hv * dt
        local r = ChopperEscort.compute({ x = 0, z = hz, dirX = 0, dirZ = 1, speed = hv, turnRate = 0,
                                          freeLeft = false, freeRight = false }, { x = 0, z = uz })
        local wanted = r.speed
        uv = uv + math.max(-unloaderAccel * dt, math.min(unloaderAccel * dt, wanted - uv))
        uz = uz + uv * dt
        minGap = math.min(minGap, (hz - P.harvesterRearOffset) - (uz + P.unloaderFrontOffset))
    end
    world.braking = { minGap = minGap, unloaderSpeed = uv,
                      finalGap = (hz - P.harvesterRearOffset) - (uz + P.unloaderFrontOffset) }
end)

Steps:define("^fährt der Abfahrer (%a+) neben dem Häcksler$", function(world, side)
    local r = escortAt(world)
    world.result = r
    lu.assertNotEquals(r.mode, "behind")
    lu.assertEquals(r.side, SIDE_NAME[side])
end)
Steps:define("^fährt der Abfahrer hinter dem Häcksler$", function(world)
    world.result = escortAt(world)
    lu.assertEquals(world.result.mode, "behind")
end)
Steps:define("^er bleibt in der Schneise, die der Häcksler freimacht$", function(world)
    lu.assertTrue(math.abs(world.result.sideOffset) <= world.result.maxLateralOffset + EPS)
end)
Steps:define("^ist die Lücke zwischen Häcksler und Abfahrer mindestens ([%d%.]+) m$", function(world, m)
    world.result = escortAt(world)
    lu.assertTrue(world.result.gap >= tonumber(m) - EPS, string.format("Lücke %.2f m", world.result.gap))
end)
Steps:define("^ist die Lücke zwischen Häcksler und Abfahrer kleiner als bei ([%d%.]+) km/h$", function(world, kmh)
    world.result = escortAt(world)
    local other = escortAt(world, { speed = tonumber(kmh) * KMH })
    lu.assertTrue(world.result.gap < other.gap)
end)
Steps:define("^mindestens ([%d%.]+) m$", function(world, m)
    lu.assertTrue(world.result.gap >= tonumber(m) - EPS, string.format("Lücke %.2f m", world.result.gap))
end)
Steps:define("^der Wagen des Abfahrers bleibt in Reichweite des Rohrs$", function(world)
    local P = ChopperEscort.DEFAULTS
    lu.assertTrue(world.result.gap + P.unloaderLoadOffset <= P.pipeReach + EPS)
end)
Steps:define("^darf der Häcksler höchstens ([%d%.]+) km/h fahren$", function(world, kmh)
    local r = escortAt(world)
    lu.assertNotNil(r.harvesterMaxSpeed)
    lu.assertTrue(r.harvesterMaxSpeed * 3.6 <= tonumber(kmh) + EPS)
end)
Steps:define("^darf der Häcksler ([%d%.]+) km/h fahren$", function(world, kmh)
    local r = escortAt(world)
    lu.assertTrue(r.harvesterMaxSpeed == nil or r.harvesterMaxSpeed * 3.6 >= tonumber(kmh) - EPS)
end)
Steps:define("^fährt er höchstens ([%d%.]+) m versetzt hinter dem Häcksler$", function(world, m)
    local r = escortAt(world)
    lu.assertEquals(r.mode, "behind")
    lu.assertAlmostEquals(r.maxLateralOffset, tonumber(m), EPS)
    lu.assertTrue(math.abs(r.sideOffset) <= tonumber(m) + EPS)
end)
Steps:define("^hält der Abfahrer mit Abstand hinter dem Häcksler$", function(world)
    local b = world.braking
    lu.assertTrue(b.minGap >= 2, string.format("kleinste Lücke %.2f m", b.minGap))
    lu.assertTrue(b.unloaderSpeed < 0.05, "fährt noch " .. b.unloaderSpeed .. " m/s")
    lu.assertTrue(b.finalGap >= ChopperEscort.DEFAULTS.behindMinGap - 0.2, string.format("Lücke am Ende %.2f m", b.finalGap))
end)
Steps:define("^fährt der Abfahrer auch zurück und hält den Abstand$", function(world)
    local r0 = escortAt(world)
    world.u = { x = r0.targetX, z = r0.targetZ }
    local r = escortAt(world)
    lu.assertFalse(r.moveForwards)
    lu.assertAlmostEquals(r.speed, world.h.speed, EPS)
end)

-- Aufholen
Steps:define("^fährt er ([%d%.]+) km/h$", function(world, kmh)
    lu.assertAlmostEquals(escort(world).speed * 3.6, tonumber(kmh), 1e-6)
end)
Steps:define("^fährt er höchstens ([%d%.]+) km/h$", function(world, kmh)
    lu.assertTrue(escort(world).speed * 3.6 <= tonumber(kmh) + 1e-6)
end)
Steps:define("^höchstens so schnell, dass er bis zum Ziel auf Häcksler%-Tempo bremsen kann$", function(world)
    local r = world.result
    local distance = r.longitudinal - world.u.z
    lu.assertTrue(r.speed - world.h.speed <= math.sqrt(2 * ChopperEscort.DEFAULTS.approachDeceleration * distance) + EPS)
end)