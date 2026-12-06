--[[
FS25_Lotse - ApproachStrategies
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Where a called unloader drives to reach its chopper, and how it follows the chopper from there (decided by the user:
several strategies side by side, compared by the loss of the simulated run, tests/sim/Loss.lua). Each strategy has
  plan(driver, nav, pose, team, activePose, forThePipe) -> legs, found   the way to its chopper
  follow(driver, team, pose, activePose, keepBack) -> command | nil      on the chopper's way: the command, else nil
  facesAlong(driver, team, pose) -> boolean                              does it face along the chopper's way there?
  stale(driver, team, goal, activePose, forThePipe) -> boolean            has the target of its way (legs.goal) gone
                                                                          stale, so it plans anew before arriving?
The strategies:
  behindChopper  to a place 12..45 m behind where the chopper is now (the old way); follows the remembered track
  trailEntry     onto the chopper's remembered track (HarvesterTrail) where it gets onto it first, or onto its course
                 ahead where the chopper will have passed by then; follows the remembered track
  courseEntry    onto the chopper's planned course (driven or ahead), the point from which it is behind the chopper
                 soonest (the way there plus catching up on the course); follows the course (it forgets nothing)
  intercept      onto the course ahead, the first point the chopper has just passed when it gets there (its place
                 behind it); follows the course
  meetAhead      (decided by the user: the target is where the chopper will be, not where it is) beside the pipe at
                 the first point of the course ahead, before the chopper's next turn, that it reaches meetLead m
                 before the chopper; there it waits until the chopper is level with it and takes over at the pipe
                 (UnloaderDriver, state "meeting"). Without such a point (or not for the pipe): as behindChopper.
Pure logic, no engine calls: tests/test_approach_strategies.lua.
]]

ApproachStrategies = {}

--- plans to the entries in their order: the first `entryTries` of them the flood reaches; a way round the field (or
--- a detour, except for the pipe) only if no entry has another
local function planToEntries(driver, nav, pose, entries, forThePipe)
    local tried, roundTheField = 0, nil
    for _, e in ipairs(entries) do
        if tried >= driver.entryTries then
            break
        end
        if not (nav.reachable and not nav:reachable(pose, e)) then
            tried = tried + 1
            local legs = nav:tripTo(pose, { x = e.x, z = e.z, yaw = e.yaw }, (driver.failures or 0) + 1)
            if legs then
                legs.goal = e
            end
            if legs and not legs.roundsTheField and (forThePipe or not legs.detour) then
                return legs, true
            end
            if legs and (forThePipe or not legs.detour) then
                roundTheField = roundTheField or legs
            end
        end
    end
    return roundTheField, tried > 0
end

local function placeOf(driver, team, activePose, forThePipe)
    return team:standbyTarget(activePose, forThePipe and driver.pipeApproachBacks[1] or nil)
end

--- the chopper's progress on its course and its speed (nil while it has no course)
local function progress(team)
    local drv = team.driver
    local s0 = drv and drv:getProgress()
    return s0, math.abs((team:harvesterState() or {}).speed or 0), drv and drv:getPath()
end

--- points of the chopper's course every entryStep m from s `from` to `to` (to > from: forwards), with heading and s
local function coursePoints(driver, path, from, to)
    local list, step = {}, driver.entryStep
    local s = from
    while (to >= from and s <= to) or (to < from and s >= to) do
        if s >= 0 and s <= path.length then
            local x, z, i = DrivePath.pointAt(path, s)
            local nx, nz = DrivePath.pointAt(path, s + 1, i)
            table.insert(list, { x = x, z = z, yaw = math.atan2(nx - x, nz - z), s = s })
        end
        s = s + (to >= from and step or -step)
    end
    return list
end

local function trackFollow(_, team, pose, activePose, keepBack)
    return team:standbyCommand(pose, activePose, keepBack)
end

local function trackFaces(driver, team, pose)
    return driver:facesAlongTrack(team, pose)
end

local function courseFollow(_, team, pose, activePose, keepBack)
    return team:courseCommand(pose, activePose, keepBack)
end

local function courseFaces(driver, team, pose)
    return team:facesAlongCourse(pose, driver.trackHeadingCos)
end

local function never()
    return false
end

-- behindChopper ---------------------------------------------------------------------------------------------------

ApproachStrategies.behindChopper = { name = "behindChopper", follow = trackFollow, facesAlong = trackFaces }

