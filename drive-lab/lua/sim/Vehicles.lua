--[[
drive-lab - Vehicles (simulation: physics only)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The vehicles of the drive lab. tests/test_vehicles.lua describes them. Conventions: yaw = atan2(dirX, dirZ), facing +z
the left is +x, yaw grows turning left. A command is { curvature (1/m, > 0 left, of the reference point's path),
speed (m/s, < 0 reverse) }; the vehicle steers towards that curvature at most steeringRate (rad/s of steering angle)
and accelerates / brakes at most acceleration / deceleration.

Rig: a tractor (kinematic bicycle; reference: the middle of its rear axle, which moves along its heading) pulling a
trailer. The hitch is hitchOffset m behind the rear axle. A trailer is data (Vehicles.TRAILERS, or a table; the user
decided 2026-12-08: general, any wagon only other numbers; features/trailers.feature):
  axles     { { distance (m behind the hitch), steerScale (0: fixed), rotMax (rad) }, ... }
  steering  the game's forced steering (Attachable): { startSpeed, endSpeed (km/h), backwards, rate (rad/s) }; the
            axle angle A follows articulation x clamp(1 - (v - startSpeed) / (endSpeed - startSpeed), 0, 1) at most
            `rate`; reversing it goes to 0 unless `backwards`; below 0.25 km/h it stays. Wheel i turns
            clamp(A x steerScale_i, -rotMax_i, rotMax_i) (WheelPhysics.updateSteeringAngle).
  length    m from the hitch to its rear end (or front / rear round its pivot), width
  drawbar   { length (m from the hitch to the body's front), width }: a narrow part of its own (the user, 2026-12-08)
The trailer turns so that its tyres' side slip balances about the hitch (equal tyres, no inertia): moved by the
hitch u along and v across itself, it turns sum(d_i (v - u tan delta_i)) / sum(d_i^2). One fixed axle: the tractrix.
Its pivot, the point that does not slip sideways with the axles straight, is sum(d_i^2) / sum(d_i) behind the hitch
(drawbarLength): trailerPose() is there. articulation = tractor yaw - trailer yaw; beyond maxArticulation the rig
counts as jackknifed (latched).

Chopper: a forage harvester steered by its rear wheels. Reference: the middle of its front axle, which is not steered
and moves along its heading; the rear swings out. The header is ahead of the front axle.

A vehicle put somewhere (place(pose)) is as a new one there, only without making it again; outline(into) writes into
the boxes of an outline from before. plan.Planner tries thousands of states with one vehicle so.
]]

local Vehicles = {}

local sin, cos, tan, abs, ceil, max = math.sin, math.cos, math.tan, math.abs, math.ceil, math.max

local function normalise(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a <= -math.pi do a = a + 2 * math.pi end
    return a
end
Vehicles.normalise = normalise

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

--- the common driving part: speed, steering angle, and the reference point moving on an arc
local Base = {}
Base.__index = Base

function Base:init(pose, params, defaults)
    for k, v in pairs(defaults) do self[k] = v end
    for k, v in pairs(params or {}) do self[k] = v end
    self.maxSteering = math.atan(self.wheelbase / self.minTurningRadius)
    Base.place(self, pose)
end

--- puts it there, wheels straight, nothing driven yet: { x, z, yaw, speed }
function Base:place(pose)
    self.x, self.z, self.yaw = pose.x, pose.z, pose.yaw or 0
    self.speed = pose.speed or 0
    self.steering = 0
    self.distance = 0
end

--- curvature of the reference point's path now (1/m, > 0 left)
function Base:curvature()
    return math.tan(self.steering) / self.wheelbase
end

function Base:pose()
    return { x = self.x, z = self.z, yaw = self.yaw, dirX = math.sin(self.yaw), dirZ = math.cos(self.yaw),
             speed = self.speed }
end

function Base:move(dt, cmd)
    local target = clamp(cmd.speed or 0, -self.maxReverseSpeed, self.maxSpeed)
    local accelerating = self.speed * target >= 0 and math.abs(target) > math.abs(self.speed)
    local limit = (accelerating and self.acceleration or self.deceleration) * dt
    self.speed = self.speed + clamp(target - self.speed, -limit, limit)
    local wanted = clamp(math.atan(self.wheelbase * (cmd.curvature or 0)), -self.maxSteering, self.maxSteering)
    local change = self.steeringRate * dt
    self.steering = self.steering + clamp(wanted - self.steering, -change, change)
    local s = self.speed * dt
    local k = self:curvature()
    local x0, z0, yaw0 = self.x, self.z, self.yaw
    if math.abs(k) < 1e-9 then
        self.x, self.z = x0 + math.sin(yaw0) * s, z0 + math.cos(yaw0) * s
    else
        local yaw1 = yaw0 + k * s
        self.x = x0 + (math.cos(yaw0) - math.cos(yaw1)) / k
        self.z = z0 + (math.sin(yaw1) - math.sin(yaw0)) / k
        self.yaw = normalise(yaw1)
    end
    self.distance = self.distance + math.abs(s)
    return x0, z0, yaw0, k
end

local function box(x, z, yaw, front, rear, width, into)
    if into == nil then return { x = x, z = z, yaw = yaw, front = front, rear = rear, width = width } end
    into.x, into.z, into.yaw, into.front, into.rear, into.width = x, z, yaw, front, rear, width
    return into
end

---------------------------------------------------------------------------------------------------------------------
-- the tractor with its trailer
---------------------------------------------------------------------------------------------------------------------

local Rig = setmetatable({}, { __index = Base })
Rig.__index = Rig

Vehicles.RIG = {
    wheelbase = 3.0,            -- m
    minTurningRadius = 6.0,     -- m, of the rear axle's middle at full lock
    steeringRate = 0.8,         -- rad/s of steering angle
    maxSpeed = 11,              -- m/s
    maxReverseSpeed = 10 / 3.6, -- m/s
    acceleration = 1.5,         -- m/s^2
    deceleration = 3.0,         -- m/s^2
    hitchOffset = 1.5,          -- m behind the rear axle
    tractor = "simple",         -- Vehicles.TRACTORS, or a table like one of them (a real vehicle's numbers)
    trailer = "simple",         -- Vehicles.TRAILERS
    maxArticulation = math.rad(60),
    tractorFront = 4, tractorRear = 2, tractorWidth = 3,         -- m round the rear axle's middle
    frontTrack = 1.8, rearTrack = 2.0, frontTyreRadius = 0.6, frontTyreWidth = 0.45,
    rearTyreRadius = 0.9, rearTyreWidth = 0.6,
}

--- a tractor's steering rate: the game turns the inner front wheel at rotSpeed up to rotMax; the lab steers the
--- bicycle angle atan(wheelbase / radius) at full lock, in the same time
local function steeringRate(wheelbase, radius, rotMax, rotSpeed)
    return math.rad(rotSpeed) * math.atan(wheelbase / radius) / math.rad(rotMax)
end

--- the user's tractors (decided by the user 2026-12-08), from the game's files (read 2026-12-08): wheelbase from the
--- wheels' i3d nodes; radius = wheelbase / tan(rotMax) + front half track (Wheels: at the rear axle's middle); the
--- trailerLow joint behind the rear axle (the Cargos couples there); its lowerRotLimit's yaw (middle value) the
--- articulation limit; <size> round the rear axle; the default tyres
Vehicles.TRACTORS = {
    simple = {},
    -- data/vehicles/fendt/vario1000/vario1000.xml, 1050 Vario: <ackermannSteering rotSpeed="40" rotMax="32"/>,
    -- trailerAttacherJointBackLow z -2.215 (rear axle z -1.366), lowerRotLimit="25 50 50", size 2.9 x 5.6 +0.15,
    -- maxForwardSpeed 63; tyres 650/65R38, 750/75R46
    fendt1050 = { wheelbase = 3.310, minTurningRadius = 6.10, steeringRate = steeringRate(3.310, 6.10, 32, 40),
                  maxSpeed = 63 / 3.6, hitchOffset = 0.849, maxArticulation = math.rad(50),
                  tractorFront = 4.32, tractorRear = 1.28, tractorWidth = 2.9,
                  frontTrack = 1.602, rearTrack = 1.970, frontTyreRadius = 0.9377, frontTyreWidth = 0.65,
                  rearTyreRadius = 1.1799, rearTyreWidth = 0.75 },
    -- data/vehicles/fendt/vario900/vario900.xml, 930 Vario: rotMax 37, trailerLow z -2.373 (rear axle z -1.559),
    -- lowerRotLimit="25 50 50", size 2.75 x 5.2 -0.1, 63 km/h; tyres 650/65R34, 710/75R42
    fendt930 = { wheelbase = 3.162, minTurningRadius = 5.03, steeringRate = steeringRate(3.162, 5.03, 37, 40),
                 maxSpeed = 63 / 3.6, hitchOffset = 0.814, maxArticulation = math.rad(50),
                 tractorFront = 4.06, tractorRear = 1.14, tractorWidth = 2.75,
                 frontTrack = 1.658, rearTrack = 1.926, frontTyreRadius = 0.8829, frontTyreWidth = 0.65,
                 rearTyreRadius = 1.1075, rearTyreWidth = 0.71 },
    -- FS25_claasTractorPack xmls/axion900SE.xml, AXION 960 SE: rotMax 40, trailerLow z -2.174 (rear axle z -1.429),
    -- lowerRotLimit="25 45 50", size 2.8 x 5.5 +0.1, 73 km/h; tyres 650/65R34, 750/75R46
    axion960 = { wheelbase = 3.164, minTurningRadius = 4.57, steeringRate = steeringRate(3.164, 4.57, 40, 40),
                 maxSpeed = 73 / 3.6, hitchOffset = 0.745, maxArticulation = math.rad(45),
                 tractorFront = 4.28, tractorRear = 1.22, tractorWidth = 2.8,
                 frontTrack = 1.602, rearTrack = 1.971, frontTyreRadius = 0.8829, frontTyreWidth = 0.65,
                 rearTyreRadius = 1.1799, rearTyreWidth = 0.75 },
}

local GAME_STEERING = { startSpeed = 10, endSpeed = 30, backwards = false, rate = math.rad(60) }  -- the game's defaults

Vehicles.TRAILERS = {
    -- the one-axle trailer the lab started with
    simple = { axles = { { distance = 6.0 } }, front = 4.5, rear = 5.5, width = 3 },
    -- Claas Cargos 750 (FS25_claasFlieglTrailerPack, cargos/cargos750.xml; the user drives it): a fixed front axle,
    -- the rear axle counter-steered; <steeringAxle scale="-0.7" rotMax="15"/>,
    -- <steeringAxleAngleScale startSpeed="0" endSpeed="90" backwards="false"/>; hitch z +4.105, wheels z -2.101 and
    -- -3.629, size 10.2 x 2.75 (z +4.1 .. -6.1)
    cargos750 = {
        axles = { { distance = 6.206 }, { distance = 7.734, steerScale = -0.7, rotMax = math.rad(15) } },
        steering = { startSpeed = 0, endSpeed = 90, backwards = false },
        length = 10.205, width = 2.75, track = 2.1, tyreRadius = 0.7038, tyreWidth = 0.71,
        -- cargos750.i3d: the drawbar's hinge z 2.016 (2.09 m behind the eye), the body's front (unloadingCol)
        -- z 2.29: 1.8 m behind the hitch; the drawbar's width is not in the files: an A-frame about 0.6 m
        drawbar = { length = 1.8, width = 0.6 },
        -- cargos750.xml, fillUnit: capacity 44500; autoAimTargetNode startZ 2.2, endZ -5.15, startPercentage 25:
        -- where the game aims a chopper's pipe (hitch z +4.105)
        load = { first = 1.905, last = 9.255, startFill = 0.25, capacity = 44500 },
        -- cargos750.xml dischargeNode: emptySpeed 3178 l/s (empty in 14 s), <info width="2.5"/> (the game halves it each side:
        -- a line 2.5 m wide), at the very rear (cargos750.i3d dischargeNode01 z -6.05)
        drop = { rate = 3178, width = 2.5 },
    },
    -- Claas Cargos 760 (cargos/cargos760.xml): 3 axles, front steered with the turn (scale 0.2, 20 deg), middle
    -- fixed, rear against it (-0.7, 15 deg); hitch z +5.251, wheels z -0.554, -2.101, -3.629, size 11.5 x 2.75
    -- (z +5.35 .. -6.15)
    cargos760 = {
        axles = { { distance = 5.805, steerScale = 0.2, rotMax = math.rad(20) }, { distance = 7.352 },
                  { distance = 8.880, steerScale = -0.7, rotMax = math.rad(15) } },
        steering = { startSpeed = 0, endSpeed = 90, backwards = false },
        length = 11.401, width = 2.75, track = 2.1, tyreRadius = 0.7038, tyreWidth = 0.71,
        -- cargos760.i3d: drawbar hinge z 3.162 (2.09 m behind the eye), the body's front z 3.44: 1.81 m behind
        drawbar = { length = 1.81, width = 0.6 },
        -- cargos760.xml: capacity 51000; startZ 3.3, endZ -5.2 (hitch z +5.251)
        load = { first = 1.951, last = 10.451, startFill = 0.25, capacity = 51000 },
        -- cargos760.xml dischargeNode: emptySpeed 3642 l/s (empty in 14 s), <info width="2.5"/>
        drop = { rate = 3642, width = 2.5 },
    },
}

--- the wagon's box the crop falls into, m behind the hitch: on the Cargos 750 1.17 to 9.99, 0.735 m beyond where the pipe
--- is aimed at each end (its exactFillRootNode; taken for the others too)
local function withBox(load)
    load.box = load.box or { first = load.first - 0.735, last = load.last + 0.735, width = 2.3 }
    return load
end

--- a trailer's data with everything worked out: axles, steering rules, its pivot and its box round the pivot
function Vehicles.trailer(spec)
    local t = type(spec) == "string" and assert(Vehicles.TRAILERS[spec], "no trailer " .. spec) or spec
    local axles, sd, sd2 = {}, 0, 0
    for i, a in ipairs(t.axles) do
        axles[i] = { distance = a.distance, steerScale = a.steerScale or 0, rotMax = a.rotMax or 0 }
        sd, sd2 = sd + a.distance, sd2 + a.distance * a.distance
    end
    local steering = {}
    for k, v in pairs(GAME_STEERING) do steering[k] = v end
    for k, v in pairs(t.steering or {}) do steering[k] = v end
    local pivot = sd2 / sd
    local bar = t.drawbar and t.drawbar.length or (t.front and pivot - t.front) or 1.5
    local front = t.front or (pivot - bar)
    local rear = t.rear or (t.length and t.length - pivot) or 2
    return { axles = axles, steering = steering, pivot = pivot, front = front, rear = rear, width = t.width or 3,
             towbarLength = bar, towbarWidth = t.drawbar and t.drawbar.width or 0.4,
             -- where the pipe is aimed at, m behind the hitch: `first` until it is startFill full, at `last` when full
             load = withBox(t.load or { first = bar + 1, last = pivot + rear - 1, startFill = 0.25, capacity = 40000 }),
             -- where it tips at its rear (a bunker silo, team.Bunker): l/s, m wide; the game's defaults (Dischargeable.lua:86,
             -- 91): its capacity a second, 1 m
             drop = t.drop or { rate = t.load and t.load.capacity or 40000, width = 1 },
             track = t.track or 2.4, tyreRadius = t.tyreRadius or 0.6, tyreWidth = t.tyreWidth or 0.5,
             name = type(spec) == "string" and spec or t.name }
end

--- pose = { x, z, yaw, speed, articulation (rad, default 0) }
function Vehicles.rig(pose, params)
    local self = setmetatable({}, Rig)
    local defaults = {}
    for k, v in pairs(Vehicles.RIG) do defaults[k] = v end
    local tractor = (params and params.tractor) or Vehicles.RIG.tractor
    local data = type(tractor) == "table" and tractor or assert(Vehicles.TRACTORS[tractor], "no tractor " .. tostring(tractor))
    for k, v in pairs(data) do defaults[k] = v end
    local own = {}
    for k, v in pairs(params or {}) do own[k] = v end
    own.trailer = own.trailer or Vehicles.RIG.trailer     -- (nil from a caller: the default)
    own.tractor = tractor
    self:init(pose, own, defaults)
    self.kind = "rig"
    local t = Vehicles.trailer(self.trailer)
    self.trailerSpec = t
    self.drawbarLength = t.pivot
    self.trailerFront, self.trailerRear, self.trailerWidth = t.front, t.rear, t.width
    self.trailerTrack, self.trailerTyreRadius, self.trailerTyreWidth = t.track, t.tyreRadius, t.tyreWidth
    self.towbarLength, self.towbarWidth = t.towbarLength, t.towbarWidth
    self:place(pose)
    return self
end

--- pose = { x, z, yaw, speed, articulation, axleAngle }
function Rig:place(pose)
    Base.place(self, pose)
    self.axleAngle = pose.axleAngle or 0        -- A: the forced steering's angle (before each wheel's scale)
    self.trailerYaw = self.yaw - (pose.articulation or 0)
    local hx, hz = self:hitch()
    self.tx = hx - math.sin(self.trailerYaw) * self.drawbarLength
    self.tz = hz - math.cos(self.trailerYaw) * self.drawbarLength
    self.jackknifed = false
end

function Rig:hitch(x, z, yaw)
    x, z, yaw = x or self.x, z or self.z, yaw or self.yaw
    return x - math.sin(yaw) * self.hitchOffset, z - math.cos(yaw) * self.hitchOffset
end

--- an axle's distance and tan(wheel angle), the forced steering at angle A; none: one that does nothing
local function axle(a, A)
    if a == nil then return 0, 0 end
    return a.distance, a.steerScale == 0 and 0 or tan(clamp(A * a.steerScale, -a.rotMax, a.rotMax))
end

function Rig:step(dt, cmd)
    self:steerAxles(dt)                         -- from the articulation as it is (tractor and trailer in step)
    local x0, z0, yaw0, k = self:move(dt, cmd)
    local t, A = self.trailerSpec, self.axleAngle
    local axles, pivot, h = t.axles, t.pivot, self.hitchOffset
    local na, sd2 = #axles, 0
    for j = 1, na do sd2 = sd2 + axles[j].distance * axles[j].distance end
    local d1, t1 = axle(axles[1], A)
    local d2, t2 = axle(axles[2], A)
    local d3, t3 = axle(axles[3], A)
    -- the trailer follows the hitch along the tractor's arc in small steps: it turns so that its tyres' side slip
    -- balances about the hitch (this loop is most of what a plan costs: each sine is worked out once, the first three
    -- axles are locals)
    local s = self.speed * dt
    local n = max(1, ceil(abs(s) / 0.01))
    local straight = abs(k) < 1e-9
    local s0, c0 = sin(yaw0), cos(yaw0)
    local hx0, hz0 = x0 - s0 * h, z0 - c0 * h   -- the hitch
    local ty = self.trailerYaw
    local fx, fz = sin(ty), cos(ty)
    for i = 1, n do
        local si = s * i / n
        local px, pz, sy, cy
        if straight then
            px, pz = x0 + s0 * si, z0 + c0 * si
            if k == 0 then sy, cy = s0, c0 else sy, cy = sin(yaw0 + k * si), cos(yaw0 + k * si) end
        else
            local yaw = yaw0 + k * si
            sy, cy = sin(yaw), cos(yaw)
            px, pz = x0 + (c0 - cy) / k, z0 + (sy - s0) / k
        end
        local hx, hz = px - sy * h, pz - cy * h
        local dx, dz = hx - hx0, hz - hz0
        local u = dx * fx + dz * fz                 -- along the trailer
        local v = dx * fz - dz * fx                 -- across it, to its left (facing +z the left is +x)
        local turn = d1 * (v - u * t1) + d2 * (v - u * t2) + d3 * (v - u * t3)
        for j = 4, na do
            local d, tanj = axle(axles[j], A)
            turn = turn + d * (v - u * tanj)
        end
        ty = ty + turn / sd2
        fx, fz = sin(ty), cos(ty)
        hx0, hz0 = hx, hz
    end
    self.tx, self.tz = hx0 - fx * pivot, hz0 - fz * pivot
    self.trailerYaw = normalise(ty)
    if abs(self:articulation()) > self.maxArticulation then
        self.jackknifed = true
    end
end

--- the forced steering (as the game's Attachable): A towards articulation x speed factor at most `rate`
function Rig:steerAxles(dt)
    local st = self.trailerSpec.steering
    local kmh = math.abs(self.speed) * 3.6
    if kmh <= 0.25 then return end              -- standing: the axles stay as they are
    kmh = self.assumedSpeed or kmh              -- (planning and previews: the speed it will really drive at)
    local target = 0
    if self.speed >= 0 or st.backwards then
        local factor = 1
        if st.endSpeed ~= st.startSpeed then
            factor = clamp(1 - (kmh - st.startSpeed) / (st.endSpeed - st.startSpeed), 0, 1)
        end
        target = self:articulation() * factor
    end
    local change = st.rate * dt
    self.axleAngle = self.axleAngle + clamp(target - self.axleAngle, -change, change)
end

--- each axle's wheel angle (rad, > 0 turned to the left of the trailer), front to rear as in the trailer's data
function Rig:axleAngles()
    local out = {}
    for i, a in ipairs(self.trailerSpec.axles) do
        out[i] = a.steerScale == 0 and 0 or clamp(self.axleAngle * a.steerScale, -a.rotMax, a.rotMax)
    end
    return out
end

function Rig:articulation()
    return normalise(self.yaw - self.trailerYaw)
end

function Rig:isJackknifed()
    return self.jackknifed
end

--- the trailer's axle
function Rig:trailerPose()
    return { x = self.tx, z = self.tz, yaw = self.trailerYaw, dirX = math.sin(self.trailerYaw),
             dirZ = math.cos(self.trailerYaw) }
end

--- how far behind the hitch a chopper's pipe is aimed at when the wagon is filled to `fill` (0..1): as the game moves
--- its autoAimTargetNode (FillUnit.lua: from startZ at startPercentage to endZ at full)
function Rig:loadDistance(fill)
    local l = self.trailerSpec.load
    local f = clamp(((fill or 0) - l.startFill) / (1 - l.startFill), 0, 1)
    return l.first + (l.last - l.first) * f
end

--- does the wagon's box touch a chopper's trigger (Vehicles.CHOPPER.pipe) at (px, pz), facing (fx, fz), all of it
--- `margin` m smaller
function Rig:boxIn(T, px, pz, fx, fz, margin)
    local B = self.trailerSpec.load.box
    local hx, hz = self:hitch()
    local sx, cz = math.sin(self.trailerYaw), math.cos(self.trailerYaw)
    for d = B.first, B.last, 0.4 do
        for side = -1, 1 do
            local dx = hx - sx * d + cz * side * B.width / 2 - px
            local dz = hz - cz * d - sx * side * B.width / 2 - pz
            local behind, aside = -(dx * fx + dz * fz), math.abs(dx * fz - dz * fx)
            if behind >= -T.ahead + margin and behind <= T.last - margin then
                local half = T.half
                if behind > T.full then half = half - (T.half - T.halfEnd) * (behind - T.full) / (T.last - T.full) end
                if aside <= half - margin then return true end
            end
        end
    end
    return false
end

--- that point in the world
function Rig:loadPoint(fill)
    local hx, hz = self:hitch()
    local d = self:loadDistance(fill)
    return hx - math.sin(self.trailerYaw) * d, hz - math.cos(self.trailerYaw) * d
end

function Rig:outline(into)
    local hx, hz = self:hitch()
    local o = into or {}
    o[1] = box(self.x, self.z, self.yaw, self.tractorFront, self.tractorRear, self.tractorWidth, o[1])
    o[2] = box(self.tx, self.tz, self.trailerYaw, self.trailerFront, self.trailerRear, self.trailerWidth, o[2])
    o[3] = box(hx, hz, self.trailerYaw, 0, self.towbarLength, self.towbarWidth, o[3])
    return o
end

---------------------------------------------------------------------------------------------------------------------
-- the chopper
---------------------------------------------------------------------------------------------------------------------

local Chopper = setmetatable({}, { __index = Base })
Chopper.__index = Chopper

Vehicles.CHOPPER = {
    wheelbase = 3.8,            -- m between front and rear axle
    minTurningRadius = 8.0,     -- m, of the front axle's middle at full lock (of the rear wheels)
    steeringRate = 0.6,
    maxSpeed = 8,
    maxReverseSpeed = 10 / 3.6,
    acceleration = 1.0,
    deceleration = 2.5,
    bodyFront = 1.5, bodyRear = 6.5, bodyWidth = 3.3,             -- m round the front axle's middle
    headerAhead = 2.5, headerDepth = 1.5, headerWidth = 7.5,      -- the header: from headerAhead on, this deep
    -- the pipe, from jaguar990TT.xml / .i3d (2026-12-12): it turns at z 1.497, above the middle of the front tracks
    -- (z 0.570 .. 2.418), up to 110 deg each way from straight back; its end is about 5.1 m out. reach: how far from
    -- where it turns the wagon's loading point may be, beside the chopper: 14 m to the side is what the Jaguar 990
    -- and 900 still load in the game (notes/pipe-reach.md; the 980 about 13).
    -- trigger: the area (it does not turn with the pipe) the wagon's box has to touch: `half` m to each side from
    -- `ahead` m ahead of there to `full` m behind it, then narrowing to `halfEnd` at `last` m
    pipe = { behind = 0, length = 5.1, reach = 14, maxAngle = math.rad(110),
             trigger = { ahead = 1, full = 8.4, last = 18.3, half = 12.9, halfEnd = 4.1 } },
}

function Vehicles.chopper(pose, params)
    local self = setmetatable({}, Chopper)
    self:init(pose, params, Vehicles.CHOPPER)
    self.kind = "chopper"
    return self
end

--- does its pipe load the wagon of a rig filled to `fill`, where both stand (notes/pipe-reach.md)
function Chopper:loads(rig, fill)
    local P = self.pipe
    local fx, fz = math.sin(self.yaw), math.cos(self.yaw)
    local px, pz = self.x - fx * P.behind, self.z - fz * P.behind
    local x, z = rig:loadPoint(fill)
    local dx, dz = x - px, z - pz
    local d = math.sqrt(dx * dx + dz * dz)
    local angle = math.acos(math.max(-1, math.min(1, -(dx * fx + dz * fz) / math.max(d, 1e-9))))
    -- (the crop flies 20 m from the pipe: the box begins nearer than that wherever it touches the trigger)
    if angle > P.maxAngle then return false end
    return d <= P.reach or rig:boxIn(P.trigger, px, pz, fx, fz, 0)
end

function Chopper:step(dt, cmd)
    self:move(dt, cmd)
end

function Chopper:rearAxle()
    return { x = self.x - math.sin(self.yaw) * self.wheelbase, z = self.z - math.cos(self.yaw) * self.wheelbase }
end

function Chopper:outline(into)
    local fx, fz = math.sin(self.yaw), math.cos(self.yaw)
    local hx, hz = self.x + fx * self.headerAhead, self.z + fz * self.headerAhead
    local o = into or {}
    o[1] = box(self.x, self.z, self.yaw, self.bodyFront, self.bodyRear, self.bodyWidth, o[1])
    o[2] = box(hx, hz, self.yaw, self.headerDepth, 0, self.headerWidth, o[2])
    return o
end

---------------------------------------------------------------------------------------------------------------------
-- the tractor with mowers (features/mowing.feature)
---------------------------------------------------------------------------------------------------------------------

--- A tractor with mowers on its hitches, front and rear (or a self-propelled mower): nothing swings behind it, it drives as a
--- tractor alone. Reference: the middle of its rear axle. tools = { { ahead (m from there to the tool's front edge, < 0
--- behind it), depth, width, aside (m its middle is to the left; 0) } }. For plan.Planner and work.Approach it is a vehicle
--- without a trailer of one body (the tractor and its front tools) and one "header" round all of its tools (bodyFront ...,
--- headerAhead ...): bigger than it is, never smaller.
local Mower = setmetatable({}, { __index = Base })
Mower.__index = Mower

Vehicles.MOWER = {
    tractor = "fendt1050",
    -- data/vehicles/kuhn/gmd8730/gmd8730.xml: 8.3 m wide, on the three-point hitch behind the rear axle
    tools = { { ahead = -1.3, depth = 1.8, width = 8.3, aside = 0 } },
}

function Vehicles.mower(pose, params)
    local self = setmetatable({}, Mower)
    local defaults = {}
    for k, v in pairs(Vehicles.RIG) do defaults[k] = v end
    defaults.trailer = nil
    local tractor = (params and params.tractor) or Vehicles.MOWER.tractor
    local data = type(tractor) == "table" and tractor or assert(Vehicles.TRACTORS[tractor], "no tractor " .. tostring(tractor))
    for k, v in pairs(data) do defaults[k] = v end
    defaults.tools = Vehicles.MOWER.tools
    self:init(pose, params, defaults)
    self.tractor, self.kind = tractor, "mower"
    -- (what plan.Planner and work.Approach take of a vehicle without a trailer)
    local front, back, left, right = -math.huge, math.huge, -math.huge, math.huge
    local bodyFront, bodyWidth = self.tractorFront, self.tractorWidth
    for _, t in ipairs(self.tools) do
        local aside = t.aside or 0
        front, back = max(front, t.ahead), math.min(back, t.ahead - t.depth)
        left, right = max(left, aside + t.width / 2), math.min(right, aside - t.width / 2)
        if t.ahead - t.depth >= 0 then bodyFront, bodyWidth = max(bodyFront, t.ahead), max(bodyWidth, t.width) end
    end
    self.workingWidth = left - right
    self.bodyFront, self.bodyRear, self.bodyWidth = bodyFront, max(self.tractorRear, -back), bodyWidth
    self.headerAhead, self.headerDepth = back, front - back
    self.headerWidth = 2 * max(left, -right)
    return self
end

function Mower:step(dt, cmd)
    self:move(dt, cmd)
end

--- what each tool mows where it is now, boxes as world.Grass takes them
function Mower:toolBoxes(into)
    local fx, fz = sin(self.yaw), cos(self.yaw)
    local o = into or {}
    for i, t in ipairs(self.tools) do
        local back, aside = t.ahead - t.depth, t.aside or 0
        o[i] = box(self.x + fx * back + fz * aside, self.z + fz * back - fx * aside, self.yaw, t.depth, 0, t.width, o[i])
    end
    return o
end

--- the tractor, then each tool
function Mower:outline(into)
    local o = into or {}
    o[1] = box(self.x, self.z, self.yaw, self.tractorFront, self.tractorRear, self.tractorWidth, o[1])
    local tools = self:toolBoxes()
    for i, b in ipairs(tools) do o[i + 1] = box(b.x, b.z, b.yaw, b.front, b.rear, b.width, o[i + 1]) end
    return o
end

--- its wheels' middles: front left, front right, rear left, rear right
function Mower:wheels()
    local fx, fz = sin(self.yaw), cos(self.yaw)
    local function at(along, aside) return { x = self.x + fx * along + fz * aside, z = self.z + fz * along - fx * aside } end
    local f, r = (self.frontTrack or 1.8) / 2, (self.rearTrack or 2) / 2
    return { at(self.wheelbase, f), at(self.wheelbase, -f), at(0, r), at(0, -r) }
end

return Vehicles
