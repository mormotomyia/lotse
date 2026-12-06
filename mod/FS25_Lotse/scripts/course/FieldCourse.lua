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
     first row of its own land, so the outer vehicle is always ahead of the inner one. (Its rounds start at the
     common corner; then it drives on along its harvested round to behind its first row. If that point lies just
     before the start of its last round, a transition past the corner, that round ends there, not a round later.)
  2. Rows: evenly spaced (at most the working width apart) inside the innermost headland, cut into nVehicles
     lands of adjacent rows so that the whole field is done as early as possible (planCandidates tries every
     split). The lands start outside-in (decided by the user on 2026-12-06, planLands / rowOrder): the two outer
     lands start at the long edge next to the harvested headland and are worked toward the middle of the field, so
     every row has the headland or the row before beside it, a free side for the unloader. A land in the middle
     (3 or 4 harvesters, at least 3 rows) opens with one cut in its own middle and is then worked bed-wise around
     it, each next row on the other side of the cut, going round toward preferredSide (its unloader rides there).
     Rows alternate direction. Where two lands meet, the two rows
     are driven one behind the other (the same way, pairGap apart) or one after the other, never towards each
     other on neighbouring rows, and never beside the opening cut of a middle land. The innermost harvester gets
     the land it reaches first after its rounds (with the cross lane: the one at the edge where the lane ends).
     When done, every harvester drives straight on out of its last row to the field edge and parks there, header
     folded.
  3. Every land starts as soon as its harvester is there, not before the land of the harvester on the next outer
     ring; who would be early waits outside the field (startDelay).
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
    pairGap = 40.0,             -- m, where two lands meet and their rows are driven at the same time, the one behind
                                -- enters its row this far after the other
    afterGap = 40.0,            -- m, where two lands meet and their rows are driven one after the other, the second
                                -- enters its row this far after the first has left its row (the real timing differs
                                -- from the plan by a minute and more: on the field FieldCoordinator makes sure)
    ringGap = 40.0,             -- m, an inner harvester sets off so that it ends its rounds this far behind the outer one
    parkInset = 5.0,            -- m, when done the harvester drives straight on out of its last row (section
                                -- "park", header folded) and stops this far inside the field edge: its front at the
                                -- edge
    headerMargin = 1.0,         -- m, room between two headers (as ConflictChecker.DEFAULTS.margin)
    crossLane = true,           -- more than 2 harvesters: the innermost one cuts a lane across the rows in the middle
    crossLaneMinRowLength = 400,-- m, only where rows are at least this long (an unloader is full after about 400 m)
    startOutside = 3.0,         -- m, every harvester starts this far outside the field edge (in the strip between
                                -- field and road), header folded, and drives in from there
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

--- The order in which land k of n works its rows first..last (decided by the user on 2026-12-06: outside-in).
--- Land 1 starts at the low edge and is worked up, the last land starts at the high edge and is worked down: both
--- start next to the harvested headland and work toward the middle of the field, so every row has the headland or
--- the row before beside it. One land alone is worked up from the low edge. A land in the middle borders no
--- harvested edge: it opens with one cut in its own middle and is then worked bed-wise around it, each next row on
--- the other side of the cut (highFirst: the first one above it), so after the opening cut every row has a harvested
--- row beside it. Rows alternate direction (the first row of every land is driven from u0 to u1).
local function rowOrder(first, last, k, n, highFirst)
    local order = {}
    if k == 1 then
        for r = first, last do
            table.insert(order, r)
        end
    elseif k == n then
        for r = last, first, -1 do
            table.insert(order, r)
        end
    else
        -- the side worked first gets the extra row of an even land, so the two sides alternate to the end
        local half = math.floor((last - first) / 2)
        local cut = highFirst and first + half or last - half
        local up, down, high = cut + 1, cut - 1, highFirst
        table.insert(order, cut)
        while up <= last or down >= first do
            if high then
                table.insert(order, up)
                up = up + 1
            else
                table.insert(order, down)
                down = down - 1
            end
            high = not high
        end
    end
    return order
