--[[
drive-lab - Driver
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Drives a course (drive.Course) as exactly as the vehicle allows. tests/test_driver.lua describes the behaviour.

Which point follows the course:
  forwards                 the vehicle's reference point (tractor: the middle of its rear axle; chopper: the middle
                           of its front axle)
  backwards with a trailer the trailer's axle (as a driver does it: he puts the trailer where it shall go)
  backwards without        the reference point
At the end of a section it stops; then it drives the next one (a cusp: the direction changes). One with goesOn = true, and
the next one the same way round: it drives on without a stop (a way that grew while it was on it: team.Trips).

Steering, in the direction of travel, per metre driven (so it behaves the same at any speed):
  curvature = curvature of the course a little ahead (steering lag) - gainLateral * lateral error
              - gainHeading * heading error
  (critically damped for gainHeading^2 = 4 gainLateral: it gets onto the course without overshooting). The heading error
  is against the course's heading where it is (Course.project's heading), not the piece between two points: on a bend
  that jumps at every point, and a vehicle that has hardly any steering left then drifts out, at each frame rate differently.
  (Backing a trailer still by the piece: the ways that back into a place, work.Around, are measured with that.)
  A section with `lead` (m) steers for the curvature so far ahead instead (the chopper's bend out of a row through the maize,
  team.Rows: 0, where it is).
Backwards with a trailer that is the curvature the trailer shall drive; the articulation that holds the trailer on it
(steady state, Driver.steadyArticulation) is what the tractor aims for, and the tractor steers so the
articulation goes there (gainArticulation per metre): it steers the trailer by the articulation. It aims at most at
the vehicle's joint limit less articulationMargin (Driver.aimLimit): its articulation follows the aim without
overshooting (measured 2026-12-08), the margin is for the lag of the steering.
Forwards with a trailer, once its articulation is within jointGuard of the aim (the joint's limit less
articulationMargin), it steers no tighter towards the limit than the turn that holds the trailer there (kJoint), or
than its course itself turns (a planned manoeuvre; strictJoint: not even then, on the road network it swings out
wide where a corner is too tight for it): getting back onto its course it never jackknifes.
Speed: its speed (backwards reverseSpeed, at most 10 km/h), on curves at most sqrt(lateralAcceleration / curvature)
for everything within its braking distance ahead, braking with `deceleration` to stand at the end of a section.

The vehicle given to new() only tells its geometry (kind, wheelbase, minTurningRadius, hitchOffset, drawbarLength,
maxArticulation: its joint's limit), as the game would.
update(dt, { pose = {x, z, yaw, speed}, trailer = {x, z, yaw}, speedCap }) -> { curvature, speed }.
speedCap (m/s, optional): the most it may drive now, from traffic.Traffic (rule A: the gap to whoever is ahead on its
way). Per frame only constant work: the speed for curves and the section's end comes from a profile worked out once
per section (Driver:profileOf), the projection onto the course searches only near where it was.
]]

local Course = require("drive.Course")

local Driver = {}
Driver.__index = Driver

Driver.DEFAULTS = {
    speed = 3.0,                -- m/s forwards
    reverseSpeed = 1.5,         -- m/s backwards (at most 10 km/h)
    lateralAcceleration = 1.5,  -- m/s^2 on curves
    deceleration = 1.0,         -- m/s^2 it plans to brake with
    gainLateral = 0.0625,       -- 1/m^2
    gainHeading = 0.5,          -- 1/m
    preview = 0.5,              -- s of the course ahead whose curvature it steers for (the steering lags)
    trailerGainLateral = 0.04,
    trailerGainHeading = 0.4,
    gainArticulation = 0.8,     -- 1/m
    articulationMargin = math.rad(5), -- backwards it aims at most this much below the vehicle's joint limit
    jointGuard = math.rad(8),   -- forwards: from this much below that aim on, no tighter towards the limit than kJoint
    strictJoint = false,        -- true: not even when its course turns tighter (on the road network: it swings out)
    endTolerance = 0.15,        -- m before the end of a section that counts as there
    stoppedSpeed = 0.05,        -- m/s
    creepSpeed = 0.3,           -- m/s, the slowest it drives on the way
    projectWindow = 4,          -- points searched each way from where it was (it moves less than one a frame)
}

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

