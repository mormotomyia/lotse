--[[
FS25_Lotse - UnloaderDriver
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What one unloader of the pool does, following the role FieldLogistics gives it. Pure logic, no engine calls:
tests/test_unloader_driver.lua describes the behaviour.

States:
  waiting     stands at its waiting spot beside the field (role idle; or reserved: called further ahead for a
              chopper, its spot is near that chopper)
  toWaiting   drives to its waiting spot (field, or road and field)
  approaching drives to its chopper: to its place behind it on the chopper's track (HarvestTeam.standbyTarget);
              without a way there yet it waits at a waiting spot meanwhile (not on the road)
  following   on the chopper's track, keeps its place behind it (HarvestTeam.standbyCommand): the next unloader
  escort      at the pipe: the command comes from HarvestTeam (ChopperEscort, own turns, corners)
  makingRoom  its chopper stands and another unloader cannot get past it: it backs up onto the chopper's track
              makeRoomBack m behind the chopper and waits there (c.makeRoom), then escort brings it back
  toSilo      full (or its chopper finished): drives to the silo, across the field to the road and on the road;
              while there is no way out yet (in a cut it cannot turn round in) it follows its chopper's track
  unloading   stands in the silo bay until it is empty
  empty       just unloaded, waits for its next role

Roles (FieldLogistics): idle -> waiting spot; approaching/standby -> its place behind the chopper; active -> at the
pipe once it is on the chopper's track (until then the chopper waits for it); leaving -> silo.
The ways come from a navigator (UnloaderNavigator in the game and the simulation):
  nav:tripToSilo(fromPose) -> legs, nav:tripTo(fromPose, goalPose, attempt) -> legs (a further attempt after a
  failure tries other ways), nav:eta(fromPose, goalPose) -> s; optional: nav:reachable(fromPose, goalPose) -> bool,
  nav:reverseTo(fromPose, goalPose) -> leg (backing up)
A leg has update(pose, traffic) -> command and isFinished(). nil: no way now, it tries again after replanSteps
updates, twice as long after every further failure in a row (up to maxReplanSteps: planning costs frame time).
On the road the RoadDriver keeps the gap. On the field (features/field_logistics.feature, "Traffic on the field"):
  * it stops for a vehicle closer than yieldClearance to its way within yieldDistance ahead (the path of its
    field leg; a leg without a path: a box ahead of it). It drives on past one that is farther from its way.
  * queuing behind a moving vehicle is fine; standing for another one longer than patience is not: then it gives
    way, i.e. it plans its trip again with that vehicle as an obstacle (avoidRadius, smaller if it is closer)
    and, without such a way, backs off backOffDistance straight back (if that ground is drivable and free) and
    tries again. Closer than avoidRadius + 2.5 m it cannot plan round it: then it backs off first.
    A vehicle that stands for other reasons (waiting, at a chopper, a chopper) never moves for it.
  * two that stand for each other (a standoff): the one with the lower priority gives way, the other after
    twice the patience if it is still blocked. Priority: a full unloader on its way to the silo first, then one on
    its way to a chopper, then one on its way to a waiting spot; equal priority: the greater id gives way.
  * one that gives way keeps making room (backs off again) while the other one still stands for it and it has no
    way yet; the other one waits for it up to avoidTime (e.g. in a cut or a lane where they cannot pass).
traffic entries: {id, x, z, dirX, dirZ, speed, blockedBy (id it stands for), priority, givingWayTo (id it makes
room for), clearance (m, instead of yieldClearance), radius (m, instead of avoidRadius)} (HarvestOperation fills
them in from trafficInfo(); a chopper asks for more room).
]]

UnloaderDriver = {}
UnloaderDriver.__index = UnloaderDriver

UnloaderDriver.DEFAULTS = {
    emptyFill = 0.05,           -- at or below this it counts as empty (as FieldLogistics)
    replanDelay = 2.0,          -- s before trying again when there was no way
    replanSteps = 40,           -- updates (at 20 Hz: 2 s); doubled after every failure in a row ...
    maxReplanSteps = 200,       -- ... up to this (10 s)
    yieldDistance = 12,         -- m, on the field it stops for a vehicle this close ahead of it
    yieldHalfWidth = 3.5,       -- m, ... that is this close to its driving line (a leg without a path)
    yieldClearance = 5,         -- m, ... that is this close to its way (unloader to unloader: the agreed limit)
    yieldFront = 4,             -- m of tractor ahead of its pose: it also stops before that front would come within
                                -- a vehicle's circle (its radius: a chopper; measured: the front hit a chopper's rear)
    patience = 3,               -- s it stands for another vehicle before it gives way (not behind a moving one)
    movingSpeed = 0.3,          -- m/s, a vehicle at least this fast counts as moving
    avoidRadius = 3.5,          -- m, the vehicle it gives way to is kept this clear of when planning (a 3 m wide
                                -- unloader then passes its centre at about 5 m)
    avoidTime = 30,             -- s it keeps avoiding that place in its plans
    backOffDistance = 6,        -- m it backs off when there is no way round
    backOffSpeed = 1.5,         -- m/s
    backOffClearance = 2,       -- m behind it that must be drivable as well (its rear end)
    dt = 0.05,                  -- s per update when the context gives none
    trackHeadingCos = 0.7,      -- on the chopper's track only when facing along it (within 45 degrees)
    parkSpeed = 8 / 3.6,        -- m/s on the car park's way out
    passageAsk = 40,            -- m before a narrow passage (NarrowPassages) it asks to drive into it ...
    passageWait = 20,           -- ... and if it may not, it waits this far before it (the one coming out of it has
                                -- room to turn)
    escortLeash = 30,           -- m: the escort steers it only this close to its chopper; further away it plans a
                                -- way (measured: 62 m behind, the escort steered through the crop, stuck for 200 s)
    escortMaxAhead = 5,         -- m: it takes over at the pipe only from behind the chopper (beside it at most this
                                -- far ahead of it), facing its way; else it follows the track first
    makeRoomBack = 25,          -- m behind its standing chopper on its track it makes room for another unloader
    pipeApproachBacks = { 12, 20, 30, 45 },     -- m back on the chopper's track the unloader for the pipe drives to
    approach = "meetAhead",     -- ApproachStrategies: where it drives to reach its chopper and how it follows it
                                -- (decided by the user, 2026-12-07: where the chopper will be, the next one at
                                -- the handover point ahead of the chopper)
    handoverLateral = 14,       -- m beside the chopper's way the next one waits at the handover point (the one at
    handoverLateralMin = 11,    -- the pipe drives 7 m out), else this far if the harvested side is narrower
    meetStall = 5,              -- s: at its meeting point, called to the pipe, its chopper stands short of it: it
                                -- comes to the chopper
    replanCheck = 1,            -- s: on its way to its chopper it checks this often whether its target went stale
    replanStale = 40,           -- m (behindChopper: the place behind the chopper moved this far from its target)
    replanMinLeft = 30,         -- m: closer to its target it does not plan anew any more
    replanLock = 8,             -- s: and not again within this time
    entryStep = 10,             -- m between the points of the chopper's track it may get onto (tripToTrack)
    entryTries = 3,             -- of them, the nearest ones it plans a way to (planning costs frame time)
    entryAhead = 400,           -- m of the chopper's course ahead it may get onto too, where the chopper will have
    entrySpeedShare = 0.5,      -- passed by then, counted with this share of the chopper's speed (at least there)
    standbyApproachBacks = { 20, 30, 45, 60 },  -- ... and the next one (at least minUnloaderGap behind the active)
    clearDistance = 8,          -- m it moves away from a stuck vehicle it is in the way of (StuckWatch) ...
    clearWait = 5,              -- s ... and then stands to let it pass
    meetLead = 15,              -- m: meetAhead, it is at its meeting point at least this far before the chopper
    meetTurnMargin = 20,        -- m: no meeting point closer than this to the chopper's next turn
    pipeCreepSpeed = 1.0,       -- m/s: called to the pipe, on the track at its place but not yet facing along it,
    escortStall = 3,            -- s the escort may not move it while its chopper waits for it, then it plans a way
    pipeCreepMin = 9,           -- it creeps on along the track (straightening up) down to this far behind the
                                -- chopper (measured: it stood crooked at its place, the chopper waited for it)
}

