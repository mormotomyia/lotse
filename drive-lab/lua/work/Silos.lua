--[[
drive-lab - work.Silos (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Where and how the crews unload at the order's silo (features/crew_in_game.feature). The kind of silo is decided here only:
  trigger   the crop is tipped into an unloading trigger where it stands (work.Unloading): silos, biogas plants, points of sale
  bunker    a bunker silo (Fahrsilo) open at both ends: the full ones drive through it and tip on the ground while they drive
            (team.Trips with team.Bunker; the user, 2026-12-15). One closed at an end is refused (team.SiloEnds)
silo = { id, name, x, z, placeable (the game's object, or nil), kind (or nil: from the placeable), bunker (a bunker silo:
         { area (the game's inner area: sx, sz, wx, wz, hx, hz), hitsItself(ray) (team.SiloEnds) }) }, as order.Places has it.
The way there is AutoDrive's: the marker nearest to the silo, within `near` m, but none of a field (marker.ofField); for a bunker silo it lies before one of its
ends (team.Bunker.entry, checked when the ways are worked out).

Silos.kind(silo) -> "trigger" or "bunker"
Silos.place(network, silo) -> { node (the marker's waypoint), kind, marker (its name), bunker (as the silo has it) }, or nil, why
]]
local SiloEnds = require("team.SiloEnds")

local Silos = {}
Silos.DEFAULTS = {
    near = 80,          -- m from the silo's place a marker may be
}

function Silos.kind(silo)
    if silo.kind then return silo.kind end
    local p = silo.placeable
    if p and (p.spec_bunkerSilo or p.spec_multiBunkerSilo) then return "bunker" end
    return "trigger"
end

function Silos.place(network, silo)
    local kind = Silos.kind(silo)
    if kind == "bunker" then
        local b = silo.bunker
        if not b or not b.area or not b.hitsItself then return nil, string.format("%s: where its walls stand is not known", tostring(silo.name)) end
        local usable, why = SiloEnds.usable(b.area, b.hitsItself)
        if not usable then return nil, why end
    end
    if not network then return nil, "no AutoDrive network" end
    local best, nearest = nil, Silos.DEFAULTS.near ^ 2
    for _, m in ipairs(network.markers or {}) do
        local n = network.byId[m.id]
        -- (a field's destination, network.FieldTargets: nobody unloads there)
        if n and not m.ofField then
            local d = (n.x - silo.x) ^ 2 + (n.z - silo.z) ^ 2
            if d <= nearest then best, nearest = m, d end
        end
    end
    if not best then return nil, string.format("AutoDrive has no marker near %s: set one where the crop is unloaded", tostring(silo.name)) end
    return { node = best.id, kind = kind, marker = best.name, bunker = kind == "bunker" and silo.bunker or nil }
end

return Silos
