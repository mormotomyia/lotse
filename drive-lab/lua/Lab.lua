--[[
drive-lab - Lab
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One run of a challenge: the vehicle drives the course, the run is recorded and measured against the challenge's
limits. tests/test_lab.lua describes it. Several vehicles at once (stage 2): Lab.runMany, below; it is the
simulation and the judge only, the decisions are traffic.Traffic's and drive.Driver's (tests/test_traffic.lua).

Challenge (what the web page sends):
  vehicle      "rig" (tractor with trailer) or "chopper"
  trailer      the rig's trailer: a name of Vehicles.TRAILERS (default "simple") or its data
  tractor      the rig's tractor: a name of Vehicles.TRACTORS (default "simple")
  sections     { { reverse = bool, points = { {x, z}, ... } }, ... } (drive.Course)
  roundCorners m (optional): sharp corners rounded with this radius
  start        optional { x, z, yaw, articulation }; default: where the course starts (backwards with a trailer: the
               trailer's axle there, the tractor ahead of it)
  goal         optional { x, z, yaw } (a planned way): metrics.goal = { position (m, the tractor / chopper),
               heading, trailerHeading (deg off the goal's heading) }; endPosition and endHeading then count there
  speed, reverseSpeed, lateralAcceleration   optional (drive.Driver)
  limits       optional { lateral (m, forwards), trailerLateral (m, backwards with a trailer), articulation (deg),
               endPosition (m), endHeading (deg), maxTime (s) }
  maxTime      s it may take at most (default 600)
Result: { finished, passed, failures, metrics, samples, course }
  samples every sampleEvery s: { t, x, z, yaw, tx, tz, tyaw (trailer), speed, articulation (deg), section,
  curvature, steering (rad: the tractor's front wheels, the chopper's rear wheels; > 0 turned to the left),
  preview (every previewEvery s) = { forward, backward } }; preview: the swept path of the steering held as it is
  (asked for by the user): previewDistance m in steps of previewStep m, each step the outline boxes' corners
  { x1, z1, ..., x4, z4 }; it ends where the rig would jackknife (then preview.backwardJackknifes = true).
]]

local Vehicles = require("sim.Vehicles")
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Obstacles = require("world.Obstacles")
local Traffic = require("traffic.Traffic")
local Junctions = require("traffic.Junctions")
local Fleet = require("traffic.Fleet")
local Beside = require("team.Beside")
local RowTeam = require("team.RowTeam")
local Trips = require("team.Trips")
local FieldAccess = require("network.FieldAccess")
local RouteCourse = require("drive.RouteCourse")
local Crews = require("team.Crews")
local Pattern = require("team.Pattern")
local Rows = require("team.Rows")
local Headland = require("team.Headland")
local CropField = require("world.CropField")
local AD = require("network.ADNetwork")

local Lab = {}

Lab.DEFAULTS = {
    dt = 0.05,
    sampleEvery = 0.2,
    previewEvery = 0.5,
    previewDistance = 15,
    previewStep = 1,
    maxTime = 600,
}

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end

local function corners(b)
    local fx, fz = math.sin(b.yaw), math.cos(b.yaw)
    local lx, lz = fz, -fx                         -- facing +z the left is +x
    local hw = b.width / 2
    local out = {}
    for _, c in ipairs({ { b.front, hw }, { b.front, -hw }, { -b.rear, -hw }, { -b.rear, hw } }) do
        table.insert(out, b.x + fx * c[1] + lx * c[2])
        table.insert(out, b.z + fz * c[1] + lz * c[2])
    end
    return out
end

local function makeVehicle(kind, pose, trailer, tractor, params)
    if kind == "chopper" then
        return Vehicles.chopper(pose, params)
    end
    return Vehicles.rig(pose, { trailer = trailer, tractor = tractor })
end

--- the vehicle's size and geometry, to draw it
local function dimsOf(v)
    local d = {}
    for k, val in pairs(v) do
        if type(val) == "number" then d[k] = val end
    end
    if v.trailerSpec then
        -- each axle: m ahead of the trailer's pivot (trailerPose), its wheels' steering scale
        d.trailerAxles = {}
        for i, a in ipairs(v.trailerSpec.axles) do
            d.trailerAxles[i] = { ahead = v.trailerSpec.pivot - a.distance, steerScale = a.steerScale }
        end
        d.trailer = v.trailerSpec.name
    end
    return d
end

--- the swept path of a vehicle whose steering stays as it is: { pose = {x, z, yaw, articulation, axleAngle},
--- curvature, vehicle = kind, trailer }, driven `direction` (1 forwards, -1 backwards) for `distance` m: every `step` m its outline
function Lab.sweptPath(state, direction, distance, step)
    local v = makeVehicle(state.vehicle, state.pose, state.trailer, state.tractor)
    v.steeringRate, v.acceleration, v.deceleration = 1e9, 1e9, 1e9
    v.maxReverseSpeed = 1e9
    local cmd = { curvature = state.curvature or 0, speed = direction * step }
    local out = {}
    for _ = 1, math.floor(distance / step + 0.5) do
        v:step(1, cmd)
        if v.isJackknifed and v:isJackknifed() then
            -- a real rig stops here: the preview ends where it would jackknife
            out.jackknifed = true
            break
        end
        local step = {}
        for _, b in ipairs(v:outline()) do
            table.insert(step, corners(b))
        end
        table.insert(out, step)
    end
    return out
end

--- where the vehicle starts: as given, else at the start of the course
local function startPose(challenge, course)
    if challenge.start then
        return challenge.start
    end
    local sec = course.sections[1]
    local p = sec.points[1]
    local yaw = sec.reverse and normalise(p.yaw + math.pi) or p.yaw
    if sec.reverse and challenge.vehicle ~= "chopper" then
        local probe = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { trailer = challenge.trailer, tractor = challenge.tractor })
        local back = probe.hitchOffset + probe.drawbarLength
        return { x = p.x + math.sin(yaw) * back, z = p.z + math.cos(yaw) * back, yaw = yaw }
    end
    return { x = p.x, z = p.z, yaw = yaw }
end

--- the point that should be on section `sec`
local function refPoint(v, sec)
    if sec.reverse and v.trailerPose then
        return v:trailerPose()
    end
    return v:pose()
end


local sqrt, abs, max, min, sin, cos, huge = math.sqrt, math.abs, math.max, math.min, math.sin, math.cos, math.huge

---------------------------------------------------------------------------------------------------------------------
-- one vehicle's record: how far off its course, its articulation, its clearance; its samples; its metrics and
-- failures at the end (the same for Lab.run and Lab.runMany)

local Recorder = {}
Recorder.__index = Recorder

local function newRecorder(kind, course, challenge, v, driver)
    return setmetatable({ kind = kind, course = course, challenge = challenge, v = v, driver = driver, worst = {},
                          worstAt = {}, worstArt = 0, hints = {}, minClearance = huge, maxSpeed = 0 }, Recorder)
end

--- this moment: the section it is on and the point of it that should be on the course, projected (or nil)
function Recorder:observe(obstacles)
    local v, idx = self.v, self.driver:sectionIndex()
    local sec = self.course.sections[idx]
    local q
    if sec then
        local p = refPoint(v, sec)
        -- (the hint no further than the section goes: a way planned anew may be shorter than before)
        q = Course.project(sec, p.x, p.z, math.min(self.hints[idx] or 1, #sec.points))
        self.hints[idx] = q.index
        if q.s > 1 and q.s < sec.length - 0.5 then
            local l = abs(q.lateral)
            if l > (self.worst[idx] or 0) then
                self.worst[idx] = l
                if self.tour then self.worstAt[idx] = { x = q.x, z = q.z } end
            end
        end
    end
    if obstacles.grid then
        self.minClearance = min(self.minClearance, obstacles:clearance(v:outline()))
    end
    local art = v.articulation and abs(v:articulation()) or 0
    self.worstArt = max(self.worstArt, art)
    self.maxSpeed = max(self.maxSpeed, abs(v.speed))
    return idx, q
end

--- a tour: the leg driven so far is done (its worst lateral and where into the leg's record), the next one starts
function Recorder:closeLeg()
    local leg = self.leg
    if leg == nil then return end
    local worst, at, rev = 0, nil, false
    for i, l in pairs(self.worst) do
        if l > worst then worst, at, rev = l, self.worstAt[i], self.course.sections[i].reverse end
    end
    leg.worstLateral, leg.worstLateralReverse = worst, rev
    if at then leg.worstLateralX, leg.worstLateralZ = at.x, at.z end
    self.leg = nil
end

function Recorder:newLeg(course, leg)
    self:closeLeg()
    self.course, self.hints, self.worst, self.worstAt, self.leg = course, {}, {}, {}, leg
end

function Recorder:sample(t, idx)
    local v = self.v
    local s = { t = t, x = v.x, z = v.z, yaw = v.yaw, speed = v.speed, section = idx, curvature = v:curvature(),
                steering = v.steering }
    if v.trailerPose then
        local tr = v:trailerPose()
        s.tx, s.tz, s.tyaw, s.articulation = tr.x, tr.z, tr.yaw, math.deg(v:articulation())
        s.axles = v:axleAngles()
    end
    return s
end

--- the metrics and the failures against the challenge's limits (t: its time)
function Recorder:finish(t, maxTime)
    local v, course, challenge, kind = self.v, self.course, self.challenge, self.kind
    -- the end: the point that should be at the course's end, and its heading
    local last = course.sections[#course.sections]
    local e = last.points[#last.points]
    local p = refPoint(v, last)
    local yaw = p.yaw or math.atan2(p.dirX, p.dirZ)
    local travel = last.reverse and normalise(yaw + math.pi) or yaw
    local metrics = {
        time = t,
        sections = {},
        worstArticulation = math.deg(self.worstArt),
        jackknifed = v.isJackknifed and v:isJackknifed() or false,
        endPosition = math.sqrt((p.x - e.x) ^ 2 + (p.z - e.z) ^ 2),
        endHeading = math.abs(math.deg(normalise(travel - e.yaw))),
        minClearance = self.minClearance < huge and self.minClearance or nil,
        maxSpeed = self.maxSpeed,
    }
    for i, sec in ipairs(course.sections) do
        metrics.sections[i] = { reverse = sec.reverse, length = sec.length, worstLateral = self.worst[i] or 0 }
    end
    if challenge.goal then
        -- a planned challenge: where the user wanted it, the tractor (chopper) there, the trailer straight behind
        local g = challenge.goal
        local gyaw = g.yaw or 0
        metrics.goal = {
            position = math.sqrt((v.x - g.x) ^ 2 + (v.z - g.z) ^ 2),
            heading = math.abs(math.deg(normalise(v.yaw - gyaw))),
            trailerHeading = v.trailerPose and math.abs(math.deg(normalise(v:trailerPose().yaw - gyaw))) or 0,
        }
    end
    local finished = self.driver:isFinished()
    local failures = {}
    local L = challenge.limits or {}
    if not finished and not self.tour then
        table.insert(failures, string.format("not finished within %.0f s", maxTime))
    end
    if metrics.jackknifed then table.insert(failures, "the trailer jackknifed") end
    if metrics.minClearance and metrics.minClearance < 0 then
        table.insert(failures, string.format("touched an obstacle (%.2f m into it)", -metrics.minClearance))
    end
    if L.maxTime and t > L.maxTime then
        table.insert(failures, string.format("time %.1f s > %.1f s", t, L.maxTime))
    end
    for i, m in ipairs(metrics.sections) do
        local limit = m.reverse and kind == "rig" and (L.trailerLateral or L.lateral) or L.lateral
        if limit and m.worstLateral > limit then
            table.insert(failures, string.format("section %d: %.2f m off the course > %.2f m", i, m.worstLateral, limit))
        end
    end
    if L.articulation and metrics.worstArticulation > L.articulation then
        table.insert(failures, string.format("articulation %.0f deg > %.0f deg", metrics.worstArticulation, L.articulation))
    end
    local G = metrics.goal
    if L.endPosition and G and G.position > L.endPosition then
        table.insert(failures, string.format("end %.2f m from the goal > %.2f m", G.position, L.endPosition))
    elseif L.endPosition and not G and metrics.endPosition > L.endPosition then
        table.insert(failures, string.format("end %.2f m from the course's end > %.2f m", metrics.endPosition, L.endPosition))
    end
    local endHeading = G and math.max(G.heading, G.trailerHeading) or metrics.endHeading
    if L.endHeading and endHeading > L.endHeading then
        table.insert(failures, string.format("end heading %.1f deg off > %.1f deg", endHeading, L.endHeading))
    end
    return metrics, failures, finished
end

---------------------------------------------------------------------------------------------------------------------
-- the unloader beside its chopper (lesson 5, features/beside.feature): the lab's side of it. The wagon fills while the
-- chopper harvests (moves along its course) with the pipe reaching it; metres harvested without are lost. Worked out
-- here from where both stand, not from team.Beside's numbers.

local Pipe = {}
Pipe.__index = Pipe

local function newPipe(rec, leader, spec)
    return setmetatable({ rig = rec.v, chopper = leader.v, leader = leader, fill = spec.fill or 0,
                          litresPerMetre = spec.litresPerMetre or 75,       -- (10 l/m^2 on 7.5 m: assumed)
                          harvested = 0, lost = 0, waited = 0, worstAlong = 0, worstAhead = 0,
                          loaded = 0, trips = 0 }, Pipe)
end

--- it works for another chopper from now on
function Pipe:worksFor(leader, team)
    self.leader, self.chopper, self.team = leader, leader.v, team
end

--- this moment, then dt s of harvest from it
function Pipe:observe(t, dt)
    local c, P = self.chopper, self.chopper.pipe
    local fx, fz = math.sin(c.yaw), math.cos(c.yaw)
    self.px, self.pz = c.x - fx * P.behind, c.z - fz * P.behind
    self.x, self.z = self.rig:loadPoint(self.fill)
    local dx, dz = self.x - self.px, self.z - self.pz
    local along = dx * fx + dz * fz
    self.reached = c:loads(self.rig, self.fill)
    -- off its place along the chopper, once it has been there (worstAhead: at any time)
    local off = along + Beside.DEFAULTS.back
    if math.abs(off) < 0.3 then self.settled = true end
    if self.settled then self.worstAlong = math.max(self.worstAlong, math.abs(off)) end
    self.worstAhead = math.max(self.worstAhead, off)
    if not self.crop and self.leader.driver:isFinished() then return end
    if self.crop then
        -- in the yard: it unloads
        local trips = self.team.pool.trips
        local unloads
        if trips then unloads = trips:unloads(self.number) else unloads = self.team:isInYard(self.number) and math.abs(self.rig.speed) < 0.01 end
        if unloads and self.fill > 0 then
            local drop = trips and trips.bunker and self.rig.trailerSpec.drop
            if drop then
                -- tipping at its rear while it drives (a bunker silo): where the litres land
                local before, cap = self.fill, self.rig.trailerSpec.load.capacity
                self.fill = math.max(0, self.fill - dt * drop.rate / cap)
                local r = self.rig
                local x, z = r.tx - math.sin(r.trailerYaw) * r.trailerRear, r.tz - math.cos(r.trailerYaw) * r.trailerRear
                if self.drops then
                    table.insert(self.drops, { x = x, z = z, litres = (before - self.fill) * cap, k = self.number, t = t,
                                               yaw = r.trailerYaw, width = drop.width })
                end
            else
                self.fill = math.max(0, self.fill - dt / self.crop.field.unload)
            end
            if self.fill == 0 then self.trips = self.trips + 1 end
        end
        -- (several unloaders: the pipe is turned to one of them, the mod says which)
        if self.team:rigAtPipe() ~= self.number or self.leader.driver:isFinished() then
            self.reached, self.px, self.x = false, nil, nil
            if self.team:rigAtPipe() == nil and self:isWaitedFor() then self:countWait(dt) end
            return
        end
        return self:harvest(t, dt)
    end
    local ds = math.max(0, c.speed) * dt
    self.harvested = self.harvested + ds
    if ds < 1e-4 then
        if not self.reached then self.waited = self.waited + dt end
    elseif self.reached and self.fill < 1 then
        self.fill = math.min(1, self.fill + ds * self.litresPerMetre / self.rig.trailerSpec.load.capacity)
    else
        self.lost = self.lost + ds
        self.lostAt = self.lostAt or t
    end
end

--- nobody is at the pipe: is it this one the chopper stands for (the one on its way to it, or else its first one)
function Pipe:isWaitedFor()
    local team = self.team
    if team.called then return team.called.k == self.number end
    for k = 1, self.number - 1 do if team:owns(k) then return false end end
    return team:owns(self.number)
end

--- does the chopper stand before the maize of the next row, or in it, without its wagon
function Pipe:countWait(dt)
    local c = self.chopper
    if math.abs(c.speed) >= 0.01 then return end
    local r = self.team.rows.rows[self.team.row]
    if self.leader.driver:sectionIndex() == r.chopperSection and (Pattern.along(r.pass, c.x, c.z)) > r.standAt - 1
            and math.cos(c.yaw - r.pass.yaw) > 0.9 then
        self.waited = self.waited + dt
    end
end

--- on a field with standing maize: what the header cuts while it is down (in metres of the row's width)
function Pipe:harvest(t, dt)
    local c, F = self.chopper, self.crop.field
    self.leader.row, self.leader.cutTo = nil, nil
    local m2 = 0
    if self.team:working() then
        self.leader.row = self.team.row
        self.leader.cutTo = Pattern.along(self.team.rows.rows[self.team.row].pass, c.x, c.z) + c.headerAhead + c.headerDepth
        m2 = self.crop:harvest(c:outline()[2])
    end
    if not self.reached then self:countWait(dt) end
    if m2 == 0 then return end
    local ds = m2 / F.width
    self.harvested = self.harvested + ds
    if self.reached and self.fill < 1 then
        self.loaded = self.loaded + m2 * (F.litresPerSquareMetre or 10)
        self.fill = math.min(1, self.fill + m2 * (F.litresPerSquareMetre or 10) / self.rig.trailerSpec.load.capacity)
    else
        self.lost = self.lost + ds
        self.lostAt = self.lostAt or t
    end
end

function Pipe:metrics()
    return { fill = self.fill, loaded = self.loaded, trips = self.trips, harvested = self.harvested, lost = self.lost, waited = self.waited,
             worstAlong = self.worstAlong, worstAhead = self.worstAhead }
end

function Lab.run(challenge, opts)
    local o = {}
    for k, val in pairs(Lab.DEFAULTS) do o[k] = val end
    for k, val in pairs(opts or {}) do o[k] = val end
    local kind = challenge.vehicle or "rig"
    local course = Course.new(challenge.sections, { roundCorners = challenge.roundCorners })
    local v = makeVehicle(kind, startPose(challenge, course), challenge.trailer, challenge.tractor)
    local driver = Driver.new(v, course, { speed = challenge.speed, reverseSpeed = challenge.reverseSpeed,
                                           lateralAcceleration = challenge.lateralAcceleration })
    local maxTime = challenge.maxTime or o.maxTime
    local rec = newRecorder(kind, course, challenge, v, driver)
    local obstacles = Obstacles.new(challenge.obstacles or {})
    local samples = {}
    local t, nextSample, nextPreview = 0, 0, 0
    local cmd
    while true do
        local idx = rec:observe(obstacles)
        if t >= nextSample - 1e-9 then
            nextSample = nextSample + o.sampleEvery
            local s = rec:sample(t, idx)
            if t >= nextPreview - 1e-9 then
                nextPreview = nextPreview + o.previewEvery
                local state = { vehicle = kind, curvature = v:curvature(), trailer = challenge.trailer,
                                tractor = challenge.tractor,
                                pose = { x = v.x, z = v.z, yaw = v.yaw, axleAngle = v.axleAngle,
                                         articulation = v.articulation and v:articulation() or 0 } }
                local back = Lab.sweptPath(state, -1, o.previewDistance, o.previewStep)
                s.preview = { forward = Lab.sweptPath(state, 1, o.previewDistance, o.previewStep),
                              backward = back, backwardJackknifes = back.jackknifed == true }
                back.jackknifed = nil       -- (an array for the page)
            end
            table.insert(samples, s)
        end
        if driver:isFinished() or t >= maxTime or (v.isJackknifed and v:isJackknifed()) then
            break
        end
        cmd = driver:update(o.dt, { pose = v:pose(), trailer = v.trailerPose and v:trailerPose() or nil })
        v:step(o.dt, cmd)
        t = t + o.dt
    end
    local metrics, failures, finished = rec:finish(t, maxTime)
    return { finished = finished, passed = #failures == 0, failures = failures, metrics = metrics, samples = samples,
             course = course, vehicle = kind, dims = dimsOf(v) }
end

---------------------------------------------------------------------------------------------------------------------
-- several vehicles at once: Lab.runMany

Lab.MANY = {
    standstillGap = 5,      -- m: rule A, gap >= 5 m + v x 1 s + v^2 / (2 x its deceleration)
    reactionTime = 1,       -- s
    sideMargin = 0.5,       -- m each side of the corridor
    judgeStep = 0.1,        -- m between the judge's cross-sections of the corridor
    judgeReach = 80,        -- m beyond rule A's gap the judge looks for who is ahead (the gap shown)
    oncomingCos = -0.97,    -- a part of another facing within 14 deg of against me is oncoming: on my way only
                            -- within my own width (proposed lesson 4: the map's lanes are 3.0 - 3.5 m apart)
    foldedHeaderWidth = 3.0,-- m: a chopper's header folded for the road (challenge vehicle "header": "folded")
    courseStep = 2,         -- m between the points of a tour's courses in the result (compact: thinned)
    standReport = 30,       -- s: a vehicle on its way standing this long is reported (result.stands)
    deadlockTime = 120,     -- s: standing this long on its way is a long stand (reported); a deadlock if it is in a
                            -- circle of waits or lasts until the end (Lab.findDeadlocks)
    gcStep = 0,             -- (timed runs: before the mod's part of each frame the collector's debt is paid, outside
                            -- the mod's time; see runMany)
}

--- a course with its points thinned to every `step` m (for the result: the page draws it)
function Lab.thinCourse(course, step)
    local out = { sections = {}, length = course.length }
    for i, sec in ipairs(course.sections) do
        local pts, nextS = {}, 0
        for k, p in ipairs(sec.points) do
            if p.s >= nextS - 1e-9 or k == #sec.points then
                pts[#pts + 1] = { x = math.floor(p.x * 100 + 0.5) / 100, z = math.floor(p.z * 100 + 0.5) / 100, s = p.s }
                nextS = p.s + step
            end
        end
        out.sections[i] = { reverse = sec.reverse, length = sec.length, points = pts }
    end
    return out
end

--- a wall-clock in seconds, as fine as the machine has (QueryPerformanceCounter on Windows), for the mod's time
Lab.clock = os.clock
do
    local ok, ffi = pcall(require, "ffi")
    if ok and ffi.os == "Windows" then
        pcall(ffi.cdef, [[
            int QueryPerformanceCounter(int64_t *count);
            int QueryPerformanceFrequency(int64_t *frequency);
        ]])
        local buf = ffi.new("int64_t[1]")
        if pcall(function() return ffi.C.QueryPerformanceFrequency(buf) end) then
            local freq = tonumber(buf[0])
            Lab.clock = function()
                ffi.C.QueryPerformanceCounter(buf)
                return tonumber(buf[0]) / freq
            end
        end
    end
end

-- LuaJIT's room for compiled code. Its defaults (maxtrace 1000, maxmcode 512 KB) are too small for one process that
-- runs the lab's judge, the physics, the tests and the mod: once full, LuaJIT throws away every compiled trace and
-- compiles them again (measured 2026-12-10: 31 flushes in three 40 s runs of TestTrafficLoad, the mod's time per
-- frame 0.43 instead of 0.24 ms, a third of the process's time in the JIT compiler). With room enough each trace is
-- compiled once. (The game's own settings are not the lab's: there the mod's code shares the room with the game's.)
Lab.JIT_OPTIONS = { "maxtrace=30000", "maxmcode=32768" }
if jit and jit.opt then jit.opt.start(unpack(Lab.JIT_OPTIONS)) end

--- rule A's gap for speed v and deceleration d (the judge's own)
local function requiredGap(v, d)
    v = abs(v)
    return Lab.MANY.standstillGap + v * Lab.MANY.reactionTime + v * v / (2 * d)
end

--- the judge's view of the vehicle: its width and its front ahead of the point of it that is on the course
local function judgeGeometry(v, reverse)
    if v.kind == "chopper" then
        return max(v.bodyWidth, v.headerWidth), reverse and v.bodyRear or v.headerAhead + v.headerDepth
    end
    return max(v.tractorWidth, v.trailerWidth), reverse and v.trailerRear or v.tractorFront
end

--- [lo, hi] of p0 + t dp kept within t0..t1, or nil
local function clip(lo, hi, p0, dp, t0, t1)
    if abs(dp) < 1e-12 then
        if p0 < lo or p0 > hi then return nil end
        return t0, t1
    end
    local a, b = (lo - p0) / dp, (hi - p0) / dp
    if a > b then a, b = b, a end
    t0, t1 = max(t0, a), min(t1, b)
    if t0 > t1 then return nil end
    return t0, t1
end

--- does the segment (x1, z1)-(x2, z2) touch the box { x, z, yaw, front, rear, width }
local function segmentTouchesBox(x1, z1, x2, z2, b)
    local fx, fz = sin(b.yaw), cos(b.yaw)
    local ax, az, bx, bz = x1 - b.x, z1 - b.z, x2 - b.x, z2 - b.z
    local a1, l1 = ax * fx + az * fz, ax * fz - az * fx
    local a2, l2 = bx * fx + bz * fz, bx * fz - bz * fx
    local t0, t1 = clip(-b.rear, b.front, a1, a2 - a1, 0, 1)
    if t0 == nil then return false end
    return clip(-b.width / 2, b.width / 2, l1, l2 - l1, t0, t1) ~= nil
end

--- do two boxes' corners (8 numbers each) overlap (separating axes)
local function cornersOverlap(a, b)
    for _, c in ipairs({ a, b }) do
        for e = 0, 1 do
            local ux, uz = c[3 + 2 * e] - c[1 + 2 * e], c[4 + 2 * e] - c[2 + 2 * e]
            local amin, amax, bmin, bmax = huge, -huge, huge, -huge
            for i = 1, 7, 2 do
                local pa = a[i] * ux + a[i + 1] * uz
                local pb = b[i] * ux + b[i + 1] * uz
                amin, amax = min(amin, pa), max(amax, pa)
                bmin, bmax = min(bmin, pb), max(bmax, pb)
            end
            if amax < bmin or bmax < amin then return false end
        end
    end
    return true
end

--- the vehicle's outline this moment: boxes, their corners, a circle round them
local function shapeOf(v)
    local boxes = v:outline()
    local cs = {}
    local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
    for i, b in ipairs(boxes) do
        cs[i] = corners(b)
        for j = 1, 7, 2 do
            minX, maxX = min(minX, cs[i][j]), max(maxX, cs[i][j])
            minZ, maxZ = min(minZ, cs[i][j + 1]), max(maxZ, cs[i][j + 1])
        end
    end
    return { boxes = boxes, corners = cs, cx = (minX + maxX) / 2, cz = (minZ + maxZ) / 2,
             r = sqrt((maxX - minX) ^ 2 + (maxZ - minZ) ^ 2) / 2 }
end

--- the judge's gap (rule A's definition, worked out here on its own): along the vehicle's way (its course from the
--- projection q of its point on section idx, on through the next sections driven the same way, then straight on past
--- their end as far as its front reaches and rule A's standstill gap beyond: whoever stands there is on its way, its
--- front goes there) a cross-section
--- every judgeStep m, as wide as the vehicle and sideMargin each side; the first one that touches another's outline.
--- -> gap (m from its front), the other's index; nil when there is none within `reach` m of its point.
local function judgeGap(course, idx, q, front, hw, others, reach)
    local step = Lab.MANY.judgeStep
    local sec = course.sections[idx]
    local reverse, pts = sec.reverse, sec.points
    local px, pz, s0, nextS = q.x, q.z, 0, 0
    local k = q.index + 1
    local leadOut, ux0, uz0 = false, 0, 1
    while true do
        local p = pts[k]
        if p == nil then
            idx = idx + 1
            local nxt = course.sections[idx]
            if nxt == nil or nxt.reverse ~= reverse then
                if leadOut then return nil end
                -- straight on past the end, in the direction of its last piece
                leadOut = true
                local a, b = pts[#pts - 1] or pts[#pts], pts[#pts]
                local ex, ez = b.x - a.x, b.z - a.z
                local el = sqrt(ex * ex + ez * ez)
                if el < 1e-9 then ex, ez, el = ux0, uz0, 1 end
                local extra = front + Lab.MANY.standstillGap + 1
                pts, k = { { x = px + ex / el * extra, z = pz + ez / el * extra } }, 1
            else
                pts, k = nxt.points, 2
            end
            p = pts[k]
            if p == nil then return nil end
        end
        local dx, dz = p.x - px, p.z - pz
        local len = sqrt(dx * dx + dz * dz)
        if len > 1e-9 then
            local ux, uz = dx / len, dz / len
            ux0, uz0 = ux, uz
            local nx, nz = uz * hw, -ux * hw
            -- (a part of another facing me, oncoming on its own lane: on my way only within my own width; proposed
            -- lesson 4, the user's roads have their lanes 3.0 - 3.5 m apart)
            local hwOwn = hw - Lab.MANY.sideMargin
            local mx, mz = uz * hwOwn, -ux * hwOwn
            while nextS <= s0 + len do
                if nextS > reach then return nil end
                local f = nextS - s0
                local cx, cz = px + ux * f, pz + uz * f
                for _, o in ipairs(others) do
                    local ex, ez = cx - o.shape.cx, cz - o.shape.cz
                    local lim = hw + o.shape.r
                    if ex * ex + ez * ez <= lim * lim then
                        for _, b in ipairs(o.shape.boxes) do
                            local onc = sin(b.yaw) * ux + cos(b.yaw) * uz < Lab.MANY.oncomingCos
                            local ex, ez = nx, nz
                            if onc then ex, ez = mx, mz end
                            if segmentTouchesBox(cx + ex, cz + ez, cx - ex, cz - ez, b) then
                                return nextS - front, o.index
                            end
                        end
                    end
                end
                nextS = nextS + step
            end
            s0 = s0 + len
        end
        px, pz = p.x, p.z
        k = k + 1
    end
end

--- drive-lab's own directory (where this file's lua/ is): challenge files name their network relative to it
Lab.DIR = (function()
    local src = debug.getinfo(1, "S").source or ""
    local dir = src:gsub("%" .. string.char(92), "/"):match("^@(.*)/lua/Lab%.lua$")
    return dir and dir ~= "" and dir or "."
end)()

local networks = {}

--- a road network by its path (relative to drive-lab, or absolute), loaded once
function Lab.network(path)
    local full = path
    local p = path:gsub("%" .. string.char(92), "/")
    if not (p:match("^%a:/") or p:match("^/")) then full = Lab.DIR .. "/" .. path end
    local g = networks[full]
    if g == nil then
        g = AD.load(full)
        networks[full] = g
    end
    return g
end

--- a field by a road: where the two meet (team.Trips.connect) for the rig of the challenge that needs most room; isOnRoad(x, z): is
--- a place on a lane of the network, or near enough for a wagon in a bend (the lab's own look at it)
function Lab.byRoad(g, challenge)
    local field, rig, radius = challenge.field, nil, 0
    for _, spec in ipairs(challenge.vehicles) do
        if spec.beside then
            local v = makeVehicle("rig", { x = 0, z = 0, yaw = 0 }, spec.trailer, spec.tractor)
            local r = RouteCourse.minRadius(v)
            if r > radius then rig, radius = v, r end
        end
    end
    -- (a road of the network through the field: no field to set up like that)
    local E, at = Rows.edge(field), field.at or { x = 0, z = 0, yaw = 0 }
    for _, n in ipairs(FieldAccess.inFrame(g, at).nodes) do
        assert(not (n.x > E.x0 and n.x < E.x1 and n.z > E.z0 and n.z < E.z1),
                string.format("field and road: the field lies over the road network (node %d)", n.id))
    end
    local bunker = field.bunker and { area = field.bunker.area, hitsItself = Lab.bunkerRay(field.bunker) }
    local road, why = Trips.connect(g, field, at, Lab.routeNode(g, field.silo), rig, bunker)
    assert(road, "field and road: " .. tostring(why))
    if field.bunker then road.silo3 = Lab.bunkerOnField(field) end
    local silo = road.g.byId[road.silo]
    road.siloAt = { name = tostring(field.silo), x = silo.x, z = silo.z }
    local CELL, NEAR, cells = 20, 6, {}
    local function cellOf(x, z) return math.floor(x / CELL) * 65536 + math.floor(z / CELL) end
    for _, e in ipairs(AD.edges(road.g)) do
        local a, b = road.g.byId[e.a], road.g.byId[e.b]
        for i = math.floor((min(a.x, b.x) - NEAR) / CELL), math.floor((max(a.x, b.x) + NEAR) / CELL) do
            for j = math.floor((min(a.z, b.z) - NEAR) / CELL), math.floor((max(a.z, b.z) + NEAR) / CELL) do
                local key = i * 65536 + j
                cells[key] = cells[key] or {}
                table.insert(cells[key], { a, b })
            end
        end
    end
    -- (the straight pieces of track beyond the places where a full one may leave over the edge: team.Trips)
    local straights = {}
    for _, e in ipairs(road.exits or {}) do straights[#straights + 1] = e.gate end
    function road.isOnRoad(x, z)
        if road.silo3 and road.silo3.isOnYard(x, z) then return true end
        for _, G in ipairs(straights) do
            local on = (x - G.x) * math.sin(G.yaw) + (z - G.z) * math.cos(G.yaw)
            local aside = (x - G.x) * math.cos(G.yaw) - (z - G.z) * math.sin(G.yaw)
            if on > -1 and on < G.road + 2 and math.abs(aside) < (G.width or 20) / 2 then return true end
        end
        for _, l in ipairs(cells[cellOf(x, z)] or {}) do
            local a, b = l[1], l[2]
            local dx, dz = b.x - a.x, b.z - a.z
            local u = max(0, min(1, ((x - a.x) * dx + (z - a.z) * dz) / max(1e-9, dx * dx + dz * dz)))
            if (a.x + dx * u - x) ^ 2 + (a.z + dz * u - z) ^ 2 < NEAR ^ 2 then return true end
        end
        return false
    end
    return road
end

--[[
A bunker silo of a challenge (features/bunker_silo.feature): field.bunker = { area = the game's inner area on the map, its
three corners { sx, sz, wx, wz, hx, hz }, open = { front, back } (the world: which ends have no wall; the mod does not
read it, it looks by the game's rays: Lab.bunkerRay) }. Here, in the field's frame, worked out by the lab on its own (the
mod has team.Bunker): its walls 0.5 m thick (obstacles: touching one fails), whether a point is inside, where a
discharge line lies in it, its yard (30 m round its ends, 25 m beside it: there one may drive, off the road).
-> { length, width, walls, inner (polygon), frame(x, z) -> along, across (from the middle), at(along, across) -> x, z,
     isOnYard(x, z) }
]]
function Lab.bunkerOnField(field)
    local b, at = field.bunker, field.at or { x = 0, z = 0, yaw = 0 }
    local s, c = math.sin(at.yaw or 0), math.cos(at.yaw or 0)
    local function f(x, z) local dx, dz = x - at.x, z - at.z; return dx * c - dz * s, dx * s + dz * c end
    local sx, sz = f(b.area.sx, b.area.sz)
    local wx, wz = f(b.area.wx, b.area.wz)
    local hx, hz = f(b.area.hx, b.area.hz)
    local L, W = sqrt((hx - sx) ^ 2 + (hz - sz) ^ 2), sqrt((wx - sx) ^ 2 + (wz - sz) ^ 2)
    local ux, uz, vx, vz = (hx - sx) / L, (hz - sz) / L, (wx - sx) / W, (wz - sz) / W
    local out = { length = L, width = W }
    function out.at(along, across)
        local q = across + W / 2
        return sx + ux * along + vx * q, sz + uz * along + vz * q
    end
    function out.frame(x, z)
        return (x - sx) * ux + (z - sz) * uz, (x - sx) * vx + (z - sz) * vz - W / 2
    end
    local function p(a, q) local x, z = out.at(a, q); return { x = x, z = z } end
    local T, H = 0.5, W / 2
    out.walls = { { p(0, -H - T), p(L, -H - T), p(L, -H), p(0, -H) }, { p(0, H), p(L, H), p(L, H + T), p(0, H + T) } }
    if not b.open.back then out.walls[#out.walls + 1] = { p(L, -H - T), p(L + T, -H - T), p(L + T, H + T), p(L, H + T) } end
    if not b.open.front then out.walls[#out.walls + 1] = { p(-T, -H - T), p(0, -H - T), p(0, H + T), p(-T, H + T) } end
    out.inner = { p(0, -H), p(L, -H), p(L, H), p(0, H) }
    function out.isOnYard(x, z)
        local along, across = out.frame(x, z)
        return along > -30 and along < L + 30 and abs(across) < H + 25
    end
    return out
end

--- what the game's raycast says of a bunker silo of a challenge (team.SiloEnds): does a ray hit the silo's own walls (on
--- the map, 2 m above the ground: its walls stand higher). The world's silo has end walls where field.bunker.open says
--- an end is not open. -> hitsItself(ray)
function Lab.bunkerRay(bunker)
    local silo = Lab.bunkerOnField({ bunker = bunker })
    return function(ray)
        local ax, az = ray.x, ray.z
        local bx, bz = ray.x + ray.dx * ray.length, ray.z + ray.dz * ray.length
        local function side(px, pz, qx, qz, rx, rz) return (qx - px) * (rz - pz) - (qz - pz) * (rx - px) end
        for _, wall in ipairs(silo.walls) do
            for i, p in ipairs(wall) do
                local q = wall[i % #wall + 1]
                if side(ax, az, bx, bz, p.x, p.z) * side(ax, az, bx, bz, q.x, q.z) <= 0
                        and side(p.x, p.z, q.x, q.z, ax, az) * side(p.x, p.z, q.x, q.z, bx, bz) <= 0 then
                    return true
                end
            end
        end
        return false
    end
end

--- the player's compactor (a vehicle with compactor = { passes, speed }): to and fro in the bunker silo, as a player would,
--- its way known to nobody but the lab. Forwards from where all of it is inside (its front axle 7 m in) to 5 m before the
--- far end, shifting from one of its three lanes to the next on the way in, backwards straight on that lane to where it
--- began; its lanes 1 m off the walls. It never leaves the silo.
--- -> its course's sections, the lanes of each forward section (by section index: { a, b }, across)
function Lab.compactorCourse(silo, spec)
    local c = silo.width / 2 - 1 - Vehicles.CHOPPER.bodyWidth / 2
    local lanes, order = { -c, 0, c }, { 1, 2, 3, 2 }
    local function point(e, across)
        local x, z = silo.at(e, across)
        return { x = x, z = z }
    end
    local eIn, eFar, from, to = 7, silo.length - 5, 12, 30
    local sections, passes = {}, {}
    for n = 1, (spec.passes or 60) do
        local a, b = lanes[order[(n - 1) % 4 + 1]], lanes[order[n % 4 + 1]]
        local fwd = {}
        for e = eIn, eFar do
            local t = math.max(0, math.min(1, (e - from) / (to - from)))
            fwd[#fwd + 1] = point(e, a + (b - a) * t * t * (3 - 2 * t))
        end
        sections[#sections + 1] = { reverse = false, points = fwd }
        passes[#sections] = { a = a, b = b }
        sections[#sections + 1] = { reverse = true, points = { point(eFar, b), point(eIn, b) } }
    end
    return sections, passes
end

--- what the mod sees of the others (Trips' bodies): everyone's outline but `but`'s, as polygons
function Lab.bodiesBut(all, but)
    local out = {}
    for _, rec in ipairs(all) do
        if rec ~= but and rec.shape then
            for _, c in ipairs(rec.shape.corners) do
                out[#out + 1] = { { x = c[1], z = c[2] }, { x = c[3], z = c[4] }, { x = c[5], z = c[6] }, { x = c[7], z = c[8] } }
            end
        end
    end
    return out
end

--- the player on the compactor is polite: while an unloader is in the silo he does not drive into its lane (he sees which
--- one it takes): he waits before a pass that would, or stops on one that shifts towards it
function Lab.politePlayerWaits(rec, road)
    local trips = road and road.trips
    local b = trips and trips.bunker
    local k = b and b.inside
    local tip = k and trips.trip[k] and trips.trip[k].tip
    local pass = tip and rec.passes[rec.driver:sectionIndex()]
    if not pass then return false end
    local silo = road.silo3
    local e = silo.frame(rec.v.x, rec.v.z)
    -- (the unloader's lane as the mod has it: across from the middle towards the game's width corner, as here)
    -- (his rear swings out while he shifts from lane to lane: he starts no pass near it, he stops on one shifting towards it)
    local near, swing = Vehicles.CHOPPER.bodyWidth / 2 + 1.45 + 0.5 + 0.1, 1.5
    local o = tip.place.offset
    return abs(o - pass.b) < near or e < 9 and (abs(o - pass.a) < near + swing or abs(o - pass.b) < near + swing)
end

--- the result's bunker silo: walls, inner area, where the wagons tipped (drops: { x, z, litres, unloader, t }), the places
--- of the mod and how often each was tipped on
function Lab.bunkerResult(road)
    local b = road.trips.bunker
    return { walls = road.silo3.walls, inner = road.silo3.inner, length = road.silo3.length, width = road.silo3.width,
             drops = road.drops, places = b and b.places, count = b and b.count }
end

--- the lanes of the network where somebody drove, and 150 m round that: { { x, z, x, z, flags }, ... }
function Lab.networkNear(road, all)
    local x0, x1, z0, z1 = huge, -huge, huge, -huge
    for _, rec in ipairs(all) do
        for _, s in ipairs(rec.samples) do
            x0, x1, z0, z1 = min(x0, s.x), max(x1, s.x), min(z0, s.z), max(z1, s.z)
        end
    end
    local out = {}
    local function r(v) return math.floor(v * 100 + 0.5) / 100 end
    for _, e in ipairs(AD.edges(road.g)) do
        local a, b = road.g.byId[e.a], road.g.byId[e.b]
        if a.x > x0 - 150 and a.x < x1 + 150 and a.z > z0 - 150 and a.z < z1 + 150 then
            out[#out + 1] = { r(a.x), r(a.z), r(b.x), r(b.z), a.flags }
        end
    end
    return out
end

--- what stands in the beds but the crew's own when that is in its j-th pass: in its neighbours' that of their j-th pass at
--- most (they go first in the strip between them: team.Ends), else each chopper's as it is in its row now, all of the rest
function Lab.standsElsewhere(beds, crews, but, j)
    local out = {}
    for b, bed in ipairs(beds) do
        local works
        for _, crew in ipairs(crews) do if crew.bed == b then works = crew end end
        if works ~= but then
            local s = bed.block
            if works then
                local team = works.team
                works.passes = works.passes or Rows.passes(bed)
                local row = team and (team.over and #works.passes + 1 or team.row) or 1
                if math.abs(b - but.bed) == 1 then row = math.max(row, j) end
                s = works.passes[row] and works.passes[row].standing
                if team and team.over then
                    -- (nothing stands there any more but the chopper, in its last row)
                    local last, v = works.passes[#works.passes], team.chopper
                    s = { x0 = last.x - 4.5, x1 = last.x + 4.5, z0 = math.min(v.z, last.length / 2) - 12, z1 = last.length }
                    if math.cos(last.yaw) < 0 then s.z0, s.z1 = 0, math.max(v.z, last.length / 2) + 12 end
                end
            end
            if s then out[#out + 1] = s end
        end
    end
    return out
end

--- a route's end (a marker's name or a node id) as a node id
function Lab.routeNode(g, v)
    if type(v) == "number" then return v end
    local n = tonumber(v)
    if n and g.byId[n] then return n end
    local m = AD.markerByName(g, v)
    assert(m, "no marker " .. tostring(v) .. " in the network")
    return m.id
end

--[[
Beside a chopper (lesson 5): a rig with beside = { of = the chopper's name (earlier in the list), side = "left" /
"right", behind (m it starts behind its place), fill (0..1), litresPerMetre } gets its way and its speed from
team.Beside (the mod side), the chopper's speed too; its sections are not used. metrics.beside = { fill, harvested,
lost (m harvested out of the pipe's reach: a failure), waited (s the chopper stood for it), worstAlong, worstAhead (m
off its place) }; its samples' pipe = { px, pz (where the pipe turns), x, z (where it is aimed), fill, reached, job (on a field: team.RowTeam:doing) }.
On a field (features/row_end.feature): challenge.field (world.CropField) with one chopper and one rig beside it, or two,
the second one behind the first (features/two_unloaders.feature):
team.Rows works out the ways, team.RowTeam who drives where and how fast; a third unloader and more wait in the yard
beyond field.gate, where a wagon is empty after field.unload s (metrics.beside.loaded (l), trips); result.field = { rows, length, width,
headland, strip, harvested (share), drivenDown (m^2 of standing maize under a vehicle), outside (m beyond the field) };
the chopper's samples' row and cutTo (m along the row) while it harvests.
By a road (features/silo_by_road.feature): challenge.network, field.silo = a marker of it, field.at = { x, z, yaw }: where on
its map the field lies (its first row begins there, along yaw). No yard then: team.Trips finds the gate (field.gate, if one is
given) and the ways by road. Everything in the run and its result is in the field's frame; result.field.at, .road (m of
track beyond the gate), .silo (name, x, z), result.trips (team.Trips.log), result.network (the network's nodes near the ways: to draw it).
opts.team = false: nobody gives them their speeds. Any vehicle's hold = { from, to } (s): it stands then. A chopper's headerWidth (m).
Lab.runMany(challenge, opts): all vehicles in the same time steps. Each step: Traffic (the mod side) gets everyone's
place and way and gives each driver its speed cap, each driver steers, each vehicle moves. The lab records every
vehicle as Lab.run does (no swept-path preview) plus its gap, the gap rule A asks and who is ahead, worked out by the
lab on its own (it does not trust Traffic's numbers), and Traffic's level, cap and yieldTo. Any moment below rule A
fails ("vehicle <name> at t=... s: gap ... m < ... m", per stretch of time below it, at its worst moment), so does
touching another vehicle, and each vehicle's own limits as in Lab.run.
challenge.vehicles = { { name, vehicle, tractor, trailer, sections, roundCorners, start, speed, reverseSpeed,
                         lateralAcceleration, startDelay (s), limits }, ... }; obstacles, maxTime as Lab.run.
opts: dt, sampleEvery, maxTime; traffic = false (no Traffic: drivers on their own); trafficParams (Traffic.new);
  holds = { [index] = { from, to } } (the driver of that vehicle is told to stand then); judge = "light" (only
  touching, not rule A: for many vehicles); timing = true (metrics.modTime: the mod's time per frame, Traffic and
  the drivers, not the physics); beforeTraffic = function(frame, traffic) (in the timed part, for load tests);
  stuckTime = s (the run ends when everyone not there yet has stood that long: result.stuck, a deadlock).
On a road network (lesson 3): challenge.network = "networks/<name>.xml" (relative to drive-lab), each vehicle's route
= { from, to } (marker names or node ids; its sections are the route's way), challenge.junctionMode = "area" (stop
lines before the junction areas, default) or "merge" (today's, before every merge). Each vehicle's result then has
junctions: its passages through junction areas (traffic.Junctions.log: arrivedAt, waitFrom, waitTo, wentAt, leftAt,
waitedFor, the stop line).
Tours (lesson 4, the user's real network): a vehicle with tour = { markers } and route = { from, prev } (where it
stands and the node it came from) drives to the markers in turn for ever (traffic.Fleet plans each leg: the mod's
work, timed; its first leg here before the run; its sections are not used); challenge.dwell (s or { lo, hi }: at each
marker), planBudget (units per frame), maxCut (m); a chopper's "header": "folded" (Lab.MANY.foldedHeaderWidth).
Its result then has arrivals { marker, node, t, left }, legs (Lab.legSummaries: where to, when, the corners cut, the
worst lateral deviation and where), skipped markers; metrics.jackknifeAt. The run's result: stands (vehicles that
stood on their way for standReport s or more: when, where, who they waited for), deadlocks (deadlockTime s or more:
also failures), metrics.planning (plans, ms per plan, frames, units). Output options (challenge.output or opts):
compact = true (samples rounded, without the parts for the swept path; junction logs only where it waited; legs
without their node lists), sampleEvery, courseStep (m between the points of a tour's courses in the result).
opts.timing also gives metrics.modTime.worst (ms, the worst frame), first (ms, the first frame: LuaJIT compiles the
mod's code then, measured 2026-12-10 on the real network 7 ms cold, 2 ms warm), worstLater (ms, the worst frame after
the first), over2ms / over5ms (frames), planningPerFrame,
planningWorst; before the mod's part of each frame the garbage collector's debt (from the lab's own garbage) is paid
outside the mod's time (gcStep), the collection the mod's own garbage causes is in it.
]]
function Lab.runMany(challenge, opts)
    local o = {}
    for k, val in pairs(Lab.DEFAULTS) do o[k] = val end
    o.courseStep = Lab.MANY.courseStep
    for k, val in pairs(challenge.output or {}) do o[k] = val end      -- (what the page asks for: compact, ...)
    for k, val in pairs(opts or {}) do o[k] = val end
    local maxTime = challenge.maxTime or o.maxTime
    local obstacles = Obstacles.new(challenge.obstacles or {})
    local traffic = o.traffic ~= false and Traffic.new(o.trafficParams) or nil
    local fullJudge = o.judge ~= "light"
    local g, road
    local all = {}
    if challenge.network then
        g = Lab.network(challenge.network)
        if challenge.field and challenge.field.silo then
            road = Lab.byRoad(g, challenge)
            g = road.g
            -- (the challenge stays as it is)
            local like = { field = {} }
            for k, val in pairs(challenge) do if k ~= "field" then like[k] = val end end
            for k, val in pairs(challenge.field) do like.field[k] = val end
            like.field.gate = road.gate
            like.field.exits = road.exits
            challenge = like
            if road.silo3 then
                local list = {}
                for _, p in ipairs(challenge.obstacles or {}) do list[#list + 1] = p end
                for _, p in ipairs(road.silo3.walls) do list[#list + 1] = p end
                obstacles = Obstacles.new(list)
            end
        end
        if traffic then
            traffic:setNetwork(g, AD.junctionAreas(g, { mode = challenge.junctionMode or "area" }))
        end
    end
    -- tours (lesson 4): the mod plans each leg (traffic.Fleet); the first one here, before the run
    local fleet
    for _, spec in ipairs(challenge.vehicles) do
        if g and spec.tour and fleet == nil then
            fleet = Fleet.new(g, nil, { budget = challenge.planBudget or o.planBudget, dwell = challenge.dwell,
                                        maxCut = challenge.maxCut, clock = Lab.clock,
                                        areas = traffic and traffic.network and traffic.network.areas })
        end
    end
    local setupStart = Lab.clock()
    local crop
    local crews, crewOf = {}, {}                -- on a field: each chopper's crew; by a vehicle's name
    local pool, together = nil, nil             -- in beds: all unloaders are one pool; the mod's team.Crews
    if challenge.field then
        challenge.field.unload = challenge.field.unload or 20
        for i, spec in ipairs(challenge.vehicles) do
            if spec.vehicle == "chopper" and not spec.compactor then
                local crew = { name = spec.name or tostring(i), spec = spec, bed = spec.bed or #crews + 1, makeRigs = {}, fills = {},
                               how = {}, unloaders = {} }
                crews[#crews + 1], crewOf[crew.name] = crew, crew
            end
        end
        if challenge.field.roundsCut then
            -- (nothing is cut yet: the mod says how wide the headland is; the challenge stays as it is)
            assert(#crews == 1 and not challenge.field.beds, "the headland is cut by one chopper (several: later)")
            local makeRigs, why = {}, nil
            for _, spec in ipairs(challenge.vehicles) do
                if spec.beside then makeRigs[#makeRigs + 1] = function(p) return makeVehicle("rig", p, spec.trailer, spec.tractor) end end
            end
            local like = {}
            for k, val in pairs(challenge) do like[k] = val end
            like.field, why = Headland.field(challenge.field, function(p) return Vehicles.chopper(p, { headerWidth = crews[1].spec.headerWidth }) end, makeRigs)
            assert(like.field, "the headland: " .. tostring(why))
            challenge = like
        end
        if challenge.field.beds then pool = { makeRigs = {}, fills = {}, how = {}, unloaders = {} } end
        for _, spec in ipairs(challenge.vehicles) do
            if spec.beside then
                local crew = assert(crewOf[spec.beside.of], "no chopper " .. tostring(spec.beside.of))
                crewOf[spec.name] = crew
                if pool then
                    -- (the first two of each chopper set off with it, the others wait in the yard)
                    crew.makeRigs, crew.fills, crew.how, crew.unloaders = pool.makeRigs, pool.fills, pool.how, pool.unloaders
                    crew.first = crew.first or {}
                    if #crew.first < 2 then crew.first[#crew.first + 1] = #pool.makeRigs + 1 end
                end
                local k = #crew.makeRigs + 1
                crew.makeRigs[k] = function(p)
                    local v = makeVehicle("rig", p, spec.trailer, spec.tractor)
                    v.roadSpeed = spec.roadSpeed
                    return v
                end
                crew.fills[k] = spec.beside.fill or 0
                crew.how[k] = { reverseSpeed = spec.reverseSpeed or 2,
                                lateralAcceleration = spec.lateralAcceleration or RowTeam.DEFAULTS.lateralAcceleration }
            end
        end
        -- (each chopper its bed, or one of them the whole field)
        local works, beds = {}, { challenge.field }
        for _, crew in ipairs(crews) do works[crew.bed] = true end
        if challenge.field.beds then beds = Rows.beds(challenge.field, works) end
        local toCut = 0
        for _, crew in ipairs(crews) do
            crew.field = assert(beds[crew.bed], "no bed for " .. crew.name)
            for _, p in ipairs(Rows.passes(crew.field)) do toCut = toCut + (p.maize or p.length) * p.width end
        end
        local stands = challenge.field
        if stands.outer then
            -- (its headland stands too)
            stands = setmetatable({ headland = 0 }, { __index = challenge.field })
            if not stands.rows then toCut = nil end
        end
        crop = CropField.new(stands, toCut)
        if pool then pool.shared = RowTeam.newPool(pool.makeRigs, { fill = pool.fills, rigs = pool.how }) end
        for _, crew in ipairs(crews) do
            local h = crew.spec
            if challenge.field.beds then crew.field.others = function(j) return Lab.standsElsewhere(beds, crews, crew, j) end end
            local why
            crew.team, why = RowTeam.prepare(crew.field,
                    function(p) return Vehicles.chopper(p, { headerWidth = h.headerWidth }) end, crew.makeRigs,
                    { fill = crew.fills, chopper = { speed = h.speed or Driver.DEFAULTS.speed, reverseSpeed = h.reverseSpeed or 2 },
                      rigs = crew.how, pool = pool and pool.shared, crew = crew.first })
            assert(crew.team, why and string.format("%s: no way round at the end of row %s: %s", crew.name, tostring(why.row),
                    tostring(why.reason)))
        end
        if pool then
            for k in ipairs(pool.makeRigs) do
                if not pool.shared.owner[k] then crews[1].team:waitsInYard(k) end
            end
            local teams = {}
            for c, crew in ipairs(crews) do teams[c] = crew.team end
            together = Crews.new(teams, challenge.field)
        end
        if road then
            assert(traffic, "a field by a road needs the traffic")
            road.trips = Trips.new(crews[1].team.pool, road, { areas = traffic.network.areas, maxCut = challenge.maxCut,
                    prepare = function(k, sec, nodes, tick) return traffic:prepareRoad(crews[1].unloaders[k].index, sec, nodes, tick) end,
                    bodies = function(k) return Lab.bodiesBut(all, crews[1].unloaders[k]) end })
            if road.silo3 then road.drops = {} end
        end
    end
    local drivenDown, outside = {}, 0
    local nDriven = 0
    local compactorPasses
    for i, spec in ipairs(challenge.vehicles) do
        local kind = spec.vehicle or "rig"
        local params
        if kind == "chopper" and spec.header == "folded" then params = { headerWidth = Lab.MANY.foldedHeaderWidth } end
        if kind == "chopper" and spec.headerWidth then params = { headerWidth = spec.headerWidth } end
        local crew = crewOf[spec.name or tostring(i)]
        local course, route, member, leader, way, start
        if fleet and spec.tour then
            local probe = makeVehicle(kind, { x = 0, z = 0, yaw = 0 }, spec.trailer, spec.tractor, params)
            local tour, names = {}, {}
            for k, name in ipairs(spec.tour) do
                tour[k] = Lab.routeNode(g, name)
                names[k] = tostring(name)
            end
            member = fleet:add(i, { vehicle = probe, tour = tour, names = names, at = Lab.routeNode(g, spec.route.from),
                                    prev = spec.route.prev and Lab.routeNode(g, spec.route.prev) or nil,
                                    dwell = spec.dwell })
            repeat fleet:planNow(member) until member.state ~= "dwell"
            assert(member.state == "driving", "vehicle " .. tostring(spec.name or i) .. ": no marker of its tour reachable")
            course, route = member.course, member.route
        elseif crew then
            course = (spec.beside and crew.team.ways[#crew.unloaders + 1] or crew.team.chopperWay).course
            if spec.beside then
                for _, other in ipairs(all) do if other.name == spec.beside.of then leader = other end end
            end
        elseif spec.beside then
            local b = spec.beside
            for _, other in ipairs(all) do if other.name == b.of then leader = other end end
            assert(leader and leader.kind == "chopper", "vehicle " .. tostring(spec.name or i) .. ": no chopper "
                    .. tostring(b.of) .. " before it")
            local probe = makeVehicle(kind, { x = 0, z = 0, yaw = 0 }, spec.trailer, spec.tractor, params)
            local why
            way, why = Beside.way(leader.course, leader.v, probe, { side = b.side, behind = b.behind })
            assert(way, why and string.format("vehicle %s cannot stay beside %s: at %.0f m of its course the bend "
                    .. "leaves it a radius of %.1f m, it needs %.1f m", tostring(spec.name or i), b.of, why.s,
                    why.radius, why.needed))
            course = Course.new(way.sections)
            local s0 = Beside.station(way, leader.v, probe, 0, b.fill or 0) - (b.behind or 0)
            for _, p in ipairs(course.sections[1].points) do
                if p.s <= s0 then start = { x = p.x, z = p.z, yaw = p.yaw } end
            end
        elseif spec.compactor then
            local sections, passes = Lab.compactorCourse(assert(road and road.silo3, "a compactor needs a bunker silo"), spec.compactor)
            course = Course.new(sections)
            compactorPasses = passes
        else
            course = Course.new(spec.sections, { roundCorners = spec.roundCorners })
        end
        local v = makeVehicle(kind, start or startPose(spec, course), spec.trailer, spec.tractor, params)
        local driver = Driver.new(v, course, { speed = leader and o.team ~= false and max(Beside.DEFAULTS.catchUpSpeed, spec.roadSpeed or 0)
                                                       or spec.speed,
                                               reverseSpeed = spec.reverseSpeed or crew and 2 or nil,
                                               lateralAcceleration = spec.lateralAcceleration
                                                       or crew and leader and RowTeam.DEFAULTS.lateralAcceleration or nil,
                                               strictJoint = member ~= nil })
        local rec = newRecorder(kind, course, spec, v, driver)
        rec.index, rec.name, rec.samples = i, spec.name or tostring(i), {}
        rec.startDelay, rec.hold = spec.startDelay or 0, o.holds and o.holds[i] or spec.hold
        all[i] = rec
        if member then
            member.vehicle, member.driver = v, driver
            -- (its first leg was planned here before the run: its speed profiles too, else all 50 drivers work them out
            -- in the first frame, 9 ms measured 2026-12-10)
            driver:prepareProfiles(course)
            rec.tour, rec.member = true, member
            rec.legCourses = {}
            rec:newLeg(course, member.legs[#member.legs])
            table.insert(rec.legCourses, Lab.thinCourse(course, o.courseStep))
        elseif g and spec.route then
            local r = AD.route(g, Lab.routeNode(g, spec.route.from), Lab.routeNode(g, spec.route.to))
            assert(r, "vehicle " .. rec.name .. ": no route")
            route = r.nodes
        end
        if traffic then traffic:add(v, driver, route and { route = route } or { unknown = spec.compactor and true or nil }) end
        if spec.compactor then rec.compactor, rec.passes = spec.compactor, compactorPasses end
        if leader then
            rec.pipe = newPipe(rec, leader, spec.beside)
            if crew then
                crew.unloaders[#crew.unloaders + 1] = rec
                rec.pipe.number = #crew.unloaders
            elseif o.team ~= false then
                rec.team = Beside.new(leader.v, v, leader.course, way)
                rec.leader = leader
                if traffic then traffic:setTeam({ leader.index, i }) end
            end
        end
    end
    for _, crew in ipairs(crews) do
        local rigs, drivers, ids, unloaders = {}, {}, {}, crew.unloaders
        for k, rec in ipairs(unloaders) do rigs[k], drivers[k], ids[k] = rec.v, rec.driver, rec.index end
        local leader
        for _, rec in ipairs(all) do if rec.name == crew.name then leader = rec end end
        crew.leader = leader
        crew.team:start(leader.v, rigs, leader.driver, drivers, function(k, course, prepared, byRoad)
            -- (an unloader's way has grown: where it is on it and what it has driven stay as they are)
            local rec = unloaders[k]
            rec.course, rec.finishedAt = course, nil
            if traffic then traffic:wayGrew(rec.index, { prepared = prepared, road = byRoad }) end
        end, traffic and function(k, course, section, yield, every)
            return traffic:prepareWay(unloaders[k].index, course, nil, yield, every, section)
        end)
        for _, rec in ipairs(unloaders) do
            if not rec.pipe.team then rec.pipe.crop, rec.pipe.team, rec.pipe.drops = crop, crew.team, road and road.drops end
        end
        ids[#ids + 1] = leader.index
        if traffic then traffic:setTeam(ids) end
    end
    local setupTime = Lab.clock() - setupStart
    if fleet then
        fleet.traffic = traffic
    end
    -- a leg started in the mod's part of the frame (Fleet:update): the lab's records of it (the course thinned for the
    -- result, the last leg's worst lateral) are made after the mod's part, not in its time (thinning a 4 km course:
    -- up to 1.5 ms)
    local legIds, legLegs, legCourses, nLegs = {}, {}, {}, 0
    if fleet then
        fleet.onLeg = function(id, leg, course)
            nLegs = nLegs + 1
            legIds[nLegs], legLegs[nLegs], legCourses[nLegs] = id, leg, course
        end
    end
    local n = #all
    local breaches, breachFailures, touchFailures, touched = {}, {}, {}, {}
    local t, nextSample, frame = 0, 0, 0
    local modTime, timedFrames, level1, checks0 = 0, 0, 0, traffic and traffic.stats.checks or 0
    local worstFrame, worstFrameT, over2, over5, fleetTime, worstFleet = 0, nil, 0, 0, 0, 0
    local firstFrame, worstLater = nil, 0
    local cmds, states = {}, {}
    local stuck, stuckSince = false, nil
    local stands = {}
    if fleet then fleet.clock = Lab.clock end

    local function closeEpisode(rec)
        local e = rec.episode
        if e then
            rec.episode = nil
            table.insert(breaches, { vehicle = rec.name, t = e.t, gap = e.gap, required = e.required,
                                     x = e.x, z = e.z, ahead = e.ahead and all[e.ahead].name or nil })
            table.insert(breachFailures, string.format("vehicle %s at t=%.1f s: gap %.2f m < %.2f m", rec.name, e.t,
                    e.gap, e.required))
        end
    end

    --- is it on its way (not dwelling at a marker, not planning, not there)
    local function onItsWay(rec)
        if rec.frozen or rec.driver:isFinished() then return false end
        return not rec.tour or rec.member.state == "driving"
    end

    while true do
        local allDone = true
        for _, rec in ipairs(all) do
            rec.idx, rec.q = rec:observe(obstacles)
            if rec.tour then
                allDone = false
            elseif rec.compactor then
                -- (it works on as long as the others do)
            elseif rec.driver:isFinished() then
                rec.finishedAt = rec.finishedAt or t
            elseif not rec.frozen then
                allDone = false
            end
            rec.shape = shapeOf(rec.v)
        end
        -- touching another vehicle
        for i = 1, n do
            local a = all[i].shape
            for j = i + 1, n do
                local b = all[j].shape
                local key = i * 65536 + j
                if not touched[key] and (a.cx - b.cx) ^ 2 + (a.cz - b.cz) ^ 2 <= (a.r + b.r) ^ 2 then
                    local hit = false
                    for _, ca in ipairs(a.corners) do
                        for _, cb in ipairs(b.corners) do
                            if cornersOverlap(ca, cb) then hit = true end
                        end
                    end
                    if hit then
                        touched[key] = true
                        local mover, other = all[j], all[i]
                        if abs(all[i].v.speed) > abs(all[j].v.speed) then mover, other = all[i], all[j] end
                        table.insert(touchFailures, string.format("vehicle %s touched %s at t=%.1f s (x %.0f, z %.0f)",
                                mover.name, other.name, t, mover.v.x, mover.v.z))
                    end
                end
            end
        end
        -- rule A, judged on its own
        for _, rec in ipairs(all) do
            local v = rec.v
            rec.gap, rec.ahead = nil, nil
            rec.required = requiredGap(v.speed, v.deceleration)
            -- (the player's compactor is not the mod's: rule A is judged for the others towards it, not for it)
            if fullJudge and rec.q and not rec.driver:isFinished() and not rec.compactor then
                local sec = rec.course.sections[rec.idx]
                local width, front = judgeGeometry(v, sec.reverse)
                local hw = width / 2 + Lab.MANY.sideMargin
                local reach = front + rec.required + Lab.MANY.judgeReach
                local others = {}
                for _, other in ipairs(all) do
                    -- (loading close behind its chopper: the mod drives both, team.Behind)
                    if other ~= rec and other ~= rec.close then
                        local lim = reach + hw + other.shape.r
                        if (other.shape.cx - rec.q.x) ^ 2 + (other.shape.cz - rec.q.z) ^ 2 <= lim * lim then
                            table.insert(others, other)
                        end
                    end
                end
                if #others > 0 then
                    rec.gap, rec.ahead = judgeGap(rec.course, rec.idx, rec.q, front, hw, others, reach)
                end
            end
            if rec.gap then
                local margin = rec.gap - rec.required
                rec.minGapMargin = math.min(rec.minGapMargin or huge, margin)
                if margin < -1e-9 then
                    local e = rec.episode
                    if e == nil then
                        rec.episode = { t = t, gap = rec.gap, required = rec.required, worst = -margin, x = v.x,
                                        z = v.z, ahead = rec.ahead }
                    elseif -margin > e.worst then
                        e.t, e.gap, e.required, e.worst, e.x, e.z, e.ahead = t, rec.gap, rec.required, -margin, v.x,
                                v.z, rec.ahead
                    end
                else
                    closeEpisode(rec)
                end
            else
                closeEpisode(rec)
            end
        end
        -- standing on its way: reported from standReport s on (who it waits for, where)
        for i, rec in ipairs(all) do
            if onItsWay(rec) and abs(rec.v.speed) < 0.05 then
                rec.standSince = rec.standSince or t
                if t - rec.standSince >= Lab.MANY.standReport then
                    local st = rec.stand
                    if st == nil then
                        st = { vehicle = rec.name, index = i, from = rec.standSince, x = rec.v.x, z = rec.v.z }
                        rec.stand = st
                        stands[#stands + 1] = st
                    end
                    st.to = t
                    if traffic then
                        st.waitsFor = traffic:yieldTo(i) or traffic:ahead(i)
                        st.junction = traffic:junction(i)
                    end
                end
            else
                rec.standSince, rec.stand = nil, nil
            end
        end
        for _, rec in ipairs(all) do
            if rec.pipe then rec.pipe:observe(t, o.dt) end
        end
        if crop then
            -- in standing maize (the chopper's header is up or cuts it: not counted), and how far out of the field
            for _, rec in ipairs(all) do
                for k, b in ipairs(rec.shape.boxes) do
                    if not (rec.kind == "chopper" and k == 2) then
                        crop:each(b, function(cell)
                            if not crop.cut[cell] and not drivenDown[cell] then
                                drivenDown[cell] = true
                                nDriven = nDriven + 1
                                rec.drivenAt = rec.drivenAt or t
                            end
                        end)
                    end
                    local cs = rec.shape.corners[k]
                    for j = 1, 7, 2 do
                        local off = crop:outside(cs[j], cs[j + 1])
                        if off > outside and not (road and road.isOnRoad(cs[j], cs[j + 1])) then outside = off end
                    end
                end
            end
        end
        if t >= nextSample - 1e-9 then
            nextSample = nextSample + o.sampleEvery
            for i, rec in ipairs(all) do
                local s = rec:sample(t, rec.idx)
                if crop then s.row, s.cutTo = rec.row, rec.cutTo end
                if rec.pipe then
                    local p = rec.pipe
                    s.pipe = { px = p.px, pz = p.pz, x = p.x, z = p.z, fill = p.fill, reached = p.reached,
                               job = p.team and p.team:doing(p.number) or nil }
                end
                -- (a big run on a road network goes without the gaps)
                if crop or not o.compact then s.gap, s.requiredGap = rec.gap, rec.required end
                if o.compact then s = Lab.compactSample(s) end
                s.ahead = rec.ahead
                if traffic then
                    if not o.compact then s.level, s.cap = traffic:level(i), traffic:cap(i) end
                    s.yieldTo = traffic:yieldTo(i)
                    -- on the road network: its next junction's state and how far its front is before the stop line
                    s.junction, s.toLine = traffic:junction(i)
                    if o.compact and s.toLine then s.toLine = math.floor(s.toLine * 10 + 0.5) / 10 end
                end
                if rec.tour then s.leg, s.state = #rec.member.legs, rec.member.state end
                table.insert(rec.samples, s)
            end
        end
        if allDone or t >= maxTime then
            break
        end
        -- stuck for ever (opts.stuckTime): everyone not there yet has stood that long
        if o.stuckTime then
            local moving = false
            for _, rec in ipairs(all) do
                if not rec.driver:isFinished() and math.abs(rec.v.speed) > 0.05 then moving = true end
                if rec.tour and rec.member.state ~= "driving" and rec.member.state ~= "idle" then moving = true end
            end
            if moving then stuckSince = nil else stuckSince = stuckSince or t end
            if stuckSince and t - stuckSince >= o.stuckTime and t > 1 then
                stuck = true
                break
            end
        end
        -- the mod: the fleet's plans, Traffic and the drivers (timed), then the physics
        for i, rec in ipairs(all) do
            local v = rec.v
            local st = states[i] or {}
            states[i] = st
            st.pose, st.trailer = v:pose(), v.trailerPose and v:trailerPose() or nil
        end
        -- (the lab's own garbage, the judge's and the samples': the collector's debt from it paid here, outside the
        -- mod's time; "step" with 0 KB does the work owed and one small step more, it does not run a whole cycle.
        -- In the mod's part the collector then works at its usual pace for the mod's own garbage: that is the mod's
        -- cost. (Until 2026-12-10 a 2048 KB step each frame: a whole cycle over the 50-150 MB heap every few frames,
        -- twice the wall time of a run, and none of the mod's own garbage counted.)
        if o.timing and o.gcStep ~= false then collectgarbage("step", Lab.MANY.gcStep) end
        local c0 = o.timing and Lab.clock()
        if fleet then
            fleet:update(o.dt)
            if o.timing then
                local ft = Lab.clock() - c0
                fleetTime = fleetTime + ft
                if ft > worstFleet then worstFleet = ft end
            end
        end
        if o.beforeTraffic then o.beforeTraffic(frame, traffic) end
        if traffic then traffic:update(o.dt) end
        if together then
            for k, rec in ipairs(pool.unloaders) do pool.fills[k] = rec.pipe.fill end
            local choppers, speeds = together:update(pool.fills, o.dt)
            for c, crew in ipairs(crews) do crew.leader.teamCap = choppers[c] end
            for k, rec in ipairs(pool.unloaders) do
                rec.teamCap = speeds[k]
                local team, crew = pool.shared.owner[k], nil
                for _, c in ipairs(crews) do if c.team == team then crew = c end end
                if crew then rec.pipe:worksFor(crew.leader, team) end
                rec.close = crew and team:isCloseBehind(k) and crew.leader or nil
                if traffic then
                    traffic:setClose(rec.index, rec.close and rec.close.index)
                    traffic:setHeld(rec.index, crew and (together.ends:stops(team, k) or team:waitsOnPurpose(k)) or false)
                    traffic.vehicles[rec.index].team = crew and team:isOrdered(k) and crew or rec
                end
            end
            for _, crew in ipairs(traffic and crews or {}) do
                traffic.vehicles[crew.leader.index].team = crew
                traffic:setHeld(crew.leader.index, together.ends:stops(crew.team, "chopper"))
            end
        end
        for _, crew in ipairs(together and {} or crews) do
            local team, speeds = crew.team, nil
            for k, rec in ipairs(crew.unloaders) do crew.fills[k] = rec.pipe.fill end
            crew.leader.teamCap, speeds = team:update(crew.fills, o.dt)
            for k, rec in ipairs(crew.unloaders) do
                rec.teamCap = speeds[k]
                rec.close = team:isCloseBehind(k) and crew.leader or nil
                if traffic then traffic:setClose(rec.index, rec.close and rec.close.index) end
                if team:isDone(k) then rec.driver:finish() end
            end
        end
        for _, rec in ipairs(all) do
            if rec.team then
                rec.leader.teamCap, rec.teamCap = rec.team:update(rec.pipe.fill)
                if rec.team:isDone(rec.leader.driver) then rec.driver:finish() end
            end
        end
        for i, rec in ipairs(all) do
            local cap = traffic and traffic:cap(i) or nil
            if rec.teamCap then cap = min(cap or huge, rec.teamCap) end
            if rec.compactor and Lab.politePlayerWaits(rec, road) then cap = 0 end
            local h = rec.hold
            if t < rec.startDelay or (h and t >= h.from and t < h.to) then cap = 0 end
            states[i].speedCap = cap
            cmds[i] = rec.driver:update(o.dt, states[i])
        end
        if o.timing then
            local ft = Lab.clock() - c0
            modTime = modTime + ft
            if ft > worstFrame then worstFrame, worstFrameT = ft, t end
            if firstFrame == nil then firstFrame = ft elseif ft > worstLater then worstLater = ft end
            if ft > 0.002 then over2 = over2 + 1 end
            if ft > 0.005 then over5 = over5 + 1 end
            timedFrames = timedFrames + 1
            if traffic then
                for i = 1, n do
                    if traffic:level(i) >= 1 then level1 = level1 + 1 end
                end
            end
        end
        for k = 1, nLegs do
            local rec = all[legIds[k]]
            rec:newLeg(legCourses[k], legLegs[k])
            table.insert(rec.legCourses, Lab.thinCourse(legCourses[k], o.courseStep))
            legIds[k], legLegs[k], legCourses[k] = nil, nil, nil
        end
        nLegs = 0
        for i, rec in ipairs(all) do
            if not rec.frozen then
                rec.v:step(o.dt, cmds[i])
                if rec.v.isJackknifed and rec.v:isJackknifed() then
                    rec.frozen = true
                    rec.jackknife = { t = t, x = rec.v.x, z = rec.v.z }
                end
            end
        end
        t = t + o.dt
        frame = frame + 1
    end

    local failures, vehicles, minGapMargin, finished = {}, {}, nil, true
    for _, rec in ipairs(all) do
        closeEpisode(rec)
        if rec.compactor and not rec.driver:isFinished() then rec.driver:finish(); rec.finishedAt = t end
    end
    for _, f in ipairs(breachFailures) do table.insert(failures, f) end
    for _, f in ipairs(touchFailures) do table.insert(failures, f) end
    for i, rec in ipairs(all) do
        if rec.tour then rec:closeLeg() end
        local metrics, own, done = rec:finish(rec.finishedAt or t, maxTime)
        metrics.minGapMargin = rec.minGapMargin
        if rec.pipe then
            metrics.beside = rec.pipe:metrics()
            if rec.pipe.lost > 0 then
                table.insert(failures, string.format("vehicle %s: %.1f m harvested out of the pipe's reach or onto a full wagon, from "
                        .. "t=%.1f s on", rec.name, rec.pipe.lost, rec.pipe.lostAt))
            end
        end
        if rec.minGapMargin then minGapMargin = math.min(minGapMargin or huge, rec.minGapMargin) end
        finished = finished and done
        for _, f in ipairs(own) do table.insert(failures, "vehicle " .. rec.name .. ": " .. f) end
        local course = rec.course
        if rec.tour then
            course = { sections = {}, length = 0 }
            for _, c in ipairs(rec.legCourses) do
                for _, sec in ipairs(c.sections) do course.sections[#course.sections + 1] = sec end
                course.length = course.length + c.length
            end
            metrics.sections = nil
        end
        vehicles[i] = { name = rec.name, vehicle = rec.kind, dims = dimsOf(rec.v), course = course,
                        finished = done, metrics = metrics, samples = rec.samples }
        if rec.jackknife then
            metrics.jackknifeAt = rec.jackknife
            if g then metrics.jackknifeAt.node = Lab.nearestNode(g, rec.jackknife.x, rec.jackknife.z) end
        end
        if rec.tour then
            local m = rec.member
            vehicles[i].arrivals, vehicles[i].skipped = m.arrivals, m.skipped
            vehicles[i].legs = Lab.legSummaries(g, m.legs, o.compact)
            if #m.arrivals == 0 then table.insert(failures, "vehicle " .. rec.name .. ": never arrived") end
        end
        if traffic and (traffic.vehicles[i].passages or traffic.vehicles[i].history) then
            vehicles[i].junctions = Junctions.log(traffic.vehicles[i], o.compact)
        end
    end
    -- who stood long on its way (reported), and the deadlocks (a circle of waits, or standing until the end), with
    -- who waited for whom
    for _, st in ipairs(stands) do
        st.duration = st.to - st.from
        st.still = all[st.index].stand == st
        if st.waitsFor then st.waitsForName = all[st.waitsFor] and all[st.waitsFor].name end
        if g then st.node = Lab.nearestNode(g, st.x, st.z) end
    end
    local deadlocks, longStands = Lab.findDeadlocks(stands, t)
    for _, st in ipairs(deadlocks) do
        table.insert(failures, string.format("vehicle %s deadlocked: stood %.0f s from t=%.0f s (x %.0f, z %.0f)%s%s",
                st.vehicle, st.duration, st.from, st.x, st.z,
                st.waitsForName and (", waiting for " .. st.waitsForName) or "", st.circle and ", in a circle" or ""))
    end
    local field
    if crop then
        local F = challenge.field
        -- (the passes as they are cut, to draw them: where each begins, its way, how long and wide; by chopper too)
        local passes, beds = {}, {}
        for c, crew in ipairs(crews) do
            local own = {}
            for i, p in ipairs(crew.team.rows.passes) do
                own[i] = { x = p.x, z = p.z, yaw = p.yaw, length = p.maize or p.length, width = p.width, round = p.round }
                passes[#passes + 1] = own[i]
            end
            beds[c] = { chopper = crew.name, passes = own }
        end
        field = { rows = #passes, passes = passes, beds = beds, block = Rows.block(F), outer = F.outer, rounds = F.rounds, open = crop.open, length = F.length, width = F.width,
                  headland = F.headland, strip = F.strip, gate = F.gate,
                  at = F.at, road = F.gate and F.gate.road, silo = road and road.siloAt,
                  harvested = crop:share(), drivenDown = nDriven * CropField.CELL ^ 2, outside = outside }
        if nDriven > 0 then
            for _, rec in ipairs(all) do
                if rec.drivenAt then
                    table.insert(failures, string.format("vehicle %s drove through standing maize, first at t=%.1f s",
                            rec.name, rec.drivenAt))
                end
            end
        end
        if outside > F.strip then
            table.insert(failures, string.format("%.1f m out of the field, %.1f m may be driven on", outside, F.strip))
        end
        if road and road.trips.why then table.insert(failures, "the mod found no way by road: " .. road.trips.why) end
        for _, crew in ipairs(crews) do
            if crew.team.stuck then table.insert(failures, crew.name .. ": the mod found no way on: " .. crew.team.stuck) end
        end
        if field.harvested < 0.995 then
            table.insert(failures, string.format("only %.1f %% harvested", field.harvested * 100))
        end
    end
    local metrics = { minGapMargin = minGapMargin, breaches = breaches }
    if o.timing then
        metrics.modTime = { perFrame = timedFrames > 0 and modTime / timedFrames * 1000 or 0, frames = timedFrames,
                            worst = worstFrame * 1000, worstAt = worstFrameT, over2ms = over2, over5ms = over5,
                            first = (firstFrame or 0) * 1000, worstLater = worstLater * 1000,
                            planningPerFrame = timedFrames > 0 and fleetTime / timedFrames * 1000 or 0,
                            planningWorst = worstFleet * 1000,
                            level1 = timedFrames > 0 and level1 / timedFrames or 0,
                            checksPerFrame = timedFrames > 0 and traffic and (traffic.stats.checks - checks0)
                                    / timedFrames or 0 }
    end
    if fleet then
        local s = fleet.stats
        metrics.planning = { plans = s.plans, routes = s.routes, maxUnitsPerFrame = s.maxUnitsPerFrame,
                             maxFrames = s.maxFrames, worstMs = s.worstMs, meanMs = s.plans > 0 and s.ms / s.plans or 0,
                             phases = s.phases,
                             setupMs = setupTime * 1000 }
    end
    if stuck then table.insert(failures, string.format("stuck: no one moved for %.0f s (t=%.1f s)", o.stuckTime, t)) end
    return { finished = finished, passed = #failures == 0, failures = failures, time = t, vehicles = vehicles,
             stuck = stuck, field = field, trips = road and road.trips.log, network = road and Lab.networkNear(road, all), stands = stands, deadlocks = deadlocks, longStands = longStands,
             bunker = road and road.silo3 and Lab.bunkerResult(road),
             metrics = metrics }
end

--- the deadlocks among the stands { vehicle, from, to, waitsForName, still } of a run ending at endTime (decided by
--- the user 2026-12-12: a long wait at a crossing many want through is no fault; a deadlock is what never resolves):
---   a circle of waits: following "waits for" at the middle of a stand of deadlockTime s or more, each to the stand
---     of that vehicle at that moment, comes back to it, and all of the circle stood together deadlockTime s or more
---     (a circle that resolves soon is none);
---   or standing deadlockTime s or more until the end.
--- -> deadlocks, long stands (deadlockTime s or more, reported)
function Lab.findDeadlocks(stands, endTime)
    local min = Lab.MANY.deadlockTime
    local byName = {}
    for _, st in ipairs(stands) do
        st.duration = st.duration or (st.to - st.from)
        byName[st.vehicle] = byName[st.vehicle] or {}
        table.insert(byName[st.vehicle], st)
    end
    local function standAt(name, t)
        for _, st in ipairs(byName[name] or {}) do
            if st.from <= t and t <= st.to then return st end
        end
    end
    local dead, long, seen = {}, {}, {}
    local function mark(st)
        if not seen[st] then seen[st] = true; dead[#dead + 1] = st end
    end
    for _, st in ipairs(stands) do
        if st.duration >= min then
            long[#long + 1] = st
            if st.still then mark(st) end
            local tm, chain, cur = (st.from + st.to) / 2, { st }, st
            for _ = 1, #stands do
                local nxt = cur.waitsForName and standAt(cur.waitsForName, tm)
                if nxt == nil then break end
                if nxt == st then
                    local from, to = -math.huge, math.huge
                    for _, c in ipairs(chain) do from, to = math.max(from, c.from), math.min(to, c.to) end
                    if to - from >= min then
                        for _, c in ipairs(chain) do c.circle = true; mark(c) end
                    end
                    break
                end
                chain[#chain + 1] = nxt
                cur = nxt
            end
        end
    end
    return dead, long
end

--- a sample as the page needs it for a big run: rounded, without the swept-path parts
function Lab.compactSample(s)
    local function r(v, k) return v and math.floor(v * k + 0.5) / k end
    local p = s.pipe
    return { t = r(s.t, 100), x = r(s.x, 100), z = r(s.z, 100), yaw = r(s.yaw, 1000), speed = r(s.speed, 100),
             tx = r(s.tx, 100), tz = r(s.tz, 100), tyaw = r(s.tyaw, 1000), articulation = r(s.articulation, 10),
             section = s.section, row = s.row, cutTo = r(s.cutTo, 100), gap = r(s.gap, 100),
             requiredGap = s.gap and r(s.requiredGap, 100), ahead = s.ahead,
             pipe = p and { x = r(p.x, 100), z = r(p.z, 100), px = r(p.px, 100), pz = r(p.pz, 100), fill = r(p.fill, 10000),
                            reached = p.reached, job = p.job } }
end

--- the node of the network nearest to (x, z)
function Lab.nearestNode(g, x, z)
    local best, bd
    for _, nd in ipairs(g.nodes) do
        local d = (nd.x - x) ^ 2 + (nd.z - z) ^ 2
        if bd == nil or d < bd then best, bd = nd.id, d end
    end
    return best
end

--- a tour's legs for the result: where to, when, how long; its corners cut (the largest and those it could not
--- drive) and its worst lateral deviation with where
function Lab.legSummaries(g, legs, compact)
    local out = {}
    for i, L in ipairs(legs) do
        local cuts = {}
        local worstCut
        for _, c in ipairs(L.cuts) do
            if worstCut == nil or c.cut > worstCut.cut then worstCut = c end
            if not c.drivable or not compact then cuts[#cuts + 1] = c end
        end
        if compact and worstCut and worstCut.drivable then cuts[#cuts + 1] = worstCut end
        local s = { to = L.to, toNode = L.toNode, from = L.from, start = L.start, arrive = L.arrive,
                    length = L.length, nodes = #L.nodes, maxCut = L.maxCut, undrivable = L.undrivable,
                    replans = L.replans, reverse = L.reverse, planFrames = L.planFrames, planUnits = L.planUnits,
                    planMs = L.planMs, cuts = cuts, worstLateral = L.worstLateral,
                    worstLateralReverse = L.worstLateralReverse, worstLateralX = L.worstLateralX,
                    worstLateralZ = L.worstLateralZ }
        if L.worstLateralX and g then s.worstLateralNode = Lab.nearestNode(g, L.worstLateralX, L.worstLateralZ) end
        if not compact then s.route = L.nodes end
        out[i] = s
    end
    return out
end

return Lab
