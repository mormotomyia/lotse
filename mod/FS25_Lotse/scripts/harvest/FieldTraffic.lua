--[[
FS25_Lotse - FieldTraffic
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One place hands out the room on the field (decided by the user, 2026-12-06). It replaces the rules by which every
unloader decided alone whether to give way. Pure logic, no engine calls. The behaviour is in
features/field_traffic.feature; tests/test_field_traffic.lua describes the details.

Every frame each vehicle brings the command its own logic wants (driver, escort, harvester driver). For that
command, FieldTraffic works out the room the vehicle sweeps until it could stand: its stopping distance plus
lookExtra, along its path or along the arc of its command. The room is handed out in one order of priority (RANK):
  chopper > full unloader on its way to the silo > unloader at the pipe > called unloader > unloader going to park
A vehicle gets its room up to the first place where its outline would come closer than `gap` to:
  - the outline of any other vehicle as it stands now, or
  - the room already given to a vehicle with a higher priority. Besides its own stopping room, a higher vehicle
    also holds priorityHorizon seconds of its way ahead. So a lower one does not drive into a crossing the higher
    one is about to use.
It drives only as fast as lets it stop within the room it got. If that is too little to move, it waits for the
vehicle in its way (`waitsFor`).

Who gets out of whose way: from one that has stood for settleTime, follow who waits for whom (a chopper that waits
for its unloader brings that edge as `waitsFor`):
  - the chain ends at one that moves: queuing, nothing to do.
  - it ends at one that stands for nothing and is lower than the one waiting for it: that one makes way.
  - it ends at one that is not lower (or a chopper): the one waiting for it must find another way (`replanAround`).
  - it is a circle: the one with the lowest priority in it makes way, for the one that waits for it.
Making way: back along its own track, on along its path, or straight forwards or backwards over drivable ground,
whichever is shortest. It moves until it is clear of the other one's way (corridor m ahead plus its outline now).
On that move it has the other one's priority plus a half. Then it stands there until the other one has passed, or no
longer wants to drive, or holdMax has run out. Then it is `released`, and its driver plans again. Without a way out
it says so (`noWayOut`), and the other one must find another way.
Pairs that are both on the road are left to the RoadDriver, which keeps the gap on its lane.

Vehicle (input): { id, kind = "chopper" | "unloader", rank (RANK), pose = {x, z, dirX, dirZ, speed}, cmd (wanted
command, the format of HarvesterDriver.update), path + pathIndex (optional: the points it follows, PathFollower
format), onRoad (bool), waitsFor (optional: an id it waits for besides the traffic, e.g. a chopper for its unloader) }
Result per id: { cmd (what it may do), waitsFor, replanAround, released }
]]

FieldTraffic = {}
FieldTraffic.__index = FieldTraffic

FieldTraffic.RANK = { chopper = 5, toSilo = 4, pipe = 3, called = 2, park = 1 }

FieldTraffic.DEFAULTS = {
    gap = 1.0,                  -- m between two outlines, never less ...
    parkGap = 0.3,              -- ... except beside one parked in its bay (the bays are 4.5 m apart, 1.5 m between)
    deceleration = 2.0,         -- m/s^2 a vehicle is assumed to brake with (it can brake harder)
    lookExtra = 1.0,            -- m of room ahead beyond its stopping distance
    step = 1.0,                 -- m between the poses of a sweep
    priorityHorizon = 4,        -- s of its way ahead a vehicle holds against lower ones (at its wanted speed) ...
    priorityMax = 20,           -- ... at most this many m
    movingSpeed = 0.3,          -- m/s: at least this fast it counts as moving
    settleTime = 1.0,           -- s one stands for another before anybody is told to make way
    corridor = 60,              -- m of the other one's way the one that makes way gets clear of
    maxEscape = 80,             -- m the move out of the way may be long
    escapeSpeed = 1.5,          -- m/s on that move
    escapeStuck = 3,
    trailerMaxReverse = 15,     -- m one with a trailer backs up at most, only straight            -- s it may stand on its way out of the way before it gives up
    escapeMargin = 1.5,         -- m it moves beyond the gap out of the other one's way (it stops a little short)
    holdMax = 60,               -- s it waits out of the way at most
    noWayRetry = 10,            -- s before it is asked again after it found no way out
    near = 60,                  -- m: vehicles farther apart are not checked against each other (a grid)
    trailLength = 120,          -- m of its own track remembered (its wagon follows it, it may back along it)
    trailStep = 1,              -- m between the points of the track
    -- outlines (m): the unloader's tractor and its wagon (the middle of the wagon wagonBack behind on its track)
    unloader = { front = 4, rear = 2, half = 1.5, wagonBack = 7, wagonFront = 5, wagonRear = 5,
                 trailerFront = 4.5, trailerRear = 5.5 },  -- the wagon round the trailer's axle, when its pose is known
    -- the chopper's body and its header (header from headerRear to headerFront ahead of its pose)
    chopper = { front = 5, rear = 4, half = 1.65, headerFront = 6.2, headerRear = -5, headerHalf = 3.75 },
}

