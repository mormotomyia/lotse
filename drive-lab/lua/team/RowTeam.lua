--[[
drive-lab - team.RowTeam (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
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
RowTeam:workOut works out a row and the turn after it when the chopper comes into it, from how full the wagons are and who
is there; again when the one at the pipe leaves unexpectedly or the next one has come up behind it.

Where the wagon at the pipe is full (team.Changes) the next one takes over, features/change_wagons.feature: within a row
the full one's way leads it out to the side, the pipe still over it, and the next one drives up past it; as soon as
its wagon is the nearer one to the pipe, that fills it (the game chooses so itself: notes/pipe-reach.md). At a row's end
the next one is the one at the pipe from there on. Either way the full one is in the order of the turn after that row as
it drives off. Full before that (or with nobody behind it): it leaves at once, the chopper stands until the next one is
at the pipe. With nobody behind it that is before the end of the row already if it would not last until the crew is well
into the next one (RowTeam:canTurn): at the very beginning of a row nobody gets to a chopper without a wagon.

The full one unloads in the yard and comes back, if what stands does not go into the wagon at the pipe
(features/silo_trips.feature). On its way it is alone (team.Alone): it goes where the crew will be, not where it is: beside the lane
of this row further on or of one of the next ones it waits until the one at the pipe has gone by, and drives in behind
it. Where there is no such place it drives after them: until it has come up it is not in the order of a turn and goes
through it after the others. Nobody at the pipe: it goes there itself, if it is waiting somewhere already from there.
Where the crew turns nobody else drives in (RowTeam:keepClear): one circle round each turn. It is the crew's while they
turn; anyone else waits before it, or if one is in it already, the chopper waits before the end of the row. At the gate:
one at a time.
They are a team all the time (traffic.Traffic: their ways beside each other are no merge); rule A holds between them.

Nothing that takes long is worked out in one frame (features/no_stutter.feature, team.Thinking): RowTeam:workOut on a draft
of the rows, RowTeam:take once it is done. Until then they drive on by what holds: straight along the row (or by the
plan there was), the chopper not up to the end of the row. Has the one at the pipe come further by then than where the
new way leaves the old one, it is worked out once more.
]]
local Beside = require("team.Beside")
local Behind = require("team.Behind")
local Changes = require("team.Changes")
local Rows = require("team.Rows")
local Round = require("team.Round")
local Alone = require("team.Alone")
local Ends = require("team.Ends")
local Pattern = require("team.Pattern")
local TurnOrder = require("team.TurnOrder")
local Thinking = require("team.Thinking")
local Driver = require("drive.Driver")
local Obstacles = require("world.Obstacles")
local Course = require("drive.Course")

local RowTeam = {}
RowTeam.__index = RowTeam
RowTeam.DEFAULTS = {
    roundGap = 8,               -- m more a full one keeps behind the others on the headland's first round
    roundChopper = 1,           -- m: at the end of the work a way off the field keeps so far from the standing chopper
    behindFull = 3.3,           -- m/s, the next one behind a full one that leaves by the gate after the headland's first round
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
    holds = 0.985,              -- so full at most at the end of a row before such a bend, as reckoned: it is never quite as reckoned
    bendSpeed = 2,              -- m/s, the chopper in a bend through the maize
    lastsPast = 45,             -- m of the next row it has to hold where that begins in a bend through the maize: nobody gets past
                                -- anybody there, or to a chopper in it ...
    changesBefore = 48,         -- ... and m before the corner the chopper stops to change on the headland's first round, if it would
                                -- not last `lastsRound` m of the next row: there the next one is on its own side of the lane again
    lastsRound = 60, lastsTo = 0.98,
    lastsFor = 8,               -- m of the next row the wagon at the pipe has to hold too, with nobody behind it: another one
                                -- can get behind the chopper there; ...
    lastsOut = 22,              -- ... several crews: the chopper is out of the end of the field (team.Ends), the others can use it
    looksAhead = 45,            -- m ahead on its way one looks for such a place
    gateRoom = 20,              -- m round the gate where only one drives at a time
    inTrack = 8,                -- m from the end of the track in: there one waits
    gateWay = 60, offTheWay = 3.6,  -- m on along the way of the one that has it; so far from that the next one waits, middle to middle
    crewAtGate = 25,            -- m more round it: the crew is so near it on the first rounds of the headland, one that comes waits
    crewComes = 25,             -- ... and m more while the chopper has still to come by it: sooner than one gets across its lanes
    meetApart = 4.6,            -- m between the middles of two that pass each other, at least
    again = 5,                  -- s until a way back is looked for again where there was none
    rowsAhead = 3,              -- that many rows on it may wait for the crew
    inTime = 5,                 -- s it is there before them, at least
    beforeTurn = 20,            -- s ... where it has to get past the place they turn at before they come there
    turnTakes = 22,             -- s from the end of a row to the beginning of the next one, about
    fullAt = 0.97,              -- the one at the pipe drives off about then
    fallsBehind = 1.2, fallsBehindSlack = 0.2,  -- m further back the one behind the chopper keeps before it leaves alone;
                                -- m of the pipe's reach kept in hand; ...
    fallsFrom = 0.93, fallsAfter = 10,          -- ... from so full on, so many m after it has come onto its lane
    thinksFor = 1,              -- s a way back takes to work out, about
}
local STEP_UNITS, POINTS_A_UNIT = 3, 8     -- of work a step driven in thought is; points of a course a unit is (team.Thinking)
local LOOKS_A_UNIT = 40                     -- points of a course looked at (the nearest one) a unit is

--- each section's start along the whole way
local function startsOf(course)
    local out, s = {}, 0
    for i, sec in ipairs(course.sections) do out[i] = s; s = s + sec.length end
    return out
end

--- a section's course, kept as long as the section is: most of a way is the same as before (Rows: points are only added)
local courses = setmetatable({}, { __mode = "k" })
local SLICED = { yield = function(steps) Thinking.spend(steps / POINTS_A_UNIT) end, yieldEvery = 400 }
local function courseOf(sections)
    local course = { sections = {}, length = 0 }
    for i, sec in ipairs(sections) do
        local known = courses[sec]
        if not known or known.points ~= #sec.points then
            -- (sec.course: worked out already, a way by road: team.Trips)
            known = { points = #sec.points, section = sec.course or Course.new({ sec }, SLICED).sections[1] }
            courses[sec] = known
        end
        known.section.goesOn = sec.goesOn or sec.course ~= nil
        -- (the chopper's bend through the maize: it steers for the curvature where it is, drive.Driver)
        known.section.lead = sec.lead
        course.sections[i], course.length = known.section, course.length + known.section.length
    end
    return course
end

local function wayOf(sections, how)
    local like = {}
    for k, v in pairs(how or {}) do like[k] = v end
    like.course = courseOf(sections)
    like.starts = startsOf(like.course)
    return like
end

--- The unloaders, one pool for all crews on a field: makeRigs (by unloader: make(pose)), opts as RowTeam.prepare.
--- owner (by unloader): the crew it works for, nil: nobody's, in the yard; called: it is to set off for its crew
function RowTeam.newPool(makeRigs, opts)
    local pool = { makeRigs = makeRigs, how = opts.rigs or {}, models = {}, fills = {}, state = {}, ways = {}, zeroS = {},
                   speeds = {}, units = {}, owner = {}, called = {}, atSilo = {}, thinking = Thinking.new(opts.thinking) }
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
    local self = RowTeam.newCrew(field, makeChopper, makeRigs, opts)
    if not opts.crew then
        for k = self.second and 3 or 2, #self.makeRigs do
            if opts.stand and opts.stand[k] then
                -- (where it stands: in the game the rigs stand where the player has left them)
                self:waitsWhereItStands(k, opts.stand[k])
            elseif self.rows.passes[1].entry and field.gate.road then
                -- (by road, from the silo: team.Trips)
                self.state[k] = "yard"
                self.pool.atSilo[#self.pool.atSilo + 1] = k
            else
                self:waitsInYard(k)
            end
            self.pool.owner[k] = self
        end
    end
    self.rows:setOff(self.lead, self.second, self.fills[self.lead])
    local ok, reason = self:plan(1, 0)
    if not ok then return nil, { row = 1, reason = reason } end
    return self
end

function RowTeam.newCrew(field, makeChopper, makeRigs, opts)
    local self = setmetatable({}, RowTeam)
    local at0 = { x = 0, z = 0, yaw = 0 }
    local pool = opts.pool or RowTeam.newPool(makeRigs, opts)
    self.pool, self.field, self.bed, self.makeChopper, self.makeRigs, self.how = pool, field, field.bed, makeChopper,
            pool.makeRigs, pool.how
    self.models, self.fills = pool.models, pool.fills
    self.litres = field.expected or field.litresPerSquareMetre or 10
    self.rows = Rows.new(field, makeChopper(at0), self.models, nil, pool.units)
    self.chopperWay = wayOf(self.rows.chopper, opts.chopper)
    self.order, self.team, self.teamOut, self.planned, self.free, self.tooLate = {}, {}, {}, {}, {}, {}
    self.called = nil                       -- (the one on its way to this crew alone: team.Alone)
    self.thinks = nil                       -- (the row being worked out: RowTeam:think)
    self.outdated = nil                     -- (the row is to be worked out again: who is in the crew has changed)
    self.looks = {}                         -- (by unloader: the way being worked out for it alone: RowTeam:looksFor)
    self.ending = {}                        -- (several crews: the bed is done, off the field from where its way ends)
    self.before = {}                        -- (full ones that drive on ahead of the others in their lane)
    self.followers = {}                     -- (full ones in the lane between two beds, behind the others: in which row)
    self.goRound = {}                       -- (full ones behind the others on the first round of the headland, to its end: since which row)
    self.outward = {}                       -- (full ones of those that leave the field outward over its edge once the others are by)
    self.state, self.ways, self.zeroS, self.rigSpeeds = pool.state, pool.ways, pool.zeroS, pool.speeds
    self.row, self.beside, self.time, self.cut = 1, true, 0, 0
    -- (a field by a road with nothing cut: there is room for one behind the chopper before the gate)
    local alone = self.rows.passes[1].entry and field.gate.road
    local crew = opts.crew or { 1, not alone and pool.makeRigs[2] and 2 or nil }
    self.lead, self.second = crew[1], crew[2]
    for _, k in ipairs(crew) do pool.state[k], pool.owner[k] = "crew", self end
    -- (round the first round of the headland there is no way off the field before its end)
    self.atEndOnly, self.never = {}, {}
    for i, r in ipairs(self.rows.rows) do
        self.atEndOnly[i] = self.rows:isNarrow(i, self.lead) or nil
        self.never[i] = r.pass.round == 1 and not r.pass.maize or nil
    end
    self.rows.now = function() return self.rows:standingIn(self.row) end
    self.rows.atRow = function() return self.row, self.cut end
    self.rows.waitsInTrack = function(k) return self:waitsInTrack(k) end
    return self
end

--- does a crew get round the first corner of that field: one of the ways that cost no planning, with an order for all of them
--- (how: the chopper's speeds) -> true or false
function RowTeam.getsRound(field, makeChopper, makeRigs, how)
    local self = RowTeam.newCrew(field, makeChopper, makeRigs, { chopper = how })
    self.rows:setOff(1, 2, 0)
    local _, quick = Rows.attempts(self.rows.rows[1].corner)
    for number = 1, quick do
        if self.rows:turn(1, { crew = { 1, 2 }, fillAt = function() return 0 end, try = number }) then
            for k = 1, 2 do self.ways[k] = wayOf(self.rows.units[k].list, self.how[k]) end
            if self:foresee(1, 0) then return true end
        end
    end
    return false
end

--- unloader k starts in the yard
function RowTeam:waitsInYard(k)
    assert(self.field.gate, "more than two unloaders wait in the yard: the field needs a gate")
    self.rows:inTheYard(k, k)
    -- (a field by a road: before the gate, as one that has come back)
    self.state[k] = self.field.gate.road and "road" or "yard"
    self:newWay(k)
end

--- unloader k starts where it stands (pose), on the field: it waits there until the crew needs one, and comes to it from
--- there (team.Alone), as one that came back empty (in the game the rigs stand where the player has left them)
function RowTeam:waitsWhereItStands(k, pose)
    self.rows:beginsAt(k, pose)
    self.state[k] = "spare"
    self:newWay(k)
end

function RowTeam:owns(k) return self.pool.owner[k] == self end

--- several crews: could one more unloader be sent to this one now; unloader k is
function RowTeam:needsOne()
    if self.over or self.second or self.called or not self:isNeeded(self.row, self.cut) then return false end
    for k, owner in pairs(self.pool.owner) do
        if owner == self and (self.pool.called[k] or self.state[k] == "coming" or self.state[k] == "road") then return false end
    end
    return true
end
function RowTeam:takes(k)
    self.free[k], self.followers[k], self.ending[k] = nil, nil, nil
    self.rows.units[k].spot, self.tryAgain = nil, 0
end

--- unloader k, on its way for another crew, comes to this one instead: it looks for its way from where it stands
function RowTeam:takesOver(k)
    self:takes(k)
    self.called = { k = k, row = self.row, along = 0, stale = true, taken = true }
end

--- the vehicles and their drivers (by unloader; each on its way's course); onWay(k, course, prepared, road): an unloader's way
--- has grown (road: by road, team.Trips); prepareWay(k, course, section (it is on), yield, every), optional: what that takes done beforehand -> prepared
function RowTeam:start(chopper, rigs, chopperDriver, rigDrivers, onWay, prepareWay)
    self.chopper, self.rigs, self.chopperDriver, self.rigDrivers, self.onWay = chopper, rigs, chopperDriver, rigDrivers, onWay
    self.prepareWay = prepareWay
    self.pool.drivers, self.pool.rigs = rigDrivers, rigs
    for i in pairs(self.planned) do self:besides(i) end
end

--- is a way worked out beforehand (RowTeam:readyWay) still the one along unloader k's list: the same list, no section of it
--- longer since
local function stillFits(ready, list)
    if ready.list ~= list or #list ~= #ready.counts then return false end
    for i, sec in ipairs(list) do if #sec.points ~= ready.counts[i] then return false end end
    return true
end

--- unloader k's way has changed ahead of it: its course anew (what it has driven is the same). ready: { way, prepared, road },
--- or RowTeam:readyWay's (taken only if it still fits)
function RowTeam:newWay(k, ready)
    if ready and ready.list and not stillFits(ready, self.rows.units[k].list) then ready = nil end
    self.ways[k] = ready and ready.way or wayOf(self.rows.units[k].list, self.how[k])
    self.zeroS[k] = {}
    if self.rigDrivers then
        self.rigDrivers[k]:extend(self.ways[k].course)
        if self.onWay then self.onWay(k, self.ways[k].course, ready and ready.prepared, ready and ready.road) end
    end
end

--- unloader k's way along `list` (its list on a draft), and what the traffic needs of it, worked out beforehand inside a job
--- of team.Thinking: the frame that switches to it only swaps it in (RowTeam:newWay) -> { way, prepared, list, counts }
function RowTeam:readyWay(k, list)
    local way, d = wayOf(list, self.how[k]), self.rigDrivers and self.rigDrivers[k]
    local section, counts = d and d:sectionIndex(), {}
    for i, sec in ipairs(list) do counts[i] = #sec.points end
    -- (and how fast it may drive along it, from where it is on)
    if d and way.course.sections[section] then d:prepareProfiles(way.course, function() Thinking.spend(1 / POINTS_A_UNIT) end, section) end
    return { way = way, list = list, counts = counts, prepared = self.prepareWay and way.course.sections[section]
             and self.prepareWay(k, way.course, section, function(n) Thinking.spend(n / POINTS_A_UNIT) end, 400) or nil }
end

--- unloader k's way as it will be once `more` sections are added to it (changes nothing: team.Trips:coming)
function RowTeam:wayWith(k, more)
    local list, all = self.rows.units[k].list, {}
    for i, sec in ipairs(list) do all[i] = sec end
    for _, sec in ipairs(more) do all[#all + 1] = sec end
    return wayOf(all, self.how[k])
end

--- where on its way (m, over all sections) an unloader is at `along` beside row r: from where it comes onto its lane
--- there straight on, then round the bend (its length counts); < that: before it on its way. spend(units), optional: the
--- work done (inside a job of team.Thinking: a section may have thousands of points)
local function onWay(like, r, k, along, spend)
    local i = r.rigSections[k]
    local sec = like.course.sections[i]
    local x, z = Pattern.at(r.pass, r.enters[k], r.lanes[k])
    local near, best = 1, math.huge
    for m, p in ipairs(sec.points) do
        local d = (p.x - x) ^ 2 + (p.z - z) ^ 2
        if d < best and math.cos(p.yaw - r.pass.yaw) > 0.9 then near, best = m, d end
    end
    if spend then spend(#sec.points / LOOKS_A_UNIT) end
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

--- ... the same for the one at the pipe beside row i: where its way came along this lane once before already (on its way back),
--- measured on its way it would be past the end of the row: then where it is along the row itself
function RowTeam:isAt(k, i)
    local here, r = self:alongRow(k, i), self.rows.rows[i]
    if here > r.length and self.rigs then here = Pattern.along(r.pass, self.rigs[k].x, self.rigs[k].z) end
    return here
end

--- how far behind the first unloader's place on its way the second one's is, both standing or at speed v
local function behind(first, second, v)
    local D = RowTeam.DEFAULTS
    return first.hitchOffset + first.trailerSpec.pivot + first.trailerRear + second.tractorFront
            + D.standstillGap + D.followGap + v + v * v / (2 * second.deceleration)
end

--- Row i from now on (cut to `cut` m) and the turn after it. now: the one at the pipe leaves at once.
--- Of the ways for a turn that cost no planning (Rows.attempts) the quickest is taken, or the first that is quick
--- enough; only where none will do, the planned ones are tried one after the other.
--- On a draft (RowTeam:draft): what holds stays as it is until RowTeam:take.
--- -> true or nil, reason
function RowTeam:workOut(i, cut, now)
    local rows, D = self.rows, RowTeam.DEFAULTS
    local r, n = rows.rows[i], rows.rows[i + 1]
    local lead, second = self.lead, self.second or nil
    local crew = { lead, second }
    if self.ends then
        local _, _, neighbour = self.ends:border(self, i)
        rows.bothWays = not neighbour or neighbour.over or false
    end
    local attempts, quick = Rows.attempts(r.corner, n and n.curve ~= nil)
    local refused, reason = {}, nil
    local function nextChange()
        local function capacity(k) return rows.units[k].rig.trailerSpec.load.capacity end
        while true do
            local change = Changes.plan(rows.passes, { litresPerSquareMetre = self.litres, first = i, cut = cut, refused = refused,
                                                 atEndOnly = self.atEndOnly, never = self.never,
                                                 capacity = { capacity(lead), capacity(second) },
                                                 fill = { self.fills[lead], self.fills[second] } })[i]
            if not change then return nil end
            change.from, change.to = lead, second
            -- (does the next one still wait beside the lane, the full one does not pull out there: not before it has come up)
            if not (change.at and rows.units[second].spot) or change.at - rows.D.change
                    >= r.enters[second] + behind(self.models[lead], self.models[second], 0) then return change end
            refused[Changes.key(1, i, false)] = true
        end
    end
    while true do
        local change
        if now then
            change = { from = lead, to = second, now = math.max(r.enters[lead], self:isAt(lead, i)) + 1 }
        elseif self.field.gate and crew[2] then
            change = nextChange()

        end
        rows.others = change and self:onTheirWays(i, cut, lead,
                change.now and 0 or math.max(0, (change.at or r.maize) - cut) / self.chopperWay.speed) or nil
        local perMetre = r.pass.width * self.litres
        local function fillAt(k, m)
            local from = k == lead and cut or change and k == change.to and (change.at or r.maize) or math.huge
            return math.min(1, self.fills[k] + math.max(0, math.min(m, r.maize) - from) * perMetre / rows.units[k].rig.trailerSpec.load.capacity)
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
                    -- (through the maize nobody is in anybody's way: Rows:roundThrough)
                    if n and r.after[1] and not n.curve then order, why = self:foresee(i, cut) else order = { slots = 0 } end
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
            self:makeReady(i)
            self.newOrder = best.order.moments and best.order or nil
            -- no way round for the two of them: the second one goes on alone
            self.alone = second and not crew[2] and second or nil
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

--- (on a draft) all that RowTeam:take needs of row i made beforehand
function RowTeam:makeReady(i)
    local r = self.rows.rows[i]
    local who = { r.after[1], r.after[2] }
    if r.change then who[#who + 1] = r.change.from end
    self.ready = {}
    for _, k in ipairs(who) do self.ready[k] = self:readyWay(k, self.rows.units[k].list) end
    if r.way then r.way.course = Course.new(r.way.sections, SLICED) end
    if r.wayOut then r.wayOut.course = Course.new(r.wayOut.sections, SLICED) end
end

--- this crew as it is now, to work row i out with: second: who is the one behind the one at the pipe (nil: nobody)
function RowTeam:draft(i, second)
    local d = { rows = self.rows:draft(i, { self.lead, second }), lead = self.lead, second = second or false, fills = {}, ways = {} }
    for k, fill in pairs(self.fills) do d.fills[k] = fill end
    for k, way in pairs(self.ways) do d.ways[k] = way end
    return setmetatable(d, { __index = self })
end

--- what was worked out for row i on a draft holds from now on -> true, or false, why: they have come too far for it
--- meanwhile. anyway: even if the one at the pipe is where its bend begins already
function RowTeam:take(d, i, anyway)
    local r, pipe = d.rows.rows[i], self.lead
    local c = r.change
    if self.rigDrivers then
        local here = self:isAt(pipe, i)
        if c and (c.now and here > c.now or c.at and here > r.pullsFrom - 1) then return false end
        if not anyway and r.bendFrom and r.after[1] == pipe and here > r.bendFrom - 1 then return false, "bend" end
    end
    if not self.rows:take(d.rows) then return false end
    self.order[i] = d.newOrder
    for k, ready in pairs(d.ready) do self:newWay(k, ready) end
    self.planned[i], self.outdated = true, nil

    if rawget(d, "alone") then self:goesAlone(d.alone, i) end
    self:besides(i)
    return true
end

--- how far behind the chopper they may be round the bend into row i + 1 (Rows:follows, team.Corner.follow): it takes long, worked
--- out with the row before, a little each frame (RowTeam:besides needs it when they come into row i + 1)
local function followsAhead(rows, i)
    local after = rows.rows[i + 1]
    if not (after and after.curve) then return end
    for k, bend in pairs(after.bends) do rows:followsIn(after, rows.units[k], bend) end
end

--- row i worked out in one go: before they set off
function RowTeam:plan(i, cut)
    local d = self:draft(i, self.second)
    local ok, reason = d:workOut(i, cut)
    if not ok then return nil, reason end
    followsAhead(d.rows, i - 1)
    followsAhead(d.rows, i)
    return self:take(d, i)
end

--- ... or a little each frame: RowTeam:planRow looks when it is done. now: the one at the pipe leaves at once; alone: ... on
--- its own, as there is no way for it and the second one through the next turn together
function RowTeam:think(i, now, alone)
    self:forget()
    local T = { row = i, lead = self.lead, second = self.second, now = now, alone = alone }
    T.job = self.pool.thinking:start(function()
        T.draft = self:draft(i, not alone and self.second or nil)
        local ok, why = T.draft:workOut(i, self.cut, now)
        if ok then followsAhead(T.draft.rows, i) end
        return ok, why
    end, now and 3 or 2)
    self.thinks = T
end
function RowTeam:forget()
    if self.thinks then self.pool.thinking:drop(self.thinks.job); self.thinks = nil end
end

--- a way for unloader k alone, worked out a little each frame; what: "back" (from the yard), "on" (from where it stands),
--- "home"; find(L): its job -> L: { what, job, row, lead, second, time (when it began) }
function RowTeam:looksFor(k, what, find)
    self:looksNoMore(k)
    local L = { what = what }
    L.job = self.pool.thinking:start(function()
        L.row, L.lead, L.second, L.time = self.row, self.lead, self.second, self.time
        return find(L)
    end, self.lead and 1 or 3)
    self.looks[k] = L
end
function RowTeam:looksNoMore(k)
    if self.looks[k] then self.pool.thinking:drop(self.looks[k].job); self.looks[k] = nil end
end

--- unloader k's way home: goes(draft of the rows) lays it. L.ready: that way, worked out here (RowTeam:readyWay)
function RowTeam:looksForHome(k, goes)
    self:looksFor(k, "home", function(L)
        L.draft = self.rows:draft(nil, { k })
        local ok, why = goes(L.draft)
        if ok then L.ready = self:readyWay(k, L.draft.units[k].list) end
        return ok, why
    end)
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
        -- (round the bend it came in by: as far as it gets without coming too near)
        local follows = r.curve and self.rows:follows(i, atEnd)
        local distance, hint = Behind.distance(chopper, rigs[atEnd]), nil
        self.team[i] = Behind.new(chopper, rigs[atEnd], function()
            if follows then
                local q = Course.project(r.course.sections[1], chopper.x, chopper.z, hint, Beside.DEFAULTS.window)
                hint = q.index
                local place = follows(q.s - r.curveAt)
                if place then return place + distance end
            end
            return (Pattern.along(r.pass, chopper.x, chopper.z))
        end, function()
            -- (on its lane: along the row itself; its way there is longer where it comes out onto the grass before a corner)
            local a, v = self:alongRow(atEnd, i), rigs[atEnd]
            if r.enters[atEnd] and a > r.enters[atEnd] + 1 then return (Pattern.along(r.pass, v.x, v.z)) end
            return a
        end)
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
    local before = rows[self.row - 1]
    if k ~= n and self.state[n] == "leaving" and self.free[n] == self.row - 1 and before and before.pass.opens then
        -- (full at the end of the headland's first round, close behind the chopper: until that has got away from it)
        local c, v = self.chopper, self.rigs[n]
        return (c.x - v.x) ^ 2 + (c.z - v.z) ^ 2 < (Behind.distance(c, v) + 8) ^ 2
    end
    if k ~= n then return false end
    if self.beside and rows[self.row].pass.opens then return true end
    -- (in the turn, until the chopper has got away from it)
    if self.turning and before and before.pass.opens and rows[self.row].curve and not rows[self.row].pass.opens then
        return not self.gotAway
    end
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
    if change and change.follows then
        self.followers[self.lead] = self.row
        self.goRound[self.lead] = self.rows.rows[self.row].pass.round == 1 and not change.outward and self.row or nil
        self.outward[self.lead] = change.outward or nil
    end
    self.before[self.lead] = change and not change.follows and not change.out or nil
    self.state[self.lead] = "leaving"
    self.lead, self.second = self.second, nil
end

--- unloader k has come up (team.Alone): it belongs to the crew from now on
function RowTeam:joins(k, i, cut)
    self.called, self.state[k] = nil, "crew"
    self.rows.units[k].spot = nil
    if self.lead then self.second = k else self.lead = k end
    self.outdated = true
end

--- unloader k is paused and its place given to the next one (work.FieldWork:replace): the crew goes on without it, nobody waits
--- for it in a turn. Where it stands it is in the way of the others like anybody's vehicle (traffic.Traffic, work.Ahead)
function RowTeam:release(k)
    self.away = self.away or {}
    self.away[k] = self.state[k]
    if self.second == k then self.second = nil end
    if self.lead == k then self.lead, self.second = self.second, nil end
    if self.called and self.called.k == k then self.called = nil end
    self:looksNoMore(k)
    self.free[k], self.followers[k], self.before[k], self.ending[k] = nil, nil, nil, nil
    self.rows.units[k].spot = nil
    self.state[k], self.outdated = "away", true
end

--- one more unloader, k, put into the crew at work where it stands now (vehicle: it as the mod reads it; how: drive.Driver's options):
--- its way is a short piece to where it stands; the caller gives it a driver on it (RowTeam:joinsWith), then it comes as one that was
--- given away (RowTeam:comesAgain)
function RowTeam:adds(k, make, vehicle, fill, how)
    local pool = self.pool
    pool.makeRigs[k], pool.how[k], pool.models[k], pool.fills[k], pool.zeroS[k] = make, how, make({ x = 0, z = 0, yaw = 0 }), fill or 0, {}
    self.rows:addUnit(k, pool.models[k])
    self.rows:beginsAt(k, { x = vehicle.x, z = vehicle.z, yaw = vehicle.yaw })
    self.ways[k] = wayOf(self.rows.units[k].list, how)
    pool.owner[k], self.state[k] = self, "away"
    self.away = self.away or {}
    self.away[k] = "crew"
end

--- unloader k waits off the field at the start, where it stands: it is fetched onto the road (work.FieldWork:fetch), the crew
--- does not count on it until it comes by road (team.Trips:comesFrom)
function RowTeam:standsOff(k)
    self.state[k], self.rows.units[k].stands = "away", nil
end

--- its vehicle and driver (on the way RowTeam:adds gave it)
function RowTeam:joinsWith(k, vehicle, driver)
    self.rigs[k], self.rigDrivers[k] = vehicle, driver
end

--- unloader k, given away, is let go on: one on the road or in the yard as it was; one that was on the field off it from where
--- it stands, to the silo, then back as the next one (team.Trips)
function RowTeam:comesAgain(k)
    local was = self.away and self.away[k]
    if self.away then self.away[k] = nil end
    if was == "road" or was == "yard" then self.state[k] = was return end
    -- (at the end of the work it may still be one of the crew)
    if self.lead == k then self.lead, self.second = self.second, nil end
    if self.second == k then self.second = nil end
    if self.called and self.called.k == k then self.called = nil end
    local v, d, course = self.rigs[k], self.rigDrivers[k], self.ways[k].course
    local last = #course.sections
    self.rows.units[k].stands = { pose = { x = v.x, z = v.z, yaw = v.yaw }, road = false, section = math.min(d:sectionIndex(), last),
                                  s = d:isFinished() and course.sections[last].length or d.s or 0 }
    if self.over then
        -- (the work is done: the chopper stands where its way ends, its way off the field goes round it)
        local around, m = {}, RowTeam.DEFAULTS.roundChopper
        for _, b in ipairs(self.chopper:outline()) do
            local sn, cs, h = math.sin(b.yaw), math.cos(b.yaw), b.width / 2 + m
            local p = {}
            for i, q in ipairs({ { b.front + m, h }, { b.front + m, -h }, { -b.rear - m, -h }, { -b.rear - m, h } }) do
                p[i] = { x = b.x + sn * q[1] + cs * q[2], z = b.z + cs * q[1] - sn * q[2] }
            end
            around[#around + 1] = p
        end
        self.rows.units[k].stands.around = around
    end
    self.state[k] = "rejoins"
end

--- unloader k stands waiting beside row i as the crew comes into it: it belongs to it from now on, and stays there until the
--- one at the pipe has gone by (as the second one it keeps its distance to it). RowTeam:planRow works the row out with it
function RowTeam:countsOn(k)
    self.called, self.state[k], self.second = nil, "crew", k
end

--- the second one does not belong to the crew any more: straight on to before the end of row i
function RowTeam:goesAlone(k, i)
    self.second, self.state[k] = nil, "coming"
    self.called = { k = k, row = i, along = self.rows.rows[i].enters[k], noRoom = i }
    self.rows:backTo(i, k)
    self.rows:runTo(i, k)
    self:newWay(k)
end

--- m along row j from which on unloader k may wait beside it, clear of where they turn into it; nil: nowhere
function RowTeam:clearOfTurn(k, j)
    local own, row = self.models[k], self.rows.rows[j]
    local back = own.hitchOffset + own.trailerSpec.pivot
    if self.ends then return self.ends.D.margin + back + own.trailerRear + 2 end
    local circle = j > 1 and self:turnPlace(j - 1)
    for along = 0, row.length, 4 do
        local p = self.rows:waitingPlace(k, j, along)
        local tx, tz = p.x - math.sin(p.yaw) * back, p.z - math.cos(p.yaw) * back
        if not circle or (p.x - circle.x) ^ 2 + (p.z - circle.z) ^ 2 > (circle.r + 2) ^ 2
                and (tx - circle.x) ^ 2 + (tz - circle.z) ^ 2 > (circle.r + 5) ^ 2 then return along end
    end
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
    -- (how fast it may drive along a section it comes to: a long one is a lot of points, worked out with the time it takes)
    local profiled = {}
    local function perPoint() Thinking.spend(1 / POINTS_A_UNIT) end
    while true do
        if not profiled[d.index] then
            profiled[d.index] = true
            d:prepareProfiles(like.course, perPoint, d.index, d.index + 1)
        end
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
        Thinking.spend(STEP_UNITS)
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
        Thinking.spend(STEP_UNITS)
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
    from = onWay(like, self.rows.rows[i], k, from, Thinking.spend)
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
        local to = onWay(self.ways[k], n, k, n.rigStart, Thinking.spend)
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
        local from = onWay(like, r, k, r.leavesAt, Thinking.spend) + (atEnd and D.aheadOf or 0)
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
        local who = o.who[q]
        if q ~= p and q ~= but and not (who ~= "chopper" and (self.state[who] == "away" or self.state[who] == "rejoins")) then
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

--- ... or near enough to its place before the bend into row i
function RowTeam:isNear(k, i)
    local r = self.rows.rows[i]
    if not r.enters[k] or self.rigDrivers[k]:sectionIndex() ~= r.rigSections[k] then return false end
    return self:alongRow(k, i) > (r.rigStart or r.enters[k]) - 3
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
--- "yard", "road" (back by road, or at the gate: team.Trips), "coming" (back), "waiting" (beside the lane, for the crew to come by)
function RowTeam:doing(k)
    local state = self.state[k]
    if (state == "coming" or k == self.second) and self.rows.units[k].spot and math.abs(self.rigs[k].speed) < 0.05 then return "waiting" end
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
        m2 = m2 + r.pass.width * math.max(0, r.maize - (j == i and cut or 0))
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

--- who is on its way off the field or back, or will be soon, the chopper in row i (cut to `cut` m), all but unloader
--- `but`, seen `later` s from now: team.Round's others
function RowTeam:onTheirWays(i, cut, but, later)
    local out, r = {}, self.rows.rows[i]
    if not self.rigs then return out end
    for k, rig in ipairs(self.rigs) do
        local u, at = self.rows.units[k], nil
        local change, owner = r.change, self.pool.owner[k]
        -- (one whose place has become none looks for another way itself)
        local looks = owner and owner.called and owner.called.k == k and owner.called.stale
        local trips = self.pool.trips
        local byRoad = trips and trips:place(k)
        if byRoad then
            -- (out: it is gone; back: it comes to the field in so long)
            if k ~= but and not looks and self.state[k] == "coming" then at = -trips:secondsToField(k) end
        elseif k ~= but and u.trace and not looks and (self.state[k] == "leaving" or self.state[k] == "coming") then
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
            at = -math.max(0, (change.at or r.maize) - cut) / self.chopperWay.speed
        end
        if at then
            out[#out + 1] = { trace = u.trace, at = at + (later or 0), drivesOn = trips and self.state[k] ~= "coming" or nil }
        end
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

--- m on its way until unloader k comes to where unloader o drives next (gateWay m on); nil: it does not within `far`, or o drives
--- on ahead of it the same way
function RowTeam:metresToWayOf(k, o, far)
    local D = RowTeam.DEFAULTS
    local function ahead(of, most)
        local d = self.rigDrivers[of]
        local sec = self.ways[of].course.sections[d.index]
        local pts, m, out = sec and sec.points or {}, d.hint or 1, {}
        local s0, last = pts[m] and pts[m].s or 0, -math.huge
        while pts[m] and pts[m].s - s0 < most do
            if pts[m].s - last >= 2 then out[#out + 1], last = pts[m], pts[m].s end
            m = m + 1
        end
        return out, s0
    end
    local his = ahead(o, D.gateWay)
    local mine, s0 = ahead(k, far)
    for _, p in ipairs(mine) do
        for _, q in ipairs(his) do
            if (p.x - q.x) ^ 2 + (p.z - q.z) ^ 2 < D.offTheWay ^ 2 then
                if math.cos(p.yaw - q.yaw) > 0.7 then return nil end
                return math.max(0, p.s - s0 - self.rigs[k].tractorFront)
            end
        end
    end
end

--- for team.Ends: m until the chopper is at the end of its row; the unloaders that turn with it; the others that work for
--- it and drive on their own; m on its way until one (or "chopper") comes where inside(x, z), nil beyond `far`
function RowTeam:toEnd()
    local r = self.rows.rows[self.row]
    return r.maize - (Pattern.along(r.pass, self.chopper.x, self.chopper.z))
end
function RowTeam:isSure()
    local k, r = self.lead, self.rows.rows[self.row]
    return self.beside and k ~= nil and self:canTurn() and self.planned[self.row] and not self.outdated and not r.change and self.fills[k] + math.max(0, r.maize - self.cut) * r.pass.width * self.litres
            / self.models[k].trailerSpec.load.capacity < 0.99
end
--- may the crew go into the turn after its row: somebody is behind the one at the pipe, or that one lasts until they are out of
--- the turn again and well into the next row
function RowTeam:canTurn()
    local D, k, r, n = RowTeam.DEFAULTS, self.lead, self.rows.rows[self.row], self.rows.rows[self.row + 1]
    if not k or self.second or not n or not self.field.gate then return true end
    local lasts = n.curve and D.lastsPast or self.ends and D.lastsOut or D.lastsFor
    local m2 = math.max(0, r.maize - self.cut) * r.pass.width + math.min(lasts, n.length) * n.pass.width
    return self.fills[k] + m2 * self.litres / self.models[k].trailerSpec.load.capacity < Beside.DEFAULTS.fullFill
end
function RowTeam:isWithThem(k)
    if k == self.lead then return self.state[k] == "crew" end
    return k == self.second and self.state[k] == "crew"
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
    local c = self.called
    return k == self.lead or k == self.second or self:isAheadOfThem(k) or self.followers[k] ~= nil
            -- (in their row it keeps behind them: team.Alone)
            or c ~= nil and c.k == k and c.row == self.row and not self.turning and not c.stale
                    and self:alongRow(k, c.row) > c.along - 15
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

--- is unloader k, on its way alone, on the lane of the row the crew is in, behind it: not before the crew into the turn
function RowTeam:isBehindThem(k)
    local c, r = self.called, self.rows.rows[self.row]
    return c ~= nil and c.k == k and c.row == self.row and self.lead ~= nil and not self.turning and not c.stale
            and not self.rows.units[k].spot and self:alongRow(k, self.row) > r.enters[k] - 5
end
--- ... or may it not go into its row yet, as the crew is not in it; only at the end (team.Ends) where that begins
function RowTeam:comesTooEarly(k, at)
    local c = self.called
    if not Alone.isTooEarly(self, k) then return false end
    return at == (math.cos(self.rows.rows[c.row].pass.yaw) > 0 and "near" or "far")
end
--- does the chopper stand in its row and wait for unloader k
function RowTeam:waitsFor(k)
    local c = self.called
    return not self.lead and not self.turning and c ~= nil and c.k == k and c.row == self.row and not c.stale
end

--- does unloader k, on its way alone, stand because it is to wait for its crew: nobody gives way to it meanwhile
function RowTeam:waitsOnPurpose(k)
    local c = self.called
    return c ~= nil and c.k == k and self.lead ~= nil and (self.pool.speeds[k] or 1) < 0.05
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
            local d = self.rigDrivers[k]
            local sec = self.ways[k].course.sections[d.index]
            if room < math.huge and sec and d.projected and d.s then room = Ends.straightRoom(sec.points, d.hint or 1, d.s, room) end
            if room < math.huge then speeds[k] = math.min(speeds[k], Beside.stopWithin(room - 2, rig.deceleration, 1)) end
        end
    end
    return chopperSpeed
end

--- nobody else where the crew turns, one at a time at the gate -> the most the chopper may drive
function RowTeam:keepClear(speeds, along)
    if self.ends then return self:keepToEnds(speeds) end
    local D, rows = RowTeam.DEFAULTS, self.rows.rows
    -- (round a bend through the maize the one at the pipe is in the turn until it is on its lane again)
    local r, lead = rows[self.row], self.lead
    local turning = self.turning or r.curve ~= nil and self.row > 1 and lead ~= nil and r.enters[lead] ~= nil
            and self:alongRow(lead, self.row) < r.enters[lead]
    local z = turning and self.row - 1 or self.row
    local circle, order, chopperSpeed = self:turnPlace(z), self.order[z], math.huge
    local toEnd = rows[self.row].maize - along
    local function wait(k, room)
        speeds[k] = math.min(speeds[k], Beside.stopWithin(room - 2, self.rigs[k].deceleration, 1))
    end
    for k in ipairs(self.rigs) do
        local away = (self.state[k] == "leaving" or self.state[k] == "coming") and not self.goRound[k]
        local inOrder = false
        for _, w in ipairs(order and order.who or {}) do if w == k then inOrder = true end end
        if circle and away and not inOrder and k ~= self.lead then
            -- (on its lane behind the crew it is in nobody's way)
            local onRow = self:isBehindThem(k)
            if inCircle(self.rigs[k], circle) then
                if not onRow and not turning then
                    -- it is there already: the crew waits before the end of the row
                    chopperSpeed = Beside.stopWithin(toEnd - D.holdAt, self.chopper.deceleration, D.reactionTime)
                end
            -- (the chopper stands without a wagon at its pipe: they do not come there yet)
            elseif turning or onRow or self.beside and self.chopper.speed > 0.1
                    and toEnd < D.holdAt + self.chopperWay.speed * 14 then
                local room = self:metresTo(k, circle, D.looksAhead)
                if room then wait(k, room) end
            end
        end
        local G = self.field.gate
        -- (the chopper drives, backing up in a corner too: it is not waiting for anybody)
        local drives = self.chopper.speed > 0.1 or self.turning and self.chopper.speed < -0.1
        if G and self.state[k] == "coming" and self.lead and k ~= self.lead and drives and self.rows.rows[self.row].pass.round
                and self.rows.rows[self.row].pass.round <= 2 then
            -- (on the first rounds of the headland the crew drives by the gate: one that comes in waits before it until they are by)
            local c, v = self.chopper, self.rigs[self.lead]
            local comes = (G.x - c.x) * math.sin(c.yaw) + (G.z - c.z) * math.cos(c.yaw) > 0
            local r2 = (D.gateRoom + D.crewAtGate + (comes and D.crewComes or 0)) ^ 2
            if (c.x - G.x) ^ 2 + (c.z - G.z) ^ 2 < r2 or (v.x - G.x) ^ 2 + (v.z - G.z) ^ 2 < r2 or (v.tx - G.x) ^ 2 + (v.tz - G.z) ^ 2 < r2 then
                local room = self:metresTo(k, { x = G.x, z = G.z, r = D.gateRoom }, 25)
                if room then wait(k, room) end
            end
        end
        if G and away then
            -- (and where a way outward over the edge of the field joins the gate's road: it crosses the lane of one that
            -- comes in there)
            if not self.gates then
                local O = self.rows:outwardGate()
                self.gates = { { x = G.x, z = G.z, r = D.gateRoom }, O and { x = O.x, z = O.z, r = D.gateRoom } or nil }
            end
            local there, room = false, nil
            for _, c in ipairs(self.gates) do
                there = there or inCircle(self.rigs[k], c)
                local m = self:metresTo(k, c, 25)
                if m and (not room or m < room) then room = m end
            end
            if there then room = nil end
            if there or room then
                self.gateOf = self.gateOf or k
                if self.gateOf ~= k and room then
                    -- (nor where that one comes by: one that waited before the circle stood in the way of the one coming in, head-on)
                    wait(k, math.min(room, self:metresToWayOf(k, self.gateOf, D.gateWay) or math.huge))
                end
            elseif self.gateOf == k then
                self.gateOf = nil
            end
        elseif self.gateOf == k then
            self.gateOf = nil
        end
    end
    self:keepClearOfExits(wait)
    return chopperSpeed
end

--- does somebody but k wait at the end of the track in, before the gate (by a road of the network)
function RowTeam:waitsInTrack(k)
    local G = self.field.gate
    if not G or not G.road then return false end
    local p = Round.waits(G)
    for o, v in ipairs(self.rigs) do
        if o ~= k and self.state[o] == "road" and (v.x - p.x) ^ 2 + (v.z - p.z) ^ 2 < RowTeam.DEFAULTS.inTrack ^ 2 then return true end
    end
    return false
end

--- a full one on its way out over the edge where a track joins the road (its unit's or trip's exit: team.Trips): there is no gate that
--- one at a time goes through. One that comes in stops before that way; it is on it already: the full one waits for it.
--- wait(k, room): k stops within so many m
function RowTeam:keepClearOfExits(wait)
    local D, trips = RowTeam.DEFAULTS, self.pool and self.pool.trips
    if not trips then return end
    for o in ipairs(self.rigs) do
        local trip = trips.trip[o]
        if self.state[o] == "leaving" and (self.rows.units[o].exit or trip and trip.exit and not trip.silo) then
            for k in ipairs(self.rigs) do
                if k ~= o and self.state[k] == "coming" then
                    local room = self:metresToWayOf(k, o, D.gateWay)
                    if room and room > 0 then wait(k, room)
                    elseif room then
                        room = self:metresToWayOf(o, k, D.gateWay)
                        if room and room > 0 then wait(o, room) end
                    end
                end
            end
        end
    end
end

--- what is to be worked out now, the chopper in row i (cut to `cut` m): the row it has come into; the one at the pipe full
--- where no change is planned; the second one come up
function RowTeam:planRow(i, cut)
    local D, r, lead, second = RowTeam.DEFAULTS, self.rows.rows[i], self.lead, self.second
    local T = self.thinks
    if T and (T.row ~= i or T.lead ~= lead or T.second ~= second) then self:forget(); T = nil end
    if T and T.job.done then
        self.thinks = nil
        self:worked(T, i)
        return
    end
    if self.beside and self.field.gate and self:isFullNow(i, cut) then
        -- (the chopper stands first: what it harvests until then goes into this wagon)
        self.halts = true
        if T and T.now then return end
        if T then self:forget() end
        if self.chopper.speed <= 0.02 and self.time >= (self.lookAgain or 0) then self:think(i, true) end
    elseif not T and (not self.planned[i] or self.outdated) and not (self.stuck and self.time < (self.lookAgain or 0)) then
        if not self.team[i] then
            self.rows:straight(i, lead, second)
            self:besides(i)
        end
        self:think(i)
    end
end

--- is the one at the pipe full where no change is planned, or will be before they are out of the next turn (RowTeam:canTurn: the
--- chopper stops where it waits for the end of the field as well, nobody turns or comes through there)
function RowTeam:isFullNow(i, cut)
    local D, r, lead = RowTeam.DEFAULTS, self.rows.rows[i], self.lead
    if self.halts then return true end
    -- (a change is planned: within the row that sees to a full one itself; at its end: unless it is full before that)
    if r.change and r.change.from == lead and (r.change.at or self.fills[lead] < Beside.DEFAULTS.fullFill) then return false end
    local here, throughNext = self:alongRow(lead, i), self.rows.rows[i + 1] and self.rows.rows[i + 1].curve
    -- (falling back into its bend it is not full now, unless it is quite full: then nothing else would see to it)
    if r.bendFrom and here > r.bendFrom - 3 and self.fills[lead] < Beside.DEFAULTS.fullFill then return false end
    -- (soon it begins to turn, and the wagon will not hold the rest of the row)
    local perMetre = r.pass.width * self.litres / self.rigs[lead].trailerSpec.load.capacity
    return self.fills[lead] >= Beside.DEFAULTS.fullFill
            or r.bendFrom ~= nil and here > r.bendFrom - 12 and self.fills[lead] + (r.maize - cut) * perMetre > (throughNext and D.holds or Changes.DEFAULTS.enough)
            -- (round a corner through the maize it begins to fall back long before the end of the row)
            or throughNext and r.bendFrom ~= nil and here > r.bendFrom - 12 and not self:canTurn()
            or self:toEnd() < D.holdAt + 3 and cut > D.lastsOut and not self:canTurn()
            or self:changesEarly(i, cut)
end

--- on the first round of the headland nobody gets past the one at the pipe in a corner, nor just before or after it: well before
--- that the chopper stops if it would not last past it (and waits there for the next one, if that is on its way yet)
function RowTeam:changesEarly(i, cut)
    local D, r, n, k = RowTeam.DEFAULTS, self.rows.rows[i], self.rows.rows[i + 1], self.lead
    local left = r.maize - cut
    if #self.rigs < 2 or not n or not n.pass.opens or n.pass.round ~= 1 or left > D.changesBefore or left < D.changesBefore - 4 then return false end
    local m2 = math.max(0, r.maize - cut) * r.pass.width + math.min(D.lastsRound, n.maize) * n.pass.width
    return self.fills[k] + m2 * self.litres / self.models[k].trailerSpec.load.capacity > D.lastsTo
            and not (self.second and r.bendFrom and self:alongRow(self.second, i) > r.bendFrom - 3)
end

--- what RowTeam:think began is done
function RowTeam:worked(T, i)
    local D, ok, why = RowTeam.DEFAULTS, T.job.result[1], T.job.result[2]
    local taken, late
    if ok then taken, late = self:take(T.draft, i) end
    self.stuck, self.lookAgain = not ok and string.format("row %d: %s", i, tostring(why)) or nil, nil
    if T.now then
        if taken then
            -- (alone: the next one's way on is to be worked out yet)
            self:change()
            self.beside, self.halts = false, false
            if T.alone and self.lead then self.outdated = true end
        elseif not ok and T.second and not T.alone then
            -- (no way for the two of them through the next turn together: the full one off on its own, then the next one)
            self:think(i, true, true)
        elseif not ok then
            self.lookAgain = self.time + 1
        end
    elseif not ok then
        self.planned[i], self.outdated, self.lookAgain = nil, nil, self.time + D.again
    elseif not taken then
        if late == "bend" and self.planned[i] then
            -- (it turns by the plan there was, without the one that has come up since)
            self.outdated = nil
            if self.second then self:goesAlone(self.second, i) end
        elseif late == "bend" then
            self:take(T.draft, i, true)
        else
            -- (they have driven on past where the change would have begun: once more, from here)
            self.outdated = self.planned[i]
        end
    end
end

--- is the turn after the row they are in still being worked out
function RowTeam:isThinking()
    return self.thinks ~= nil or self.outdated or not self.planned[self.row] and not self.stuck
end

---------------------------------------------------------------------------------------------------------------------

--- fills: by unloader (0..1); dt: s since the last time -> the chopper's speed and the unloaders' (a table by
--- unloader, its own) (m/s)
function RowTeam:update(fills, dt)
    local D, c, speeds = RowTeam.DEFAULTS, self.chopper, self.rigSpeeds
    local rows = self.rows.rows
    -- (several crews: team.Crews sees to it)
    local trips = self.pool.trips
    if not self.ends then
        self.pool.thinking:run(dt)
        if trips then trips:update(dt, fills) end
    end
    self.fills, self.time = fills, self.time + dt
    local r = rows[self.row]
    local along = Pattern.along(r.pass, c.x, c.z)
    if self.beside and along > r.workTo then
        self.beside = false
        if rows[self.row + 1] then
            local C = r.change
            if C and self.lead == C.from and not C.at and not C.now then self:change() end
            self.row, self.turning, self.outdated, self.gotAway, self.curveHint = self.row + 1, true, nil, nil, nil
            r = rows[self.row]
            along = Pattern.along(r.pass, c.x, c.z)
        else
            self.over = true
            if self.ends then
                -- (off the field, whoever still works for it: each to the end of its way beside the row first)
                for k in ipairs(self.rigs) do
                    if self:owns(k) and (self.state[k] == "crew" or self.state[k] == "coming") then
                        self.state[k], self.ending[k] = "leaving", true
                    end
                end
                self.lead, self.second, self.called = nil, nil, nil
            end
        end
    end
    local i = self.row
    -- (forwards on its way to the maize; without reversing the whole turn is one section: facing into the row)
    local intoRow = self.chopperDriver:sectionIndex() == r.chopperSection and (r.curve ~= nil or math.cos(c.yaw - r.pass.yaw) > 0.7)
    if not self.beside and not self.over and self.lead then
        -- (through the maize it goes round beside it, the pipe over it: team.Beside, team.Behind see to that)
        self.beside = intoRow and (r.curve and self:isNear(self.lead, i) or self:onLane(self.lead, r))
        if self.beside then self.turning = false end
    end
    local cut = math.max(0, along + self.rows.headerFront)
    self.cut = cut
    if self.beside and not self.second and not self.planned[i] then
        local k = Alone.isWaiting(self, i)
        if k then self:countsOn(k, i) end
    end
    if self.lead and not self.over and not self.turning and (self.beside or self.outdated or self.thinks) then self:planRow(i, cut) end
    if self.over or self.turning then self:forget() end
    for k in pairs(self.looks) do if not self:owns(k) then self:looksNoMore(k) end end

    for k, rig in ipairs(self.rigs) do if self:owns(k) then
        local finished = self.rigDrivers[k]:isFinished()
        if self.ending[k] and finished then
            -- (its way beside the last row has ended: off the field)
            finished = false
            local L = self.looks[k]
            if L and L.what == "home" then
                if L.job.done then
                    local ok, why = L.job.result[1], L.job.result[2]
                    self:looksNoMore(k)
                    self.stuck = not ok and why or nil
                    if ok and self.rows:take(L.draft) then self.ending[k] = nil; self:newWay(k, L.ready) else self.tryAgain = self.time + D.again end
                end
            elseif math.abs(rig.speed) < 0.01 and self.time >= (self.tryAgain or 0) then
                self:looksForHome(k, function(rows) return rows:goesHome(k) end)
            end
        end
        if self.state[k] == "rejoins" then
            local L = self.looks[k]
            self.rejoinAt = self.rejoinAt or {}
            if not L and self.time >= (self.rejoinAt[k] or 0) then
                self:looksForHome(k, function(rows) return rows:goesHomeFrom(k) end)
            elseif L and L.job.done then
                local ok = L.job.result[1] and self.rows:take(L.draft)
                self:looksNoMore(k)
                if ok then
                    self.state[k] = "leaving"
                    self:newWay(k, L.ready)
                else
                    -- (it stands where nobody finds a way off the field from: it tries again in a while)
                    self.rejoinAt[k] = self.time + D.again
                end
            end
        end
        if self.state[k] == "leaving" and finished and not (trips and trips:isOff(k)) then
            self.state[k], self.free[k], self.followers[k], self.goRound[k], self.outward[k] = "yard", nil, nil, nil, nil
        end
        local isBack = self.state[k] == "yard" and finished and fills[k] <= 0.001 and math.abs(rig.speed) < 0.01
        if trips then isBack = trips:isBack(k) end
        if self.state[k] == "away" or self.state[k] == "rejoins" then isBack = false end
        if self.state[k] == "spare" then
            -- (it comes from where it stands)
            isBack = fills[k] <= 0.001 and math.abs(rig.speed) < 0.01
            local u = self.rows.units[k]
            if isBack and not u.stands then
                u.stands = { pose = { x = rig.x, z = rig.z, yaw = rig.yaw }, road = false, section = #u.list,
                             s = u.list[#u.list] and #u.list[#u.list].points > 1 and 2 or 0 }
            end
        end
        if isBack and not self.over and not self.second and not self.called and not self.turning and intoRow
                and self.time >= (self.tryAgain or 0) and self:isNeeded(i, cut) then
            local L = self.looks[k]
            if L and L.job.done then
                local ok, why = Alone.send(self, k)
                self.stuck = not ok and why or nil
                if ok ~= true then self.tryAgain = self.time + (ok == "outdated" and 0 or D.again) end
            elseif not next(self.looks) then
                Alone.look(self, k, "back")
            end
        elseif self.looks[k] and self.looks[k].what == "back" then
            self:looksNoMore(k)
        end
    end end
    Alone.update(self, i, cut, intoRow, dt)

    local lead, next2 = self.lead, self.second
    -- (it has left the place it waited at)
    if next2 and self.rows.units[next2].spot and r.enters[next2] and self:alongRow(next2, i) > r.enters[next2] then
        self.rows.units[next2].spot = nil
    end
    local rig, rigDriver, second = self.rigs[lead], self.rigDrivers[lead], self.rigs[next2]
    local chopperSpeed = math.huge
    for k in ipairs(self.rigs) do if self:owns(k) then speeds[k] = trips and trips:speedOf(k) or D.followSpeed end end
    for k, turn in pairs(self.free) do
        local o = self.order[turn]
        for p, w in ipairs(o and o.who or {}) do
            if w == k then speeds[k] = math.min(D.followSpeed, (self:allowed(turn, p))) end
        end
    end
    for k, j in pairs(self.followers) do
        if self.row > j and self:alongRow(k, j) > rows[j].length then self.followers[k] = nil end
        -- behind whoever is last of the others in that lane, as rule A has it
        local last = next2 and rows[j].enters[next2] and next2 or lead
        if last and rows[j].enters[last] then
            local ahead = self:alongRow(last, j) - self:alongRow(k, j)
            if self.outward[k] and ahead > behind(self.rigs[last], self.rigs[k], 0) then
                -- (the others are by: out over the edge on its own way, traffic.Traffic sees to the rest)
                self.followers[k], self.outward[k] = nil, nil
            else
                speeds[k] = math.min(speeds[k], Beside.stopWithin(ahead - behind(self.rigs[last], self.rigs[k], 0),
                        self.rigs[k].deceleration, 1))
            end
        elseif self.row == j then
            speeds[k] = 0
        end
    end
    for k, j in pairs(self.goRound) do
        -- (well behind them: at a corner they stand out on the grass, beside its way, and then turn in front of it)
        local last = next2 and rows[j].enters[next2] and next2 or lead
        if last and rows[j].enters[last] and r.pass.opens then
            local ahead = self:alongRow(last, j) - self:alongRow(k, j) - D.roundGap
            speeds[k] = math.min(speeds[k], Beside.stopWithin(ahead - behind(self.rigs[last], self.rigs[k], 0), self.rigs[k].deceleration, 1))
        end
    end
    if lead then
        -- (beside: team.Beside says)
        speeds[lead] = self.beside and math.huge or D.turnSpeed
    end
    if lead and not self.beside and not self.turning and r.enters[lead] then
        -- it comes to the standing chopper: to its place at the pipe, not past it
        local place = self.rows:standsAtPipe(i, lead, fills[lead], along)
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(place - self:alongRow(lead, i), rig.deceleration, 1))
    end
    if self.called then speeds[self.called.k] = Alone.speed(self, i, along) end
    if second then
        -- closing up on the first one, both measured along their ways beside this row: where the first one is hidden
        -- round a bend too (traffic.Traffic sees it only once it is in its way)
        local j = i
        if not (r.enters[next2] and r.enters[lead]) then j = i - 1 end
        if rows[j] and rows[j].enters[next2] and rows[j].enters[lead] then
            local ahead = self:alongRow(lead, j) - self:alongRow(next2, j)
            -- (rule A: 1 s and the braking distance on top of the gap standing)
            speeds[next2] = math.min(D.followSpeed, Beside.stopWithin(ahead - behind(rig, second, 0), second.deceleration, 1))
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
    for _, w in ipairs(o and o.who or {}) do if w == lead then ordered = true end end
    if not ordered and self.turning and not r.curve and lead and rows[i - 1] and rows[i - 1].enters[lead]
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
    if r.curve and self.beside then
        -- (slower round the bend through the maize: it comes out of it onto its line, not beyond)
        local q = Course.project(r.course.sections[1], c.x, c.z, self.curveHint, Beside.DEFAULTS.window)
        self.curveHint = q.index
        if q.s - r.curveAt < r.curve.length then chopperSpeed = math.min(chopperSpeed, D.bendSpeed) end
    end
    if self.halts then
        chopperSpeed = 0
        -- (its way off is worked out from where it stands)
        if lead and self.thinks and self.thinks.now then speeds[lead] = 0 end
    elseif self.beside and rows[i + 1] and self:isThinking() then
        chopperSpeed = math.min(chopperSpeed, Beside.stopWithin(r.maize - along - D.holdAt, c.deceleration, D.reactionTime))
    end
    if self.over then return chopperSpeed, speeds end
    if not lead then return 0, speeds end
    local from = self.turning and rows[i - 1]
    if from and from.pass.opens and r.curve and not r.pass.opens then
        -- (a full one turns off by the gate in front of it)
        local E = Rows.edge(self.field)
        for k in pairs(self.free) do
            local v = self.rigs[k]
            if self.state[k] == "leaving" and v.tx > E.x0 and v.tx < E.x1 and v.tz > E.z0 and v.tz < E.z1 then
                speeds[lead] = math.min(speeds[lead], D.behindFull)
            end
        end
    end
    if from and from.pass.opens and r.curve and not r.pass.opens and self:isCloseBehind(lead) then
        -- (it loaded close behind the chopper: that gets away from it first)
        local ahead = Pattern.along(from.pass, c.x, c.z) - c.bodyRear - rig.tractorFront - self:alongRow(lead, i - 1)
        local v = math.abs(rig.speed)
        self.gotAway = ahead > D.standstillGap + v + v * v / (2 * rig.deceleration)

        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(ahead - D.standstillGap, rig.deceleration, 1))
    end
    -- (until the chopper sets off into the maize: no further than its place; a planned way may go past it first and
    -- reverse to it)
    if (self.turning or not r.curve and along < r.standAt + 0.5) and r.rigStart and rigDriver:sectionIndex() == r.rigSections[lead] then
        -- (measured on its way: it has to brake while it is still in the bend, and the chopper still turns)
        local room = r.rigStart - self:alongRow(lead, i)
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(room, rig.deceleration, D.reactionTime))
    end

    local before = math.huge        -- how fast it may come up to the maize
    if intoRow and r.curve and r.pass.entry then
        -- (in by the gate it sets off from standing across the row: how far round its bend into the maize it is, not along
        -- the row; a little beside its place it came into the maize along it, nothing at its pipe. At the other corners the
        -- unloaders' ways are worked out with where it stands along the row)
        local q = Course.project(r.course.sections[1], c.x, c.z, self.curveHint, Beside.DEFAULTS.window)
        before = Beside.stopWithin(r.curveAt - q.s, c.deceleration, D.reactionTime)
    elseif intoRow then
        before = Beside.stopWithin(r.standAt - along, c.deceleration, D.reactionTime)
    end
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
    local T = self.team[i]
    if T.slack and not self.second and r.pass.opens and self.field.openAround then
        -- (alone behind the chopper, full before the row ends: it keeps a little further back, so that it gets past the
        -- standing chopper on its way out over the edge of the field, Rows:followsRound)
        -- (once it is on its lane, and nearly full)
        local perMetre = r.pass.width * self.litres / rig.trailerSpec.load.capacity
        T.extra = r.enters[lead] and self:alongRow(lead, i) > r.enters[lead] + D.fallsAfter
                and (fills[lead] > D.fallsFrom and fills[lead] + (r.maize - self.cut) * perMetre > Beside.DEFAULTS.fullFill
                     or not self:canTurn())
                and math.min(D.fallsBehind, T.slack - D.fallsBehindSlack) or nil
    end
    local cc, cr = T:update(fills[lead])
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
