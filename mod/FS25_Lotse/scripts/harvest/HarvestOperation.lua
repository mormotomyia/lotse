--[[
FS25_Lotse - HarvestOperation
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Everything that is decided on one field per frame: several choppers (one HarvestTeam each), the order on the
headland rings (FieldCoordinator), one pool of unloaders (FieldLogistics: who serves which chopper, who waits,
who drives to the silo) and what each unloader does (UnloaderDriver, ways from UnloaderNavigator).
The game and the simulation (tests/sim/LogisticsSim.lua) call the same update(); they only differ in where the
poses come from and where the commands go. Pure logic, no engine calls.

Per frame:
  1. FieldCoordinator: speed limits, blocked sides and the other choppers for every team
  2. FieldLogistics: roles of the unloaders, speed factor of the choppers (from each chopper's measured fill rate)
  3. every team with the pose of its active unloader, once that unloader is on the chopper's track (until then
     the chopper waits for it)
  4. every unloader: UnloaderDriver with its role and the traffic around it (indexVehicles once per frame in a
     grid, trafficFor: the vehicles within trafficRadius, with who stands for whom and their priority, so the
     drivers can settle a standoff); waiting unloaders are kept clear of when planning (obstacleRadius); the
     unloader at a standing chopper that another one near it stands for makes room (roomWanted, UnloaderDriver)
No all-pairs work per frame (decided by the user): FieldLogistics evaluates only ready unloaders, a few real
estimates per update, and keeps its choices; the traffic is looked up in a grid.

Waiting spots (waitingSpotFor) near the chopper that calls next, apart from each other (waitingSpacing): once the
headland there has been harvested (isHarvested over headlandWidth) on the headland, parallel to the edge and
FieldLogistics.HEADLAND_DEFAULTS.inset inside it, so the strip and the outer part of the headland stay free for
the others, chopperClearance away from working choppers, headlandWidth + chopperClearance away from the ends of the
rows (the turns and the parking at the end are there) and out of the headland corners
(FieldLogistics.headlandWaitingSpot); before that in the middle of the strip (FieldLogistics.waitingSpot).
These spots are only the fallback (no lot, or a full one): see the car park.

The car park (decided by the user): every unloader that is not called (idle or reserved) waits in a ParkingLot, side
by side at 45 degrees, each in its own bay, driven into and left forwards. At first in the lot at the junction of the
road to the silo (params.junctionLot = {origin, along, inward}, given with the map); once the headland along the long
side of the field nearest the junction is harvested wherever the field lot's bays are (fieldLot, isUsable), in that
lot: inside the field from that edge, lotCornerClearance + headlandWidth away from the corners (the rows end on the
other sides and the choppers turn there), starting where the junction lies along the edge. An unloader keeps its bay
until it is called away (any other role: freeBay), so one parked at the junction stays there.
]]

HarvestOperation = {}
HarvestOperation.__index = HarvestOperation

