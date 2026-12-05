--[[
FS25_Lotse - FieldLogistics
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One pool of unloaders for several choppers on one field.
  * Dispatcher: every chopper has its own UnloaderCoordinator (active unloader, replacement called by ETA,
    standby, handover at 98 %, slowing down and waiting). FieldLogistics makes the assignment exclusive:
    a chopper's coordinator only sees the unloaders it has claimed (active, next) and the free pool.
    The more urgent chopper (less time until its active unloader reaches its reserve) chooses first,
    so it gets the best unloader and the others take the next best. A chopper without any unloader is the
    most urgent, and every chopper gets an active unloader before any chopper gets a second one.
  * Waiting spots: unloaders that are not needed wait in the strip between the field edge and the road,
    parallel to the edge, apart from each other and close to where the next call is expected.
  * Prediction: which chopper calls next, when, and where it will be met (input for the waiting spot).
eta functions are called up to twice per chopper and unloader in every update: keep them cheap (cache routes).
Pure logic, no engine calls.
Behaviour: features/field_logistics.feature, tests/test_field_logistics.lua.
]]

FieldLogistics = {}
FieldLogistics.__index = FieldLogistics

FieldLogistics.DEFAULTS = {
    emptyFill = 0.05,                -- an unloader at or below this fill level counts as empty
    waitForActiveInPosition = true,  -- the chopper waits while its active unloader reports inPosition == false
    fullFill = 0.999,                -- counts as full (1): slowing down in proportion to the free room, the fill
                                     -- would only approach 100 % exponentially and the chopper would crawl
    -- every other parameter goes to the UnloaderCoordinator of each chopper (handoverFill, reserve, ...)
}

function FieldLogistics.new(params)
    local self = setmetatable({}, FieldLogistics)
    self.p = {}
    for k, v in pairs(UnloaderCoordinator.DEFAULTS) do
        self.p[k] = v
    end
    for k, v in pairs(FieldLogistics.DEFAULTS) do
        self.p[k] = v
    end
    for k, v in pairs(params or {}) do
        self.p[k] = v
    end
    self.coordinators = {}   -- chopperId -> UnloaderCoordinator
    self.leavingFrom = {}    -- unloaderId -> chopperId it left (full, or its chopper finished)
    return self
end

--- a value per chopper: a number/boolean, a table value[chopperId] or a function value(chopperId)
local function valueFor(v, chopperId)
    if type(v) == "function" then
        return v(chopperId)
    elseif type(v) == "table" then
        return v[chopperId]
    end
    return v
end

--- inPosition of an unloader for a chopper. A plain boolean refers to the chopper the unloader is claimed by.
local function inPositionFor(u, chopperId, claimed)
    local v = u.inPosition
    if type(v) == "function" or type(v) == "table" then
        return valueFor(v, chopperId)
    end
    if claimed then
        return v
    end
    return false
end

--- seconds until the active unloader reaches its reserve if the yield doubles (as UnloaderCoordinator)
local function secondsToReserve(p, chopper, active)
    local rate = chopper.fillRate or 0
    if rate <= 0 then
        return math.huge
    end
    return ((1 - p.reserve) - active.fill) * active.capacity / (rate * p.yieldSafetyFactor)
end

--- empty, and not busy according to the caller (available == nil: decided by the fill level alone)
function FieldLogistics:_isEmptyAndFree(u)
    return u.fill <= self.p.emptyFill and u.available ~= false
end

function FieldLogistics:_release(chopperId, coord, byId)
    local active = coord.activeId and byId[coord.activeId]
    if active and active.fill > self.p.emptyFill then
        self.leavingFrom[active.id] = chopperId    -- partly loaded: off to the silo
    end
end

--- choppers sorted by urgency: without active unloader first, then by seconds to the reserve, then input order
function FieldLogistics:_byUrgency(choppers, byId)
    local entries = {}
    for i, c in ipairs(choppers) do
        local coord = self.coordinators[c.id]
        local active = coord.activeId and byId[coord.activeId]
        entries[i] = { c = c, i = i, hasActive = active ~= nil, s = active and secondsToReserve(self.p, c, active) or 0 }
    end
    table.sort(entries, function(x, y)
        if x.hasActive ~= y.hasActive then
            return not x.hasActive
        end
        if x.s ~= y.s then
            return x.s < y.s
        end
        return x.i < y.i
    end)
    local order = {}
    for i, e in ipairs(entries) do
        order[i] = e.c
    end
    return order
end

