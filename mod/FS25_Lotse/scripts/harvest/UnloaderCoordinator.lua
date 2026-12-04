--[[
FS25_Lotse - UnloaderCoordinator
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Decides which unloader serves a forage harvester and when the next one is called.
  * The active unloader drives beside the pipe.
  * The replacement is the empty unloader with the shortest time to arrive (not the nearest by air line).
    It is called at the latest at a set fill level (callAtFill), or earlier if the yield could double
    and the active one would reach its reserve before the replacement has arrived and settled in.
  * An arrived replacement waits behind the harvester (standby) and takes over as soon as the active one
    reaches handoverFill. Without a replacement in reach the active one stays until it is full.
  * Without a replacement in reach the harvester slows down from handoverFill to full and stops when
    nobody can take the crop.
The fill rate comes from FillRateEstimator. Pure logic, no engine calls.
Behaviour: features/unloader_handover.feature, tests/test_unloader_coordinator.lua.
]]

UnloaderCoordinator = {}
UnloaderCoordinator.__index = UnloaderCoordinator

UnloaderCoordinator.DEFAULTS = {
    emptyFill = 0.05,          -- an unloader at or below this fill level counts as empty
    handoverFill = 0.98,       -- from here the active unloader hands over to a replacement in reach
    reserve = 0.10,            -- the replacement should be there while this much room is left
    yieldSafetyFactor = 2,     -- the yield may suddenly be this much higher than measured
    prepTime = 10.0,           -- s, for the replacement to catch up and settle in (per unloader: u.prepTime)
    fallbackCallFill = 0.7,    -- without a known fill rate: call the replacement at this fill level
    callAtFill = nil,          -- call the replacement at the latest at this fill level (nil = off, 0 = always)
}

function UnloaderCoordinator.new(params)
    local self = setmetatable({}, UnloaderCoordinator)
    self.p = {}
    for k, v in pairs(UnloaderCoordinator.DEFAULTS) do
        self.p[k] = v
    end
    for k, v in pairs(params or {}) do
        self.p[k] = v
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
function UnloaderCoordinator:_bestAvailable(list)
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
    local p = self.p
    if p.callAtFill and active.fill >= p.callAtFill then
        return true
    end
    local rate = harvester.fillRate or 0
    if rate <= 0 then
        return active.fill >= p.fallbackCallFill
    end
    local secondsToReserve = ((1 - p.reserve) - active.fill) * active.capacity / (rate * p.yieldSafetyFactor)
    return secondsToReserve <= etaOf(candidate) + (candidate.prepTime or p.prepTime)
end

function UnloaderCoordinator:_callReplacementIfDue(harvester, byId, list)
    local active = self.activeId and byId[self.activeId]
    if active and not self.nextId then
        local candidate = self:_bestAvailable(list)
        if candidate and self:_isReplacementDue(harvester, active, candidate) then
            self.nextId = candidate.id
        end
    end
end

---@param harvester table fillRate
---@param unloaders table array of { id, fill, capacity, eta, inPosition, prepTime }
---@return table { roles = (id -> role), harvesterSpeedFactor = 0..1, harvesterMustWait }
function UnloaderCoordinator:update(harvester, unloaders)
    local p = self.p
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
        if not byId[id] or byId[id].fill <= p.emptyFill then
            self.leaving[id] = nil      -- gone, or unloaded and available again
        end
    end

    self:_callReplacementIfDue(harvester, byId, unloaders)
    -- hand over to a replacement in reach, or stay until full
    local active = self.activeId and byId[self.activeId]
    local nextInPosition = self.nextId and byId[self.nextId].inPosition
    if active and ((nextInPosition and active.fill >= p.handoverFill) or active.fill >= 1) then
        self.leaving[active.id] = true
        self.activeId = nil
    end
    if not self.activeId and nextInPosition then
        self.activeId, self.nextId = self.nextId, nil
    end
    -- nobody active and nobody on the way: take the fastest empty one
    if not self.activeId and not self.nextId then
        local best = self:_bestAvailable(unloaders)
        if best then
            self.activeId = best.id
        end
    end
    self:_callReplacementIfDue(harvester, byId, unloaders)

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
    -- slow down from handoverFill to full; a replacement in reach would already have taken over
    local speed = 0
    active = self.activeId and byId[self.activeId]
    if active then
        speed = math.max(0, math.min(1, (1 - active.fill) / (1 - p.handoverFill)))
    end
    return { roles = roles, harvesterSpeedFactor = speed, harvesterMustWait = speed == 0 }
end