--- the articulation the driver aims at most for backwards: the vehicle's joint limit (where it jackknifes) less
--- articulationMargin
function Driver.aimLimit(vehicle, margin)
    return (vehicle.maxArticulation or math.pi / 2) - (margin or Driver.DEFAULTS.articulationMargin)
end

--- the articulation (rad, > 0 the tractor turned left of the trailer) that holds a trailer on a circle of curvature c
--- (1/m, of its pivot's path; > 0 a left turn), its axles straight: L m from the hitch to its pivot, the hitch h m
--- behind the tractor's rear axle. Tractor and trailer turn round the same centre; the centre is R_t = 1/c from the
--- pivot square to the trailer, so R_h^2 = R_t^2 + L^2 from the hitch and R^2 = R_h^2 - h^2 from the tractor's rear
--- axle, square to the tractor: theta = atan(L / R_t) + atan(h / R) = atan(L c) + atan(h c / sqrt(1 + (L^2 - h^2) c^2)).
--- (In the tractor's curvature k = 1/R that is sin theta = k (L + h cos theta).) Forwards or backwards alike.
function Driver.steadyArticulation(c, L, h)
    return math.atan(L * c) + math.atan(h * c / math.sqrt(1 + (L * L - h * h) * c * c))
end

function Driver.new(vehicle, course, opts)
    local self = setmetatable({}, Driver)
    for k, v in pairs(Driver.DEFAULTS) do self[k] = v end
    for k, v in pairs(opts or {}) do self[k] = v end
    self.reverseSpeed = math.min(self.reverseSpeed, 10 / 3.6)
    self.kind = vehicle.kind
    self.wheelbase = vehicle.wheelbase
    self.minTurningRadius = vehicle.minTurningRadius
    self.hitchOffset = vehicle.hitchOffset
    self.drawbarLength = vehicle.drawbarLength
    self.aimArticulation = rawget(self, "aimArticulation") or Driver.aimLimit(vehicle, self.articulationMargin)
    if vehicle.kind == "rig" and self.drawbarLength then
        -- the tractor's curvature whose steady turn holds the trailer at aimArticulation: sin a = k (L + h cos a)
        local a, L, h = self.aimArticulation, self.drawbarLength, self.hitchOffset or 0
        self.kJoint = math.sin(a) / (L + h * math.cos(a))
    end
    self.course = course
    self.index = 1
    self.hint = 1            -- where on the section it is: from its start on (a way may come back over itself)
    self.arrived = false
    return self
end

--- a new course (the next leg of a tour): driven from its start, as a new driver would. The profiles of its sections
--- worked out beforehand (prepareProfiles) are kept, the old course's are let go.
function Driver:setCourse(course)
    self.course = course
    self.index, self.hint, self.arrived, self.projected = 1, 1, false, false
    local old = self.profiles
    self.profiles = nil
    if old then
        for _, sec in ipairs(course.sections) do
            if old[sec] then
                self.profiles = self.profiles or {}
                self.profiles[sec] = old[sec]
            end
        end
    end
end

--- its course has changed ahead of it (longer, or another way on): it drives on where it is. What it has driven and
--- the section it is on up to there are the same (team.RowTeam: ways that grow row by row).
function Driver:extend(course)
    -- (the profiles of the sections that stay are kept)
    local old = self.profiles
    self.course, self.profiles = course, nil
    if old then
        self.profiles = {}
        for i = self.index, #course.sections do self.profiles[course.sections[i] ] = old[course.sections[i] ] end
    end
    if self.index <= #course.sections then
        self.arrived = false
        -- (cut off where it stands: not beyond its end)
        if self.hint then self.hint = math.min(self.hint, #course.sections[self.index].points) end
    end
end

--- the profiles of a course it will drive, worked out beforehand (a planner in time slices: tick() once per point,
--- it may yield there), so the frame that starts the course does not. from, to: only its sections from that one on, up to
--- that one
function Driver:prepareProfiles(course, tick, from, to)
    for i = from or 1, math.min(to or math.huge, #course.sections) do
        local sec = course.sections[i]
        self:profileOf(sec, sec.reverse and self.reverseSpeed or self.speed, tick)
    end
end

function Driver:isFinished()
    return self.index > #self.course.sections
end

--- it is done where it stands (an unloader beside its chopper: when the chopper is at its end)
function Driver:finish()
    -- (as after the end of a section: a way that goes on from here is driven from its start, not from where it was on the
    -- old one; it drove in circles once, trapped on a part of its new way that comes back beside it)
    self.index, self.hint, self.arrived, self.projected = #self.course.sections + 1, 1, false, false
end

function Driver:sectionIndex()
    return self.index
end

local STOP = { curvature = 0, speed = 0 }

--- the section's speed profile for vMax (worked out once): squared, at each point the speed it may have there for
--- every curve from there on, braked in time with `deceleration`:
--- profile[k] = min(vMax^2, lateralAcceleration / |curvature_k|, profile[k + 1] + 2 deceleration (s_k+1 - s_k))
function Driver:profileOf(sec, vMax, tick)
    self.profiles = self.profiles or {}
    local byV = self.profiles[sec]
    if byV == nil then
        byV = {}
        self.profiles[sec] = byV
    end
    local prof = byV[vMax]
    if prof then
        return prof
    end
    prof = {}
    local pts = sec.points
    local nextV2, nextS = math.huge, nil
    for k = #pts, 1, -1 do
        local p = pts[k]
        local v2 = vMax * vMax
        local c = math.abs(p.curvature)
        if c > 1e-6 then v2 = math.min(v2, self.lateralAcceleration / c) end
        if nextS then v2 = math.min(v2, nextV2 + 2 * self.deceleration * (nextS - p.s)) end
        prof[k] = v2
        nextV2, nextS = v2, p.s
        if tick then tick() end
    end
    byV[vMax] = prof
    return prof
end

--- the section it goes on to from this one without a stop, or nil
function Driver:goesOnTo(sec)
    local nxt = sec.goesOn and self.course.sections[self.index + 1]
    return nxt and nxt.reverse == sec.reverse and nxt or nil
end

--- the speed it may drive at s on the section: curves ahead braked for in time (the profile), the end of the section
function Driver:speedAt(sec, s, vMax, hint)
    local pts = sec.points
    local prof = self:profileOf(sec, vMax)
    -- the first point at or after s (from the hint: the segment it is on)
    local lo, hi = 1, #pts
    if hint and pts[hint] and pts[hint].s <= s and (pts[hint + 1] == nil or pts[hint + 1].s >= s) then
        lo, hi = hint, hint
        if pts[hint].s < s then lo = pts[hint + 1] and hint + 1 or nil end
    elseif pts[hi].s < s then
        lo = nil
    else
        while hi - lo > 1 do
            local mid = math.floor((lo + hi) / 2)
            if pts[mid].s < s then lo = mid else hi = mid end
        end
        if pts[lo].s < s then lo = hi end
    end
    local v = vMax
    if lo then
        v = math.min(v, math.sqrt(prof[lo] + 2 * self.deceleration * (pts[lo].s - s)))
    end
    local nxt = self:goesOnTo(sec)
    if nxt then
        return math.max(self.creepSpeed, math.min(v, math.sqrt(self:profileOf(nxt, vMax)[1] + 2 * self.deceleration * (sec.length - s))))
    end
    local remaining = math.max(0, sec.length - s - self.endTolerance)
    v = math.min(v, math.sqrt(2 * self.deceleration * remaining))
    return math.max(v, remaining > 0.5 and self.creepSpeed or 0)
end

--- curvature in the direction of travel to get the point onto the course, its heading `heading` there
function Driver:steerPoint(sec, q, travelYaw, speed, gainLateral, gainHeading, heading)
    local ahead = q.s + (sec.lead or math.max(0.5, math.abs(speed) * self.preview))
    local kff = Course.curvatureAt(sec, ahead)
    local eHeading = normalise(travelYaw - heading)
    return kff - gainLateral * q.lateral - gainHeading * math.sin(eHeading)
end

function Driver:update(dt, state)
    local sec = self.course.sections[self.index]
    if sec == nil then
        return STOP
    end
    local pose, trailer = state.pose, state.trailer
    local backing = sec.reverse
    local withTrailer = backing and trailer ~= nil and self.kind == "rig"
    local ref = withTrailer and trailer or pose
    -- (the first time on a section it searches round its start, then only near where it was)
    local q = Course.project(sec, ref.x, ref.z, self.hint, self.projected and self.projectWindow or nil)
    self.hint, self.projected = q.index, true
    self.s = q.s                -- (where it is on its section, for whoever coordinates it: team.RowTeam)
    local speedNow = math.abs(pose.speed or 0)

    if q.s >= sec.length - self.endTolerance and self:goesOnTo(sec) then
        self.index, self.hint, self.arrived, self.projected = self.index + 1, 1, false, false
        return self:update(dt, state)
    end
    -- at the end of the section: stand, then the next one
    if q.s >= sec.length - self.endTolerance or self.arrived then
        self.arrived = true
        if speedNow <= self.stoppedSpeed then
            self.index, self.hint, self.arrived, self.projected = self.index + 1, 1, false, false
        end
        return STOP
    end

    local vMax = backing and self.reverseSpeed or self.speed
    local v = self:speedAt(sec, q.s, vMax, q.index)
    if state.speedCap then
        -- Traffic's cap (rule A): it drives no faster (the vehicle brakes towards it, at most with its deceleration)
        v = math.min(v, math.max(0, state.speedCap))
    end
    local kMax = 1 / self.minTurningRadius

    if withTrailer then
        -- the trailer travels backwards: its direction of travel is its heading turned round
        local trailerYaw = trailer.yaw or math.atan2(trailer.dirX, trailer.dirZ)
        local travelYaw = normalise(trailerYaw + math.pi)
        local c = self:steerPoint(sec, q, travelYaw, v, self.trailerGainLateral, self.trailerGainHeading, q.yaw)
        local h, L = self.hitchOffset, self.drawbarLength
        -- (c is in the trailer's direction of travel, backwards: the other way round to its heading)
        local aim = clamp(-Driver.steadyArticulation(c, L, h), -self.aimArticulation, self.aimArticulation)
        local yaw = pose.yaw or math.atan2(pose.dirX, pose.dirZ)
        local theta = normalise(yaw - trailerYaw)
        local k = (self.gainArticulation * (theta - aim) + math.sin(theta) / L) / (1 + h * math.cos(theta) / L)
        if math.abs(theta - aim) > math.rad(15) then
            v = math.min(v, 0.6)            -- crooked: slowly until the trailer is where it shall be
        end
        return { curvature = clamp(k, -kMax, kMax), speed = -v }
    end

    local yaw = pose.yaw or math.atan2(pose.dirX, pose.dirZ)
    local travelYaw = backing and normalise(yaw + math.pi) or yaw
    local c = self:steerPoint(sec, q, travelYaw, v, self.gainLateral, self.gainHeading, q.heading or q.yaw)
    -- backwards the vehicle's curvature is the other way round to the one in its direction of travel
    local k = backing and -c or c
    if not backing and self.kJoint and trailer and self.kind == "rig" then
        -- forwards with a trailer near its joint's limit: no tighter towards it than the steady turn at aimArticulation
        -- (lesson 4: a course that starts beside it, a corner cut where it stood, made it steer at full lock and
        -- jackknife; further from the limit a tight wave may turn tighter for a moment)
        -- (a course that itself turns tighter, a planned manoeuvre, is followed: the limit is then its own curvature)
        local theta = normalise(yaw - (trailer.yaw or math.atan2(trailer.dirX, trailer.dirZ)))
        if math.abs(theta) >= self.aimArticulation - self.jointGuard and k * theta > 0 then
            local lim = self.kJoint
            if not self.strictJoint then
                lim = math.max(lim, 1.1 * math.abs(Course.curvatureAt(sec, q.s + math.max(0.5, math.abs(v) * self.preview))))
            end
            k = clamp(k, -lim, lim)
        end
    end
    return { curvature = clamp(k, -kMax, kMax), speed = backing and -v or v }
end

return Driver