--- runs the coordinator of one chopper on its own unloaders plus the free pool (or only the best of the pool)
function FieldLogistics:_runCoordinator(c, unloaders, claimedBy, onlyBestOfPool)
    local coord = self.coordinators[c.id]
    local views, best = {}, nil
    for _, u in ipairs(unloaders) do
        local claimed = claimedBy[u.id] == c.id
        local free = claimedBy[u.id] == nil and not self.leavingFrom[u.id] and self:_isEmptyAndFree(u)
        if claimed or free then
            local view = {
                id = u.id, fill = u.fill >= self.p.fullFill and 1 or u.fill, capacity = u.capacity, prepTime = u.prepTime,
                eta = valueFor(u.eta, c.id), inPosition = inPositionFor(u, c.id, claimed),
            }
            if claimed or not onlyBestOfPool then
                table.insert(views, view)
            elseif best == nil or (view.eta or math.huge) < (best.eta or math.huge) then
                best = view
            end
        end
    end
    if best then
        table.insert(views, best)
    end
    local out = coord:update(c, views)
    for id, owner in pairs(claimedBy) do
        if owner == c.id then
            claimedBy[id] = nil
        end
    end
    if coord.activeId then
        claimedBy[coord.activeId] = c.id
    end
    if coord.nextId then
        claimedBy[coord.nextId] = c.id
    end
    for id, role in pairs(out.roles) do
        if role == "leaving" then
            self.leavingFrom[id] = c.id
        end
    end
    return out
end

---@param choppers table array of { id, fillRate (l/s), finished, x, z, dirX, dirZ, speed }
---@param unloaders table array of { id, fill (0..1), capacity (l), available, eta, inPosition, prepTime }
---@return table { choppers = id -> { activeId, nextId, speedFactor, mustWait, secondsToReserve, finished },
---               unloaders = id -> { role, chopperId } }
function FieldLogistics:update(choppers, unloaders)
    local p = self.p
    local byId = {}
    for _, u in ipairs(unloaders) do
        byId[u.id] = u
    end
    local working = {}
    local present = {}
    for _, c in ipairs(choppers) do
        present[c.id] = c
        if not c.finished then
            table.insert(working, c)
        end
    end
    -- finished or vanished choppers release their unloaders
    for id, coord in pairs(self.coordinators) do
        if not present[id] or present[id].finished then
            self:_release(id, coord, byId)
            self.coordinators[id] = nil
        end
    end
    for id in pairs(self.leavingFrom) do
        if not byId[id] or self:_isEmptyAndFree(byId[id]) then
            self.leavingFrom[id] = nil      -- gone, or unloaded and back in the pool
        end
    end
    local claimedBy = {}
    for _, c in ipairs(working) do
        local coord = self.coordinators[c.id]
        if not coord then
            coord = UnloaderCoordinator.new(p)
            self.coordinators[c.id] = coord
        end
        for _, id in ipairs({ coord.activeId or false, coord.nextId or false }) do
            if id and byId[id] then
                claimedBy[id] = c.id
            end
        end
    end

    -- 1. choppers without any unloader take the best one of the pool, most urgent first
    for _, c in ipairs(self:_byUrgency(working, byId)) do
        local coord = self.coordinators[c.id]
        local hasActive = coord.activeId and byId[coord.activeId]
        local hasNext = coord.nextId and byId[coord.nextId]
        if not hasActive and not hasNext then
            self:_runCoordinator(c, unloaders, claimedBy, true)
        end
    end
    -- 2. everybody: handover, replacements, speed; most urgent first
    local outs = {}
    for _, c in ipairs(self:_byUrgency(working, byId)) do
        outs[c.id] = self:_runCoordinator(c, unloaders, claimedBy, false)
    end

    local result = { choppers = {}, unloaders = {} }
    for _, c in ipairs(choppers) do
        if c.finished then
            result.choppers[c.id] = { speedFactor = 1, mustWait = false, finished = true }
        else
            local coord = self.coordinators[c.id]
            local active = coord.activeId and byId[coord.activeId]
            local speed = outs[c.id].harvesterSpeedFactor
            if active and p.waitForActiveInPosition and inPositionFor(active, c.id, true) == false then
                speed = 0
            end
            result.choppers[c.id] = {
                activeId = coord.activeId, nextId = coord.nextId,
                speedFactor = speed, mustWait = speed == 0, finished = false,
                secondsToReserve = active and secondsToReserve(p, c, active) or 0,
            }
        end
    end
    for _, u in ipairs(unloaders) do
        local owner = claimedBy[u.id]
        local role, chopperId = "idle", nil
        if owner then
            local coord = self.coordinators[owner]
            chopperId = owner
            if coord.activeId == u.id then
                role = "active"
            else
                role = inPositionFor(u, owner, true) and "standby" or "approaching"
            end
        elseif self.leavingFrom[u.id] then
            role, chopperId = "leaving", self.leavingFrom[u.id]
        end
        result.unloaders[u.id] = { role = role, chopperId = chopperId }
    end
    return result
