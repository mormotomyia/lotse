--[[
drive-lab - order.Kinds (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What kind of rig a vehicle is, by what it and what hangs on it can do, never by its make or its file
(features/orders.feature). The game part reads the facts (game/FS25_Lotse/scripts/Rigs.lua).

Kinds.of(facts) -> { kind, capacity (l) }, or nil and why: "noUse" (it harvests nothing, mows nothing, rakes nothing and
carries no crop)
facts = { harvests = "chop" (what it cuts leaves it at once), "thresh" (it has a tank) or nil, capacity (of that tank),
          mows (a mower hangs on it, or it is one), rakes (a rake),
          wagons = { { chaff (takes chopped crop), grain (takes threshed crop), pipe (hands over by a pipe), capacity } } }
  chopper      harvests, no tank          loaderWagon  carries chopped crop, no grain
  combine      harvests into its tank     tipper       carries both
  augerWagon   hands over by a pipe       hopper       carries grain only
  mower        mows (features/mowing.feature)          rake   rakes the mown grass into swaths
What it harvests decides first, then what it mows, then what it rakes, then what it carries.
]]
local Kinds = {}

local function ofWagon(w)
    if not w.chaff and not w.grain then return nil end
    if w.pipe then return "augerWagon" end
    if w.chaff then return w.grain and "tipper" or "loaderWagon" end
    return "hopper"
end

function Kinds.of(facts)
    if facts.harvests then
        return { kind = facts.harvests == "chop" and "chopper" or "combine", capacity = facts.capacity or 0 }
    end
    if facts.mows then return { kind = "mower", capacity = 0 } end
    if facts.rakes then return { kind = "rake", capacity = 0 } end
    local found
    for _, w in ipairs(facts.wagons or {}) do
        local kind = ofWagon(w)
        if kind and not found then found = { kind = kind, capacity = 0 } end
        if kind and found.kind == kind then found.capacity = found.capacity + (w.capacity or 0) end
    end
    if not found then return nil, "noUse" end
    return found
end

return Kinds
