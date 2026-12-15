--[[
drive-lab - order.Names (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A name for each rig, to tell several of the same kind apart (features/orders.feature). It gets one by what it is and a
number; the player can change it.

Names.new(words, given) -> names         words: by kind of rig, in the player's language ({ chopper = "Chopper", ... });
                                         given: names.given of an earlier one ({ [id] = name }), kept with the savegame
names:of(rig) -> its name                rig = { id, kind, machine (what the game calls it), known (a name it had elsewhere:
                                         taken over if the player has given it one, not the machine's own) }
names:set(rig, name) -> true, or false: that is no name
]]
local Names = {}
Names.__index = Names

function Names.new(words, given) return setmetatable({ words = words, given = given or {} }, Names) end

local function trimmed(name) return (name or ""):match("^%s*(.-)%s*$") end

function Names:of(rig)
    if self.given[rig.id] then return self.given[rig.id] end
    local known = trimmed(rig.known)
    if known ~= "" and known ~= rig.machine then
        self.given[rig.id] = known
        return known
    end
    local taken, n = {}, 1
    for _, name in pairs(self.given) do taken[name] = true end
    local word = self.words[rig.kind] or rig.kind
    while taken[word .. " " .. n] do n = n + 1 end
    self.given[rig.id] = word .. " " .. n
    return self.given[rig.id]
end

function Names:set(rig, name)
    name = trimmed(name)
    if name == "" then return false end
    self.given[rig.id] = name
    return true
end

return Names
