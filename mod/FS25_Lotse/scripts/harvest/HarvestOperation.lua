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
  4. every unloader: UnloaderDriver with its role, waiting spots from FieldLogistics.waitingSpot near the chopper
     that calls next, unloaders waiting in the strip are kept clear of when planning
]]

HarvestOperation = {}
HarvestOperation.__index = HarvestOperation

HarvestOperation.DEFAULTS = {
    stripWidth = 5,             -- m between field edge and road
    waitingSpacing = 15,        -- m between waiting unloaders
    obstacleRadius = 5,         -- m, a waiting unloader is kept this clear of when planning
    ringGap = 40,               -- m, FieldCoordinator.minGap
}

---@param courses table field courses (FieldCourse.generate), one per chopper
---@param params table team (HarvestTeam params), coordinator (FieldCoordinator params), logistics (FieldLogistics
---       params), nav (UnloaderNavigator), unloaders ({id, ...}), boundary (field polygon {x, z}), plus DEFAULTS
function HarvestOperation.new(courses, params)
    local self = setmetatable({}, HarvestOperation)
    for k, v in pairs(HarvestOperation.DEFAULTS) do self[k] = v end
    for k, v in pairs(params) do self[k] = v end
    self.teams, self.rates = {}, {}
    for i, c in ipairs(courses) do
        self.teams[i] = HarvestTeam.new(c, params.team)
        self.rates[i] = FillRateEstimator.new()
    end
    local coordinatorParams = { minGap = self.ringGap }
    for k, v in pairs(params.coordinator or {}) do coordinatorParams[k] = v end
    self.coordinator = FieldCoordinator.new(courses, coordinatorParams)
    self.logistics = FieldLogistics.new(params.logistics)
    self.drivers, self.order = {}, {}
    for _, id in ipairs(params.unloaders) do
        self.drivers[id] = UnloaderDriver.new(id, params.driver)
        table.insert(self.order, id)
    end
    self.time = 0
    return self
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

    -- 1. the order on the headland rings
    local states = {}
    for i, team in ipairs(self.teams) do
        local p, st = input.choppers[i].pose, team:harvesterState()
        states[i] = { x = p.x, z = p.z, dirX = p.dirX, dirZ = p.dirZ, onHeadland = st == nil or st.section == "headland" }
    end
    for i, limit in pairs(self.coordinator:update(states)) do
        local team = self.teams[i]
        team:setHarvesterLimit(limit.maxSpeed, limit.hold)
        team:setBlockedSides(limit.blockLeft, limit.blockRight)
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
            id = id, fill = u.fill, capacity = u.capacity, available = d:isAvailable(),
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
    for _, id in ipairs(self.order) do
        local d, u = self.drivers[id], input.unloaders[id]
        local role = plan.unloaders[id] or { role = "idle" }
        d.chopperId = role.chopperId
        local team = role.chopperId and self.teams[role.chopperId]
        local activeId = role.chopperId and plan.choppers[role.chopperId] and plan.choppers[role.chopperId].activeId
        local traffic, obstacles = {}, {}
        for _, v in ipairs(vehicles) do
            if v.key ~= id then
                local p = v.pose
                table.insert(traffic, { x = p.x, z = p.z, dirX = p.dirX, dirZ = p.dirZ, speed = p.speed or 0 })
                local other = self.drivers[v.key]
                if other and other:getState() == "waiting" then
                    table.insert(obstacles, { x = p.x, z = p.z, r = self.obstacleRadius })
                end
            end
        end
        nav:setObstacles(obstacles)
        out.unloaders[id] = d:update({
            pose = poseFrom(u.pose), fill = u.fill, role = role.role, team = team, nav = nav, traffic = traffic,
            activePose = activeId and activeId ~= id and input.unloaders[activeId].pose or nil,
            escortCommand = team and team.escortCommand,
            waitingSpot = function(driver) return self:waitingSpotFor(driver, choppers, unloaders) end,
        })
    end
    return out
end

--- a waiting spot in the strip near the chopper that calls next, apart from the other waiting unloaders
function HarvestOperation:waitingSpotFor(driver, choppers, unloaders)
    local taken = {}
    for id, d in pairs(self.drivers) do
        if d ~= driver and d:waitingSpot() then
            table.insert(taken, d:waitingSpot())
        end
    end
    -- near where the chopper that calls next is now (its straight-line prediction leaves the field too easily)
    local call = self.logistics:nextCaller(choppers, unloaders)
    local caller = call and choppers[call.chopperId]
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
    local spot = FieldLogistics.waitingSpot({ boundary = self.boundary, preferred = preferred, taken = taken,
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
