--[[
order.Loads: how much a rig carries, and its hp per tonne of the full rig (features/rig_loads.feature).
]]
local lu = require("luaunit")
local Loads = require("order.Loads")

-- (t per litre, as the game has them: maps_fillTypes.xml massPerLiter in kg, FillTypeDesc / 1000)
local PER_LITER = { CHAFF = 0.00030, WHEAT = 0.00078, MAIZE = 0.00072 }

local function fendt(q)
    q = q or {}
    return { id = "f1", kind = "loaderWagon", capacity = 50000, filled = q.filled or 0, fill = q.fill, lastFill = q.lastFill,
             emptyMass = 25, kw = 380 }
end

TestLoads = {}

-- Scenario: The rig the player sits in shows its load
function TestLoads:testTheLoadOfARig()
    local load = Loads.load(fendt({ filled = 32400, fill = "CHAFF" }), PER_LITER)
    lu.assertEquals({ load.filled, load.capacity, load.percent }, { 32400, 50000, 65 })
    lu.assertAlmostEquals(load.share, 0.648, 1e-9)
    lu.assertEquals(load.tonnes, 10, "32400 l of chaff, 0.30 kg a litre: about 10 t")
    -- empty
    load = Loads.load(fendt(), PER_LITER)
    lu.assertEquals({ load.filled, load.percent, load.share, load.tonnes }, { 0, 0, 0, 0 })
    -- (more than it takes, as the game allows for a moment while it fills: never more than full)
    load = Loads.load(fendt({ filled = 50400, fill = "CHAFF" }), PER_LITER)
    lu.assertEquals({ load.percent, load.share }, { 100, 1 })
end

-- Scenario: A rig that carries nothing
function TestLoads:testARigWithoutATank()
    local jaguar = { id = "j", kind = "chopper", capacity = 0, filled = 0, emptyMass = 19.6, kw = 680 / 1.35962 }
    lu.assertNil(Loads.load(jaguar, PER_LITER), "no tank")
    local power = Loads.power(jaguar, nil, PER_LITER)
    lu.assertAlmostEquals(power.perTonne, 680 / 19.6, 1e-6, "the chopper and all that hangs on it")
end

-- Scenario: The power of a rig, in hp per tonne of the full rig
function TestLoads:testHpPerTonneOfTheFullRig()
    local hp = 380 * Loads.HP_PER_KW
    lu.assertAlmostEquals(hp, 516.66, 0.01, "metric hp, as the game's shop")
    -- full of the crop of its order: 25 t empty + 50000 l of chaff (15 t)
    local power = Loads.power(fendt({ fill = "WHEAT" }), "CHAFF", PER_LITER)
    lu.assertAlmostEquals(power.perTonne, hp / 40, 1e-9)
    lu.assertEquals(power.shown, 13)
    -- in no order: what is in it
    power = Loads.power(fendt({ filled = 100, fill = "WHEAT", lastFill = "CHAFF" }), nil, PER_LITER)
    lu.assertAlmostEquals(power.perTonne, hp / (25 + 39), 1e-9)
    -- else what was in it last
    power = Loads.power(fendt({ lastFill = "MAIZE" }), nil, PER_LITER)
    lu.assertAlmostEquals(power.perTonne, hp / (25 + 36), 1e-9)
    -- else chopped crop for a loader wagon, wheat for any other
    lu.assertAlmostEquals(Loads.power(fendt(), nil, PER_LITER).perTonne, hp / 40, 1e-9)
    local tipper = fendt()
    tipper.kind = "tipper"
    lu.assertAlmostEquals(Loads.power(tipper, nil, PER_LITER).perTonne, hp / (25 + 39), 1e-9)
    -- a crop the game does not know the mass of: as if it was the default one
    lu.assertAlmostEquals(Loads.power(fendt({ lastFill = "SOMETHING" }), nil, PER_LITER).perTonne, hp / 40, 1e-9)
end

function TestLoads:testItsColour()
    local function level(perTonne)
        -- (a rig of 1 t, with perTonne hp)
        return Loads.power({ kind = "chopper", capacity = 0, emptyMass = 1, kw = perTonne / Loads.HP_PER_KW }, nil, PER_LITER).level
    end
    lu.assertEquals(level(Loads.LIMITS.good), "good")
    lu.assertEquals(level(Loads.LIMITS.good - 0.01), "tight")
    lu.assertEquals(level(Loads.LIMITS.weak), "tight")
    lu.assertEquals(level(Loads.LIMITS.weak - 0.01), "weak")
    lu.assertTrue(Loads.LIMITS.weak < Loads.LIMITS.good)
end

--- the bar: full at half as much again as enough
function TestLoads:testTheBar()
    local function share(perTonne)
        return Loads.power({ kind = "chopper", capacity = 0, emptyMass = 1, kw = perTonne / Loads.HP_PER_KW }, nil, PER_LITER).share
    end
    lu.assertAlmostEquals(share(Loads.LIMITS.good * 1.5), 1, 1e-9)
    lu.assertEquals(share(Loads.LIMITS.good * 4), 1)
    lu.assertAlmostEquals(share(Loads.LIMITS.good * 0.75), 0.5, 1e-9)
end

-- Scenario: What it reads of the game (a vehicle of some mod with no motor the game knows, or no mass)
function TestLoads:testNothingKnown()
    local rig = fendt()
    rig.kw = nil
    lu.assertNil(Loads.power(rig, nil, PER_LITER))
    rig = fendt()
    rig.emptyMass = 0
    lu.assertNil(Loads.power(rig, nil, PER_LITER))
    rig = fendt()
    rig.emptyMass = nil
    lu.assertNil(Loads.power(rig, nil, PER_LITER))
    -- what is in it, without a known crop: no tonnes, the rest as it is
    local load = Loads.load(fendt({ filled = 25000 }), PER_LITER)
    lu.assertEquals({ load.percent, load.tonnes }, { 50, nil })
end
