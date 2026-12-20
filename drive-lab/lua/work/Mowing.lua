--[[
drive-lab - work.Mowing (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One mower on one field, from where it stands until no grass stands any more (features/mowing.feature). As work.FieldWork for a
chopper and its unloaders: whoever runs it (work.Crews, or a test with a simulated mower) reads the mower each frame, calls
update, and does what it wants.

  preparing   the field is looked at (work.FieldShape: its rectangle, the grass that stands), its way worked out (team.Mow)
  approach    it drives to where it begins (work.Approach)
  work        along its way: its tools down along each pass, at most turnSpeed where it does not mow; where its tools are to
              be down and are not yet, it waits for them
  folds       it stands and folds its tools for the road, until they are (reads.folded) or `folding` s have gone by
  done        nobody drives any more
  failed      why says why
  stopped     the player has stopped it

Mowing.new(q) -> work
  q = { map (work.FieldShape.of's: points, stands), or block = { x0, x1, z0, z1 } (the grass, in the frame the mower is read in)
        mower = rig { id, name, vehicle (sim.Vehicles.mower, where it is), make(pose), state { pose }, speed (m/s it may mow at) },
        seenFrom(at): from now on the mower is read as seen from there (the field's frame) }
work:update(dt)        each frame, after the mower was read: rig.reads.down (its tools are down and turned on), folded
  and then rig.command = { curvature, speed } (nil: it is not driven), rig.wants = { work (unfolded and turned on), lower
  (its tools down), fold (at the end) }
work:stop(), work:rig(id), work:does(id) ("prepares", "toItsPlace", "mows", "turns", "folds", nil), work.rigs, work.phase, work.why,
work.plan (team.Mow's, once there is one)
work:pause(id), work:goOn(id), work:replace(id), work:add(rig): not for a mower yet -> false, why
]]
local Mow = require("team.Mow")
local Approach = require("work.Approach")
local FieldShape = require("work.FieldShape")
local Places = require("order.Places")
local Thinking = require("team.Thinking")
local Course = require("drive.Course")
local Driver = require("drive.Driver")

local Mowing = {}
Mowing.__index = Mowing
Mowing.DEFAULTS = {
    gap = 0.5,              -- m its way to where it begins keeps to what is in the way
    speed = 15 / 3.6,       -- m/s it mows at, at most (the machine may say less)
    folding = 20,           -- s it folds at most at the end
}

function Mowing.new(q)
    local self = setmetatable({ q = q, D = setmetatable(q.opts or {}, { __index = Mowing.DEFAULTS }), mower = q.mower, map = q.map,
                                block = q.block, seenFrom = q.seenFrom, phase = "preparing", thinking = Thinking.new(q.thinking) },
                              Mowing)
    self.rigs = { q.mower }
    self.mower.reads = self.mower.reads or {}
    self.job = self.thinking:start(function() return self:prepare() end)
    return self
end

function Mowing:fail(why)
    self.phase, self.why = "failed", why
    self.mower.command, self.mower.wants = nil, nil
    if self.job and not self.job.done then self.thinking:drop(self.job) end
end

function Mowing:stop()
    if self.job and not self.job.done then self.thinking:drop(self.job) end
    self.phase = "stopped"
    self.mower.command, self.mower.wants = nil, nil
end

function Mowing:rig(id) return self.mower.id == id and self.mower or nil end

--- the part of the field that is mown now, the nearest one where grass stands (features/field_in_parts.feature) -> its rectangle,
--- what stands on it, the parts left; or nil, why
function Mowing:part()
    local map, v = self.map, self.mower.vehicle
    local parts, why = map.parts, nil
    if not parts then
        parts, why = FieldShape.parts(map.points)
        if not parts then return nil, why end
    end
    local from, best, left = map.from or v, nil, {}
    for _, points in ipairs(parts) do
        local rect = FieldShape.rectangle(points)
        local standing = rect and FieldShape.look(rect, map.stands)
        if standing then
            local one = { rect = rect, standing = standing, points = points, d = Places.distance({ points = points }, from.x, from.z) }
            left[#left + 1] = one
            if not best or one.d < best.d then best = one end
        end
    end
    if not best then return nil, "nothing stands on the field any more" end
    local rest = {}
    for _, one in ipairs(left) do if one ~= best then rest[#rest + 1] = one.points end end
    return best.rect, best.standing, rest
end

--- the work on the next part of the field once this one is mown; nil: there is none
function Mowing:nextPart()
    if self.phase ~= "done" or not self.rest or #self.rest == 0 then return nil end
    local map, v = {}, self.mower.vehicle
    for key, x in pairs(self.map) do map[key] = x end
    local x, z = FieldShape.onMap(self.at, v.x, v.z)
    map.parts, map.from = self.rest, { x = x, z = z }
    return Mowing.new({ map = map, mower = self.mower, seenFrom = self.seenFrom, opts = self.q.opts, thinking = self.q.thinking })
end

--- the field, its frame and the mower's way: in a job
function Mowing:prepare()
    local block = self.block
    if self.map then
        local rect, standing, rest = self:part()
        if not rect then return nil, standing end
        self.rest = rest
        local at = { x = rect.x, z = rect.z, yaw = rect.yaw }
        if self.seenFrom then self.seenFrom(at) end
        self.at = at
        block = { x0 = standing.u0, x1 = standing.u1, z0 = standing.v0, z1 = standing.v1 }
    end
    local v = self.mower.vehicle
    local plan, why = Mow.plan(block, v, { from = { x = v.x, z = v.z } })
    if not plan then return nil, why end
    local course = Course.new(plan.sections, Thinking.SLICED)
    for i, sec in ipairs(plan.sections) do
        course.sections[i].work, course.sections[i].goesOn, course.sections[i].pass = sec.work, sec.goesOn, sec.pass
    end
    local way
    way, why = Approach.find(v, self.mower.make, plan.start, {}, self.D.gap)
    if not way then return nil, why end
    return plan, course, Course.new(way.sections, Thinking.SLICED)
end

--- whose turn it is: drive its course; where its tools are to be down and are not yet, it stands
function Mowing:drive(dt, driver, cap)
    local m = self.mower
    local sec = driver.course.sections[driver:sectionIndex()]
    local lower = sec ~= nil and sec.work == true
    m.wants = { work = true, lower = lower }
    local cmd = driver:update(dt, { pose = m.state.pose, speedCap = (not lower) and cap or nil })
    if lower and not m.reads.down then cmd = { curvature = cmd.curvature, speed = 0 } end
    m.command = cmd
end

function Mowing:update(dt)
    local m = self.mower
    self.thinking:run(dt)
    if self.phase == "preparing" then
        m.command, m.wants = { curvature = 0, speed = 0 }, { work = true, lower = false }
        if not self.job.done then return end
        local result = self.job.result
        if not result[1] then return self:fail(result[2] or "no way found") end
        self.plan, self.course = result[1], result[2]
        self.driver = Driver.new(m.vehicle, result[3], { speed = math.min(self.D.speed, m.speed or self.D.speed) })
        self.phase = "approach"
    end
    if self.phase == "approach" then
        self:drive(dt, self.driver, self.plan.turnSpeed)
        if self.driver:isFinished() then
            self.driver = Driver.new(m.vehicle, self.course, { speed = math.min(self.D.speed, m.speed or self.D.speed) })
            self.phase = "work"
        end
    end
    if self.phase == "work" then
        self:drive(dt, self.driver, self.plan.turnSpeed)
        if self.driver:isFinished() then
            -- (another part of the field: its tools stay unfolded)
            if self.rest and #self.rest > 0 then
                self.phase = "done"
                m.command, m.wants = { curvature = 0, speed = 0 }, { work = true, lower = false }
                return
            end
            self.phase, self.folding = "folds", 0
        end
    end
    if self.phase == "folds" then
        m.command, m.wants = { curvature = 0, speed = 0 }, { work = false, lower = false, fold = true }
        self.folding = self.folding + dt
        if m.reads.folded or self.folding >= self.D.folding then self.phase = "done" end
    end
end

function Mowing:does(id)
    if id ~= self.mower.id then return nil end
    if self.phase == "preparing" then return "prepares" end
    if self.phase == "approach" then return "toItsPlace" end
    if self.phase == "folds" then return "folds" end
    if self.phase ~= "work" then return nil end
    local sec = self.driver.course.sections[self.driver:sectionIndex()]
    return sec and sec.work and "mows" or "turns"
end

local NOT_YET = "a mower cannot be paused or replaced yet"
function Mowing:pause() return false, NOT_YET end
function Mowing:goOn() return false, NOT_YET end
function Mowing:replace() return false, NOT_YET end
function Mowing:add() return false, "only one mower is driven so far" end

return Mowing
