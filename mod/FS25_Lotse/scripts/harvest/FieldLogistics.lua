--[[
FS25_Lotse - FieldLogistics
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One pool of unloaders for several choppers on one field.
  * Dispatcher: every chopper has its own UnloaderCoordinator (active unloader, replacement called by ETA,
    standby, handover at 98 %, slowing down and waiting). FieldLogistics makes the assignment exclusive:
    a chopper's coordinator only sees the unloaders it has claimed (active, next) and the free pool.
    The more urgent chopper (less time until its active unloader reaches its reserve) chooses first.
    A chopper without any unloader is the most urgent, and every chopper gets an active unloader before any
    chopper gets a second one.
  * Choosing from the pool without all-pairs work (decided by the user): only ready unloaders (empty and free:
    waiting, on the way to a waiting spot, just unloaded) are candidates; nothing is computed for the others. The
    candidates are looked at in a cheap order (straight line to the chopper); the first one that arrives in time
    (eta + prepTime within the time to the reserve) is taken. If none does, the 37 % rule: the first 37 % are only
    looked at, then the next one better than all of them is taken, else the best seen. The choice is kept until it
    is called (or no longer ready); its eta is estimated again only every etaRefreshUpdates. Real estimates (eta
    functions) are limited to etaBudget per update for all choppers; a choice may take a few updates.
  * Waiting spots: unloaders that are not needed wait in the strip between the field edge and the road
    (waitingSpot) or, once the headland has been harvested, on the headland a few metres inside the edge, so the
    strip and the outer part of the headland stay free for the others (headlandWaitingSpot); parallel to the
    edge, apart from each other and close to where the next call is expected.
  * Prediction: which chopper calls next, when, and where it will be met (input for the waiting spot).
eta functions are called at most etaBudget times per update.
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
    etaBudget = 2,                   -- eta functions (real estimates) evaluated per update, for all choppers
    choiceShare = 0.37,              -- the 37 % rule: this share of the candidates is only looked at
    etaRefreshUpdates = 100,         -- the eta of a kept choice is estimated again after this many updates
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
    self.choices = {}        -- chopperId -> { id, eta, at } the pool unloader it would take next
    self.selections = {}     -- chopperId -> the choice in progress (37 % rule over several updates)
    self.updates, self.budget = 0, 0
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

--- the eta of u for chopper cid; a function counts against the budget of this update (nil: no budget left)
function FieldLogistics:_eta(u, cid)
    if type(u.eta) == "function" then
        if self.budget <= 0 then
            return nil
        end
        self.budget = self.budget - 1
        return u.eta(cid)
    end
    return valueFor(u.eta, cid)
end

--- seconds the chopper has until its active unloader reaches its reserve (0 without an active one)
function FieldLogistics:_timeToReserve(c, byId)
    local coord = self.coordinators[c.id]
    local active = coord.activeId and byId[coord.activeId]
    return active and secondsToReserve(self.p, c, active) or 0
end

--- The pool unloader chopper c would take next (see the header), or nil while it is still choosing.
--- ready: id -> unloader that is empty, free and not chosen by a more urgent chopper.
function FieldLogistics:_choose(c, ready, byId)
    local p = self.p
    local choice = self.choices[c.id]
    if choice and ready[choice.id] then
        if type(ready[choice.id].eta) == "function" and self.updates - choice.at >= p.etaRefreshUpdates then
            local eta = self:_eta(ready[choice.id], c.id)
            if eta then
                choice.eta, choice.at = eta, self.updates
            end
        end
        return choice
    end
    self.choices[c.id] = nil
    local sel = self.selections[c.id]
    if sel == nil then
        local order = {}
        for id, u in pairs(ready) do
            local d = (u.x and c.x) and ((u.x - c.x) ^ 2 + (u.z - c.z) ^ 2) or 0
            table.insert(order, { id = id, d = d, i = u.index })
        end
        if #order == 0 then
            return nil
        end
        table.sort(order, function(a, b)
            if a.d ~= b.d then return a.d < b.d end
            return a.i < b.i
        end)
        sel = { order = order, next = 1, look = math.ceil(p.choiceShare * #order) }
        self.selections[c.id] = sel
    end
    -- in time: it gets there (and settles in) with callBuffer to spare before it is needed
    local coord = self.coordinators[c.id]
    local inTime = (coord:secondsUntilNeeded(c, byId) or 0) / coord.p.callBuffer
    local function take(id, eta)
        self.selections[c.id] = nil
        self.choices[c.id] = { id = id, eta = eta, at = self.updates }
        return self.choices[c.id]
    end
    while sel.next <= #sel.order do
        local entry = sel.order[sel.next]
        local u = ready[entry.id]
        if u then
            local eta = self:_eta(u, c.id)
            if eta == nil then
                return nil                  -- no budget left: on with it in the next update
            end
            if eta + (u.prepTime or p.prepTime) <= inTime then
                return take(entry.id, eta)  -- arrives in time: good enough
            end
            if sel.next > sel.look and (sel.best == nil or eta < sel.best.eta) then
                return take(entry.id, eta)  -- better than all of the first 37 %
            end
            if sel.best == nil or eta < sel.best.eta then
                sel.best = { id = entry.id, eta = eta }
            end
        end
        sel.next = sel.next + 1
    end
    if sel.best and ready[sel.best.id] then
        return take(sel.best.id, sel.best.eta)
    end
    self.selections[c.id] = nil             -- everybody it looked at is gone: start again
    return nil
end

--- runs the coordinator of one chopper on its own unloaders (no eta needed) plus its choice from the pool
function FieldLogistics:_runCoordinator(c, unloaders, claimedBy, ready, byId)
    local coord = self.coordinators[c.id]
    local views = {}
    for _, u in ipairs(unloaders) do
        if claimedBy[u.id] == c.id then
            table.insert(views, {
                id = u.id, fill = u.fill >= self.p.fullFill and 1 or u.fill, capacity = u.capacity,
                prepTime = u.prepTime, inPosition = inPositionFor(u, c.id, true),
            })
        end
    end
    local needs = not (coord.activeId and byId[coord.activeId] and #coord.queue >= coord.p.maxQueue)
    local choice = needs and self:_choose(c, ready, byId)
    if choice then
        local u = ready[choice.id]
        table.insert(views, { id = u.id, fill = u.fill, capacity = u.capacity, prepTime = u.prepTime,
                              eta = choice.eta, inPosition = inPositionFor(u, c.id, false) })
    end
    local out = coord:update(c, views)
    if choice and (coord.activeId == choice.id or coord:isQueued(choice.id)) then
        self.choices[c.id] = nil            -- called: the choice is used up
    end
    if choice then
        ready[choice.id] = nil              -- the less urgent choppers do not choose it
    end
    for id, owner in pairs(claimedBy) do
        if owner == c.id then
            claimedBy[id] = nil
        end
    end
    if coord.activeId then
        claimedBy[coord.activeId] = c.id
    end
    for _, id in ipairs(coord.queue) do
        claimedBy[id] = c.id
    end
    for id, role in pairs(out.roles) do
        if role == "leaving" then
            self.leavingFrom[id] = c.id
        end
    end
    return out
end

---@param choppers table array of { id, fillRate (l/s), finished, x, z, dirX, dirZ, speed }
---@param unloaders table array of { id, fill (0..1), capacity (l), available, eta, inPosition, prepTime, x, z
---       (optional: where it is, for the order of the candidates) }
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
        for _, id in ipairs({ coord.activeId or false, (table.unpack or unpack)(coord.queue) }) do
            if id and byId[id] then
                claimedBy[id] = c.id
            end
        end
    end

    -- the ready ones: empty, free, not leaving (nothing is computed for any other unloader)
    local ready = {}
    for i, u in ipairs(unloaders) do
        if claimedBy[u.id] == nil and not self.leavingFrom[u.id] and self:_isEmptyAndFree(u) then
            u.index = i
            ready[u.id] = u
        end
    end
    for id in pairs(self.choices) do
        if not present[id] or present[id].finished then
            self.choices[id], self.selections[id] = nil, nil
        end
    end
    self.updates = self.updates + 1
    self.budget = p.etaBudget
    -- 1. choppers without any unloader choose first, most urgent first (everybody gets one before anybody a second)
    for _, c in ipairs(self:_byUrgency(working, byId)) do
        local coord = self.coordinators[c.id]
        if not (coord.activeId and byId[coord.activeId]) and not (coord.nextId and byId[coord.nextId]) then
            self:_runCoordinator(c, unloaders, claimedBy, ready, byId)
        end
    end
    -- 2. everybody, most urgent first: handover, its choice from the pool, replacements, speed
    local outs = {}
    for _, c in ipairs(self:_byUrgency(working, byId)) do
        outs[c.id] = self:_runCoordinator(c, unloaders, claimedBy, ready, byId)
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
            elseif coord.nextId == u.id then
                role = inPositionFor(u, owner, true) and "standby" or "approaching"
            else
                role = "reserved"           -- called further ahead: it waits near its chopper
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

FieldLogistics.HEADLAND_DEFAULTS = {
    inset = 6,          -- m from the field edge into the field: outside it the strip and 4.5 m of headland stay a
                        -- free lane for through traffic (3 m wide unloader)
    minSpacing = 20,    -- m between waiting unloaders: room to drive out of the row and to cross between them
    length = 16,        -- m along the edge that must be harvested around the spot (unloader and trailer)
    sampleStep = 1,     -- m between the checks of the harvested headland along the edge
    depthStep = 2,      -- m between the checks across the headland
}

--- Where an unloader that is not needed waits once the headland has been harvested: on the headland, parallel
--- to the edge, `inset` m inside it, so the strip and the outer part of the headland stay free for the others.
--- Only where the whole headland beside the spot is harvested (depth m deep, length m along the edge, checked
--- with isCleared), not in the corners (cornerClearance from every other edge: the headland turns are there),
--- at least minSpacing from every taken spot and outside every avoid circle (e.g. working choppers), as close as
--- possible to the preferred point. Cost: O(edges * (edges + taken + avoid + edge length / sampleStep * depth /
--- depthStep)) isCleared calls, meant for one call per unloader that goes waiting.
---@param params table boundary (field polygon, either orientation), preferred {x, z}, isCleared(x, z) -> bool,
---       depth (m, the headland width), taken (array of {x, z}), avoid (array of {x, z, r}), cornerClearance
---       (default depth + length / 2), plus HEADLAND_DEFAULTS
---@return table|nil { x, z, yaw, distance, onHeadland = true } yaw along the edge towards the preferred point
function FieldLogistics.headlandWaitingSpot(params)
    local o = {}
    for k, v in pairs(FieldLogistics.HEADLAND_DEFAULTS) do o[k] = v end
    for k, v in pairs(params) do o[k] = v end
    local depth = o.depth or o.inset + 4
    local cornerClearance = o.cornerClearance or depth + o.length / 2
    local px, pz = o.preferred.x, o.preferred.z
    local poly = o.boundary
    if signedArea(poly) < 0 then
        local r = {}
        for i = #poly, 1, -1 do
            table.insert(r, poly[i])
        end
        poly = r
    end
    local n = #poly
    local best
    for i = 1, n do
        local s, e = poly[i], poly[i % n + 1]
        local ex, ez = e.x - s.x, e.z - s.z
        local len = math.sqrt(ex * ex + ez * ez)
        if len > 1e-9 then
            local ux, uz = ex / len, ez / len
            -- counter-clockwise: the field is on the left of the edge
            local nx, nz = -uz, ux
            local ax, az = s.x + nx * o.inset, s.z + nz * o.inset
            local excluded = {}
            for j = 1, n do
                if j ~= i then
                    local lo, hi = lineCapsule(ax, az, ux, uz, poly[j], poly[j % n + 1], cornerClearance)
                    if lo then
                        table.insert(excluded, { lo, hi })
                    end
                end
            end
            for _, t in ipairs(o.taken or {}) do
                local lo, hi = lineDisk(ax, az, ux, uz, t.x, t.z, o.minSpacing)
                if lo then
                    table.insert(excluded, { lo, hi })
                end
            end
            for _, a in ipairs(o.avoid or {}) do
                local lo, hi = lineDisk(ax, az, ux, uz, a.x, a.z, a.r)
                if lo then
                    table.insert(excluded, { lo, hi })
                end
            end
            -- where the headland is not harvested over its whole depth, the spot keeps half its length away
            local reach = o.length / 2 + o.sampleStep
            local free = freeStretches(len, excluded)
            if #free > 0 then
                for u = 0, len, o.sampleStep do
                    local bx, bz = s.x + ux * u, s.z + uz * u
                    for d = 0.5, depth - 0.5 + 1e-9, o.depthStep do
                        if not o.isCleared(bx + nx * d, bz + nz * d) then
                            table.insert(excluded, { u - reach, u + reach })
                            break
                        end
                    end
                end
                free = freeStretches(len, excluded)
            end
            local tp = (px - ax) * ux + (pz - az) * uz
            for _, f in ipairs(free) do
                local t = math.max(f[1], math.min(f[2], tp))
                local x, z = ax + ux * t, az + uz * t
                local dist = math.sqrt((x - px) ^ 2 + (z - pz) ^ 2)
                if best == nil or dist < best.distance - 1e-9 then
                    local dir = (tp < t - 1e-9) and -1 or 1
                    best = { x = x, z = z, yaw = math.atan2(dir * ux, dir * uz), distance = dist, onHeadland = true }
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
            local rate = c.fillRate or 0
            local time = 0
            if active and rate <= 0 then
                time = math.huge
            elseif active then
                -- the next one to be called (after the queue) is needed when the active one and the queue are
                -- full; it is called callBuffer times its way and settling in before that
                time = coord:secondsUntilNeeded(c, byId) - p.callBuffer * (eta + prepTime)
                if p.callAtFill and #coord.queue == 0 then
                    time = math.min(time, (p.callAtFill - active.fill) * active.capacity / rate)
                end
                time = math.max(0, time)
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
