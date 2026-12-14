--[[
drive-lab - team.Beside (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The unloader beside its chopper, the pipe over its wagon (features/beside.feature; tests/test_beside.lua).

Once, before they set off: Beside.way works out the unloader's way, the chopper's course moved `lateral` m to the side
(the mod drives the chopper, its whole course is known), led in and out straight. Where the chopper's bend leaves the
unloader on the inside less than the radius it can drive, there is no such way: it says where.
  -> way = { sections (drive.Course), lateral, side, chopS, rigS (the chopper's course and the unloader's way, m, point
     by point), round = true (it goes round a corner with the chopper: team.Rows) }, or nil, { s, radius, needed }

Each frame: Beside:update(state) -> the most the chopper and the unloader may drive now (m/s). Constant work: both are
projected onto their ways near where they were (drive.Driver steers each one along its own way as ever).
  The unloader's place: the point of the wagon the pipe is aimed at (it moves back as the wagon fills: the game's
  autoAimTargetNode) stands `back` m behind where the pipe turns, along the way. Its speed is the chopper's, as its
  way is shorter or longer in a bend, plus gain x how far it is behind its place, at most what it can brake from to be
  there at the chopper's speed, at most catchUpSpeed. Ahead of its place it drives slower; it does not back up (yet).
  The chopper harvests only with the wagon in the pipe's reach. Like rule A: if the unloader brakes now, the chopper
  has to stand before the wagon is out of reach.
]]

local Course = require("drive.Course")
local RouteCourse = require("drive.RouteCourse")

local Beside = {}
Beside.__index = Beside

Beside.DEFAULTS = {
    lateral = 7,                -- m from middle to middle (agreed: features/chopper_escort.feature) ...
    sideGap = 1.5,              -- ... more where header and wagon would have less air than this between them
    back = 2,                   -- m its place is behind where the pipe turns
    reachMargin = 0.5,          -- m of the pipe's reach kept in hand
    angleMargin = math.rad(3),  -- and of its angle
    catchUpSpeed = 40 / 3.6,    -- m/s (agreed)
    gain = 0.5,                 -- 1/s
    braking = 1.0,              -- m/s^2 it plans to come down to the chopper's speed with
    reactionTime = 0.3,         -- s
    leadIn = 30, leadOut = 14,  -- m of its way straight before and after the chopper's course
    slowFill = 0.98,            -- from this full on the chopper slows down ... (agreed: features/unloader_handover)
    fullFill = 0.998,           -- ... and stands at this
    fullSpeed = 0.5,            -- m/s just before it is full
    window = 6,                 -- points searched each way from where it was
}

local sin, cos, sqrt, abs, max, min = math.sin, math.cos, math.sqrt, math.abs, math.max, math.min

--- how far from middle to middle
function Beside.lateralOf(chopper, rig, opts)
    local D = opts or Beside.DEFAULTS
    local half = max(chopper.headerWidth, chopper.bodyWidth) / 2 + max(rig.tractorWidth, rig.trailerWidth) / 2
    return max(D.lateral or Beside.DEFAULTS.lateral, half + (D.sideGap or Beside.DEFAULTS.sideGap))
end