end

---------------------------------------------------------------------------
-- waiting spots
---------------------------------------------------------------------------
FieldLogistics.WAITING_DEFAULTS = {
    stripWidth = 5,     -- m between the field edge and the road; the spot is in its middle
    minSpacing = 15,    -- m between waiting unloaders
}

local function signedArea(poly)
    local a = 0
    for i = 1, #poly do
        local p, q = poly[i], poly[i % #poly + 1]
        a = a + p.x * q.z - q.x * p.z
    end
    return a / 2
end

--- t range of the line a + t * u (u unit) inside the open disk around c with radius r, or nil
local function lineDisk(ax, az, ux, uz, cx, cz, r)
    local dx, dz = cx - ax, cz - az
    local tc = dx * ux + dz * uz
    local h2 = dx * dx + dz * dz - tc * tc
    if h2 >= r * r then
        return nil
    end
    local w = math.sqrt(r * r - h2)
    return tc - w, tc + w
end

--- clips the open t range (lo, hi) to lower < f0 + f1 * t < upper; nil if empty
local function clipLinear(lo, hi, f0, f1, lower, upper)
    if lo == nil then
        return nil
    end
    if math.abs(f1) < 1e-12 then
        if f0 > lower and f0 < upper then
            return lo, hi
        end
        return nil
    end
    local t1, t2 = (lower - f0) / f1, (upper - f0) / f1
    if t1 > t2 then
        t1, t2 = t2, t1
    end
    lo, hi = math.max(lo, t1), math.min(hi, t2)
    if lo >= hi then
        return nil
    end
    return lo, hi
end

--- t range of the line a + t * u (u unit) closer than r to the segment s-e, or nil (a capsule is convex: one range)
local function lineCapsule(ax, az, ux, uz, s, e, r)
    local lo, hi
    local function add(t1, t2)
        if t1 then
            lo, hi = math.min(lo or t1, t1), math.max(hi or t2, t2)
        end
    end
    add(lineDisk(ax, az, ux, uz, s.x, s.z, r))
    add(lineDisk(ax, az, ux, uz, e.x, e.z, r))
    local ex, ez = e.x - s.x, e.z - s.z
    local len = math.sqrt(ex * ex + ez * ez)
    if len > 1e-9 then
        local vx, vz = ex / len, ez / len
        local rx, rz = ax - s.x, az - s.z
        -- across the segment: |v x (p - s)| < r, along it: 0 < v . (p - s) < len
        local t1, t2 = clipLinear(-math.huge, math.huge, vx * rz - vz * rx, vx * uz - vz * ux, -r, r)
        add(clipLinear(t1, t2, vx * rx + vz * rz, vx * ux + vz * uz, 0, len))
    end
    return lo, hi
end

--- The free stretches [lo, hi] of 0..len after removing the open ranges in `excluded`
local function freeStretches(len, excluded)
    table.sort(excluded, function(a, b) return a[1] < b[1] end)
    local free, cur = {}, 0
    for _, r in ipairs(excluded) do
        if r[1] >= cur and cur <= len then
            table.insert(free, { cur, math.min(r[1], len) })
        end
        cur = math.max(cur, r[2])
    end
    if cur <= len then
        table.insert(free, { cur, len })
    end
    return free
end

--- Where an unloader that is not needed waits: in the middle of the strip between the field edge and the road,
--- parallel to the edge, at least minSpacing from every taken spot, as close as possible to the preferred point.
--- The spot keeps stripWidth / 2 from every edge of the field, also in inner corners; at outer corners it stays
--- beside one of the two edges. Cost: O(edges * (edges + taken)), meant for one call per unloader that goes waiting.
---@param params table boundary (field polygon { { x, z }, ... }, either orientation, no holes),
---                    preferred { x, z }, taken (array of { x, z }, optional), stripWidth, minSpacing (optional)
---@return table|nil { x, z, yaw, distance } yaw faces along the edge towards the preferred point; nil if no room
function FieldLogistics.waitingSpot(params)
    local stripWidth = params.stripWidth or FieldLogistics.WAITING_DEFAULTS.stripWidth
    local minSpacing = params.minSpacing or FieldLogistics.WAITING_DEFAULTS.minSpacing
    local taken = params.taken or {}
    local px, pz = params.preferred.x, params.preferred.z
    local poly = params.boundary
    if signedArea(poly) < 0 then
        local r = {}
        for i = #poly, 1, -1 do
            table.insert(r, poly[i])
        end
        poly = r
    end
    local d = stripWidth / 2
    local n = #poly
    local best
    for i = 1, n do
        local s, e = poly[i], poly[i % n + 1]
        local ex, ez = e.x - s.x, e.z - s.z
        local len = math.sqrt(ex * ex + ez * ez)
        if len > 1e-9 then
            local ux, uz = ex / len, ez / len
            -- counter-clockwise: the outside is on the right of the edge
            local ax, az = s.x + uz * d, s.z - ux * d
            local excluded = {}
            for j = 1, n do
                if j ~= i then
                    local lo, hi = lineCapsule(ax, az, ux, uz, poly[j], poly[j % n + 1], d - 1e-9)
                    if lo then
                        table.insert(excluded, { lo, hi })
                    end
                end
            end
            for _, t in ipairs(taken) do
                local lo, hi = lineDisk(ax, az, ux, uz, t.x, t.z, minSpacing)
                if lo then
                    table.insert(excluded, { lo, hi })
                end
            end
            local tp = (px - ax) * ux + (pz - az) * uz
            for _, f in ipairs(freeStretches(len, excluded)) do
                local t = math.max(f[1], math.min(f[2], tp))
                local x, z = ax + ux * t, az + uz * t
                local dist = math.sqrt((x - px) ^ 2 + (z - pz) ^ 2)
                if best == nil or dist < best.distance - 1e-9 then
                    local dir = (tp < t - 1e-9) and -1 or 1
                    best = { x = x, z = z, yaw = math.atan2(dir * ux, dir * uz), distance = dist }
                end
            end
        end
    end
    return best
end

---------------------------------------------------------------------------
-- who calls next, and where
---------------------------------------------------------------------------
FieldLogistics.PREDICTION_DEFAULTS = {
    eta = 30,           -- s, assumed time of a waiting unloader to reach the chopper
}

--- When will each working chopper call its next unloader, and where will that unloader meet it?
--- The call follows the rules of UnloaderCoordinator (yield safety factor, reserve, callAtFill), the active and
--- next unloader are the ones of the last update. With a replacement already on its way, the call after that
--- counts: handover at handoverFill at the measured rate, then the replacement fills from empty.
--- The meeting point is the chopper position + heading * speed * (time + eta). Limits: straight-line
--- extrapolation (no turns at the headland, no lands), constant speed and fill rate, no waiting of the chopper.
---@param choppers table as for update; dirX, dirZ (unit heading) and speed (m/s) are optional
---@param unloaders table as for update (only fill and capacity are used)
---@param opts table|nil eta (s, default PREDICTION_DEFAULTS.eta), prepTime (s, default params.prepTime)
---@return table array of { chopperId, time (s until the call), meetTime (time + eta), x, z }, soonest first;
---              unknown fill rate: time = math.huge
function FieldLogistics:predictCalls(choppers, unloaders, opts)
    local p = self.p
    opts = opts or {}
    local eta = opts.eta or FieldLogistics.PREDICTION_DEFAULTS.eta
    local prepTime = opts.prepTime or p.prepTime
    local byId = {}
    for _, u in ipairs(unloaders) do
        byId[u.id] = u
    end
    local calls = {}
    for i, c in ipairs(choppers) do
        if not c.finished then
            local coord = self.coordinators[c.id]
            local active = coord and coord.activeId and byId[coord.activeId]
            local nextU = coord and coord.nextId and byId[coord.nextId]
            local rate = c.fillRate or 0
            local time = 0
            if active and rate <= 0 then
                time = math.huge
            elseif active then
                local fill, capacity, offset = active.fill, active.capacity, 0
                if nextU then
                    offset = math.max(0, (p.handoverFill - fill) * capacity / rate)
                    fill, capacity = 0, nextU.capacity
                end
                time = ((1 - p.reserve) - fill) * capacity / (rate * p.yieldSafetyFactor) - eta - prepTime
                if p.callAtFill then
                    time = math.min(time, (p.callAtFill - fill) * capacity / rate)
                end
                time = offset + math.max(0, time)
            end
            local meetTime = time + eta
            local travel = (c.speed or 0) * (meetTime < math.huge and meetTime or 0)
            table.insert(calls, {
                chopperId = c.id, time = time, meetTime = meetTime, i = i,
                x = c.x + (c.dirX or 0) * travel, z = c.z + (c.dirZ or 0) * travel,
            })
        end
    end
    table.sort(calls, function(a, b)
        if a.time ~= b.time then
            return a.time < b.time
        end
        return a.i < b.i
    end)
    for _, call in ipairs(calls) do
        call.i = nil
    end
    return calls
end

--- the first of predictCalls, or nil if no chopper is working
function FieldLogistics:nextCaller(choppers, unloaders, opts)
    return self:predictCalls(choppers, unloaders, opts)[1]
end