local STOP = { localX = 0, localZ = 1, speed = 0, moveForwards = true, allowedToDrive = false }

function FieldTraffic.new(params)
    local self = setmetatable({}, FieldTraffic)
    for k, v in pairs(FieldTraffic.DEFAULTS) do self[k] = v end
    for k, v in pairs(params or {}) do self[k] = v end
    self.trails = {}            -- id -> points {x, z}, oldest first
    self.clearings = {}         -- id -> the move out of the way it is on
    self.waits = {}             -- id -> { id, time } it stands for
    self.noWay = {}             -- id -> time until which it is not asked again
    self.time = 0
    return self
end

---------------------------------------------------------------------------------------------------------------------
-- geometry
---------------------------------------------------------------------------------------------------------------------

--- a box: reference point x, z, facing fx, fz; `front` m ahead and `rear` m behind it, `half` m to each side
local function box(x, z, fx, fz, front, rear, half)
    local mid = (front - rear) / 2
    local b = { x = x, z = z, fx = fx, fz = fz, front = front, rear = rear, half = half }
    b.cx, b.cz = x + fx * mid, z + fz * mid
    b.hl, b.hw = (front + rear) / 2, half
    b.r = math.sqrt(b.hl * b.hl + b.hw * b.hw)
    return b
end
FieldTraffic.box = box

local function prepared(b)
    if b.cx == nil then
        return box(b.x, b.z, b.fx, b.fz, b.front, b.rear, b.half)
    end
    return b
end

local abs = math.abs

--- are the boxes apart on the axis (ux, uz)? (each grown by g)
local function apartOn(ux, uz, dx, dz, a, b, g)
    local ra = (a.hl + g) * abs(a.fx * ux + a.fz * uz) + (a.hw + g) * abs(a.fz * ux - a.fx * uz)
    local rb = (b.hl + g) * abs(b.fx * ux + b.fz * uz) + (b.hw + g) * abs(b.fz * ux - b.fx * uz)
    return abs(dx * ux + dz * uz) >= ra + rb
end

--- do the two boxes come closer than `gap`? (separating axes; each box grown by gap / 2)
function FieldTraffic.overlap(a, b, gap)
    a, b = prepared(a), prepared(b)
    local g = (gap or 0) / 2
    local dx, dz = b.cx - a.cx, b.cz - a.cz
    local reach = a.r + b.r + 2 * g
    if dx * dx + dz * dz >= reach * reach then
        return false
    end
    return not (apartOn(a.fx, a.fz, dx, dz, a, b, g) or apartOn(a.fz, -a.fx, dx, dz, a, b, g)
            or apartOn(b.fx, b.fz, dx, dz, a, b, g) or apartOn(b.fz, -b.fx, dx, dz, a, b, g))
end

local function anyOverlap(boxes, others, gap)
    for _, a in ipairs(boxes) do
        for _, b in ipairs(others) do
            if FieldTraffic.overlap(a, b, gap) then
                return true
            end
        end
    end
    return false
end

--- a circle round all the boxes (x, z, r), nil for none
local function circleRound(boxes)
    if #boxes == 0 then
        return nil
    end
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, b in ipairs(boxes) do
        minX, maxX = math.min(minX, b.cx - b.r), math.max(maxX, b.cx + b.r)
        minZ, maxZ = math.min(minZ, b.cz - b.r), math.max(maxZ, b.cz + b.r)
    end
    local x, z = (minX + maxX) / 2, (minZ + maxZ) / 2
    return { x = x, z = z, r = math.sqrt((maxX - x) ^ 2 + (maxZ - z) ^ 2) }
end

local function circlesMeet(a, b, gap)
    if a == nil or b == nil then
        return false
    end
    local reach = a.r + b.r + gap
    return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 < reach * reach
end

---------------------------------------------------------------------------------------------------------------------
-- the track of each vehicle
---------------------------------------------------------------------------------------------------------------------

