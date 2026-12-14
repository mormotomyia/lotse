--[[
drive-lab - team.Ends (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Several crews on one field, a bed each (features/several_choppers.feature): who may go where at the two ends of the field,
"near" (below the first row's beginning) and "far".
  An end is used by the crews that turn there, or by the others that drive through it (full ones on their way off,
  empty ones coming back, one that is further behind its crew), not by both at once. Whoever has asked longer goes first;
  while one kind is in there, more of it may follow, unless one of the other kind has waited longer.
  A crew asks `asks` s before the end of its row, with a wagon at its pipe that lasts through the turn. It is let in only if whoever has the strip it goes into next has left it
  or is let in here too: so nobody in there waits for somebody who waits outside.
  Two neighbours use the strip between their beds in turn (a pass up, the other's pass down, ...) until `wide` m are cut.
  Where two crews' ways meet at the end of a strip (a zone) there is only one at a time: first the one that comes out.

Ends.new(field (Rows.block, headland, strip), crews (by bed, from +x on)); a crew as team.RowTeam:
  row, turning, beside, over, chopper, rows.rows[i] = { pass, length }, isSure() (the wagon at its pipe holds the rest of the row),
  canTurn() (that wagon lasts through the next turn, or the next one is there), toEnd() (m its chopper has to the end of its row),
  members() (the unloaders that turn with it: their numbers), others() (those that drive through on their own),
  restOfWay(k) (places { x, z, yaw } on the rest of unloader k's way), against(k, crew, n, inside) (do unloader k and the other crew's n come against each other on the rest of their ways),
  waitsFor(k) (nobody is at its pipe, k comes), comesTooEarly(k, end), isBehindThem(k) (in their row, behind the one at the pipe), isAheadOfThem(k) (full, in the crew's lane before it), box(k) (unloader k: { x, z, tx, tz }), ahead(k or "chopper", inside(x, z), far) (m on its way to the first place inside)
ends:update(dt) once a frame; then
ends:holds(crew) -> does its chopper have to stop before the end of its row
ends:room(crew, k or "chopper") -> m it may drive on (math.huge: no limit)
Ends.straightRoom(points, k, s, room, earlier, yaw) -> m it drives on to stand straight on its lane there
ends:stops(crew, k or "chopper") -> is it to stop somewhere before it goes on: nobody has to give way to it
]]
local Rows = require("team.Rows")

local Ends = {}
Ends.__index = Ends
Ends.DEFAULTS = {
    margin = 12,            -- m into the rows that belong to the end
    gateDeep = 26, gateBeside = 34,     -- m: the place inside a gate in a long side, as deep, and to each side of it
    gateMouth = 16,         -- m of the road at a gate there that belong to it too
    zone = 13,              -- m each side of a border: where the crews' ways meet
    asks = 23,              -- s before the end of the row a crew asks
    looksAhead = 45,        -- m ahead on its way one of the others asks
    wide = 37,              -- m harvested between two beds: from then on both may be in there, their unloaders too
    gives = 8,              -- s one that has been let in may stand before it gets there
    earlier = 15,           -- m one that waits outside stops earlier than it has to, to stand straight
    body = 5,               -- m round a tractor's and a wagon's middle that belong to it
}

local abs, huge = math.abs, math.huge

function Ends.new(field, crews, opts)
    local self = setmetatable({}, Ends)
    self.D = setmetatable(opts or {}, { __index = Ends.DEFAULTS })
    self.crews, self.time = crews, 0
    local b = field.whole or Rows.block(field)
    self.z0, self.z1 = b.z0, b.z1
    self.inner = { x0 = b.x0 + 5, x1 = b.x1 - 5 }        -- (not the lanes outside the maize)
    local D = self.D
    self.edge = { x0 = b.x0 - field.headland - field.strip, x1 = b.x1 + field.headland + field.strip,
                  z0 = b.z0 - field.headland - field.strip, z1 = b.z1 + field.headland + field.strip }
    self.ends = {}
    for _, e in ipairs({ "near", "far" }) do
        local margin = e == "near" and self.z0 + self.D.margin or self.z1 - self.D.margin
        local E = self.edge
        -- (and a piece of the road at a gate in that end: who waits does not wait in the gate)
        local G, road = field.gate, D.gateMouth
        local function atGate(x, z)
            return G and abs(math.cos(G.yaw)) > 0.7 and (G.yaw == 0) == (e == "far") and abs(x - G.x) < 12
                    and abs(z - G.z) < road
        end
        self.ends[e] = { name = e, crews = {}, others = {}, asked = {}, zones = {},
                         inside = e == "near" and function(x, z)
                             return z < margin and z > E.z0 and x > E.x0 and x < E.x1 or atGate(x, z)
                         end
                                 or function(x, z)
                             return z > margin and z < E.z1 and x > E.x0 and x < E.x1 or atGate(x, z)
                         end }
    end
    local G = field.gate
    if G and abs(math.sin(G.yaw)) > 0.7 then
        -- (a gate in a long side: nobody turns there, but who comes in and who goes out meet)
        local out = math.sin(G.yaw) > 0 and 1 or -1
        self.ends.gate = { name = "gate", crews = {}, others = {}, asked = {}, zones = {},
                           inside = function(x, z)
                               local on = (x - G.x) * out
                               return on < D.gateMouth and on > -D.gateDeep and abs(z - G.z) < (on > 0 and 12 or D.gateBeside)
                           end }
    end
    self.rooms, self.held, self.stopped = {}, {}, {}
    self.booked = {}        -- (by unloader: the strip it is let into)
    self.byBed = {}
    for _, c in ipairs(crews) do self.rooms[c], self.byBed[c.bed] = {}, c end
    return self
end

--- one that has to stop in `room` m, at s on the points { x, z, yaw, s } of its way (from the k-th on): would it stand in a
--- bend there (changing lanes, half in the others' one), it stops before that, straight on its lane -> m
--- (only a little earlier: round the corner of the field, or in the bend already, it stops where it has to)
--- earlier: so much earlier at most (nil: D.earlier); yaw: along that direction, not across it (nil: along any side)
function Ends.straightRoom(points, k, s, room, earlier, yaw)
    if room == huge then return room end
    earlier = earlier or Ends.DEFAULTS.earlier
    local function isSlanted(p)
        return abs(math.sin(2 * p.yaw)) > 0.05 or yaw ~= nil and abs(math.sin(p.yaw - yaw)) > 0.05
    end
    local last = k
    while points[last + 1] and points[last + 1].s <= s + room do last = last + 1 end
    if not points[last + 1] then return room end
    local m = last
    while m > k and isSlanted(points[m]) and s + room - points[m].s < earlier do m = m - 1 end
    if m == last or isSlanted(points[m]) then return room end
    return math.max(0, points[m].s - s)
end

--- the end a crew comes to in its row i
local function endOf(crew, i) return math.cos(crew.rows.rows[i].pass.yaw) > 0 and "far" or "near" end

--- the border (between bed b and b + 1: b) beside a crew's row i, nil at the edge of the field; where it is (x); whose
--- strip it is too
function Ends:border(crew, i)
    local b = i % 2 == 1 and crew.bed - 1 or crew.bed
    local other = self.byBed[i % 2 == 1 and crew.bed - 1 or crew.bed + 1]
    if not other then return nil end
    return b, crew.field.block[i % 2 == 1 and "x1" or "x0"], other
end

--- a vehicle (with some room round it) where inside(x, z)
local function touches(box, inside, r)
    return inside(box.x, box.z) or inside(box.x, box.z - r) or inside(box.x, box.z + r)
            or box.tx and (inside(box.tx, box.tz) or inside(box.tx, box.tz - r) or inside(box.tx, box.tz + r)) or false
end

--- is any of a crew's own (its chopper, those that turn with it) where inside(x, z)
function Ends:anyOf(crew, inside)
    if touches(crew.chopper, inside, self.D.body) then return true end
    for _, k in ipairs(crew:members()) do if touches(crew:box(k), inside, self.D.body) then return true end end
    return false
end

function Ends:zone(E, x)
    local half = self.D.zone
    return function(px, pz) return abs(px - x) < half and E.inside(px, pz) end
end

--- has the neighbour done its pass in the strip beside a crew's row j, the one that comes before it; `soon`: or is it
--- let in at this end, on its way out of it
function Ends:strip(crew, j, E, soon)
    local row = crew.rows.rows[j]
    local b, x, other = self:border(crew, j)
    if not b or row.pass.strip >= self.D.wide or other.over then return true end
    if other.row < j - 1 or other.row == j - 1 and not (soon and E.crews[other] and (E.crews[other].out or other:isSure())) then
        return false
    end
    -- (and none of its full ones is left in there)
    local function inStrip(px, pz) return abs(px - x) < 2 * row.pass.width and pz > self.z0 and pz < self.z1 end
    for _, k in ipairs(other:others()) do if touches(other:box(k), inStrip, 0) then return false end end
    for _, s in pairs(self.booked) do if s.b == b and math.cos(s.yaw - row.pass.yaw) < -0.5 then return false end end
    return true
end

--- may the crew go in, as far as the strips go
function Ends:ready(crew, E)
    local i = crew.row
    local b = self:border(crew, i)
    if b and E.zones[b] and E.zones[b] ~= crew then return false end
    return crew.rows.rows[i + 1] == nil or self:strip(crew, i + 1, E, true)
end

--- is it in the strip a crew that has been let in here wants to go into: then it has to come out first (a strip wide enough
--- for both: no hurry, Ends:strip does not wait for it either)
function Ends:isWaitedFor(box, E)
    for crew, g in pairs(E.crews) do
        local b, x = self:border(crew, g.row + 1)
        local row = crew.rows.rows[g.row + 1]
        if b and row and row.pass.strip < self.D.wide and E.zones[b] ~= crew and abs(box.x - x) < 2 * crew.rows.rows[g.row].pass.width
                and box.z > self.z0 and box.z < self.z1 then return true end
    end
    return false
end

--- the strip between two beds the one that asks goes into after this end: { b, x, yaw }, or nil
function Ends:stripOf(a, E)
    local came = false
    local function other(x, z) return E.name ~= "near" and self.ends.near.inside(x, z) or E.name ~= "far" and self.ends.far.inside(x, z) end
    for _, p in ipairs(a.crew:restOfWay(a.k)) do
        if E.inside(p.x, p.z) then came = true end
        if came and other(p.x, p.z) then return nil end
        if came and not E.inside(p.x, p.z) and p.z > self.z0 + 5 and p.z < self.z1 - 5 then
            for _, crew in ipairs(self.crews) do
                for i = 1, 2 do
                    local b, x, neighbour = self:border(crew, i)
                    if neighbour and abs(p.x - x) < self.D.zone then return { b = b, x = x, yaw = p.yaw } end
                end
            end
            return nil
        end
    end
end

--- who has booked a strip and is through it
function Ends:unbook()
    for k, s in pairs(self.booked) do
        local box = s.crew:box(k)
        local there = box.z > self.z0 - 5 and box.z < self.z1 + 5 and abs(box.x - s.x) < self.D.zone
        if there then s.entered = true end
        local gone = true
        for _, crew in ipairs(self.crews) do
            for _, n in ipairs(crew:others()) do if n == k then gone = false end end
        end
        if s.entered and not there or gone then self.booked[k] = nil end
    end
end

--- does nobody who drives through already come against the one that asks
function Ends:clearOf(a, E, asks)
    -- (not past one that has to wait on its way there)
    local rest = a.crew:restOfWay(a.k)
    for _, o in ipairs(asks) do
        if o.k and o ~= a and not o.done and o.room < a.room then
            local box = o.crew:box(o.k)
            for m = 1, math.min(#rest, 30) do
                if (rest[m].x - box.x) ^ 2 + (rest[m].z - box.z) ^ 2 < 25 then return false end
            end
        end
    end
    for k, g in pairs(E.others) do
        if k ~= a.k and a.crew:against(a.k, g.crew, k, E.inside) then return false end
    end
    -- (nor somebody who is let into the strip it goes into, from the other end)
    local strip = self:stripOf(a, E)
    for k, s in pairs(self.booked) do
        if strip and k ~= a.k and s.b == strip.b and math.cos(s.yaw - strip.yaw) < -0.5 then return false end
    end
    -- (nor a crew in the strip it goes into)
    local way
    for _, crew in ipairs(self.crews) do
        local pass = crew.rows.rows[crew.row].pass
        local came
        local b, x = self:border(crew, crew.row)
        -- (who of the crew's is in there, and which way: its chopper, and each unloader on its own)
        local there = {}
        if b and not crew.over and pass.strip < self.D.wide then there[1] = { x = x, yaw = pass.yaw, wide = 1.5 * pass.width } end
        for _, k in ipairs(crew:others()) do
            local box = crew:box(k)
            if k ~= a.k and box.z > self.z0 and box.z < self.z1 and box.x > self.inner.x0 and box.x < self.inner.x1 then
                there[#there + 1] = { x = box.x, yaw = box.yaw or 0, wide = 5 }
            end
        end
        if there[1] then
            way = way or a.crew:restOfWay(a.k)
            for _, p in ipairs(way) do
                -- (from this end on to the next one: what comes after that is asked there)
                if E.inside(p.x, p.z) then came = true end
                if came and (E.name ~= "near" and self.ends.near.inside(p.x, p.z) or E.name ~= "far" and self.ends.far.inside(p.x, p.z)) then
                    break
                end
                if came and not E.inside(p.x, p.z) and p.z > self.z0 + 5 and p.z < self.z1 - 5 then
                    for _, t in ipairs(there) do
                        if abs(p.x - t.x) < t.wide and math.cos(p.yaw - t.yaw) < -0.5 then return false end
                    end
                end
            end
        end
    end
    return true
end

function Ends:update(dt)
    local D = self.D
    self.time = self.time + dt
    for _, crew in ipairs(self.crews) do
        for k in pairs(self.rooms[crew]) do self.rooms[crew][k] = nil end
        self.held[crew] = false
    end
    for k in pairs(self.stopped) do self.stopped[k] = nil end
    self:unbook()
    for _, E in pairs(self.ends) do
        -- who has gone through
        for crew, g in pairs(E.crews) do
            local in_ = self:anyOf(crew, E.inside)
            if crew.turning or crew.over then g.out = true end
            -- (its wagon is full and gone, it stands in its row: not before there is one at its pipe again)
            local waits = not g.out and not crew.beside and not in_
            if waits or g.out and not crew.turning and not in_ then
                E.crews[crew] = nil
                for b, who in pairs(E.zones) do if who == crew then E.zones[b] = nil end end
            elseif g.out and g.leaves then
                local _, x = self:border(crew, g.row)
                if not self:anyOf(crew, self:zone(E, x)) then E.zones[g.leaves], g.leaves = nil, nil end
            end
        end
        -- who asks
        local asks, seen = {}, {}
        for _, crew in ipairs(self.crews) do
            if not crew.over and not crew.turning and endOf(crew, crew.row) == E.name and not E.crews[crew] then
                if crew.beside and crew:canTurn() and crew:toEnd() < D.asks * crew.chopperWay.speed then
                    seen[crew] = true
                    asks[#asks + 1] = { crew = crew, key = crew, ready = self:ready(crew, E) }
                end
                self.held[crew] = true
            end
            for _, k in ipairs(crew:others()) do
                local g = E.others[k]
                -- (let in: until all of it is out again; else only once it is really in there)
                local there = touches(crew:box(k), E.inside, g and D.body or 0)
                if there then
                    -- (one that is there is there, whoever else is)
                    E.others[k] = g or { since = self.time, crew = crew }
                    E.others[k].entered, E.others[k].seen = true, self.time
                else
                    if g and g.entered then E.others[k], g = nil, nil end
                    -- (let in, but somebody stands in its way before it gets there: somebody else first)
                    if g then
                        g.stands = abs(crew:box(k).speed or 1) < 0.05 and (g.stands or 0) + dt or 0
                        if g.stands > D.gives or crew:isBehindThem(k) then
                            E.others[k], g = nil, nil
                            if self.booked[k] and not self.booked[k].entered then self.booked[k] = nil end
                        end
                    end
                    if g then g.seen = self.time end
                    -- (behind its crew in the row it cannot go before that does)
                    local room = not g and not crew:isBehindThem(k) and crew:ahead(k, E.inside, D.looksAhead)
                    -- (full and before its crew in their lane, or the wagon the crew stands and waits for)
                    if room and (E.crews[crew] and (crew:isAheadOfThem(k) or crew:waitsFor(k)) or self:isWaitedFor(crew:box(k), E)) then
                        E.others[k] = { since = self.time, seen = self.time, crew = crew }
                    elseif room then
                        seen[k] = true
                        self.stopped[k] = true
                        asks[#asks + 1] = { crew = crew, key = k, k = k, room = room, ready = true }
                    end
                end
            end
        end
        for k, g in pairs(E.others) do if g.seen ~= self.time then E.others[k] = nil end end
        for key in pairs(E.asked) do if not seen[key] then E.asked[key] = nil end end
        for n, a in ipairs(asks) do
            E.asked[a.key] = E.asked[a.key] or self.time
            a.since, a.n = E.asked[a.key], n
        end
        table.sort(asks, function(p, q)
            if p.since ~= q.since then return p.since < q.since end
            return p.n < q.n
        end)
        -- who is let in, the one that has asked longest first; several crews may need each other: again until none follows
        local again = true
        while again do
            again = false
            local older                          -- the kind of one that waits longer and could go
            for _, a in ipairs(asks) do
                if not a.done then
                    local kind = a.k and "others" or "crews"
                    local against = kind == "crews" and E.others or E.crews
                    if not a.k then a.ready = self:ready(a.crew, E) end
                    -- (before its crew is in the row it is to join them in it would be ahead of them)
                    if a.k then a.ready = not a.crew:comesTooEarly(a.k, E.name) and self:clearOf(a, E, asks) end
                    if a.ready and next(against) == nil and (older == nil or older == kind) then
                        a.done, again = true, true
                        if a.k then
                            self.stopped[a.k] = nil
                            local strip = self:stripOf(a, E)
                            if strip then strip.crew = a.crew; self.booked[a.k] = strip end
                            E.others[a.k] = { since = self.time, seen = self.time, crew = a.crew }
                        else
                            local b = self:border(a.crew, a.crew.row)
                            E.crews[a.crew] = { row = a.crew.row, leaves = b }
                            if b then E.zones[b] = a.crew end
                            self.held[a.crew] = false
                        end
                    elseif a.ready then
                        older = older or kind
                    end
                end
            end
        end
        for _, a in ipairs(asks) do
            if a.k and not a.done then self.rooms[a.crew][a.k] = a.room end
        end
        -- into the next strip only when whoever comes out of it there is out
        for crew, g in pairs(E.crews) do
            local j = g.row + 1
            local b, x, other = self:border(crew, j)
            if b and crew.rows.rows[j] and E.zones[b] ~= crew then
                local zone = self:zone(E, x)
                if E.zones[b] == nil and crew.turning and self:strip(crew, j, E) and not self:anyOf(other, zone) then
                    E.zones[b] = crew
                else
                    self.rooms[crew].chopper = crew:ahead("chopper", zone, D.looksAhead)
                    for _, k in ipairs(crew:members()) do self.rooms[crew][k] = crew:ahead(k, zone, D.looksAhead) end
                end
            end
        end
    end
end

--- is a vehicle (with some room round it) where crews turn or others drive through
function Ends:isInside(box)
    for _, E in pairs(self.ends) do if touches(box, E.inside, self.D.body) then return true end end
    return false
end

function Ends:holds(crew) return self.held[crew] end
function Ends:stops(crew, who)
    if who == "chopper" or crew:isWithThem(who) then return self.held[crew] or self.rooms[crew][who] ~= nil end
    return self.stopped[who] or false
end
function Ends:room(crew, who) return self.rooms[crew][who] or huge end

return Ends