local STOP = { localX = 0, localZ = 1, speed = 0, allowedToDrive = false, moveForwards = true }

function UnloaderDriver.new(id, params)
    local self = setmetatable({}, UnloaderDriver)
    self.id = id
    for k, v in pairs(UnloaderDriver.DEFAULTS) do
        self[k] = (params and params[k] ~= nil) and params[k] or v
    end
    self.approach = ApproachStrategies and ApproachStrategies[self.approach] or self.approach
    self.state = "waiting"
    self.legs, self.leg = nil, nil
    self.retry = 0
    self.atWaitingSpot = false
    self.blocked = nil              -- { id, time } the vehicle it stands for and since how long
    self.avoid = {}                 -- { x, z, r, until } places it gives way to when planning
    self.time = 0
    return self
end

function UnloaderDriver:getState()
    return self.state
end

local PRIORITY = { toSilo = 3, approaching = 2, toWaiting = 1 }

--- who gives way in a standoff: the lower priority (a full unloader on its way to the silo is the highest)
function UnloaderDriver:priority()
    return PRIORITY[self.state] or 0
end

--- the id of the vehicle it stands for now, nil if none
function UnloaderDriver:blockedBy()
    return self.blocked and self.blocked.id
end

--- the id of the vehicle it gives way to (plans round it, backs off for it), nil if none
function UnloaderDriver:givingWayTo()
    local g = self.givingWay
    if self.clearing then
        return self.clearing.id
    end
    return g and g.untilTime > self.time and g.id or nil
end

