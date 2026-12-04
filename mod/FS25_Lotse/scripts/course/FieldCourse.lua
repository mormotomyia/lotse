--[[
FS25_Lotse - FieldCourse
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Field course for 1 to 4 harvesters (combines or forage harvesters) on one field, in the format of
docs/course-format.md. Pure logic, no engine calls. Strategy and limits: docs/field-course.md.
tests/test_course_field.lua and tests/test_course_multi.lua describe the behaviour.

Strategy "lands":
  1. Headland: nHeadlands is rounded up to a multiple of nVehicles and the rounds are dealt round-robin
     (Courseplay rules, HeadlandPlan). All vehicles drive the headland in the same direction (on the side
     where the rows start: toward -w). Each vehicle starts its rounds so that it ends straight behind the
     first row of its own land, so the outer vehicle is always ahead of the inner one.
  2. Rows: evenly spaced (at most the working width apart) inside the innermost headland, cut into nVehicles
     lands of adjacent rows with about the same work. Every land is worked up and down, from its low side (w)
     to its high side, all lands in the same direction. So a land border is worked at the very start by the
     vehicle on one side and at the very end by the vehicle on the other side; splitLands enforces that in
     time. Neighbouring harvesters never meet on adjacent rows.
  3. startDelay (metres at the common speed) makes all vehicles finish the headland at the same moment, so
     nobody turns on a headland that is still being harvested and all lands start together.
  4. harvestedSide follows from the planned timing: a side counts as harvested if the cell one working width
     beside the waypoint was cut by another pass (row or headland round) before the vehicle gets there.

Requires CourseGeometry, HeadlandPlan, CourseCoverage (load them first).
]]

FieldCourse = {}

FieldCourse.STRATEGY = "lands"

FieldCourse.DEFAULTS = {
    waypointDistance = 5.0,     -- m, maximum distance between waypoints on straight sections
    maxCrossTrackError = 0.2,   -- m, a headland vertex the vehicle can't round within this is a corner turn
    cellsPerWidth = 4,          -- resolution of the harvest time grid used for harvestedSide
    preferredSide = "left",     -- harvestedSide when both sides are harvested (combine pipe side)
    landClearance = 50.0,       -- m of work, see splitLands: slack between the two rows at a land border
    headerMargin = 1.0,         -- m, room between two headers (as ConflictChecker.DEFAULTS.margin)
}

local EPS = 1e-6

local function isInteger(v)
    return type(v) == "number" and v == math.floor(v)
end

local function validate(p)
    if type(p.boundary) ~= "table" or #p.boundary < 3 then
        return "boundary needs at least 3 points"
    end
    if type(p.workingWidth) ~= "number" or p.workingWidth <= 0 then
        return "workingWidth must be > 0"
    end
    local headerWidth = p.headerWidth or p.workingWidth
    if type(headerWidth) ~= "number" or headerWidth < p.workingWidth then
        return "headerWidth must be >= workingWidth"
    end
    local n = p.nVehicles or 1
    if not isInteger(n) or n < 1 or n > 4 then
        return "nVehicles must be 1, 2, 3 or 4"
    end
    local nHeadlands = p.nHeadlands or 0
    if not isInteger(nHeadlands) or nHeadlands < 0 then
        return "nHeadlands must be a whole number >= 0"
    end
    local r = p.turningRadius or 0
    if type(r) ~= "number" or r < 0 then
        return "turningRadius must be >= 0"
    end
    if p.rowAngle ~= nil and type(p.rowAngle) ~= "number" then
        return "rowAngle must be a number (radians) or nil"
    end
    return nil
end

--- Split rows into n lands of adjacent rows with about the same total cost, each at least minRows rows.
--- Border rule: all lands start at the same moment. Harvester k must not reach its last row (next to the border)
--- before harvester k+1 has finished its first row (the other side of the border) plus `clearance`:
--- cost of land k without its last row >= cost of the first row of land k+1 + clearance.
---@param costs number[] work per row (metres incl. turn), in row order
---@param clearance number|nil metres, default 0
---@return table|nil list of { firstRow, lastRow }, or nil and "rows" (too few rows) / "timing" (no safe border)
function FieldCourse.splitLands(costs, n, minRows, clearance)
    clearance = clearance or 0
    local m = #costs
    if m < n * minRows then
        return nil, "rows"
    end
    local prefix = { [0] = 0 }
    for i = 1, m do
        prefix[i] = prefix[i - 1] + costs[i]
    end
    local lands, first = {}, 1
    for k = 1, n - 1 do
        local target = prefix[m] * k / n
        local best, bestErr = nil, math.huge
        for e = first + minRows - 1, m - (n - k) * minRows do
            local beforeLast = prefix[e - 1] - prefix[first - 1]
            local safe = beforeLast >= costs[e + 1] + clearance - EPS
            local err = math.abs(prefix[e] - target)
            if safe and err < bestErr - EPS then
                best, bestErr = e, err
            end
        end
        if best == nil then
            return nil, "timing"
        end
        table.insert(lands, { first, best })
        first = best + 1
    end
    table.insert(lands, { first, m })
    return lands