--- opts: side ("left" / "right"), behind (m its way has to reach back further), any of DEFAULTS
function Beside.way(course, chopper, rig, opts)
    assert(#course.sections == 1 and not course.sections[1].reverse, "beside: the chopper's course is one way forwards")
    local D = setmetatable(opts or {}, { __index = Beside.DEFAULTS })
    local sec = course.sections[1]
    local pts = sec.points
    local lateral = Beside.lateralOf(chopper, rig, D)
    local a = D.side == "right" and -lateral or lateral
    local needed = RouteCourse.minRadius(rig)
    local out, chopS, rigS = {}, {}, {}
    local n, along = 0, 0
    local function add(x, z, s)
        if n > 0 then along = along + sqrt((x - out[n].x) ^ 2 + (z - out[n].z) ^ 2) end
        n = n + 1
        out[n], chopS[n], rigS[n] = { x = x, z = z }, s, along
    end
    --- beside the point p (facing +z the left is +x), `on` m further straight on
    local function beside(p, on)
        local fx, fz = sin(p.yaw), cos(p.yaw)
        add(p.x + fz * a + fx * on, p.z - fx * a + fz * on, p.s + on)
    end
    for d = D.leadIn + (D.behind or 0), 0.5, -0.5 do beside(pts[1], -d) end
    for _, p in ipairs(pts) do
        local r = p.curvature * a > 0 and 1 / abs(p.curvature) - lateral or math.huge
        if r < needed then return nil, { s = p.s, radius = r, needed = needed } end
        beside(p, 0)
    end
    for d = 0.5, D.leadOut, 0.5 do beside(pts[#pts], d) end
    return { sections = { { reverse = false, points = out } }, lateral = lateral, side = D.side or "left",
             chopS = chopS, rigS = rigS }
end

--- the chopper's course and the unloader's way: s on the one -> s on the other (m), and how many m of its way go to
--- one m of the chopper's there
local function rigAt(way, s, hint)
    local chopS, rigS = way.chopS, way.rigS
    local n = #chopS
    local i = max(1, min(n - 1, hint or 1))
    while i > 1 and chopS[i] > s do i = i - 1 end
    while i < n - 1 and chopS[i + 1] < s do i = i + 1 end
    local ds = chopS[i + 1] - chopS[i]
    -- (over a few metres: the points are 0.5 m apart)
    local lo, hi = max(1, i - 4), min(n, i + 5)
    local ratio = (rigS[hi] - rigS[lo]) / (chopS[hi] - chopS[lo])
    local u = ds > 1e-9 and (s - chopS[i]) / ds or 0
    return rigS[i] + (rigS[i + 1] - rigS[i]) * u, ratio, i
end

--- where the unloader's tractor has to be on its way (m) for the chopper at s, the wagon filled to `fill` (0..1)
function Beside.station(way, chopper, rig, s, fill, opts)
    local D = setmetatable(opts or {}, { __index = Beside.DEFAULTS })
    local at, ratio, hint = rigAt(way, s - chopper.pipe.behind - D.back, D.hint)
    return at + rig.hitchOffset + rig:loadDistance(fill), ratio, hint
end

--- does the chopper's pipe reach the point (x, z); margins kept in hand
function Beside.reaches(chopper, pose, x, z, margin, angleMargin)
    local P = chopper.pipe
    local fx, fz = sin(pose.yaw), cos(pose.yaw)
    local dx, dz = x - (pose.x - fx * P.behind), z - (pose.z - fz * P.behind)
    local d = sqrt(dx * dx + dz * dz)
    local ahead = dx * fx + dz * fz
    -- (the angle from straight back: cos = -ahead / d)
    return d <= P.reach - (margin or 0) and -ahead >= d * cos(P.maxAngle - (angleMargin or 0))
end

function Beside.new(chopper, rig, course, way, opts)
    local self = setmetatable({}, Beside)
    self.D = setmetatable(opts or {}, { __index = Beside.DEFAULTS })
    self.chopper, self.rig, self.way = chopper, rig, way
    self.chopperSec, self.rigSec = course.sections[1], (way.course or Course.new(way.sections)).sections[1]
    -- how far behind where the pipe turns the wagon may be at most, straight beside
    local reach = chopper.pipe.reach - self.D.reachMargin
    assert(reach > way.lateral, "beside: the pipe does not reach that far out")
    self.maxBack = sqrt(reach * reach - way.lateral * way.lateral)
    self.stationOpts = setmetatable({}, { __index = self.D })
    return self
end

--- the largest speed from which it stands within `room` m (reaction included), braking with d
function Beside.stopWithin(room, d, T)
    if room <= 0 then return 0 end
    return d * (-T + sqrt(T * T + 2 * room / d))
end

--- fill: 0..1. -> the chopper's and the unloader's speed (m/s); behind (m the unloader is behind its place, < 0
--- ahead of it), reached
function Beside:update(fill)
    local D, chopper, rig = self.D, self.chopper, self.rig
    local qc = Course.project(self.chopperSec, chopper.x, chopper.z, self.hintC, D.window)
    local qr = Course.project(self.rigSec, rig.x, rig.z, self.hintR, D.window)
    self.hintC, self.hintR = qc.index, qr.index
    local place, ratio
    place, ratio, self.stationOpts.hint = Beside.station(self.way, chopper, rig, qc.s, fill, self.stationOpts)
    local behind = place - qr.s
    local vc, vr = max(0, chopper.speed), abs(rig.speed)

    local x, z = rig:loadPoint(fill)
    local reached = Beside.reaches(chopper, chopper, x, z, D.reachMargin, D.angleMargin)
    if not reached and self.way.round then
        -- (in a bend its wagon is not straight behind it: on until the pipe reaches it)
        local ahead = (x - chopper.x) * sin(chopper.yaw) + (z - chopper.z) * cos(chopper.yaw) + chopper.pipe.behind
        behind = max(behind, -ahead - D.back)
    end
    local closing = behind > 0 and min(D.gain * behind, sqrt(2 * D.braking * behind)) or D.gain * behind
    local rigSpeed = max(0, min(D.catchUpSpeed, vc * ratio + closing))

    local chopperSpeed = 0
    if reached then
        local room = self.maxBack - D.back - behind / ratio + vr * vr / (2 * rig.deceleration) / ratio
        chopperSpeed = Beside.stopWithin(room, chopper.deceleration, D.reactionTime)
        if fill >= D.fullFill then
            chopperSpeed = 0
        elseif fill > D.slowFill then
            local u = (D.fullFill - fill) / (D.fullFill - D.slowFill)
            chopperSpeed = min(chopperSpeed, D.fullSpeed + (chopper.maxSpeed - D.fullSpeed) * u * u)
        end
    end
    self.behind, self.reached = behind, reached
    return chopperSpeed, rigSpeed, behind, reached
end

--- is the unloader done: the chopper at the end of its course, both standing
function Beside:isDone(chopperDriver)
    return chopperDriver:isFinished() and abs(self.chopper.speed) < 0.05 and abs(self.rig.speed) < 0.05
end

return Beside
