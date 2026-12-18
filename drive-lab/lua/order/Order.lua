--[[
drive-lab - order.Order (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

An order: a field, what is to be done there, and the rigs for it (features/orders.feature). The player puts rigs in; each
one's role comes from what it is. It knows who is in, who does what, who is paused; how they drive is up to team.Crews.

rig = { id, kind ("chopper", "combine", "loaderWagon", "tipper", "hopper", "augerWagon", "mower", "rake"; order.Kinds),
        capacity (l) }
Roles: "harvest"; "haul" (the crop away, to the silo); "transfer" (from the combine to whoever hauls it); "edge" (it stands
at the edge of the field and takes over from the others); mowing (features/mowing.feature): "mow", "rake" (the mown grass
into swaths); nil: it is of no use for this work.

Order.new({ field, work ("chop", "thresh", "mow") })
order:add(rig) -> is it new in it; order:remove(id) -> was it in it
order:roleOf(id); order:wouldDo(rig) -> the role it would have if it was put in
order:setWork(work)                  only before it has started
order:start() -> true, or false, why ("noHarvester"; mowing: "noMower", with neither a mower nor a rake. Whether a rake
                alone will do depends on the field: order.Desk says so); order.state: "ready", "running"
order:stop()                         as it was before it started: nobody is paused any more
order:pause(id) -> true, or false, why ("notInOrder", "notRunning", "notThisRole": only those that haul, so far)
order:replaceNow(id) -> true, or false: it is not paused, or replaced already
order:goOn(id) -> "asBefore" (it goes on where it was), "next" (its place is taken: the next one in the queue), nil: not paused
order:keep(id)                       whoever drives could not have it replaced: it keeps its place, paused; time does not replace
                                     it again, order:replaceNow does try again
order:isPaused(id), order:isReplaced(id), order:isKept(id)
order:update(dt) -> the ids whose place somebody else is to take from now on (each once)
]]
local Order = {}
Order.__index = Order
Order.DEFAULTS = {
    replacedAfter = 30,         -- s a paused one keeps its place
}

--- what each kind of rig does in each work
local ROLES = {
    chop = { chopper = "harvest", loaderWagon = "haul", tipper = "haul" },
    thresh = { combine = "harvest", augerWagon = "transfer", tipper = "haul", hopper = "haul" },
    mow = { mower = "mow", rake = "rake" },
}

function Order.new(q)
    assert(ROLES[q.work], "unknown work: " .. tostring(q.work))
    return setmetatable({ D = setmetatable(q.opts or {}, { __index = Order.DEFAULTS }), field = q.field, work = q.work, rigs = {},
                          state = "ready", pauses = {} }, Order)
end

local function indexOf(self, id)
    for n, rig in ipairs(self.rigs) do if rig.id == id then return n end end
end

function Order:add(rig)
    if indexOf(self, rig.id) then return false end
    self.rigs[#self.rigs + 1] = rig
    return true
end

function Order:remove(id)
    local n = indexOf(self, id)
    if not n then return false end
    table.remove(self.rigs, n)
    self.pauses[id] = nil
    return true
end

--- the role of `rig` among `rigs` (it is one of them). Of several auger wagons the biggest one stands at the edge
local function roleAmong(work, rigs, rig)
    local role = ROLES[work][rig.kind]
    if role ~= "transfer" then return role end
    local biggest, count = nil, 0
    for _, r in ipairs(rigs) do
        if ROLES[work][r.kind] == "transfer" then
            count = count + 1
            if not biggest or (r.capacity or 0) > (biggest.capacity or 0) then biggest = r end
        end
    end
    return count > 1 and biggest == rig and "edge" or role
end

function Order:roleOf(id)
    local n = indexOf(self, id)
    return n and roleAmong(self.work, self.rigs, self.rigs[n]) or nil
end

function Order:wouldDo(rig)
    if indexOf(self, rig.id) then return self:roleOf(rig.id) end
    local with = { rig }
    for _, r in ipairs(self.rigs) do with[#with + 1] = r end
    return roleAmong(self.work, with, rig)
end

function Order:setWork(work)
    assert(ROLES[work], "unknown work: " .. tostring(work))
    if self.state == "ready" then self.work = work end
end

function Order:stop()
    self.state, self.pauses = "ready", {}
end

--- the roles without which the work cannot begin
local STARTS = { chop = { harvest = true }, thresh = { harvest = true }, mow = { mow = true, rake = true } }

function Order:start()
    for _, rig in ipairs(self.rigs) do
        if STARTS[self.work][self:roleOf(rig.id)] then
            self.state = "running"
            return true
        end
    end
    return false, self.work == "mow" and "noMower" or "noHarvester"
end

function Order:pause(id)
    if not indexOf(self, id) then return false, "notInOrder" end
    if self.state ~= "running" then return false, "notRunning" end
    if self:roleOf(id) ~= "haul" then return false, "notThisRole" end
    self.pauses[id] = self.pauses[id] or { time = 0, replaced = false, said = false }
    return true
end

function Order:replaceNow(id)
    local p = self.pauses[id]
    if not p or p.replaced then return false end
    p.replaced = true
    return true
end

function Order:goOn(id)
    local p = self.pauses[id]
    if not p then return nil end
    self.pauses[id] = nil
    return p.replaced and "next" or "asBefore"
end

function Order:keep(id)
    local p = self.pauses[id]
    if p then p.replaced, p.said, p.kept = false, false, true end
end

function Order:isKept(id) return self.pauses[id] ~= nil and self.pauses[id].kept == true end
function Order:isPaused(id) return self.pauses[id] ~= nil end
function Order:isReplaced(id) return self.pauses[id] ~= nil and self.pauses[id].replaced end

function Order:update(dt)
    local out = {}
    for _, rig in ipairs(self.rigs) do
        local p = self.pauses[rig.id]
        if p then
            p.time = p.time + dt
            if p.time >= self.D.replacedAfter and not p.kept then p.replaced = true end
            if p.replaced and not p.said then
                p.said = true
                out[#out + 1] = rig.id
            end
        end
    end
    return out
end

return Order
