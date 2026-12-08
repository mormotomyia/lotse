--[[
drive-lab - Lab
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One run of a challenge: the vehicle drives the course, the run is recorded and measured against the challenge's
limits. tests/test_lab.lua describes it.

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
    local samples, worst, worstArt = {}, {}, 0
    local hints = {}        -- where on each section it was: a way may come back over itself
    local obstacles = Obstacles.new(challenge.obstacles or {})
    local minClearance = math.huge
    local t, nextSample, nextPreview = 0, 0, 0
    local cmd = { curvature = 0, speed = 0 }
    while true do
        local idx = driver:sectionIndex()
        local sec = course.sections[idx]
        if sec then
            local p = refPoint(v, sec)
            local q = Course.project(sec, p.x, p.z, hints[idx] or 1)
            hints[idx] = q.index
            if q.s > 1 and q.s < sec.length - 0.5 then
                worst[idx] = math.max(worst[idx] or 0, math.abs(q.lateral))
            end
        end
        if obstacles.grid then
            minClearance = math.min(minClearance, obstacles:clearance(v:outline()))
        end
        local art = v.articulation and math.abs(v:articulation()) or 0
        worstArt = math.max(worstArt, art)
        if t >= nextSample - 1e-9 then
            nextSample = nextSample + o.sampleEvery
            local s = { t = t, x = v.x, z = v.z, yaw = v.yaw, speed = v.speed, section = idx,
                        curvature = v:curvature(), steering = v.steering }
            if v.trailerPose then
                local tr = v:trailerPose()
                s.tx, s.tz, s.tyaw, s.articulation = tr.x, tr.z, tr.yaw, math.deg(v:articulation())
                s.axles = v:axleAngles()
            end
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

    -- the end: the point that should be at the course's end, and its heading
    local last = course.sections[#course.sections]
    local e = last.points[#last.points]
    local p = refPoint(v, last)
    local yaw = p.yaw or math.atan2(p.dirX, p.dirZ)
    local travel = last.reverse and normalise(yaw + math.pi) or yaw
    local metrics = {
        time = t,
        sections = {},
        worstArticulation = math.deg(worstArt),
        jackknifed = v.isJackknifed and v:isJackknifed() or false,
        endPosition = math.sqrt((p.x - e.x) ^ 2 + (p.z - e.z) ^ 2),
        endHeading = math.abs(math.deg(normalise(travel - e.yaw))),
        minClearance = minClearance < math.huge and minClearance or nil,
    }
    for i, sec in ipairs(course.sections) do
        metrics.sections[i] = { reverse = sec.reverse, length = sec.length, worstLateral = worst[i] or 0 }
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
    local finished = driver:isFinished()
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
    return { finished = finished, passed = #failures == 0, failures = failures, metrics = metrics, samples = samples,
             course = course, vehicle = kind, dims = dimsOf(v) }
end

return Lab
