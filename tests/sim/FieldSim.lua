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
    dt = 0.05,                      -- s
    maxTime = 6000,                 -- s
    sampleEvery = nil,              -- s, record positions for pictures; nil: none
}

local function cellKey(ix, iz)
    return ix * 100000 + iz
end

---@param opts table|nil overrides of FieldSim.DEFAULTS
---@return table time, harvested (0..1), units = {{finishedAt, outsideTime, maxOutside, outsideOnLand (s outside
---         while its chopper harvests its land), cropTime, minToUnloader, minToForeignHarvester, maxToHarvester,
---         minRingGap (m the chopper was at least behind the one on the next outer ring while both harvested their
---         headland, measured along the outer one's course; negative = ahead of it; nil for the outermost)}}, minUnloaderDistance, minUnloaderToForeignHarvester, samples, courses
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
                  minToUnloader = math.huge, minToForeignHarvester = math.huge, maxToHarvester = 0 },
        })
    end


    local function cut(pose)
        local half = o.workingWidth / 2
        for off = -half + 0.25, half - 0.25, 0.5 do
            local cx, cz = pose.x + pose.dirZ * off, pose.z - pose.dirX * off
            if outside(cx, cz) == 0 then
                local k = cellKey(math.floor(cx), math.floor(cz))
                cutAt[k] = cutAt[k] or true
            end
        end
    end

    -- the field's operations lead: keeps the choppers on the headland rings in order (mod code)
    local coordinator = FieldCoordinator.new(courses, { minGap = o.ringGap })

    local dt, t = o.dt, 0
    local samples, nextSample = {}, 0
    while t < o.maxTime do
        local allDone = true
        local states = {}
        for v, s in ipairs(units) do
            local st = s.team:harvesterState()
            states[v] = { x = s.h.x, z = s.h.z, dirX = math.sin(s.h.yaw), dirZ = math.cos(s.h.yaw),
                          onHeadland = st == nil or st.section == "headland" }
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
            s.u:step(dt, unloaderCmd)
            s.h:step(dt, harvesterCmd)
            local working = state.isWorking and pose.speed > 0.5
            if working then
                cut(pose)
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
                    if a.onLand then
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
                    -- a harvester that has not started yet would wait at the field edge in the game
                    if b.started then
                        a.m.minToForeignHarvester = math.min(a.m.minToForeignHarvester, duh)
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
                     minUnloaderDistance = math.huge, minUnloaderToForeignHarvester = math.huge }
    for _, s in ipairs(units) do
        local m = s.m
        m.finishedAt = s.finishedAt
        m.arrived = s.arrived
        table.insert(result.units, m)
        result.minUnloaderDistance = math.min(result.minUnloaderDistance, m.minToUnloader)
        result.minUnloaderToForeignHarvester = math.min(result.minUnloaderToForeignHarvester, m.minToForeignHarvester)
    end
    return result
end
