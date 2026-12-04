--[[
FS25_Lotse - UnloaderCoordinator
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Decides which unloader serves a forage harvester and when the next one is called.
  * The active unloader drives beside the pipe.
  * The replacement is the empty unloader with the shortest time to arrive (not the nearest by air line),
    called just early enough to arrive when the active one is full.
  * When the active one is full it leaves; an arrived replacement takes over without a gap.
  * Only when nobody can take the crop the harvester has to wait.
Behaviour: features/abfahrer_wechsel.feature, tests/test_unloader_coordinator.lua.
]]

UnloaderCoordinator = {}
UnloaderCoordinator.__index = UnloaderCoordinator

UnloaderCoordinator.DEFAULTS = {
    emptyFill = 0.05,          -- an unloader at or below this fill level counts as empty
    fullFill = 0.98,           -- at or above this the active unloader leaves
    callBuffer = 5.0,          -- s, call the replacement this much earlier than strictly needed
    fallbackCallFill = 0.7,    -- without a known fill rate: call the replacement at this fill level
}

function UnloaderCoordinator.new(params)
    local self = setmetatable({}, UnloaderCoordinator)
    self.p = {}
    for k, v in pairs(UnloaderCoordinator.DEFAULTS) do
        self.p[k] = (params and params[k] ~= nil) and params[k] or v
    end
    self.activeId = nil
    self.nextId = nil
    self.leaving = {}
    return self
end

local function etaOf(u)
    return u.eta or math.huge
end

--- the empty, unassigned unloader that arrives first
function UnloaderCoordinator:_bestAvailable(byId, list)
    local best
    for _, u in ipairs(list) do
        local free = u.id ~= self.activeId and u.id ~= self.nextId and not self.leaving[u.id]
        if free and u.fill <= self.p.emptyFill and (best == nil or etaOf(u) < etaOf(best)) then
            best = u
        end
    end
    return best
end

function UnloaderCoordinator:_isReplacementDue(harvester, active, candidate)
    local rate = harvester.fillRate or 0
    if rate <= 0 then
        return active.fill >= self.p.fallbackCallFill
    end
    local secondsToFull = (1 - active.fill) * active.capacity / rate
    return secondsToFull <= etaOf(candidate) + self.p.callBuffer
end

---@param harvester table fillRate
---@param unloaders table array of { id, fill, capacity, eta, inPosition }
---@return table roles (id -> role), harvesterMustWait
function UnloaderCoordinator:update(harvester, unloaders)
    local byId = {}
    for _, u in ipairs(unloaders) do
        byId[u.id] = u
    end
    -- forget unloaders that are gone
    if self.activeId and not byId[self.activeId] then
        self.activeId = nil
    end
    if self.nextId and not byId[self.nextId] then
        self.nextId = nil
    end
    for id in pairs(self.leaving) do
        if not byId[id] or byId[id].fill <= self.p.emptyFill then
            self.leaving[id] = nil      -- gone, or unloaded and available again
        end
    end

    -- full: leave, and let an arrived replacement take over
    local active = self.activeId and byId[self.activeId]
    if active and active.fill >= self.p.fullFill then
        self.leaving[active.id] = true
        self.activeId = nil
    end
    if not self.activeId and self.nextId and byId[self.nextId].inPosition then
        self.activeId, self.nextId = self.nextId, nil
    end
    -- nobody active and nobody on the way: take the fastest empty one
    if not self.activeId and not self.nextId then
        local best = self:_bestAvailable(byId, unloaders)
        if best then
            self.activeId = best.id
        end
    end
    -- call the replacement in time
    active = self.activeId and byId[self.activeId]
    if active and not self.nextId then
        local candidate = self:_bestAvailable(byId, unloaders)
        if candidate and self:_isReplacementDue(harvester, active, candidate) then
            self.nextId = candidate.id
        end
    end

    local roles = {}
    for _, u in ipairs(unloaders) do
        if u.id == self.activeId then
            roles[u.id] = "active"
        elseif u.id == self.nextId then
            roles[u.id] = u.inPosition and "standby" or "approaching"
        elseif self.leaving[u.id] then
            roles[u.id] = "leaving"
        else
            roles[u.id] = "idle"
        end
    end
    return { roles = roles, harvesterMustWait = self.activeId == nil }
end
