--[[
drive-lab - order.Loads (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

How much a rig carries, and its power in hp per tonne of the full rig (features/rig_loads.feature). The game part reads
the facts (game/FS25_Lotse/scripts/Rigs.lua); order.Desk shows them.

rig = { kind (order.Kinds), capacity (l), filled (l in it now), fill (the fill type in it now, or nil), lastFill (the one
        that was in it last, or nil), emptyMass (t: the vehicle and all that hangs on it, empty), kw (the motor's peak power) }
perLiter = { [fill type] = t per litre }

Loads.load(rig, perLiter) -> { filled, capacity, share (0..1), percent, tonnes (of what is in it; nil: not known) }, or nil:
                             it has no tank
Loads.power(rig, fill, perLiter) -> { perTonne, shown (whole hp), share (0..1, for a bar), level ("good", "tight",
                             "weak") }, or nil: its power or its weight is not known
   fill: the fill type of its order, nil: it is in none
]]
local Loads = {}

--- kW -> metric hp, as the game's shop gives a motor's power
Loads.HP_PER_KW = 1.35962

--- hp per tonne of the full rig: from "good" on it has enough, below "weak" it is too weak; tight between.
--- (a full rig on a 10 % slope on the road: "good" holds 20 km/h there, "weak" falls below 10 km/h; features/rig_loads.feature.
--- Measured 2026-12-18 with the game's own VehicleMotor and automatic (fs25-powershift sim, rolling resistance 0.02,
--- grip 0.8): CVT tractors 20 km/h at 9.3 hp/t, 10 km/h at 4.9 to 5.1 hp/t, the same for a Fendt 942, 1050, Magnum 380
--- CVX, Valtra T235. Power-shift ones that hunt between gears on the slope lose 25 to 40 % of that; not counted here.)
Loads.LIMITS = { good = 10, weak = 5 }

--- the bar of the power is full at this many times "good"
local BAR = 1.5

--- what it hauls when nothing else says it: chopped crop in a loader wagon, grain in any other
local function usual(kind) return kind == "loaderWagon" and "CHAFF" or "WHEAT" end

function Loads.load(rig, perLiter)
    local capacity = rig.capacity or 0
    if capacity <= 0 then return nil end
    local filled = math.max(0, rig.filled or 0)
    local share = math.min(1, filled / capacity)
    local mass = filled == 0 and 0 or rig.fill and perLiter[rig.fill]
    return { filled = math.floor(filled + 0.5), capacity = math.floor(capacity + 0.5), share = share,
             percent = math.floor(share * 100 + 0.5), tonnes = mass and math.floor(filled * mass + 0.5) or nil }
end

--- the fill type of its full load: its order's, else what is in it, else what was in it last, else the usual one
local function heaviness(rig, fill, perLiter)
    for _, f in ipairs({ fill or false, rig.filled and rig.filled > 0 and rig.fill or false, rig.lastFill or false }) do
        if f and perLiter[f] then return perLiter[f] end
    end
    return perLiter[usual(rig.kind)] or 0
end

function Loads.power(rig, fill, perLiter)
    if not rig.kw or rig.kw <= 0 or not rig.emptyMass or rig.emptyMass <= 0 then return nil end
    local full = rig.emptyMass + (rig.capacity or 0) * heaviness(rig, fill, perLiter)
    local perTonne = rig.kw * Loads.HP_PER_KW / full
    local L = Loads.LIMITS
    return { perTonne = perTonne, shown = math.floor(perTonne + 0.5), share = math.min(1, perTonne / (L.good * BAR)),
             level = perTonne >= L.good and "good" or perTonne >= L.weak and "tight" or "weak" }
end

return Loads
