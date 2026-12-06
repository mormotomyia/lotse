--[[
FS25_Lotse - FieldSim (test helper)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Several harvesters, each with one unloader, harvest a rectangular field in lands (Beete), closed loop:
  FieldCourse -> one HarvestTeam (mod code) per chopper -> commands -> SimVehicle (chopper and unloader)
Only physics (SimVehicle) and the field (what is cut) are simulated here; every decision is made by
HarvestTeam, exactly as in the game.
Filling and handover are not simulated yet: each unloader just escorts its harvester.

Measured (features/field_three_choppers.feature checks it), for each unloader only after it reached its
harvester the first time and its harvester has driven startDistance (entering the field is not simulated: the
unloaders start behind their harvesters on standing crop):
  * how far and how long it was outside the field, and how long while its chopper harvested its land
  * how far it got away from its own harvester
  * for each harvester on an inner headland ring: how close it came behind the one on the next outer ring
  * how long it drove through standing crop (a 1 m grid of cells the harvester's header has cut)
  * the smallest distance to another unloader and to a foreign harvester
  * for each chopper on a row: how far it drove with no free side (nothing harvested one working width to its left or
    right), per row
  * two choppers on neighbouring rows at the same time: which rows, how long, which way
and the harvested share of the field.
]]

for _, f in ipairs({ "course/CourseGeometry", "course/HeadlandPlan", "course/CourseCoverage", "course/ConflictChecker",
                     "course/FieldCourse", "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath",
                     "drive/HarvesterDriver", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "drive/PathFollower", "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam", "harvest/FieldCoordinator" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")

FieldSim = {}

FieldSim.DEFAULTS = {
    width = 300, height = 100,      -- m, field from (0, 0) to (width, height)
    nVehicles = 3,
    nHeadlands = 3,
    workingWidth = 7.5,             -- m
    rowAngle = nil,                 -- nil: rows along the longest edge
    workingSpeed = 12 / 3.6,        -- m/s
    turnSpeed = 10 / 3.6,           -- m/s
    harvesterTurningRadius = 3.5,   -- m
    unloaderTurningRadius = 6.0,    -- m
    unloaderStartBack = 12,         -- m, unloader starts this far behind its harvester
    startDistance = 25,             -- m the harvester drives before its unloader is measured
    offField = 10,                  -- m outside the field the unloader may drive to make room (any point of it)
    ringGap = 40,                   -- m, FieldCoordinator.minGap: the outer unloader (behind its chopper) keeps
                                    -- 15 m from the inner chopper, also when a corner lies between them
    arrivedDistance = 3,            -- m, the unloader has reached its harvester once this close to its target
    closeUnloaders = 10,            -- m, unloaders closer than this are listed (result.closeUnloaders)
    -- outlines for the room between vehicles: across, ahead of and behind the vehicle's position
    parkedOutline = { width = 3.3, front = 5, rear = 4 },      -- chopper with its header folded
    unloaderOutline = { width = 3.0, front = 4, rear = 12 },   -- tractor and wagon as one body (for now)
    dt = 0.05,                      -- s
    maxTime = 12000,                -- s (900 m x 300 m with 2 choppers takes about 1 h 40 min)
    sampleEvery = nil,              -- s, record positions for pictures; nil: none
}

local function cellKey(ix, iz)
    return ix * 100000 + iz
end

--- corners of the outline of a vehicle at (x, z) facing yaw
local function outlineCorners(x, z, yaw, o)
    local fx, fz, lx, lz = math.sin(yaw), math.cos(yaw), math.cos(yaw), -math.sin(yaw)
    local hw = o.width / 2
    local out = {}
    for _, c in ipairs({ { o.front, hw }, { o.front, -hw }, { -o.rear, -hw }, { -o.rear, hw } }) do
        table.insert(out, { x = x + fx * c[1] + lx * c[2], z = z + fz * c[1] + lz * c[2] })
    end
    return out
end

local function pointSegment(p, a, b)
    local ex, ez = b.x - a.x, b.z - a.z
    local l2 = ex * ex + ez * ez
    local f = l2 > 0 and math.max(0, math.min(1, ((p.x - a.x) * ex + (p.z - a.z) * ez) / l2)) or 0
    return math.sqrt((a.x + ex * f - p.x) ^ 2 + (a.z + ez * f - p.z) ^ 2)
end

local function inside(p, poly)
    local sign
    for i = 1, #poly do
        local a, b = poly[i], poly[i % #poly + 1]
        local c = (b.x - a.x) * (p.z - a.z) - (b.z - a.z) * (p.x - a.x)
        if sign == nil then
            sign = c > 0
        elseif (c > 0) ~= sign then
            return false
        end
    end
    return true
end

--- room between two convex outlines, 0 if they overlap
local function room(pa, pb)
    for _, p in ipairs(pa) do
        if inside(p, pb) then return 0 end
    end
    for _, p in ipairs(pb) do
        if inside(p, pa) then return 0 end
    end
    local best = math.huge
    for _, pair in ipairs({ { pa, pb }, { pb, pa } }) do
        local poly = pair[2]
        for _, p in ipairs(pair[1]) do
            for i = 1, #poly do
                best = math.min(best, pointSegment(p, poly[i], poly[i % #poly + 1]))
            end
        end
    end
    return best
end
FieldSim.room, FieldSim.outlineCorners = room, outlineCorners

---@param opts table|nil overrides of FieldSim.DEFAULTS
---@return table time, harvested (0..1), units = {{finishedAt, outsideTime, maxOutside, outsideOnLand (s outside on its rows
---         while its chopper harvests its land), cropTime, minToUnloader, minToForeignHarvester (centre distance to
---         another team's chopper while that one harvests), minRoomToParked (m between the outlines of the unloader
---         and another team's parked chopper), cutWhileParking, harvesterEnd, unloaderEnd {x, z, yaw}, area,
---         areaHeadland (m^2 this chopper cut first, all / on its headland), landStart (s, it reached its land),
---         harvesterStart {x, z, yaw}, stoodOnWayIn (s it stood inside the field on its way in from the edge),
---         turnedInMiddle (s it turned within 20 m of the middle of the field, x = width / 2),
---         stoodTime (s it stood before it was done), maxToHarvester, noFreeSide (rowIndex -> m it drove on that row
---         with nothing harvested one working width to its left or right), neighbours { oppositeWay (s two choppers
---         were on neighbouring rows going opposite ways), minGap (m, smallest distance along the rows between two
---         choppers on neighbouring rows going the same way), rows (list of { a, b, rowA, rowB, time }: choppers a
---         and b were on the neighbouring rows rowA and rowB at the same time for time s) },
---         minRingGap (m the chopper was at least behind the one on the next outer ring while both harvested their
---         headland, measured along the outer one's course; negative = ahead of it; nil for the outermost)}}, minUnloaderDistance, minUnloaderToForeignHarvester, samples, courses,
---         laneCutAtFirstLand (0..1 of the middle 2 m across the field cut 2 minutes after the first chopper reached
---         its land)
function FieldSim.run(opts)
    local o = {}
    for k, v in pairs(FieldSim.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    local W, H = o.width, o.height

    local courses, err = FieldCourse.generate({
        boundary = { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = 0, z = H } },
        workingWidth = o.workingWidth, headerWidth = o.workingWidth, nVehicles = o.nVehicles,
        nHeadlands = o.nHeadlands, turningRadius = o.harvesterTurningRadius, rowAngle = o.rowAngle,
    })
    assert(courses, err)

    -- the field: what is cut, what is outside
    local cutAt = {}
    local function outside(x, z)
        return math.max(0 - x, x - W, 0 - z, z - H, 0)
    end
    --- world query for the mod (in the game: fruit density at the point): harvested ground on the field
    local function isHarvested(x, z)
        return outside(x, z) == 0 and cutAt[cellKey(math.floor(x), math.floor(z))] ~= nil
    end
    --- where the unloader may drive to make room (at a corner): harvested ground and up to offField m outside
    local function isDrivable(x, z)
        local out = outside(x, z)
        return (out > 0 and out <= o.offField) or isHarvested(x, z)
    end

    --- the chopper's headland as a polyline with arc length s
    local function headlandLine(c)
        local line, s = {}, 0
        for _, wp in ipairs(c.waypoints) do
            if wp.section ~= "headland" then
                if #line > 0 then
                    break
                end
            else
                local last = line[#line]
                if last then
                    s = s + math.sqrt((wp.x - last.x) ^ 2 + (wp.z - last.z) ^ 2)
                end
                table.insert(line, { x = wp.x, z = wp.z, s = s })
            end
        end
        return line
    end

    --- the ring twice, the first copy with s - L: the stretch just behind the outer chopper's start (which it
    --- harvests only at the end of its round) counts as before its start, s < 0
    local function unwrapped(line)
        local L, out = line[#line].s, {}
        for _, p in ipairs(line) do
            table.insert(out, { x = p.x, z = p.z, s = p.s - L })
        end
        for i = 2, #line do
            table.insert(out, line[i])
        end
        return out
    end

    --- s of (x, z) on the line, searched forward from segment i0 within `window` m (first call: among the
    --- segments within 2 m of the nearest one the one with the smallest |s|), so it never jumps
    local function track(line, x, z, i0, window)
        local best, bestI, bestS, cand = math.huge, nil, nil, {}
        for i = i0 or 1, #line - 1 do
            local a, b = line[i], line[i + 1]
            if i0 and a.s - line[i0].s > window then
                break
            end
            local ex, ez = b.x - a.x, b.z - a.z
            local l2 = ex * ex + ez * ez
            local f = l2 > 0 and math.max(0, math.min(1, ((x - a.x) * ex + (z - a.z) * ez) / l2)) or 0
            local d = math.sqrt((a.x + ex * f - x) ^ 2 + (a.z + ez * f - z) ^ 2)
            table.insert(cand, { d = d, i = i, s = a.s + f * math.sqrt(l2) })
            if d < best then
                best, bestI, bestS = d, i, a.s + f * math.sqrt(l2)
            end
        end
        if i0 == nil then
            local pick
            for _, c in ipairs(cand) do
                if c.d < best + 2 and (pick == nil or math.abs(c.s) < math.abs(pick.s)) then
                    pick = c
                end
            end
            return pick.s, pick.i
        end
        return bestS, bestI
    end

    --- the first waypoint of the chopper's land (after its headland rings)
    local function firstRowStart(c)
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "row" then
                return wp
            end
        end
    end

    local units = {}
    for v, c in ipairs(courses) do
        local a, b = c.waypoints[1], c.waypoints[2]
        local yaw = math.atan2(b.x - a.x, b.z - a.z)
        local team = HarvestTeam.new(c, { driver = { turningRadius = o.harvesterTurningRadius, turnRadiusMargin = 1.0,
                                                     workingSpeed = o.workingSpeed, turnSpeed = o.turnSpeed,
                                                     maxLateralAcceleration = 2.5 },
                                          unloaderTurningRadius = o.unloaderTurningRadius,
                                          isAllowed = isHarvested, isDrivable = isDrivable })
        local h = SimVehicle.new({ x = a.x, z = a.z, yaw = yaw, wheelbase = 3.5,
                                   maxSteeringAngle = math.atan(3.5 / o.harvesterTurningRadius), maxSpeed = 6 })
        local back = o.unloaderStartBack
        local u = SimVehicle.new({ x = a.x - math.sin(yaw) * back, z = a.z - math.cos(yaw) * back, yaw = yaw,
                                   wheelbase = 3, maxSteeringAngle = math.atan(3 / o.unloaderTurningRadius),
                                   maxSpeed = 40 / 3.6, acceleration = 1.5, deceleration = 3 })
        table.insert(units, {
            course = c, team = team, h = h, u = u, arrived = false,
            firstRow = firstRowStart(c), line = headlandLine(c), outer = v > 1 and v - 1 or nil,
            m = { outsideTime = 0, maxOutside = 0, outsideOnLand = 0, cropTime = 0, cropAt = {},
                  minToUnloader = math.huge, minToForeignHarvester = math.huge, maxToHarvester = 0,
                  minRoomToParked = math.huge, cutWhileParking = false,
                  area = 0, areaHeadland = 0, stoodTime = 0, stoodOnWayIn = 0, noFreeSide = {},
                  harvesterStart = { x = h.x, z = h.z, yaw = h.yaw } },
        })
    end


    --- cells of 1 m^2 cut by the header; the first chopper to cut a cell gets its area
    local function cut(pose, unit, onHeadland)
        local half = o.workingWidth / 2
        for off = -half + 0.25, half - 0.25, 0.5 do
            local cx, cz = pose.x + pose.dirZ * off, pose.z - pose.dirX * off
            if outside(cx, cz) == 0 then
                local k = cellKey(math.floor(cx), math.floor(cz))
                if not cutAt[k] then
                    cutAt[k] = true
                    unit.m.area = unit.m.area + 1
                    if onHeadland then
                        unit.m.areaHeadland = unit.m.areaHeadland + 1
                    end
                end
            end
        end
    end

    -- the field's operations lead: keeps the choppers on the headland rings in order (mod code)
    local coordinator = FieldCoordinator.new(courses, { minGap = o.ringGap })

    -- every time two unloaders came closer than closeUnloaders m: { a, b, from, to, minDistance }
    local close, openClose = {}, {}
    local laneCutAtFirstLand, firstLand
    -- two choppers on neighbouring rows at the same time (not in a turn): how they drove
    local neighbours = { oppositeWay = 0, minGap = math.huge, rows = {} }
    local neighbourRows = {}
    local dt, t = o.dt, 0
    local samples, nextSample = {}, 0
    while t < o.maxTime do
        local allDone = true
        local states = {}
        for v, s in ipairs(units) do
            local st = s.team:harvesterState()
            states[v] = { x = s.h.x, z = s.h.z, dirX = math.sin(s.h.yaw), dirZ = math.cos(s.h.yaw),
                          onHeadland = FieldCoordinator.isOnHeadland(st),
                          rowIndex = st and st.section == "row" and st.rowIndex or nil,
                          isTurning = st and st.isTurning or false }
        end
        for v, limit in pairs(coordinator:update(states)) do
            units[v].team:setHarvesterLimit(limit.maxSpeed, limit.hold)
            units[v].team:setBlockedSides(limit.blockLeft, limit.blockRight)
            local others = {}
            for w, st in ipairs(states) do
                if w ~= v then
                    table.insert(others, { x = st.x, z = st.z })
                end
            end
            units[v].team:setOtherHarvesters(others)
        end
        for _, s in ipairs(units) do
            -- all decisions: HarvestTeam (mod code); here only physics and the field
            local pose = s.h:getPose()
            local harvesterCmd, unloaderCmd = s.team:update(dt, pose, s.u:getPose())
            local state, r = s.team:harvesterState(), s.team:escortResult()
            s.done = s.team:isFinished()
            allDone = allDone and s.done
            s.mode = s.team:unloaderMode() ~= "escort" and s.team:unloaderMode() or r.mode
            if o.trace then
                o.trace(t, _, s, harvesterCmd, unloaderCmd)
            end
            s.u:step(dt, unloaderCmd)
            s.h:step(dt, harvesterCmd)
            local working = state.isWorking and math.abs(pose.speed) > 0.05      -- (also while it creeps)
            if working then
                cut(pose, s, FieldCoordinator.isOnHeadland(state))
            end
            -- a free side for the unloader: one working width to the left or to the right of the chopper on its row
            -- the ground was harvested before
            if state.section == "row" and not state.isTurning and state.rowIndex and math.abs(pose.speed) > 0.3 then
                local d = o.workingWidth
                local function harvestedAt(x, z)
                    return outside(x, z) == 0 and cutAt[cellKey(math.floor(x), math.floor(z))] ~= nil
                end
                if not harvestedAt(pose.x + pose.dirZ * d, pose.z - pose.dirX * d)
                        and not harvestedAt(pose.x - pose.dirZ * d, pose.z + pose.dirX * d) then
                    s.m.noFreeSide[state.rowIndex] = (s.m.noFreeSide[state.rowIndex] or 0) + math.abs(pose.speed) * dt
                end
            end
            -- on its way in from the field edge: standing still inside the field
            if state.section == "entry" and outside(pose.x, pose.z) == 0 and math.abs(pose.speed) < 0.1 then
                s.m.stoodOnWayIn = s.m.stoodOnWayIn + dt
            end
            if not s.done and math.abs(pose.speed) < 0.1 then
                s.m.stoodTime = s.m.stoodTime + dt
            end
            if s.onLand and not s.m.landStart then
                s.m.landStart = t
                firstLand = firstLand or t
            end
            -- the cross lane: how much of the middle (the middle 2 m, across the whole field) was cut 2 minutes after
            -- the first chopper reached its land (an unloader is full after about 2 minutes)
            if firstLand and t >= firstLand + 120 then
                if laneCutAtFirstLand == nil then
                    local cutCells, all = 0, 0
                    for ix = math.floor(W / 2) - 1, math.floor(W / 2) do
                        for iz = 0, H - 1 do
                            all = all + 1
                            if cutAt[cellKey(ix, iz)] then cutCells = cutCells + 1 end
                        end
                    end
                    laneCutAtFirstLand = cutCells / all
                end
            end
            -- a turn from row to row in the middle of the field (not at the headland)
            if state.isTurning and state.section == "row" and math.abs(pose.x - W / 2) < 20 and outside(pose.x, pose.z) == 0 then
                s.m.turnedInMiddle = (s.m.turnedInMiddle or 0) + dt
            end
            -- harvesting its land or headland; parked: on the way to its parking place or there
            s.parked = s.done or state.section == "park"
            if state.section == "park" and state.isWorking then
                s.m.cutWhileParking = true
            end
            s.started = s.started or (s.h.x - s.course.waypoints[1].x) ^ 2 + (s.h.z - s.course.waypoints[1].z) ^ 2 > 1
            if not s.onLand and s.firstRow and (s.h.x - s.firstRow.x) ^ 2 + (s.h.z - s.firstRow.z) ^ 2 < 9 then
                s.onLand = true
            end
            -- entering the field is not simulated: measuring starts once the harvester has driven startDistance
            if not s.arrived and s.started and (s.h.x - s.course.waypoints[1].x) ^ 2
                    + (s.h.z - s.course.waypoints[1].z) ^ 2 >= o.startDistance ^ 2 and not s.team:isWaiting()
                    and math.sqrt((s.u.x - r.targetX) ^ 2 + (s.u.z - r.targetZ) ^ 2) < o.arrivedDistance then
                s.arrived = true
            end
        end
        t = t + dt

        for i = 1, #units - 1 do
            for j = i + 1, #units do
                local si, sj = units[i].team:harvesterState(), units[j].team:harvesterState()
                if si and sj and si.section == "row" and sj.section == "row" and not si.isTurning
                        and not sj.isTurning and si.rowIndex and sj.rowIndex
                        and math.abs(si.rowIndex - sj.rowIndex) == 1 then
                    local key = string.format("%d/%d/%d/%d", i, j, si.rowIndex, sj.rowIndex)
                    local e = neighbourRows[key]
                    if not e then
                        e = { a = i, b = j, rowA = si.rowIndex, rowB = sj.rowIndex, time = 0 }
                        neighbourRows[key] = e
                        table.insert(neighbours.rows, e)
                    end
                    e.time = e.time + dt
                    local hi, hj = units[i].h, units[j].h
                    local dx, dz = math.sin(hi.yaw), math.cos(hi.yaw)
                    if dx * math.sin(hj.yaw) + dz * math.cos(hj.yaw) < 0 then
                        neighbours.oppositeWay = neighbours.oppositeWay + dt
                    else
                        -- along i's heading: > 0 means j is ahead of i
                        local along = (hj.x - hi.x) * dx + (hj.z - hi.z) * dz
                        neighbours.minGap = math.min(neighbours.minGap, math.abs(along))
                    end
                end
            end
        end

        for i, a in ipairs(units) do
            if a.done and not a.finishedAt then
                a.finishedAt = t
            end
            -- headland order: while both are on their headland and this chopper moves, its distance behind the
            -- chopper on the next outer ring, measured along that chopper's course
            local outer = a.outer and units[a.outer]
            if outer and not a.onLand and not outer.onLand and #outer.line > 1 then
                outer.selfS, outer.selfI = track(outer.line, outer.h.x, outer.h.z, outer.selfI, 30)
                outer.twice = outer.twice or unwrapped(outer.line)
                a.projS, a.projI = track(outer.twice, a.h.x, a.h.z, a.projI, 30)
                if math.abs(a.h.speed) > 0.3 and not a.team:isWaiting() then
                    a.m.minRingGap = math.min(a.m.minRingGap or math.huge, outer.selfS - a.projS)
                end
            end
            if a.arrived and not a.done then
                a.m.maxToHarvester = math.max(a.m.maxToHarvester,
                        math.sqrt((a.u.x - a.h.x) ^ 2 + (a.u.z - a.h.z) ^ 2))
            end
            if a.arrived then
                local out = outside(a.u.x, a.u.z)
                if out > 0 then
                    a.m.outsideTime = a.m.outsideTime + dt
                    a.m.maxOutside = math.max(a.m.maxOutside, out)
                    local ast = a.team:harvesterState()
                    if a.onLand and ast and ast.section == "row" then
                        a.m.outsideOnLand = a.m.outsideOnLand + dt
                    end
                elseif not cutAt[cellKey(math.floor(a.u.x), math.floor(a.u.z))] then
                    a.m.cropTime = a.m.cropTime + dt
                    if #a.m.cropAt < 20000 then
                        table.insert(a.m.cropAt, { t = t, x = a.u.x, z = a.u.z, mode = a.mode })
                    end
                end
            end
            for j, b in ipairs(units) do
                if i ~= j then
                    local duu = math.sqrt((a.u.x - b.u.x) ^ 2 + (a.u.z - b.u.z) ^ 2)
                    local duh = math.sqrt((a.u.x - b.h.x) ^ 2 + (a.u.z - b.h.z) ^ 2)
                    a.m.minToUnloader = math.min(a.m.minToUnloader, duu)
                    if i < j then
                        local key = i * 1000 + j
                        local e = openClose[key]
                        if duu < o.closeUnloaders then
                            if not e then
                                e = { a = i, b = j, from = t, minDistance = duu }
                                openClose[key] = e
                                table.insert(close, e)
                            end
                            e.to = t
                            if duu < e.minDistance then
                                e.minDistance, e.at = duu, t
                                e.where = { ax = a.u.x, az = a.u.z, bx = b.u.x, bz = b.u.z, amode = a.mode, bmode = b.mode }
                            end
                        else
                            openClose[key] = nil
                        end
                    end
                    -- a harvester that has not started yet would wait at the field edge in the game
                    if b.started and not b.parked then
                        a.m.minToForeignHarvester = math.min(a.m.minToForeignHarvester, duh)
                    elseif b.parked and duh < 30 then
                        a.m.minRoomToParked = math.min(a.m.minRoomToParked, room(
                                outlineCorners(a.u.x, a.u.z, a.u.yaw, o.unloaderOutline),
                                outlineCorners(b.h.x, b.h.z, b.h.yaw, o.parkedOutline)))
                    end
                end
            end
        end

        if o.sampleEvery and t >= nextSample then
            nextSample = nextSample + o.sampleEvery
            local row = { t = t, units = {} }
            for _, s in ipairs(units) do
                table.insert(row.units, { hx = s.h.x, hz = s.h.z, hyaw = s.h.yaw, ux = s.u.x, uz = s.u.z,
                                          uyaw = s.u.yaw, mode = s.mode,
                                          cutting = s.team:harvesterState().isWorking and s.h.speed > 0.5 })
            end
            table.insert(samples, row)
        end
        if allDone then
            break
        end
    end

    local cells, harvested = 0, 0
    for ix = 0, W - 1 do
        for iz = 0, H - 1 do
            cells = cells + 1
            if cutAt[cellKey(ix, iz)] then
                harvested = harvested + 1
            end
        end
    end
    local result = { time = t, harvested = harvested / cells, units = {}, samples = samples, courses = courses,
                     minUnloaderDistance = math.huge, minUnloaderToForeignHarvester = math.huge,
                     minRoomToParkedHarvester = math.huge, width = W, height = H, closeUnloaders = close,
                     neighbours = neighbours, laneCutAtFirstLand = laneCutAtFirstLand }
    for _, s in ipairs(units) do
        local m = s.m
        m.finishedAt = s.finishedAt
        m.harvesterEnd = { x = s.h.x, z = s.h.z, yaw = s.h.yaw }
        m.unloaderEnd = { x = s.u.x, z = s.u.z, yaw = s.u.yaw }
        m.arrived = s.arrived
        table.insert(result.units, m)
        result.minUnloaderDistance = math.min(result.minUnloaderDistance, m.minToUnloader)
        result.minUnloaderToForeignHarvester = math.min(result.minUnloaderToForeignHarvester, m.minToForeignHarvester)
        result.minRoomToParkedHarvester = math.min(result.minRoomToParkedHarvester, m.minRoomToParked)
    end
    return result
end