--- remember where vehicle `id` is (every trailStep m; reversing along its track takes the points off again)
function FieldTraffic:remember(id, x, z, reversing)
    local t = self.trails[id]
    if t == nil then
        t = {}
        self.trails[id] = t
    end
    local n = #t
    if reversing then
        while n >= 2 do
            local a, b = t[n - 1], t[n]
            local sx, sz = b.x - a.x, b.z - a.z
            if (x - b.x) * sx + (z - b.z) * sz < 0 then
                t[n] = nil                      -- backed over it
                n = n - 1
            else
                break
            end
        end
        return
    end
    local last = t[n]
    if last == nil or (x - last.x) ^ 2 + (z - last.z) ^ 2 >= (self.trailStep * 0.999) ^ 2 then
        table.insert(t, { x = x, z = z })
        local keep = math.floor(self.trailLength / self.trailStep) + 1
        if #t > keep then
            table.remove(t, 1)
        end
    end
end

--- the point `back` m behind (x, z) along the track of `id`, facing the way it drove there; nil if the track is too
--- short
function FieldTraffic:trackBack(id, x, z, back, from)
    local t = self.trails[id]
    if t == nil then
        return nil
    end
    local px, pz, s = x, z, 0
    for i = from or #t, 1, -1 do
        local q = t[i]
        local len = math.sqrt((q.x - px) ^ 2 + (q.z - pz) ^ 2)
        if len > 1e-6 then
            if s + len >= back then
                local f = (back - s) / len
                return px + (q.x - px) * f, pz + (q.z - pz) * f, (px - q.x) / len, (pz - q.z) / len
            end
            s = s + len
            px, pz = q.x, q.z
        end
    end
    return nil
end

---------------------------------------------------------------------------------------------------------------------
-- outlines and sweeps
---------------------------------------------------------------------------------------------------------------------

local function dirOf(p)
    local fx, fz = p.dirX, p.dirZ
    if fx == nil then
        fx, fz = math.sin(p.yaw or 0), math.cos(p.yaw or 0)
    end
    return fx, fz
end

--- the outline of vehicle v at pose (x, z, fx, fz); wagonX.. given: its wagon there, else straight behind
function FieldTraffic:outlineAt(kind, x, z, fx, fz, wx, wz, wfx, wfz)
    if kind == "chopper" then
        local c = self.chopper
        return { box(x, z, fx, fz, c.front, c.rear, c.half),
                 box(x, z, fx, fz, c.headerFront, c.headerRear, c.headerHalf) }
    end
    local u = self.unloader
    if wx == nil then
        wx, wz, wfx, wfz = x - fx * u.wagonBack, z - fz * u.wagonBack, fx, fz
    end
    return { box(x, z, fx, fz, u.front, u.rear, u.half), box(wx, wz, wfx, wfz, u.wagonFront, u.wagonRear, u.half) }
end

