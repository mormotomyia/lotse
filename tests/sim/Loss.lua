--[[
FS25_Lotse - SimLoss (test simulator)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The loss of a simulated run (decided by the user, 2026-12-05): one number to judge a run by, and every penalty as an
event to jump to in the animation. Measured by the simulation only (LogisticsSim feeds it); the mod decides nothing
here. tests/test_loss.lua describes it.
  wait       a chopper stands for want of an unloader at its pipe although it has called one and an unloader is free
             (empty, not called): duration^2 per episode (s^2)
  miss       an unloader arrives at the end of its way to its chopper and is not in its place: (the distance it drives
             after that, off the chopper's track, until it is in its place)^2 (m^2); following the track is what it
             should do (decided by the user)
  cross      an unloader drives over a point of another vehicle's way that the other one would reach within the next
             crossHorizon s (a chopper: its next crossCourse m of course): 1 per crossing
  collision  the outlines of two vehicles overlap: collisionPenalty per collision
  called     a called unloader stands still and is not in its place yet: duration^2 per episode
  narrowTurn it reverses or turns round in a passage only one unloader wide (where it only drives through):
             narrowTurnPenalty each
  flap       a lane change (beside <-> behind its chopper) without a real reason: 10, each further one twice the one
             before (back to 10 after flapCalm s without one)
  loop       a full circle (360 degrees of turning within 60 s) outside a planned turn: loopPenalty per circle
  side       beside its chopper on the side the chopper did not ask for: 1 per s
  gap        a chopper harvests without an unloader at its pipe for more than 2 m: (the whole stretch in m)^3
  crop       unloaders in standing crop: one loss for the whole run, k * T^3 for T = all their seconds together
             (decided by the user): the cropLimit-th (15th) second costs as much as driving once round the field
             (cropDetour s, the time on the road round it: 1 per s), so k = cropDetour / (15^3 - 14^3); after that
             every further second costs twice the one before, without a jump: nothing is forbidden, it only becomes too
             expensive (a soft preference of the loss)
             (decided by the user: else driving through the crop again and again would be cheaper); every drive
             through it is listed (to jump to) without a cost of its own
  road, wrongWay, lane   standing on the road / against the direction of a lane / on the same lane closer than 15 m
             to another: 10 * (duration in s)^3 per episode, each kind on its own
  notInBay   not called and not in its bay: 1 per s
  exit       leaving its bay other than on the car park's way out: exitPenalty
  time       the length of the run in s, unfinishedPenalty more if the field is not harvested
]]

SimLoss = {}
SimLoss.__index = SimLoss

SimLoss.DEFAULTS = {
    crossHorizon = 30,          -- s of another unloader's way ahead that must not be driven over
    crossCourse = 200,          -- m of a chopper's course ahead that must not be driven over
    collisionPenalty = 1000,
    narrowTurnPenalty = 1000,
    loopPenalty = 100,
    exitPenalty = 500,
    unfinishedPenalty = 1e6,
    cropLimit = 15,             -- s in standing crop over the whole run: the last allowed second costs one round
    cropDetour = 60,            -- s of driving once round the field (LogisticsSim sets it from its ring road)
    flapStart = 10,             -- the first lane change without a reason; every further one twice the one before
    flapCalm = 60,              -- s without one: back to flapStart
}

--- the cost of an episode of `amount` (s, or m for gap)
SimLoss.COST = {
    called = function(d) return d ^ 2 end,
    crop = function() return 0 end,             -- listed per drive, the loss is GLOBAL
    road = function(d) return 10 * d ^ 3 end,
    wrongWay = function(d) return 10 * d ^ 3 end,
    lane = function(d) return 10 * d ^ 3 end,
    notInBay = function(d) return d end,
    side = function(d) return d end,
    gap = function(m) return m > 2 and m ^ 3 or 0 end,
}

--- kinds whose loss is taken over the whole run: GLOBAL[kind](self, the sum of all their episodes)
SimLoss.GLOBAL = {
    crop = function(self, total) return self:cropCost(total) end,
}

--- the loss for `total` s in standing crop over the whole run (see the header)
function SimLoss:cropCost(total)
    local n = self.cropLimit
    local k = self.cropDetour / (n ^ 3 - (n - 1) ^ 3)
    if total <= n then
        return k * total ^ 3
    end
    -- beyond the limit: the cost of a second doubles every second (2^(x - n) per s, starting at one round)
    local ln2 = math.log(2)
    return k * n ^ 3 + self.cropDetour * (2 ^ (total - n) - 1) / ln2
end

function SimLoss.new(params)
    local self = setmetatable({}, SimLoss)
    for k, v in pairs(SimLoss.DEFAULTS) do self[k] = v end
    for k, v in pairs(params or {}) do self[k] = v end
    self.parts = { wait = 0, miss = 0, cross = 0, collision = 0, called = 0, narrowTurn = 0, flap = 0, loop = 0,
                   side = 0, gap = 0, crop = 0, road = 0, wrongWay = 0, lane = 0, notInBay = 0, exit = 0, time = 0 }
    self.events = {}
    self.waits, self.misses, self.crossing, self.contact, self.spans, self.flaps = {}, {}, {}, {}, {}, {}
    return self
end

function SimLoss:total()
    local s = 0
    for _, v in pairs(self.parts) do s = s + v end
    return s
end

local function add(self, e)
    self.parts[e.kind] = self.parts[e.kind] + e.value
    table.insert(self.events, e)
end

--- every frame for every chopper: is it standing for want of an unloader it has called, and is an unloader free?
--- (x, z: where it stands, for the event)
function SimLoss:chopperWaiting(t, id, waiting, freeUnloader, dt, x, z)
    local w = self.waits[id]
    if waiting and freeUnloader then
        if w == nil then
            w = { t = t, duration = 0, x = x, z = z }
            self.waits[id] = w
        end
        w.duration = w.duration + dt
    elseif w then
        self.waits[id] = nil
        add(self, { kind = "wait", id = id, t = w.t, x = w.x, z = w.z, duration = w.duration, value = w.duration ^ 2 })
    end
end

--- an unloader came to the end of its way to its chopper at (x, z)
function SimLoss:arrived(t, id, x, z)
    if self.misses[id] == nil then
        self.misses[id] = { t = t, x = x, z = z, distance = 0 }
    end
end

--- it drove `d` m (only counts after it arrived and before it is in its place)
function SimLoss:moved(id, d)
    local m = self.misses[id]
    if m then
        m.distance = m.distance + d
    end
end

--- it is in its place (at the pipe, or its place behind the chopper)
function SimLoss:inPlace(t, id)
    local m = self.misses[id]
    if m then
        self.misses[id] = nil
        if m.distance > 0.5 then
            add(self, { kind = "miss", id = id, t = m.t, x = m.x, z = m.z, distance = m.distance,
                        until_ = t, value = m.distance ^ 2 })
        end
    end
end

--- is unloader `id` on the way of `other` now (at x, z)? A crossing counts once until it is off that way again.
function SimLoss:onWayOf(t, id, other, on, x, z)
    local key = id .. ">" .. other
    if on and not self.crossing[key] then
        self.crossing[key] = true
        add(self, { kind = "cross", id = id, other = other, t = t, x = x, z = z, value = 1 })
    elseif not on then
        self.crossing[key] = nil
    end
end

--- do the outlines of `a` and `b` overlap now? A collision counts once per contact.
function SimLoss:touching(t, a, b, on, x, z)
    local key = a < b and (a .. "|" .. b) or (b .. "|" .. a)
    if on and not self.contact[key] then
        self.contact[key] = true
        add(self, { kind = "collision", id = a, other = b, t = t, x = x, z = z, value = self.collisionPenalty })
    elseif not on then
        self.contact[key] = nil
    end
end

--- an episode of `kind` (COST) for `key` (a vehicle, or a pair) that lasts while `on`: `amount` (s or m) is added
--- each call; when it ends it costs COST[kind](total)
function SimLoss:span(kind, key, id, on, t, amount, x, z)
    local k = kind .. ":" .. key
    local s = self.spans[k]
    if on then
        if s == nil then
            s = { kind = kind, id = id, key = key, t = t, x = x, z = z, amount = 0 }
            self.spans[k] = s
        end
        s.amount = s.amount + (amount or 0)
    elseif s then
        self.spans[k] = nil
        local v = SimLoss.COST[kind](s.amount)
        if v > 0 or (SimLoss.GLOBAL[kind] and s.amount > 0) then
            add(self, { kind = kind, id = id, other = key ~= id and key or nil, t = s.t, x = s.x, z = s.z,
                        amount = s.amount, until_ = t, value = v })
        end
    end
end

--- a flat penalty: narrowTurn, loop or exit
function SimLoss:flat(kind, id, t, x, z, detail)
    add(self, { kind = kind, id = id, t = t, x = x, z = z, detail = detail, value = self[kind .. "Penalty"] })
end

--- a lane change without a real reason by unloader `id`: twice the one before (flapStart after flapCalm s)
function SimLoss:laneChange(t, id, x, z, detail)
    local f = self.flaps[id]
    if f == nil or t - f.t > self.flapCalm then
        f = { t = t, cost = self.flapStart }
    else
        f = { t = t, cost = f.cost * 2 }
    end
    self.flaps[id] = f
    add(self, { kind = "flap", id = id, t = t, x = x, z = z, detail = detail, value = f.cost })
end

--- the run is over: open episodes count, and the time of the run (unfinishedPenalty more if the field is not done)
function SimLoss:finish(t, finished)
    for id, w in pairs(self.waits) do
        add(self, { kind = "wait", id = id, t = w.t, x = w.x, z = w.z, duration = w.duration, value = w.duration ^ 2,
                    open = true })
    end
    self.waits = {}
    local open = {}
    for _, s in pairs(self.spans) do table.insert(open, s) end
    for _, s in ipairs(open) do
        local before = #self.events
        self:span(s.kind, s.key, s.id, false, t)
        if #self.events > before then
            self.events[#self.events].open = true
        end
    end
    for kind, cost in pairs(SimLoss.GLOBAL) do
        local total = 0
        for _, e in ipairs(self.events) do
            if e.kind == kind and e.amount then total = total + e.amount end
        end
        if total > 0 then
            add(self, { kind = kind, id = "all", t = t, amount = total, detail = "the whole run", value = cost(self, total) })
        end
    end
    if finished ~= nil then
        add(self, { kind = "time", id = "run", t = t, value = t + (finished and 0 or self.unfinishedPenalty) })
    end
end

local function corners(r)
    local fx, fz = math.sin(r.yaw), math.cos(r.yaw)
    local lx, lz = fz, -fx
    local h = r.width / 2
    return { { x = r.x + fx * r.front + lx * h, z = r.z + fz * r.front + lz * h },
             { x = r.x + fx * r.front - lx * h, z = r.z + fz * r.front - lz * h },
             { x = r.x - fx * r.rear - lx * h, z = r.z - fz * r.rear - lz * h },
             { x = r.x - fx * r.rear + lx * h, z = r.z - fz * r.rear + lz * h } }
end

--- do two rectangles {x, z, yaw, front, rear, width} overlap? (separating axes)
function SimLoss.overlap(a, b)
    local ca, cb = corners(a), corners(b)
    for _, r in ipairs({ a, b }) do
        local fx, fz = math.sin(r.yaw), math.cos(r.yaw)
        for _, axis in ipairs({ { fx, fz }, { fz, -fx } }) do
            local minA, maxA, minB, maxB = math.huge, -math.huge, math.huge, -math.huge
            for _, p in ipairs(ca) do
                local v = p.x * axis[1] + p.z * axis[2]
                minA, maxA = math.min(minA, v), math.max(maxA, v)
            end
            for _, p in ipairs(cb) do
                local v = p.x * axis[1] + p.z * axis[2]
                minB, maxB = math.min(minB, v), math.max(maxB, v)
            end
            if maxA <= minB or maxB <= minA then
                return false
            end
        end
    end
    return true
end
