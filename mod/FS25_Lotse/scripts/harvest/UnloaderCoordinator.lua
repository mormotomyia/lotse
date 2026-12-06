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
    callBuffer = 1.2,          -- the replacement is called when the active one lasts no longer than this times its way
    maxQueue = 3,              -- at most this many called besides the active one (the first approaches, the others
                               -- are "reserved": they wait near the chopper)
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
    self.queue = {}             -- called, in the order they take over; nextId = queue[1]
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
        local free = u.id ~= self.activeId and not self:isQueued(u.id) and not self.leaving[u.id]
        if free and u.fill <= self.p.emptyFill and (best == nil or etaOf(u) < etaOf(best)) then
            best = u
        end
    end
    return best
end

function UnloaderCoordinator:isQueued(id)
    for _, q in ipairs(self.queue) do
        if q == id then
            return true
        end
    end
    return false
end

--- seconds until the next one to be called (after the active one and the queue) is needed: the active one lasts
--- until full at the measured rate, every queued one a whole load more; nil without an active one or a rate
function UnloaderCoordinator:secondsUntilNeeded(harvester, byId)
    local active = self.activeId and byId[self.activeId]
    local rate = harvester.fillRate or 0
    if active == nil or rate <= 0 then
        return nil
    end
    local lasts = (1 - active.fill) * active.capacity / rate
    for _, id in ipairs(self.queue) do
        lasts = lasts + (byId[id] and byId[id].capacity or active.capacity) / rate
    end
    return lasts
end

--- is the k-th of the queue (k = #queue + 1) due? The active one lasts until full at the measured rate, every one
--- queued before k a whole load more; k needs its way and settling in, with callBuffer on that
function UnloaderCoordinator:_isReplacementDue(harvester, active, candidate, byId)
    local p = self.p
    local k = #self.queue + 1
    if k == 1 and p.callAtFill and active.fill >= p.callAtFill then
        return true
    end
    local rate = harvester.fillRate or 0
    if rate <= 0 then
        return k == 1 and active.fill >= p.fallbackCallFill
    end
    return self:secondsUntilNeeded(harvester, byId) <= p.callBuffer * (etaOf(candidate) + (candidate.prepTime or p.prepTime))
end

function UnloaderCoordinator:_callReplacementIfDue(harvester, byId, list)
    local active = self.activeId and byId[self.activeId]
    while active and #self.queue < self.p.maxQueue do
        local candidate = self:_bestAvailable(list)
        if candidate and self:_isReplacementDue(harvester, active, candidate, byId) then
            table.insert(self.queue, candidate.id)
        else
            break
        end
    end
    self.nextId = self.queue[1]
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
    for i = #self.queue, 1, -1 do
        if not byId[self.queue[i]] then
            table.remove(self.queue, i)
        end
    end
    self.nextId = self.queue[1]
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
    -- nobody at the pipe: the first called is needed now (it may take a long way; the chopper waits for it)
    if not self.activeId and self.queue[1] then
        self.activeId = table.remove(self.queue, 1)
        self.nextId = self.queue[1]
        self.arriving = not byId[self.activeId].inPosition
    end
    if self.arriving and self.activeId and byId[self.activeId] and byId[self.activeId].inPosition then
        self.arriving = false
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
        elseif self:isQueued(u.id) then
            roles[u.id] = "reserved"
        elseif self.leaving[u.id] then
            roles[u.id] = "leaving"
        else
            roles[u.id] = "idle"
        end
    end
    -- slow down from handoverFill to full; a replacement in reach would already have taken over
    local speed = 0
    active = self.activeId and byId[self.activeId]
    if active and not self.arriving then
        speed = math.max(0, math.min(1, (1 - active.fill) / (1 - p.handoverFill)))
    end
    return { roles = roles, harvesterSpeedFactor = speed, harvesterMustWait = speed == 0 }
end
