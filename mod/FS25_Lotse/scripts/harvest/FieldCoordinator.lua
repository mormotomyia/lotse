--[[
FS25_Lotse - FieldCoordinator
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The operations lead of a field with several harvesters (courses of FieldCourse.generate). It keeps the
harvesters apart on the headland: the harvester on ring k stays behind the harvester on ring k-1 (the next outer
ring) by at least minGap metres, measured along the outer harvester's course. The outer harvester's unloader
drives behind it in lane k-1, the inner harvester's unloader drives beside the inner harvester in the same lane
(its harvested outer side), so the whole inner team has to stay behind the whole outer team. The inner harvester
waits as long as needed, the outer one never waits for the inner one. Harvesters on their rows are not
constrained. Pure logic, no engine calls. Behaviour: tests/test_field_coordinator.lua.

API
  local fc = FieldCoordinator.new(courses, params)   -- params: overrides of FieldCoordinator.DEFAULTS
  local out = fc:update(states)
      states[v] = { x, z, dirX, dirZ, onHeadland }  per harvester v (index of its course): position of the
                  harvester's reference point; heading (optional, need not be normalised); onHeadland = false
                  once it has left the headland part of its course (on its rows or finished). A missing state: no
                  constraint for v, and as an outer harvester v counts as standing where it was last seen (at its
                  start if never seen). Optional rowIndex (the row it is on, nil off the rows) and isTurning (in
                  the turn from that row into its next one): see Where two lands meet.
      out[v] = { hold, maxSpeed, gap, blockLeft, blockRight } for every course v
          hold      true: must stand still now
          maxSpeed  m/s, the speed from which it stops with `deceleration` at the farthest allowed point:
                    sqrt(2 * deceleration * allowed distance); 0 when holding; nil = unconstrained
          gap       m along the outer harvester's course from the place next to v to the outer harvester
                    (outer progress - mapped progress), while v is on a ring with an active constraint; else nil
          blockLeft, blockRight  contested sides: the side of v is blocked for v's unloader because another
                    chopper (any team, headland or rows) is on that side within contestLateral (across v's
                    heading, > 0) and within contestAlong (|along v's heading|). The unloader rides beside at
                    about 7 m; two unloaders must stay >= 5 m apart (agreed), so the choppers must be >= 19 m apart.
                    Symmetric: both choppers block the side toward each other. Without a heading nothing is
                    blocked for v (v still blocks for the others). GIANTS: facing +z, left is +x.
  fc:progress(v)  -- m along v's own headland waypoints, as last tracked (nil before v was seen)

Progress
  The driver's path progress is not used (it contains inserted turn manoeuvres). Every harvester's progress is
  measured here: its position is projected onto the polyline of the headland waypoints of its own course
  (arc length from the first waypoint), tracked monotonically like a path follower: only forward, within
  searchWindow metres, and re-acquired (also only forward) if it is more than reacquireDistance off. The first
  projection takes the earliest point within startTolerance of the nearest, so a harvester at its start point
  (which is also the end of its round) is at 0.

Mapping inner -> outer (precomputed in new)
  For every ring k > 1 of a course whose ring k-1 belongs to another course, the part of the inner course that
  belongs to ring k (including the transition from its previous ring) is sampled every sampleStep metres. Each
  sample is projected onto the outer course's waypoints of ring k-1: the first sample to the earliest pass
  (startTolerance), every next one monotonically forward from there. That gives a non-decreasing table
  inner progress p -> outer progress M(p) ("where the outer course passes next to the inner harvester").
  Unwrapping: the outer round of ring k-1 runs from its round start sR (where the closed ring starts, after a
  transition from an earlier ring) to its end sR + L. If the first sample lies in the closing half of that round
  (s - sR > L / 2), it counts one round earlier, s - L (negative for a single-ring course): the inner ring starts
  behind the outer start point, and the outer harvester passes there only at the end of its round, after the
  inner team. From there the samples follow the end of the outer round, and across its start point onto the
  beginning of the round (s >= sR, now counted normally), whichever is nearer within the search window.
  Monotonic, so an inner harvester that reaches the outer ring's start/end point from behind at the end of its
  round stays at the end of the outer ring and does not jump to its start. At a convex corner M jumps by about 2 * offset * tan(angle/2)
  while p stays put; the allowed distance is therefore computed in the inner harvester's own metres:
    allowed point  pAllowed = largest p with M(p) <= outer progress - minGap
    allowed distance d = pAllowed - p (minimum over the current and all later rings of the inner harvester)
    hold = d <= 0, maxSpeed = sqrt(2 * deceleration * d)
  If even the start of a later ring is not allowed yet, pAllowed is that start: the inner harvester stops before
  it enters the ring.

Release
  The constraint for ring k ends when the outer harvester has left its headland (onHeadland = false) or its
  progress is minGap past the end of its ring k-1: right after that end it crosses ring k on its way to its next
  ring (measured: released at the end, the inner one drove into the crossing and both stood for each other). Until
  then the inner one keeps minGap to the end of the outer ring. Constraints of later rings of the
  inner harvester stay.

With FieldCourse every inner start lies about one land width behind the outer start: at time 0 the gap is that
width, and the planned startDelay keeps the rings together (closed loop in the tests: about 1 s extra).

Where two lands meet (FieldCourse: lands start outside-in, so the two rows at a land border come last)
  The two rows at the border are driven one behind the other (the same way) or one after the other, never towards
  each other (decided by the user). The plan only estimates when (corner turns and waiting for the unloader shift
  it by a minute and more): a chopper on its row whose next row lies beside a row another chopper is driving, or
  turning into, the other way stops at the end of its row (hold, maxSpeed as above) until that one has left it.
  Needs rowIndex / isTurning in the states (borderStop).
]]

FieldCoordinator = {}
FieldCoordinator.__index = FieldCoordinator

FieldCoordinator.DEFAULTS = {
    minGap = 25.0,              -- m along the outer course between the place next to the inner harvester and the outer one
    deceleration = 1.0,         -- m/s^2, for a smooth stop at the allowed point
    sampleStep = 1.0,           -- m, sampling of the inner course for the inner -> outer mapping
    searchWindow = 50.0,        -- m, forward search of the monotonic projection
    startTolerance = 2.0,       -- m, first projection: earliest point at most this much farther than the nearest
    reacquireDistance = 10.0,   -- m, tracked progress further off than this: search the whole rest of the course
    contestLateral = 19.0,      -- m, another chopper on a side this close (across the heading) blocks that side:
                                -- both unloaders beside their choppers (7 m) and 5 m between them (agreed: 5 m is the
                                -- hard limit for unloaders, passing at 5 m is fine)
    contestAlong = 50.0,        -- m, ... and at most this far ahead or behind (along the heading)
    borderStopTolerance = 0.5,  -- m, where two lands meet: this close to the end of its row a waiting chopper stands
}

local EPS = 1e-9
-- before its first headland round: the way in from the field edge (FieldCourse)
local BEFORE_HEADLAND = { entry = true }

--- per row of a course: where it ends, which way it is driven (unit vector) and the row driven after it
local function rowPlan(course)
    local plan = { ends = {}, dir = {}, nextRow = {}, starts = {} }
    local prev
    for _, wp in ipairs(course.waypoints) do
        local r = wp.section == "row" and wp.rowIndex or nil
        if r then
            if plan.starts[r] == nil then
                plan.starts[r] = wp
                if prev then
                    plan.nextRow[prev] = r
                end
                prev = r
            end
            plan.ends[r] = wp
        end
    end
    for r, a in pairs(plan.starts) do
        local b = plan.ends[r]
        local len = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        plan.dir[r] = len > EPS and { x = (b.x - a.x) / len, z = (b.z - a.z) / len } or { x = 0, z = 0 }
    end
    return plan
end

--- headland polyline of a course: points 1..n with arc length s, and the ring of every point. The way in from the
--- field edge (section "entry", before the first headland waypoint) is its start, on no ring.
local function headlandPolyline(course)
    local poly = { x = {}, z = {}, s = {}, ring = {}, n = 0 }
    local len, seenHeadland = 0, false
    for i, wp in ipairs(course.waypoints or {}) do
        if wp.section == "headland" then
            seenHeadland = true
        elseif not BEFORE_HEADLAND[wp.section] or seenHeadland then
            break
        end
        if i > 1 then
            len = len + math.sqrt((wp.x - poly.x[i - 1]) ^ 2 + (wp.z - poly.z[i - 1]) ^ 2)
        end
        poly.x[i], poly.z[i], poly.s[i], poly.ring[i] = wp.x, wp.z, len, wp.headlandIndex
        poly.n = i
    end
    poly.length = len
    return poly
end

--- closest point of segment j (point j to j + 1) to (x, z), not before sMin
---@return number squared distance, number s, number j
local function projectOnSegment(poly, j, x, z, sMin)
    local ax, az = poly.x[j], poly.z[j]
    local dx, dz = poly.x[j + 1] - ax, poly.z[j + 1] - az
    local len2 = dx * dx + dz * dz
    local t = 0
    if len2 > 0 then
        t = math.max(0, math.min(1, ((x - ax) * dx + (z - az) * dz) / len2))
    end
    local segLen = poly.s[j + 1] - poly.s[j]
    local s = poly.s[j] + t * segLen
    if sMin and s < sMin and segLen > 0 then
        t = math.min(1, (sMin - poly.s[j]) / segLen)
        s = poly.s[j] + t * segLen
    end
    local px, pz = ax + t * dx, az + t * dz
    return (x - px) ^ 2 + (z - pz) ^ 2, s, j
end

--- earliest projection onto points i0..i1 that is at most `tolerance` farther than the nearest one, not before sMin
---@return number|nil squared distance, number s, number j
local function projectEarliest(poly, i0, i1, x, z, tolerance, sMin)
    local candidates, dMin = {}, math.huge
    for j = i0, i1 - 1 do
        if sMin == nil or poly.s[j + 1] >= sMin then
            local d2, s = projectOnSegment(poly, j, x, z, sMin)
            table.insert(candidates, { d2 = d2, s = s, j = j })
            dMin = math.min(dMin, d2)
        end
    end
    local limit = (math.sqrt(dMin) + tolerance) ^ 2
    for i, c in ipairs(candidates) do
        if c.d2 <= limit then
            -- from the first close pass on to its local minimum (the segment ends next to it are close as well)
            while candidates[i + 1] and candidates[i + 1].d2 <= candidates[i].d2 + EPS do
                i = i + 1
            end
            c = candidates[i]
            return c.d2, c.s, c.j
        end
    end
    return nil
end

--- nearest projection onto points j..i1, forward from cursor (s, j) within `window` metres
---@return number squared distance, number s, number j
local function projectForward(poly, i1, j, s, x, z, window)
    local bestD2, bestS, bestJ = projectOnSegment(poly, j, x, z, s)
    for jj = j + 1, i1 - 1 do
        if poly.s[jj] > s + window then
            break
        end
        local d2, ss = projectOnSegment(poly, jj, x, z)
        if d2 < bestD2 - EPS then
            bestD2, bestS, bestJ = d2, ss, jj
        end
    end
    return bestD2, bestS, bestJ
end

--- first and last point of ring k on the polyline
local function ringRange(poly, k)
    local i0, i1
    for i = 1, poly.n do
        if poly.ring[i] == k then
            i0 = i0 or i
            i1 = i
        end
    end
    return i0, i1
end

--- first point of o0..o1 at the place of point o1: where the closed round ends again (after a transition from an
--- earlier ring, if any); nil if the ring is not closed
local function roundStart(poly, o0, o1)
    for i = o0, o1 - 1 do
        if math.abs(poly.x[i] - poly.x[o1]) < 1e-6 and math.abs(poly.z[i] - poly.z[o1]) < 1e-6 then
            return i
        end
    end
    return nil
end

--- table inner progress -> outer progress for the inner points a..b against the outer points o0..o1
local function buildMapping(inner, a, b, outer, o0, o1, p)
    local P, M = {}, {}
    local iStart = roundStart(outer, o0, o1)
    local sStart = iStart and outer.s[iStart]
    local roundLength = iStart and outer.s[o1] - sStart
    local cursorS, cursorJ
    -- true: the cursor is in the closing part of the round, counted one round earlier (s - roundLength)
    local wrapped = false
    local function add(pi, x, z)
        if #P > 0 and pi <= P[#P] + EPS then
            return
        end
        local d2, s, j, _
        if cursorS == nil then
            _, s, j = projectEarliest(outer, o0, o1, x, z, p.startTolerance)
            wrapped = roundLength ~= nil and roundLength > 0 and s - sStart > roundLength / 2
        else
            d2, s, j = projectForward(outer, o1, cursorJ, cursorS, x, z, p.searchWindow)
            local rest = p.searchWindow - (outer.s[o1] - cursorS)
            if wrapped and rest > 0 then
                -- across the end of the round onto its start
                local d2b, sb, jb = projectForward(outer, o1, iStart, sStart, x, z, rest)
                if d2b < d2 - EPS then
                    s, j, wrapped = sb, jb, false
                end
            end
        end
        cursorS, cursorJ = s, j
        table.insert(P, pi)
        table.insert(M, math.max(M[#M] or -math.huge, wrapped and s - roundLength or s))
    end
    add(inner.s[a], inner.x[a], inner.z[a])
    for j = a, b - 1 do
        local segLen = inner.s[j + 1] - inner.s[j]
        local n = math.max(1, math.ceil(segLen / p.sampleStep))
        -- just after the start of the segment as well: at a corner of the inner course M jumps right there
        local tiny = segLen > 0 and math.min(0.5, 1e-6 / segLen) or nil
        for q = tiny and 0 or 1, n do
            local t = q == 0 and tiny or q / n
            add(inner.s[j] + t * segLen, inner.x[j] + t * (inner.x[j + 1] - inner.x[j]),
                inner.z[j] + t * (inner.z[j + 1] - inner.z[j]))
        end
    end
    return P, M
end

--- index of the last entry of the ascending list t that is <= v (1 if v is below all)
local function lastAtOrBelow(t, v)
    local lo, hi = 1, #t
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if t[mid] <= v then
            lo = mid
        else
            hi = mid - 1
        end
    end
    return lo
end

--- outer progress next to inner progress pi
local function mapAt(c, pi)
    local P, M = c.P, c.M
    local i = lastAtOrBelow(P, pi)
    if i >= #P or P[i + 1] <= P[i] then
        return M[i]
    end
    local t = math.max(0, math.min(1, (pi - P[i]) / (P[i + 1] - P[i])))
    return M[i] + t * (M[i + 1] - M[i])
end

--- farthest inner progress whose place the outer course passes at or before sAllowed (math.huge: whole ring)
local function allowedProgress(c, sAllowed)
    local P, M = c.P, c.M
    local n = #P
    if M[1] > sAllowed then
        return P[1]
    end
    if M[n] <= sAllowed then
        return math.huge
    end
    local i = lastAtOrBelow(M, sAllowed)
    return P[i] + (sAllowed - M[i]) / (M[i + 1] - M[i]) * (P[i + 1] - P[i])
end

---@param courses table list of courses (FieldCourse.generate), index = harvester v
---@param params table|nil overrides of FieldCoordinator.DEFAULTS
function FieldCoordinator.new(courses, params)
    local self = setmetatable({}, FieldCoordinator)
    self.p = {}
    for k, v in pairs(FieldCoordinator.DEFAULTS) do
        self.p[k] = v
    end
    for k, v in pairs(params or {}) do
        self.p[k] = v
    end
    self.vehicles = {}
    self.rowPlans = {}
    local owner = {}
    for v, course in ipairs(courses) do
        self.rowPlans[v] = rowPlan(course)
        local poly = headlandPolyline(course)
        self.vehicles[v] = { poly = poly, constraints = {}, off = false }
        for i = 1, poly.n do
            local k = poly.ring[i]
            if k and owner[k] == nil then
                owner[k] = v
            end
        end
    end
    for v, veh in ipairs(self.vehicles) do
        local poly = veh.poly
        local seen = {}
        for i = 1, poly.n do
            local k = poly.ring[i]
            if k and not seen[k] then
                seen[k] = true
                local u = owner[k - 1]
                if u and u ~= v and poly.n >= 2 then
                    local outer = self.vehicles[u].poly
                    local o0, o1 = ringRange(outer, k - 1)
                    local i0, i1 = ringRange(poly, k)
                    local a = math.max(1, i0 - 1)
                    if o1 > o0 and i1 > a then
                        local P, M = buildMapping(poly, a, i1, outer, o0, o1, self.p)
                        table.insert(veh.constraints, { outer = u, ringEnd = outer.s[o1], P = P, M = M,
                                                        pFrom = P[1], pTo = P[#P] })
                    end
                end
            end
        end
    end
    return self
end

--- onHeadland for a state: true before the driver has a state, on the way in from the field edge and on the rounds
---@param harvesterState table|nil HarvesterDriver state ({ section, ... })
function FieldCoordinator.isOnHeadland(harvesterState)
    return harvesterState == nil or harvesterState.section == "headland" or BEFORE_HEADLAND[harvesterState.section] == true
end

--- track the progress of v along its own headland from its position
function FieldCoordinator:track(veh, x, z)
    local poly = veh.poly
    if poly.n < 2 then
        veh.s, veh.j = 0, 1
        return
    end
    local d2, s, j
    if veh.s == nil then
        d2, s, j = projectEarliest(poly, 1, poly.n, x, z, self.p.startTolerance)
    else
        d2, s, j = projectForward(poly, poly.n, veh.j, veh.s, x, z, self.p.searchWindow)
        if d2 > self.p.reacquireDistance ^ 2 then
            d2, s, j = projectEarliest(poly, veh.j, poly.n, x, z, self.p.startTolerance, veh.s)
        end
    end
    veh.s, veh.j = s, j
end

---@param states table states[v] = { x, z, onHeadland }
---@return table out[v] = { hold, maxSpeed, gap }
function FieldCoordinator:update(states)
    for v, veh in ipairs(self.vehicles) do
        local st = states[v]
        if st then
            veh.off = st.onHeadland == false
            if not veh.off then
                self:track(veh, st.x, st.z)
            end
        end
    end
    local out = {}
    for v, veh in ipairs(self.vehicles) do
        local r = { hold = false }
        r.blockLeft, r.blockRight = self:contestedSides(states, v)
        out[v] = r
        local st = states[v]
        if st and not veh.off and #veh.constraints > 0 then
            local p = veh.s
            local limit, gap = math.huge, nil
            for _, c in ipairs(veh.constraints) do
                local outer = self.vehicles[c.outer]
                local sOuter = outer.s or 0
                -- the outer one crosses the inner ring on its way to its next ring right after the end of its ring
                -- (measured: released at the ring end, the inner one drove into the crossing): released only
                -- minGap past it; until then the inner one keeps the gap to the end of the outer ring
                local released = outer.off or sOuter >= c.ringEnd + self.p.minGap - EPS
                if c.pTo >= p and not released then
                    limit = math.min(limit, allowedProgress(c, math.min(sOuter, c.ringEnd) - self.p.minGap))
                    -- on this ring (at the boundary it is still on its previous ring, at 0 on its first one)
                    if gap == nil and (p > c.pFrom or c.pFrom <= 0) then
                        gap = sOuter - mapAt(c, p)
                    end
                end
            end
            if limit < math.huge then
                local d = limit - p
                r.hold = d <= EPS
                r.maxSpeed = r.hold and 0 or math.sqrt(2 * self.p.deceleration * d)
                r.gap = gap
            end
        end
        local d = st and self:borderStop(states, v)
        if d then
            local hold = d <= self.p.borderStopTolerance
            r.hold = r.hold or hold
            r.maxSpeed = math.min(r.maxSpeed or math.huge, hold and 0 or math.sqrt(2 * self.p.deceleration * d))
        end
    end
    return out
end

--- sides of chopper v with another chopper (any team, headland or rows) within contestLateral across and
--- contestAlong along v's heading. GIANTS: facing +z, left is +x, i.e. left = (dirZ, -dirX).
---@return boolean blockLeft, boolean blockRight
function FieldCoordinator:contestedSides(states, v)
    local st = states[v]
    if st == nil or st.dirX == nil or st.dirZ == nil then
        return false, false
    end
    local len = math.sqrt(st.dirX ^ 2 + st.dirZ ^ 2)
    if len < EPS then
        return false, false
    end
    local others = {}
    for w = 1, #self.vehicles do
        if w ~= v and states[w] then
            table.insert(others, states[w])
        end
    end
    local left, right = FieldCoordinator.sidesTaken(st.x, st.z, st.dirX / len, st.dirZ / len, others, self.p)
    return left, right
end

--- which sides of a chopper at (x, z) facing (dirX, dirZ) (unit vector) are taken by other choppers: one of
--- `others` ({x, z}) within contestLateral across and contestAlong along the heading. Also for a pose the chopper
--- will have (the unloader's target after a turn).
---@param params table|nil contestLateral, contestAlong (default FieldCoordinator.DEFAULTS)
---@return boolean left, boolean right
function FieldCoordinator.sidesTaken(x, z, dirX, dirZ, others, params)
    local maxLateral = (params and params.contestLateral) or FieldCoordinator.DEFAULTS.contestLateral
    local maxAlong = (params and params.contestAlong) or FieldCoordinator.DEFAULTS.contestAlong
    local left, right = false, false
    for _, o in ipairs(others) do
        if o.x and o.z then
            local dx, dz = o.x - x, o.z - z
            local along = dx * dirX + dz * dirZ
            local lateral = dx * dirZ - dz * dirX
            if math.abs(along) <= maxAlong and math.abs(lateral) <= maxLateral then
                if lateral > EPS then
                    left = true
                elseif lateral < -EPS then
                    right = true
                end
            end
        end
    end
    return left, right
end

--- Where two lands meet: chopper v on its row (state rowIndex, not turning) whose next row lies beside a row another
--- chopper is driving (its state rowIndex and heading) or turning into (its next row while it turns, the way it is
--- planned) the other way stops at the end of its row until that one has left it (decided by the user: the two rows
--- at a land border are driven one behind the other or one after the other, never towards each other; the plan only
--- estimates the timing).
---@return number|nil m v may still drive (to the end of its row), nil if it need not stop
function FieldCoordinator:borderStop(states, v)
    local st, plan = states[v], self.rowPlans[v]
    local r = st and not st.isTurning and st.rowIndex
    local nr = r and plan.nextRow[r]
    if not nr then
        return nil
    end
    local d = plan.dir[nr]
    for w = 1, #self.vehicles do
        local other = states[w]
        local q = w ~= v and other and other.rowIndex
        local hx, hz
        if q and other.isTurning then
            q = self.rowPlans[w].nextRow[q]
            local dq = q and self.rowPlans[w].dir[q]
            hx, hz = dq and dq.x, dq and dq.z
        elseif q then
            hx, hz = other.dirX, other.dirZ
        end
        if q and hx and math.abs(q - nr) == 1 and hx * d.x + hz * d.z < 0 then
            local e, dr = plan.ends[r], plan.dir[r]
            return math.max(0, (e.x - st.x) * dr.x + (e.z - st.z) * dr.z)
        end
    end
    return nil
end

---@return number|nil m along v's own headland waypoints
function FieldCoordinator:progress(v)
    local veh = self.vehicles[v]
    return veh and veh.s
end
