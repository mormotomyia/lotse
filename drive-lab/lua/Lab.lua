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

local function makeVehicle(kind, pose, trailer, tractor)
    if kind == "chopper" then
        return Vehicles.chopper(pose)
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
                          worstArt = 0, hints = {}, minClearance = huge, maxSpeed = 0 }, Recorder)
end

--- this moment: the section it is on and the point of it that should be on the course, projected (or nil)
function Recorder:observe(obstacles)
    local v, idx = self.v, self.driver:sectionIndex()
    local sec = self.course.sections[idx]
    local q
    if sec then
        local p = refPoint(v, sec)
        q = Course.project(sec, p.x, p.z, self.hints[idx] or 1)
        self.hints[idx] = q.index
        if q.s > 1 and q.s < sec.length - 0.5 then
            self.worst[idx] = max(self.worst[idx] or 0, abs(q.lateral))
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
    if not finished then table.insert(failures, string.format("not finished within %.0f s", maxTime)) end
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
}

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
            while nextS <= s0 + len do
                if nextS > reach then return nil end
                local f = nextS - s0
                local cx, cz = px + ux * f, pz + uz * f
                for _, o in ipairs(others) do
                    local ex, ez = cx - o.shape.cx, cz - o.shape.cz
                    local lim = hw + o.shape.r
                    if ex * ex + ez * ez <= lim * lim then
                        for _, b in ipairs(o.shape.boxes) do
                            if segmentTouchesBox(cx + nx, cz + nz, cx - nx, cz - nz, b) then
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
]]
function Lab.runMany(challenge, opts)
    local o = {}
    for k, val in pairs(Lab.DEFAULTS) do o[k] = val end
    for k, val in pairs(opts or {}) do o[k] = val end
    local maxTime = challenge.maxTime or o.maxTime
    local obstacles = Obstacles.new(challenge.obstacles or {})
    local traffic = o.traffic ~= false and Traffic.new(o.trafficParams) or nil
    local fullJudge = o.judge ~= "light"
    local g
    if challenge.network then
        g = Lab.network(challenge.network)
        if traffic then
            traffic:setNetwork(g, AD.junctionAreas(g, { mode = challenge.junctionMode or "area" }))
        end
    end
    local all = {}
    for i, spec in ipairs(challenge.vehicles) do
        local kind = spec.vehicle or "rig"
        local course = Course.new(spec.sections, { roundCorners = spec.roundCorners })
        local v = makeVehicle(kind, startPose(spec, course), spec.trailer, spec.tractor)
        local driver = Driver.new(v, course, { speed = spec.speed, reverseSpeed = spec.reverseSpeed,
                                               lateralAcceleration = spec.lateralAcceleration })
        local rec = newRecorder(kind, course, spec, v, driver)
        rec.index, rec.name, rec.samples = i, spec.name or tostring(i), {}
        rec.startDelay, rec.hold = spec.startDelay or 0, o.holds and o.holds[i]
        all[i] = rec
        local route
        if g and spec.route then
            local r = AD.route(g, Lab.routeNode(g, spec.route.from), Lab.routeNode(g, spec.route.to))
            assert(r, "vehicle " .. rec.name .. ": no route")
            route = r.nodes
        end
        if traffic then traffic:add(v, driver, route and { route = route } or nil) end
    end
    local n = #all
    local breaches, breachFailures, touchFailures, touched = {}, {}, {}, {}
    local t, nextSample, frame = 0, 0, 0
    local modTime, timedFrames, level1, checks0 = 0, 0, 0, traffic and traffic.stats.checks or 0
    local cmds, states = {}, {}
    local stuck, stuckSince = false, nil

    local function closeEpisode(rec)
        local e = rec.episode
        if e then
            rec.episode = nil
            table.insert(breaches, { vehicle = rec.name, t = e.t, gap = e.gap, required = e.required })
            table.insert(breachFailures, string.format("vehicle %s at t=%.1f s: gap %.2f m < %.2f m", rec.name, e.t,
                    e.gap, e.required))
        end
    end

    while true do
        local allDone = true
        for _, rec in ipairs(all) do
            rec.idx, rec.q = rec:observe(obstacles)
            if rec.driver:isFinished() then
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
                        table.insert(touchFailures, string.format("vehicle %s touched %s at t=%.1f s", mover.name,
                                other.name, t))
                    end
                end
            end
        end
        -- rule A, judged on its own
        for _, rec in ipairs(all) do
            local v = rec.v
            rec.gap, rec.ahead = nil, nil
            rec.required = requiredGap(v.speed, v.deceleration)
            if fullJudge and rec.q and not rec.driver:isFinished() then
                local sec = rec.course.sections[rec.idx]
                local width, front = judgeGeometry(v, sec.reverse)
                local hw = width / 2 + Lab.MANY.sideMargin
                local reach = front + rec.required + Lab.MANY.judgeReach
                local others = {}
                for _, other in ipairs(all) do
                    if other ~= rec then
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
                        rec.episode = { t = t, gap = rec.gap, required = rec.required, worst = -margin }
                    elseif -margin > e.worst then
                        e.t, e.gap, e.required, e.worst = t, rec.gap, rec.required, -margin
                    end
                else
                    closeEpisode(rec)
                end
            else
                closeEpisode(rec)
            end
        end
        if t >= nextSample - 1e-9 then
            nextSample = nextSample + o.sampleEvery
            for i, rec in ipairs(all) do
                local s = rec:sample(t, rec.idx)
                s.gap, s.requiredGap, s.ahead = rec.gap, rec.required, rec.ahead
                if traffic then
                    s.level, s.cap, s.yieldTo = traffic:level(i), traffic:cap(i), traffic:yieldTo(i)
                    -- on the road network: its next junction's state and how far its front is before the stop line
                    s.junction, s.toLine = traffic:junction(i)
                end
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
            end
            if moving then stuckSince = nil else stuckSince = stuckSince or t end
            if stuckSince and t - stuckSince >= o.stuckTime and t > 1 then
                stuck = true
                break
            end
        end
        -- the mod: Traffic and the drivers (timed), then the physics
        for i, rec in ipairs(all) do
            local v = rec.v
            local st = states[i] or {}
            states[i] = st
            st.pose, st.trailer = v:pose(), v.trailerPose and v:trailerPose() or nil
        end
        local c0 = o.timing and Lab.clock()
        if o.beforeTraffic then o.beforeTraffic(frame, traffic) end
        if traffic then traffic:update(o.dt) end
        for i, rec in ipairs(all) do
            local cap = traffic and traffic:cap(i) or nil
            local h = rec.hold
            if t < rec.startDelay or (h and t >= h.from and t < h.to) then cap = 0 end
            states[i].speedCap = cap
            cmds[i] = rec.driver:update(o.dt, states[i])
        end
        if o.timing then
            modTime = modTime + (Lab.clock() - c0)
            timedFrames = timedFrames + 1
            if traffic then
                for i = 1, n do
                    if traffic:level(i) >= 1 then level1 = level1 + 1 end
                end
            end
        end
        for i, rec in ipairs(all) do
            if not rec.frozen then
                rec.v:step(o.dt, cmds[i])
                if rec.v.isJackknifed and rec.v:isJackknifed() then rec.frozen = true end
            end
        end
        t = t + o.dt
        frame = frame + 1
    end

    local failures, vehicles, minGapMargin, finished = {}, {}, nil, true
    for _, rec in ipairs(all) do closeEpisode(rec) end
    for _, f in ipairs(breachFailures) do table.insert(failures, f) end
    for _, f in ipairs(touchFailures) do table.insert(failures, f) end
    for i, rec in ipairs(all) do
        local metrics, own, done = rec:finish(rec.finishedAt or t, maxTime)
        metrics.minGapMargin = rec.minGapMargin
        if rec.minGapMargin then minGapMargin = math.min(minGapMargin or huge, rec.minGapMargin) end
        finished = finished and done
        for _, f in ipairs(own) do table.insert(failures, "vehicle " .. rec.name .. ": " .. f) end
        vehicles[i] = { name = rec.name, vehicle = rec.kind, dims = dimsOf(rec.v), course = rec.course,
                        finished = done, metrics = metrics, samples = rec.samples }
        if traffic and traffic.vehicles[i].passages then
            vehicles[i].junctions = Junctions.log(traffic.vehicles[i])
        end
    end
    local metrics = { minGapMargin = minGapMargin, breaches = breaches }
    if o.timing then
        metrics.modTime = { perFrame = timedFrames > 0 and modTime / timedFrames * 1000 or 0, frames = timedFrames,
                            level1 = timedFrames > 0 and level1 / timedFrames or 0,
                            checksPerFrame = timedFrames > 0 and traffic and (traffic.stats.checks - checks0)
                                    / timedFrames or 0 }
    end
    if stuck then table.insert(failures, string.format("stuck: no one moved for %.0f s (t=%.1f s)", o.stuckTime, t)) end
    return { finished = finished, passed = #failures == 0, failures = failures, time = t, vehicles = vehicles,
             stuck = stuck,
             metrics = metrics }
end

return Lab