--- its target was a place behind the chopper: stale once that place has moved replanStale m away from it
function ApproachStrategies.behindChopper.stale(driver, team, goal, activePose, forThePipe)
    local place = placeOf(driver, team, activePose, forThePipe)
    return place ~= nil and math.sqrt((place.x - goal.x) ^ 2 + (place.z - goal.z) ^ 2) > driver.replanStale
end

function ApproachStrategies.behindChopper.plan(driver, nav, pose, team, activePose, forThePipe)
    local backs = forThePipe and driver.pipeApproachBacks or driver.standbyApproachBacks
    local found, roundTheField = false, nil
    for _, back in ipairs(backs) do
        local t = team and team:standbyTarget(activePose, back)
        if t and nav.reachable and not nav:reachable(pose, t) then
            t = nil                         -- the flood from here does not get there: no use planning
        end
        if t then
            found = true
            local legs = nav:tripTo(pose, { x = t.x, z = t.z, yaw = t.yaw }, (driver.failures or 0) + 1)
            if legs then
                legs.goal = t
            end
            if legs and not legs.roundsTheField and not legs.detour then
                return legs
            end
            -- a detour off the field and back (decided by the user): the next one rather waits on harvested ground
            -- near the chopper until there is a short way; the one needed at the pipe takes it
            if legs and (forThePipe or not legs.detour) then
                roundTheField = roundTheField or legs
            end
        end
    end
    return roundTheField, found
end

-- trailEntry ------------------------------------------------------------------------------------------------------

ApproachStrategies.trailEntry = { name = "trailEntry", follow = trackFollow, facesAlong = trackFaces }