end

--- How the lands of one split are worked (rowOrder). Every land starts as soon as its harvester is there, but not
--- before the land before it (the harvester on the next inner ring would otherwise catch up with it on the headland).
--- Where two lands meet (row `last` of land k and row `first` of land k + 1) the two rows are neighbours. Harvested
--- at the same time they are driven one behind the other: the same way, one entering pairGap m or more after the
--- other; otherwise (or if one of them is the opening cut of a middle land, which never runs beside a row another
--- harvester drives) one after the other, afterGap m apart: land k + 1 starts later (and the lands after it with it).
---@param highFirst table per middle land k: true if it works the row above its opening cut first
local function workLands(costs, sizes, pairGap, afterGap, timing, highFirst)
    local arrival, extra = timing and timing.arrival or {}, timing and timing.extra or {}
    local n, lands, first = #sizes, {}, 1
    for k = 1, n do
        local l = { first = first, last = first + sizes[k] - 1, at = {} }
        first = l.last + 1
        l.order = rowOrder(l.first, l.last, k, n, highFirst[k])
        l.firstRow = l.order[1]
        -- per row: when it is entered and left (m after the land's start), the way it is driven (+1: u0 to u1)
        local t = 0
        for j, r in ipairs(l.order) do
            l.at[r] = { enter = t, leave = t + costs[r], way = j % 2 == 1 and 1 or -1,
                        opening = j == 1 and k > 1 and k < n }
            t = t + costs[r]
        end
        l.work = t
        l.extra = extra[k] or 0
        lands[k] = l
    end
    local delay = {}
    local function setStarts()
        for k, l in ipairs(lands) do
            local before = k > 1 and lands[k - 1].start or 0
            l.start = math.max(arrival[k] or 0, before) + (delay[k] or 0)
            l.finish = l.start + l.work + l.extra
        end
    end
    setStarts()
    for k = 1, n - 1 do
        local a, b = lands[k], lands[k + 1]
        local ra, rb = a.at[a.last], b.at[b.first]
        local ea, la = a.start + ra.enter, a.start + ra.leave
        local eb, lb = b.start + rb.enter, b.start + rb.leave
        if ra.way ~= rb.way or ra.opening or rb.opening then
            -- one after the other, afterGap apart: land k + 1 enters its row afterGap after land k has left its row
            if la + afterGap > eb + EPS and lb + afterGap > ea + EPS then
                delay[k + 1] = la + afterGap - eb
                setStarts()
            end
        elseif la > eb + EPS and lb > ea + EPS and math.abs(ea - eb) < pairGap - EPS then
            delay[k + 1] = ea + pairGap - eb            -- land k + 1 follows land k
            setStarts()
        end
    end
    for _, l in ipairs(lands) do
        l.at = nil
    end
    return lands
end

--- The fewest rows land k of n needs: minRows, a middle land at least 3 (its opening cut between two of its own rows)
local function minRowsOf(k, n, minRows)
    if k > 1 and k < n then
        return math.max(minRows, 3)
    end
    return minRows
end

--- The fewest rows n lands need (FieldCourse.planCandidates with minRows).
function FieldCourse.rowsNeeded(n, minRows)
    local sum = 0
    for k = 1, n do
        sum = sum + minRowsOf(k, n, minRows)
    end
    return sum
end

--- The ways to split the rows into n lands of adjacent rows (each at least minRows rows, a middle land at least 3),
--- best first: the earliest end of the whole field (the latest finish, in metres of work from the moment the first
--- land starts), then the least waiting. At most `limit` (default 20).
---@param costs number[] work per row (metres incl. turn), in row order
---@param pairGap number|nil metres, default 0
---@return table|nil list of plans (see planLands), or nil and "rows" (too few rows)
---@param timing table|nil arrival[k] (m: when the harvester of land k can be at its first row, all set off at 0),
---       extra[k] (m of work at the end of land k besides its rows)
---@param afterGap number|nil metres, default 0 (workLands)
---@param highFirst boolean|nil every middle land works the row above its opening cut first (true) or below (false);
---       nil: both are tried
function FieldCourse.planCandidates(costs, n, minRows, pairGap, limit, timing, afterGap, highFirst)
    pairGap, limit, afterGap = pairGap or 0, limit or 20, afterGap or 0
    local m = #costs
    if m < FieldCourse.rowsNeeded(n, minRows) then
        return nil, "rows"
    end
    local best, sizes = {}, {}
    local function consider()
        -- every middle land either way round its opening cut (unless highFirst says which)
        for variant = 0, highFirst == nil and 2 ^ math.max(0, n - 2) - 1 or 0 do
            local bedWay = {}
            for k = 2, n - 1 do
                if highFirst == nil then
                    bedWay[k] = math.floor(variant / 2 ^ (k - 2)) % 2 == 0
                else
                    bedWay[k] = highFirst
                end
            end
            local lands = workLands(costs, sizes, pairGap, afterGap, timing, bedWay)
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
    end
    local function split(k, rest)
        if k == n then
            sizes[k] = rest
            consider()
            return
        end
        local later = 0
        for kk = k + 1, n do
            later = later + minRowsOf(kk, n, minRows)
        end
        for size = minRowsOf(k, n, minRows), rest - later do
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
---@return table|nil list of { first, last, order (the row indices in driving order), firstRow (= order[1]), start (m),
---        work (m), extra (m), finish (m) }, or nil and "rows" (too few rows)
function FieldCourse.planLands(costs, n, minRows, pairGap, timing, afterGap)
    local plans, err = FieldCourse.planCandidates(costs, n, minRows, pairGap, 1, timing, afterGap)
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

--- along the points `pts` from the last waypoint (keys[1], at its place) on, with a corner turn where the
--- harvester cannot round a corner within maxCrossTrackError
local function addPath(b, pts, attrs, R, opt)
    local keys = { { x = b.last().x, z = b.last().z } }
    for _, p in ipairs(pts) do
        if distance(keys[#keys], p) > EPS then
            table.insert(keys, { x = p.x, z = p.z })
        end
    end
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

--- one full round on a ring, from start point s (already the last waypoint) back to s
local function addRound(b, ring, s, headlandIndex, R, opt)
    local n, pts = #ring, {}
    for j = 1, n do
        table.insert(pts, ring[(s.edge + j - 1) % n + 1])
    end
    table.insert(pts, s)
    addPath(b, pts, { section = "headland", headlandIndex = headlandIndex }, R, opt)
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

--- The cross lane: across the rows in the middle of the field (u half way between the field's ends), from `out` m
--- outside one side to `out` m outside the other; dir 1 from the side of the first row, -1 the other way.
--- nil if the middle line does not cross the first and the last row (the lane would not cut through all lands).
---@return table|nil { from {x, z}, to {x, z} }
local function crossLane(rows, f, boundary, out, dir)
    local uMin, uMax = math.huge, -math.huge
    for _, p in ipairs(boundary) do
        local u = CourseGeometry.toFrame(f, p.x, p.z)
        uMin, uMax = math.min(uMin, u), math.max(uMax, u)
    end
    local uMid = (uMin + uMax) / 2
    local first, last = rows[1], rows[#rows]
    if first.w > last.w then
        first, last = last, first
    end
    for _, r in ipairs({ first, last }) do
        if uMid < math.min(r.u0, r.u1) or uMid > math.max(r.u0, r.u1) then
            return nil
        end
    end
    local ax, az = CourseGeometry.fromFrame(f, uMid, first.w)
    local bx, bz = CourseGeometry.fromFrame(f, uMid, last.w)
    local dx, dz = bx - ax, bz - az
    local len = math.sqrt(dx * dx + dz * dz)
    if len < EPS then
        return nil
    end
    dx, dz = dx / len, dz / len
    local hitA, hitB = rayExit(boundary, ax, az, -dx, -dz), rayExit(boundary, bx, bz, dx, dz)
    if not hitA or not hitB then
        return nil
    end
    local a = { x = ax - dx * (hitA + out), z = az - dz * (hitA + out) }
    local b = { x = bx + dx * (hitB + out), z = bz + dz * (hitB + out) }
    if dir == -1 then
        a, b = b, a
    end
    return { a, b }
end

--- the points along the ring in driving order from point a to point b (both on the ring: { x, z, edge, t }), ending
--- with b
local function edgeT(ring, p)
    if p.t then
        return p.t
    end
    local s, e = ring[p.edge], ring[p.edge % #ring + 1]
    local len = distance(s, e)
    return len > EPS and distance(s, p) / len or 0
end

local function ringForward(ring, a, b)
    local n, pts, e = #ring, {}, a.edge
    local at, bt = edgeT(ring, a), edgeT(ring, b)
    for _ = 1, n + 1 do
        if e == b.edge and (#pts > 0 or bt >= at) then
            break
        end
        local v = ring[e % n + 1]
        table.insert(pts, { x = v.x, z = v.z })
        e = e % n + 1
    end
    table.insert(pts, { x = b.x, z = b.z })
    return pts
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

--- length of a polyline of points { x, z }
local function polyLength(pts)
    local len = 0
    for i = 2, #pts do
        len = len + distance(pts[i - 1], pts[i])
    end
    return len
end

--- the corner where every round starts (decided by the user: everybody starts at the same corner, side by side):
--- the vertex of the ring where its low-u side begins (the side it runs along towards -w), as { x, z, edge, t }
local function ringCorner(ring, f)
    local best, bestScore
    for i, p in ipairs(ring) do
        local u, w = CourseGeometry.toFrame(f, p.x, p.z)
        local score = w - u
        if bestScore == nil or score > bestScore then
            best, bestScore = i, score
        end
    end
    return { x = ring[best].x, z = ring[best].z, edge = best, t = 0 }
end

--- start points of the vehicle's headland rounds from the common corner: the first at the corner of its first ring,
--- every next one where the transition from the round before ends (on the next ring, beside the round's end)
local function cornerStarts(rings, ringIds, f, W, R)
    local starts = {}
    for j, k in ipairs(ringIds) do
        if j == 1 then
            starts[j] = ringCorner(rings[k], f)
        else
            local ring, s = rings[ringIds[j - 1]], starts[j - 1]
            local a, c = ring[s.edge], ring[s.edge % #ring + 1]
            local len = distance(a, c)
            local length = HeadlandPlan.getTransitionLength((k - ringIds[j - 1]) * W, R)
            local px, pz = s.x + length * (c.x - a.x) / len, s.z + length * (c.z - a.z) / len
            starts[j] = CourseGeometry.nearestOnPolygon(rings[k], px, pz)
        end
    end
    return starts
end

--- distance along the ring in driving order from point a to point b (both on the ring)
local function alongRing(ring, a, b)
    local pts = ringForward(ring, a, b)
    return distance(a, pts[1]) + polyLength(pts)
end

--- true if the ring point straight behind (x, z) lies between the ring's corner and the round start s (s lies a
--- transition past the corner): a whole round from s would pass it just before its end
local function endsShortOfStart(ring, f, s, x, z)
    local corner = ringCorner(ring, f)
    local behind = ringPointBehind(ring, f, x, z)
    local toStart = alongRing(ring, corner, s)
    return toStart > EPS and distance(s, behind) > EPS and alongRing(ring, corner, behind) < toStart - EPS
end

--- where the innermost harvester turns off its last round (starting at s) into the cross lane `lane` (crossLane)
--- and where the lane ends: it turns off at the lane end it reaches later on its round
---@return table turnAt, table laneTo (points on the ring), number index of laneTo in `lane` (1: the first row's side)
local function laneTurnOff(inner, s, lane)
    local p1 = CourseGeometry.nearestOnPolygon(inner, lane[1].x, lane[1].z)
    local p2 = CourseGeometry.nearestOnPolygon(inner, lane[2].x, lane[2].z)
    if alongRing(inner, s, p1) > alongRing(inner, s, p2) then
        return p1, p2, 2
    end
    return p2, p1, 1
end

--- start points of the vehicle's headland rounds, so that the last round ends straight behind (x, z)
local function roundStarts(rings, ringIds, f, x, z, W, R, lastStart)
    local starts = {}
    local m = #ringIds
    if m == 0 then
        return starts
    end
    starts[m] = lastStart or ringPointBehind(rings[ringIds[m]], f, x, z)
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
    local needed = FieldCourse.rowsNeeded(n, n > 1 and 2 or 1)
    if #rows < needed then
        return nil, string.format("field too narrow for %d harvesters (%d rows, need %d: 2 per land, 3 in a middle land)",
                n, #rows, needed)
    end
    if n == 1 then
        return FieldCourse.buildCourses(FieldCourse.planLands(costs, 1, 1), rows, rings, f, boundary, n, nHeadlands,
                W, H, R, opt)
    end
    -- the earliest end first; every plan is checked as a whole (ConflictChecker): where the rows change length close
    -- to a land border (e.g. at the inner corner of an L) a harvester may have to drive back along its row beside
    -- the other one; then the next best split is taken
    -- with more than 2 the innermost one cuts the cross lane: it gets to its land later and the land beside the rest
    -- of its round has more to do; measured on the best plan without that, then the split is made again knowing it
    -- (only where the rows are long: on shorter ones a full unloader gets to the end of the row anyway; and if no
    -- plan with it is free of conflicts, without it)
    local longest = 0
    for _, r in ipairs(rows) do
        longest = math.max(longest, r.u1 - r.u0)
    end
    local withLane = n > 2 and opt.crossLane and nHeadlands > 0 and longest >= opt.crossLaneMinRowLength
    -- Which edge land 1 starts at. After its rounds the innermost harvester (the last land) drives on along its
    -- harvested round (or with the cross lane: back from the lane's end) to its first row; it should get the land it
    -- reaches first, so that it does not pass head-on beside the first row of a land that has already started (lands
    -- start outside-in). Without the lane that is the land at the high edge (next to the corner where every round
    -- starts); with the lane the land at the edge where the lane ends. If no plan is free of conflicts, the lands are
    -- counted from the other edge.
    local laneEndsAtFirstRow = false
    if withLane then
        local line = crossLane(rows, f, boundary, 0, 1)
        local ringIds = HeadlandPlan.headlandsForVehicle(n, n, nHeadlands)
        if line and #ringIds > 0 then
            local starts = cornerStarts(rings, ringIds, f, W, R)
            laneEndsAtFirstRow = select(3, laneTurnOff(rings[ringIds[#ringIds]], starts[#starts], line)) == 1
        end
    end
    local reversedRows, reversedCosts = {}, {}
    for i = #rows, 1, -1 do
        table.insert(reversedRows, rows[i])
        table.insert(reversedCosts, costs[i])
    end
    for _, lane in ipairs(withLane and { true, false } or { false }) do
        local mirroredFirst = lane and laneEndsAtFirstRow
        for _, mirrored in ipairs({ mirroredFirst, not mirroredFirst }) do
            local planRows, planCosts = rows, costs
            if mirrored then
                planRows, planCosts = reversedRows, reversedCosts
            end
            -- a middle land goes round its opening cut toward preferredSide (the pipe side): bed-wise its unloader
            -- always rides on the side toward the cut. The first row of a land is driven toward +u, +w is on its left;
            -- the rows are counted toward +w (mirrored: toward -w). (FieldSim: turning the other way round, the
            -- unloader of 600 x 200 m with 3 choppers got stuck in its first turn.)
            local bedHighFirst = (opt.preferredSide ~= "right") ~= mirrored
            local build = function(plan)
                return FieldCourse.buildCourses(plan, planRows, rings, f, boundary, n, nHeadlands, W, H, R, opt)
            end
            local crossLaneOption = opt.crossLane
            opt.crossLane = lane
            local plans = FieldCourse.planCandidates(planCosts, n, 2, opt.pairGap, nil, nil, opt.afterGap,
                    bedHighFirst) or {}
            if plans[1] then
                -- when every harvester gets to its land (and who has the rest of the innermost round to do),
                -- measured on the best plan without that; then the split is made again knowing it
                local timing = build(plans[1]).timing
                plans = FieldCourse.planCandidates(planCosts, n, 2, opt.pairGap, nil, timing, opt.afterGap,
                        bedHighFirst) or {}
            end
            for _, plan in ipairs(plans) do
                local courses = build(plan)
                if ConflictChecker.check(courses, { headerWidth = H, margin = opt.headerMargin }).ok then
                    courses.timing = nil
                    opt.crossLane = crossLaneOption
                    return courses
                end
            end
            opt.crossLane = crossLaneOption
        end
    end
    return nil, string.format("no plan without conflicts for %d harvesters on this field, use fewer harvesters", n)
end

--- the courses of all vehicles for a land plan (FieldCourse.planLands)
function FieldCourse.buildCourses(lands, rows, rings, f, boundary, n, nHeadlands, W, H, R, opt)
    local courses, headlandLength, firstRings = {}, {}, {}
    local leftover, leftoverLand, extraLength
    local roundLength = {}          -- per vehicle: its way in and its rounds (as if whole), for the order on the rings
    -- the innermost first (with more than 2 its cross lane leaves the rest of its round to the land beside it)
    local order = {}
    for v = n, 1, -1 do
        table.insert(order, v)
    end
    for _, v in ipairs(order) do
        local b = newBuilder(opt.waypointDistance)
        local land = lands[v]
        local firstRow = rows[land.firstRow]
        local rx, rz = CourseGeometry.fromFrame(f, firstRow.u0, firstRow.w)
        local ringIds = HeadlandPlan.headlandsForVehicle(v, n, nHeadlands)
        local starts = cornerStarts(rings, ringIds, f, W, R)
        firstRings[v] = ringIds[1] and { ring = rings[ringIds[1]], start = starts[1], index = ringIds[1] }
        -- the cross lane (decided by the user): with more than 2 harvesters the innermost one drives its last round
        -- only to the middle of the long side it reaches last (about 3/4 of it), turns off there into the field and
        -- cuts a lane across the rows (section "lane") to its round on the other long side, then back along its
        -- harvested round to behind its first row (section "connect"). The rest of that round is cut by the land beside
        -- it, as its very last pass (below).
        local innerId = ringIds[#ringIds]
        local inner = innerId and rings[innerId]
        local lane = v == n and n > 2 and inner and opt.crossLane and crossLane(rows, f, boundary, 0, 1)
        for j, k in ipairs(ringIds) do
            local attrs = { section = "headland", headlandIndex = k }
            if j == 1 then
                b.add(starts[j].x, starts[j].z, attrs)
            else
                b.lineTo(starts[j].x, starts[j].z, attrs)
            end
            if lane and j == #ringIds then
                local s = starts[j]
                local turnAt, laneTo = laneTurnOff(inner, s, lane)
                addPath(b, ringForward(inner, s, turnAt), attrs, R, opt)
                roundLength[v] = polyLength(b.wps)
                b.turnTo(turnAt.x, turnAt.z, { section = "lane" })
                b.lineTo(laneTo.x, laneTo.z, { section = "lane" })
                -- back along the harvested part of its round (against its direction) to behind its first row
                local behind = ringPointBehind(inner, f, rx, rz)
                local back = ringForward(inner, behind, laneTo)
                b.turnTo(laneTo.x, laneTo.z, { section = "connect" })
                for i = #back - 1, 1, -1 do
                    b.lineTo(back[i].x, back[i].z, { section = "connect" })
                end
                b.lineTo(behind.x, behind.z, { section = "connect" })
                -- the rest of the round, from where it turned off to its round start
                local rest = { { x = turnAt.x, z = turnAt.z } }
                for _, pt in ipairs(ringForward(inner, turnAt, s)) do
                    table.insert(rest, pt)
                end
                -- how much longer its way to its land is than with its whole round (for the formation on the rings)
                local function polyLength(pts, from)
                    local len, prev = 0, from
                    for _, pt in ipairs(pts) do
                        len, prev = len + distance(prev, pt), pt
                    end
                    return len
                end
                local connect = polyLength(back, behind) + distance(back[#back], laneTo)
                leftover = { pts = rest, headlandIndex = k, ring = inner, from = turnAt,
                             longer = distance(turnAt, laneTo) + connect - polyLength(rest, rest[1]) }
                roundLength[v] = (roundLength[v] or 0) + polyLength(rest, rest[1])
                -- for the land with the row closest to it (beside the long side where it turned off)
                local _, wl = CourseGeometry.toFrame(f, turnAt.x, turnAt.z)
                local best
                for kk, l in ipairs(lands) do
                    for _, r in ipairs({ l.first, l.last }) do
                        local d = math.abs(rows[r].w - wl)
                        if best == nil or d < best then
                            best, leftoverLand = d, kk
                        end
                    end
                end
            elseif j == #ringIds and j > 1 and endsShortOfStart(rings[k], f, starts[j], rx, rz) then
                -- its last round started a transition past the corner, and its first row (next to the corner: the
                -- land at the high edge) lies behind that start: the round ends straight behind its first row, a few
                -- metres short of its start (the transition from the round before ran across that stretch), instead
                -- of a whole round more to get there
                local ring = rings[k]
                local behind = ringPointBehind(ring, f, rx, rz)
                local pts = ringForward(ring, starts[j], behind)
                addPath(b, pts, { section = "headland", headlandIndex = k }, R, opt)
                local perimeter = polyLength(ring) + distance(ring[#ring], ring[1])
                roundLength[v] = polyLength(b.wps) + perimeter - polyLength(pts) - distance(starts[j], pts[1])
            else
                addRound(b, rings[k], starts[j], k, R, opt)
                if j == #ringIds then
                    -- from the corner on along its harvested round to behind its first row (section "connect": its
                    -- round ends at the corner; a corner turn first where it cannot round the corner)
                    local ring = rings[k]
                    local behind = ringPointBehind(ring, f, rx, rz)
                    if distance(starts[j], behind) > EPS then
                        roundLength[v] = (roundLength[v] or 0) + polyLength(b.wps)
                        local pts = ringForward(ring, starts[j], behind)
                        local a, c = b.wps[#b.wps - 1], pts[1]
                        local theta = CourseGeometry.deflection(a.x, a.z, starts[j].x, starts[j].z, c.x, c.z)
                        local crossTrackError = theta < math.pi - EPS and R * (1 / math.cos(theta / 2) - 1) or math.huge
                        local connect = { section = "connect" }
                        if crossTrackError > opt.maxCrossTrackError then
                            b.turnTo(starts[j].x, starts[j].z, connect)
                        end
                        addPath(b, pts, connect, R, opt)
                    end
                end
            end
        end
        local length = polyLength(b.wps)
        roundLength[v] = roundLength[v] or (#ringIds > 0 and length or 0)
        -- the rows in the land's order (planLands: outside-in), alternating direction, the first one from u0 to u1
        for j, ri in ipairs(land.order) do
            local row = rows[ri]
            local ua, ub = row.u0, row.u1
            if j % 2 == 0 then
                ua, ub = ub, ua
            end
            local ax, az = CourseGeometry.fromFrame(f, ua, row.w)
            local bx, bz = CourseGeometry.fromFrame(f, ub, row.w)
            local attrs = { section = "row", rowIndex = row.index }
            if #b.wps == 0 then
                b.add(ax, az, attrs)
            else
                if j == 1 then
                    length = length + distance(b.last(), { x = ax, z = az })
                end
                b.turnTo(ax, az, attrs)
            end
            b.lineTo(bx, bz, attrs)
        end
        if leftoverLand == v and leftover then
            -- the rest of the innermost round the cross lane left: from the nearer end, then park beyond it. Its end
            -- in the middle of the long side is reached along the (harvested) round, not across the field: no turn in
            -- the middle of the field
            local pts, ring = leftover.pts, leftover.ring
            local a, z = pts[1], pts[#pts]
            local before = #b.wps
            local headland = { section = "headland", headlandIndex = leftover.headlandIndex }
            if distance(b.last(), z) < distance(b.last(), a) then
                local r = {}
                for i = #pts, 1, -1 do
                    table.insert(r, pts[i])
                end
                pts = r
                b.turnTo(pts[1].x, pts[1].z, headland)
            else
                local p = CourseGeometry.nearestOnPolygon(ring, b.last().x, b.last().z)
                local perimeter = polyLength(ring) + distance(ring[#ring], ring[1])
                if alongRing(ring, p, leftover.from) < perimeter / 2 then
                    b.turnTo(p.x, p.z, { section = "connect" })
                    addPath(b, ringForward(ring, p, leftover.from), { section = "connect" }, R, opt)
                    b.last().section, b.last().headlandIndex = "headland", leftover.headlandIndex
                else
                    b.turnTo(pts[1].x, pts[1].z, headland)
                end
            end
            local rest = {}
            for i = 2, #pts do
                table.insert(rest, pts[i])
            end
            addPath(b, rest, headland, R, opt)
            extraLength = 0
            for i = before + 1, #b.wps do
                extraLength = extraLength + distance(b.wps[i - 1], b.wps[i])
            end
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
    -- nobody starts in the middle of the field: every harvester starts startOutside m outside the field edge, all at
    -- the same corner side by side (decided by the user), and drives straight in (section "entry"): in line with its
    -- first headland round (through the outer rounds' corner), with no headland straight into its first row
    for v = 1, n do
        local wps, attrs = courses[v].waypoints, { section = "entry" }
        local s0, ex, ez = wps[1], nil, nil
        local fr = firstRings[v]
        do
            -- straight in: its first stretch (on its round, or its first row) backwards out of the field
            local i = 2
            while i < #wps and distance(wps[i], s0) < EPS do
                i = i + 1
            end
            local dx, dz = s0.x - wps[i].x, s0.z - wps[i].z
            local len = math.sqrt(dx * dx + dz * dz)
            dx, dz = dx / len, dz / len
            local hit = rayExit(boundary, s0.x, s0.z, dx, dz) or 0
            ex, ez = s0.x + dx * (hit + opt.startOutside), s0.z + dz * (hit + opt.startOutside)
        end
        local b = newBuilder(opt.waypointDistance)
        b.add(ex, ez, attrs)
        b.lineTo(s0.x, s0.z, attrs)
        b.wps[#b.wps] = s0
        headlandLength[v] = headlandLength[v] + distance({ x = ex, z = ez }, s0)
        if roundLength[v] > 0 then
            roundLength[v] = roundLength[v] + distance({ x = ex, z = ez }, s0)
        end
        for i = 2, #wps do
            table.insert(b.wps, wps[i])
        end
        courses[v].waypoints = b.wps
    end
    -- one after the other from the common corner (decided by the user): the outer one sets off first, every inner
    -- one so much later as its way in and its rounds are shorter than those of the one outside it, plus ringGap, so
    -- that it never catches up on the headland. Every land starts when its harvester is there (the plan knows
    -- when: timing.arrival), not before the land before it: who would be early waits outside the field before it
    -- drives in (startDelay).
    local setOff = {}
    for v = 1, n do
        local own = roundLength[v]
        if v == 1 or roundLength[v] == 0 then
            setOff[v] = 0
        else
            setOff[v] = setOff[v - 1] + math.max(0, roundLength[v - 1] - own) + opt.ringGap
        end
    end
    courses.timing = { arrival = {}, extra = {} }
    for v = 1, n do
        courses[v].startDelay = math.max(setOff[v], lands[v].start - headlandLength[v])
        courses.timing.arrival[v] = setOff[v] + headlandLength[v]
    end
    if leftover and leftoverLand then
        courses.timing.extra[leftoverLand] = extraLength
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

