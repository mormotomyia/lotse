--[[
FS25_Lotse - ConflictChecker
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Checks a set of field courses (one per harvester) against each other. Pure logic, used by the tests and
available to the course generator. tests/test_course_conflict.lua describes the behaviour.

Model:
  * All vehicles drive at the same constant speed. Time is measured in metres driven (speed 1).
  * A course starts after course.startDelay metres (default 0). Before that the vehicle stands at its first
    waypoint, after its last waypoint it stays there. Both count as obstacles.
  * Waypoints are connected by straight lines, also between turnStart and turnEnd: the turn manoeuvre the
    driver makes there is approximated by a straight connection at the same speed.
Reports:
  * minDistance between any two vehicle centres (and when / which pair), and minClearance: the smallest room
    between them, the centre distance less half the width of each (headerWidth; parkedWidth, the header folded,
    on its way to its parking place, the "park" section, after its course end, and waiting outside the field before
    it drives in, a course beginning with an "entry" section)
  * head-on encounters (not while one of them is in a turn, between turnStart and turnEnd: there the heading of
    the straight connection is not where it goes; the distances still count): opposite headings (more than 135 degrees apart), facing each other, closer than
    `lookahead`, and sideways (across the heading) less than the two half widths + margin apart, i.e. on the
    same or a neighbouring track. One entry per pair and encounter.
  ok = no head-on encounter and minClearance >= margin
]]

ConflictChecker = {}

ConflictChecker.DEFAULTS = {
    margin = 1.0,        -- m, extra room between the headers
    parkedWidth = 3.3,   -- m, a harvester with its header folded
    step = 1.0,          -- m, simulation step (distance driven per step)
    lookahead = 50.0,    -- m, how far ahead an oncoming vehicle counts as an encounter
    oppositeCos = -0.7,  -- headings whose dot product is below this are opposite
}

local EPS = 1e-9
-- standing at its first waypoint before it sets off: header folded (parked; waiting outside the field to drive in)
local FOLDED_BEFORE_START = { park = true, entry = true }
local cache = setmetatable({}, { __mode = "k" })