--- its target was a point of the remembered track: stale once the track has forgotten it (measured: cut at the
--- chopper's corner turn); a point of the course ahead is not on the track yet
function ApproachStrategies.trailEntry.stale(driver, team, goal)
    if goal.s ~= nil then
        return false
    end
    local _, off = team:trail():distanceBack(goal.x, goal.z, math.huge)
    return off == nil or off > team.standbyTrackTolerance
end

function ApproachStrategies.trailEntry.plan(driver, nav, pose, team, activePose, forThePipe)
    local trail = team and team:trail()
    local place = team and placeOf(driver, team, activePose, forThePipe)
    if trail and place and trail:length() > place.back + driver.entryStep then
        local entries = {}
        for back = place.back, trail:length(), driver.entryStep do
            local x, z, dx, dz = trail:pointBack(back)
            if x then
                table.insert(entries, { x = x, z = z, yaw = math.atan2(dx, dz) })
            end
        end
        local s0, speed, path = progress(team)
        if s0 and speed > 0.1 then
            for _, p in ipairs(coursePoints(driver, path, s0 + driver.entryStep, s0 + driver.entryAhead)) do
                table.insert(entries, p)
            end
        end
        local valid = {}
        for _, e in ipairs(entries) do
            e.eta = nav:eta(pose, e)
            if e.s == nil or e.s + place.back <= s0 + driver.entrySpeedShare * speed * e.eta then
                table.insert(valid, e)
            end
        end
        table.sort(valid, function(a, b) return a.eta < b.eta end)
        local legs, found = planToEntries(driver, nav, pose, valid, forThePipe)
        if found then
            return legs, true
        end
    end
    return ApproachStrategies.behindChopper.plan(driver, nav, pose, team, activePose, forThePipe)
end

-- courseEntry -----------------------------------------------------------------------------------------------------

ApproachStrategies.courseEntry = { name = "courseEntry", follow = courseFollow, facesAlong = courseFaces,
                                   stale = never }  -- the course forgets nothing

--- for each point: the time until it is in its place behind the chopper (the way there, then catching up on the
--- course at standbyMaxSpeed against the chopper's speed)
local function behindTime(driver, team, nav, pose, e, s0, speed, place)
    e.eta = nav:eta(pose, e)
    local chopperS = s0 + speed * e.eta
    local gap = chopperS - place.back - e.s
    local closing = math.max(team.standbyMaxSpeed - speed, 0.5)
    return e.eta + math.max(0, gap) / closing
end

function ApproachStrategies.courseEntry.plan(driver, nav, pose, team, activePose, forThePipe)
    local s0, speed, path = progress(team)
    local place = team and placeOf(driver, team, activePose, forThePipe)
    if s0 and place and path then
        local entries = coursePoints(driver, path, s0 - place.back, s0 - team.standbyMaxBack)
        if speed > 0.1 then
            for _, p in ipairs(coursePoints(driver, path, s0 + driver.entryStep, s0 + driver.entryAhead)) do
                table.insert(entries, p)
            end
        end
        local valid = {}
        for _, e in ipairs(entries) do
            e.time = behindTime(driver, team, nav, pose, e, s0, speed, place)
            -- a point ahead only where the chopper will have passed (with entrySpeedShare of its speed) by then
            if e.s <= s0 - place.back or e.s + place.back <= s0 + driver.entrySpeedShare * speed * e.eta then
                table.insert(valid, e)
            end
        end
        table.sort(valid, function(a, b) return a.time < b.time end)
        local legs, found = planToEntries(driver, nav, pose, valid, forThePipe)
        if found then
            return legs, true
        end
    end
    return ApproachStrategies.behindChopper.plan(driver, nav, pose, team, activePose, forThePipe)
end

-- meetAhead -------------------------------------------------------------------------------------------------------

ApproachStrategies.meetAhead = { name = "meetAhead", follow = trackFollow, facesAlong = trackFaces }

--- a meeting point is stale once the chopper has passed it (it would wait for nothing); else as behindChopper
function ApproachStrategies.meetAhead.stale(driver, team, goal, activePose, forThePipe)
    if goal.meet then
        local s0 = progress(team)
        return s0 ~= nil and s0 >= goal.s
    end
    return ApproachStrategies.behindChopper.stale(driver, team, goal, activePose, forThePipe)
end

--- the meeting points ahead on the chopper's course before its next turn: beside the pipe (the side it announces)
function ApproachStrategies.meetPoints(driver, team)
    local s0, speed, path = progress(team)
    local state = team and team:harvesterState()
    local sign = state and (state.pipeSide == "left" and 1 or state.pipeSide == "right" and -1 or nil)
    if s0 == nil or path == nil or sign == nil or speed < 0.1 then
        return {}, s0, speed
    end
    local _, _, i = DrivePath.pointAt(path, s0)
    local turnS = DrivePath.nextTurnStartS(path, i) or path.length
    local lateral = (team.escortParams and team.escortParams.pipeLateral) or ChopperEscort.DEFAULTS.pipeLateral
    local list = {}
    for _, p in ipairs(coursePoints(driver, path, s0 + driver.entryStep,
            math.min(s0 + driver.entryAhead, turnS - driver.meetTurnMargin))) do
        local dx, dz = math.sin(p.yaw), math.cos(p.yaw)
        table.insert(list, { x = p.x + dz * lateral * sign, z = p.z - dx * lateral * sign, yaw = p.yaw, s = p.s,
                             meet = true })
    end
    return list, s0, speed
end

function ApproachStrategies.meetAhead.plan(driver, nav, pose, team, activePose, forThePipe)
    if forThePipe and team then
        local points, s0, speed = ApproachStrategies.meetPoints(driver, team)
        local valid = {}
        for _, e in ipairs(points) do
            e.eta = nav:eta(pose, e)
            -- it is there meetLead m before the chopper (by its estimate; the plan check corrects a late one)
            if s0 + speed * e.eta + driver.meetLead <= e.s then
                table.insert(valid, e)
            end
        end
        -- the first (nearest) of them: the chopper gets its unloader soonest
        table.sort(valid, function(a, b) return a.s < b.s end)
        local legs, found = planToEntries(driver, nav, pose, valid, forThePipe)
        if legs then
            return legs, found
        end
    end
    return ApproachStrategies.behindChopper.plan(driver, nav, pose, team, activePose, forThePipe)
end

-- intercept -------------------------------------------------------------------------------------------------------

ApproachStrategies.intercept = { name = "intercept", follow = courseFollow, facesAlong = courseFaces, stale = never }

function ApproachStrategies.intercept.plan(driver, nav, pose, team, activePose, forThePipe)
    local s0, speed, path = progress(team)
    local place = team and placeOf(driver, team, activePose, forThePipe)
    if s0 and place and path and speed > 0.1 then
        local valid = {}
        for _, e in ipairs(coursePoints(driver, path, s0 + driver.entryStep, s0 + driver.entryAhead)) do
            e.eta = nav:eta(pose, e)
            -- the chopper has passed it by its place when it gets there
            if s0 + speed * e.eta - e.s >= place.back then
                table.insert(valid, e)
            end
        end
        table.sort(valid, function(a, b) return a.eta < b.eta end)
        local legs, found = planToEntries(driver, nav, pose, valid, forThePipe)
        if found then
            return legs, true
        end
    end
    return ApproachStrategies.courseEntry.plan(driver, nav, pose, team, activePose, forThePipe)
end
