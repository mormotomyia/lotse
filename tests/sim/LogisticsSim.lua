--[[
FS25_Lotse - LogisticsSim (test helper)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Several choppers harvest a rectangular field in lands; a pool of unloaders takes the harvest to a silo on the
road (tests/sim/Roads.lua). Closed loop:
  FieldCourse -> HarvestOperation (mod code: teams, field coordinator, logistics, unloader drivers, navigator)
  -> commands -> SimVehicle (choppers and unloaders)
Only physics, the field, the road and the silo are simulated here; every decision is made by HarvestOperation.
  * the field: a 1 m grid of cells the choppers' headers have cut
  * the pipe: while the chopper cuts, the crop goes to the unloader its pipe reaches (beside it, or behind it in its
    lane); with none there it falls to the ground (measured)
  * fill: an unloader is full after fullAfter m of harvesting at the pipe
  * the silo: an unloader standing in a bay is emptied in unloadTime s
Measured for features/field_logistics.feature (see LogisticsSim.run).
]]

for _, f in ipairs({ "course/CourseGeometry", "course/HeadlandPlan", "course/CourseCoverage", "course/ConflictChecker",
                     "course/FieldCourse", "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath",
                     "drive/HarvesterDriver", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "drive/PathFollower", "drive/FieldPathPlanner", "harvest/UnloaderTurnPlanner",
                     "harvest/HarvestTeam", "harvest/FieldCoordinator", "harvest/FillRateEstimator",
                     "harvest/UnloaderCoordinator", "harvest/FieldLogistics", "road/RoadNetwork", "road/RoadDriver",
                     "harvest/UnloaderNavigator", "harvest/UnloaderDriver", "harvest/HarvestOperation" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")
dofile(ROOT .. "/tests/sim/Roads.lua")

LogisticsSim = {}

LogisticsSim.DEFAULTS = {
    width = 600, height = 200,      -- m
    nChoppers = 3,
    nUnloaders = 15,
    nHeadlands = 3,
    workingWidth = 7.5,
    workingSpeed = 12 / 3.6,
    turnSpeed = 10 / 3.6,
    harvesterTurningRadius = 3.5,
    unloaderTurningRadius = 6.0,
    capacity = 40000,               -- l
    fullAfter = 400,                -- m of harvesting fill one unloader
    unloadTime = 60,                -- s at the silo
    siloDistance = 2000,            -- m
    strip = 5,                      -- m between field and road
    offField = 10,                  -- m outside the field an unloader may make room at a corner
    unloaderStartBack = 12,         -- m, the first unloader of each chopper starts this far behind it
    roadBand = 12,                  -- m outside the field: strip and both lanes
    dt = 0.05,
    maxTime = 3 * 3600,
    sampleEvery = nil,              -- s, record positions for the animation
    -- where the pipe reaches (chopper frame, m): beside it or behind it in its lane
    pipeBesideAlong = { -9, 4 }, pipeBesideLateral = { 4, 12.5 }, pipeBehindAlong = { -17, -7 }, pipeBehindLateral = 3.5,
}

local function cellKey(ix, iz)
    return ix * 100000 + iz
end

---@param opts table|nil overrides of LogisticsSim.DEFAULTS
---@return table result (see the end of the function)
function LogisticsSim.run(opts)
    local o = {}
    for k, v in pairs(LogisticsSim.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    local W, H = o.width, o.height
    local boundary = { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = 0, z = H } }
    local courses = assert(FieldCourse.generate({
        boundary = boundary, workingWidth = o.workingWidth, headerWidth = o.workingWidth, nVehicles = o.nChoppers,
        nHeadlands = o.nHeadlands, turningRadius = o.harvesterTurningRadius }))
    local roads = SimRoads.ring(W, H, { strip = o.strip, siloDistance = o.siloDistance })

    -- the field
    local cutAt = {}
    local function outside(x, z)
        return math.max(0 - x, x - W, 0 - z, z - H, 0)
    end
    local function isHarvested(x, z)
        -- a point on the far edges (x = W or z = H) belongs to the last cell inside, not to one outside the field
        return outside(x, z) == 0
                and cutAt[cellKey(math.min(math.floor(x), W - 1), math.min(math.floor(z), H - 1))] ~= nil
    end
    local function teamDrivable(x, z)
        local out = outside(x, z)
        return (out > 0 and out <= o.offField) or isHarvested(x, z)
    end
    local function navDrivable(x, z)
        local out = outside(x, z)
        return (out > 0 and out <= o.roadBand) or isHarvested(x, z)
    end
    -- road nodes in a 5 m grid: is a point on the road, and which way does its lane go
    local net, roadGrid = roads.network, {}
    for id, n in pairs(net.nodes) do
        local k = cellKey(math.floor(n.x / 5) + 1000, math.floor(n.z / 5) + 1000)
        roadGrid[k] = roadGrid[k] or {}
        table.insert(roadGrid[k], id)
    end
    local function nearestRoadNode(x, z)
        local best, bestD = nil, math.huge
        local cx, cz = math.floor(x / 5) + 1000, math.floor(z / 5) + 1000
        for ix = cx - 1, cx + 1 do
            for iz = cz - 1, cz + 1 do
                for _, id in ipairs(roadGrid[cellKey(ix, iz)] or {}) do
                    local n = net.nodes[id]
                    local d = (n.x - x) ^ 2 + (n.z - z) ^ 2
                    if d < bestD then best, bestD = id, d end
                end
            end
        end
        return best, math.sqrt(bestD)
    end
    local nodeDir = {}
    local function laneDir(id)
        if nodeDir[id] == nil then
            local out = net.outEdges[id] and net.outEdges[id][1]
            local a, b = net.nodes[id], out and net.nodes[out.to]
            if b == nil then
                local into = net.inEdges[id] and net.inEdges[id][1]
                a, b = net.nodes[into.from], net.nodes[id]
            end
            local l = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
            nodeDir[id] = { (b.x - a.x) / l, (b.z - a.z) / l }
        end
        return nodeDir[id][1], nodeDir[id][2]
    end
    local bays = {}
    for _, id in ipairs(roads.siloBays) do
        table.insert(bays, net.nodes[id])
    end
    local siloZ = bays[1].z

    local nav = UnloaderNavigator.new({
        network = net, siloTargets = roads.siloBays, candidates = roads.ringNodes, isNearLane = roads.isNearLane,
        isDrivable = navDrivable, turningRadius = o.unloaderTurningRadius,
        isOnFieldOrStrip = function(x, z) return outside(x, z) <= o.strip end,
        bounds = { minX = -o.roadBand - 1, minZ = -o.roadBand - 1, maxX = W + o.roadBand + 1, maxZ = H + o.roadBand + 1 },
    })
    local ids = {}
    for k = 1, o.nUnloaders do
        ids[k] = "A" .. k
    end
    local op = HarvestOperation.new(courses, {
        team = { driver = { turningRadius = o.harvesterTurningRadius, turnRadiusMargin = 1.0, workingSpeed = o.workingSpeed,
                            turnSpeed = o.turnSpeed, maxLateralAcceleration = 2.5 },
                 unloaderTurningRadius = o.unloaderTurningRadius, isAllowed = isHarvested, isDrivable = teamDrivable },
        nav = nav, unloaders = ids, boundary = boundary, stripWidth = o.strip,
    })

    local choppers = {}
    for v, c in ipairs(courses) do
        local a, b = c.waypoints[1], c.waypoints[2]
        choppers[v] = { course = c, harvested = 0,
                        h = SimVehicle.new({ x = a.x, z = a.z, yaw = math.atan2(b.x - a.x, b.z - a.z), wheelbase = 3.5,
                                             maxSteeringAngle = math.atan(3.5 / o.harvesterTurningRadius), maxSpeed = 6 }) }
    end
    -- the unloaders come from the farm: they start in a column on the silo road's lane toward the field, 20 m apart
    local units = {}
    local inLane = roads.lanes.siloIn
    local laneEnd = net.nodes[inLane[#inLane]]
    -- ... except one per chopper: entering the field is not simulated (an inner chopper starts enclosed by standing
    -- crop), it starts unloaderStartBack behind its chopper, as in FieldSim
    for k, id in ipairs(ids) do
        local x, z, yaw = laneEnd.x, laneEnd.z - 10 - 20 * (k - 1 - #courses), 0
        if k <= #courses then
            local a, b = courses[k].waypoints[1], courses[k].waypoints[2]
            yaw = math.atan2(b.x - a.x, b.z - a.z)
            x, z = a.x - math.sin(yaw) * o.unloaderStartBack, a.z - math.cos(yaw) * o.unloaderStartBack
        end
        units[id] = { id = id, fill = 0, unloadedAt = {}, visits = 0,
                      v = SimVehicle.new({ x = x, z = z, yaw = yaw, wheelbase = 3,
                                           maxSteeringAngle = math.atan(3 / o.unloaderTurningRadius),
                                           maxSpeed = 40 / 3.6, acceleration = 1.5, deceleration = 3 }) }
    end

    local m = {
        cropTime = {}, wrongWay = 0, offRoad = 0, offRoadAt = nil, minSameLane = math.huge, sameLaneAt = nil,
        maxStandOnRoad = 0, standOnRoadAt = nil, maxSiloWait = 0, waitingOutside = 0, waitingOutsideAt = nil,
        minWaitingGap = math.huge, minOnField = math.huge, minOnFieldAt = nil, calls = {}, leftNotFull = {},
        maxHandoverGap = 0, lost = 0, choppersWaiting = 0, trips = 0, siloQueue = {},
    }
    for _, id in ipairs(ids) do m.cropTime[id] = 0 end
    local stand, prevState, calledAt, siloWait, gapRun = {}, {}, {}, {}, {}
    for v = 1, #courses do gapRun[v] = 0 end

    local function pose(veh)
        return { x = veh.x, z = veh.z, dirX = math.sin(veh.yaw), dirZ = math.cos(veh.yaw), speed = veh.speed }
    end
    --- the unloader the chopper's pipe reaches, nil if none
    local function underPipe(h)
        local fx, fz = math.sin(h.yaw), math.cos(h.yaw)
        local best, bestD
        for _, id in ipairs(ids) do
            local u = units[id].v
            local dx, dz = u.x - h.x, u.z - h.z
            local along, lateral = dx * fx + dz * fz, math.abs(dx * fz - dz * fx)
            local beside = along >= o.pipeBesideAlong[1] and along <= o.pipeBesideAlong[2]
                    and lateral >= o.pipeBesideLateral[1] and lateral <= o.pipeBesideLateral[2]
            local behind = along >= o.pipeBehindAlong[1] and along <= o.pipeBehindAlong[2] and lateral <= o.pipeBehindLateral
            if (beside or behind) and units[id].fill < 1 then
                local d = dx * dx + dz * dz
                if best == nil or d < bestD then best, bestD = id, d end
            end
        end
        return best
    end

    local dt, t = o.dt, 0
    local samples, nextSample = {}, 0
    while t < o.maxTime do
        local input = { choppers = {}, unloaders = {} }
        for v, c in ipairs(choppers) do
            input.choppers[v] = { pose = pose(c.h), harvested = c.harvested }
        end
        for _, id in ipairs(ids) do
            input.unloaders[id] = { pose = pose(units[id].v), fill = units[id].fill, capacity = o.capacity }
        end
        local out = op:update(dt, input)
        for v, c in ipairs(choppers) do
            local before = c.h:getPose()
            c.h:step(dt, out.choppers[v])
            local st = op:getTeam(v):harvesterState()
            local d = math.sqrt((c.h.x - before.x) ^ 2 + (c.h.z - before.z) ^ 2)
            if st and st.isWorking and d > 1e-4 then             -- also while it creeps
                local half = o.workingWidth / 2
                local fx, fz = math.sin(c.h.yaw), math.cos(c.h.yaw)
                for off = -half + 0.25, half - 0.25, 0.5 do
                    local cx, cz = c.h.x + fz * off, c.h.z - fx * off
                    if outside(cx, cz) == 0 then
                        cutAt[cellKey(math.floor(cx), math.floor(cz))] = true
                    end
                end
                local litres = o.capacity * d / o.fullAfter
                c.harvested = c.harvested + litres
                local id = underPipe(c.h)
                if id then
                    local u = units[id]
                    local room = (1 - u.fill) * o.capacity
                    m.lost = m.lost + math.max(0, litres - room)    -- more than fits is lost
                    u.fill = math.min(1, u.fill + litres / o.capacity)
                    gapRun[v] = 0
                else
                    m.lost = m.lost + litres
                    gapRun[v] = gapRun[v] + d
                    m.maxHandoverGap = math.max(m.maxHandoverGap, gapRun[v])
                end
            end
            if not op:getTeam(v):isFinished() and not op:getTeam(v):isWaiting() and c.h.speed < 0.05 then
                m.choppersWaiting = m.choppersWaiting + dt
            end
        end
        for _, id in ipairs(ids) do
            units[id].v:step(dt, out.unloaders[id])
        end
        t = t + dt

        -- the silo and the measurements
        local waitingPoses = {}
        for _, id in ipairs(ids) do
            local u, d = units[id], op:getDriver(id)
            local x, z, speed = u.v.x, u.v.z, math.abs(u.v.speed)
            local state = d:getState()
            local out = outside(x, z)
            -- unloading in a bay
            local inBay = false
            for _, b in ipairs(bays) do
                if (x - b.x) ^ 2 + (z - b.z) ^ 2 < 9 then inBay = true end
            end
            if inBay and speed < 0.3 and u.fill > 0 then
                u.fill = math.max(0, u.fill - dt / o.unloadTime)
            end
            -- waiting at the silo for another unloader (stopped near the silo, not unloading)
            local nearSilo = z < siloZ + 80
            if nearSilo and speed < 0.1 and not inBay then
                siloWait[id] = (siloWait[id] or 0) + dt
                m.maxSiloWait = math.max(m.maxSiloWait, siloWait[id])
            elseif speed > 0.5 then
                siloWait[id] = 0
            end
            -- where it drives
            if out == 0 then
                if not cutAt[cellKey(math.floor(x), math.floor(z))] then
                    m.cropTime[id] = m.cropTime[id] + dt
                end
            elseif out > o.strip then
                local node, dist = nearestRoadNode(x, z)
                if node == nil or dist > 3 then
                    if out > o.roadBand then
                        m.offRoad = m.offRoad + dt
                        m.offRoadAt = m.offRoadAt or { t = t, id = id, x = x, z = z }
                    end
                else
                    local lx, lz = laneDir(node)
                    if speed > 1 and math.sin(u.v.yaw) * lx + math.cos(u.v.yaw) * lz < -0.5 then
                        m.wrongWay = m.wrongWay + dt
                    end
                    -- standing on the road (not in the silo area, where the queue is measured)
                    if speed < 0.1 and not nearSilo then
                        stand[id] = (stand[id] or 0) + dt
                        if stand[id] > m.maxStandOnRoad then
                            m.maxStandOnRoad, m.standOnRoadAt = stand[id], { t = t, id = id, x = x, z = z, state = state }
                        end
                    else
                        stand[id] = 0
                    end
                end
            end
            if out <= o.strip or speed >= 0.1 then
                if out <= o.strip then stand[id] = 0 end
            end
            -- roles: called -> at the chopper; left the chopper only full
            local prev = prevState[id]
            if prev ~= state then
                if (state == "approaching") and (prev == "waiting" or prev == "toWaiting" or prev == "empty" or prev == nil) then
                    calledAt[id] = t
                end
                if (state == "following" or state == "escort") and calledAt[id] then
                    table.insert(m.calls, t - calledAt[id])
                    calledAt[id] = nil
                end
                if state == "toSilo" then
                    m.trips = m.trips + 1
                    local chopper = prev and d.chopperId and op:getTeam(d.chopperId)
                    if u.fill < 0.95 and not (chopper and chopper:isFinished()) then
                        table.insert(m.leftNotFull, { t = t, id = id, fill = u.fill })
                    end
                end
                prevState[id] = state
            end
            if state == "waiting" then
                table.insert(waitingPoses, { x = x, z = z, id = id })
                local onHeadland = out == 0 and cutAt[cellKey(math.floor(x), math.floor(z))]
                if not ((out > 0 and out <= o.strip) or onHeadland) then
                    m.waitingOutside = m.waitingOutside + dt
                    m.waitingOutsideAt = m.waitingOutsideAt or { t = t, id = id, x = x, z = z }
                end
            end
        end
        for i = 1, #waitingPoses do
            for j = i + 1, #waitingPoses do
                local a, b = waitingPoses[i], waitingPoses[j]
                m.minWaitingGap = math.min(m.minWaitingGap, math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2))
            end
        end
        -- pairs of unloaders: on the field 15 m apart (except the two at one chopper's handover), on the road the
        -- same lane 15 m apart
        for i = 1, #ids do
            local a, da = units[ids[i]].v, op:getDriver(ids[i])
            for j = i + 1, #ids do
                local b, db = units[ids[j]].v, op:getDriver(ids[j])
                local dist = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
                if dist < 15 then
                    if outside(a.x, a.z) == 0 and outside(b.x, b.z) == 0 then
                        local handover = da.chopperId ~= nil and da.chopperId == db.chopperId
                        if not handover and dist < m.minOnField then
                            m.minOnField, m.minOnFieldAt = dist, { t = t, a = ids[i], b = ids[j], x = a.x, z = a.z,
                                                                  sa = da:getState(), sb = db:getState() }
                        end
                    elseif outside(a.x, a.z) > o.strip and outside(b.x, b.z) > o.strip then
                        local same = math.sin(a.yaw) * math.sin(b.yaw) + math.cos(a.yaw) * math.cos(b.yaw) > 0.87
                        local inBays = a.z < siloZ + 60 and b.z < siloZ + 60
                        if same and not inBays and dist < m.minSameLane then
                            m.minSameLane, m.sameLaneAt = dist, { t = t, a = ids[i], b = ids[j], x = a.x, z = a.z }
                        end
                    end
                end
            end
        end

        if o.sampleEvery and t >= nextSample then
            nextSample = nextSample + o.sampleEvery
            local row = { t = t, c = {}, u = {} }
            for v, c in ipairs(choppers) do
                local st = op:getTeam(v):harvesterState()
                table.insert(row.c, { x = c.h.x, z = c.h.z, yaw = c.h.yaw, cutting = st and st.isWorking and c.h.speed > 0.5 })
            end
            for _, id in ipairs(ids) do
                local u, d = units[id], op:getDriver(id)
                table.insert(row.u, { x = u.v.x, z = u.v.z, yaw = u.v.yaw, fill = u.fill, state = d:getState(),
                                      chopper = d.chopperId })
            end
            table.insert(samples, row)
        end
        if op:isFinished() then
            local home = true
            for _, id in ipairs(ids) do
                if units[id].fill > 0.05 then home = false end
            end
            if home then break end
        end
    end

    local cells, harvested = 0, 0
    for ix = 0, W - 1 do
        for iz = 0, H - 1 do
            cells = cells + 1
            if cutAt[cellKey(ix, iz)] then harvested = harvested + 1 end
        end
    end
    local meanCall = 0
    for _, c in ipairs(m.calls) do meanCall = meanCall + c / #m.calls end
    m.meanCall = #m.calls > 0 and meanCall or nil
    m.maxCrop = 0
    for _, c in pairs(m.cropTime) do m.maxCrop = math.max(m.maxCrop, c) end
    return { time = t, harvested = harvested / cells, m = m, samples = samples, roads = roads, courses = courses,
             W = W, H = H, finished = op:isFinished() }
end