--- cumulative distances and segment headings of a course
local function prepare(course)
    local p = cache[course]
    if p then
        return p
    end
    local wps = course.waypoints
    local cum, hx, hz = { 0 }, {}, {}
    for i = 1, #wps - 1 do
        local dx, dz = wps[i + 1].x - wps[i].x, wps[i + 1].z - wps[i].z
        local len = math.sqrt(dx * dx + dz * dz)
        cum[i + 1] = cum[i] + len
        if len > EPS then
            hx[i], hz[i] = dx / len, dz / len
        end
    end
    -- zero length segments take the heading of the segment before, leading ones the next one
    local lastX, lastZ
    for i = 1, #wps - 1 do
        if hx[i] then
            lastX, lastZ = hx[i], hz[i]
        elseif lastX then
            hx[i], hz[i] = lastX, lastZ
        end
    end
    for i = #wps - 1, 1, -1 do
        if hx[i] then
            lastX, lastZ = hx[i], hz[i]
        else
            hx[i], hz[i] = lastX or 0, lastZ or 1
        end
    end
    p = { cum = cum, hx = hx, hz = hz, length = cum[#cum], delay = course.startDelay or 0 }
    cache[course] = p
    return p
end

--- position of a vehicle at time t (metres driven by a vehicle that started at 0)
---@return table x, z, hx, hz (unit heading), moving
function ConflictChecker.positionAt(course, t)
    local p = prepare(course)
    local wps = course.waypoints
    local s = t - p.delay
    if #wps == 1 then
        return { x = wps[1].x, z = wps[1].z, hx = 0, hz = 1, moving = false, parked = FOLDED_BEFORE_START[wps[1].section] == true }
    end
    if s <= 0 then
        return { x = wps[1].x, z = wps[1].z, hx = p.hx[1], hz = p.hz[1], moving = false,
                 parked = FOLDED_BEFORE_START[wps[1].section] == true }
    end
    local n = #wps
    if s >= p.length then
        return { x = wps[n].x, z = wps[n].z, hx = p.hx[n - 1], hz = p.hz[n - 1], moving = false, parked = true }
    end
    -- binary search for the segment containing s
    local lo, hi = 1, n - 1
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if p.cum[mid] <= s then
            lo = mid
        else
            hi = mid - 1
        end
    end
    local i = lo
    local segLen = p.cum[i + 1] - p.cum[i]
    local f = segLen > EPS and (s - p.cum[i]) / segLen or 0
    return {
        x = wps[i].x + f * (wps[i + 1].x - wps[i].x),
        z = wps[i].z + f * (wps[i + 1].z - wps[i].z),
        hx = p.hx[i], hz = p.hz[i], moving = true, turning = wps[i].turnStart == true,
        parked = wps[i + 1].section == "park",
    }
end

--- true if a and b face each other on the same or a neighbouring track
local function headOn(a, b, lateralLimit, opt)
    if a.turning or b.turning then
        return false                -- the straight line standing for a turn says nothing about where it goes
    end
    if a.hx * b.hx + a.hz * b.hz > opt.oppositeCos then
        return false
    end
    local dx, dz = b.x - a.x, b.z - a.z
    local dist = math.sqrt(dx * dx + dz * dz)
    if dist > opt.lookahead then
        return false
    end
    local aheadOfA = dx * a.hx + dz * a.hz
    local aheadOfB = -(dx * b.hx + dz * b.hz)
    if aheadOfA <= 0 or aheadOfB <= 0 then
        return false
    end
    local lateral = math.abs(a.hx * dz - a.hz * dx)
    if lateral >= lateralLimit then
        return false
    end
    return true, lateral, dist
end

---@param courses table[] one course per vehicle (waypoints, startDelay)
---@param opts table headerWidth (required), margin, step, lookahead
---@return table ok, minDistance, minPair, minTime, headOn = { { a, b, t, lateral, distance } }
function ConflictChecker.check(courses, opts)
    local opt = {}
    for k, v in pairs(ConflictChecker.DEFAULTS) do
        opt[k] = v
    end
    for k, v in pairs(opts or {}) do
        opt[k] = v
    end
    assert(opt.headerWidth, "headerWidth required")
    local function halfWidth(pos)
        return (pos.parked and opt.parkedWidth or opt.headerWidth) / 2
    end

    local tEnd = 0
    for _, c in ipairs(courses) do
        local p = prepare(c)
        tEnd = math.max(tEnd, p.delay + p.length)
    end

    local result = { minDistance = math.huge, minClearance = math.huge, headOn = {} }
    local inEncounter = {}
    local nSteps = math.ceil(tEnd / opt.step)
    for k = 0, nSteps do
        local t = math.min(k * opt.step, tEnd)
        local pos = {}
        for i, c in ipairs(courses) do
            pos[i] = ConflictChecker.positionAt(c, t)
        end
        for i = 1, #courses - 1 do
            for j = i + 1, #courses do
                local a, b = pos[i], pos[j]
                local d = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
                if d < result.minDistance then
                    result.minDistance = d
                    result.minPair = { i, j }
                    result.minTime = t
                end
                local room = halfWidth(a) + halfWidth(b)
                result.minClearance = math.min(result.minClearance, d - room)
                local key = i * 100 + j
                local isHeadOn, lateral, dist = headOn(a, b, room + opt.margin, opt)
                if isHeadOn then
                    if not inEncounter[key] then
                        table.insert(result.headOn, { a = i, b = j, t = t, lateral = lateral, distance = dist })
                    end
                    inEncounter[key] = true
                else
                    inEncounter[key] = false
                end
            end
        end
    end
    result.ok = #result.headOn == 0 and result.minClearance >= opt.margin
    return result
end
