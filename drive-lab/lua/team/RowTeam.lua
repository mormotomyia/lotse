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
They are a team all the time (traffic.Traffic: their ways beside each other are no merge); rule A holds between them.
]]
local Beside = require("team.Beside")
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
    followSpeed = 25 / 3.6,     -- m/s, the second one, closing up
    followGap = 2,              -- m it is further behind than rule A asks for (in a bend the wagon ahead cuts in)
    clear = 0.2,                -- m between an outline on its way round and the maize or the edge, at least
    lateralAcceleration = 1.0,  -- m/s^2 ... in its bends about as fast as plan.Planner drove them in thought (3 m/s)
    reactionTime = 0.3,
    onLane = 0.8, aligned = math.cos(math.rad(8)),
    slot = 0.5,                 -- s between the moments driven in thought
    quickEnough = 13,           -- slots longer than the chopper alone: a way round that good is taken at once
    aheadOf = 1.5,              -- m the turn begins further on than where the unloader should be when the row ends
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
    local D, at0 = RowTeam.DEFAULTS, { x = 0, z = 0, yaw = 0 }
    local tries, known, models = {}, {}, {}
    for k, make in ipairs(makeRigs) do models[k] = make(at0) end
    local self = setmetatable({ makeChopper = makeChopper, makeRigs = makeRigs, order = {}, rigs = {} }, RowTeam)
    local function driven(sections, how)
        local like = {}
        for k, v in pairs(how or {}) do like[k] = v end
        like.course = Course.new(sections)
        like.starts = startsOf(like.course)
        return like
    end
    local function plan(upTo)
        local p, why = Rows.plan(field, makeChopper(at0), models, { fill = opts.fill, tries = tries, upTo = upTo, known = known })
        if not p then return nil, why.reason end
        self.plan = p
        self.chopper = driven(p.chopper, opts.chopper)
        for k, sections in ipairs(p.rigs) do self.rigs[k] = driven(sections, opts.rigs and opts.rigs[k]) end
        return true
    end
    local passes = Rows.passes(field)
    for i = 1, #passes - 1 do
        local attempts, quick = Rows.attempts(Rows.isCorner(passes[i], passes[i + 1]))
        local best, reason
        for k = 1, #attempts do
            if k > quick and best then break end
            tries[i] = k
            local ok, order
            ok, reason = plan(i)
            if ok then order, reason = self:foresee(i) end
            if order and (not best or order.slots < best.order.slots) then best = { order = order, try = k } end
            if best and best.order.slots <= #best.order.moments[1] + D.quickEnough then break end
        end
        if not best then return nil, { row = i, reason = reason } end
        tries[i], self.order[i] = best.try, best.order
    end
    local ok, reason = plan()
    if not ok then return nil, { row = #passes, reason = reason } end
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
        for i, r in ipairs(self.plan.rows) do self.places[k][i] = onWay(like, r, k, r.rigStart) end
    end
    for k, r in ipairs(prepared.rigs) do self.rigStarts[k], self.rigEnds[k] = r.starts, r.course.length end
    self.row, self.beside = 1, true
    self.team, self.rigSpeeds = {}, {}
    for i, r in ipairs(self.plan.rows) do self.team[i] = Beside.new(chopper, rigs[1], r.course, r.way) end
    return self
end

--- which unloader is at the pipe
function RowTeam:rigAtPipe() return 1 end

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
    local first
    for k, like in ipairs(self.rigs) do
        local from = onWay(like, r, k, r.rigStart) + r.rigEnd - r.rigStart + D.aheadOf
        local to = onWay(like, n, k, n.rigStart)
        if k == 1 then
            first = self.makeRigs[1]({ x = 0, z = 0, yaw = 0 })
        else
            local own = self.makeRigs[k]({ x = 0, z = 0, yaw = 0 })
            from, to = from - behind(first, own, speed), to - behind(first, own, 0)
        end
        local pose, section = poseAt(like, from - D.runUp, speed)
        moments[1 + k] = foreseen(self.makeRigs[k](pose), like, section, function(v, _, at)
            return at >= to - 0.5 and math.abs(v.speed) < 0.3
        end, D.turnSpeed, function(v, _, at)
            if at < from then return speed end
            return Beside.stopWithin(to - at, v.deceleration, D.reactionTime)
        end, ground, from)
        if not moments[1 + k] then return nil, "too close to the maize or the edge" end
    end
    local order = moments[1] and TurnOrder.solve(moments, { unhurried = { [3] = true } })
    if not order then return nil, "no order in which all get through" end
    return { who = { "chopper", 1, self.rigs[2] and 2 or nil }, moments = moments, need = order.need, slots = order.slots }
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

--- is an unloader where it ends (the first one drives to the end of its way)
function RowTeam:isDone(k) return k == 2 and self.secondThere or false end

--- fills: by unloader (0..1) -> the chopper's speed and the unloaders' (a table by unloader, its own) (m/s)
function RowTeam:update(fills)
    local D, c, speeds, rig = RowTeam.DEFAULTS, self.chopper, self.rigSpeeds, self.rigs[1]
    local rows = self.plan.rows
    local r = rows[self.row]
    local along = Pattern.along(r.pass, c.x, c.z)
    if self.beside and along > r.workTo then
        self.beside = false
        if rows[self.row + 1] then
            self.row = self.row + 1
            r = rows[self.row]
            along = Pattern.along(r.pass, c.x, c.z)
        else
            self.over = true
        end
    end
    local i = self.row
    -- (forwards on its way to the maize; without reversing the whole turn is one section: facing into the row)
    local intoRow = self.chopperDriver:sectionIndex() == r.chopperSection and math.cos(c.yaw - r.pass.yaw) > 0.7
    if not self.beside and not self.over then
        self.beside = intoRow and self.rigDrivers[1]:sectionIndex() == r.rigSections[1] and RowTeam.onLane(rig, r)
    end

    local chopperSpeed = math.huge
    speeds[1] = self.beside and math.huge or D.turnSpeed        -- (beside: team.Beside says)
    local second = self.rigs[2]
    if second then
        speeds[2] = D.followSpeed
        -- closing up on the first one, both measured along their ways from their place beside this row: where the
        -- first one is hidden round a bend too (traffic.Traffic sees it only once it is in its way)
        local ahead = at(self.rigDrivers[1], self.rigStarts[1]) - self.places[1][self.row]
                - at(self.rigDrivers[2], self.rigStarts[2]) + self.places[2][self.row]
        -- (rule A: 1 s and the braking distance on top of the gap standing)
        speeds[2] = math.min(D.followSpeed, Beside.stopWithin(ahead - behind(rig, second, 0), second.deceleration, 1))
    end
    -- the last row: the second one ends behind the first one's end
    if second and i == #rows then
        local room = self.rigEnds[2] - behind(rig, second, 0) - at(self.rigDrivers[2], self.rigStarts[2])
        speeds[2] = math.min(speeds[2], Beside.stopWithin(room, second.deceleration, D.reactionTime))
        self.secondThere = self.over and math.abs(second.speed) < 0.05 and room < 2 * D.short
    end
    --- what the turn before this row allows the one at place p of its order
    local o = self.order[i - 1]
    local function limit(p, but)
        local v, mine, last = self:allowed(i - 1, p, but)
        if p == 1 then
            chopperSpeed = math.min(chopperSpeed, v)
        else
            if not but and mine >= 1 and mine < last then v = math.min(v, D.turnSpeed) end
            speeds[p - 1] = math.min(speeds[p - 1], v)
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
    if along < r.standAt + 0.5 and self.rigDrivers[1]:sectionIndex() == r.rigSections[1] and RowTeam.onLane(rig, r) then
        local room = r.rigStart - Pattern.along(r.pass, rig.x, rig.z)
        speeds[1] = math.min(speeds[1], Beside.stopWithin(room, rig.deceleration, D.reactionTime))
    end

    local before = math.huge        -- how fast it may come up to the maize
    if intoRow then before = Beside.stopWithin(r.standAt - along, c.deceleration, D.reactionTime) end
    if not self.beside then return math.min(before, chopperSpeed), speeds end
    local cc, cr = self.team[i]:update(fills[1])
    speeds[1] = math.min(cr, speeds[1])
    -- (no further than where the order of the next turn begins before it does)
    local nextTurn = self.order[i]
    if nextTurn then
        local room = nextTurn.moments[2][1].at - at(self.rigDrivers[1], self.rigStarts[1])
        speeds[1] = math.min(speeds[1], Beside.stopWithin(room, rig.deceleration, D.reactionTime))
    end
    return math.min(math.max(cc, before), chopperSpeed), speeds
end

return RowTeam
