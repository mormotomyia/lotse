--[[
drive-lab - work.Unloading (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A full wagon at the silo (features/crew_in_game.feature). The marker of the silo is where AutoDrive would unload too: often the
wagon is over the trigger a little before the marker, or only there. So on the last metres it looks whether what is under its
spout takes the crop; there it stands, unloads until it is empty, and drives on to the marker.

Unloading.new(opts) -> u
u:update(dt, { fill (0..1), can (what is there takes it), speed (m/s), left (m to the marker) }) -> { stands, unload, why }
  stands: it is not to drive on; unload: its wagon is to unload now; why: it stands at the marker and nothing takes it
u:reset()
]]
local Unloading = {}
Unloading.__index = Unloading
Unloading.DEFAULTS = {
    reach = 25,             -- m before the marker it begins to look
    stops = 0.05,           -- m/s: slower than that it stands
    closes = 2,             -- s after it is empty until it drives on (the wagon closes)
    gives = 10,             -- s without anything that takes it until it says so
}

function Unloading.new(opts)
    return setmetatable({ D = setmetatable(opts or {}, { __index = Unloading.DEFAULTS }), out = {}, time = 0 }, Unloading)
end

function Unloading:reset() self.began, self.time = nil, 0 end

function Unloading:update(dt, now)
    local D, out = self.D, self.out
    out.stands, out.unload, out.why = false, false, nil
    if now.fill <= 0 then
        if self.began then
            self.time = self.time + dt
            out.stands = self.time < D.closes
        end
        return out
    end
    if now.left > D.reach then return out end
    if now.can then
        self.began, self.time = true, 0
        out.stands, out.unload = true, now.speed < D.stops
    elseif self.began or now.left <= 0 then
        -- (full up, or not the right place)
        self.time = self.time + dt
        out.stands = true
        if self.time > D.gives then
            out.why = "nothing takes the crop where it stands"
            if now.left > 0 then self:reset() end            -- (perhaps further on, up to the marker)
        end
    end
    return out
end

return Unloading
