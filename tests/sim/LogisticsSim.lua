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
                     "harvest/NarrowPassages", "harvest/UnloaderNavigator", "harvest/ParkingLot", "harvest/ApproachStrategies", "harvest/UnloaderDriver", "harvest/FieldTraffic", "drive/TrailerReverser",
                     "harvest/HarvestOperation" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")
dofile(ROOT .. "/tests/sim/Roads.lua")
dofile(ROOT .. "/tests/sim/Loss.lua")
dofile(ROOT .. "/tests/sim/Bodies.lua")
dofile(ROOT .. "/tests/sim/Trailer.lua")

LogisticsSim = {}

LogisticsSim.DEFAULTS = {
    width = 600, height = 200,      -- m
    nChoppers = 3,
    nUnloaders = 15,
    nHeadlands = 3,
    workingWidth = 7.5,
    workingSpeed = 15 / 3.6,        -- (decided by the user, 2026-12-06: 15 km/h)
    hitchOffset = 1.5,              -- m behind the tractor's rear axle: the trailer (decided by the user, 2026-12-07)
    drawbarLength = 6,              -- m from the hitch to the trailer's axle
    maxArticulation = math.rad(60), -- beyond this the rig jackknifes
    turnSpeed = 10 / 3.6,
    harvesterTurningRadius = 3.5,
    unloaderTurningRadius = 6.0,    -- the tractor's (its steering); the rig with its trailer plans with ...
    rigTurningRadius = 10.0,        -- ... this: tighter forwards the 6 m drawbar's trailer turns more than 45 degrees
    capacity = 60000,               -- l (decided by the user: 60 m^3 wagons)
    fullAfter = 600,                -- m of harvesting fill one unloader (the same crop per metre as before)
    unloadTime = 30,                -- s at the silo (decided by the user)
    roadSpeed = 50 / 3.6,           -- m/s, the unloaders on the road (decided by the user: 50 km/h)
    siloDistance = 2000,            -- m
    strip = 5,                      -- m between field and road
    offField = 10,                  -- m outside the field an unloader may make room at a corner
    unloaderStartBack = 12,         -- m, the first unloader of each chopper starts this far behind it
    roadBand = 12,                  -- m outside the field: strip and both lanes
    shoulder = 4,                   -- m of grass beside the road, outside the ring and along the silo road
                                    -- (tests/sim/Roads.lua; decided by the user, 2026-12-07)
    parking = true,                 -- the car park (HarvestOperation); false: the waiting spots only
    lotGap = 4,                     -- m east of the turn from the far lane into the silo road: the junction lot
    lotYard = 15,                   -- m of open ground round the junction lot (to get in and out forwards)
    dt = 0.05,
    maxTime = 3 * 3600,
    sampleEvery = nil,              -- s, record positions for the animation
    -- where the pipe reaches (chopper frame, m): beside it or behind it in its lane
    -- where the pipe reaches the trailer (beside: as the unloader before trailers; behind: over the tractor)
    pipeBesideAlong = { -9, 4 }, pipeBesideLateral = { 4, 12.5 }, pipeBehindAlong = { -24.5, -14.5 }, pipeBehindLateral = 3.5,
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
    local roads = SimRoads.ring(W, H, { strip = o.strip, siloDistance = o.siloDistance, speedLimit = o.roadSpeed,
                                        shoulder = o.shoulder })
    -- a shoulder is grass beside the road: drivable, but neither road nor beside the road (the measurements)
    local isShoulder = roads.isShoulder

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
        return (out > 0 and out <= o.offField) or isHarvested(x, z) or isShoulder(x, z)
    end
    -- the car park at the junction (the map's ground, decided by the user): beside the ring road, outside it, just
    -- east of the turn into the silo road; the bays face away from the road, the yard round them is open ground
    local junctionLot, inYard
    if o.parking then
        local lotX = roads.siloX + roads.laneWidth / 2 + SimRoads.DEFAULTS.turnRadius + o.lotGap
        junctionLot = { origin = { x = lotX, z = -o.roadBand - 1 }, along = { x = 1, z = 0 }, inward = { x = 0, z = -1 } }
        local len = ParkingLot.lengthFor(o.nUnloaders)
        local depth = ParkingLot.new({ origin = junctionLot.origin, along = junctionLot.along,
                                       inward = junctionLot.inward, bays = 1 }):depth()
        local yard = { minX = lotX - 2, maxX = lotX + len + o.lotYard, minZ = -o.roadBand - 1 - depth - o.lotYard,
                       maxZ = -o.roadBand }
        inYard = function(x, z)
            return x >= yard.minX and x <= yard.maxX and z >= yard.minZ and z <= yard.maxZ
        end
        o.yard = yard
    else
        inYard = function() return false end
    end
    local function navDrivable(x, z)
        local out = outside(x, z)
        return (out > 0 and out <= o.roadBand) or isHarvested(x, z) or inYard(x, z) or isShoulder(x, z)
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

    local edge = o.roadBand + roads.shoulder        -- m outside the field: the shoulder's outer edge
    local nav = UnloaderNavigator.new({
        network = net, siloTargets = roads.siloBays, candidates = roads.ringNodes, isNearLane = roads.isNearLane,
        isDrivable = navDrivable, turningRadius = o.rigTurningRadius, roadSpeed = o.roadSpeed,
        tractorTurningRadius = o.unloaderTurningRadius,
        trailer = true,                 -- every unloader pulls a trailer (decided by the user, 2026-12-07)
        road = { maxSpeed = o.roadSpeed },
        isOnFieldOrStrip = function(x, z) return outside(x, z) <= o.strip or inYard(x, z) end,
        isOnField = function(x, z) return outside(x, z) <= o.strip end,
        -- the field's surroundings up to the shoulder's outer edge (the silo road's shoulders are beyond them)
        bounds = { minX = -edge - 1, minZ = math.min(-edge - 1, o.yard and o.yard.minZ - 1 or 0),
                   maxX = W + edge + 1, maxZ = H + edge + 1 },
    })
    local ids = {}
    for k = 1, o.nUnloaders do
        ids[k] = "A" .. k
    end
    local op = HarvestOperation.new(courses, {
        team = { driver = { turningRadius = o.harvesterTurningRadius, turnRadiusMargin = 1.0, workingSpeed = o.workingSpeed,
                            turnSpeed = o.turnSpeed, maxLateralAcceleration = 2.5 },
                 unloaderTurningRadius = o.rigTurningRadius, isAllowed = isHarvested, isDrivable = teamDrivable,
                 rigOffset = o.hitchOffset + o.drawbarLength },      -- the pipe fills the trailer
        nav = nav, unloaders = ids, boundary = boundary, stripWidth = o.strip, isHarvested = isHarvested,
        headlandWidth = HeadlandPlan.adjustHeadlandCount(o.nHeadlands, o.nChoppers) * o.workingWidth,
        parking = o.parking, junctionLot = junctionLot,
        driver = o.approach and { approach = o.approach } or nil,      -- ApproachStrategies, to compare them
        rig = { hitchOffset = o.hitchOffset, drawbarLength = o.drawbarLength },   -- the trailer (reversing)
    })
    --- the bay unloader `id` has (car park), nil if none
    local function bayOf(id)
        return (op.junctionLot and op.junctionLot:bayOf(id)) or (op.fieldLot and op.fieldLot:bayOf(id))
    end
    --- does unloader `id` stand in its bay (where the mod sent it: all of it in the bay)?
    local function parked(id, x, z)
        local s = bayOf(id) and op:getDriver(id):waitingSpot()
        return s ~= nil and s.bay == true and (x - s.x) ^ 2 + (z - s.z) ^ 2 < 9
    end

    local choppers = {}
    for v, c in ipairs(courses) do
        local a, b = c.waypoints[1], c.waypoints[2]
        choppers[v] = { course = c, harvested = 0,
                        h = SimVehicle.new({ x = a.x, z = a.z, yaw = math.atan2(b.x - a.x, b.z - a.z), wheelbase = 3.5,
                                             maxSteeringAngle = math.atan(3.5 / o.harvesterTurningRadius), maxSpeed = 6 }) }
    end
    -- where they start (set up like on the farm, decided by the user: sensibly at the corner where the choppers
    -- start side by side outside the field): one per chopper right behind it, within the strip and the road; the others
    -- parked in their bays at the junction (with the car park), else the
    -- others in a column on the near lane along the field edge beside them, 20 m apart, facing the corner
    local units = {}
    local first = courses[1].waypoints
    local dx, dz = first[2].x - first[1].x, first[2].z - first[1].z
    local dl = math.sqrt(dx * dx + dz * dz)
    dx, dz = dx / dl, dz / dl                                   -- into the field
    local ex, ez = dz, -dx                                      -- along the edge, towards the field's middle
    if (W / 2 - first[1].x) * ex + (H / 2 - first[1].z) * ez < 0 then
        ex, ez = -ex, -ez
    end
    local lastStart = courses[#courses].waypoints[1]
    local along0 = (lastStart.x - first[1].x) * ex + (lastStart.z - first[1].z) * ez
    local back = 9                  -- behind its chopper, outlines 1 m apart (chopper 4 m behind, tractor 4 m ahead)
    for k, id in ipairs(ids) do
        local x, z, yaw
        if k <= #courses then
            local s = courses[k].waypoints[1]
            x, z, yaw = s.x - dx * back, s.z - dz * back, math.atan2(dx, dz)
        elseif op.junctionLot then
            -- with the car park they start parked in their bays at the junction (as on a farm)
            local d = op:getDriver(id)
            local s = op:waitingSpotFor(d, {}, {})
            x, z, yaw = s.x, s.z, s.yaw
            d.state, d.spot = "waiting", s
        else
            local along = along0 + 20 * (k - #courses)
            local out = 1.75 + o.strip - FieldCourse.DEFAULTS.startOutside   -- from the choppers' start out to the near lane
            x = first[1].x + ex * along - dx * out
            z = first[1].z + ez * along - dz * out
            yaw = math.atan2(-ex, -ez)
        end
        units[id] = { id = id, fill = 0, unloadedAt = {}, visits = 0,
                      v = SimVehicle.new({ x = x, z = z, yaw = yaw, wheelbase = 3,
                                           maxSteeringAngle = math.atan(3 / o.unloaderTurningRadius),
                                           maxSpeed = o.roadSpeed, acceleration = 1.5, deceleration = 3 }) }
        -- physics (decided by the user, 2026-12-07): every unloader pulls a one-axle trailer (tests/sim/Trailer.lua)
        units[id].trailer = SimTrailer.new({ tractor = units[id].v, hitchOffset = o.hitchOffset,
                                             drawbarLength = o.drawbarLength, maxArticulation = o.maxArticulation })
    end

    local m = {
        cropTime = {}, wrongWay = 0, offRoad = 0, offRoadAt = nil, minSameLane = math.huge, sameLaneAt = nil,
        maxStandOnRoad = 0, standOnRoadAt = nil, maxSiloWait = 0, waitingOutside = 0, waitingOutsideAt = nil,
        minWaitingGap = math.huge, minOnField = math.huge, minOnFieldAt = nil, calls = {}, leftNotFull = {},
        maxHandoverGap = 0, lost = 0, choppersWaiting = 0, trips = 0, siloQueue = {},
        maxRound = 0, roundAt = nil,    -- degrees driven round the field on the road in one go (and where)
        waitingNotInBay = 0, waitingNotInBayAt = nil,   -- s waiting (not called) anywhere but in its bay
        parkedField = 0, parkedJunction = 0,            -- s parked in a bay on the field / at the junction
        maxTrafficWait = 0, trafficWaitAt = nil,        -- s the longest one stood for another (FieldTraffic)
        backToRoad = 0, backToRoadAt = nil,             -- called unloaders back onto the road from the field/strip
        maxArticulation = 0, articulationAt = nil,      -- rad, the largest angle between tractor and trailer
        jackknifed = 0, jackknifeAt = nil,              -- s beyond the largest articulation
        reversed = 0, maxReverse = 0, reverseAt = nil,  -- m reversed in all, the longest reverse in one go
        maxIdle = 0, idleAt = nil,                      -- s the longest an unloader on its way stood still
        maxPipeStand = 0, pipeStandAt = nil,            -- s the longest a chopper stood with its unloader at the pipe
    }
    local pipeStand = {}
    for _, id in ipairs(ids) do m.cropTime[id] = 0 end
    local stand, prevState, calledAt, siloWait, gapRun = {}, {}, {}, {}, {}
    local wasOff, wasCalled, idle = {}, {}, {}      -- back onto the road while called; standing on its way
    local reversing = {}                            -- m reversed in one go
    -- the start places are only set up for the example (decided by the user): standing there until it first drives
    -- off is no standing on the road
    local startAt, moved = {}, {}
    for _, id in ipairs(ids) do
        startAt[id] = { x = units[id].v.x, z = units[id].v.z }
    end
    local round = {}            -- per unloader on the road round the field: { last angle, sum, t0 }
    for v = 1, #courses do gapRun[v] = 0 end
    local function pose(veh)
        return { x = veh.x, z = veh.z, dirX = math.sin(veh.yaw), dirZ = math.cos(veh.yaw), speed = veh.speed }
    end
    --- the unloader the chopper's pipe reaches, nil if none
    local function underPipe(h)
        local fx, fz = math.sin(h.yaw), math.cos(h.yaw)
        local best, bestD
        for _, id in ipairs(ids) do
            local u = units[id].trailer         -- the pipe fills the trailer, not the tractor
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
    -- every standstill of standMin s or more, one entry each (measured only): a chopper standing while not finished
    -- (after its start delay), an unloader standing anywhere but parked in its bay or in a silo bay.
    -- An entry: { id, t (start), duration, x, z, state, detail (at the start), endState, endDetail, near, nearDist
    -- (the nearest other vehicle at the start), open (still standing when the run ended) }
    local standstills, standing = {}, {}
    local standMin, standSpeed, moveSpeed, moveDist = 5, 0.1, 0.5, 2
    local function nearestOther(key, x, z)
        local best, bestD
        local function try(k, vx, vz)
            local d = math.sqrt((vx - x) ^ 2 + (vz - z) ^ 2)
            if k ~= key and (bestD == nil or d < bestD) then best, bestD = k, d end
        end
        for v, c in ipairs(choppers) do try("H" .. v, c.h.x, c.h.z) end
        for _, id in ipairs(ids) do try(id, units[id].v.x, units[id].v.z) end
        return best, bestD
    end
    local function closeStandstill(key, open, describe)
        local s = standing[key]
        standing[key] = nil
        if s and t - s.t >= standMin then
            s.duration, s.open = t - s.t, open or nil
            s.endState, s.endDetail = describe()
            table.insert(standstills, s)
        end
    end
    --- counts: may this vehicle's standing be a problem here; describe() -> state, detail
    local function trackStandstill(key, x, z, speed, counts, describe)
        local s = standing[key]
        speed = math.abs(speed)
        if s == nil then
            if counts and speed < standSpeed then
                local state, detail = describe()
                local near, nearDist = nearestOther(key, x, z)
                standing[key] = { id = key, t = t, x = x, z = z, state = state, detail = detail, near = near,
                                  nearDist = nearDist }
            end
        elseif not counts or speed > moveSpeed or (x - s.x) ^ 2 + (z - s.z) ^ 2 > moveDist ^ 2 then
            closeStandstill(key, false, describe)
        end
    end
    local function describeChopper(v)
        local team = op:getTeam(v)
        local st, parts = team:harvesterState(), {}
        local state = team:escortResult() == nil and "noUnloader" or team:unloaderMode()
        if state == "escort" then state = "escort:" .. tostring(team.escortMode) end
        table.insert(parts, "unloader " .. tostring(team:unloaderId() or "none"))
        if team:escortResult() ~= nil and not team.atPipe then table.insert(parts, "not at the pipe") end
        if team.limitHold then table.insert(parts, "held by the field coordinator") end
        if team.unloadHold then table.insert(parts, "held: unloader must change") end
        if st and st.isTurning then table.insert(parts, "turning") end
        if team:isFinished() then table.insert(parts, "finished") end
        return state, table.concat(parts, ", ")
    end
    local function describeUnloader(id)
        local d, u = op:getDriver(id), units[id]
        local role = op.plan and op.plan.unloaders[id]
        local parts = { string.format("fill %.0f %%", u.fill * 100) }
        if d.chopperId then table.insert(parts, "for H" .. tostring(d.chopperId)) end
        if role and role.role then table.insert(parts, "role " .. tostring(role.role)) end
        if d:blockedBy() then table.insert(parts, "stands for " .. tostring(d:blockedBy())) end
        return d:getState(), table.concat(parts, ", ")
    end

    local samples, nextSample = {}, 0
    -- every new way of an unloader (for the animation): { t, k (index of the unloader), pts = {x, z, ...} every
    -- ~5 m, the last point is its target }; an empty one when it has none
    local routes, lastLegs = {}, {}
    local function routePoints(legs)
        local pts, last = {}, nil
        for _, leg in ipairs(legs or {}) do
            for _, p in ipairs(leg.path or leg.route or {}) do
                if last == nil or (p.x - last.x) ^ 2 + (p.z - last.z) ^ 2 >= 25 then
                    table.insert(pts, p.x)
                    table.insert(pts, p.z)
                    last = p
                end
            end
        end
        local tail = legs and legs[#legs]
        local endPts = tail and (tail.path or tail.route)
        local e = endPts and endPts[#endPts]
        if e and e ~= last then
            table.insert(pts, e.x)
            table.insert(pts, e.z)
        end
        return pts
    end
    -- the loss of the run (decided by the user; tests/sim/Loss.lua): measured only
    -- once round the field on the road: the detour the 15th second in the crop is weighed against (SimLoss)
    local ringLength = 0
    do
        local lane = roads.lanes.ringNear
        for k = 2, #lane do
            local a, b = net.nodes[lane[k - 1]], net.nodes[lane[k]]
            ringLength = ringLength + math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        end
    end
    local loss = SimLoss.new({ cropDetour = ringLength / o.roadSpeed })
    local lossLanes = {}
    local lossPrev, nextCross, nextContact = {}, 0, 0
    local lossEvent, laneChanges, loops, exits, exitsDone, prevSpeed = 0, {}, {}, {}, {}, {}
    local FIELD_SPEED = 15 / 3.6
    local TRACTOR_BOX, WAGON_BOX = { front = 4, rear = 2, width = 3 }, { front = 5, rear = 5, width = 3 }
    local WAGON_BACK = 7            -- m behind the tractor's pose, on its own track: the middle of the wagon
    local trails = {}               -- per unloader its track, a point every 0.5 m (the wagon follows it)
    local bumped = {}               -- "a|b" -> time until a bump of a into b (physics) counts as going on
    local bodiesOf                  -- key -> its outline (SimBodies), see the physics below
    --- the point `back` m behind the newest point of a track (and the heading there), nil if it is too short
    local function trackBack(tr, back)
        local s = 0
        for i = #tr, 2, -1 do
            local a, b = tr[i], tr[i - 1]
            local l = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
            if s + l >= back then
                local f = (back - s) / l
                return a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f, math.atan2(a.x - b.x, a.z - b.z)
            end
            s = s + l
        end
        return nil
    end
    local CHOPPER_BOX, HEADER_BOX = { front = 5, rear = 4, width = 3.3 }, { front = 6.2, rear = -5, width = 7.5 }
    -- physics: the mod folds the header of a finished chopper and of one driving out to park
    local function headerFolded(v)
        local team = op:getTeam(v)
        local st = team:harvesterState()
        return team:isFinished() or (st ~= nil and st.section == "park")
    end
    --- the points of an unloader's way it reaches within crossHorizon s, from where it is
    local function wayAhead(d, vx, vz)
        local pts, legs = {}, d.legs
        if legs == nil then return pts end
        local time, last = 0, nil
        for k = d.legIndex or 1, #legs do
            local leg = legs[k]
            local path = leg.path or leg.route or {}
            local speed = leg.kind == "road" and o.roadSpeed or FIELD_SPEED
            local first = 1
            if k == (d.legIndex or 1) then
                local best, bestD = 1, math.huge
                for i, p in ipairs(path) do
                    local dd = (p.x - vx) ^ 2 + (p.z - vz) ^ 2
                    if dd < bestD then best, bestD = i, dd end
                end
                first = best
            end
            for i = first, #path do
                local p = path[i]
                if last then
                    time = time + math.sqrt((p.x - last.x) ^ 2 + (p.z - last.z) ^ 2) / speed
                    if time > loss.crossHorizon then return pts end
                end
                table.insert(pts, p)
                last = p
            end
        end
        return pts
    end
    --- the next crossCourse m of chopper v's course
    local function courseAhead(v)
        local drv = op:getTeam(v).driver
        local s0, pts = drv:getProgress() or 0, {}
        for _, p in ipairs(drv:getPath().points) do
            if p.s >= s0 and p.s <= s0 + loss.crossCourse then
                if #pts == 0 or (p.x - pts[#pts].x) ^ 2 + (p.z - pts[#pts].z) ^ 2 >= 4 then
                    table.insert(pts, p)
                end
            elseif p.s > s0 + loss.crossCourse then
                break
            end
        end
        return pts
    end
    local function near(pts, x, z, r)
        for _, p in ipairs(pts) do
            if (p.x - x) ^ 2 + (p.z - z) ^ 2 < r * r then return true end
        end
        return false
    end
    local function measureLoss()
        local plan = op.plan or { choppers = {}, unloaders = {} }
        for _, id in ipairs(ids) do
            local u, tr = units[id].v, trails[id] or {}
            trails[id] = tr
            local last = tr[#tr]
            if last == nil or (u.x - last.x) ^ 2 + (u.z - last.z) ^ 2 >= 0.25 then
                table.insert(tr, { x = u.x, z = u.z })
                if #tr > 60 then table.remove(tr, 1) end
            end
        end
        -- wait: a chopper stands for want of an unloader it has called while an unloader is free
        local free = false
        for _, id in ipairs(ids) do
            local role = plan.unloaders[id]
            local st = op:getDriver(id):getState()
            if (role == nil or role.role == "idle") and units[id].fill < 0.1 and (st == "waiting" or st == "toWaiting") then
                free = true
            end
        end
        for v, c in ipairs(choppers) do
            local team, cp = op:getTeam(v), plan.choppers[v]
            local waiting = not team:isFinished() and not team:isWaiting() and math.abs(c.h.speed) < 0.05
                    and not team.atPipe and cp ~= nil and cp.activeId ~= nil
            loss:chopperWaiting(t, "H" .. v, waiting, free, dt, c.h.x, c.h.z)
        end
        -- miss: after the end of its way to its chopper, the way it still drives until it is in its place
        for _, id in ipairs(ids) do
            local d, u = op:getDriver(id), units[id]
            local role = plan.unloaders[id]
            local called = role and (role.role == "active" or role.role == "approaching" or role.role == "standby")
            local prev = lossPrev[id] or {}
            local st = d:getState()
            if not called then
                loss.misses[id] = nil
            else
                -- arrived: its way ended near its goal (not: it lost its way somewhere, e.g. planning failed)
                local g = prev.legs and prev.legs.goal
                local nearGoal = g == nil or (u.v.x - g.x) ^ 2 + (u.v.z - g.z) ^ 2 <= 15 ^ 2
                if prev.state == "approaching" and prev.legs ~= nil and (d.legs == nil or st ~= "approaching")
                        and nearGoal then
                    loss:arrived(t, id, u.v.x, u.v.z)
                end
                -- following the chopper's track is what it should do (decided by the user): only the way off it counts
                local chopperTeam = op:getTeam(role.chopperId)
                local _, off = chopperTeam:trail():distanceBack(u.v.x, u.v.z, 700)
                if prev.x and not (off and off <= 2.5) then
                    loss:moved(id, math.sqrt((u.v.x - prev.x) ^ 2 + (u.v.z - prev.z) ^ 2))
                end
                local team = op:getTeam(role.chopperId)
                -- waiting at its meeting point ahead of the chopper (meetAhead) is its place: the chopper comes to it
                if (role.role == "active" and team and team.atPipe) or (st == "following" and d.inPlace)
                        or st == "meeting" then
                    loss:inPlace(t, id)
                end
            end
            lossPrev[id] = { state = st, legs = d.legs, x = u.v.x, z = u.v.z }
        end
        -- called, but standing and not in its place
        for _, id in ipairs(ids) do
            local d, u = op:getDriver(id), units[id].v
            local role = plan.unloaders[id]
            local called = role and (role.role == "active" or role.role == "approaching" or role.role == "standby")
            local team = role and role.chopperId and op:getTeam(role.chopperId)
            local inPlace = called and ((role.role == "active" and team and team.atPipe)
                    or (d:getState() == "following" and d.inPlace) or d:getState() == "meeting")
            loss:span("called", id, id, called and not inPlace and math.abs(u.speed) < 0.1, t, dt, u.x, u.z)
        end
        -- turning in a passage only one unloader wide: it starts reversing there
        for _, id in ipairs(ids) do
            local u = units[id].v
            if u.speed < -0.1 and (prevSpeed[id] or 0) >= -0.1 then
                local fx, fz = math.sin(u.yaw), math.cos(u.yaw)
                local w = 4.5
                if not navDrivable(u.x + fz * w, u.z - fx * w) and not navDrivable(u.x - fz * w, u.z + fx * w) then
                    loss:flat("narrowTurn", id, t, u.x, u.z, op:getDriver(id):getState())
                end
            end
            prevSpeed[id] = u.speed
        end
        -- lane changes without a real reason: a change between beside and behind back and forth within 10 s, not
        -- around a turn of the chopper
        local CLASS = { beside = "beside", yield = "beside", headland = "beside", closeIn = "beside",
                        behind = "behind", rejoin = "behind", fallBack = "behind" }
        while lossEvent < #op.events do
            lossEvent = lossEvent + 1
            local e = op.events[lossEvent]
            if e.kind == "escort" then
                local v = tonumber(tostring(e.id):match("^H(%d+)$"))
                local lc = laneChanges[e.id] or { change = -1e9, turn = -1e9 }
                laneChanges[e.id] = lc
                if e.to == "turn" or e.from == "turn" then
                    lc.turn = e.t
                elseif CLASS[e.from or ""] and CLASS[e.to] and CLASS[e.from] ~= CLASS[e.to] then
                    if e.t - lc.change < 10 and e.t - lc.turn > 20 then
                        local cp = v and plan.choppers[v]
                        local uid = cp and cp.activeId or e.id
                        loss:laneChange(e.t, uid, e.x, e.z, string.format("%s: %s -> %s (%s)", e.id, e.from, e.to, e.why or ""))
                    end
                    lc.change = e.t
                end
            end
        end
        -- full circles outside a planned turn (not while it escorts or follows its chopper)
        for _, id in ipairs(ids) do
            local u, st = units[id].v, op:getDriver(id):getState()
            local lp = loops[id] or { yaw = u.yaw, list = {}, sum = 0 }
            loops[id] = lp
            local dy = u.yaw - lp.yaw
            if dy > math.pi then dy = dy - 2 * math.pi elseif dy < -math.pi then dy = dy + 2 * math.pi end
            lp.yaw = u.yaw
            if st == "escort" or st == "following" or st == "makingRoom" or st == "waiting" or st == "unloading" then
                lp.list, lp.sum = {}, 0
            else
                table.insert(lp.list, { t = t, d = dy })
                lp.sum = lp.sum + dy
                while lp.list[1] and lp.list[1].t < t - 60 do
                    lp.sum = lp.sum - lp.list[1].d
                    table.remove(lp.list, 1)
                end
                if math.abs(lp.sum) >= 2 * math.pi then
                    loss:flat("loop", id, t, u.x, u.z, st)
                    lp.list, lp.sum = {}, 0
                end
            end
        end
        -- beside its chopper on the side the chopper did not ask for
        for v, c in ipairs(choppers) do
            local team, cp = op:getTeam(v), plan.choppers[v]
            local uid = cp and cp.activeId
            local r, st = team:escortResult(), team:harvesterState()
            local wanted = st and st.pipeSide
            local on = false
            if uid and r and CLASS[r.mode] == "beside" and (wanted == "left" or wanted == "right") then
                local u = units[uid].v
                local lx, lz = math.cos(c.h.yaw), -math.sin(c.h.yaw)       -- GIANTS: left of the chopper
                local lateral = (u.x - c.h.x) * lx + (u.z - c.h.z) * lz
                local side = lateral > 0 and "left" or "right"
                on = math.abs(lateral) > 2 and side ~= wanted
            end
            loss:span("side", "H" .. v, uid or ("H" .. v), on, t, dt, c.h.x, c.h.z)
        end
        -- leaving its bay other than on the car park's way out (more than 2.5 m off it)
        for _, id in ipairs(ids) do
            local d, u = op:getDriver(id), units[id].v
            local ex = exits[id]
            local bay = d.lastBay
            if ex == nil and bay and bay.exit and exitsDone[id] ~= bay and d:getState() ~= "waiting"
                    and (u.x - bay.x) ^ 2 + (u.z - bay.z) ^ 2 > 1 then
                ex = { path = bay.exit, driven = 0, last = { x = u.x, z = u.z }, bay = bay }
                exits[id] = ex
            end
            if ex then
                ex.driven = ex.driven + math.sqrt((u.x - ex.last.x) ^ 2 + (u.z - ex.last.z) ^ 2)
                ex.last = { x = u.x, z = u.z }
                local off = not near(ex.path, u.x, u.z, 2.5)
                local len = #ex.path * 0.5
                if off then
                    loss:flat("exit", id, t, u.x, u.z, "off the car park's way out")
                end
                if off or ex.driven >= len then
                    exits[id] = nil
                    exitsDone[id] = ex.bay              -- this way out is checked (the sim only measures)
                end
            end
        end
        -- cross: on another vehicle's way (not its own chopper's, not the other one at the same chopper)
        if t >= nextCross then
            nextCross = t + 0.5
            local ways = {}
            for _, id in ipairs(ids) do
                ways[id] = wayAhead(op:getDriver(id), units[id].v.x, units[id].v.z)
            end
            for v in ipairs(choppers) do
                ways["H" .. v] = courseAhead(v)
            end
            for _, id in ipairs(ids) do
                local d, u = op:getDriver(id), units[id].v
                local parked = d:getState() == "waiting"
                for other, pts in pairs(ways) do
                    local mine = other == id or other == "H" .. tostring(d.chopperId)
                            or (op:getDriver(other) and d.chopperId ~= nil and op:getDriver(other).chopperId == d.chopperId)
                    loss:onWayOf(t, id, other, not mine and not parked and near(pts, u.x, u.z, 2.5), u.x, u.z)
                end
            end
        end
        -- collision: outlines overlap
        if t >= nextContact then
            nextContact = t + 0.25
            local boxes = {}
            for v, c in ipairs(choppers) do
                table.insert(boxes, { id = "H" .. v, r = { x = c.h.x, z = c.h.z, yaw = c.h.yaw, front = CHOPPER_BOX.front,
                                                          rear = CHOPPER_BOX.rear, width = CHOPPER_BOX.width } })
                if not headerFolded(v) then
                    table.insert(boxes, { id = "H" .. v, r = { x = c.h.x, z = c.h.z, yaw = c.h.yaw,
                                                              front = HEADER_BOX.front, rear = HEADER_BOX.rear,
                                                              width = HEADER_BOX.width } })
                end
            end
            for _, id in ipairs(ids) do
                for _, b in ipairs(bodiesOf(id)) do
                    table.insert(boxes, { id = id, r = b })
                end
            end
            local touching = {}
            for i = 1, #boxes do
                for j = i + 1, #boxes do
                    local a, b = boxes[i], boxes[j]
                    if a.id ~= b.id and SimLoss.overlap(a.r, b.r) then
                        touching[a.id .. "|" .. b.id] = { a = a.id, b = b.id, x = a.r.x, z = a.r.z }
                    end
                end
            end
            local all = {}
            for i = 1, #boxes do all[boxes[i].id] = true end
            local list = {}
            for k in pairs(all) do table.insert(list, k) end
            for i = 1, #list do
                for j = i + 1, #list do
                    local a, b = list[i], list[j]
                    local hit = touching[a .. "|" .. b] or touching[b .. "|" .. a]
                    local pair = a < b and (a .. "|" .. b) or (b .. "|" .. a)
                    local bump = (bumped[pair] or -1) > t
                    if bump and not hit then
                        local p = bodiesOf(a)[1]
                        hit = { x = p.x, z = p.z }
                    end
                    loss:touching(t, a, b, hit ~= nil, hit and hit.x, hit and hit.z)
                end
            end
        end
    end
    -- physics (decided by the user: collisions are built in): a vehicle whose move would drive its outline into
    -- another vehicle stays where it was (SimBodies); every such bump is a collision in the loss
    bodiesOf = function(key)
        local v = tonumber(tostring(key):match("^H(%d+)$"))
        if v then
            local h = choppers[v].h
            local boxes = SimBodies.chopper({ x = h.x, z = h.z, yaw = h.yaw })
            if headerFolded(v) then
                boxes[2] = nil
            end
            return boxes
        end
        local u = units[key].v
        return SimBodies.rig({ x = u.x, z = u.z, yaw = u.yaw }, units[key].trailer:getPose())
    end
    local allKeys = {}
    for v in ipairs(choppers) do table.insert(allKeys, "H" .. v) end
    for _, id in ipairs(ids) do table.insert(allKeys, id) end
    --- steps vehicle `key` (veh) with `cmd`; undone if it drives into another vehicle
    local function stepWithBodies(key, veh, cmd)
        local before = bodiesOf(key)
        local x, z, yaw = veh.x, veh.z, veh.yaw
        local tr = units[key] and units[key].trailer
        local saved = tr and { x = tr.x, z = tr.z, yaw = tr.yaw }
        veh:step(dt, cmd)
        if tr then tr:step(dt) end
        local after = bodiesOf(key)
        for _, other in ipairs(allKeys) do
            if other ~= key and SimBodies.blocks(before, after, bodiesOf(other)) then
                veh.x, veh.z, veh.yaw, veh.speed = x, z, yaw, 0
                if tr then
                    tr.x, tr.z, tr.yaw = saved.x, saved.z, saved.yaw
                    tr:rememberTractorPose()
                end
                local pair = key < other and (key .. "|" .. other) or (other .. "|" .. key)
                bumped[pair] = t + 1
                if o.onBlock then o.onBlock(t, key, other, cmd) end
                return
            end
        end
    end
    while t < o.maxTime do
        local input = { choppers = {}, unloaders = {} }
        for v, c in ipairs(choppers) do
            input.choppers[v] = { pose = pose(c.h), harvested = c.harvested }
        end
        for _, id in ipairs(ids) do
            input.unloaders[id] = { pose = pose(units[id].v), fill = units[id].fill, capacity = o.capacity,
                                    trailer = units[id].trailer:getPose() }
        end
        local out = op:update(dt, input)
        if o.onStep then o.onStep(t, op, input, out) end      -- for looking inside (debugging), changes nothing
        for id, w in pairs(op.traffic.waits) do
            if w.time > m.maxTrafficWait then
                m.maxTrafficWait, m.trafficWaitAt = w.time, { t = t, id = id, other = w.id }
            end
        end
        for v, c in ipairs(choppers) do
            local before = c.h:getPose()
            stepWithBodies("H" .. v, c.h, out.choppers[v])
            local st = op:getTeam(v):harvesterState()
            local d = math.sqrt((c.h.x - before.x) ^ 2 + (c.h.z - before.z) ^ 2)
            if st and st.isWorking and d > 1e-4 then             -- also while it creeps
                local half = o.workingWidth / 2
                local fx, fz = math.sin(c.h.yaw), math.cos(c.h.yaw)
                for off = -half + 0.25, half - 0.25, 0.5 do
                    local cx, cz = c.h.x + fz * off, c.h.z - fx * off
                    if outside(cx, cz) == 0 then
                        local ck = cellKey(math.floor(cx), math.floor(cz))
                        if not cutAt[ck] then
                            c.area = (c.area or 0) + 1      -- m² this chopper cut first
                        end
                        cutAt[ck] = true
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
                    loss:span("gap", "H" .. v, "H" .. v, false, t)
                else
                    m.lost = m.lost + litres
                    gapRun[v] = gapRun[v] + d
                    loss:span("gap", "H" .. v, "H" .. v, true, t, d, c.h.x, c.h.z)
                    m.maxHandoverGap = math.max(m.maxHandoverGap, gapRun[v])
                end
            end
            if op:getTeam(v):isFinished() and not c.finishedAt then
                c.finishedAt = t
            end
            if not op:getTeam(v):isFinished() and not op:getTeam(v):isWaiting() and c.h.speed < 0.05 then
                m.choppersWaiting = m.choppersWaiting + dt
                c.waited = (c.waited or 0) + dt
            end
            -- standing although its unloader is within reach of its pipe (only measured here)
            local cp = op.plan and op.plan.choppers and op.plan.choppers[v]
            local aid = cp and cp.activeId
            local team = op:getTeam(v)
            local st = team:harvesterState()
            if aid and units[aid] and not team:isFinished() and st and st.isWorking and not st.isTurning
                    and c.h.speed < 0.05 and team:inPipeReach(pose(c.h), pose(units[aid].v)) then
                pipeStand[v] = (pipeStand[v] or 0) + dt
                if pipeStand[v] > m.maxPipeStand then
                    m.maxPipeStand, m.pipeStandAt = pipeStand[v], { t = t, id = "H" .. v, unloader = aid }
                end
            else
                pipeStand[v] = 0
            end
        end
        for _, id in ipairs(ids) do
            stepWithBodies(id, units[id].v, out.unloaders[id])
            -- the trailer: articulation, jackknifing, reversing (measured only)
            local tr, a = units[id].trailer, math.abs(units[id].trailer:articulation())
            if a > m.maxArticulation then
                m.maxArticulation, m.articulationAt = a, { t = t, id = id, x = units[id].v.x, z = units[id].v.z }
            end
            if a > o.maxArticulation then
                m.jackknifed = m.jackknifed + dt
                m.jackknifeAt = m.jackknifeAt or { t = t, id = id, x = units[id].v.x, z = units[id].v.z }
            end
            if units[id].v.speed < -0.1 then
                local s = -units[id].v.speed * dt
                reversing[id] = (reversing[id] or 0) + s
                m.reversed = m.reversed + s
                if reversing[id] > m.maxReverse then
                    m.maxReverse, m.reverseAt = reversing[id], { t = t, id = id, x = units[id].v.x, z = units[id].v.z }
                end
            elseif units[id].v.speed > 0.1 then
                reversing[id] = 0
            end
        end
        t = t + dt
        measureLoss()
        -- standstills of the choppers (measured only)
        for v, c in ipairs(choppers) do
            local team = op:getTeam(v)
            trackStandstill("H" .. v, c.h.x, c.h.z, c.h.speed, not team:isFinished() and not team:isWaiting(),
                function() return describeChopper(v) end)
        end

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
            -- round the field on the road: the angle round the field's middle, summed while on the road round it (a
            -- stop on its shoulder does not start a new count)
            local onShoulder = isShoulder(x, z)
            if (out > o.strip and out <= o.roadBand) or (onShoulder and out <= edge) then
                local a, r = math.atan2(z - H / 2, x - W / 2), round[id]
                if r then
                    local d = a - r.last
                    if d > math.pi then d = d - 2 * math.pi elseif d < -math.pi then d = d + 2 * math.pi end
                    r.sum, r.last = r.sum + d, a
                    if math.abs(r.sum) > m.maxRound then
                        m.maxRound, m.roundAt = math.abs(r.sum), { t = r.t0, id = id, state = state }
                    end
                else
                    round[id] = { last = a, sum = 0, t0 = t }
                end
            else
                round[id] = nil
            end
            -- where it drives
            local fCrop, fWrong, fRoad = false, false, false
            if out == 0 then
                if not cutAt[cellKey(math.floor(x), math.floor(z))] then
                    m.cropTime[id] = m.cropTime[id] + dt
                    fCrop = true
                end
            elseif onShoulder then
                -- beside the road on the grass: not on the road (no lane, no standing on it), not off the road
                stand[id] = 0
            elseif out > o.strip then
                local node, dist = nearestRoadNode(x, z)
                if node == nil or dist > 3 then
                    if out > o.roadBand and not inYard(x, z) then
                        m.offRoad = m.offRoad + dt
                        m.offRoadAt = m.offRoadAt or { t = t, id = id, x = x, z = z }
                    end
                else
                    local lx, lz = laneDir(node)
                    if speed > 1 and math.sin(u.v.yaw) * lx + math.cos(u.v.yaw) * lz < -0.5 then
                        m.wrongWay = m.wrongWay + dt
                        fWrong = true
                    end
                    -- standing on the road (not in the silo area, where the queue is measured)
                    if not moved[id] and (x - startAt[id].x) ^ 2 + (z - startAt[id].z) ^ 2 > 4 then
                        moved[id] = true
                    end
                    if speed < 0.1 and not nearSilo and moved[id] then
                        fRoad = true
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
            loss:span("crop", id, id, fCrop, t, dt, x, z)
            loss:span("wrongWay", id, id, fWrong, t, dt, x, z)
            loss:span("road", id, id, fRoad, t, dt, x, z)
            -- called and from the field back onto the road (its target went stale; the strip is a lane of its own
            -- the way to the road and along the field uses)
            local called = state == "approaching" or state == "following" or state == "meeting"
            local offRoad = out == 0
            if out > 0 and out <= o.strip then offRoad = wasOff[id] end
            if called and wasCalled[id] and wasOff[id] and not offRoad then
                m.backToRoad = m.backToRoad + 1
                m.backToRoadAt = m.backToRoadAt or { t = t, id = id, x = x, z = z }
            end
            wasOff[id], wasCalled[id] = offRoad, called
            -- standing still on its way (to its chopper, to the silo, to its bay), not in the queue at the silo
            if (state == "approaching" or state == "toSilo" or state == "toWaiting") and speed < 0.1 and not nearSilo
                    and (x - startAt[id].x) ^ 2 + (z - startAt[id].z) ^ 2 > 4 then
                idle[id] = (idle[id] or 0) + dt
                if idle[id] > m.maxIdle then
                    m.maxIdle, m.idleAt = idle[id], { t = t, id = id, x = x, z = z, state = state }
                end
            else
                idle[id] = 0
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
            local isParked = parked(id, x, z)
            trackStandstill(id, x, z, speed, not isParked and not inBay, function() return describeUnloader(id) end)
            if isParked and speed < 0.1 then
                if out == 0 then
                    m.parkedField = m.parkedField + dt
                else
                    m.parkedJunction = m.parkedJunction + dt
                end
            end
            local role = op.plan and op.plan.unloaders[id]
            local notCalled = role == nil or role.role == "idle" or role.role == "reserved"
            local fNotInBay = state == "waiting" and notCalled and o.parking and not isParked
            if fNotInBay then
                m.waitingNotInBay = m.waitingNotInBay + dt
                m.waitingNotInBayAt = m.waitingNotInBayAt or { t = t, id = id, x = x, z = z }
            end
            loss:span("notInBay", id, id, fNotInBay, t, dt, x, z)
            if state == "waiting" and not isParked then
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
        local laneNow = {}
        for i = 1, #ids do
            local a, da = units[ids[i]].v, op:getDriver(ids[i])
            for j = i + 1, #ids do
                local b, db = units[ids[j]].v, op:getDriver(ids[j])
                local dist = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
                local bothParked = parked(ids[i], a.x, a.z) and parked(ids[j], b.x, b.z)
                if dist < 15 and not bothParked then
                    if outside(a.x, a.z) == 0 and outside(b.x, b.z) == 0 then
                        local handover = da.chopperId ~= nil and da.chopperId == db.chopperId
                        if not handover and dist < m.minOnField then
                            m.minOnField, m.minOnFieldAt = dist, { t = t, a = ids[i], b = ids[j], x = a.x, z = a.z,
                                                                  sa = da:getState(), sb = db:getState() }
                        end
                    elseif outside(a.x, a.z) > o.strip and outside(b.x, b.z) > o.strip
                            and not isShoulder(a.x, a.z) and not isShoulder(b.x, b.z) then
                        local same = math.sin(a.yaw) * math.sin(b.yaw) + math.cos(a.yaw) * math.cos(b.yaw) > 0.87
                        local inBays = (a.z < siloZ + 60 and b.z < siloZ + 60) or (inYard(a.x, a.z) and inYard(b.x, b.z))
                        if same and not inBays and dist < m.minSameLane then
                            m.minSameLane, m.sameLaneAt = dist, { t = t, a = ids[i], b = ids[j], x = a.x, z = a.z }
                        end
                        if same and not inBays and moved[ids[i]] and moved[ids[j]] then
                            laneNow[ids[i] .. "+" .. ids[j]] = { id = ids[i], x = a.x, z = a.z }
                        end
                    end
                end
            end
        end

        for key, p in pairs(laneNow) do
            loss:span("lane", key, p.id, true, t, dt, p.x, p.z)
        end
        for k in pairs(lossLanes) do
            if not laneNow[k] then loss:span("lane", k, nil, false, t) end
        end
        lossLanes = laneNow
        if o.sampleEvery then
            for k, id in ipairs(ids) do
                local legs = op:getDriver(id).legs
                if legs ~= lastLegs[id] then
                    lastLegs[id] = legs
                    table.insert(routes, { t = t, k = k, pts = routePoints(legs) })
                end
            end
        end
        if o.sampleEvery and t >= nextSample then
            nextSample = nextSample + o.sampleEvery
            local row = { t = t, c = {}, u = {} }
            for v, c in ipairs(choppers) do
                local st = op:getTeam(v):harvesterState()
                table.insert(row.c, { x = c.h.x, z = c.h.z, yaw = c.h.yaw, cutting = st and st.isWorking and c.h.speed > 0.5,
                                      s = op:getTeam(v).driver:getProgress() or 0 })
            end
            for _, id in ipairs(ids) do
                local u, d = units[id], op:getDriver(id)
                table.insert(row.u, { x = u.v.x, z = u.v.z, yaw = u.v.yaw, fill = u.fill, state = d:getState(),
                                      chopper = d.chopperId, tx = u.trailer.x, tz = u.trailer.z, tyaw = u.trailer.yaw })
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

    -- the standstills still going on when the run ended (a deadlock shows here)
    for v in ipairs(choppers) do
        closeStandstill("H" .. v, true, function() return describeChopper(v) end)
    end
    for _, id in ipairs(ids) do
        closeStandstill(id, true, function() return describeUnloader(id) end)
    end
    table.sort(standstills, function(a, b) return a.t < b.t end)
    loss:finish(t, op:isFinished())
    table.sort(loss.events, function(a, b) return a.t < b.t end)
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
    m.maxRound = math.deg(m.maxRound)
    m.maxCrop = 0
    for _, c in pairs(m.cropTime) do m.maxCrop = math.max(m.maxCrop, c) end
    -- choppers[v]: area (m² this chopper cut first), finishedAt (s), waited (s standing while not finished)
    -- roads: SimRoads.ring's table, with the shoulders (roads.shoulder m wide, roads.isShoulder(x, z)) for a viewer
    return { choppers = choppers, time = t, harvested = harvested / cells, m = m, samples = samples, roads = roads, courses = courses,
             W = W, H = H, finished = op:isFinished(), lots = { op.junctionLot, op.fieldLot }, yard = o.yard,
             standstills = standstills,     -- every standstill of standMin s or more (see trackStandstill)
             loss = { total = loss:total(), parts = loss.parts, events = loss.events },   -- tests/sim/Loss.lua
             events = op.events,            -- the mod's event log: { t, id, kind, from, to, why, x, z }
             routes = routes, paths = (function()
                 -- every chopper's driving path (course with its turns), a point every 2 m: {x, z, s}
                 local all = {}
                 for v in ipairs(choppers) do
                     local pts, out, last = op:getTeam(v).driver:getPath().points, {}, nil
                     for _, p in ipairs(pts) do
                         if last == nil or p.s - last.s >= 2 then
                             table.insert(out, { x = p.x, z = p.z, s = p.s })
                             last = p
                         end
                     end
                     all[v] = out
                 end
                 return all
             end)() }
end
