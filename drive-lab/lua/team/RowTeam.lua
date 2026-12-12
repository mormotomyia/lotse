--[[
drive-lab - team.RowTeam (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

How fast the chopper and its unloaders may drive on the ways of team.Rows, each frame (features/row_end.feature; with
two unloaders features/two_unloaders.feature):
  beside  in a row: team.Beside (the pipe over the wagon); the chopper harvests
  turn    from the end of a row on each drives its own way on. The ways are known to the end, so who goes first where
          is worked out beforehand (RowTeam:foresee, team.TurnOrder): each way driven in thought with drive.Driver,
          then the quickest order without anyone in another's way. In the turn each goes on only as far as the others'
          progress allows. The chopper goes as far as to stand before the maize.
          One unloader: the chopper and it. Two: the chopper, the one that comes from its waiting place to the pipe,
          and the one that leaves until it is out of the way (that one is in no hurry).
  Beside again once the chopper is on its way into the row and its unloader on the lane beside it; the chopper does
  not go into the maize before the pipe reaches the wagon.
  Two unloaders: an order counts from each one's first moment on. The next unloader goes no further than its waiting
  place before the chopper is at the end of the row; if it is not there yet, the other two stay at the end of the row.
They are a team all the time (traffic.Traffic: their ways beside each other are no merge); rule A holds between them.
]]
local Beside = require("team.Beside")
local Rows = require("team.Rows")
local TurnOrder = require("team.TurnOrder")
local Driver = require("drive.Driver")
local Course = require("drive.Course")

local RowTeam = {}
RowTeam.__index = RowTeam
RowTeam.DEFAULTS = {
    turnSpeed = 15 / 3.6,       -- m/s, the unloader on its way round ...
    backSpeed = 25 / 3.6,       -- m/s, the one on its way back along the rows to its next place
    lateralAcceleration = 1.0,  -- m/s^2 ... in its bends about as fast as plan.Planner drove them in thought (3 m/s)
    reactionTime = 0.3,
    onLane = 0.5, aligned = math.cos(math.rad(8)),
    slot = 0.5,                 -- s between the moments driven in thought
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

--- Everything worked out before they set off: team.Rows' ways, and for each turn who goes first where. Where there is
--- no way round or no order, that turn is planned again with the next of Rows.ATTEMPTS.
--- makeChopper(pose), makeRigs (by unloader: make(pose)): vehicles as the mod foresees them; opts: fill (by unloader);
--- chopper, rigs (by unloader): how each is driven (drive.Driver's options: speed, reverseSpeed, lateralAcceleration)
--- -> { plan, order (by turn), chopper, rigs (each: course, starts, its options) } or nil, { row, reason }
function RowTeam.prepare(field, makeChopper, makeRigs, opts)
    local at0 = { x = 0, z = 0, yaw = 0 }
    local tries, known = {}, {}
    local models = {}
    for k, make in ipairs(makeRigs) do models[k] = make(at0) end
    local function driven(sections, how)
        local like = {}
        for k, v in pairs(how or {}) do like[k] = v end
        like.course = Course.new(sections)
        like.starts = startsOf(like.course)
        return like
    end
    while true do
        local plan, why = Rows.plan(field, makeChopper(at0), models, { fill = opts.fill, tries = tries, known = known })
        if plan then
            local self = setmetatable({ plan = plan, makeChopper = makeChopper, makeRigs = makeRigs, order = {}, rigs = {} },
                    RowTeam)
            self.chopper = driven(plan.chopper, opts.chopper)
            for k, sections in ipairs(plan.rigs) do self.rigs[k] = driven(sections, opts.rigs and opts.rigs[k]) end
            for i = 1, #plan.rows - 1 do
                self.order[i] = self:foresee(i)
                if not self.order[i] then why = { row = i, reason = "no order in which all get through" }; break end
            end
            if not why then return self end
        end
        tries[why.row] = (tries[why.row] or 1) + 1
        if tries[why.row] > #Rows.ATTEMPTS then return nil, why end
    end
end

--- prepared: RowTeam.prepare's; rigs, rigDrivers by unloader
function RowTeam.new(chopper, rigs, prepared, chopperDriver, rigDrivers)
    local self = setmetatable({}, RowTeam)
    self.chopper, self.rigs, self.plan, self.order = chopper, rigs, prepared.plan, prepared.order
    self.chopperDriver, self.rigDrivers = chopperDriver, rigDrivers
    self.chopperStarts, self.rigStarts = prepared.chopper.starts, {}
    for k, r in ipairs(prepared.rigs) do self.rigStarts[k] = r.starts end
    self.row, self.beside = 1, true
    self.team, self.rigSpeeds = {}, {}
    for i, r in ipairs(self.plan.rows) do self.team[i] = Beside.new(chopper, rigs[r.rig], r.course, r.way) end
    return self
end

--- which unloader is at the pipe now, or comes to it
function RowTeam:rigAtPipe()
    return self.plan.rows[self.row].rig
end

--- is the unloader on the lane beside the row
function RowTeam.onLane(v, row)
    local D = RowTeam.DEFAULTS
    return math.abs(v.x - (row.x + row.way.lateral)) < D.onLane and math.cos(v.yaw) * row.dir > D.aligned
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

--- a vehicle driven in thought from (section, pose) on its driver's course until done(v, section): its moments
local function foreseen(v, like, section, done, speed, capOf)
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
    local out, t, nextT = {}, 0, 0
    while true do
        local cmd = d:update(0.05, { pose = v:pose(), trailer = v.trailerPose and v:trailerPose() or nil,
                                     speedCap = capOf(v, d.index) })
        local over = done(v, d.index)
        if t >= nextT - 1e-9 or over then
            nextT = nextT + D.slot
            local sec = like.course.sections[math.min(d.index, #like.course.sections)]
            local m = moment(v, sec.reverse)
            -- (just come to its next section: at its start, d.s is still the last one's end)
            m.section, m.at = d.index, (starts[d.index] or 0) + (d.projected and (d.s or q.s) or 0)
            out[#out + 1] = m
        end
        if over then break end
        if t > D.longest then return nil end
        v:step(0.05, cmd)
        t = t + 0.05
    end
    -- the room ahead: the places its front comes to within rule A's gap on the same section, straight on at its end
    for i, m in ipairs(out) do
        local gap = D.standstillGap + m.speed + m.speed * m.speed / (2 * m.decel)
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

--- who goes first where in the turn after row i: { who ("chopper" or which unloader), moments, need (team.TurnOrder) }
--- by place in the order: the chopper, the unloader that comes to the next row, the one that leaves (if another)
function RowTeam:foresee(i)
    local D, P = RowTeam.DEFAULTS, self.plan
    local r, n = P.rows[i], P.rows[i + 1]
    local function zAt(row, along) return row.along(along) end          -- (its own inverse)
    local yaw = r.dir > 0 and 0 or math.pi
    local c = self.makeChopper({ x = r.x, z = zAt(r, r.workTo), yaw = yaw, speed = self.chopper.speed })
    local moments = {}
    moments[1] = foreseen(c, self.chopper, r.chopperSection, function(v, section)
        return section == n.chopperSection and n.along(v.z) >= n.standAt - 0.5 and math.abs(v.speed) < 0.3
    end, self.chopper.speed, function(v, section)
        return section == n.chopperSection and Beside.stopWithin(n.standAt - n.along(v.z), v.deceleration, D.reactionTime)
                or nil
    end)
    local atEnd = { x = r.x + r.way.lateral, z = zAt(r, r.rigEnd), yaw = yaw, speed = self.chopper.speed }
    local two = n.rig ~= r.rig
    local from, section = atEnd, r.rigSection
    if two then from, section = { x = n.wait.x, z = n.wait.z, yaw = n.wait.yaw, speed = 0 }, n.waitSection end
    -- (a way round without reversing is one section with both rows: on the next row's lane, not only on its section)
    local function inNext(v, s) return s == n.rigSection and RowTeam.onLane(v, n) end
    moments[2] = foreseen(self.makeRigs[n.rig](from), self.rigs[n.rig], section, function(v, s)
        return inNext(v, s) and n.along(v.z) >= n.rigStart - 0.5 and math.abs(v.speed) < 0.3
    end, D.turnSpeed, function(v, s)
        return inNext(v, s) and Beside.stopWithin(n.rigStart - n.along(v.z), v.deceleration, D.reactionTime) or nil
    end)
    if two then
        moments[3] = foreseen(self.makeRigs[r.rig](atEnd), self.rigs[r.rig], r.rigSection, function(v)
            return math.cos(v.yaw - r.leave.yaw) > D.aligned and (v.z - r.leave.z) * r.dir < 0.5
        end, D.turnSpeed, function() return nil end)
    end
    if not (moments[1] and moments[2] and (moments[3] or not two)) then return nil end
    local order = TurnOrder.solve(moments, { unhurried = { [3] = true } })
    return order and { who = { "chopper", n.rig, two and r.rig or nil }, moments = moments, need = order.need,
                       slots = order.slots }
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
            -- (in the turn itself the chopper and who was beside it are past their first moments, or as good as)
            if i < self.row and not (q == 2 and #o.who > 2) then others[q] = math.max(1, others[q]) end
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
    return Beside.stopWithin(moments[k].at - atNow - D.short, v.deceleration, D.reactionTime), mine, #moments
end

--- does the chopper harvest now (its header is down)
function RowTeam:working()
    local r = self.plan.rows[self.row]
    local a = r.along(self.chopper.z)
    return self.beside and a >= r.workFrom and a <= r.workTo
end

--- fills: by unloader (0..1) -> the chopper's speed and the unloaders' (a table by unloader, its own) (m/s)
function RowTeam:update(fills)
    local D, c, speeds = RowTeam.DEFAULTS, self.chopper, self.rigSpeeds
    local rows = self.plan.rows
    local r = rows[self.row]
    local along = r.along(c.z)
    if self.beside and along > r.workTo then
        self.beside = false
        if rows[self.row + 1] then
            self.row = self.row + 1
            r = rows[self.row]
            along = r.along(c.z)
        else
            self.over = true
        end
    end
    local i, rig = self.row, self.rigs[r.rig]
    local intoRow = self.chopperDriver:sectionIndex() == r.chopperSection
    if not self.beside and not self.over then
        self.beside = intoRow and self.rigDrivers[r.rig]:sectionIndex() == r.rigSection and RowTeam.onLane(rig, r)
    end

    local chopperSpeed = math.huge
    for k = 1, #self.rigs do speeds[k] = D.backSpeed end
    if #self.rigs == 1 or self.over then speeds[r.rig] = D.turnSpeed end
    if self.beside then speeds[r.rig] = math.huge end      -- (team.Beside says)
    --- what turn t allows the one at place p of its order
    local function limit(t, p, but)
        local o = self.order[t]
        if not (o and o.who[p]) then return end
        local v, mine, last = self:allowed(t, p, but)
        if p == 1 then
            chopperSpeed = math.min(chopperSpeed, v)
        else
            if not but and mine >= 1 and mine < last then v = math.min(v, D.turnSpeed) end
            speeds[o.who[p] ] = math.min(speeds[o.who[p] ], v)
        end
    end
    -- the turn they are in (the one that leaves may still be in it when the others are in the row)
    if self.beside then
        limit(i - 1, 1, 2)
        limit(i - 1, 2, 1)
    else
        limit(i - 1, 1)
        limit(i - 1, 2)
    end
    limit(i - 1, 3)
    -- the turn to come: the next unloader no further than its place. Is it not there yet, the others stay in the row
    local o = self.order[i]
    if o and o.who[3] then
        limit(i, 2)
        local coming = o.who[2]
        if momentOf(o.moments[2], at(self.rigDrivers[coming], self.rigStarts[coming])) < 1 then
            limit(i, 1)
            limit(i, 3)
        end
    end
    if self.over then return chopperSpeed, speeds end

    local before = math.huge        -- how fast it may come up to the maize
    if intoRow then before = Beside.stopWithin(r.standAt - along, c.deceleration, D.reactionTime) end
    if not self.beside then return math.min(before, chopperSpeed), speeds end
    local cc, cr = self.team[i]:update(fills[r.rig])
    speeds[r.rig] = math.min(cr, speeds[r.rig])
    return math.min(math.max(cc, before), chopperSpeed), speeds
end

return RowTeam
