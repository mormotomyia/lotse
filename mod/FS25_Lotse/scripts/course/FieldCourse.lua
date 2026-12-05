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
     lands of adjacent rows so that the whole field is done as early as possible (planCandidates tries every
     split). The lands are opened in pairs at their common border and worked away from each other; where two
     lands meet, their last rows are driven one behind the other or one after the other, never towards each
     other on neighbouring rows (planLands). When done, every harvester drives straight on out of its last row
     to the field edge and parks there, header folded.
  3. Everybody reaches its first row at the same moment, the second of a pair pairGap later: who would wait for
     that starts further back on its first ring instead (a lead-in), else startDelay.
  4. harvestedSide follows from the planned timing: a side counts as harvested if the cell one working width
     beside the waypoint was cut by another pass (row or headland round) before the vehicle gets there.

Requires CourseGeometry, HeadlandPlan, CourseCoverage, ConflictChecker (load them first).
]]

FieldCourse = {}

FieldCourse.STRATEGY = "lands"

FieldCourse.DEFAULTS = {
    waypointDistance = 5.0,     -- m, maximum distance between waypoints on straight sections
    maxCrossTrackError = 0.2,   -- m, a headland vertex the vehicle can't round within this is a corner turn
    cellsPerWidth = 4,          -- resolution of the harvest time grid used for harvestedSide
    preferredSide = "left",     -- harvestedSide when both sides are harvested (combine pipe side)
    pairGap = 40.0,             -- m, the second harvester of a pair enters its first row this far behind the first
                                -- (and where two lands meet, the one behind its last row)
    parkInset = 5.0,            -- m, when done the harvester drives straight on out of its last row (section
                                -- "park", header folded) and stops this far inside the field edge: its front at the
                                -- edge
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

--- How the lands of one split are worked, nil if they cannot be. The lands are opened in pairs: lands 1+2, 3+4, ...
--- start together at their common border (the second of the pair `pairGap` m later, one behind the other in
--- neighbouring rows, so the first cut through the standing crop is two working widths wide) and are worked away
--- from each other. With an odd number the last land starts at the high edge (next to the headland) and is worked
--- down; one land alone starts at the low edge. Nobody starts before the land before it (the harvester on the next
--- inner ring would otherwise catch up with it on the headland).
--- Where two lands meet (the upward land k and the downward land k + 1) their last rows are neighbours. Harvested at
--- the same time they are driven as a pair opens: the same way, one entering pairGap m or more after the other;
--- otherwise land k + 1 starts later (and the lands after it with it).
local function workLands(costs, prefix, sizes, pairGap)
    local n, lands, first = #sizes, {}, 1
    for k = 1, n do
        local l = { first = first, last = first + sizes[k] - 1 }
        first = l.last + 1
        if n == 1 or k % 2 == 0 then
            l.step = 1                      -- alone, or the second of a pair: up
        else
            l.step = -1                     -- first of a pair down from the border; an odd last land down from the edge
        end
        l.firstRow = l.step == 1 and l.first or l.last
        l.work = prefix[l.last] - prefix[l.first - 1]
        lands[k] = l
    end
    local delay = {}
    local function setStarts()
        for k, l in ipairs(lands) do
            local before = k > 1 and lands[k - 1].start or 0
            l.start = ((k % 2 == 0) and before + pairGap or before) + (delay[k] or 0)
            l.finish = l.start + l.work
        end
    end
    setStarts()
    for k = 2, n - 1, 2 do
        local a, b = lands[k], lands[k + 1]
        local ea, eb = a.finish - costs[a.last], b.finish - costs[b.first]
        local overlap = a.finish > eb + EPS and b.finish > ea + EPS
        if overlap then
            local sameWay = (a.last - a.first) % 2 == (b.last - b.first) % 2
            if not sameWay then
                delay[k + 1] = a.finish - eb            -- land k + 1 enters its last row once land k is done
            elseif math.abs(ea - eb) < pairGap - EPS then
                delay[k + 1] = ea + pairGap - eb        -- land k + 1 follows land k
            end
            setStarts()
        end
    end
    return lands
end

--- The ways to split the rows into n lands of adjacent rows (each at least minRows rows), best first: the earliest
--- end of the whole field (the latest finish, in metres of work from the moment the first land starts), then the
--- least waiting. At most `limit` (default 20).
---@param costs number[] work per row (metres incl. turn), in row order
---@param pairGap number|nil metres, default 0
---@return table|nil list of plans (see planLands), or nil and "rows" (too few rows)
function FieldCourse.planCandidates(costs, n, minRows, pairGap, limit)
    pairGap, limit = pairGap or 0, limit or 20
    local m = #costs
    if m < n * minRows then
        return nil, "rows"
    end
    local prefix = { [0] = 0 }
    for i = 1, m do
        prefix[i] = prefix[i - 1] + costs[i]
    end
    local best, sizes = {}, {}
    local function consider()
        local lands = workLands(costs, prefix, sizes, pairGap)
        local latest, waiting = 0, 0
        for _, l in ipairs(lands) do
            latest = math.max(latest, l.finish)
            waiting = waiting + l.start
        end
        local entry = { lands = lands, latest = latest, waiting = waiting }
        local pos = #best + 1
        while pos > 1 and (best[pos - 1].latest > latest + EPS
                or (math.abs(best[pos - 1].latest - latest) <= EPS and best[pos - 1].waiting > waiting + EPS)) do
            pos = pos - 1
        end
        if pos <= limit then
            table.insert(best, pos, entry)
            best[limit + 1] = nil
        end
    end
    local function split(k, rest)
        if k == n then
            sizes[k] = rest
            consider()
            return
        end
        for size = minRows, rest - (n - k) * minRows do
            sizes[k] = size
            split(k + 1, rest - size)
        end
    end
    split(1, m)
    local out = {}
    for i, e in ipairs(best) do
        out[i] = e.lands
    end
    return out
end

--- The best way to split the rows into n lands (FieldCourse.planCandidates).
---@return table|nil list of { first, last, firstRow, step (+1 up, -1 down), start (m), finish (m) }, or nil and
---        "rows" (too few rows)
function FieldCourse.planLands(costs, n, minRows, pairGap)
    local plans, err = FieldCourse.planCandidates(costs, n, minRows, pairGap, 1)
    if plans == nil then
        return nil, err
    end
    return plans[1]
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

--- distance along the ray from (x, z) in the unit direction (dx, dz) to where it leaves the polygon, nil if never
local function rayExit(polygon, x, z, dx, dz)
    local best
    local n = #polygon
    for i = 1, n do
        local a, c = polygon[i], polygon[i % n + 1]
        local ex, ez = c.x - a.x, c.z - a.z
        local den = dx * ez - dz * ex
        if math.abs(den) > EPS then
            local t = ((a.x - x) * ez - (a.z - z) * ex) / den
            local u = ((a.x - x) * dz - (a.z - z) * dx) / den
            if t > EPS and u >= -EPS and u <= 1 + EPS and (best == nil or t < best) then
                best = t
            end
        end
    end
    return best
end

--- the last `dist` m of the ring before start point s (in driving order, ending just before s)
local function ringBefore(ring, s, dist)
    local n, pts, cur, e = #ring, {}, { x = s.x, z = s.z }, s.edge
    local remaining = dist
    for _ = 1, n + 1 do
        local a = ring[e]
        local len = distance(cur, a)
        if len >= remaining then
            table.insert(pts, { x = cur.x + (a.x - cur.x) * remaining / len, z = cur.z + (a.z - cur.z) * remaining / len })
            break
        end
        if len > EPS then
            table.insert(pts, { x = a.x, z = a.z })
        end
        remaining, cur, e = remaining - len, a, (e - 2) % n + 1
    end
    local out = {}
    for i = #pts, 1, -1 do
        table.insert(out, pts[i])
    end
    return out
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
                -- at the ends of a row look one working width into it: beyond them lies the headland
                local x, z = wp.x, wp.z
                if wp.section == "row" then
                    local function sameRow(o)
                        return o and o.section == "row" and o.rowIndex == wp.rowIndex
                    end
                    if not sameRow(wps[i - 1]) and sameRow(wps[i + 1]) then
                        x, z = x + W * hx, z + W * hz
                    elseif sameRow(wps[i - 1]) and not sameRow(wps[i + 1]) then
                        x, z = x - W * hx, z - W * hz
                    end
                end
                local left = harvested(x + W * lx, z + W * lz, t, own)
                local right = harvested(x - W * lx, z - W * lz, t, own)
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
    if #rows < n * (n > 1 and 2 or 1) then
        return nil, string.format("field too narrow for %d harvesters (%d rows, need 2 per harvester)", n, #rows)
    end
    local build = function(plan)
        return FieldCourse.buildCourses(plan, rows, rings, f, boundary, n, nHeadlands, W, H, R, opt)
    end
    if n == 1 then
        return build(FieldCourse.planLands(costs, 1, 1))
    end
    -- the earliest end first; every plan is checked as a whole (ConflictChecker): where the rows change length close
    -- to a pair border (e.g. at the inner corner of an L) the first of the pair may have to drive back along its row
    -- beside the second; then the next best split is taken
    for _, plan in ipairs(FieldCourse.planCandidates(costs, n, 2, opt.pairGap) or {}) do
        do
            local courses = build(plan)
            if ConflictChecker.check(courses, { headerWidth = H, margin = opt.headerMargin }).ok then
                return courses
            end
        end
    end
    return nil, string.format("no plan without conflicts for %d harvesters on this field, use fewer harvesters", n)
end

--- the courses of all vehicles for a land plan (FieldCourse.planLands)
function FieldCourse.buildCourses(lands, rows, rings, f, boundary, n, nHeadlands, W, H, R, opt)
    local courses, headlandLength, firstRings = {}, {}, {}
    for v = 1, n do
        local b = newBuilder(opt.waypointDistance)
        local land = lands[v]
        local firstRow = rows[land.firstRow]
        local rx, rz = CourseGeometry.fromFrame(f, firstRow.u0, firstRow.w)
        local ringIds = HeadlandPlan.headlandsForVehicle(v, n, nHeadlands)
        local starts = roundStarts(rings, ringIds, f, rx, rz, W, R)
        firstRings[v] = ringIds[1] and { ring = rings[ringIds[1]], start = starts[1], index = ringIds[1] }
        for j, k in ipairs(ringIds) do
            local attrs = { section = "headland", headlandIndex = k }
            if j == 1 then
                b.add(starts[j].x, starts[j].z, attrs)
            else
                b.lineTo(starts[j].x, starts[j].z, attrs)
            end
            addRound(b, rings[k], starts[j], k, R, opt)
        end
        if #ringIds == 0 and land.start > 0 then
            -- no headland: the second of a pair waits land.start m back on the extension of its first row
            local ax, az = CourseGeometry.fromFrame(f, firstRow.u0 - land.start, firstRow.w)
            b.add(ax, az, { section = "connect" })
        end
        local length = 0
        for i = 2, #b.wps do
            length = length + distance(b.wps[i - 1], b.wps[i])
        end
        local lastRow = land.step == 1 and land.last or land.first
        for j = land.firstRow, lastRow, land.step do
            local row = rows[j]
            local ua, ub = row.u0, row.u1
            if math.abs(j - land.firstRow) % 2 == 1 then
                ua, ub = ub, ua
            end
            local ax, az = CourseGeometry.fromFrame(f, ua, row.w)
            local bx, bz = CourseGeometry.fromFrame(f, ub, row.w)
            local attrs = { section = "row", rowIndex = row.index }
            if #b.wps == 0 then
                b.add(ax, az, attrs)
            else
                if j == land.firstRow then
                    length = length + distance(b.last(), { x = ax, z = az })
                end
                b.turnTo(ax, az, attrs)
            end
            b.lineTo(bx, bz, attrs)
        end
        -- done: straight on out of the last row to the field edge, header folded, and parked there (the one done
        -- first where two lands meet thereby clears the way for the other one's last row)
        local before, endWp = b.wps[#b.wps - 1], b.last()
        local dx, dz = endWp.x - before.x, endWp.z - before.z
        local len = math.sqrt(dx * dx + dz * dz)
        local hit = len > EPS and rayExit(boundary, endWp.x, endWp.z, dx / len, dz / len)
        if hit and hit - opt.parkInset > EPS then
            local d = hit - opt.parkInset
            b.lineTo(endWp.x + dx / len * d, endWp.z + dz / len * d, { section = "park" })
        end
        headlandLength[v] = length
        courses[v] = { vehicleIndex = v, nVehicles = n, workingWidth = W, headerWidth = H,
                       strategy = FieldCourse.STRATEGY, waypoints = b.wps }
    end
    -- everybody reaches the first row of its land at the same moment, the second of a pair pairGap m later.
    -- Who would have to wait for that starts further back on its first ring instead and drives the end of that
    -- round twice: a harvester standing at its start could be in the way of one on the next ring.
    local t0 = -math.huge
    for v = 1, n do
        t0 = math.max(t0, headlandLength[v] - lands[v].start)
    end
    for v = 1, n do
        local delay = t0 + lands[v].start - headlandLength[v]
        local fr = firstRings[v]
        if fr and delay > EPS then
            local b = newBuilder(opt.waypointDistance)
            local attrs = { section = "headland", headlandIndex = fr.index }
            for i, p in ipairs(ringBefore(fr.ring, fr.start, delay)) do
                if i == 1 then
                    b.add(p.x, p.z, attrs)
                else
                    b.lineTo(p.x, p.z, attrs)
                end
            end
            local old = courses[v].waypoints
            b.lineTo(old[1].x, old[1].z, attrs)
            b.wps[#b.wps] = old[1]
            for i = 2, #old do
                table.insert(b.wps, old[i])
            end
            courses[v].waypoints = b.wps
            delay = 0
        end
        courses[v].startDelay = delay
    end
    setHarvestedSides(courses, boundary, W, opt)
    -- on the way to its parking place its unloader stays on the side it was on in the last row
    for _, c in ipairs(courses) do
        local side
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "park" then
                wp.harvestedSide = side
            else
                side = wp.harvestedSide
            end
        end
    end
    return courses
end