--- it is in the way of `id`, which is stuck at `otherPose` (StuckWatch, decided by the user: stuck vehicles must
--- get unstuck; agreed: the lower priority gives way completely): it moves clearDistance m away from it (backwards
--- if it is in front of it, else forwards) and then stands clearWait s to let it pass. false: it cannot move away
--- (not drivable there, or the road)
function UnloaderDriver:clearWayFor(id, otherPose)
    local pose, nav = self.lastPose, self.lastNav
    if pose == nil then
        return false
    end
    local fx, fz = pose.dirX or 0, pose.dirZ or 1
    local forward = (otherPose.x - pose.x) * fx + (otherPose.z - pose.z) * fz < 0
    local sx, sz = forward and fx or -fx, forward and fz or -fz
    local isDrivable, offRoad = nav and nav.isDrivable, nav and nav.isOnFieldOrStrip
    local function free(ok)
        for s = 1, self.clearDistance + self.backOffClearance, 1 do
            for _, side in ipairs({ -1.5, 0, 1.5 }) do
                local x, z = pose.x + sx * s + sz * side, pose.z + sz * s - sx * side
                if not ok(x, z) then
                    return false
                end
            end
        end
        return true
    end
    -- drivable ground (not onto the road: nobody stands there); as a last resort the field even where the crop
    -- still stands (the user's loss: expensive, not forbidden; stuck for ever is worse); else straight onto or along
    -- the road (measured: head on at the turn into the silo road, 47 minutes; it stands there clearWait s only)
    local throughCrop, onRoad = false, false
    if isDrivable and not free(function(x, z) return isDrivable(x, z) and (offRoad == nil or offRoad(x, z)) end) then
        if offRoad ~= nil and free(offRoad) then
            throughCrop = true
        elseif free(isDrivable)
                or (nav.laneDirectionAt and free(function(x, z) return nav:laneDirectionAt(x, z) ~= nil end)) then
            onRoad = true
        else
            return false
        end
    end
    self.backOff = { x = pose.x, z = pose.z, forward = forward, distance = self.clearDistance, ignore = id }
    self.clearing = { id = id, untilTime = math.huge }
    if self.onEvent then
        self.onEvent({ kind = "clear", from = self.state, to = self.state,
                       why = string.format("in the way of stuck %s: moves %s away from it%s", id,
                                           forward and "forwards" or "backwards",
                                           throughCrop and " (through standing crop: no other way)"
                                                   or onRoad and " (along its lane on the road)" or "") })
    end
    return true
end

--- what the others need to know about it in their traffic entries
function UnloaderDriver:trafficInfo()
    return { id = self.id, blockedBy = self:blockedBy(), priority = self:priority(), givingWayTo = self:givingWayTo() }
end

--- empty and not on a job: FieldLogistics may give it to a chopper
function UnloaderDriver:isAvailable()
    return self.fill ~= nil and self.fill <= self.emptyFill
            and (self.state == "waiting" or self.state == "toWaiting" or self.state == "empty")
end

--- at its chopper's pipe (the chopper harvests with it)
function UnloaderDriver:isAtChopper()
    return self.state == "escort"
end

--- in its place behind `team`'s chopper (FieldLogistics: inPosition of the next unloader)
function UnloaderDriver:isInPositionFor(team)
    if self.state == "escort" then
        return true
    end
    return (self.state == "following" or self.state == "meeting") and self.inPlace == true
end

--- the waiting spot it drives to or stands at, nil if none
function UnloaderDriver:waitingSpot()
    return self.spot
end

function UnloaderDriver:startTrip(legs, state)
    if legs and state == "toWaiting" and legs[#legs] and legs[#legs].setStopAtEnd then
        legs[#legs]:setStopAtEnd(true)          -- it waits there: brake to stand at the end of its way, not beyond
    end
    local p = self.lastPose
    if self.passages and not (p and self.passages:isIn(self.id, p.x, p.z)) then
        self.passages:release(self.id)          -- a new way: its passage is given up, unless it is in it
    end
    if state ~= self.state then
        self.givingWay, self.atSpot, self.toSpot = nil, nil, nil
    end
    self.legs, self.legIndex = legs, 1
    self.state = state
    self.blocked = nil
    if legs == nil then
        -- planning costs frame time: each failure in a row waits twice as long, up to maxReplanSteps
        self.failures = (self.failures or 0) + 1
        self.retry = math.min(self.replanSteps * 2 ^ (self.failures - 1), self.maxReplanSteps)
        if self.gaveWay then
            self:startBackOff()         -- no way round the one it gives way to
        end
    else
        self.backOff = nil
        self.failures = 0
        self.atSpot, self.toSpot = nil, nil
    end
    self.gaveWay = nil
end

--- plans with the places it gives way to as obstacles (each smaller if it is close, so its own place stays free)
function UnloaderDriver:plan(nav, pose, fn)
    -- a place is avoided while its vehicle is still there (within 3 m), at most avoidTime
    local now = {}
    for _, o in ipairs(self.lastTraffic or {}) do
        if o.id ~= nil then
            now[o.id] = o
        end
    end
    local active = {}
    for _, a in ipairs(self.avoid) do
        local o = a.id and now[a.id]
        local still = a.id == nil or (o ~= nil and (o.x - a.x) ^ 2 + (o.z - a.z) ^ 2 <= 9)
        if a.untilTime > self.time and still then
            table.insert(active, a)
        end
    end
    self.avoid = active
    if #active == 0 or nav.setObstacles == nil then
        return fn()
    end
    local before = nav.obstacles or {}
    local merged = {}
    for _, o in ipairs(before) do
        table.insert(merged, o)
    end
    for _, a in ipairs(active) do
        local r = math.min(a.r, math.sqrt((a.x - pose.x) ^ 2 + (a.z - pose.z) ^ 2) - 2.5)
        if r >= 0.5 then
            table.insert(merged, { x = a.x, z = a.z, r = r })
        end
    end
    local ownId = nav.ownId
    nav:setObstacles(merged, ownId)
    local r1, r2 = fn()
    nav:setObstacles(before, ownId)
    return r1, r2
end

--- drives the current trip; returns the command and whether the trip is done
function UnloaderDriver:driveTrip(pose, traffic)
    local legs = self.legs
    while legs and legs[self.legIndex] and legs[self.legIndex]:isFinished() do
        if legs[self.legIndex].failed then
            -- a manoeuvre that failed (backing a trailer round a bend about to jackknife): plan anew from here
            self.legs, self.retry = nil, 0
            return STOP, false
        end
        self.legIndex = self.legIndex + 1
    end
    if legs == nil and self:mustMakeRoom(traffic) then
        self:startBackOff()                 -- no way yet, and the one it gives way to still stands for it
        if self.backOff then
            return self:driveBackOff(pose, traffic) or STOP, false
        end
    end
    if legs == nil or legs[self.legIndex] == nil then
        self.blocked = nil
        return STOP, legs ~= nil
    end
    local leg = legs[self.legIndex]
    if leg.narrow and self.passages and not self:mayGoOn(leg) then
        return STOP, false
    end
    local cmd = leg:update(pose, traffic)
    if leg.kind ~= "road" and not self.centralTraffic then
        cmd = self:yieldOnField(leg, cmd, pose, traffic)
    else
        self.blocked = nil
    end
    return cmd, false
end

--- it made way for another vehicle (FieldTraffic moved it): the way it had is gone, it plans anew
function UnloaderDriver:afterMakingWay()
    self.legs, self.retry, self.backOff = nil, 0, nil
    if self.onEvent then
        self.onEvent({ kind = "state", from = self.state, to = self.state, why = "made way: plans anew" })
    end
end

--- it must find another way round vehicle `id` standing at `p` (FieldTraffic): it plans with that place as an
--- obstacle (radius r, default avoidRadius) for avoidTime; not again while it still avoids it
function UnloaderDriver:replanAround(id, p, r)
    for _, a in ipairs(self.avoid) do
        if a.id == id and a.untilTime > self.time then
            return
        end
    end
    table.insert(self.avoid, { id = id, x = p.x, z = p.z, r = r or self.avoidRadius,
                               untilTime = self.time + self.avoidTime })
    self.legs, self.retry = nil, 0
    if self.onEvent then
        self.onEvent({ kind = "state", from = self.state, to = self.state,
                       why = "plans a way round " .. tostring(id) .. ", which stands in its way" })
    end
end

--- parked in its bay (lastBay, with the car park's way out `exit`): first that way out, then the way `fn(pose)` from
--- where it ends (decided by the user: forwards out of the bay, along the aisle, round to the road at the end)
function UnloaderDriver:fromBay(pose, fn)
    local s = self.lastBay
    if s == nil or s.exit == nil or (pose.x - s.x) ^ 2 + (pose.z - s.z) ^ 2 > 9 then
        return fn(pose)
    end
    local e = s.exit[#s.exit]
    local legs, extra = fn({ x = e.x, z = e.z, yaw = e.yaw, dirX = math.sin(e.yaw), dirZ = math.cos(e.yaw), speed = 0 })
    if legs == nil then
        return nil, extra
    end
    local out = PathFollower.new(s.exit, { speed = self.parkSpeed })
    out.kind, out.path = "field", s.exit
    local all = { out }
    for _, leg in ipairs(legs) do
        table.insert(all, leg)
    end
    all.roundsTheField, all.detour, all.goal = legs.roundsTheField, legs.detour, legs.goal
    return all, extra
end

--- a passage only one unloader wide on its leg (decided by the user: like a single-lane bridge): passageAsk m
--- before it, it asks (NarrowPassages); if another comes the other way, it waits passageWait m before it. In it, it
--- keeps it; behind it, it gives it up.
function UnloaderDriver:mayGoOn(leg)
    local passages, path = self.passages, leg.path
    local index = leg:getIndex() or 1
    for _, s in ipairs(leg.narrow) do
        if index <= s.to then
            if index >= s.from then
                passages:request(self.id, s, self:priority(), true)
                passages:enter(self.id)
                return true
            end
            local ahead = 0
            for i = index + 1, s.from do
                ahead = ahead + math.sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].z - path[i - 1].z) ^ 2)
                if ahead > self.passageAsk then
                    return true
                end
            end
            if passages:holds(self.id, s) or passages:request(self.id, s, self:priority()) then
                return true
            end
            self.waitingForPassage = true
            return ahead > self.passageWait
        end
    end
    passages:release(self.id)                   -- through all of them
    return true
end

--- on its chopper's track (escort, following: no planned way to ask NarrowPassages for): another one comes the other
--- way in a passage only one unloader wide ahead of it (decided by the user, 2026-12-06: the full unloader backs
--- out of a cut, the next one waits before it). Within passageWait (+ a cell) of it, it stands; in it, it backs out
--- straight and on until passageWait before it.
function UnloaderDriver:keepOutOfOncoming(pose, cmd)
    local passages = self.passages
    local fx, fz = pose.dirX or 0, pose.dirZ or 1
    local reach = self.passageWait + NarrowPassages.cellSize
    local ahead, who = nil, nil
    for s = 0, reach, 2 do
        who = passages:oncoming(self.id, pose.x + fx * s, pose.z + fz * s, fx, fz)
        if who then
            ahead = s
            break
        end
    end
    if ahead == nil then
        self.backingOut = nil
        return cmd
    end
    if ahead == 0 and not self.backingOut then
        self.backingOut = true
        if self.onEvent then
            self.onEvent({ kind = "passage", from = self.state, to = tostring(who),
                           why = "in a cut " .. tostring(who) .. " backs out of: backs out before it" })
        end
    end
    self.waitingForPassage = true
    if self.backingOut and ahead < self.passageWait then
        return { localX = 0, localZ = -5, speed = self.backOffSpeed, moveForwards = false, allowedToDrive = true }
    end
    return STOP
end

--- the first vehicle closer than yieldClearance to its way within yieldDistance ahead, nil if none
function UnloaderDriver:conflict(leg, cmd, pose, traffic)
    local sign = cmd.moveForwards == false and -1 or 1
    local fx, fz = (pose.dirX or 0) * sign, (pose.dirZ or 1) * sign
    local path = leg.path
    local first = path and leg.getIndex and leg:getIndex()
    for _, o in ipairs(traffic) do
        local clearance = o.clearance or self.yieldClearance
        local c2 = clearance * clearance
        local dx, dz = o.x - pose.x, o.z - pose.z
        local ahead = dx * fx + dz * fz
        -- only points of its way closer to it than it is now: a way that leads away from it is no conflict (measured:
        -- within a chopper's clearance already, it stood for it for good)
        local now = math.sqrt(dx * dx + dz * dz) - 0.5
        c2 = math.min(c2, now * math.abs(now))
        -- its front: within the vehicle's circle (and closer than the front is now)
        local f2 = nil
        if o.radius then
            local fnow = math.sqrt((o.x - pose.x - fx * self.yieldFront) ^ 2 + (o.z - pose.z - fz * self.yieldFront) ^ 2) - 0.5
            f2 = math.min(o.radius * o.radius, fnow * math.abs(fnow))
        end
        if ahead > 0 and c2 > 0 then
            if first then
                local s, prev = 0, nil
                for i = first, #path do
                    local p = path[i]
                    if prev then
                        s = s + math.sqrt((p.x - prev.x) ^ 2 + (p.z - prev.z) ^ 2)
                        if s > self.yieldDistance then
                            break
                        end
                    end
                    if (p.x - o.x) ^ 2 + (p.z - o.z) ^ 2 < c2 then
                        return o
                    end
                    local q = path[i + 1]
                    if f2 and f2 > 0 and q then
                        local len = math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2)
                        if len > 1e-6 then
                            local sx = (q.x - p.x) / len * self.yieldFront * (q.forward == false and -1 or 1)
                            local sz = (q.z - p.z) / len * self.yieldFront * (q.forward == false and -1 or 1)
                            if (p.x + sx - o.x) ^ 2 + (p.z + sz - o.z) ^ 2 < f2 then
                                return o
                            end
                        end
                    end
                    prev = p
                end
            elseif ahead < self.yieldDistance and math.abs(dx * fz - dz * fx) < self.yieldHalfWidth then
                return o
            end
        end
    end
    return nil
end

--- does the vehicle it gives way to still stand for it?
function UnloaderDriver:mustMakeRoom(traffic)
    local id = self:givingWayTo()
    if id == nil then
        return false
    end
    for _, o in ipairs(traffic or {}) do
        if o.id == id then
            return o.blockedBy == self.id
        end
    end
    return false
end

--- does it go first when it and `o` stand for each other?
function UnloaderDriver:outranks(o)
    local mine, theirs = self:priority(), o.priority or 0
    if mine ~= theirs then
        return mine > theirs
    end
    return tostring(self.id) < tostring(o.id)
end

--- on the field: stop for a vehicle on its way; give way after patience (see the header)
function UnloaderDriver:yieldOnField(leg, cmd, pose, traffic)
    if cmd.speed <= 0 or traffic == nil then
        return cmd
    end
    local o = self:conflict(leg, cmd, pose, traffic)
    if o == nil then
        self.blocked = nil
        return cmd
    end
    if self.blocked == nil or self.blocked.id ~= o.id then
        self.blocked = { id = o.id, time = 0 }
    end
    self.blockedFrame = self.frame
    self.blocked.time = self.blocked.time + self.dtNow
    local mutual = o.blockedBy ~= nil and o.blockedBy == self.id
    local moving = math.abs(o.speed or 0) >= self.movingSpeed
    local patience = self.patience
    if moving and not mutual then
        patience = math.huge                    -- queuing behind a moving one
    elseif o.givingWayTo ~= nil and o.givingWayTo == self.id then
        patience = self.avoidTime               -- it makes room for this one
    elseif mutual and self:outranks(o) then
        patience = 2 * self.patience            -- the other one gives way first
    elseif mutual and self:givingWayTo() == o.id then
        patience = self.patience / 3            -- it already gives way to that one: on with it
    end
    if self.blocked.time >= patience then
        self.givingWay = { id = o.id, untilTime = self.time + self.avoidTime }
        self.blocked.time = 0
        if (o.x - pose.x) ^ 2 + (o.z - pose.z) ^ 2 < (self.avoidRadius + 2.5) ^ 2 then
            -- too close to plan round it: back off first, then plan
            self:startBackOff()
            if self.backOff then
                self.legs, self.retry = nil, 0
                local c = {}
                for k, v in pairs(cmd) do c[k] = v end
                c.speed = 0
                return c
            end
        end
        table.insert(self.avoid, { id = o.id, x = o.x, z = o.z, r = o.radius or self.avoidRadius,
                                   untilTime = self.time + self.avoidTime })
        self.legs, self.retry, self.gaveWay = nil, 0, true
    end
    local c = {}
    for k, v in pairs(cmd) do c[k] = v end
    c.speed = 0
    return c
end

--- backs off straight back if the ground behind it is drivable and nobody is there
function UnloaderDriver:startBackOff()
    local pose, nav, traffic = self.lastPose, self.lastNav, self.lastTraffic or {}
    if pose == nil then
        return
    end
    local bx, bz = -(pose.dirX or 0), -(pose.dirZ or 1)
    local length = self.backOffDistance + self.backOffClearance
    local isDrivable = nav and nav.isDrivable
    local offRoad = nav and nav.isOnFieldOrStrip        -- never back off onto the road (agreed: nobody stands there)
    if isDrivable then
        for s = 1, length, 1 do
            for _, side in ipairs({ -1.5, 0, 1.5 }) do
                local x, z = pose.x + bx * s + bz * side, pose.z + bz * s - bx * side
                if not isDrivable(x, z) or (offRoad and not offRoad(x, z)) then
                    return
                end
            end
        end
    end
    for _, o in ipairs(traffic) do
        local dx, dz = o.x - pose.x, o.z - pose.z
        local behind = dx * bx + dz * bz
        if behind > 0 and behind < length + self.yieldClearance and math.abs(dx * bz - dz * bx) < self.yieldClearance then
            return
        end
    end
    self.backOff = { x = pose.x, z = pose.z }
end

--- the command while backing off, nil when done (then it plans again at once)
function UnloaderDriver:driveBackOff(pose, traffic)
    local b = self.backOff
    if (pose.x - b.x) ^ 2 + (pose.z - b.z) ^ 2 >= (b.distance or self.backOffDistance) ^ 2 then
        self.backOff = nil
        self.legs, self.retry = nil, 0
        if self.clearing then
            self.clearing.untilTime = self.time + self.clearWait     -- away from the stuck one: let it pass
        end
        return nil
    end
    local bx, bz = -(pose.dirX or 0), -(pose.dirZ or 1)
    if b.forward then
        bx, bz = -bx, -bz
    end
    for _, o in ipairs(traffic or {}) do
        local dx, dz = o.x - pose.x, o.z - pose.z
        local behind = dx * bx + dz * bz
        if o.id ~= b.ignore and behind > 0 and behind < self.backOffClearance + self.yieldClearance
                and math.abs(dx * bz - dz * bx) < self.yieldClearance then
            self.backOff = nil              -- somebody came: stop here, plan again soon
            if self.clearing then
                self.clearing.untilTime = self.time + self.clearWait
            end
            return STOP
        end
    end
    if b.forward then
        return { localX = 0, localZ = 5, speed = self.backOffSpeed, moveForwards = true, allowedToDrive = true }
    end
    return { localX = 0, localZ = -5, speed = self.backOffSpeed, moveForwards = false, allowedToDrive = true }
end

--- at its standing chopper (escort) another unloader cannot get past it: it backs up onto the chopper's track
--- makeRoomBack m behind the chopper and waits there while c.makeRoom; then the escort brings it back to the pipe.
--- nil: nothing to do (no way back now: it stays at the pipe)
function UnloaderDriver:makeRoom(c, pose, team, nav)
    if self.state ~= "makingRoom" then
        if not c.makeRoom or (self.state ~= "escort" and self.state ~= "following") or self.retry > 0
                or nav.reverseTo == nil then
            return nil
        end
        local t = team:standbyTarget(nil, self.makeRoomBack)
        local leg = t and nav:reverseTo(pose, { x = t.x, z = t.z, yaw = t.yaw })
        if leg == nil then
            self.retry = self.replanSteps
            return nil
        end
        self.state, self.legs, self.legIndex = "makingRoom", { leg }, 1
        self.why = "another unloader needs room behind the chopper"
    end
    local leg = self.legs and self.legs[1]
    if leg and not leg:isFinished() then
        local cmd = leg:update(pose, c.traffic)
        if c.traffic and self:conflict(leg, cmd, pose, c.traffic) then
            self.roomBlocked = (self.roomBlocked or 0) + self.dtNow
            if self.roomBlocked >= self.patience then
                -- somebody behind it: it cannot make room, back to the pipe; not again for a while
                self.state, self.legs, self.roomBlocked = "escort", nil, 0
                self.why = "room made: back to the pipe"
                self.retry = self.maxReplanSteps
                return nil
            end
            return STOP
        end
        self.roomBlocked = 0
        return cmd
    end
    if c.makeRoom then
        return STOP
    end
    self.state, self.legs = "escort", nil
    self.why = self.why or "back to the pipe"
    return nil
end

--- is it behind its chopper, facing the chopper's way? Only from there the escort brings it to the pipe: on the
--- track before the chopper's last turn (the row before) it is in front of the chopper or faces the other way
--- where the chopper is and which way it drives: the newest point of its remembered track, else (the track was
--- just cut, measured: then an unloader 280 m away counted as near it) its pose; nil before it was seen
local function chopperNow(team)
    local x, z, dx, dz
    if team:trail():length() >= 1 then
        x, z, dx, dz = team:trail():pointBack(0)    -- (shorter: its direction is noise, e.g. right after reversing)
    end
    if x == nil and team.chopperPose and team:chopperPose() then
        local p = team:chopperPose()
        x, z, dx, dz = p.x, p.z, p.dirX or 0, p.dirZ or 1
    end
    return x, z, dx, dz
end

function UnloaderDriver:behindChopper(team, pose)
    local x, z, dx, dz = chopperNow(team)
    if x == nil then
        return true
    end
    local along = (pose.x - x) * dx + (pose.z - z) * dz
    return along <= self.escortMaxAhead and dx * (pose.dirX or 0) + dz * (pose.dirZ or 1) >= self.trackHeadingCos
end

--- is it close enough to its chopper for the escort to steer it (escortLeash)?
function UnloaderDriver:nearChopper(team, pose)
    local x, z = chopperNow(team)
    return x == nil or (x - pose.x) ^ 2 + (z - pose.z) ^ 2 <= self.escortLeash ^ 2
end

--- called to the pipe, on the track behind its chopper but not facing along it yet: at its place it would stand
--- (and the chopper wait for it); it creeps on along the track, straightening up, down to pipeCreepMin behind it
function UnloaderDriver:creepToThePipe(team, pose, cmd)
    if cmd.allowedToDrive == false or cmd.moveForwards == false or (cmd.speed or 0) >= self.pipeCreepSpeed then
        return cmd
    end
    local x, z = chopperNow(team)
    local back = team:trail():distanceBack(pose.x, pose.z, math.huge)
    if x == nil or back == nil or back <= self.pipeCreepMin
            or (x - pose.x) ^ 2 + (z - pose.z) ^ 2 <= self.pipeCreepMin ^ 2 then
        return cmd
    end
    local out = {}
    for k, v in pairs(cmd) do
        out[k] = v
    end
    out.speed = self.pipeCreepSpeed
    return out
end

--- does it face the way the chopper drove where it is on its track? (crossing the track on its way there does
--- not count as being on it)
function UnloaderDriver:facesAlongTrack(team, pose)
    local track = team:trail()
    local back = track:distanceBack(pose.x, pose.z, math.huge)
    if back == nil then
        return false
    end
    local _, _, dx, dz = track:pointBack(back)
    return dx * (pose.dirX or 0) + dz * (pose.dirZ or 1) >= self.trackHeadingCos
end

--- the way to its chopper (the one for the pipe comes close behind it, the next one waits further back): the
--- approach strategy decides where (ApproachStrategies)
function UnloaderDriver:tripToTrack(nav, pose, team, activePose, forThePipe)
    -- decided by the user: the strategies side by side (ApproachStrategies), compared by the loss of the run
    return self.approach.plan(self, nav, pose, team, activePose, forThePipe)
end

---@param c table pose, fill, role, team (HarvestTeam of its chopper), activePose (its chopper's active unloader),
---       escortCommand (HarvestTeam's command for the unloader at the pipe), nav, traffic (the other vehicles, see
---       the header), waitingSpot() -> {x, z, yaw}, dt (s, default DEFAULTS.dt)
---@return table command
function UnloaderDriver:update(c)
    self.frame = (self.frame or 0) + 1
    local before = self.state
    self.why = nil
    if self.state == "waiting" and self.spot and self.spot.bay then
        self.lastBay = self.spot                -- parked: it leaves on the car park's way out (fromBay)
    end
    self.centralTraffic = c.centralTraffic
    self.handoverIn = c.handoverIn
    local cmd = self:updateState(c)
    if self.passages and not self.centralTraffic and (self.state == "escort" or self.state == "following") then
        cmd = self:keepOutOfOncoming(c.pose, cmd)
    elseif self.state ~= "escort" and self.state ~= "following" then
        self.backingOut = nil
    end
    if self.state ~= before and self.onEvent then
        -- decided by the user: every change of mode has a named reason, in an event log
        self.onEvent({ kind = "state", from = before, to = self.state,
                       why = self.why or ("role " .. tostring(c.role)) })
    end
    if self.passages and (self.state == "waiting" or self.state == "unloading" or self.state == "empty") then
        self.passages:release(self.id)          -- standing still somewhere: no passage held
    end
    if self.blockedFrame ~= self.frame then
        self.blocked = nil              -- it did not stand for anybody in this update
    end
    return cmd
end

function UnloaderDriver:updateState(c)
    self.fill = c.fill
    local pose, role, nav = c.pose, c.role, c.nav
    self.dtNow = c.dt or self.dt
    self.time = self.time + self.dtNow
    self.lastPose, self.lastNav, self.lastTraffic = pose, nav, c.traffic
    self.passages = c.passages
    if self.retry > 0 then
        self.retry = self.retry - 1
    end
    if self.backOff then
        local cmd = self:driveBackOff(pose, c.traffic)
        if cmd then
            return cmd
        end
    end
    if self.clearing then
        if self.time < self.clearing.untilTime then
            return STOP                         -- it lets the stuck one pass
        end
        self.clearing = nil
    end

    -- full, or its chopper is done: to the silo, unload there
    if role == "leaving" then
        if self.state == "unloading" then
            if self.fill <= self.emptyFill then
                self.state, self.why = "empty", "unloaded"
                return STOP
            end
            return STOP
        end
        if self.state == "empty" then
            return STOP
        end
        if self.state ~= "toSilo" or (self.legs == nil and self.retry == 0) then
            self.spot = nil
            self:startTrip(self:plan(nav, pose, function()
                return self:fromBay(pose, function(p) return nav:tripToSilo(p) end)
            end), "toSilo")
            self.why = self.fill >= 0.95 and "full: to the silo" or "its chopper is done: to the silo"
        end
        local cmd, done = self:driveTrip(pose, c.traffic)
        if done then
            self.state, self.why = "unloading", "at the silo"
            return STOP
        end
        if self.legs == nil and not self.backOff and c.team then
            -- no way out yet (e.g. in a cut it cannot turn round in): it follows its chopper's track, behind the
            -- active unloader, until there is one
            local follow = self.approach.follow(self, c.team, pose, c.activePose)
            if follow then
                return follow
            end
        end
        return cmd
    end
    if self.state == "unloading" then
        if self.fill > self.emptyFill then
            return STOP
        end
        self.state, self.why = "empty", "unloaded"
    end

    if role == "active" or role == "approaching" or role == "standby" then
        self.spot = nil
        local team = c.team
        if role == "active" and team and (c.makeRoom or self.state == "makingRoom") then
            local cmd = self:makeRoom(c, pose, team, nav)
            if cmd then
                return cmd
            end
        end
        if self.state == "escort" and c.escortCommand and c.escortCommand.stalled then
            self.stalledFor = (self.stalledFor or 0) + self.dtNow
        else
            self.stalledFor = 0
        end
        if role == "active" and team and self.state == "escort" and not self:nearChopper(team, pose) then
            -- far from its chopper: a planned way there, not the escort's steering
            self.state, self.legs = "approaching", nil
            self.why = "far from its chopper: plans a way there instead of the escort steering it"
        elseif role == "active" and self.state == "escort" and c.escortCommand and c.escortCommand.stalled
                and (self.stalledFor or 0) + self.dtNow >= self.escortStall then
            -- the escort cannot bring it to its place and the chopper waits for it: a planned way there
            self.state, self.legs, self.stalledFor, self.stallPlan = "approaching", nil, 0, true
            self.why = "cannot get to its place beside the waiting chopper: plans a way there"
        elseif role == "active" and self.state == "escort" and c.escortCommand and c.escortCommand.turnAround then
            -- the escort would turn it round blindly (not looking at the ground or the traffic): a planned way
            self.state, self.legs = "approaching", nil
            self.why = "its place is behind it: plans a way there instead of turning round blindly"
        end
        local chopperStands = team ~= nil and team.harvesterPose ~= nil
                and math.abs(team.harvesterPose.speed or 0) < 0.1
        if self.state == "meeting" and role == "active" and chopperStands then
            self.meetStalled = (self.meetStalled or 0) + self.dtNow
        else
            self.meetStalled = 0
        end
        if self.state == "meeting" then
            if team == nil or (role ~= "active" and not (self.meetGoal and self.meetGoal.handover)) then
                self.state, self.legs, self.meetGoal = "approaching", nil, nil
                self.why = "no longer called to the pipe: leaves its meeting point"
            elseif role ~= "active" then
                -- the next one at its handover point (decided by the user): it waits until it is called to the pipe
                if self.approach.stale(self, team, self.meetGoal, c.activePose, false) then
                    self.state, self.legs, self.meetGoal = "approaching", nil, nil
                    self.why = "its chopper passed its handover point: plans a new one"
                else
                    self.inPlace = true
                    return STOP
                end
            elseif not (self:behindChopper(team, pose) and self:nearChopper(team, pose))
                    and self.meetStalled >= self.meetStall then
                self.state, self.legs, self.meetGoal, self.meetStalled = "approaching", nil, nil, 0
                self.why = "its chopper stands short of its meeting point: comes to it"
            elseif self:behindChopper(team, pose) and self:nearChopper(team, pose) then
                self.state, self.legs, self.meetGoal = "escort", nil, nil
                self.why = "its chopper came level with its meeting point: takes over at the pipe"
                return c.escortCommand or STOP
            elseif self.approach.stale(self, team, self.meetGoal, c.activePose, true) then
                self.state, self.legs, self.meetGoal = "approaching", nil, nil
                self.why = "its chopper passed its meeting point without it: plans a way to it again"
            else
                self.inPlace = true             -- it waits where it was told to (decided by the user)
                return STOP
            end
        end
        if role == "active" and (self.state == "escort"
                or (self.state == "following" and (team == nil
                        or (self:behindChopper(team, pose) and self:nearChopper(team, pose))))) then
            if self.state ~= "escort" then
                self.why = "called to the pipe, behind the chopper"
            end
            self.state, self.legs = "escort", nil       -- a way it no longer drives is dropped
            return c.escortCommand or STOP
        end
        do
            -- on the chopper's track: keep the place behind it
            -- on the track (for the next one: and the track is long enough for its place)
            -- (not while it drives the way it planned because the escort could not bring it there)
            local cmd = not self.stallPlan and not (self.approach.waitsAhead and role ~= "active")
                    and team and (role == "active" or team:standbyTarget(c.activePose))
                    and (self.state == "following" or self.approach.facesAlong(self, team, pose))
                    and self.approach.follow(self, team, pose, c.activePose)
            if cmd then
                if role == "active" and self:behindChopper(team, pose) and self:nearChopper(team, pose) then
                    self.state, self.why = "escort", "on the track behind the chopper: takes over at the pipe"
                    self.legs = nil
                    return c.escortCommand or STOP
                elseif role == "active" then
                    -- in front of the chopper on its track (the row before its turn), or far behind it: along the
                    -- track to close behind it first (measured: far behind it, it went to the escort and back every
                    -- update)
                    if self.state ~= "following" then
                        self.why = self:behindChopper(team, pose)
                                and "called to the pipe, far behind the chopper on its track: follows the track to it"
                                or "called to the pipe, but in front of the chopper on its track: follows the track first"
                    end
                    self.state, self.inPlace, self.legs = "following", false, nil
                    return self:creepToThePipe(team, pose,
                            self.approach.follow(self, team, pose, nil, self.pipeApproachBacks[1]) or cmd)
                end
                if self.state ~= "following" then
                    self.why = "on the chopper's track: waits behind the one at the pipe"
                end
                self.state, self.legs = "following", nil
                local t = team:standbyTarget(c.activePose)
                local back = t and team:trail():distanceBack(pose.x, pose.z, math.huge)
                self.inPlace = back ~= nil and math.abs(back - t.back) <= 8
                return cmd
            end
        end
        if self.state ~= "approaching" or (self.legs == nil and self.retry == 0) then
            self:startTrip(self:plan(nav, pose, function()
                return self:fromBay(pose, function(p) return self:tripToTrack(nav, p, team, c.activePose, role == "active") end)
            end), "approaching")
            self.why = string.format("called by chopper %s (%s)", tostring(self.chopperId), tostring(role))
            if self.legs == nil and not self.backOff and c.waitingSpot and not self.atSpot then
                -- no way to its chopper yet: it waits at a waiting spot meanwhile, not where it is (on the road)
                local spot = c.waitingSpot(self)
                local legs = spot and self:plan(nav, pose, function()
                    return self:fromBay(pose, function(p) return nav:tripTo(p, spot) end)
                end)
                if legs then
                    self.legs, self.legIndex, self.toSpot = legs, 1, true
                end
            end
        end
        self.inPlace = false
        self:checkPlan(c, pose, team, nav, role)
        local goal = self.legs and self.legs.goal
        local cmd, done = self:driveTrip(pose, c.traffic)
        if done and goal and goal.meet and (role == "active" or goal.handover) and not self.toSpot then
            self.state, self.legs, self.meetGoal, self.inPlace = "meeting", nil, goal, true
            self.why = "at its meeting point: waits for its chopper to come level"
            return STOP
        end
        if done and role == "active" and team and not self.toSpot and self:behindChopper(team, pose)
                and self:nearChopper(team, pose) then
            -- at its place behind the chopper, also where the chopper has no track yet to be "on" (right after its
            -- corner turn; measured: it planned anew and drove in circles)
            self.state, self.legs, self.inPlace, self.stallPlan = "escort", nil, true, nil
            self.why = "arrived behind the chopper: takes over at the pipe"
            return c.escortCommand or STOP
        end
        if done then
            self.stallPlan = nil
            self.atSpot = self.toSpot    -- at the waiting spot it stays until it has a way
            self.legs, self.toSpot = nil, nil   -- arrived but not on the track (it moved on): plan again
        end
        return cmd
    end

    -- idle or reserved (called further ahead): wait in its bay (HarvestOperation, the car park) or at a waiting spot
    if self.state == "waiting" and self.spot then
        return STOP
    end
    if self.state ~= "toWaiting" or (self.legs == nil and self.retry == 0) then
        local spot = c.waitingSpot and c.waitingSpot(self)
        if spot == nil then
            self.state, self.why = "waiting", "no place to wait: stands where it is"
            return STOP
        end
        self.spot = spot
        self.why = spot.bay and "not called: to its bay" or "not called: to a waiting place"
        self:startTrip(self:plan(nav, pose, function()
            return self:fromBay(pose, function(p) return nav:tripTo(p, spot, (self.failures or 0) + 1) end)
        end), "toWaiting")
    end
    local cmd, done = self:driveTrip(pose, c.traffic)
    if done then
        self.state, self.why = "waiting", "arrived at its place"
        return STOP
    end
    return cmd
end

--- on its way to its chopper: has the target of its way gone stale (the approach strategy decides)? Then it plans
--- anew before arriving, where a correction costs nothing (measured: it found out at the end of its way and drove on
--- for hundreds of metres); not within replanMinLeft m of its target, not more often than every replanLock s
function UnloaderDriver:checkPlan(c, pose, team, nav, role)
    local goal = self.legs and self.legs.goal
    if goal == nil or team == nil or self.toSpot or self.approach.stale == nil or self.time < (self.nextCheck or 0) then
        return
    end
    self.nextCheck = self.time + self.replanCheck
    local left = math.sqrt((goal.x - pose.x) ^ 2 + (goal.z - pose.z) ^ 2)
    if left <= self.replanMinLeft or self.time - (self.lastReplan or -math.huge) < self.replanLock
            or not self.approach.stale(self, team, goal, c.activePose, role == "active") then
        return
    end
    self.lastReplan = self.time
    local forThePipe = role == "active"
    local legs = self:plan(nav, pose, function()
        return self:fromBay(pose, function(p) return self:tripToTrack(nav, p, team, c.activePose, forThePipe) end)
    end)
    if legs == nil then
        return                                  -- no new way: it drives on on the one it has (measured: left without)
    end
    self:startTrip(legs, "approaching")
    if self.onEvent then
        self.onEvent({ kind = "replan", from = "approaching", to = "approaching",
                       why = "its target went stale (the chopper moved on): planned anew before arriving" })
    end
end

--- estimated time to reach `goal` (for FieldLogistics), from where it is or will be
function UnloaderDriver:eta(nav, pose, goal)
    return nav:eta(pose, goal)
end
