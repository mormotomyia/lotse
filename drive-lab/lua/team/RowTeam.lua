--[[
drive-lab - team.RowTeam (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A chopper and its unloaders over a field: who drives where (the ways: team.Rows) and how fast, each frame
(features/row_end, two_unloaders, change_wagons, silo_trips):
  beside  in a row: team.Beside (the pipe over the wagon of the one at the pipe); the chopper harvests
  turn    from the end of a row on each drives its own way to the next one. The ways are known to the end, so who goes
          first where is worked out beforehand (RowTeam:foresee, team.TurnOrder): each way driven in thought with
          drive.Driver, then the quickest order without anyone in another's way. In the turn each goes on only as far as
          the others' progress allows. The chopper goes as far as to stand before the maize.
  Beside again once the chopper is on its way into the row and its unloader on the lane beside it; the chopper does
  not go into the maize before the pipe reaches the wagon.
  A second unloader drives behind the first one: rule A (traffic.Traffic) keeps it there; in the turn it is in the
  order with the other two.
RowTeam:plan works out a row and the turn after it when the chopper comes into it, from how full the wagons are and who
is there; again when the one at the pipe leaves unexpectedly or the next one has come up behind it.

Where the wagon at the pipe is full (team.Changes) the next one takes over, features/change_wagons.feature: within a row
the full one's way leads it out to the side, the pipe still over it, and the next one drives up past it; as soon as
its wagon is the nearer one to the pipe, that fills it (the game chooses so itself: notes/pipe-reach.md). At a row's end
the next one is the one at the pipe from there on. Either way the full one is in the order of the turn after that row as
it drives off. Full before that (or with nobody behind it): it leaves at once, the chopper stands until the next one is
at the pipe.

The full one unloads in the yard and comes back, if what stands does not go into the wagon at the pipe
(features/silo_trips.feature). It goes where the crew will be, not where it is (RowTeam:meetingPlace): beside the lane
of this row further on or of one of the next ones it waits until the one at the pipe has gone by, and drives in behind
it. Where there is no such place it drives after them: until it has come up it is not in the order of a turn and goes
through it after the others. Nobody at the pipe: it goes there itself, if it is waiting somewhere already from there.
Where the crew turns nobody else drives in (RowTeam:keepClear): one circle round each turn. It is the crew's while they
turn; anyone else waits before it, or if one is in it already, the chopper waits before the end of the row. At the gate:
one at a time.
They are a team all the time (traffic.Traffic: their ways beside each other are no merge); rule A holds between them.
]]
local Beside = require("team.Beside")
local Behind = require("team.Behind")
local Changes = require("team.Changes")
local Rows = require("team.Rows")
local Round = require("team.Round")
local Pattern = require("team.Pattern")
local TurnOrder = require("team.TurnOrder")
local Driver = require("drive.Driver")
local Obstacles = require("world.Obstacles")
local Course = require("drive.Course")

local RowTeam = {}
RowTeam.__index = RowTeam
RowTeam.DEFAULTS = {
    turnSpeed = 15 / 3.6,       -- m/s, the unloader on its way round ...
    followSpeed = 25 / 3.6,     -- m/s, the second one, closing up; a full one on its way off, an empty one back
    followGap = 2,              -- m it is further behind than rule A asks for (in a bend the wagon ahead cuts in)
    clear = 0.2,                -- m between an outline on its way round and the maize or the edge, at least
    lateralAcceleration = 1.0,  -- m/s^2 ... in its bends about as fast as plan.Planner drove them in thought (3 m/s)
    reactionTime = 0.3,
    comesOnto = 30,             -- m before and after the row that may count as on the lane beside it
    onLane = 0.8, aligned = math.cos(math.rad(8)),
    slot = 0.5,                 -- s between the moments driven in thought
    quickEnough = 13,           -- slots longer than the chopper alone: a way round that good is taken at once
    aheadOf = 1.5,              -- m the turn begins further on than where the unloader should be when the row ends
    leaves = 130,               -- m of a full one's way off the field that are in the order of the turn it leaves in
    headStart = 2,              -- s later than reckoned it may set off
    runUp = 20,                 -- m they are driven in thought before that
    longest = 240,              -- s a turn may take at most
    standstillGap = 5.9, sideMargin = 0.5,      -- rule A, with what traffic.Traffic keeps in hand
    offWay = 0.15,              -- m more each side: it does not drive quite as in thought
    short = 0.3,                -- m it stands before the place it may not pass yet
    fallsBack = 3.5,            -- m: it loads behind the chopper closer than rule A; before the turn it lets it go so far ahead
    afterIt = 4,                -- m past the end of the row it waits there until the chopper stands before the next one
    comesWith = 130,            -- m
    chasing = 5,                -- m/s on average: one that far behind is still there for the turn
    lastPlace = 45,             -- m before the end of a row: later than that nothing on it is worked out again
    comesIn = 14,               -- m behind its place at the pipe it comes onto the lane, if nobody is at the pipe
    turnRoom = 34,              -- m round a corner where the crew turns (the head end of a bed: more)
    holdAt = 25,                -- m before the end of a row the chopper waits for that place
    looksAhead = 45,            -- m ahead on its way one looks for such a place
    gateRoom = 20,              -- m round the gate where only one drives at a time
    meetApart = 4.6,            -- m between the middles of two that pass each other, at least
    again = 5,                  -- s until a way back is looked for again where there was none
    rowsAhead = 3,              -- that many rows on it may wait for the crew
    inTime = 5,                 -- s it is there before them, at least
    beforeTurn = 20,            -- s ... where it has to get past the place they turn at before they come there
    turnTakes = 22,             -- s from the end of a row to the beginning of the next one, about
    fullAt = 0.97,              -- the one at the pipe drives off about then
}

--- each section's start along the whole way
local function startsOf(course)
    local out, s = {}, 0
    for i, sec in ipairs(course.sections) do out[i] = s; s = s + sec.length end
    return out
end

local function wayOf(sections, how)
    local like = {}
    for k, v in pairs(how or {}) do like[k] = v end
    like.course = Course.new(sections)
    like.starts = startsOf(like.course)
    return like
end

--- The unloaders, one pool for all crews on a field: makeRigs (by unloader: make(pose)), opts as RowTeam.prepare.
--- owner (by unloader): the crew it works for, nil: nobody's, in the yard; called: it is to set off for its crew
function RowTeam.newPool(makeRigs, opts)
    local pool = { makeRigs = makeRigs, how = opts.rigs or {}, models = {}, fills = {}, state = {}, ways = {}, zeroS = {},
                   speeds = {}, units = {}, owner = {}, called = {} }
    for k, make in ipairs(makeRigs) do
        pool.models[k] = make({ x = 0, z = 0, yaw = 0 })
        pool.fills[k] = opts.fill and opts.fill[k] or 0
        pool.zeroS[k] = {}
    end
    return pool
end

--- The crew before they set off: the chopper's way over the whole field, the unloaders' to the second row.
--- makeChopper(pose), makeRigs (by unloader: make(pose)): vehicles as the mod foresees them; opts: fill (by unloader);
--- chopper, rigs (by unloader): how each is driven (drive.Driver's options: speed, reverseSpeed, lateralAcceleration)
--- The first unloader is at the pipe, the second one behind it, more of them wait in the yard.
--- Several crews (team.Crews): opts.pool, makeRigs is not used; opts.crew = { the one at the pipe, the one behind it }.
--- -> the team (chopperWay, ways (by unloader): course, starts, its options); RowTeam:start before the first update;
---    or nil, { row, reason }
function RowTeam.prepare(field, makeChopper, makeRigs, opts)
    local self = setmetatable({}, RowTeam)
    local at0 = { x = 0, z = 0, yaw = 0 }
    local pool = opts.pool or RowTeam.newPool(makeRigs, opts)
    self.pool, self.field, self.bed, self.makeChopper, self.makeRigs, self.how = pool, field, field.bed, makeChopper,
            pool.makeRigs, pool.how
    self.models, self.fills = pool.models, pool.fills
    self.litres = field.expected or field.litresPerSquareMetre or 10
    self.rows = Rows.new(field, makeChopper(at0), self.models, nil, pool.units)
    self.chopperWay = wayOf(self.rows.chopper, opts.chopper)
    self.order, self.team, self.teamOut, self.planned, self.free, self.late, self.meets = {}, {}, {}, {}, {}, {}, {}
    self.strands, self.tooLate = {}, {}
    self.ending = {}                        -- (several crews: the bed is done, off the field from where its way ends)
    self.lookedAt = {}                      -- (s: when one on the road looks for another way again)
    self.before = {}                        -- (full ones that drive on ahead of the others in their lane)
    self.followers = {}                     -- (full ones in the lane between two beds, behind the others: in which row)
    self.state, self.ways, self.zeroS, self.rigSpeeds = pool.state, pool.ways, pool.zeroS, pool.speeds
    self.row, self.beside, self.time, self.cut = 1, true, 0, 0
    local crew = opts.crew or { 1, pool.makeRigs[2] and 2 or nil }
    self.lead, self.second = crew[1], crew[2]
    for _, k in ipairs(crew) do pool.state[k], pool.owner[k] = "crew", self end
    if not opts.crew then
        for k = 3, #pool.makeRigs do
            self:waitsInYard(k)
            pool.owner[k] = self
        end
    end
    self.atEndOnly = {}
    for i in ipairs(self.rows.rows) do self.atEndOnly[i] = self.rows:isNarrow(i, self.lead) or nil end
    self.rows:setOff(self.lead, self.second, self.fills[self.lead])
    local ok, reason = self:plan(1, 0)
    if not ok then return nil, { row = 1, reason = reason } end
    return self
end

--- unloader k starts in the yard
function RowTeam:waitsInYard(k)
    assert(self.field.gate, "more than two unloaders wait in the yard: the field needs a gate")
    self.rows:inTheYard(k, k)
    self.state[k] = "yard"
    self:newWay(k)
end

function RowTeam:owns(k) return self.pool.owner[k] == self end

--- several crews: could one more unloader be sent to this one now; unloader k is
function RowTeam:needsOne()
    if self.over or self.second or not self:isNeeded(self.row, self.cut) then return false end
    for k, owner in pairs(self.pool.owner) do
        if owner == self and (self.pool.called[k] or self.state[k] == "coming") then return false end
    end
    return true
end
function RowTeam:takes(k)
    self.late[k], self.meets[k], self.strands[k], self.free[k], self.followers[k], self.ending[k] = nil, nil, nil, nil, nil, nil
    self.rows.units[k].spot, self.tryAgain = nil, 0
end

--- the vehicles and their drivers (by unloader; each on its way's course); onWay(k, course): an unloader's way has grown
function RowTeam:start(chopper, rigs, chopperDriver, rigDrivers, onWay)
    self.chopper, self.rigs, self.chopperDriver, self.rigDrivers, self.onWay = chopper, rigs, chopperDriver, rigDrivers, onWay
    self.pool.drivers = rigDrivers
    for i in pairs(self.planned) do self:besides(i) end
end

--- unloader k's way has changed ahead of it: its course anew (what it has driven is the same)
function RowTeam:newWay(k)
    self.ways[k] = wayOf(self.rows.units[k].list, self.how[k])
    self.zeroS[k] = {}
    if self.rigDrivers then
        self.rigDrivers[k]:extend(self.ways[k].course)
        if self.onWay then self.onWay(k, self.ways[k].course) end
    end
end

--- where on its way (m, over all sections) an unloader is at `along` beside row r: from where it comes onto its lane
--- there straight on, then round the bend (its length counts); < that: before it on its way
local function onWay(like, r, k, along)
    local i = r.rigSections[k]
    local sec = like.course.sections[i]
    local x, z = Pattern.at(r.pass, r.enters[k], r.lanes[k])
    local near, best = 1, math.huge
    for m, p in ipairs(sec.points) do
        local d = (p.x - x) ^ 2 + (p.z - z) ^ 2
        if d < best and math.cos(p.yaw - r.pass.yaw) > 0.9 then near, best = m, d end
    end
    return like.starts[i] + Course.project(sec, x, z, near, 6).s + along - r.enters[k]
end

--- how far along its whole way a vehicle is
local function at(driver, starts)
    return (starts[driver.index] or math.huge) + (driver.projected and driver.s or 0)
end

--- where unloader k is along row i, measured on its way (as onWay)
function RowTeam:alongRow(k, i)
    local s = self.zeroS[k][i]
    if not s then
        s = onWay(self.ways[k], self.rows.rows[i], k, 0)
        self.zeroS[k][i] = s
    end
    return at(self.rigDrivers[k], self.ways[k].starts) - s
end

--- how far behind the first unloader's place on its way the second one's is, both standing or at speed v
local function behind(first, second, v)
    local D = RowTeam.DEFAULTS
    return first.hitchOffset + first.trailerSpec.pivot + first.trailerRear + second.tractorFront
            + D.standstillGap + D.followGap + v + v * v / (2 * second.deceleration)
end

--- is the second one there when row i (cut to `cut` m) ends
function RowTeam:isNear(i, cut)
    local k = self.second
    if not self.rigDrivers then return true end
    local r = self.rows.rows[i]
    if not r.enters[k] or self.late[k] == i then return false end
    local there = r.length - behind(self.models[self.lead], self.models[k], 0)
    -- (several crews: only who comes round the corner with them; one further back asks for the end of the field itself)
    if self.ends and r.enters[k] - self:alongRow(k, i) > RowTeam.DEFAULTS.comesWith then return false end
    return there - self:alongRow(k, i) <= math.max(0, r.length - cut) / self.chopperWay.speed * RowTeam.DEFAULTS.chasing
end

--- Row i from now on (cut to `cut` m) and the turn after it. now: the one at the pipe leaves at once.
--- Of the ways for a turn that cost no planning (Rows.attempts) the quickest is taken, or the first that is quick
--- enough; only where none will do, the planned ones are tried one after the other.
--- -> true or nil, reason
function RowTeam:plan(i, cut, now)
    local rows, D = self.rows, RowTeam.DEFAULTS
    local r, n = rows.rows[i], rows.rows[i + 1]
    local lead, second = self.lead, self.second
    -- (one that waits for them further on is not behind the one at the pipe yet)
    local meets = second and self.meets[second]
    if second and (not r.enters[second] or meets and (now or meets.row ~= i)) then second = nil end
    local ready = meets and second and r.enters[second] + behind(self.models[lead], self.models[second], 0) or nil
    local crew = { lead, second and (now or self:isNear(i, cut)) and second or nil }
    local attempts, quick = Rows.attempts(r.corner)
    local refused, reason = {}, nil
    while true do
        local change
        if now then
            change = { from = lead, to = second, now = math.max(r.enters[lead], self:alongRow(lead, i)) + 1 }
        elseif self.field.gate and crew[2] then
            local function capacity(k) return rows.units[k].rig.trailerSpec.load.capacity end
            change = Changes.plan(rows.passes, { litresPerSquareMetre = self.litres, first = i, cut = cut, refused = refused, ready = ready, atEndOnly = self.atEndOnly,
                                                 capacity = { capacity(lead), capacity(second) },
                                                 fill = { self.fills[lead], self.fills[second] } })[i]
            if change then change.from, change.to = lead, second end
        end
        rows.others = change and self:onTheirWays(i, cut, lead,
                change.now and 0 or math.max(0, (change.at or r.length) - cut) / self.chopperWay.speed) or nil
        local perMetre = r.pass.width * self.litres
        local function fillAt(k, m)
            local from = k == lead and cut or change and k == change.to and (change.at or r.length) or math.huge
            return math.min(1, self.fills[k] + math.max(0, m - from) * perMetre / rows.units[k].rig.trailerSpec.load.capacity)
        end
        local best
        local function try(number, ahead)
            return rows:turn(i, { crew = crew, fillAt = fillAt, change = change, try = number, ahead = ahead })
        end
        local most = not n and 1 or (change or crew[2]) and quick or #attempts
        -- if the full one would come back against the next one: off the field the other way round, ahead of them
        for round = 1, change and 2 or 1 do
            for number = 1, best and 0 or most do
                if number > quick and best then break end
                local order
                local ok, why, off = try(number, round == 2)
                if ok then
                    for _, k in ipairs(r.after) do self.ways[k] = wayOf(rows.units[k].list, self.how[k]) end
                    if change then self.ways[lead] = wayOf(rows.units[lead].list, self.how[lead]) end
                    if n and r.after[1] then order, why = self:foresee(i, cut) else order = { slots = 0 } end
                end
                if not order then reason = why end
                if order and (not best or order.slots < best.order.slots) then
                    best = { order = order, try = number, ahead = round == 2 }
                end
                if off or best and (not best.order.moments
                        or best.order.slots <= #best.order.moments[1] + D.quickEnough) then break end
            end
        end
        if best then
            try(best.try, best.ahead)
            self.order[i] = best.order.moments and best.order or nil
            for _, k in ipairs(r.after) do
                self:newWay(k)
                if self.strands[k] then self.strands[k], rows.units[k].spot = nil, nil end
            end
            if change then self:newWay(lead) end
            self.late, self.planned[i] = {}, true
            -- the second one further behind, after the others
            if second and not crew[2] then self:follows(i, second) end
            self:besides(i)
            return true
        end
        if change and not now then
            refused[Changes.key(1, i, not change.at)] = true
        elseif crew[2] and not now then
            crew[2] = nil
        else
            return nil, reason
        end
    end
end

--- unloader k through the turn after row i after the others
function RowTeam:follows(i, k)
    local r, n = self.rows.rows[i], self.rows.rows[i + 1]
    local ok
    if n and n.rigStart then
        local ground = Obstacles.new(r.ground)
        for number = 1, #(Rows.attempts(r.corner)) do
            ok = self.rows:follow(i, k, number)
            if ok then
                self.ways[k] = wayOf(self.rows.units[k].list, self.how[k])
                ok = self:foreseeRig(i, k, r.length, onWay(self.ways[k], n, k, n.rigStart), ground)
            end
            if ok then break end
        end
    end
    if not ok then
        self.rows:backTo(i, k)
        self.rows:runOut(i, k)
        -- (it comes back to them from there: RowTeam:update)
        if n then self.rows:strands(i, k) end
    end
    self.strands[k] = not ok and n and i or nil
    self.late[k] = i
    self:newWay(k)
end

--- team.Beside for row i
function RowTeam:besides(i)
    local r, rigs = self.rows.rows[i], self.rigs
    local c = r.change
    self.team[i], self.teamOut[i] = nil, nil
    if not rigs then return end
    local atEnd = c and not c.at and not c.now and c.from or r.after[1]
    if atEnd and r.pass.opens then
        local chopper = self.chopper
        self.team[i] = Behind.new(chopper, rigs[atEnd], function() return (Pattern.along(r.pass, chopper.x, chopper.z)) end,
                function() return self:alongRow(atEnd, i) end)
    elseif atEnd then self.team[i] = Beside.new(self.chopper, rigs[atEnd], r.course, r.way) end
    if c and c.at then
        local out = Beside.new(self.chopper, rigs[c.from], r.course, r.wayOut)
        -- (out there the pipe reaches less far forwards and back)
        local lateral = r.wayOut.lateral + Rows.pullOut(rigs[c.from], rigs[c.to])
        local reach = self.chopper.pipe.reach - out.D.reachMargin
        out.maxBack = math.sqrt(math.max(0, reach * reach - lateral * lateral))
        self.teamOut[i] = out
    end
end

--- does unloader n stand or drive close behind the chopper where it loads there: rule A does not hold between the two
function RowTeam:isCloseBehind(n)
    local rows, k = self.rows.rows, self.lead
    -- (the full one, until they have gone on)
    if self.followers[n] == self.row then return true end
    if k ~= n then return false end
    if self.beside and rows[self.row].pass.opens then return true end
    -- (in the turn, until the chopper has got away from it)
    local before = rows[self.row - 1]
    if self.turning and before and before.pass.opens and self.rigDrivers[k]:sectionIndex() == before.rigSections[k] then
        local c, v = self.chopper, self.rigs[k]
        if (c.x - v.x) ^ 2 + (c.z - v.z) ^ 2 < (Behind.distance(c, v) + 8) ^ 2 then return true end
    end
    return false
end

--- which unloader is at the pipe (nil: none)
function RowTeam:rigAtPipe() return self.lead end

--- the one at the pipe drives off, the next one takes over
function RowTeam:change()
    self.free[self.lead] = self.row         -- (the turn whose order it is in)
    local change = self.rows.rows[self.row].change
    if change and change.follows then self.followers[self.lead] = self.row end
    self.before[self.lead] = change and not change.follows and not change.out or nil
    self.state[self.lead] = "leaving"
    -- (one that still waits for them further on has to come to the pipe first: RowTeam:comeBack)
    local second = self.second
    self.lead, self.second = not self.meets[second] and not self.strands[second] and second or nil, nil
end

--- a vehicle's outline and the room rule A asks for ahead of it, at speed v, on its way on
local function moment(v, reverse)
    local boxes, front = v:outline(), nil
    if v.kind == "chopper" then
        local b, h = boxes[1], boxes[2]
        front = reverse and { x = b.x, z = b.z, yaw = b.yaw + math.pi, front = v.bodyRear, width = h.width }
                or { x = v.x, z = v.z, yaw = v.yaw, front = v.headerAhead + v.headerDepth, width = h.width }
    else
        local w = math.max(v.tractorWidth, v.trailerWidth)
        local t = boxes[2]
        front = reverse and { x = t.x, z = t.z, yaw = t.yaw + math.pi, front = t.rear, width = w }
                or { x = v.x, z = v.z, yaw = v.yaw, front = v.tractorFront, width = w }
    end
    front.rear, front.width = 0, front.width + 2 * (RowTeam.DEFAULTS.sideMargin + RowTeam.DEFAULTS.offWay)
    return { boxes = boxes, front = front, section = nil, speed = math.abs(v.speed), decel = v.deceleration }
end

--- a vehicle driven in thought from (section, pose) on its driver's course until done(v, section, at): its moments,
--- nil where it comes too close to `ground` (world.Obstacles). after: moments only from there on (m, over all sections):
--- it starts before that, so its trailer is as it will be
local function foreseen(v, like, section, done, speed, capOf, ground, after)
    local starts = like.starts
    local D = RowTeam.DEFAULTS
    local d = Driver.new(v, like.course, { speed = speed, reverseSpeed = like.reverseSpeed, strictJoint = like.strictJoint,
                                           lateralAcceleration = like.lateralAcceleration })
    d.index = section
    -- (its way may cross itself on the headland: the place where it goes the way the vehicle faces)
    local near, best = 1, math.huge
    for k, p in ipairs(like.course.sections[section].points) do
        local dd = (p.x - v.x) ^ 2 + (p.z - v.z) ^ 2
        if dd < best and math.cos(p.yaw - v.yaw) > 0.9 then near, best = k, dd end
    end
    local q = Course.project(like.course.sections[section], v.x, v.z, near, 6)
    d.hint, d.projected = q.index, true
    -- (just come to its next section: at its start, d.s is still the last one's end)
    local function atNow() return (starts[d.index] or 0) + (d.projected and (d.s or q.s) or 0) end
    local out, t, nextT = {}, 0, 0
    while true do
        local cmd = d:update(0.05, { pose = v:pose(), trailer = v.trailerPose and v:trailerPose() or nil,
                                     speedCap = capOf(v, d.index, atNow()) })
        local over = done(v, d.index, atNow())
        if (t >= nextT - 1e-9 or over) and not (after and atNow() < after) then
            if #out == 0 then nextT = t end
            nextT = nextT + D.slot
            local sec = like.course.sections[math.min(d.index, #like.course.sections)]
            local m = moment(v, sec.reverse)
            m.section, m.at = d.index, atNow()
            out[#out + 1] = m
            if ground and not ground:outlineClear(m.boxes, D.clear) then return nil end
        end
        if over then break end
        if t > D.longest then return nil end
        v:step(0.05, cmd)
        t = t + 0.05
    end
    -- the room ahead: the places its front comes to within rule A's gap on the same section, straight on at its end
    for i, m in ipairs(out) do
        -- (as it needs it standing there, waiting; on the move rule A asks for more: traffic.Traffic brakes for that)
        local gap = D.standstillGap
        m.way = {}
        local left = gap            -- m of it beyond the end of the section
        for k = i, #out do
            local n = out[k]
            if n.section ~= m.section then break end
            local on = n.at - m.at
            if on <= gap then
                m.way[#m.way + 1] = n.front
                left = gap - on
            else
                -- (rule A goes along the way itself: in a bend that is inside of where the front points)
                left = 0
                if on > gap + m.front.front then break end
                m.way[#m.way + 1] = { x = n.front.x, z = n.front.z, yaw = n.front.yaw, front = 0.5, rear = 0.5,
                                      width = n.front.width }
            end
        end
        if left > 0 then
            local f = {}
            for key, val in pairs(m.way[#m.way]) do f[key] = val end
            f.front = f.front + math.min(left, D.standstillGap)
            m.way[#m.way + 1] = f
        end
    end
    return out
end

--- the pose at s (m, over all sections) on a way
local function poseAt(like, s, speed)
    local i = #like.starts
    while i > 1 and like.starts[i] > s do i = i - 1 end
    local pts = like.course.sections[i].points
    local k = math.max(1, math.min(#pts, math.floor((s - like.starts[i]) / 0.5 + 1.5)))
    while k > 1 and pts[k].s > s - like.starts[i] do k = k - 1 end
    while k < #pts and pts[k + 1].s <= s - like.starts[i] do k = k + 1 end
    return { x = pts[k].x, z = pts[k].z, yaw = pts[k].yaw, speed = speed }, i
end

--- unloader k in thought through the turn after row i, from `from` m along the row to `to` (m, over its whole way)
function RowTeam:foreseeRig(i, k, from, to, ground)
    local D, like = RowTeam.DEFAULTS, self.ways[k]
    local speed = self.chopperWay.speed
    from = onWay(like, self.rows.rows[i], k, from)
    local pose, section = poseAt(like, from - D.runUp, speed)
    return foreseen(self.makeRigs[k](pose), like, section, function(v, _, s)
        return s >= to - 0.5 and math.abs(v.speed) < 0.3
    end, D.turnSpeed, function(v, _, s)
        if s < from then return speed end
        return Beside.stopWithin(to - s, v.deceleration, D.reactionTime)
    end, ground, from)
end

--- who goes first where in the turn after row i: { who ("chopper" or which unloader), moments, need (team.TurnOrder) }
--- by place in the order: the chopper, the unloader at the pipe, the one behind it or the full one on its way off
function RowTeam:foresee(i, cut)
    local D = RowTeam.DEFAULTS
    local r, n = self.rows.rows[i], self.rows.rows[i + 1]
    local ground = Obstacles.new(r.ground)
    local speed = self.chopperWay.speed
    local moments = {}
    -- (the chopper's: its way is always the same)
    if not r.chopperMoments then
        local cx, cz = Pattern.at(r.pass, r.workTo)
        local c = self.makeChopper({ x = cx, z = cz, yaw = r.pass.yaw, speed = speed })
        local function before(v) return n.standAt - Pattern.along(n.pass, v.x, v.z) end    -- m to where it stands
        r.chopperMoments = foreseen(c, self.chopperWay, r.chopperSection, function(v, section)
            return section == n.chopperSection and before(v) <= 0.5 and before(v) > -3 and math.abs(v.speed) < 0.3
                    and math.cos(v.yaw - n.pass.yaw) > D.aligned
        end, speed, function(v, section)
            return section == n.chopperSection and math.cos(v.yaw - n.pass.yaw) > 0.7
                    and Beside.stopWithin(before(v), v.deceleration, D.reactionTime) or nil
        end)
        if not r.chopperMoments then return nil, "the chopper does not get round" end
    end
    moments[1] = r.chopperMoments
    -- the unloaders: from where they are when the chopper is at the end of the row (the first one may be in its bend
    -- already) to where they stand when it stands before the next one
    -- (a change at the end of the row: the one at the pipe is then the one behind it until here)
    local first, who, change = nil, { "chopper" }, r.change
    local atEnd = change and not change.at and not change.now
    for role, k in ipairs(r.after) do
        who[1 + role] = k
        local from = r.rigEnd + D.aheadOf
        local to = onWay(self.ways[k], n, k, n.rigStart)
        local own = self.models[k]
        if role == 1 then
            first = own
            if r.pass.opens then from = from - D.aheadOf - D.fallsBack end
            if atEnd then from = from - behind(self.models[change.from], own, speed) end
        else
            from, to = from - behind(first, own, speed), to - behind(first, own, 0)
        end
        moments[1 + role] = self:foreseeRig(i, k, from, to, ground)
        if not moments[1 + role] then return nil, "too close to the maize or the edge" end
    end
    -- (several crews: one that has pulled out to the side waits there until the crews have turned, team.Ends)
    if change and not change.follows and not (self.ends and change.out) then
        -- the full one on its way off, as far as it might be in their way
        local k = change.from
        local like = self.ways[k]
        local from = onWay(like, r, k, r.leavesAt) + (atEnd and D.aheadOf or 0)
        -- (changed within the row: it has been on its way for so long when the row ends)
        local since = atEnd and 0 or math.max(0, (r.length - (change.at or cut)) / speed - D.headStart
                - (change.now and (r.leavesAt - change.now) / speed or 0))
        local pose, section = poseAt(like, from - D.runUp, speed)
        local to = math.min(from + D.leaves + since * D.followSpeed, like.course.length - 1)
        local way = foreseen(self.makeRigs[k](pose), like, section, function(_, _, s) return s >= to end, D.followSpeed,
                function(_, _, s) return s < from and speed or nil end, nil, from)
        if not way then return nil, "the full one does not get off" end
        local rest = {}
        for m = math.floor(since / D.slot) + 1, #way do rest[#rest + 1] = way[m] end
        if #rest > 1 then who[#who + 1], moments[#moments + 1] = k, rest end
    end
    local order = TurnOrder.solve(moments, { unhurried = { [3] = true } })
    if not order then return nil, "no order in which all get through" end
    return { who = who, moments = moments, need = order.need, slots = order.slots }
end

--- the last of its moments it has come to, 0 before the first. One standing before a moment it may go to but not pass
--- counts as there (it stands `short` m before it; else the other one, waiting for it to get there, would wait for ever)
local function momentOf(moments, atNow)
    local k = 0
    while k < #moments and moments[k + 1].at <= atNow + 2 * RowTeam.DEFAULTS.short do k = k + 1 end
    return k
end

--- what the order of turn i allows the one at place p in it, the others where they are: m/s; its own moment, how many
--- but: a place that does not count
function RowTeam:allowed(i, p, but)
    local D, o = RowTeam.DEFAULTS, self.order[i]
    local function now(q)
        local who = o.who[q]
        if who == "chopper" then return at(self.chopperDriver, self.chopperWay.starts) end
        return at(self.rigDrivers[who], self.ways[who].starts)
    end
    local moments, need = o.moments[p], o.need[p]
    local atNow, others = now(p), {}
    for q = 1, #o.who do
        if q ~= p and q ~= but then
            others[q] = momentOf(o.moments[q], now(q))
            others[q] = math.max(1, others[q])      -- (in the turn all are past their first moments, or behind them)
        end
    end
    local k = 1
    while k < #moments do
        local may = true
        for q, m in pairs(others) do if need[k + 1][q] > m then may = false end end
        if not may then break end
        k = k + 1
    end
    local mine = momentOf(moments, atNow)
    if k == #moments then return math.huge, mine, #moments end
    local v = p == 1 and self.chopper or self.rigs[o.who[p] ]
    -- (with rule A's 1 s: the one it waits for may come into its way just beyond)
    return Beside.stopWithin(moments[k].at - atNow - D.short, v.deceleration, 1), mine, #moments
end

--- is an unloader on the lane beside the row
function RowTeam:onLane(k, row)
    local D, v = RowTeam.DEFAULTS, self.rigs[k]
    if not row.lanes[k] or self.rigDrivers[k]:sectionIndex() ~= row.rigSections[k] then return false end
    local along, aside = Pattern.along(row.pass, v.x, v.z)
    -- (not in the yard, that may lie in line with the lane)
    if along < -D.comesOnto or along > row.length + D.comesOnto then return false end
    return math.abs(aside - row.lanes[k]) < D.onLane and math.cos(v.yaw - row.pass.yaw) > D.aligned
end

--- how far a wagon's loading point is from where the pipe turns
local function fromPipe(chopper, rig, fill)
    local x, z = rig:loadPoint(fill)
    local b = chopper.pipe.behind
    return math.sqrt((x - chopper.x + math.sin(chopper.yaw) * b) ^ 2 + (z - chopper.z + math.cos(chopper.yaw) * b) ^ 2)
end

--- does the chopper harvest now (its header is down)
function RowTeam:working()
    local r = self.rows.rows[self.row]
    local a = Pattern.along(r.pass, self.chopper.x, self.chopper.z)
    return self.beside and a >= r.workFrom and a <= r.workTo
end

--- is an unloader where it ends: the second one behind the first one (that drives to the end of its way)
function RowTeam:isDone(k) return k == self.second and self.secondThere or false end

--- what unloader k is about: "pipe" (at the pipe), "behind" (behind the one at the pipe), "leaving" (off the field),
--- "yard", "coming" (back), "waiting" (beside the lane, for the crew to come by)
function RowTeam:doing(k)
    local state = self.state[k]
    if state == "coming" and self.meets[k] and math.abs(self.rigs[k].speed) < 0.05 then return "waiting" end
    if state ~= "crew" then return state end
    return k == self.lead and "pipe" or "behind"
end

--- does it stand in the yard, unloading or empty
function RowTeam:isInYard(k) return self.state[k] == "yard" end

---------------------------------------------------------------------------------------------------------------------
-- to the yard and back

--- is one more wagon needed: what stands from here on (row i, cut to `cut` m) does not go into the one at the pipe
function RowTeam:isNeeded(i, cut)
    if not self.lead then return true end
    local m2 = 0
    for j = i, #self.rows.rows do
        local r = self.rows.rows[j]
        m2 = m2 + r.pass.width * (r.length - (j == i and cut or 0))
    end
    return m2 * self.litres > (Changes.DEFAULTS.enough - self.fills[self.lead]) * self.models[self.lead].trailerSpec.load.capacity
end

--- is a full one still beside row i on its way out
function RowTeam:leavesBeside(i)
    local r = self.rows.rows[i]
    for k, v in ipairs(self.rigs) do
        if self:owns(k) and self.state[k] == "leaving" then
            local along, aside = Pattern.along(r.pass, v.x, v.z)
            if along > 0 and along < r.length and math.abs(aside) < 20 then return true end
        end
    end
    return false
end

--- where an empty one can wait for the crew to come by, the chopper in row i (cut to `cut` m): the first place it gets to
--- before them -> a way (Rows:wayBack), or nil; none where the one at the pipe will be full before that
function RowTeam:meetingPlace(k, i, cut)
    local D, rows, v = RowTeam.DEFAULTS, self.rows.rows, self.chopperWay.speed
    local own, lead = self.models[k], self.models[self.lead]
    local back, over = own.hitchOffset + own.trailerSpec.pivot, self.rows.D.waitsOn + self.rows.D.waitsIn + 1
    local litres = (D.fullAt - self.fills[self.lead]) * lead.trailerSpec.load.capacity
    local others = self:onTheirWays(i, cut, k)
    local starts = -cut / v                     -- s until the row begins
    for j = i, math.min(i + D.rowsAhead, #rows) do
        local r = rows[j]
        local perMetre = r.pass.width * self.litres
        -- (in its place before the row ends, in this one early enough for the turn to be planned again with it)
        local last = self.rows:canWait(j, k) and r.length - behind(lead, own, 0) - over - (j == i and D.lastPlace + 10 or 0)
                or -math.huge
        local full = (j == i and cut or 0) + litres / perMetre      -- (m of it cut when the one at the pipe is full)
        -- clear of where they turn into this row
        local first, circle = 0, j > 1 and not self.ends and self:turnPlace(j - 1)
        if self.ends then first = self.ends.D.margin + back + own.trailerRear + 2 end
        -- (not where a full one is on its way out beside the lane)
        if j == i and self:leavesBeside(i) then last = -math.huge end
        while circle and first <= last do
            local p = self.rows:waitingPlace(k, j, first)
            local there = { x = p.x, z = p.z, tx = p.x - math.sin(p.yaw) * back, tz = p.z - math.cos(p.yaw) * back }
            if (p.x - circle.x) ^ 2 + (p.z - circle.z) ^ 2 > (circle.r + 2) ^ 2
                    and (there.tx - circle.x) ^ 2 + (there.tz - circle.z) ^ 2 > (circle.r + 5) ^ 2 then break end
            first = first + 4
        end
        local along = j > i and first or math.max(first, cut + 30 * v)
        -- (too late for it once is too late for it as long as the chopper is in this row: not worked out again)
        local key = string.format("%d %d %d", k, i, j)
        for _ = 1, 3 do
            if along > last or self.tooLate[key] then break end
            if along > full - over - behind(lead, own, 0) then return nil end
            local w, met = self.rows:wayBack(k, j, along, rows[i].pass.standing, true, others)
            if not w then
                if not met then self.tooLate[key] = true end
                break
            end
            local early = starts + along / v - D.inTime - w.seconds
            if j > i then
                if math.min(early, starts - D.turnTakes - D.beforeTurn - w.seconds) >= 0 then return w end
                self.tooLate[key] = true
                break
            end
            if early >= 0 then return w end
            -- (further on: they come there later, it hardly takes longer)
            along = along - early / (1 / v - 1 / D.followSpeed) + 2
        end
        litres = litres - (r.length - (j == i and cut or 0)) * perMetre
        if litres <= 0 then return nil end
        starts = starts + r.length / v + D.turnTakes
    end
end

--- an empty one sets off, the chopper in row i: to wait for the crew, behind the one at the pipe, or to the pipe
--- -> true (or "later": not now); nil, reason
function RowTeam:comeBack(k, i, cut)
    local D, r = RowTeam.DEFAULTS, self.rows.rows[i]
    local places
    local others, clear = self:onTheirWays(i, cut, k), true
    if self.lead then
        local w = self:meetingPlace(k, i, cut)
        if w then
            self.rows:takeBack(k, w)
            self.state[k], self.second, self.meets[k], self.strands[k] = "coming", k, w, nil
            if w.row == i and self.planned[i] then self:follows(i, k) else self:newWay(k) end
            return true
        end
        -- (also where the one at the pipe will be full before that: to be behind it when it is)
        -- (any place will do: it keeps behind the one at the pipe already on its way there)
        places = { math.max(20, math.min(r.length - D.lastPlace, cut + self.chopperWay.speed * 30)), 20, 45, 0 }
    else
        local last = self.rows:place(k, self.fills[k], cut - self.rows.headerFront) - D.comesIn
        places = { last, last - 15, last - 40, 20 }
        for n = #places, 1, -1 do if places[n] > last + 0.1 then table.remove(places, n) end end
    end
    for _, along in ipairs(places) do
        local w, met = self.rows:wayBack(k, i, along, r.pass.standing, false, others)
        if met and not w then clear = false end
        if w then
            self.rows:takeBack(k, w)
            self.state[k], self.meets[k], self.strands[k] = "coming", nil, nil
            if self.lead then
                self.second = k
                if self.planned[i] then self:follows(i, k) else self:newWay(k) end
                return true
            end
            self.lead = k
            self:newWay(k)
            return self:plan(i, cut)
        end
    end
    -- (in somebody's way now: a little later)
    if not clear then return "later" end
    return nil, "no way back to the chopper"
end

--- who is on its way off the field or back, or will be soon, the chopper in row i (cut to `cut` m), all but unloader
--- `but`, seen `later` s from now: team.Round's others
function RowTeam:onTheirWays(i, cut, but, later)
    local out, r = {}, self.rows.rows[i]
    if not self.rigs then return out end
    for k, rig in ipairs(self.rigs) do
        local u, at = self.rows.units[k], nil
        local change = r.change
        if k ~= but and u.trace and (self.state[k] == "leaving" or self.state[k] == "coming") then
            -- where on it: the nearest place ahead
            local best, n = math.huge, u.traceAt
            for m = u.traceAt, #u.trace do
                local p = u.trace[m]
                local d = (p.x - rig.x) ^ 2 + (p.z - rig.z) ^ 2
                if d < best then best, n = d, m end
                if best < 25 and d > 900 then break end
            end
            best = math.sqrt(best)
            if best < 5 then u.traceAt = n end
            at = best < 5 and (n - 1) * Round.DEFAULTS.checkEvery or -best / 5
        elseif k ~= but and u.trace and change and change.from == k and self.planned[i] then
            at = -math.max(0, (change.at or r.length) - cut) / self.chopperWay.speed
        end
        if at then out[#out + 1] = { trace = u.trace, at = at + (later or 0) } end
    end
    return out
end

--- the circle round the turn after row i: where the crew turns
function RowTeam:turnPlace(i)
    local D, r = RowTeam.DEFAULTS, self.rows.rows[i]
    if not self.rows.rows[i + 1] then return nil end
    if not r.circle then
        local x, z = Pattern.at(r.pass, r.length + (r.corner and 4 or 8), r.corner and r.left * 10 or r.t * r.uNext / 2)
        r.circle = { x = x, z = z, r = r.corner and D.turnRoom or D.turnRoom - 6 + math.abs(r.uNext) / 2 }
    end
    return r.circle
end

local function inCircle(v, c)
    return (v.x - c.x) ^ 2 + (v.z - c.z) ^ 2 < c.r ^ 2 or (v.tx - c.x) ^ 2 + (v.tz - c.z) ^ 2 < (c.r + 5) ^ 2
end

--- m on its way until unloader k comes into the circle, nil beyond `far`
function RowTeam:metresTo(k, c, far)
    local d = self.rigDrivers[k]
    local sec = self.ways[k].course.sections[d.index]
    if not sec then return nil end
    local pts, m = sec.points, d.hint or 1
    local s0 = pts[m] and pts[m].s or 0
    local reach = (c.r + self.rigs[k].tractorFront) ^ 2
    while pts[m] and pts[m].s - s0 < far do
        if (pts[m].x - c.x) ^ 2 + (pts[m].z - c.z) ^ 2 < reach then return pts[m].s - s0 end
        m = m + 2
    end
end

--- unloader k stands somewhere on its way back, and that leads to where the crew is not any more: another way from there
function RowTeam:looksAgain(k, i, cut)
    local D, G, rig, u = RowTeam.DEFAULTS, self.field.gate, self.rigs[k], self.rows.units[k]
    if self.state[k] ~= "coming" or not u.toRow or math.abs(rig.speed) > 0.05 then return end
    local r = self.rows.rows[i]
    -- (or it was to wait further on, and has become the one the chopper stands and waits for)
    local past = k == self.lead and not self.beside and r.enters[k]
            and r.enters[k] > self.rows:place(k, self.fills[k], cut - self.rows.headerFront) + 3
            and self:alongRow(k, i) < r.enters[k]
    if not past and not (u.toRow < i and self.ends:stops(self, k)) then return end
    local on = (rig.x - G.x) * math.sin(G.yaw) + (rig.z - G.z) * math.cos(G.yaw)
    local aside = (rig.x - G.x) * math.cos(G.yaw) - (rig.z - G.z) * math.sin(G.yaw)
    -- (straight, along a side of the field; on the road: in its lane before the gate)
    local road = on > 0
    if math.cos(rig.trailerYaw - rig.yaw) < D.aligned or math.abs(math.sin(2 * rig.yaw)) > 0.1
            or self.time < (self.lookedAt[k] or 0) then return end
    if road and (math.abs(aside - Round.DEFAULTS.roadLane) > 0.6 or math.cos(rig.yaw - G.yaw) > -D.aligned
            or on < 8 or on > Round.DEFAULTS.yard - 22) then return end
    self.lookedAt[k] = self.time + D.again
    local lead, second = self.lead, self.second
    u.stands = { pose = { x = rig.x, z = rig.z, yaw = rig.yaw }, road = road, section = self.rigDrivers[k]:sectionIndex(),
                 s = self.rigDrivers[k].s or 0 }
    if k == lead then self.lead = nil elseif k == second then self.second = nil else u.stands = nil; return end
    if self:comeBack(k, i, cut) ~= true and self.state[k] == "coming" and u.stands then
        self.lead, self.second, u.stands = lead, second, nil
    end
end

--- for team.Ends: m until the chopper is at the end of its row; the unloaders that turn with it; the others that work for
--- it and drive on their own; m on its way until one (or "chopper") comes where inside(x, z), nil beyond `far`
function RowTeam:toEnd()
    local r = self.rows.rows[self.row]
    return r.length - (Pattern.along(r.pass, self.chopper.x, self.chopper.z))
end
function RowTeam:isSure()
    local k, r = self.lead, self.rows.rows[self.row]
    return self.beside and k ~= nil and not r.change and self.fills[k] + math.max(0, r.length - self.cut) * r.pass.width * self.litres
            / self.models[k].trailerSpec.load.capacity < 0.99
end
function RowTeam:isWithThem(k)
    if k == self.lead then return self.state[k] == "crew" end
    return k == self.second and self.state[k] == "crew" and not self.late[k] and not self.meets[k]
            and not self.strands[k]
end
function RowTeam:members()
    local out = {}
    for k in ipairs(self.rigs) do if self:owns(k) and self:isWithThem(k) then out[#out + 1] = k end end
    return out
end
function RowTeam:others()
    local out = {}
    for k in ipairs(self.rigs) do
        if self:owns(k) and self.state[k] ~= "yard" and not self:isWithThem(k) then out[#out + 1] = k end
    end
    return out
end
--- is unloader k one of those whose places among each other this crew works out (beside each other, in the turn, behind
--- each other in a lane): the others give way to each other as anyone (traffic.Traffic)
function RowTeam:isOrdered(k)
    return k == self.lead or k == self.second or self:isAheadOfThem(k) or self.followers[k] ~= nil
end

--- places on the rest of unloader k's way, 2 m apart; inside(x, z): only those
function RowTeam:restOfWay(k, inside)
    local out, d = {}, self.rigDrivers[k]
    local from = d.projected and d.hint or 1
    for i = d.index, #self.ways[k].course.sections do
        local pts = self.ways[k].course.sections[i].points
        for m = from, #pts, 4 do
            if not inside or inside(pts[m].x, pts[m].z) then out[#out + 1] = pts[m] end
        end
        from = 1
    end
    return out
end

--- do unloader k and another crew's n drive against each other where inside(x, z) on the rest of their ways
function RowTeam:against(k, other, n, inside)
    local D = RowTeam.DEFAULTS
    local theirs = other:restOfWay(n, inside)
    for _, p in ipairs(self:restOfWay(k, inside)) do
        for _, q in ipairs(theirs) do
            if (p.x - q.x) ^ 2 + (p.z - q.z) ^ 2 < D.meetApart ^ 2 and math.cos(p.yaw - q.yaw) < -0.3 then return true end
        end
    end
    return false
end

--- is unloader k in the row the crew is in, behind the one at the pipe
function RowTeam:isBehindThem(k)
    local r = self.rows.rows[self.row]
    return k == self.second and self.lead ~= nil and not self.turning and not self.meets[k] and r.enters[k] ~= nil
            and self:alongRow(k, self.row) > r.enters[k] - 5
end

--- does full unloader k drive on ahead of its crew, in their lane: they cannot turn before it is out of their way
function RowTeam:isAheadOfThem(k)
    return self.state[k] == "leaving" and self.before[k] or false
end
function RowTeam:box(k) return self.rigs[k] end
function RowTeam:ahead(who, inside, far)
    local driver = who == "chopper" and self.chopperDriver or self.rigDrivers[who]
    local way = who == "chopper" and self.chopperWay or self.ways[who]
    local front = who == "chopper" and self.chopper.headerAhead + self.chopper.headerDepth or self.rigs[who].tractorFront
    local i, m = driver.index, driver.projected and driver.hint or 1
    local done = 0
    while way.course.sections[i] do
        local pts = way.course.sections[i].points
        local s0 = pts[m] and pts[m].s or 0
        while pts[m] do
            local d = done + pts[m].s - s0
            if d > far + front then return nil end
            if inside(pts[m].x, pts[m].z) then return math.max(0, d - front) end
            m = m + 2
        end
        done, i, m = done + math.max(0, (pts[#pts] and pts[#pts].s or 0) - s0), i + 1, 1
    end
end

--- several crews: what team.Ends allows -> the most the chopper may drive
function RowTeam:keepToEnds(speeds)
    local D, ends, chopperSpeed = RowTeam.DEFAULTS, self.ends, math.huge
    if ends:holds(self) then
        chopperSpeed = Beside.stopWithin(self:toEnd() - D.holdAt, self.chopper.deceleration, D.reactionTime)
    end
    local room = ends:room(self, "chopper")
    if room < math.huge then
        chopperSpeed = math.min(chopperSpeed, Beside.stopWithin(room - 2, self.chopper.deceleration, D.reactionTime))
    end
    for k, rig in ipairs(self.rigs) do
        if self:owns(k) then
            room = ends:room(self, k)
            if room < math.huge then speeds[k] = math.min(speeds[k], Beside.stopWithin(room - 2, rig.deceleration, 1)) end
        end
    end
    return chopperSpeed
end

--- nobody else where the crew turns, one at a time at the gate -> the most the chopper may drive
function RowTeam:keepClear(speeds, along)
    if self.ends then return self:keepToEnds(speeds) end
    local D, rows = RowTeam.DEFAULTS, self.rows.rows
    local z = self.turning and self.row - 1 or self.row
    local circle, order, chopperSpeed = self:turnPlace(z), self.order[z], math.huge
    local toEnd = rows[self.row].length - along
    local function wait(k, room)
        speeds[k] = math.min(speeds[k], Beside.stopWithin(room - 2, self.rigs[k].deceleration, 1))
    end
    for k in ipairs(self.rigs) do
        local away = self.state[k] == "leaving" or self.state[k] == "coming"
        local inOrder = false
        for _, w in ipairs(order and order.who or {}) do if w == k then inOrder = true end end
        if circle and (away or self.late[k] == z) and not inOrder and k ~= self.lead then
            -- (on its lane behind the crew it is in nobody's way)
            local onRow = self.late[k] == z and self:alongRow(k, z) > rows[z].enters[k] - 5
            if inCircle(self.rigs[k], circle) then
                if not onRow and not self.turning then
                    -- it is there already: the crew waits before the end of the row
                    chopperSpeed = Beside.stopWithin(toEnd - D.holdAt, self.chopper.deceleration, D.reactionTime)
                end
            -- (the chopper stands without a wagon at its pipe: they do not come there yet)
            elseif self.turning or onRow or self.beside and self.chopper.speed > 0.1
                    and toEnd < D.holdAt + self.chopperWay.speed * 14 then
                local room = self:metresTo(k, circle, D.looksAhead)
                if room then wait(k, room) end
            end
        end
        local G = self.field.gate
        if G and away then
            self.gate = self.gate or { x = G.x, z = G.z, r = D.gateRoom }
            local there = inCircle(self.rigs[k], self.gate)
            local room = not there and self:metresTo(k, self.gate, 25) or nil
            if there or room then
                self.gateOf = self.gateOf or k
                if self.gateOf ~= k and room then wait(k, room) end
            elseif self.gateOf == k then
                self.gateOf = nil
            end
        elseif self.gateOf == k then
            self.gateOf = nil
        end
    end
    return chopperSpeed
end

--- what is to be planned now, the chopper in row i (cut to `cut` m): the row it has come into; the one at the pipe full
--- where no change is planned; the second one come up
function RowTeam:planRow(i, cut)
    local D, r, lead, second = RowTeam.DEFAULTS, self.rows.rows[i], self.lead, self.second
    local function plan(now)
        local ok, why = self:plan(i, cut, now)
        self.stuck = not ok and string.format("row %d: %s", i, tostring(why)) or nil
        return ok
    end
    if not self.planned[i] and not (self.stuck and self.time < (self.lookAgain or 0)) then
        if not plan() then self.lookAgain = self.time + D.again end
    end
    if not self.planned[i] or not self.field.gate then return end
    -- (a change is planned: within the row that sees to a full one itself; at its end: unless it is full before that)
    if r.change and r.change.from == lead
            and (r.change.at or self.fills[lead] < Beside.DEFAULTS.fullFill and not self.halts) then return end
    local here = self:alongRow(lead, i)
    if r.bendFrom and here > r.bendFrom - 3 and not self.halts then return end
    -- (soon it begins to turn, and the wagon will not hold the rest of the row)
    local perMetre = r.pass.width * self.litres / self.rigs[lead].trailerSpec.load.capacity
    local soon = r.bendFrom and here > r.bendFrom - 12 and self.fills[lead] + (r.length - cut) * perMetre > 0.999
    if self.fills[lead] >= Beside.DEFAULTS.fullFill or soon or self.halts then
        -- (the chopper stands first: what it harvests until then goes into this wagon)
        self.halts = true
        if self.chopper.speed > 0.02 then return end
        local ok = plan(true)
        self.halts = not ok
        if not ok and second then
            -- (no way for the two of them through the next turn together: the full one off on its own, then the next one)
            self.second = nil
            ok = plan(true)
            self.second = second
            if ok then
                self:change()
                self.beside, self.halts = false, false
                if self.lead then plan() end
                return
            end
        end
        if ok then
            self:change()
            self.beside = false
        end
    elseif second and self.late[second] == i and r.enters[second] and self.tried ~= i and r.length - cut > D.lastPlace
            and self:alongRow(second, i) > r.enters[second]
            and here - self:alongRow(second, i) < behind(self.rigs[lead], self.rigs[second], self.chopper.speed) + 10 then
        self.late, self.tried = {}, i
        plan()
    end
end

---------------------------------------------------------------------------------------------------------------------

--- fills: by unloader (0..1); dt: s since the last time -> the chopper's speed and the unloaders' (a table by
--- unloader, its own) (m/s)
function RowTeam:update(fills, dt)
    local D, c, speeds = RowTeam.DEFAULTS, self.chopper, self.rigSpeeds
    local rows = self.rows.rows
    self.fills, self.time = fills, self.time + dt
    local r = rows[self.row]
    local along = Pattern.along(r.pass, c.x, c.z)
    if self.beside and along > r.workTo then
        self.beside = false
        if rows[self.row + 1] then
            local C = r.change
            if C and self.lead == C.from and not C.at and not C.now then self:change() end
            self.row, self.turning = self.row + 1, true
            r = rows[self.row]
            along = Pattern.along(r.pass, c.x, c.z)
        else
            self.over = true
            if self.ends then
                -- (off the field, whoever still works for it: each to the end of its way beside the row first)
                for k in ipairs(self.rigs) do
                    if self:owns(k) and (self.state[k] == "crew" or self.state[k] == "coming") then
                        self.state[k], self.ending[k] = "leaving", true
                        self.meets[k], self.late[k], self.strands[k] = nil, nil, nil
                    end
                end
                self.lead, self.second = nil, nil
            end
        end
    end
    local i = self.row
    -- (forwards on its way to the maize; without reversing the whole turn is one section: facing into the row)
    local intoRow = self.chopperDriver:sectionIndex() == r.chopperSection and math.cos(c.yaw - r.pass.yaw) > 0.7
    if not self.beside and not self.over and self.lead then
        self.beside = intoRow and self:onLane(self.lead, r)
        if self.beside then self.turning = false end
    end
    local cut = math.max(0, along + self.rows.headerFront)
    self.cut = cut
    if self.beside then self:planRow(i, cut) end

    for k, rig in ipairs(self.rigs) do if self:owns(k) then
        local finished = self.rigDrivers[k]:isFinished()
        local meets = self.meets[k]
        if self.ending[k] and finished then
            -- (its way beside the last row has ended: off the field)
            finished = false
            if math.abs(rig.speed) < 0.01 and self.time >= (self.tryAgain or 0) then
                self.rows.others = nil
                local ok, why = self.rows:goesHome(k)
                self.stuck = not ok and why or nil
                if ok then self.ending[k] = nil; self:newWay(k) else self.tryAgain = self.time + D.again end
            end
        end
        if meets and meets.row <= i and self:alongRow(k, meets.row) > meets.along + 1 then
            self.meets[k], meets, self.rows.units[k].spot = nil, nil, nil
        end
        if self.state[k] == "leaving" and finished then self.state[k], self.free[k], self.followers[k] = "yard", nil, nil end
        if self.state[k] == "coming" and r.enters[k] and (k == self.lead or k == self.second)
                and self:alongRow(k, i) > r.enters[k] then self.state[k] = "crew" end
        if self.ends and not self.turning and intoRow and not self.over then self:looksAgain(k, i, cut) end
        local idle = self.state[k] == "yard" and finished and fills[k] <= 0.001 and math.abs(rig.speed) < 0.01
                or (meets or self.strands[k]) and not self.lead
        -- (the one behind them has no way round the corner they have gone round: from there to where they will be)
        if self.strands[k] and k == self.second and self.strands[k] < i and finished and math.abs(rig.speed) < 0.01 then
            self.second, idle = nil, true
        end
        if idle and not self.over and not self.second and not self.turning and intoRow
                and self.time >= (self.tryAgain or 0) and self:isNeeded(i, cut) then
            local ok, why = self:comeBack(k, i, cut)
            self.stuck = not ok and why or nil
            if ok ~= true then self.tryAgain = self.time + D.again end
        end
    end end

    local lead, next2 = self.lead, self.second
    local rig, rigDriver, second = self.rigs[lead], self.rigDrivers[lead], self.rigs[next2]
    local chopperSpeed = math.huge
    for k in ipairs(self.rigs) do if self:owns(k) then speeds[k] = D.followSpeed end end
    for k, turn in pairs(self.free) do
        local o = self.order[turn]
        for p, w in ipairs(o and o.who or {}) do
            if w == k then speeds[k] = math.min(D.followSpeed, (self:allowed(turn, p))) end
        end
    end
    for k, j in pairs(self.followers) do
        if self.row > j and self:alongRow(k, j) > rows[j].length then self.followers[k] = nil end
        -- behind whoever is last of the others in that lane, as rule A has it
        local last = next2 and not self.meets[next2] and rows[j].enters[next2] and next2 or lead
        if last and rows[j].enters[last] then
            local ahead = self:alongRow(last, j) - self:alongRow(k, j)
            speeds[k] = math.min(speeds[k], Beside.stopWithin(ahead - behind(self.rigs[last], self.rigs[k], 0),
                    self.rigs[k].deceleration, 1))
        elseif self.row == j then
            speeds[k] = 0
        end
    end
    if lead then
        -- (beside: team.Beside says)
        speeds[lead] = self.beside and math.huge or self.state[lead] == "coming" and D.followSpeed or D.turnSpeed
    end
    if lead and not self.beside and not self.turning and r.enters[lead] then
        -- it comes to the standing chopper: to its place at the pipe, not past it
        local place = self.rows:place(lead, fills[lead], along - Beside.DEFAULTS.back)
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(place - self:alongRow(lead, i), rig.deceleration, 1))
    end
    if second then
        -- closing up on the first one, both measured along their ways beside this row: where the first one is hidden
        -- round a bend too (traffic.Traffic sees it only once it is in its way)
        local j, meets = i, self.meets[next2]
        if not meets and not (r.enters[next2] and r.enters[lead]) then j = i - 1 end
        if meets then
            -- on to where it waits, and no further before the one at the pipe has gone by there
            speeds[next2] = math.min(D.followSpeed, Beside.stopWithin(meets.along - self:alongRow(next2, meets.row),
                    second.deceleration, 1))
            j = meets.row == i and i or 0
        end
        if rows[j] and rows[j].enters[next2] and rows[j].enters[lead] then
            local ahead = self:alongRow(lead, j) - self:alongRow(next2, j)
            -- (rule A: 1 s and the braking distance on top of the gap standing)
            local after = math.min(D.followSpeed, Beside.stopWithin(ahead - behind(rig, second, 0), second.deceleration, 1))
            speeds[next2] = meets and math.max(after, speeds[next2]) or after
        end
    end
    -- the last row: the second one ends behind the first one's end
    if second and i == #rows then
        local room = self.ways[next2].course.length - behind(rig, second, 0) - at(self.rigDrivers[next2], self.ways[next2].starts)
        speeds[next2] = math.min(speeds[next2], Beside.stopWithin(room, second.deceleration, D.reactionTime))
        -- (or stands behind the first one, wherever that has ended)
        self.still = self.over and math.abs(second.speed) < 0.05 and (self.still or 0) + dt or 0
        self.secondThere = self.still > 0 and (room < 2 * D.short or rigDriver:isFinished() and (speeds[next2] < 0.1 or self.still > 5))
    end
    --- what the turn before this row allows the one at place p of its order
    local o = self.order[i - 1]
    local function limit(p, but)
        local v, mine, last = self:allowed(i - 1, p, but)
        if p == 1 then
            chopperSpeed = math.min(chopperSpeed, v)
        else
            local k = o.who[p]
            if self.state[k] ~= "crew" then return end
            if not but and mine >= 1 and mine < last then v = math.min(v, D.turnSpeed) end
            speeds[k] = math.min(speeds[k], v)
        end
    end
    local ordered = false
    for _, w in ipairs(o and o.who or {}) do if w == lead and not self.late[lead] then ordered = true end end
    if not ordered and self.turning and lead and rows[i - 1] and rows[i - 1].enters[lead]
            and not (intoRow and along > r.standAt - 1.5) then
        -- (it came up to the pipe too late to be in an order with the chopper: after it)
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(rows[i - 1].length + D.afterIt - self:alongRow(lead, i - 1),
                rig.deceleration, 1))
    end
    -- (an order with one that is gone holds nobody)
    if o and self.turning and lead and not ordered then o = nil end
    -- (the second one may still be in the turn when the others are in the row)
    if o then
        limit(1, self.beside and 2 or nil)
        if o.who[2] then limit(2, self.beside and 1 or nil) end
        if o.who[3] then limit(3) end
    end
    chopperSpeed = math.min(chopperSpeed, self:keepClear(speeds, along))
    if self.halts then chopperSpeed = 0 end
    if self.over then return chopperSpeed, speeds end
    if not lead then return 0, speeds end
    -- (until the chopper sets off into the maize: no further than its place; a planned way may go past it first and
    -- reverse to it)
    if along < r.standAt + 0.5 and r.rigStart and self:onLane(lead, r) then
        local room = r.rigStart - Pattern.along(r.pass, rig.x, rig.z)
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(room, rig.deceleration, D.reactionTime))
    end

    local before = math.huge        -- how fast it may come up to the maize
    if intoRow then before = Beside.stopWithin(r.standAt - along, c.deceleration, D.reactionTime) end
    if not self.beside then
        return math.min(before, chopperSpeed), speeds
    end
    if not self.team[i] then return math.min(before, chopperSpeed), speeds end
    local out = r.change and lead == r.change.from and self.teamOut[i]
    if out then
        -- the one at the pipe is the one that leaves in this row
        local cc, cr = out:update(fills[lead])
        local full = fills[lead] >= out.D.fullFill
        speeds[lead] = full and D.followSpeed or math.min(cr, speeds[lead])
        if full or along >= r.from then
            -- the next one up to the pipe (traffic.Traffic keeps it behind the full one until that is out of its way)
            local nc, nr, _, reached = self.team[i]:update(fills[next2])
            speeds[next2] = nr
            if reached and (full or fromPipe(c, second, fills[next2]) < fromPipe(c, rig, fills[lead])) then
                self:change()
                cc = nc
            end
        end
        return math.min(math.max(cc, before), chopperSpeed), speeds
    end
    local cc, cr = self.team[i]:update(fills[lead])
    speeds[lead] = math.min(cr, speeds[lead])
    -- (no further than where the order of the next turn begins before it does)
    local nextTurn = self.order[i]
    if nextTurn and nextTurn.who[2] == lead then
        local room = nextTurn.moments[2][1].at - at(rigDriver, self.ways[lead].starts)
                + (r.pass.opens and D.fallsBack + D.aheadOf or 0)
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(room, rig.deceleration, D.reactionTime))
    end
    return math.min(math.max(cc, before), chopperSpeed), speeds
end

return RowTeam
