--[[
drive-lab - team.RowTeam (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

How fast the chopper and its unloaders may drive on the ways of team.Rows, each frame (features/row_end.feature; with
two unloaders features/two_unloaders.feature):
  beside  in a row: team.Beside (the pipe over the first unloader's wagon); the chopper harvests
  turn    from the end of a row on each drives its own way to the next one. The ways are known to the end, so who goes
          first where is worked out beforehand (RowTeam:foresee, team.TurnOrder): each way driven in thought with
          drive.Driver, then the quickest order without anyone in another's way. In the turn each goes on only as far as
          the others' progress allows. The chopper goes as far as to stand before the maize.
  Beside again once the chopper is on its way into the row and its unloader on the lane beside it; the chopper does
  not go into the maize before the pipe reaches the wagon.
  A second unloader drives behind the first one: rule A (traffic.Traffic) keeps it there; in the turn it is in the
  order with the other two.
  Where the wagon at the pipe is full (team.Changes) the next one takes over, features/change_wagons.feature: within a row
  the full one's way leads it out to the side, the pipe still over it, and the next one drives up past it; as soon as
  its wagon is the nearer one to the pipe, that fills it (the game chooses so itself: notes/pipe-reach.md). At a row's end
  the next one is the one at the pipe from there on. Either way the full one is in the order of the turn after that row as
  it drives off. Beyond that only rule A holds for it.
They are a team all the time (traffic.Traffic: their ways beside each other are no merge); rule A holds between them.
]]
local Beside = require("team.Beside")
local Changes = require("team.Changes")
local Rows = require("team.Rows")
local Pattern = require("team.Pattern")
local TurnOrder = require("team.TurnOrder")
local Driver = require("drive.Driver")
local Obstacles = require("world.Obstacles")
local Course = require("drive.Course")

local RowTeam = {}
RowTeam.__index = RowTeam
RowTeam.DEFAULTS = {
    turnSpeed = 15 / 3.6,       -- m/s, the unloader on its way round ...
    followSpeed = 25 / 3.6,     -- m/s, the second one, closing up; a full one on its way off
    followGap = 2,              -- m it is further behind than rule A asks for (in a bend the wagon ahead cuts in)
    clear = 0.2,                -- m between an outline on its way round and the maize or the edge, at least
    lateralAcceleration = 1.0,  -- m/s^2 ... in its bends about as fast as plan.Planner drove them in thought (3 m/s)
    reactionTime = 0.3,
    onLane = 0.8, aligned = math.cos(math.rad(8)),
    slot = 0.5,                 -- s between the moments driven in thought
    quickEnough = 13,           -- slots longer than the chopper alone: a way round that good is taken at once
    aheadOf = 1.5,              -- m the turn begins further on than where the unloader should be when the row ends
    leaves = 130,               -- m of a full one's way off the field that are in the order of the turn it leaves in
    headStart = 2,              -- s later than reckoned it may set off
    runUp = 20,                 -- m they are driven in thought before that
    longest = 240,              -- s a turn may take at most
    standstillGap = 5.5, sideMargin = 0.5,      -- rule A, with what traffic.Traffic keeps in hand
    offWay = 0.15,              -- m more each side: it does not drive quite as in thought
    short = 0.3,                -- m it stands before the place it may not pass yet
}

--- each section's start along the whole way
local function startsOf(course)
    local out, s = {}, 0
    for i, sec in ipairs(course.sections) do out[i] = s; s = s + sec.length end
    return out
end

--- Everything worked out before they set off: team.Rows' ways, and for each turn who goes first where. Of the ways
--- for a turn that cost no planning (Rows.attempts) the quickest is taken, or the first that is quick enough; only
--- where none will do, the planned ones are tried one after the other.
--- makeChopper(pose), makeRigs (by unloader: make(pose)): vehicles as the mod foresees them; opts: fill (by unloader);
--- chopper, rigs (by unloader): how each is driven (drive.Driver's options: speed, reverseSpeed, lateralAcceleration)
--- -> { plan, order (by turn), chopper, rigs (each: course, starts, its options) } or nil, { row, reason }
function RowTeam.prepare(field, makeChopper, makeRigs, opts)
    local known, models, capacity, refused = {}, {}, {}, {}
    for k, make in ipairs(makeRigs) do
        models[k] = make({ x = 0, z = 0, yaw = 0 })
        capacity[k] = models[k].trailerSpec.load.capacity
    end
    while true do
        local changes = field.gate and Changes.plan(Rows.passes(field), {
            litresPerSquareMetre = field.expected or field.litresPerSquareMetre, capacity = capacity, fill = opts.fill,
            refused = refused }) or {}
        local prepared, why = RowTeam.prepareWith(changes, field, makeChopper, makeRigs, opts, models, known)
        if prepared then return prepared end
        -- (no way off the field from there: the place before that)
        local c = why.change and changes[why.row]
        if not c then return nil, why end
        refused[Changes.key(c.from, why.row, not c.at)] = true
    end
end

function RowTeam.prepareWith(changes, field, makeChopper, makeRigs, opts, models, known)
    local D, at0 = RowTeam.DEFAULTS, { x = 0, z = 0, yaw = 0 }
    local tries, ahead = {}, {}
    local self = setmetatable({ makeChopper = makeChopper, makeRigs = makeRigs, order = {}, rigs = {} }, RowTeam)
    local function driven(sections, how)
        local like = {}
        for k, v in pairs(how or {}) do like[k] = v end
        like.course = Course.new(sections)
        like.starts = startsOf(like.course)
        return like
    end
    local function plan(upTo)
        local p, why = Rows.plan(field, makeChopper(at0), models, { fill = opts.fill, tries = tries, upTo = upTo, known = known,
                                                                         changes = changes, ahead = ahead })
        if not p then return nil, why.reason, why.change and why end
        self.plan = p
        self.chopper = driven(p.chopper, opts.chopper)
        for k, sections in ipairs(p.rigs) do self.rigs[k] = driven(sections, opts.rigs and opts.rigs[k]) end
        return true
    end
    local passes = Rows.passes(field)
    for i = 1, #passes - 1 do
        local attempts, quick = Rows.attempts(Rows.isCorner(passes[i], passes[i + 1]))
        local best, reason, noWay
        -- a change in this row or at its end: if the full one would come back against the next one, off the field the
        -- other way round, ahead of them
        local changed = changes[i] and true or nil
        for round = 1, changed and 2 or 1 do
            if not best then ahead[i] = round == 2 end
            for k = 1, best and 0 or changed and quick or #attempts do
                if k > quick and best then break end
                tries[i] = k
                local ok, order
                ok, reason, noWay = plan(i)
                if noWay then break end
                if ok then order, reason = self:foresee(i) end
                if order and (not best or order.slots < best.order.slots) then best = { order = order, try = k } end
                if best and best.order.slots <= #best.order.moments[1] + D.quickEnough then break end
            end
        end
        if not best then return nil, noWay or { row = i, reason = reason, change = changed } end
        tries[i], self.order[i] = best.try, best.order
    end
    local ok, reason, why = plan()
    if not ok then return nil, why or { row = #passes, reason = reason } end
    self.tries = tries
    return self
end

--- where on its way (m, over all sections) an unloader is `along` its lane beside row r
local function onWay(like, r, k, along)
    local i = r.rigSections[k]
    local sec = like.course.sections[i]
    local x, z = Pattern.at(r.pass, along, r.aside)
    local near, best = 1, math.huge
    for m, p in ipairs(sec.points) do
        local d = (p.x - x) ^ 2 + (p.z - z) ^ 2
        if d < best and math.cos(p.yaw - r.pass.yaw) > 0.9 then near, best = m, d end
    end
    return like.starts[i] + Course.project(sec, x, z, near, 6).s
end

--- prepared: RowTeam.prepare's; rigs, rigDrivers by unloader
function RowTeam.new(chopper, rigs, prepared, chopperDriver, rigDrivers)
    local self = setmetatable({}, RowTeam)
    self.chopper, self.rigs, self.plan, self.order = chopper, rigs, prepared.plan, prepared.order
    self.chopperDriver, self.rigDrivers = chopperDriver, rigDrivers
    self.chopperStarts, self.rigStarts = prepared.chopper.starts, {}
    self.rigEnds, self.places = {}, {}
    for k, like in ipairs(prepared.rigs) do
        self.places[k] = {}
        for i, r in ipairs(self.plan.rows) do
            if r.rigSections[k] then self.places[k][i] = onWay(like, r, k, r.rigStart) end
        end
    end
    for k, r in ipairs(prepared.rigs) do self.rigStarts[k], self.rigEnds[k] = r.starts, r.course.length end
    self.row, self.beside = 1, true
    self.team, self.teamOut, self.rigSpeeds = {}, {}, {}
    for i, r in ipairs(self.plan.rows) do
        local c = r.change and r.change.at and r.change
        self.team[i] = Beside.new(chopper, rigs[c and c.to or r.crew[1] ], r.course, r.way)
        if c then
            local out = Beside.new(chopper, rigs[c.from], r.course, r.wayOut)
            -- (out there the pipe reaches less far forwards and back)
            local lateral = r.wayOut.lateral + Rows.pullOut(rigs[c.from], rigs[c.to])
            local reach = chopper.pipe.reach - out.D.reachMargin
            out.maxBack = math.sqrt(math.max(0, reach * reach - lateral * lateral))
            self.teamOut[i] = out
        end
    end
    self.lead, self.second = self.plan.rows[1].crew[1], self.plan.rows[1].crew[2]
    self.free = {}                      -- by unloader: it is full and drives off
    return self
end

--- which unloader is at the pipe
function RowTeam:rigAtPipe() return self.lead end

--- the next one takes over
function RowTeam:change(crew)
    self.free[self.lead] = self.row         -- (the turn whose order it is in)
    self.lead, self.second = crew[1], crew[2]
end

--- how far a wagon's loading point is from where the pipe turns
local function fromPipe(chopper, rig, fill)
    local x, z = rig:loadPoint(fill)
    local b = chopper.pipe.behind
    return math.sqrt((x - chopper.x + math.sin(chopper.yaw) * b) ^ 2 + (z - chopper.z + math.cos(chopper.yaw) * b) ^ 2)
end

--- is the unloader on the lane beside the row
function RowTeam.onLane(v, row)
    local D = RowTeam.DEFAULTS
    local _, aside = Pattern.along(row.pass, v.x, v.z)
    return math.abs(aside - row.aside) < D.onLane and math.cos(v.yaw - row.pass.yaw) > D.aligned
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

--- how far behind the first unloader's place on its way the second one's is, both standing or at speed v
local function behind(first, second, v)
    local D = RowTeam.DEFAULTS
    return first.hitchOffset + first.trailerSpec.pivot + first.trailerRear + second.tractorFront
            + D.standstillGap + D.followGap + v + v * v / (2 * second.deceleration)
end

--- who goes first where in the turn after row i: { who ("chopper" or which unloader), moments, need (team.TurnOrder) }
--- by place in the order: the chopper, the unloader at the pipe, the one behind it
function RowTeam:foresee(i)
    local D, P = RowTeam.DEFAULTS, self.plan
    local r, n = P.rows[i], P.rows[i + 1]
    local ground = Obstacles.new(r.ground)
    local speed = self.chopper.speed
    local cx, cz = Pattern.at(r.pass, r.workTo)
    local c = self.makeChopper({ x = cx, z = cz, yaw = r.pass.yaw, speed = speed })
    local function before(v) return n.standAt - Pattern.along(n.pass, v.x, v.z) end        -- m to where it stands
    local moments = {}
    moments[1] = foreseen(c, self.chopper, r.chopperSection, function(v, section)
        return section == n.chopperSection and before(v) <= 0.5 and before(v) > -3 and math.abs(v.speed) < 0.3
                and math.cos(v.yaw - n.pass.yaw) > D.aligned
    end, speed, function(v, section)
        return section == n.chopperSection and math.cos(v.yaw - n.pass.yaw) > 0.7
                and Beside.stopWithin(before(v), v.deceleration, D.reactionTime) or nil
    end)
    -- the unloaders: from where they are when the chopper is at the end of the row (the first one may be in its bend
    -- already) to where they stand when it stands before the next one
    -- (a change at the end of the row: the one at the pipe is then the one behind it until here)
    local first, who = nil, { "chopper" }
    local changed = r.change and not r.change.at
    for role, k in ipairs(r.after) do
        local like = self.rigs[k]
        who[1 + role] = k
        local from = onWay(like, r, k, r.rigStart) + r.rigEnd - r.rigStart + D.aheadOf
        local to = onWay(like, n, k, n.rigStart)
        local own = self.makeRigs[k]({ x = 0, z = 0, yaw = 0 })
        if role == 1 then
            first = own
            if changed then from = from - behind(self.makeRigs[r.change.from]({ x = 0, z = 0, yaw = 0 }), own, speed) end
        else
            from, to = from - behind(first, own, speed), to - behind(first, own, 0)
        end
        local pose, section = poseAt(like, from - D.runUp, speed)
        moments[1 + role] = foreseen(self.makeRigs[k](pose), like, section, function(v, _, at)
            return at >= to - 0.5 and math.abs(v.speed) < 0.3
        end, D.turnSpeed, function(v, _, at)
            if at < from then return speed end
            return Beside.stopWithin(to - at, v.deceleration, D.reactionTime)
        end, ground, from)
        if not moments[1 + role] then return nil, "too close to the maize or the edge" end
    end
    if r.change then
        -- the full one on its way off, as far as it might be in their way
        local k = r.change.from
        local like = self.rigs[k]
        local from = onWay(like, r, k, r.leavesAt) + (changed and D.aheadOf or 0)
        -- (changed within the row: it has been on its way for so long when the row ends)
        local since = changed and 0 or math.max(0, (r.workTo - r.change.at) / speed - D.headStart)
        local pose, section = poseAt(like, from - D.runUp, speed)
        local to = math.min(from + D.leaves + since * D.followSpeed, like.course.length - 1)
        local way = foreseen(self.makeRigs[k](pose), like, section, function(_, _, at) return at >= to end, D.followSpeed,
                function(_, _, at) return at < from and speed or nil end, nil, from)
        if not way then return nil, "the full one does not get off" end
        local rest = {}
        for m = math.floor(since / D.slot) + 1, #way do rest[#rest + 1] = way[m] end
        if #rest > 1 then who[3], moments[3] = k, rest end
    end
    local order = moments[1] and TurnOrder.solve(moments, { unhurried = { [3] = true } })
    if not order then return nil, "no order in which all get through" end
    return { who = who, moments = moments, need = order.need, slots = order.slots }
end

--- how far along its whole way a vehicle is
local function at(driver, starts)
    return (starts[driver.index] or math.huge) + (driver.projected and driver.s or 0)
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
        if who == "chopper" then return at(self.chopperDriver, self.chopperStarts) end
        return at(self.rigDrivers[who], self.rigStarts[who])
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

--- does the chopper harvest now (its header is down)
function RowTeam:working()
    local r = self.plan.rows[self.row]
    local a = Pattern.along(r.pass, self.chopper.x, self.chopper.z)
    return self.beside and a >= r.workFrom and a <= r.workTo
end

--- is an unloader where it ends (the one at the pipe and a full one drive to the end of their way)
function RowTeam:isDone(k) return k == self.second and self.secondThere or false end

--- fills: by unloader (0..1) -> the chopper's speed and the unloaders' (a table by unloader, its own) (m/s)
function RowTeam:update(fills)
    local D, c, speeds = RowTeam.DEFAULTS, self.chopper, self.rigSpeeds
    local rows = self.plan.rows
    local r = rows[self.row]
    local along = Pattern.along(r.pass, c.x, c.z)
    if self.beside and along > r.workTo then
        self.beside = false
        if rows[self.row + 1] then
            if r.change and self.lead == r.change.from then self:change(r.after) end
            self.row = self.row + 1
            r = rows[self.row]
            along = Pattern.along(r.pass, c.x, c.z)
        else
            self.over = true
        end
    end
    local i = self.row
    local lead, second = self.lead, self.rigs[self.second]
    local rig, rigDriver = self.rigs[lead], self.rigDrivers[lead]
    -- (forwards on its way to the maize; without reversing the whole turn is one section: facing into the row)
    local intoRow = self.chopperDriver:sectionIndex() == r.chopperSection and math.cos(c.yaw - r.pass.yaw) > 0.7
    if not self.beside and not self.over then
        self.beside = intoRow and rigDriver:sectionIndex() == r.rigSections[lead] and RowTeam.onLane(rig, r)
    end

    local chopperSpeed = math.huge
    for k, turn in pairs(self.free) do
        speeds[k] = D.followSpeed
        local o = self.order[turn]
        if o and o.who[3] == k then speeds[k] = math.min(D.followSpeed, (self:allowed(turn, 3))) end
    end
    speeds[lead] = self.beside and math.huge or D.turnSpeed        -- (beside: team.Beside says)
    local next2, secondDriver, secondStarts = self.second, self.rigDrivers[self.second], self.rigStarts[self.second]
    if second then
        -- closing up on the first one, both measured along their ways from their place beside this row: where the
        -- first one is hidden round a bend too (traffic.Traffic sees it only once it is in its way)
        local ahead = at(rigDriver, self.rigStarts[lead]) - self.places[lead][i] - at(secondDriver, secondStarts)
                + self.places[next2][i]

        -- (rule A: 1 s and the braking distance on top of the gap standing)
        speeds[next2] = math.min(D.followSpeed, Beside.stopWithin(ahead - behind(rig, second, 0), second.deceleration, 1))
    end
    -- the last row: the second one ends behind the first one's end
    if second and i == #rows then
        local room = self.rigEnds[next2] - behind(rig, second, 0) - at(secondDriver, secondStarts)
        speeds[next2] = math.min(speeds[next2], Beside.stopWithin(room, second.deceleration, D.reactionTime))
        self.secondThere = self.over and math.abs(second.speed) < 0.05 and room < 2 * D.short
    end
    --- what the turn before this row allows the one at place p of its order
    local o = self.order[i - 1]
    local function limit(p, but)
        local v, mine, last = self:allowed(i - 1, p, but)
        if p == 1 then
            chopperSpeed = math.min(chopperSpeed, v)
        else
            local k = o.who[p]
            if self.free[k] then return end
            if not but and mine >= 1 and mine < last then v = math.min(v, D.turnSpeed) end
            speeds[k] = math.min(speeds[k], v)
        end
    end
    -- (the second one may still be in the turn when the others are in the row)
    if o then
        limit(1, self.beside and 2 or nil)
        limit(2, self.beside and 1 or nil)
        if o.who[3] then limit(3) end
    end
    if self.over then return chopperSpeed, speeds end
    -- (until the chopper sets off into the maize: no further than its place; a planned way may go past it first and
    -- reverse to it)
    if along < r.standAt + 0.5 and rigDriver:sectionIndex() == r.rigSections[lead] and RowTeam.onLane(rig, r) then
        local room = r.rigStart - Pattern.along(r.pass, rig.x, rig.z)
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(room, rig.deceleration, D.reactionTime))
    end

    local before = math.huge        -- how fast it may come up to the maize
    if intoRow then before = Beside.stopWithin(r.standAt - along, c.deceleration, D.reactionTime) end
    if not self.beside then return math.min(before, chopperSpeed), speeds end
    local change = r.change
    local out = change and lead == change.from and self.teamOut[i]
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
                self:change({ change.to })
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
        local room = nextTurn.moments[2][1].at - at(rigDriver, self.rigStarts[lead])
        speeds[lead] = math.min(speeds[lead], Beside.stopWithin(room, rig.deceleration, D.reactionTime))
    end
    return math.min(math.max(cc, before), chopperSpeed), speeds
end

return RowTeam