HarvestOperation.DEFAULTS = {
    stripWidth = 5,             -- m between field edge and road
    waitingSpacing = 20,        -- m between waiting unloaders
    obstacleRadius = 3.5,       -- m, a waiting unloader is kept this clear of when planning (the planner keeps
                                -- half the unloader's width + margin more: about 5 m between their centres)
    chopperClearance = 15,      -- m between a waiting spot on the headland and a working chopper
    chopperFront = 6.2,         -- m of the header in front of a chopper's pose ...
    chopperRear = 4,            -- ... and of its body behind it ...
    chopperHalfWidth = 3.75,    -- ... and half the header's width: its traffic entry is the middle of all that
                                -- (measured: a circle about its pose left the header out, unloaders drove into it)
    chopperPlanRadius = 7,      -- m, a standing chopper is an obstacle for planning: all of it (header corners 6.3 m
                                -- from its middle); an unloader's front is the driver's business (yieldFront)
    chopperYieldClearance = 8.5,-- m, an unloader stops for a chopper this close to its way (UnloaderDriver): the
                                -- header's corners (6.3 m from the middle), its own half width and a margin
    chopperObstacleRadius = 7,  -- m, ... and plans round a standing one with this circle (the planner keeps half
                                -- the unloader's width more: about 1 m between the outlines at the header corners)
    ringGap = 40,               -- m, FieldCoordinator.minGap
    contestMargin = 15,         -- m: FieldCoordinator.contestAlong = ringGap - this (never stricter than the gap)
    trafficRadius = 30,         -- m, an unloader only learns about the vehicles this close (no all-pairs work)
    lotCornerClearance = 10,    -- m between the field lot and the headland at the corners of the field
    lotCheckEvery = 5,          -- s: whether the field lot can be used (bays and their way out harvested)
    lotExitBefore = 2,          -- m: the way out of a bay ends this far before the lot's line (the road), facing it
    unloaderFront = 4,          -- m of tractor and wagon in front of an unloader's pose ...
    unloaderRear = 12,          -- ... and behind it: in its bay it stops so that all of it is in the bay
    parkedClearance = 3.5,      -- m: the drivers give way to a parked unloader only this close to their way (its
                                -- outline; the bays leave room between them, measured: a neighbour 4.5 m beside the
                                -- way out held a called unloader in its bay for 30 minutes)
    parkedRadius = 2,           -- m, a parked unloader is kept clear of with circles along its length (the planner
                                -- keeps half the unloader's width more: 0.5 m between the outlines; the bays are
                                -- 4.5 m apart)
    parking = true,             -- the car park; false: only the waiting spots
    -- junctionLot = {origin, along, inward} (ParkingLot): the lot at the junction of the road to the silo
    -- isHarvested(x, z) -> bool (default team.isAllowed): nil = never wait on the headland
    -- headlandWidth (m): the headland that must be harvested beside a waiting spot on it
}

---@param courses table field courses (FieldCourse.generate), one per chopper
---@param params table team (HarvestTeam params), coordinator (FieldCoordinator params), logistics (FieldLogistics
---       params), nav (UnloaderNavigator), unloaders ({id, ...}), boundary (field polygon {x, z}), plus DEFAULTS
function HarvestOperation.new(courses, params)
    local self = setmetatable({}, HarvestOperation)
    for k, v in pairs(HarvestOperation.DEFAULTS) do self[k] = v end
    for k, v in pairs(params) do self[k] = v end
    self.isHarvested = self.isHarvested or (params.team and params.team.isAllowed)
    self.courses = courses
    -- the ends of the rows: there the choppers and their unloaders turn on the headland (and park at the end)
    self.rowEnds = {}
    for _, c in ipairs(courses) do
        local wps = c.waypoints
        for i, wp in ipairs(wps) do
            if wp.section == "row" and (wps[i - 1] == nil or wps[i - 1].rowIndex ~= wp.rowIndex
                    or wps[i + 1] == nil or wps[i + 1].rowIndex ~= wp.rowIndex) then
                table.insert(self.rowEnds, { x = wp.x, z = wp.z, r = (self.headlandWidth or 0) + self.chopperClearance })
            end
        end
    end
    self.teams, self.rates = {}, {}
    for i, c in ipairs(courses) do
        self.teams[i] = HarvestTeam.new(c, params.team)
        self.rates[i] = FillRateEstimator.new()
    end
    -- decided by the user: the gap between the choppers is the one rule, the side rule for their unloaders follows from
    -- it and is never stricter: a side is blocked for another chopper only closer than ringGap - contestMargin along
    local coordinatorParams = { minGap = self.ringGap, contestAlong = self.ringGap - self.contestMargin }
    for k, v in pairs(params.coordinator or {}) do coordinatorParams[k] = v end
    self.coordinator = FieldCoordinator.new(courses, coordinatorParams)
    self.stuck = StuckWatch.new(params.stuck)
    self.logistics = FieldLogistics.new(params.logistics)
    self.drivers, self.order = {}, {}
    for _, id in ipairs(params.unloaders) do
        self.drivers[id] = UnloaderDriver.new(id, params.driver)
        table.insert(self.order, id)
    end
    if self.parking then
        local n = #self.order
        if params.junctionLot then
            local j = params.junctionLot
            self.junctionLot = ParkingLot.new({ origin = j.origin, along = j.along, inward = j.inward, bays = n })
        end
        self.fieldLot = self:fieldLotFor(n, params.junctionLot and params.junctionLot.origin)
    end
    self.passages = NarrowPassages.new()        -- passages only one unloader wide: one direction at a time
    -- the event log (decided by the user): every change of mode of every vehicle, with its reason
    self.events, self.poses = {}, {}
    for i, team in ipairs(self.teams) do
        team.onEvent = function(e) self:addEvent("H" .. i, e) end
    end
    for _, id in ipairs(self.order) do
        self.drivers[id].onEvent = function(e) self:addEvent(id, e) end
    end
    self.time = 0
    return self
end

HarvestOperation.maxEvents = 50000

HarvestOperation.makeWayBehind = 40     -- m: another team's unloader this far behind in the same lane ...
HarvestOperation.makeWayAcross = 4      -- m: ... and this close across: the one beside its chopper makes way
HarvestOperation.makeWayPassed = 10     -- m: until the other one is this far ahead of it (or gone)

--- the side of chopper i whose unloader must make way (decided by the user: beside its chopper in the way of another
--- team's unloader driving up behind it in the same lane, it moves in behind its own chopper), and why; nil if none.
--- Kept until the other one has passed it.
function HarvestOperation:makeWaySide(i, input)
    self.makingWay = self.makingWay or {}
    local cp = self.plan and self.plan.choppers and self.plan.choppers[i]
    local uid = cp and cp.activeId
    local c = input.choppers[i] and input.choppers[i].pose
    local u = uid and input.unloaders[uid] and input.unloaders[uid].pose
    if c == nil or u == nil then
        self.makingWay[i] = nil
        return nil
    end
    local lx, lz = c.dirZ, -c.dirX                      -- GIANTS: the left of the chopper
    local side = ((u.x - c.x) * lx + (u.z - c.z) * lz) > 0 and "left" or "right"
    local kept = self.makingWay[i]
    for _, id in ipairs(self.order) do
        local d = self.drivers[id]
        local v = input.unloaders[id] and input.unloaders[id].pose
        if id ~= uid and v and d.chopperId ~= i then
            local fx, fz = v.dirX or 0, v.dirZ or 1
            local dx, dz = u.x - v.x, u.z - v.z
            local ahead, across = dx * fx + dz * fz, math.abs(dx * fz - dz * fx)
            local sameWay = fx * (u.dirX or 0) + fz * (u.dirZ or 0) > 0.7
            if kept and kept.id == id and kept.uid == uid and across < self.makeWayAcross
                    and ahead > -self.makeWayPassed and ahead < self.makeWayBehind then
                return kept.side, kept.why                       -- until it has passed
            end
            if math.abs(v.speed or 0) > 1 and sameWay and ahead > 0 and ahead < self.makeWayBehind
                    and across < self.makeWayAcross then
                local why = string.format("%s (chopper %s) needs to pass", id, tostring(d.chopperId))
                self.makingWay[i] = { id = id, uid = uid, side = side, why = why }
                return side, why
            end
        end
    end
    self.makingWay[i] = nil
    return nil
end

--- an entry of the event log: e = { kind, from, to, why }, with the time, the vehicle and where it is
function HarvestOperation:addEvent(id, e)
    e.t, e.id = self.time, id
    local p = self.poses[id]
    if p then
        e.x, e.z = p.x, p.z
    end
    if #self.events < self.maxEvents then
        table.insert(self.events, e)
    end
end

--- the lot on the field: on the long side nearest `near` (default: the first boundary point), from that edge into
--- the field, starting where `near` lies along the edge but lotCornerClearance + headlandWidth away from its ends
function HarvestOperation:fieldLotFor(n, near)
    local b = self.boundary
    if b == nil or #b < 3 or n < 1 then
        return nil
    end
    near = near or b[1]
    local cx, cz, longest = 0, 0, 0
    for i, p in ipairs(b) do
        cx, cz = cx + p.x / #b, cz + p.z / #b
        local q = b[i % #b + 1]
        longest = math.max(longest, math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2))
    end
    local best, bestD
    for i, p in ipairs(b) do
        local q = b[i % #b + 1]
        local len = math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2)
        if len >= 0.9 * longest then
            local ax, az = (q.x - p.x) / len, (q.z - p.z) / len
            local s = math.max(0, math.min(len, (near.x - p.x) * ax + (near.z - p.z) * az))
            local d = (p.x + ax * s - near.x) ^ 2 + (p.z + az * s - near.z) ^ 2
            if bestD == nil or d < bestD then
                best, bestD = { p = p, ax = ax, az = az, len = len, s = s }, d
            end
        end
    end
    local e = best
    local nx, nz = -e.az, e.ax
    if (cx - e.p.x) * nx + (cz - e.p.z) * nz < 0 then
        nx, nz = -nx, -nz
    end
    local margin = (self.headlandWidth or 0) + self.lotCornerClearance
    local s = math.max(margin, math.min(e.len - margin - ParkingLot.lengthFor(n), e.s))
    return ParkingLot.new({ origin = { x = e.p.x + e.ax * s, z = e.p.z + e.az * s }, along = { x = e.ax, z = e.az },
                            inward = { x = nx, z = nz }, bays = n })
end

--- the bay of unloader `id`: the one it has, else one in the field lot once that can be driven, else one at the
--- junction (nil: no lot or no free bay)
function HarvestOperation:bayFor(id)
    local bay = (self.junctionLot and self.junctionLot:bayOf(id)) or (self.fieldLot and self.fieldLot:bayOf(id))
    if bay then
        return bay
    end
    if self.fieldLot and not self.fieldLotUsable and self.isHarvested
            and (self.lotCheckedAt == nil or self.time >= self.lotCheckedAt + self.lotCheckEvery) then
        self.lotCheckedAt = self.time
        self.fieldLotUsable = self:fieldLotUsableNow()
    end
    local lot = self.fieldLotUsable and self.fieldLot or self.junctionLot
    return lot and lot:claim(id)
end

local function stopIn(self, bay)
    -- all of tractor and wagon in the bay
    local shift = (self.unloaderRear - self.unloaderFront) / 2
    return { x = bay.x + math.sin(bay.yaw) * shift, z = bay.z + math.cos(bay.yaw) * shift, yaw = bay.yaw }
end

function HarvestOperation:unloaderTurningRadius()
    return (self.nav and self.nav.turningRadius) or 6
end

--- the field lot can be used once its bays and the way out of every bay (out of the bay, the aisle behind them, the
--- curve back to the edge; the unloader's width) lie on harvested ground (measured: bays harvested, the ground
--- behind them not: a called unloader stood in its bay for 26 minutes)
function HarvestOperation:fieldLotUsableNow()
    local lot, ok = self.fieldLot, self.isHarvested
    if not lot:isUsable(ok) then
        return false
    end
    local o, n = lot.origin, lot.inward
    for _, b in ipairs(lot:bays()) do
        for _, p in ipairs(lot:exitPath(b, stopIn(self, b), self:unloaderTurningRadius(), 0)) do
            if (p.x - o.x) * n.x + (p.z - o.z) * n.z >= 0.5 then           -- inside the field
                local rx, rz = math.cos(p.yaw), -math.sin(p.yaw)
                for _, side in ipairs({ -1.5, 0, 1.5 }) do
                    if not ok(p.x + rx * side, p.z + rz * side) then
                        return false
                    end
                end
            end
        end
    end
    return true
end

--- the lot unloader `id` has a bay in
function HarvestOperation:lotOf(id)
    if self.junctionLot and self.junctionLot:bayOf(id) then
        return self.junctionLot
    end
    return self.fieldLot and self.fieldLot:bayOf(id) and self.fieldLot or nil
end

--- it was called away: its bay is free again
function HarvestOperation:freeBay(id)
    if self.junctionLot then self.junctionLot:release(id) end
    if self.fieldLot then self.fieldLot:release(id) end
end

local function poseFrom(p)
    return { x = p.x, z = p.z, dirX = p.dirX, dirZ = p.dirZ, speed = p.speed or 0 }
end

---@param dt number s
---@param input table choppers[i] = {pose = {x, z, dirX, dirZ, speed}, harvested = litres so far},
---       unloaders[id] = {pose, fill (0..1), capacity (l)}
---@return table choppers[i] = command, unloaders[id] = command
function HarvestOperation:update(dt, input)
    self.time = self.time + dt
    local out = { choppers = {}, unloaders = {} }

    for i, c in ipairs(input.choppers) do
        self.poses["H" .. i] = c.pose
    end
    for id, u in pairs(input.unloaders) do
        self.poses[id] = u.pose
    end
    -- 1. the order on the headland rings
    local states = {}
    for i, team in ipairs(self.teams) do
        local p, st = input.choppers[i].pose, team:harvesterState()
        states[i] = { x = p.x, z = p.z, dirX = p.dirX, dirZ = p.dirZ, onHeadland = FieldCoordinator.isOnHeadland(st),
                      rowIndex = st and st.section == "row" and st.rowIndex or nil,
                      isTurning = st and st.isTurning or false }
    end
    for i, limit in pairs(self.coordinator:update(states)) do
        local team = self.teams[i]
        team:setHarvesterLimit(limit.maxSpeed, limit.hold)
        -- decided by the user: beside its chopper in the way of another team's unloader coming up behind it, it moves
        -- in behind its own chopper
        local side, why = self:makeWaySide(i, input)
        team:setBlockedSides(limit.blockLeft or side == "left", limit.blockRight or side == "right",
                side == "left" and why or nil, side == "right" and why or nil)
        local others = {}
        for j, st in ipairs(states) do
            if j ~= i then table.insert(others, { x = st.x, z = st.z }) end
        end
        team:setOtherHarvesters(others)
    end

    -- 2. who serves which chopper
    local choppers = {}
    for i, team in ipairs(self.teams) do
        local c = input.choppers[i]
        self.rates[i]:add(self.time, c.harvested or 0)
        table.insert(choppers, { id = i, fillRate = self.rates[i]:rate(), finished = team:isFinished(),
                                 x = c.pose.x, z = c.pose.z, dirX = c.pose.dirX, dirZ = c.pose.dirZ,
                                 speed = c.pose.speed })
    end
    local nav = self.nav
    local unloaders = {}
    for _, id in ipairs(self.order) do
        local u, d = input.unloaders[id], self.drivers[id]
        table.insert(unloaders, {
            id = id, fill = u.fill, capacity = u.capacity, available = d:isAvailable(), x = u.pose.x, z = u.pose.z,
            eta = function(cid)
                local p = input.choppers[cid].pose
                return nav:eta(u.pose, p)
            end,
            inPosition = function(cid)
                return d.chopperId == cid and d:isInPositionFor(self.teams[cid])
            end,
        })
    end
    local plan = self.logistics:update(choppers, unloaders)
    self.plan = plan

    -- 3. the choppers, each with its active unloader once it is there
    for i, team in ipairs(self.teams) do
        local cp = plan.choppers[i] or {}
        local activeId = cp.activeId
        team:setUnloader(activeId)
        team:setUnloadLimit(cp.speedFactor or 1, cp.mustWait or false)
        local d = activeId and self.drivers[activeId]
        local activePose
        if d and (d:getState() == "following" or d:getState() == "escort") then
            activePose = poseFrom(input.unloaders[activeId].pose)
        end
        local hc, uc = team:update(dt, poseFrom(input.choppers[i].pose), activePose)
        out.choppers[i] = hc
        team.escortCommand = uc
    end

    -- 4. the unloaders
    local vehicles = {}
    for i in ipairs(self.teams) do
        table.insert(vehicles, { key = "c" .. i, pose = input.choppers[i].pose })
    end
    for _, id in ipairs(self.order) do
        table.insert(vehicles, { key = id, pose = input.unloaders[id].pose })
    end
    self:indexVehicles(vehicles)
    for _, id in ipairs(self.order) do
        local d, u = self.drivers[id], input.unloaders[id]
        local role = plan.unloaders[id] or { role = "idle" }
        d.chopperId = role.chopperId
        if role.role ~= "idle" and role.role ~= "reserved" then
            self:freeBay(id)
        end
        local team = role.chopperId and self.teams[role.chopperId]
        local activeId = role.chopperId and plan.choppers[role.chopperId] and plan.choppers[role.chopperId].activeId
        local traffic, obstacles = self:trafficFor(id)
        nav:setObstacles(obstacles, id)
        -- at its standing chopper an unloader makes room for one that cannot get past it
        local chopperPose = role.chopperId and input.choppers[role.chopperId] and input.choppers[role.chopperId].pose
        local makeRoom = role.role == "active" and chopperPose ~= nil and math.abs(chopperPose.speed or 0) < 0.1
                and self:roomWanted(id)
        out.unloaders[id] = d:update({
            pose = poseFrom(u.pose), fill = u.fill, role = role.role, team = team, nav = nav, traffic = traffic,
            activePose = activeId and activeId ~= id and input.unloaders[activeId].pose or nil,
            escortCommand = team and team.escortCommand, dt = dt, makeRoom = makeRoom, passages = self.passages,
            waitingSpot = function(driver) return self:waitingSpotFor(driver, choppers, unloaders) end,
        })
    end
    -- 5. stuck vehicles get unstuck
    self:watchStuck(dt, input, out)
    return out
end

local CALLED = { approaching = true, escort = true, following = true, meeting = true, makingRoom = true }

--- decided by the user: a vehicle that wants to drive and does not move says so ("nothing moves here"), with the
--- one in its way, in the event log; of the two the lower priority makes way (agreed: chopper > full to the silo >
--- called > the others; StuckWatch). A chopper never backs off.
function HarvestOperation:watchStuck(dt, input, out)
    local vehicles = {}
    local function wants(cmd)
        return cmd ~= nil and cmd.allowedToDrive ~= false and (cmd.speed or 0) > 0.1
    end
    for i, c in ipairs(input.choppers) do
        local cmd = out.choppers[i]
        table.insert(vehicles, { key = "H" .. i, pose = c.pose, wants = wants(cmd), rank = StuckWatch.CHOPPER,
                                 backwards = cmd and cmd.moveForwards == false })
    end
    for _, id in ipairs(self.order) do
        local u, d, cmd = input.unloaders[id], self.drivers[id], out.unloaders[id]
        if u then
            local st = d:getState()
            local role = self.plan and self.plan.unloaders and self.plan.unloaders[id]
            -- of two called ones the one for the pipe goes first (measured: the next one stood in its way on the
            -- track, the one for the pipe gave way again and again)
            local rank = st == "toSilo" and 3 or CALLED[st] and (role and role.role == "active" and 2.5 or 2) or 1
            table.insert(vehicles, { key = id, pose = u.pose, wants = wants(cmd), rank = rank,
                                     backwards = cmd and cmd.moveForwards == false })
        end
    end
    local poses = {}
    for _, v in ipairs(vehicles) do
        poses[v.key] = v.pose
        self.poses[v.key] = self.poses[v.key] or v.pose
    end
    for _, r in ipairs(self.stuck:update(dt, vehicles)) do
        self:addEvent(r.stuck, { kind = "stuck", from = "", to = r.blocker or "", why = r.why })
        local d = r.yielder and self.drivers[r.yielder]
        if d then
            local other = r.yielder == r.stuck and r.blocker or r.stuck
            local p = poses[other]
            if p and not d:clearWayFor(other, p) then
                self:addEvent(r.yielder, { kind = "stuck", from = "", to = other,
                                           why = "cannot move away from " .. other .. " here" })
            end
        end
    end
end

--- once per frame: every vehicle's traffic entry (with who it stands for and its priority; choppers ask for more
--- room) in a grid of trafficRadius cells, and the waiting unloaders as obstacles for planning (one list for all)
---@param vehicles table array of { key (unloader id or "c<i>" for chopper i), pose }
function HarvestOperation:indexVehicles(vehicles)
    local cell, grid, entries, obstacles = self.trafficRadius, {}, {}, {}
    for _, v in ipairs(vehicles) do
        local p = v.pose
        local entry = { id = v.key, x = p.x, z = p.z, dirX = p.dirX, dirZ = p.dirZ, speed = p.speed or 0 }
        local other = self.drivers[v.key]
        if other then
            local info = other:trafficInfo()
            entry.blockedBy, entry.priority, entry.givingWayTo = info.blockedBy, info.priority, info.givingWayTo
            local spot = other:waitingSpot()
            if other:getState() == "waiting" and spot and spot.bay then
                entry.clearance = self.parkedClearance
                -- parked: circles along tractor and wagon, so the bays beside it stay free
                local fx, fz = p.dirX or math.sin(p.yaw), p.dirZ or math.cos(p.yaw)
                local r = self.parkedRadius
                local along = self.unloaderFront - r / 2
                while along >= -self.unloaderRear + r / 2 - 1e-9 do
                    table.insert(obstacles, { x = p.x + fx * along, z = p.z + fz * along, r = r, id = v.key })
                    along = along - r
                end
            elseif other:getState() == "waiting" then
                table.insert(obstacles, { x = p.x, z = p.z, r = self.obstacleRadius, id = v.key })
            end
        else
            -- a chopper: the middle of body and header
            local fx, fz = p.dirX or math.sin(p.yaw), p.dirZ or math.cos(p.yaw)
            local mid = (self.chopperFront - self.chopperRear) / 2
            entry.x, entry.z = p.x + fx * mid, p.z + fz * mid
            entry.clearance, entry.radius = self.chopperYieldClearance, self.chopperObstacleRadius
            if math.abs(p.speed or 0) < 0.1 then
                -- standing: the unloaders plan their ways clear of it, with room for their front (measured: a turn
                -- 12 m behind it put the tractor's front into the chopper's rear)
                table.insert(obstacles, { x = entry.x, z = entry.z, r = self.chopperPlanRadius, id = v.key })
            end
        end
        entries[v.key] = entry
        local key = math.floor(p.x / cell) * 65536 + math.floor(p.z / cell)
        grid[key] = grid[key] or {}
        table.insert(grid[key], entry)
    end
    self.grid, self.entries, self.obstacles = grid, entries, obstacles
end

--- does an unloader of another chopper near `id` (within trafficRadius) stand for it or give way to it?
--- (from indexVehicles)
function HarvestOperation:roomWanted(id)
    local mine = self.drivers[id] and self.drivers[id].chopperId
    for _, e in ipairs(self:trafficFor(id)) do
        local other = self.drivers[e.id]
        if (e.blockedBy == id or e.givingWayTo == id) and not (other and mine ~= nil and other.chopperId == mine) then
            return true
        end
    end
    return false
end

--- the traffic around unloader `id`: the other vehicles within trafficRadius (from indexVehicles; with vehicles
--- given, they are indexed first), and the obstacles for planning (the waiting unloaders, its own entry included:
--- the navigator skips it)
---@return table traffic, table obstacles
function HarvestOperation:trafficFor(id, vehicles)
    if vehicles then
        self:indexVehicles(vehicles)
    end
    local me, traffic, cell = self.entries[id], {}, self.trafficRadius
    if me then
        local cx, cz = math.floor(me.x / cell), math.floor(me.z / cell)
        for ix = cx - 1, cx + 1 do
            for iz = cz - 1, cz + 1 do
                for _, e in ipairs(self.grid[ix * 65536 + iz] or {}) do
                    if e ~= me and (e.x - me.x) ^ 2 + (e.z - me.z) ^ 2 <= cell * cell then
                        table.insert(traffic, e)
                    end
                end
            end
        end
    end
    return traffic, self.obstacles
end

--- a waiting spot near the chopper that calls next, apart from the other waiting unloaders: on the harvested
--- headland if there is room, else in the strip (see the header)
function HarvestOperation:waitingSpotFor(driver, choppers, unloaders)
    local role = self.plan and self.plan.unloaders[driver.id]
    local called = role ~= nil and role.role ~= "idle" and role.role ~= "reserved"
    local bay = self.parking and not called and self:bayFor(driver.id)
    if bay then
        local s = stopIn(self, bay)
        s.bay = true
        -- decided by the user: out of the bay forwards, along the aisle, at the end of the lot round to the road
        -- (it ends lotExitBefore m before the line, facing it: from there onto the road is planned like any way)
        s.exit = self:lotOf(driver.id):exitPath(bay, s, self:unloaderTurningRadius(), -self.lotExitBefore)
        return s
    end
    local taken = {}
    for id, d in pairs(self.drivers) do
        if d ~= driver and d:waitingSpot() then
            table.insert(taken, d:waitingSpot())
        end
    end
    -- near the chopper it is reserved for (called further ahead), else near where the chopper that calls next is
    -- now (its straight-line prediction leaves the field too easily)
    local own = driver.chopperId and choppers[driver.chopperId]
    local call = own == nil and self.logistics:nextCaller(choppers, unloaders)
    local caller = own or (call and choppers[call.chopperId])
    local preferred = caller and { x = caller.x, z = caller.z }
    if preferred == nil then
        for _, c in ipairs(choppers) do
            if not c.finished then
                preferred = { x = c.x, z = c.z }
                break
            end
        end
    end
    preferred = preferred or { x = self.boundary[1].x, z = self.boundary[1].z }
    local spot
    if self.isHarvested then
        local avoid = {}
        for _, e in ipairs(self.rowEnds) do
            table.insert(avoid, e)
        end
        for _, c in ipairs(choppers) do
            if not c.finished then
                table.insert(avoid, { x = c.x, z = c.z, r = self.chopperClearance })
            end
        end
        spot = FieldLogistics.headlandWaitingSpot({ boundary = self.boundary, preferred = preferred, taken = taken,
                                                    avoid = avoid, isCleared = self.isHarvested,
                                                    depth = self.headlandWidth, minSpacing = self.waitingSpacing })
    end
    spot = spot or FieldLogistics.waitingSpot({ boundary = self.boundary, preferred = preferred, taken = taken,
                                                stripWidth = self.stripWidth, minSpacing = self.waitingSpacing })
    if spot then
        spot.anyHeading = true          -- it may stand facing either way along the edge
    end
    return spot
end

function HarvestOperation:getTeam(i)
    return self.teams[i]
end

function HarvestOperation:getDriver(id)
    return self.drivers[id]
end

function HarvestOperation:isFinished()
    for _, team in ipairs(self.teams) do
        if not team:isFinished() then
            return false
        end
    end
    return true
end