--- the outline of v as it stands now (an unloader's wagon on its own track)
function FieldTraffic:body(v)
    local p = v.pose
    local fx, fz = dirOf(p)
    if v.kind == "chopper" then
        return self:chopperOutline(v, p.x, p.z, fx, fz)
    end
    local t = v.trailerPose
    if t then
        -- the trailer where the game (or the sim's physics) says it is
        local u = self.unloader
        local tfx, tfz = dirOf(t)
        return { box(p.x, p.z, fx, fz, u.front, u.rear, u.half), box(t.x, t.z, tfx, tfz, u.trailerFront, u.trailerRear, u.half) }
    end
    local wx, wz, wfx, wfz = self:trackBack(v.id, p.x, p.z, self.unloader.wagonBack)
    return self:outlineAt("unloader", p.x, p.z, fx, fz, wx, wz, wfx, wfz)
end

local function wantsToDrive(cmd)
    return cmd ~= nil and cmd.allowedToDrive ~= false and (cmd.speed or 0) > 0
end

--- the poses v sweeps along its path from pathIndex, up to `length` m: {x, z, fx, fz, d, back}
local function alongPath(v, length, step)
    local path, p = v.path, v.pose
    local i0 = math.max(1, v.pathIndex or 1)
    local forward = path[i0 + 1] and path[i0 + 1].forward ~= false
    if path[i0 + 1] == nil then
        return {}
    end
    local out = {}
    local px, pz, s, nextD = p.x, p.z, 0, step
    for i = i0 + 1, #path do
        local q = path[i]
        if (q.forward ~= false) ~= forward then
            break                                       -- a cusp: it stands there
        end
        local len = math.sqrt((q.x - px) ^ 2 + (q.z - pz) ^ 2)
        if len > 1e-6 then
            local tx, tz = (q.x - px) / len, (q.z - pz) / len
            local fx, fz = forward and tx or -tx, forward and tz or -tz
            while nextD <= s + len + 1e-9 and nextD <= length + 1e-9 do
                local f = nextD - s
                table.insert(out, { x = px + tx * f, z = pz + tz * f, fx = fx, fz = fz, d = nextD, back = not forward })
                nextD = nextD + step
            end
            if nextD > length + 1e-9 and s + len >= length - 1e-9 then
                -- its stopping room ends on this segment (between two samples): a last pose there
                if out[#out] == nil or out[#out].d < length - 1e-9 then
                    local f = length - s
                    table.insert(out, { x = px + tx * f, z = pz + tz * f, fx = fx, fz = fz, d = length,
                                        back = not forward })
                end
                return out
            end
            s = s + len
            px, pz = q.x, q.z
        end
    end
    return out
end

--- the poses v sweeps on the arc of its command (driveToPoint: the circle tangent to its heading through the target)
local function alongArc(v, length, step)
    local p, cmd = v.pose, v.cmd
    local fx, fz = dirOf(p)
    local lx, lz = cmd.localX or 0, cmd.localZ or 1
    local q = lx * lx + lz * lz
    local k = q > 1e-9 and 2 * lx / q or 0
    local sign = cmd.moveForwards == false and -1 or 1
    local leftX, leftZ = fz, -fx                        -- GIANTS: facing +z the left is +x
    local out = {}
    local d = 0
    while d < length - 1e-9 do
        d = math.min(length, d + step)
        local s = sign * d
        local theta = k * s
        if math.abs(theta) > math.pi then
            break
        end
        local fwd, left
        if math.abs(k) < 1e-9 then
            fwd, left = s, 0
        else
            fwd, left = math.sin(theta) / k, (1 - math.cos(theta)) / k
        end
        local c, sn = math.cos(theta), math.sin(theta)
        table.insert(out, { x = p.x + fx * fwd + leftX * left, z = p.z + fz * fwd + leftZ * left,
                            fx = fx * c + leftX * sn, fz = fz * c + leftZ * sn, d = d, back = sign < 0 })
    end
    return out
end

--- the stopping room of v (m): its stopping distance at the wanted (or present, if faster) speed, plus lookExtra
function FieldTraffic:stoppingRoom(v)
    if not wantsToDrive(v.cmd) then
        return 0
    end
    local speed = math.max(v.cmd.speed or 0, math.abs(v.pose.speed or 0))
    return speed * speed / (2 * self.deceleration) + self.lookExtra
end

--- the poses v sweeps when it drives as it wants, up to `length` m (default: its stopping room)
function FieldTraffic:sweep(v, length)
    length = length or self:stoppingRoom(v)
    if length <= 0 or not wantsToDrive(v.cmd) then
        return {}
    end
    if v.path and v.path[(v.pathIndex or 1) + 1] then
        return alongPath(v, length, self.step)
    end
    return alongArc(v, length, self.step)
end

--- the outline of v at a pose of its sweep (forwards: its tractor or the chopper; backwards: its wagon leads)
--- a chopper's outline: body and header, only its body with the header folded (finished, parking: decided by the
--- user, it parks with its header folded)
function FieldTraffic:chopperOutline(v, x, z, fx, fz)
    local boxes = self:outlineAt("chopper", x, z, fx, fz)
    if v.headerFolded then
        return { boxes[1] }
    end
    return boxes
end

function FieldTraffic:sweptOutline(v, s)
    if v.kind == "chopper" then
        return self:chopperOutline(v, s.x, s.z, s.fx, s.fz)
    end
    local u = self.unloader
    if s.back then
        return self:outlineAt("unloader", s.x, s.z, s.fx, s.fz)
    end
    return { box(s.x, s.z, s.fx, s.fz, u.front, u.rear, u.half) }
end

---------------------------------------------------------------------------------------------------------------------
-- handing out the room
---------------------------------------------------------------------------------------------------------------------

local function byRank(a, b)
    if a.rank ~= b.rank then
        return a.rank > b.rank
    end
    return tostring(a.id) < tostring(b.id)
end

function FieldTraffic:isClearing(id)
    return self.clearings[id] ~= nil
end

local function event(self, id, e)
    if self.onEvent then
        self.onEvent(id, e)
    end
end

--- the command and room of a vehicle that makes way (it replaces what its own logic wants)
function FieldTraffic:applyClearing(v, byId)
    local c = self.clearings[v.id]
    if c == nil then
        return
    end
    local ben = byId[c.forId]
    local stuck = self.waits[v.id]
    if c.phase == "move" and stuck and stuck.time >= self.escapeStuck then
        -- it cannot get out of the way (measured, v64: a chopper stood on its way out for 90 s): it gives up, the
        -- other one finds another way round it
        self.clearings[v.id] = nil
        self.noWay[v.id] = self.time + self.noWayRetry
        self.gaveUp = self.gaveUp or {}
        self.gaveUp[c.forId] = v.id
        v.released = true
        event(self, v.id, { kind = "noWayOut", from = "makingWay", to = tostring(c.forId),
                            why = "cannot get out of the way of " .. tostring(c.forId) .. " (" .. tostring(stuck.id)
                                    .. " is in its way): the other one finds another way" })
        return
    end
    local done = ben == nil or not wantsToDrive(ben.cmd) or self.time - c.since > self.holdMax
    if not done and c.phase == "hold" then
        -- still in the other one's way where it stood (or now)?
        local corridor = self:corridorOf(ben)
        done = not anyOverlap(c.fromBody, corridor, self.gap) and not anyOverlap(self:body(v), corridor, self.gap)
    end
    if done then
        self.clearings[v.id] = nil
        v.released = true
        event(self, v.id, { kind = "madeWay", from = "makingWay", to = tostring(c.forId),
                            why = "made way for " .. tostring(c.forId) .. ": plans again" })
        return
    end
    if c.phase == "move" then
        local cmd = c.follower:update(v.pose)
        if c.follower:isFinished() then
            c.phase = "hold"
        else
            v.cmd, v.path, v.pathIndex = cmd, c.path, c.follower:getIndex()
        end
    end
    if c.phase == "hold" then
        v.cmd, v.path = STOP, nil
    end
    v.rank = c.rank
end

---@param dt number s
---@param vehicles table array of vehicles (see the header)
---@return table id -> { cmd, waitsFor, replanAround, released }
function FieldTraffic:update(dt, vehicles)
    self.time = self.time + dt
    local byId, list = {}, {}
    for _, src in ipairs(vehicles) do
        local v = {}
        for k, val in pairs(src) do v[k] = val end
        byId[v.id] = v
        table.insert(list, v)
        if v.kind ~= "chopper" then
            local back = (v.pose.speed or 0) < -0.05 or (v.cmd ~= nil and v.cmd.moveForwards == false
                    and v.cmd.allowedToDrive ~= false and (v.cmd.speed or 0) > 0)
            self:remember(v.id, v.pose.x, v.pose.z, back)
        end
    end
    local out = {}
    for _, v in ipairs(list) do
        v.wanted = v.cmd
        self:applyClearing(v, byId)
        v.bodyBoxes = self:body(v)
        out[v.id] = { cmd = v.cmd, released = v.released }
    end
    table.sort(list, byRank)

    -- a grid of `near` cells, so only neighbours are checked against each other
    local grid = {}
    local function key(ix, iz) return ix * 100003 + iz end
    for _, v in ipairs(list) do
        local ix, iz = math.floor(v.pose.x / self.near), math.floor(v.pose.z / self.near)
        v.cell = { ix, iz }
        local k = key(ix, iz)
        grid[k] = grid[k] or {}
        table.insert(grid[k], v)
    end
    local function neighbours(v)
        local res = {}
        for ix = v.cell[1] - 1, v.cell[1] + 1 do
            for iz = v.cell[2] - 1, v.cell[2] + 1 do
                for _, w in ipairs(grid[key(ix, iz)] or {}) do
                    if w ~= v and not (v.onRoad and w.onRoad) then
                        table.insert(res, w)
                    end
                end
            end
        end
        return res
    end

    local edges, comes = {}, {}
    for _, v in ipairs(list) do
        local room = self:stoppingRoom(v)
        local poses = self:sweep(v, room)
        local o = out[v.id]
        v.granted, v.held = {}, {}
        if #poses > 0 then
            -- the obstacles: every neighbour's outline, and the room given to the higher ones; one it is already too
            -- close to only with its outline (so it can move away), one it already overlaps not at all
            local obstacles = {}
            -- one circle round its outline now and every pose of its sweep (with the largest outline round each)
            local reach
            do
                local vc = circleRound(v.bodyBoxes)
                local minX, maxX, minZ, maxZ = vc.x - vc.r, vc.x + vc.r, vc.z - vc.r, vc.z + vc.r
                local grow = 0
                for _, b in ipairs(v.bodyBoxes) do
                    grow = math.max(grow, math.sqrt((b.cx - v.pose.x) ^ 2 + (b.cz - v.pose.z) ^ 2) + b.r)
                end
                for _, s in ipairs(poses) do
                    minX, maxX = math.min(minX, s.x - grow), math.max(maxX, s.x + grow)
                    minZ, maxZ = math.min(minZ, s.z - grow), math.max(maxZ, s.z + grow)
                end
                local x, z = (minX + maxX) / 2, (minZ + maxZ) / 2
                reach = { x = x, z = z, r = math.sqrt((maxX - x) ^ 2 + (maxZ - z) ^ 2) }
            end
            local function addObstacle(w, boxes, gap)
                local c = circleRound(boxes)
                if circlesMeet(c, reach, gap) then
                    table.insert(obstacles, { owner = w, boxes = boxes, gap = gap, circle = c })
                end
            end
            for _, w in ipairs(neighbours(v)) do
                -- beside one parked in its bay the car park's own spacing counts (bays 4.5 m apart)
                local full = (v.parked or w.parked) and self.parkGap or self.gap
                local gap = full
                if anyOverlap(v.bodyBoxes, w.bodyBoxes, 0) then
                    gap = nil
                elseif anyOverlap(v.bodyBoxes, w.bodyBoxes, full) then
                    gap = 0
                end
                if gap then
                    addObstacle(w, w.bodyBoxes, gap)
                    if w.done then
                        if not anyOverlap(v.bodyBoxes, w.granted, self.gap) then
                            addObstacle(w, w.granted, self.gap)
                        end
                        if not anyOverlap(v.bodyBoxes, w.held, self.gap) then
                            addObstacle(w, w.held, self.gap)
                        end
                    end
                end
            end
            local free, blocker = room, nil
            local last = 0
            for _, s in ipairs(poses) do
                local boxes = self:sweptOutline(v, s)
                if #obstacles > 0 then
                    local sc = circleRound(boxes)
                    for _, ob in ipairs(obstacles) do
                        if circlesMeet(sc, ob.circle, ob.gap) and anyOverlap(boxes, ob.boxes, ob.gap) then
                            blocker = ob.owner
                            break
                        end
                    end
                end
                if blocker then
                    free = last
                    break
                end
                for _, b in ipairs(boxes) do table.insert(v.granted, b) end
                last = s.d
            end
            local want = v.cmd.speed or 0
            if blocker then
                local allowed = math.sqrt(2 * self.deceleration * math.max(0, free - self.lookExtra))
                if allowed < want then
                    local cmd = {}
                    for k, val in pairs(v.cmd) do cmd[k] = val end
                    if allowed < 0.1 then
                        cmd.speed, cmd.allowedToDrive = 0, false
                    else
                        cmd.speed = allowed
                    end
                    o.cmd = cmd
                end
                o.waitsFor = blocker.id
                if allowed < self.movingSpeed and math.abs(v.pose.speed or 0) < self.movingSpeed then
                    edges[v.id] = blocker.id
                end
            elseif v.rank > FieldTraffic.RANK.park then
                -- a higher one holds its way ahead against lower ones
                local ahead = math.min(self.priorityMax, want * self.priorityHorizon)
                if ahead > 0 then
                    for _, s in ipairs(self:sweep(v, room + ahead)) do
                        if s.d > room + 1e-9 then
                            for _, b in ipairs(self:sweptOutline(v, s)) do table.insert(v.held, b) end
                        end
                    end
                end
            end
        end
        if edges[v.id] == nil and v.waitsFor and byId[v.waitsFor] then
            edges[v.id] = v.waitsFor
            comes[v.id] = true                  -- it waits for that one to come, not for it to get out of the way
        end
        v.done = true
    end

    -- how long each has stood for the same one
    for _, v in ipairs(list) do
        local e = edges[v.id]
        local w = self.waits[v.id]
        if e == nil then
            self.waits[v.id] = nil
        elseif w == nil or w.id ~= e then
            self.waits[v.id] = { id = e, time = 0 }
        else
            w.time = w.time + dt
        end
    end
    self:resolve(list, byId, edges, comes, out)
    for benId, victimId in pairs(self.gaveUp or {}) do
        if out[benId] then
            out[benId].replanAround = victimId
        end
    end
    self.gaveUp = nil
    return out
end

local function isMoving(self, v)
    return math.abs(v.pose.speed or 0) >= self.movingSpeed
end

--- who gets out of whose way (see the header)
function FieldTraffic:resolve(list, byId, edges, comes, out)
    -- nobody makes way for one that does not want to drive; one that waits for another to come moves nobody
    local function wants(x)
        return wantsToDrive(x.wanted or x.cmd)
    end
    for _, v in ipairs(list) do
        local w = self.waits[v.id]
        if w and w.time >= self.settleTime and not self.clearings[v.id] then
            local chain, seen = { v }, { [v.id] = 1 }
            local cur = byId[edges[v.id]]
            for _ = 1, #list do
                if cur == nil then
                    break
                end
                if seen[cur.id] then
                    -- a circle: the lowest in it makes way for the one that waits for it
                    local victim, bestRank
                    local n = #chain
                    for i = seen[cur.id], n do
                        local c = chain[i]
                        local pred = chain[i == seen[cur.id] and n or i - 1]
                        if c.kind ~= "chopper" and not self.clearings[c.id] and not comes[pred.id] and wants(pred)
                                and (bestRank == nil or c.rank < bestRank
                                     or (c.rank == bestRank and tostring(c.id) > tostring(victim.id))) then
                            victim, bestRank = c, c.rank
                        end
                    end
                    if victim then
                        local ben
                        for i = seen[cur.id], #chain do
                            if edges[chain[i].id] == victim.id then ben = chain[i] end
                        end
                        if ben then
                            self:makeWay(victim, ben, list, out)
                        end
                    else
                        -- nobody in it may be moved (choppers, and an unloader its chopper waits for): the unloader
                        -- its chopper waits for finds another way round the one in its way
                        for i = seen[cur.id], n do
                            local c = chain[i]
                            local pred = chain[i == seen[cur.id] and n or i - 1]
                            if c.kind ~= "chopper" and comes[pred.id] and edges[c.id] and not comes[c.id] then
                                out[c.id].replanAround = edges[c.id]
                            end
                        end
                    end
                    break
                end
                if isMoving(self, cur) or self.clearings[cur.id] then
                    break                               -- queuing behind one that moves
                end
                -- one that waits for another to come stands for its own reasons, unless that one is in this chain
                local prev = chain[#chain]
                if edges[cur.id] and cur.kind ~= "chopper" and cur.rank < prev.rank and not comes[prev.id]
                        and wants(prev) and not self.clearings[cur.id] then
                    -- lower than the one it stands in the way of: it makes way, whatever it waits for itself
                    -- (measured, v63: full ones queued for 40 minutes behind one waiting to park)
                    self:makeWay(cur, prev, list, out)
                    break
                end
                if edges[cur.id] and (not comes[cur.id] or seen[edges[cur.id]]) then
                    table.insert(chain, cur)
                    seen[cur.id] = #chain
                    cur = byId[edges[cur.id]]
                else
                    local prev = chain[#chain]
                    if comes[prev.id] or not wants(prev) then
                        -- it waits for that one to come, or does not want to drive: nothing to clear
                    elseif cur.kind ~= "chopper" and cur.rank < prev.rank then
                        self:makeWay(cur, prev, list, out)
                    elseif prev.kind ~= "chopper" then
                        out[prev.id].replanAround = cur.id
                    end
                    break
                end
            end
        end
    end
end

--- the room `b` wants: its outline now and its way ahead for `corridor` m
function FieldTraffic:corridorOf(b)
    local boxes = {}
    for _, x in ipairs(self:body(b)) do table.insert(boxes, x) end
    local cmd = b.wanted or b.cmd
    local saved = b.cmd
    b.cmd = cmd
    for _, s in ipairs(self:sweep(b, self.corridor)) do
        for _, x in ipairs(self:sweptOutline(b, s)) do table.insert(boxes, x) end
    end
    b.cmd = saved
    return boxes
end

--- `victim` makes way for `ben`: the shortest move out of ben's corridor that hits nobody
function FieldTraffic:makeWay(victim, ben, list, out)
    if self.clearings[victim.id] then
        return
    end
    if (self.noWay[victim.id] or -math.huge) > self.time then
        out[ben.id].replanAround = victim.id
        return
    end
    local corridor = self:corridorOf(ben)
    local others = {}
    for _, w in ipairs(list) do
        if w ~= victim then
            table.insert(others, w.bodyBoxes)
        end
    end
    local function hitsOthers(boxes)
        for _, ob in ipairs(others) do
            if anyOverlap(boxes, ob, 0) then
                return true
            end
        end
        return false
    end
    local best
    local function consider(path, length, final)
        if (best == nil or length < best.length) and not anyOverlap(final, corridor, self.gap + self.escapeMargin)
                and not hitsOthers(final) then
            best = { path = path, length = length }
        end
    end
    local p = victim.pose
    local fx, fz = dirOf(p)
    local u = self.unloader

    -- back along its own track (with a trailer only straight backing, see below: on a bend it jackknifes)
    local t = self.trails[victim.id]
    local trailer = victim.trailerPose ~= nil
    if t and #t >= 2 and not trailer then
        local path = { { x = p.x, z = p.z, forward = false } }
        local px, pz, s = p.x, p.z, 0
        for i = #t, 1, -1 do
            local q = t[i]
            local len = math.sqrt((q.x - px) ^ 2 + (q.z - pz) ^ 2)
            if len > 1e-6 then
                s = s + len
                if s > self.maxEscape then break end
                local hx, hz = (px - q.x) / len, (pz - q.z) / len
                table.insert(path, { x = q.x, z = q.z, forward = false })
                local tractor = { box(q.x, q.z, hx, hz, u.front, u.rear, u.half) }
                if hitsOthers(tractor) then break end
                local wx, wz, wfx, wfz = self:trackBack(victim.id, q.x, q.z, u.wagonBack, i)
                local final = self:outlineAt("unloader", q.x, q.z, hx, hz, wx, wz, wfx, wfz)
                if not anyOverlap(final, corridor, self.gap + self.escapeMargin) and not hitsOthers(final) then
                    local copy = {}
                    for j, pt in ipairs(path) do copy[j] = pt end
                    consider(copy, s, final)
                    break
                end
                px, pz = q.x, q.z
            end
        end
    end

    -- straight forwards or backwards over drivable ground
    local function drivable(x, z, hx, hz)
        if self.isDrivable == nil then
            return true
        end
        local nx, nz = hz, -hx
        for _, a in ipairs({ u.front, 0, -u.rear }) do
            for _, c in ipairs({ -u.half, 0, u.half }) do
                if not self.isDrivable(x + hx * a + nx * c, z + hz * a + nz * c) then
                    return false
                end
            end
        end
        return true
    end
    for _, sign in ipairs({ 1, -1 }) do
        local path = { { x = p.x, z = p.z, forward = sign > 0 } }
        -- with a trailer it backs up at most trailerMaxReverse m (decided by the user, 2026-12-07: only as much as
        -- necessary)
        local limit = (sign < 0 and trailer) and self.trailerMaxReverse or self.maxEscape
        for d = 1, limit do
            if best and d >= best.length then break end
            local x, z = p.x + fx * d * sign, p.z + fz * d * sign
            local lead = sign > 0 and { box(x, z, fx, fz, u.front, u.rear, u.half) }
                    or self:outlineAt(victim.kind, x, z, fx, fz)
            if not drivable(x, z, fx, fz) or hitsOthers(lead) then break end
            table.insert(path, { x = x, z = z, forward = sign > 0 })
            local final = self:outlineAt(victim.kind, x, z, fx, fz)
            if not anyOverlap(final, corridor, self.gap + self.escapeMargin) and not hitsOthers(final) then
                local copy = {}
                for j, pt in ipairs(path) do copy[j] = pt end
                consider(copy, d, final)
                break
            end
        end
    end

    if best == nil then
        self.noWay[victim.id] = self.time + self.noWayRetry
        out[ben.id].replanAround = victim.id
        event(self, victim.id, { kind = "noWayOut", from = "", to = tostring(ben.id),
                                 why = "in the way of " .. tostring(ben.id) .. ", but no way out of it" })
        return
    end
    local follower = PathFollower.new(best.path, { speed = self.escapeSpeed, maxReverseSpeed = self.escapeSpeed,
                                                   stopAtEnd = true })
    self.clearings[victim.id] = { forId = ben.id, path = best.path, follower = follower, phase = "move",
                                  rank = ben.rank + 0.5, since = self.time, fromBody = victim.bodyBoxes }
    local cmd = follower:update(victim.pose)
    out[victim.id].cmd = cmd
    out[victim.id].makingWay = ben.id
    event(self, victim.id, { kind = "makeWay", from = "", to = tostring(ben.id),
                             why = string.format("in the way of %s: moves %.0f m %s out of its way", tostring(ben.id),
                                                 best.length, best.path[2] and best.path[2].forward == false
                                                         and "backwards" or "forwards") })
end
