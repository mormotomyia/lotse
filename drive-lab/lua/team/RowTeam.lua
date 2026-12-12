--[[
drive-lab - team.RowTeam (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

How fast the chopper and its unloader may drive on the ways of team.Rows, each frame (features/row_end.feature):
  beside  in a row: team.Beside (the pipe over the wagon); the chopper harvests
  turn    from the end of a row on each drives its own way to the next one. Both ways are known to the end, so who
          goes first where is worked out beforehand (RowTeam:foresee, team.TurnOrder): each way driven in thought with
          drive.Driver, then the quickest order without either in the other's way. In the turn each goes on only as
          far as the other's progress allows. The chopper goes as far as to stand before the maize.
  Beside again once the chopper is on its way into the row and the unloader on the lane beside it; the chopper does
  not go into the maize before the pipe reaches the wagon.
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
--- makeChopper(pose), makeRig(pose): vehicles as the mod foresees them; opts: fill; chopper, rig: how each is driven
--- (drive.Driver's options: speed, reverseSpeed, lateralAcceleration)
--- -> { plan, order (by turn), chopper, rig (each: course, starts, its options) } or nil, { row, reason }
function RowTeam.prepare(field, makeChopper, makeRig, opts)
    local at0 = { x = 0, z = 0, yaw = 0 }
    local tries, known = {}, {}
    while true do
        local plan, why = Rows.plan(field, makeChopper(at0), makeRig(at0), { fill = opts.fill, tries = tries, known = known })
        if plan then
            local self = setmetatable({ plan = plan, makeChopper = makeChopper, makeRig = makeRig, order = {} }, RowTeam)
            for _, who in ipairs({ "chopper", "rig" }) do
                local like = {}
                for k, v in pairs(opts[who] or {}) do like[k] = v end
                like.course = Course.new(plan[who])
                like.starts = startsOf(like.course)
                self[who] = like
            end
            for i = 1, #plan.rows - 1 do
                self.order[i] = self:foresee(i)
                if not self.order[i] then why = { row = i, reason = "no order in which both get through" }; break end
            end
            if not why then return self end
        end
        tries[why.row] = (tries[why.row] or 1) + 1
        if tries[why.row] > #Rows.ATTEMPTS then return nil, why end
    end
end

--- prepared: RowTeam.prepare's
function RowTeam.new(chopper, rig, prepared, chopperDriver, rigDriver)
    local self = setmetatable({}, RowTeam)
    self.chopper, self.rig, self.plan, self.order = chopper, rig, prepared.plan, prepared.order
    self.chopperDriver, self.rigDriver = chopperDriver, rigDriver
    self.chopperStarts, self.rigStarts = prepared.chopper.starts, prepared.rig.starts
    self.row, self.beside = 1, true
    self.team = {}
    for i, r in ipairs(self.plan.rows) do self.team[i] = Beside.new(chopper, rig, r.course, r.way) end
    return self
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
            if n.at - m.at > gap then left = 0; break end
            m.way[#m.way + 1] = n.front
            left = gap - (n.at - m.at)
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

--- who goes first where in the turn after row i: { a (the chopper's moments), b (the unloader's), needA, needB }
function RowTeam:foresee(i)
    local D, P = RowTeam.DEFAULTS, self.plan
    local r, n = P.rows[i], P.rows[i + 1]
    local function zAt(row, along) return row.along(along) end          -- (its own inverse)
    local yaw = r.dir > 0 and 0 or math.pi
    local c = self.makeChopper({ x = r.x, z = zAt(r, r.workTo), yaw = yaw, speed = self.chopper.speed })
    local a = foreseen(c, self.chopper, r.chopperSection, function(v, section)
        return section == n.chopperSection and n.along(v.z) >= n.standAt - 0.5 and math.abs(v.speed) < 0.3
    end, self.chopper.speed, function(v, section)
        return section == n.chopperSection and Beside.stopWithin(n.standAt - n.along(v.z), v.deceleration, D.reactionTime)
                or nil
    end)
    local u = self.makeRig({ x = r.x + r.way.lateral, z = zAt(r, r.rigEnd), yaw = yaw, speed = self.chopper.speed })
    -- (a way round without reversing is one section with both rows: on the next row's lane, not only on its section)
    local function inNext(v, section) return section == n.rigSection and RowTeam.onLane(v, n) end
    local b = foreseen(u, self.rig, r.rigSection, function(v, section)
        return inNext(v, section) and n.along(v.z) >= n.rigStart - 0.5 and math.abs(v.speed) < 0.3
    end, D.turnSpeed, function(v, section)
        return inNext(v, section) and Beside.stopWithin(n.rigStart - n.along(v.z), v.deceleration, D.reactionTime)
                or nil
    end)
    if not (a and b) then return nil end
    local order = TurnOrder.solve(a, b)
    return order and { a = a, b = b, needA = order.needA, needB = order.needB, slots = order.slots }
end

--- how far along its whole way a vehicle is
local function at(driver, starts)
    return (starts[driver.index] or math.huge) + (driver.projected and driver.s or 0)
end

--- how fast it may go: up to the last of its moments the other's progress allows
local function upTo(moments, need, atNow, otherMoment, v, D)
    local k = 1
    while k < #moments and need[k + 1] <= otherMoment do k = k + 1 end
    if k == #moments then return math.huge end
    return Beside.stopWithin(moments[k].at - atNow - D.short, v.deceleration, D.reactionTime)
end

--- the last of its moments it has come to. One standing before a moment it may go to but not pass counts as there
--- (it stands `short` m before it; else the other one, waiting for it to get there, would wait for ever)
local function momentOf(moments, atNow)
    local k = 1
    while k < #moments and moments[k + 1].at <= atNow + 2 * RowTeam.DEFAULTS.short do k = k + 1 end
    return k
end

--- does the chopper harvest now (its header is down)
function RowTeam:working()
    local r = self.plan.rows[self.row]
    local a = r.along(self.chopper.z)
    return self.beside and a >= r.workFrom and a <= r.workTo
end

--- -> the chopper's and the unloader's speed (m/s)
function RowTeam:update(fill)
    local D, c, rig = RowTeam.DEFAULTS, self.chopper, self.rig
    local r = self.plan.rows[self.row]
    local along = r.along(c.z)
    if self.beside and along > r.workTo then
        self.beside = false
        if self.plan.rows[self.row + 1] then
            self.row = self.row + 1
            r = self.plan.rows[self.row]
            along = r.along(c.z)
        else
            self.over = true
        end
    end
    if self.over then return math.huge, D.turnSpeed end
    local before = math.huge        -- how fast it may come up to the maize
    local intoRow = self.chopperDriver:sectionIndex() == r.chopperSection
    if intoRow then before = Beside.stopWithin(r.standAt - along, c.deceleration, D.reactionTime) end
    if not self.beside then
        local onLane = self.rigDriver:sectionIndex() == r.rigSection and RowTeam.onLane(rig, r)
        if not (intoRow and onLane) then
            local o = self.order[self.row - 1]
            local atC, atR = at(self.chopperDriver, self.chopperStarts), at(self.rigDriver, self.rigStarts)
            local mc, mr = momentOf(o.a, atC), momentOf(o.b, atR)
            return math.min(before, upTo(o.a, o.needA, atC, mr, c, D)),
                   math.min(D.turnSpeed, upTo(o.b, o.needB, atR, mc, rig, D))
        end
        self.beside = true
    end
    local cc, cr = self.team[self.row]:update(fill)
    return math.max(cc, before), cr
end

function RowTeam:isDone() return false end      -- (both drive to the end of their ways)

return RowTeam