end

local MULTIPLE_PIECES = "a row would cross the field more than once (field concave across the rows), not supported yet"

--- u range of the row at w. With wholeSwath, the row reaches as far as any part of its swath (w +- W/2) is inside
--- the polygon, so it also covers angled ends and steps narrower than a working width (the row then runs
--- partly over the headland, which is harvested before). Without, the row centre stays inside the polygon.
---@return table|nil { u0, u1 }, string|nil error
local function rowInterval(inner, f, w, W, wholeSwath, vertexWs)
    local samples = { w }
    if wholeSwath then
        table.insert(samples, w - W / 2 + EPS)
        table.insert(samples, w + W / 2 - EPS)
        for _, vw in ipairs(vertexWs) do
            if vw > w - W / 2 and vw < w + W / 2 then
                table.insert(samples, vw - EPS)
                table.insert(samples, vw + EPS)
            end
        end
    end
    local pieces = {}
    for i, s in ipairs(samples) do
        local intervals = CourseGeometry.lineIntervals(inner, f, s)
        if i == 1 and #intervals > 1 then
            return nil, MULTIPLE_PIECES
        end
        for _, iv in ipairs(intervals) do
            table.insert(pieces, iv)
        end
    end
    if #pieces == 0 then
        return nil
    end
    table.sort(pieces, function(a, b)
        return a[1] < b[1]
    end)
    local u0, u1 = pieces[1][1], pieces[1][2]
    for i = 2, #pieces do
        if pieces[i][1] > u1 + EPS then
            return nil, MULTIPLE_PIECES
        end
        u1 = math.max(u1, pieces[i][2])
    end
    return { u0, u1 }
end

