--[[
drive-lab - work.Silos (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Where and how the crews unload at the order's silo (features/crew_in_game.feature). The kind of silo is decided here only:
  trigger   the crop is tipped into an unloading trigger where it stands (work.Unloading): silos, biogas plants, points of sale
  bunker    a bunker silo (Fahrsilo): tipped on the ground while it drives through. Needed in the first version (the user,
            2026-12-15); how it is driven is not built yet, so it is refused with a reason
silo = { id, name, x, z, placeable (the game's object, or nil), kind (or nil: from the placeable) }, as order.Places has it.
The way there is AutoDrive's: the marker nearest to the silo, within `near` m.

Silos.kind(silo) -> "trigger" or "bunker"
Silos.place(network, silo) -> { node (the marker's waypoint), kind, marker (its name) }, or nil, why
]]
local Silos = {}
Silos.DEFAULTS = {
    near = 80,          -- m from the silo's place a marker may be
}

--- which kinds are driven so far
local DRIVEN = { trigger = true }

function Silos.kind(silo)
    if silo.kind then return silo.kind end
    local p = silo.placeable
    if p and (p.spec_bunkerSilo or p.spec_multiBunkerSilo) then return "bunker" end
    return "trigger"
end

function Silos.place(network, silo)
    local kind = Silos.kind(silo)
    if not DRIVEN[kind] then return nil, kind .. " silos are not driven yet" end
    if not network then return nil, "no AutoDrive network" end
    local best, nearest = nil, Silos.DEFAULTS.near ^ 2
    for _, m in ipairs(network.markers or {}) do
        local n = network.byId[m.id]
        if n then
            local d = (n.x - silo.x) ^ 2 + (n.z - silo.z) ^ 2
            if d <= nearest then best, nearest = m, d end
        end
    end
    if not best then return nil, string.format("AutoDrive has no marker near %s: set one where the crop is unloaded", tostring(silo.name)) end
    return { node = best.id, kind = kind, marker = best.name }
end

return Silos