--- rows (w across, u0..u1 along) inside the polygon, evenly spaced, at most the working width apart
---@return table|nil rows, string|nil error, number spacing
local function makeRows(inner, f, W, wholeSwath)
    local wmin, wmax = math.huge, -math.huge
    local vertexWs = {}
    for _, p in ipairs(inner) do
        local _, w = CourseGeometry.toFrame(f, p.x, p.z)
        wmin, wmax = math.min(wmin, w), math.max(wmax, w)
        table.insert(vertexWs, w)
    end
    -- rows spread evenly: spacing <= W, so neighbouring passes overlap a little instead of one odd last row
    local n = math.max(1, math.ceil((wmax - wmin) / W - EPS))
    local spacing = (wmax - wmin) / n
    local rows = {}
    for i = 1, n do
        local w = wmin + (i - 0.5) * spacing
        local iv, err = rowInterval(inner, f, w, W, wholeSwath, vertexWs)
        if err then
            return nil, err
        end
        if iv then
            table.insert(rows, { index = #rows + 1, w = w, u0 = iv[1], u1 = iv[2] })
        end
    end
    if #rows == 0 then
        return nil, "no rows fit into the field"
    end
    return rows, nil, spacing
end

--- orient a headland ring so that it runs clockwise in the (w, u) plane: on its low-u side it heads toward -w
local function orientRing(ring, f)
    local a = 0
    local n = #ring
    for i = 1, n do
        local u1, w1 = CourseGeometry.toFrame(f, ring[i].x, ring[i].z)
        local u2, w2 = CourseGeometry.toFrame(f, ring[i % n + 1].x, ring[i % n + 1].z)
        a = a + w1 * u2 - w2 * u1
    end
    if a > 0 then
        local r = {}
        for i = n, 1, -1 do
            table.insert(r, ring[i])
        end
        return r
    end
    return ring
end

local function distance(a, b)
    return math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
end

--- course builder: appends waypoints, keeps the turn flags consistent
local function newBuilder(spacing)
    local b = { wps = {}, spacing = spacing }
    function b.add(x, z, attrs)
        local wp = { x = x, z = z }
        for k, v in pairs(attrs) do
            wp[k] = v
        end
        table.insert(b.wps, wp)
        return wp
    end
    function b.last()
        return b.wps[#b.wps]
    end
    --- straight line from the last waypoint to (x, z)
    function b.lineTo(x, z, attrs)
        local l = b.last()
        for _, p in ipairs(CourseGeometry.densify(l.x, l.z, x, z, b.spacing)) do
            b.add(p.x, p.z, attrs)
        end
    end
    --- a turn manoeuvre (made by the driver) from the last waypoint to a new one at (x, z)
    function b.turnTo(x, z, attrs)
        b.last().turnStart = true
        local wp = b.add(x, z, attrs)
        wp.turnEnd = true
        return wp
    end
    return b
end

--- one full round on a ring, from start point s (already the last waypoint) back to s
local function addRound(b, ring, s, headlandIndex, R, opt)
    local n = #ring
    local keys = { { x = s.x, z = s.z } }
    local function push(p)
        if distance(keys[#keys], p) > EPS then
            table.insert(keys, { x = p.x, z = p.z })
        end
    end
    for j = 1, n do
        push(ring[(s.edge + j - 1) % n + 1])
    end
    push(s)
    local attrs = { section = "headland", headlandIndex = headlandIndex }
    for j = 2, #keys do
        b.lineTo(keys[j].x, keys[j].z, attrs)
        if j < #keys then
            local a, c = keys[j - 1], keys[j + 1]
            local theta = CourseGeometry.deflection(a.x, a.z, keys[j].x, keys[j].z, c.x, c.z)
            local crossTrackError = theta < math.pi - EPS and R * (1 / math.cos(theta / 2) - 1) or math.huge
            if crossTrackError > opt.maxCrossTrackError then
                b.turnTo(keys[j].x, keys[j].z, attrs)
            end
        end
    end
end

--- the point of the ring straight behind (x, z), looking back along the rows (-u); nearest point if there is none
local function ringPointBehind(ring, f, x, z)
    local u, w = CourseGeometry.toFrame(f, x, z)
    local best
    for _, hit in ipairs(CourseGeometry.lineHits(ring, f, w)) do
        if hit.u <= u + EPS then
            best = hit
        end
    end
    return best or CourseGeometry.nearestOnPolygon(ring, x, z)
end

--- start points of the vehicle's headland rounds, so that the last round ends straight behind (x, z)
local function roundStarts(rings, ringIds, f, x, z, W, R)
    local starts = {}
    local m = #ringIds
    if m == 0 then
        return starts
    end
    starts[m] = ringPointBehind(rings[ringIds[m]], f, x, z)
    for j = m - 1, 1, -1 do
        local ring, s = rings[ringIds[j + 1]], starts[j + 1]
        local a, c = ring[s.edge], ring[s.edge % #ring + 1]
        local len = distance(a, c)
        local length = HeadlandPlan.getTransitionLength((ringIds[j + 1] - ringIds[j]) * W, R)
        local bx, bz = s.x - length * (c.x - a.x) / len, s.z - length * (c.z - a.z) / len
        starts[j] = ringPointBehind(rings[ringIds[j]], f, bx, bz)
    end
    return starts
end

--- heading at waypoint i: toward the next one, at turnStart / the end from the previous one
local function headingAt(wps, i)
    local a, b = wps[i], wps[i + 1]
    if b == nil or a.turnStart or distance(a, b) < EPS then
        a, b = wps[i - 1], wps[i]
    end
    if a == nil then
        return 0, 1
    end
    local len = distance(a, b)
    if len < EPS then
        return 0, 1
    end
    return (b.x - a.x) / len, (b.z - a.z) / len
end

--- set harvestedSide on every working waypoint from the planned timing of all courses
local function setHarvestedSides(courses, boundary, W, opt)
    local grid = CourseCoverage.new(boundary, W / opt.cellsPerWidth)
    local courseNos = {}
    for v, c in ipairs(courses) do
        courseNos[v] = CourseCoverage.addCourse(grid, c)
    end
    local function harvested(x, z, t, ownPass)
        if not CourseGeometry.isInside(boundary, x, z) then
            return false
        end
        local tc, pass = CourseCoverage.harvestInfo(grid, x, z)
        return tc ~= nil and tc < t and pass ~= ownPass
    end
    for v, c in ipairs(courses) do
        local wps = c.waypoints
        local t = c.startDelay
        for i, wp in ipairs(wps) do
            if i > 1 then
                t = t + distance(wps[i - 1], wp)
            end
            if wp.section == "row" or wp.section == "headland" then
                local hx, hz = headingAt(wps, i)
                local lx, lz = CourseGeometry.leftOf(hx, hz)
                local own = CourseCoverage.passKey(courseNos[v], wp)
                local left = harvested(wp.x + W * lx, wp.z + W * lz, t, own)
                local right = harvested(wp.x - W * lx, wp.z - W * lz, t, own)
                if left and right then
                    wp.harvestedSide = opt.preferredSide
                elseif left then
                    wp.harvestedSide = "left"
                elseif right then
                    wp.harvestedSide = "right"
                end
            end
        end
    end
end

--- Generate one course per vehicle.
---@param p table boundary, workingWidth, headerWidth, nVehicles, nHeadlands, turningRadius, rowAngle (optional),
--- options (optional overrides of FieldCourse.DEFAULTS)
---@return table|nil courses, string|nil error
function FieldCourse.generate(p)
    local err = validate(p)
    if err then
        return nil, err
    end
    local opt = {}
    for k, v in pairs(FieldCourse.DEFAULTS) do
        opt[k] = v
    end
    for k, v in pairs(p.options or {}) do
        opt[k] = v
    end
    local W = p.workingWidth
    local H = p.headerWidth or W
    local n = p.nVehicles or 1
    local R = p.turningRadius or 0
    local boundary = CourseGeometry.simplify(p.boundary)
    if #boundary < 3 then
        return nil, "boundary has less than 3 distinct corners"
    end
    local nHeadlands = HeadlandPlan.adjustHeadlandCount(p.nHeadlands or 0, n)
    local f = CourseGeometry.frame(p.rowAngle or CourseGeometry.longestEdgeAngle(boundary))

    local rings = {}
    for i = 1, nHeadlands do
        local ring, e = CourseGeometry.offsetInward(boundary, (i - 0.5) * W)
        if ring == nil then
            return nil, e
        end
        rings[i] = orientRing(ring, f)
    end
    local inner, e = CourseGeometry.offsetInward(boundary, nHeadlands * W)
    if inner == nil then
        return nil, e
    end
    local rows, rowErr, spacing = makeRows(inner, f, W, nHeadlands > 0)
    if rows == nil then
        return nil, rowErr
    end
    if n > 1 and 2 * spacing < H + opt.headerMargin then
        return nil, string.format("headerWidth %.1f m too wide: harvesters on different lands are only 2 rows (%.1f m) apart",
                H, 2 * spacing)
    end
    local costs = {}
    for i, r in ipairs(rows) do
        costs[i] = (r.u1 - r.u0) + math.max(W, math.pi * R)
    end
    local lands, why = FieldCourse.splitLands(costs, n, n > 1 and 2 or 1, opt.landClearance)
    if why == "rows" then
        return nil, string.format("field too narrow for %d harvesters (%d rows, need 2 per harvester)", n, #rows)
    elseif why == "timing" then
        return nil, string.format("no safe split into %d lands: row lengths differ too much, use fewer harvesters", n)
    end

    local courses, headlandLength = {}, {}
    for v = 1, n do
        local b = newBuilder(opt.waypointDistance)
        local land = lands[v]
        local firstRow = rows[land[1]]
        local rx, rz = CourseGeometry.fromFrame(f, firstRow.u0, firstRow.w)
        local ringIds = HeadlandPlan.headlandsForVehicle(v, n, nHeadlands)
        local starts = roundStarts(rings, ringIds, f, rx, rz, W, R)
        for j, k in ipairs(ringIds) do
            local attrs = { section = "headland", headlandIndex = k }
            if j == 1 then
                b.add(starts[j].x, starts[j].z, attrs)
            else
                b.lineTo(starts[j].x, starts[j].z, attrs)
            end
            addRound(b, rings[k], starts[j], k, R, opt)
        end
        local length = 0
        for i = 2, #b.wps do
            length = length + distance(b.wps[i - 1], b.wps[i])
        end
        for j = land[1], land[2] do
            local row = rows[j]
            local ua, ub = row.u0, row.u1
            if (j - land[1]) % 2 == 1 then
                ua, ub = ub, ua
            end
            local ax, az = CourseGeometry.fromFrame(f, ua, row.w)
            local bx, bz = CourseGeometry.fromFrame(f, ub, row.w)
            local attrs = { section = "row", rowIndex = row.index }
            if #b.wps == 0 then
                b.add(ax, az, attrs)
            else
                if j == land[1] then
                    length = length + distance(b.last(), { x = ax, z = az })
                end
                b.turnTo(ax, az, attrs)
            end
            b.lineTo(bx, bz, attrs)
        end
        headlandLength[v] = length
        courses[v] = { vehicleIndex = v, nVehicles = n, workingWidth = W, headerWidth = H,
                       strategy = FieldCourse.STRATEGY, waypoints = b.wps }
    end
    -- everybody reaches the first row of its land at the same moment
    local longest = 0
    for v = 1, n do
        longest = math.max(longest, headlandLength[v])
    end
    for v = 1, n do
        courses[v].startDelay = longest - headlandLength[v]
    end
    setHarvestedSides(courses, boundary, W, opt)
    return courses
end
