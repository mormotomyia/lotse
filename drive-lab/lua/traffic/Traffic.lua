--[[
drive-lab - traffic.Traffic (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Several vehicles at once (features/following.feature; tests/test_traffic.lua describes it).

Rule A (decided by the user 2026-12-08), for every vehicle at every moment:
  gap >= standstillGap + v reactionTime + v^2 / (2 deceleration)      (5 m + v x 1 s + v^2 / 2d)
The gap is measured along the vehicle's own way (its course from where it is, in its direction of travel), from its
front to the first point where another vehicle's outline enters a corridor along that way as wide as the vehicle
plus sideMargin each side. Whoever is ahead could stop dead. The speed cap that keeps it is the largest v with
5 + v + v^2 / 2d <= gap: v = d (-1 + sqrt(1 + 2 (gap - 5) / d)), 0 for gap <= 5 (Traffic.capFor).

The central reservation (decided 2026-12-06): every vehicle publishes its way, from behind its body to `horizon` m
ahead, into a spatial hash (traffic.Grid). Per frame per vehicle only constant work (the user, 2026-12-08: 50
vehicles at once):
  - its place on its way: projected from where it was (a few points each way), its published way moved on by the
    points it passed (each point in or out of at most 2 x 2 cells);
  - its cap from its limit: the point on its way (found by its last check) where it has to stand rule A's gap off.
    Between checks the limit is held as if whatever is there stood still: safe, because who is ahead only moves on.
The check (who is ahead, where it has to wait) only looks at the vehicles whose way or body shares cells with its
own way ahead. For each such one:
  - its outline in my corridor: it is ahead of me (the nearest one is `ahead`, the limit is where it enters);
  - else, if I am in its corridor, I am ahead of it: nothing to do;
  - else, if our ways come within both corridors (plus mergeMargin) of each other ahead, our ways merge or cross
    there: whoever reaches that point first (time at its current speed) goes first, the decision held while the
    conflict lasts; one that can no longer stop before it with rule A's gap goes first anyway. The other one treats
    the merge point as a stop line (`yieldTo`); once the first one's outline is in its corridor it follows it, and
    it keeps the stop line until the first one is past the merge point with all of its body (at a shallow merge its
    trailer slides into the joined way from the side: its outline comes nearer along the way while it drives on).

Levels (the user, 2026-12-08: "Automatik, keine Schaltung"): one pipeline per vehicle per frame; a level is only a
field, switching costs nothing.
  0 autopilot  the constant core every frame; checked round-robin every checkFrames frames
  1 attentive  also checked every frame (rule A, priorities along the way, fresh)
  (2 thinking  negotiation, replanning as a time-sliced job: a later step)
The level comes from the last check: level 1 when the nearest thing on its way (the one ahead, a merge or crossing
point) is nearer than enterFactor x rule A's gap, back to 0 beyond leaveFactor x, after at least `dwell` s in 1.

Use: t = Traffic.new(params); id = t:add(vehicle, driver); each frame t:update(dt), then each driver gets
speedCap = t:cap(id). The vehicle is read as the game would read it: its position (x, z; the trailer's tx, tz),
speed, deceleration, size and outline(); the driver tells its course and section.
]]

local Grid = require("traffic.Grid")
local Junctions = require("traffic.Junctions")

local Traffic = {}
Traffic.__index = Traffic

Traffic.DEFAULTS = {
    standstillGap = 5,      -- m: rule A
    reactionTime = 1,       -- s: rule A
    sideMargin = 0.5,       -- m each side of the corridor
    safety = 0.3,           -- m the cap keeps in hand (one frame's travel is added to it)
    cellSize = 16,          -- m of the spatial hash's cells
    offtrack = 3,           -- m a body may be off its way (a trailer cutting a bend)
    mergeMargin = 1,        -- m: two ways closer than both corridors and this conflict
    horizonExtra = 15,      -- m: the published way, leaveFactor x rule A's gap at its speed and this
    window = 6,             -- points searched each way when projecting from where it was
    lostDistance = 5,       -- m off the way that counts as lost: then it is searched along all of it
    checkFrames = 5,        -- level 0: checked every 5th frame (0.25 s at 20 frames a second), round-robin
    enterFactor = 2,        -- level 1 below 2 x rule A's gap
    leaveFactor = 3,        -- level 0 again above 3 x
    dwell = 1,              -- s at least in level 1
    maxLevel = 1,
    earlier = 15,           -- m one of a team stops before its line, to stand straight and not in a bend
    pairMemory = 1,         -- s a merge decision is kept without being seen again
    joins = 30,             -- m past a merge the first one's wagon may still swing back towards the other one (off the road network)
}

local huge, sqrt, max, min, abs, floor = math.huge, math.sqrt, math.max, math.min, math.abs, math.floor
local sin, cos = math.sin, math.cos
local key = Grid.key
local CHUNK = 8             -- segments (4 m) per chunk of a way
local ONCOMING = -0.97      -- cos: a part of another facing within 14 deg of against me is oncoming (decided 2026-12-10, features/tours.feature)

function Traffic.requiredGap(v, d, p)
    p = p or Traffic.DEFAULTS
    v = abs(v)
    return p.standstillGap + v * p.reactionTime + v * v / (2 * d)
end

--- the largest speed whose rule A gap is at most `gap`
function Traffic.capFor(gap, d, p)
    p = p or Traffic.DEFAULTS
    local free = gap - p.standstillGap
    if free <= 0 then
        return 0
    end
    local T = p.reactionTime
    return d * (-T + sqrt(T * T + 2 * free / d))
end

function Traffic.new(params)
    local self = setmetatable({}, Traffic)
    self.params = {}
    for k, v in pairs(Traffic.DEFAULTS) do self.params[k] = v end
    for k, v in pairs(params or {}) do self.params[k] = v end
    self.grid = Grid.new(self.params.cellSize)
    self.vehicles = {}
    self.pairs = {}
    self.cands = {}
    self.frame, self.time, self.checkNo = 0, 0, 0
    self.stats = { checks = 0, candidates = 0 }
    -- the road network (lesson 3): set by setNetwork; who is present in which junction area
    self.present = {}
    self.jparams = {}
    for k, v in pairs(Junctions.DEFAULTS) do self.jparams[k] = v end
    for k, v in pairs(self.params.junctions or {}) do self.jparams[k] = v end
    return self
end

--- the road network the vehicles with a route drive on: the graph (network.ADNetwork) and its junction areas
--- (ADNetwork.junctionAreas, mode "area" or "merge")
function Traffic:setNetwork(g, areas)
    local AD = require("network.ADNetwork")
    local ringEdges = {}
    for _, ring in ipairs(AD.rings(g)) do
        for k in pairs(ring.edges) do ringEdges[k] = true end
    end
    local ringNodes = {}
    for _, ring in ipairs(AD.rings(g)) do
        for _, id in ipairs(ring.nodes) do ringNodes[#ringNodes + 1] = g.byId[id] end
    end
    --- how far a node is from the nearest ring node (m)
    local function ringDistance(n)
        local best = huge
        for _, m in ipairs(ringNodes) do
            local d = (m.x - n.x) ^ 2 + (m.z - n.z) ^ 2
            if d < best then best = d end
        end
        return sqrt(best)
    end
    if areas and areas[1] and areas[1].lanePoints == nil then Junctions.prepare(areas) end
    self.network = { g = g, areas = areas, ringEdges = ringEdges, ringDistance = ringDistance }
end

---------------------------------------------------------------------------------------------------------------------
-- the vehicle as the mod sees it

--- its size for the way it drives: half the corridor's width, its front ahead of the point on the way, its body
--- behind it
local function geometry(r, reverse)
    local v, P = r.vehicle, r.params
    if v.kind == "chopper" then
        r.hw = max(v.bodyWidth, v.headerWidth) / 2 + P.sideMargin
        r.front = reverse and v.bodyRear or v.headerAhead + v.headerDepth
        r.back = reverse and v.headerAhead + v.headerDepth or v.bodyRear
    else
        r.hw = max(v.tractorWidth, v.trailerWidth) / 2 + P.sideMargin
        -- backwards the trailer's axle (its pivot) is on the way
        r.front = reverse and v.trailerRear or v.tractorFront
        r.back = reverse and (v.drawbarLength + v.hitchOffset + v.tractorFront)
                or (v.hitchOffset + v.drawbarLength + v.trailerRear)
    end
    r.R = r.hw + P.offtrack
    r.decel = v.deceleration
end

--- the point of the vehicle that is on its way
local function refPoint(r)
    local v = r.vehicle
    if r.run.reverse and v.tx then
        return v.tx, v.tz
    end
    return v.x, v.z
end

--- the sections from the i-th on that are driven in the same direction, added to the run (that ends at the one before), then
--- straight on past the end (its front goes on past the end of its course: whoever stands there is on its way)
local function addSections(run, course, i, leadOut, tick)
    local xs, zs, ss = run.xs, run.zs, run.ss
    local n, base, dx, dz = run.endN, run.endS, run.dx, run.dz
    local sec = course.sections[i]
    while sec and sec.reverse == run.reverse do
        local pts = sec.points
        local from = (i == run.first) and 1 or 2         -- (a section's first point is the last one's end)
        run.offset[i] = n - from + 1
        for k = from, #pts do
            n = n + 1
            xs[n], zs[n], ss[n] = pts[k].x, pts[k].z, base + pts[k].s
            if tick then tick() end
        end
        base = base + sec.length
        run.last = i
        i = i + 1
        sec = course.sections[i]
    end
    local ex, ez = xs[n] - xs[n - 1], zs[n] - zs[n - 1]
    local el = sqrt(ex * ex + ez * ez)
    if el < 1e-9 then ex, ez, el = dx, dz, 1 end
    ex, ez = ex / el, ez / el
    local lx, lz, ls = xs[n], zs[n], ss[n]
    local firstChunk = run.n and max(1, floor((run.endN - 2) / CHUNK)) or 1
    run.endN, run.endS = n, ls          -- (where its course ends, or turns round: the lead-out beyond it)
    for k = 1, math.ceil(leadOut / 0.5) do
        n = n + 1
        xs[n], zs[n], ss[n] = lx + ex * k * 0.5, lz + ez * k * 0.5, ls + k * 0.5
    end
    run.n = n
    -- chunks of CHUNK segments (chunk c: the segments ending at points (c-1) CHUNK + 2 .. c CHUNK + 1), each with a
    -- circle round its points: the searches along the way skip whole chunks far from what they look for
    for c = firstChunk, math.ceil((n - 1) / CHUNK) do
        local k0, k1 = (c - 1) * CHUNK + 1, min(n, c * CHUNK + 1)
        local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
        for k = k0, k1 do
            minX, maxX, minZ, maxZ = min(minX, xs[k]), max(maxX, xs[k]), min(minZ, zs[k]), max(maxZ, zs[k])
            -- (a long way has thousands of points: four of them here are about as much work as one point worked out
            -- in a slice, team.Thinking)
            if tick and k % 4 == 0 then tick() end
        end
        run.ccx[c], run.ccz[c] = (minX + maxX) / 2, (minZ + maxZ) / 2
        run.ccr[c] = sqrt((maxX - minX) ^ 2 + (maxZ - minZ) ^ 2) / 2
    end
    return run
end

--- the sections from `first` on that are driven in the same direction, as one way: flat arrays of x, z and s,
--- led in by a straight piece behind the start (the body standing behind it is on it) and led out by one past the
--- end
local function buildRun(course, first, leadIn, leadOut, tick)
    local sec = course.sections[first]
    local run = { xs = {}, zs = {}, ss = {}, reverse = sec.reverse, first = first, last = first, offset = {},
                  ccx = {}, ccz = {}, ccr = {} }
    local xs, zs, ss = run.xs, run.zs, run.ss
    local p1, p2 = sec.points[1], sec.points[2] or sec.points[1]
    local dx, dz = p2.x - p1.x, p2.z - p1.z
    local l = sqrt(dx * dx + dz * dz)
    if l < 1e-9 then dx, dz, l = 0, 1, 1 end
    dx, dz = dx / l, dz / l
    local n = 0
    for k = math.ceil(leadIn / 0.5), 1, -1 do
        n = n + 1
        xs[n], zs[n], ss[n] = p1.x - dx * k * 0.5, p1.z - dz * k * 0.5, -k * 0.5
    end
    run.endN, run.endS, run.dx, run.dz = n, 0, dx, dz
    return addSections(run, course, first, leadOut, tick)
end

--- the chunk of the segment that ends at point k
local function chunkOf(k)
    return floor((k - 2) / CHUNK) + 1
end

--- its place on its way: the nearest point of the segments from..to
function Traffic:project(r, from, to)
    local run = r.run
    local xs, zs, ss = run.xs, run.zs, run.ss
    local x, z = refPoint(r)
    from, to = max(1, from), min(run.n - 1, to)
    local bestD, bestK, bestU, bx, bz = huge, from, 0, xs[from], zs[from]
    for k = from, to do
        local ax, az = xs[k], zs[k]
        local dx, dz = xs[k + 1] - ax, zs[k + 1] - az
        local l2 = dx * dx + dz * dz
        local u = 0
        if l2 > 1e-12 then
            u = ((x - ax) * dx + (z - az) * dz) / l2
            if u < 0 then u = 0 elseif u > 1 then u = 1 end
        end
        local px, pz = ax + dx * u, az + dz * u
        local d = (x - px) * (x - px) + (z - pz) * (z - pz)
        if d < bestD then
            bestD, bestK, bestU, bx, bz = d, k, u, px, pz
        end
    end
    r.cur, r.px, r.pz = bestK, bx, bz
    r.s = ss[bestK] + (ss[bestK + 1] - ss[bestK]) * bestU
    return bestD
end

--- its published way: from `back` m behind it to `horizon` m ahead (a vehicle at its course's end, or one whose way nobody
--- knows: its body only)
function Traffic:register(r)
    local run, grid, id, R = r.run, self.grid, r.id, r.R
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local backS = r.s - r.back - 1
    local frontS = (r.done or r.unknown) and (r.s + r.front + 1) or (r.s + r.horizon)
    if r.lo == nil then
        local lo, hi = r.cur, r.cur
        while lo > 1 and ss[lo] > backS do lo = lo - 1 end
        while hi < n and ss[hi] < frontS do hi = hi + 1 end
        for k = lo, hi do grid:add(id, k, xs[k], zs[k], R) end
        r.lo, r.hi = lo, hi
        return
    end
    while r.hi < n and ss[r.hi] < frontS do
        r.hi = r.hi + 1
        grid:add(id, r.hi, xs[r.hi], zs[r.hi], R)
    end
    while r.hi > r.cur + 1 and ss[r.hi - 1] >= frontS do
        grid:remove(id, r.hi, xs[r.hi], zs[r.hi], R)
        r.hi = r.hi - 1
    end
    while r.lo < r.cur and ss[r.lo + 1] <= backS do
        grid:remove(id, r.lo, xs[r.lo], zs[r.lo], R)
        r.lo = r.lo + 1
    end
end

function Traffic:unregister(r)
    if r.lo then
        local run = r.run
        for k = r.lo, r.hi do self.grid:remove(r.id, k, run.xs[k], run.zs[k], r.R) end
        r.lo, r.hi = nil, nil
    end
end

--- on a new way (it joins, or the next sections go the other way round): built and published once
function Traffic:place(r, prepared)
    self:unregister(r)
    local driver = r.driver
    local idx = driver:sectionIndex()
    local sec = r.course.sections[idx]
    geometry(r, sec.reverse)
    if prepared and idx == prepared.section and prepared.course == r.course then
        r.run = prepared.run
        r.preparedRouteS = prepared.routeS
    else
        r.run = buildRun(r.course, idx, r.back + 2, r.front + r.params.standstillGap + 2)
    end
    local vMax = sec.reverse and (driver.reverseSpeed or 0) or (driver.speed or 0)
    r.horizon = r.params.leaveFactor * Traffic.requiredGap(max(vMax, abs(r.vehicle.speed)), r.decel, r.params)
            + r.params.horizonExtra
    local from = r.run.offset[idx] + 1
    -- (a way that grew ahead of it: where it is on it)
    local here = (prepared == nil or prepared.grown) and min(driver.hint or 1, #sec.points) or 1
    self:project(r, here > 80 and from + here - 80 or 1, from + here + 80)
    self:register(r)
    r.limitS, r.ahead, r.yieldTo = nil, nil, nil
    r.due = true
    Junctions.setup(self, r)
end

--- a vehicle and its driver; opts.route: its route on the road network (node ids, setNetwork first); opts.unknown: nobody
--- knows its way (the player's compactor in a bunker silo, features/bunker_silo.feature): the others see its body where it
--- is, nothing of where it goes; its own cap is worked out as anyone's (in the lab: a player who keeps rule A)
function Traffic:add(vehicle, driver, opts)
    local id = #self.vehicles + 1
    local r = { id = id, vehicle = vehicle, driver = driver, course = driver.course, params = self.params,
                unknown = opts and opts.unknown or nil, level = 0, levelSince = -huge, slot = id % self.params.checkFrames, due = true, done = false,
                corners = {}, nCorners = 0, shapeFrame = -1, stamp = 0, list = {}, nList = 0,
                route = opts and opts.route, net = (opts and opts.route) and true or false }
    self.vehicles[id] = r
    self:place(r)
    return id
end

--- a vehicle on a new way (the next leg of a tour: its driver has the new course already); opts.route: its route on
--- the road network. Its passages through the junction areas of the old way are left (kept in r.history for the log).
function Traffic:reroute(id, opts)
    local r = self.vehicles[id]
    self:offTheRoad(r)
    r.route = opts and opts.route
    r.net = r.route ~= nil
    r.course = r.driver.course
    r.done = false
    r.hitS, r.lineS = nil, nil
    r.preparedRouteS, r.preparedWide = opts and opts.routeS, opts and opts.wide
    self:place(r, opts and opts.prepared)
    r.preparedRouteS, r.preparedWide = nil, nil
end

--- what is always the same of a way by road that is driven again and again (team.Trips), worked out beforehand: sec: its course
--- section (drive.Course), route: its node ids; tick(n): so many points or distances were worked out
--- -> { routeS (by node: m along it), wide (by Junctions.wideKey: is it wide in that passage) }
function Traffic:prepareRoad(id, sec, route, tick)
    local like = self.vehicles[id]
    local r = { id = id, vehicle = like.vehicle, params = self.params, s = 0, route = route,
                driver = { strictJoint = true, kJoint = like.driver.kJoint } }
    geometry(r, false)
    r.run = buildRun({ sections = { sec } }, 1, r.back + 2, r.front + self.params.standstillGap + 2, function() tick(1) end)
    r.preparedRouteS = Junctions.routeS(r.run, self.network.g, route, function() tick(1) end)
    Junctions.setup({ network = self.network, present = {}, params = self.params, jparams = self.jparams }, r, tick)
    local wide = {}
    for _, P in ipairs(r.passages) do
        local key = Junctions.wideKey(P)
        wide[key] = wide[key] or P.wide
    end
    return { routeS = r.preparedRouteS, wide = wide }
end

--- a vehicle's way has changed ahead of it (its driver has the new course already: Driver:extend). opts.road = { route, routeS
--- (by node: m along the new sections), wide (prepareRoad's; nil: worked out now) }: the new sections are a route on the road network (team.Trips).
--- On the road, or onto it, the way only grows: where the vehicle is on it and who goes first at which junction stay as they
--- are. From the end of its road on it is off the network again: no junctions there, one of its team.
function Traffic:wayGrew(id, opts)
    local r, road = self.vehicles[id], opts and opts.road
    local course, run = r.driver.course, r.run
    local grows = (road or r.net) and not r.done and run.last < #course.sections
            and course.sections[run.last + 1].reverse == run.reverse
    for i = run.first, run.last do grows = grows and course.sections[i] == r.course.sections[i] end
    if not grows then
        self:reroute(id, { prepared = opts and opts.prepared, route = road and road.route, routeS = road and road.routeS,
                            wide = road and road.wide })
        return
    end
    self:unregister(r)
    local roadEnds = run.endS
    addSections(run, course, run.last + 1, r.front + r.params.standstillGap + 2)
    r.course = course
    self:register(r)
    r.due = true
    if not road then r.roadEnds = roadEnds return end
    self:offTheRoad(r)
    r.net, r.route, r.preparedRouteS = true, road.route, {}
    for i, s in ipairs(road.routeS) do r.preparedRouteS[i] = roadEnds + s end
    r.preparedWide = road.wide
    Junctions.setup(self, r)
    r.preparedRouteS, r.preparedWide = nil, nil
end

--- a vehicle is not on the road network any more (or on another route): its passages are kept in r.history for the log
function Traffic:offTheRoad(r)
    if r.passages then
        r.history = r.history or {}
        for i, P in ipairs(r.passages) do
            if i >= r.pi then
                local present = self.present[P.area.id]
                if present then present[r.id] = nil end
            end
            r.history[#r.history + 1] = P
        end
    end
    r.passages, r.pi, r.routeS, r.route, r.net, r.roadEnds = nil, nil, nil, nil, false, nil
end

--- the work of a new way done beforehand (a pure function of the course and the route: the planner does it in its
--- time slices, so the frame that switches to the new way only swaps it in): its way as one run, each route node's s
--- section: its way has grown ahead of it, it is on that section of it now (nil: a new way, from its start)
function Traffic:prepareWay(id, course, route, yield, yieldEvery, section)
    local r = self.vehicles[id]
    local sec = course.sections[section or 1]
    local tmp = { vehicle = r.vehicle, params = r.params }
    geometry(tmp, sec.reverse)
    local tick
    if yield then
        local every, count = yieldEvery or 2000, 0
        tick = function()
            count = count + 1
            if count >= every then yield(count) count = 0 end
        end
    end
    local run = buildRun(course, section or 1, tmp.back + 2, tmp.front + r.params.standstillGap + 2, tick)
    local routeS = route and self.network and Junctions.routeS(run, self.network.g, route, tick) or nil
    return { course = course, run = run, routeS = routeS, points = run.n, section = section or 1, grown = section ~= nil }
end

--- a chopper and its unloaders that drive as a team (team.Beside, team.RowTeam give their speeds and who goes first):
--- their ways beside and through each other are no merge. Whoever is in another's corridor is still ahead of it:
--- rule A holds between them as for anyone. Both on the road (wayGrew) they are no team there.
function Traffic:setTeam(ids)
    for _, id in ipairs(ids) do self.vehicles[id].team = ids end
end

--- vehicle id is to stop before it goes on (team.Ends): nobody gives way to it at a merge meanwhile
function Traffic:setHeld(id, held) self.vehicles[id].held = held end

--- vehicle id loads close behind its chopper `of` (nil: not any more): team.Behind keeps the distance between the two
function Traffic:setClose(id, of) self.vehicles[id].close = of end

function Traffic:count()
    return #self.vehicles
end

--- its outline's corners (flat x, z, 4 per box) and a circle round them, once per frame when asked
function Traffic:shape(o)
    if o.shapeFrame == self.frame then return end
    o.shapeFrame = self.frame
    local boxes = o.vehicle:outline()
    local c, n = o.corners, 0
    local bdx, bdz = o.bdx, o.bdz
    if bdx == nil then
        bdx, bdz = {}, {}
        o.bdx, o.bdz = bdx, bdz
    end
    local minX, maxX, minZ, maxZ = huge, -huge, huge, -huge
    -- (the four corners written out and min / max instead of branches: as a loop with ifs LuaJIT could not compile
    -- its side traces, "register coalescing too complex", and tried again and again inside the frame)
    for i = 1, #boxes do
        local b = boxes[i]
        local fx, fz = sin(b.yaw), cos(b.yaw)
        bdx[i], bdz[i] = fx, fz                    -- (which way it faces: oncoming or not)
        local lx, lz = fz, -fx                     -- facing +z the left is +x
        local hw = b.width / 2
        local bx, bz, af, ar, nhw = b.x, b.z, b.front, -b.rear, -hw
        local x1, z1 = bx + fx * af + lx * hw, bz + fz * af + lz * hw       -- front left
        local x2, z2 = bx + fx * af + lx * nhw, bz + fz * af + lz * nhw     -- front right
        local x3, z3 = bx + fx * ar + lx * nhw, bz + fz * ar + lz * nhw     -- rear right
        local x4, z4 = bx + fx * ar + lx * hw, bz + fz * ar + lz * hw       -- rear left
        c[n + 1], c[n + 2], c[n + 3], c[n + 4] = x1, z1, x2, z2
        c[n + 5], c[n + 6], c[n + 7], c[n + 8] = x3, z3, x4, z4
        n = n + 8
        minX, maxX = min(minX, x1, x2, x3, x4), max(maxX, x1, x2, x3, x4)
        minZ, maxZ = min(minZ, z1, z2, z3, z4), max(maxZ, z1, z2, z3, z4)
    end
    o.nCorners = n
    o.cx, o.cz = (minX + maxX) / 2, (minZ + maxZ) / 2
    o.cr = sqrt((maxX - minX) ^ 2 + (maxZ - minZ) ^ 2) / 2
end

---------------------------------------------------------------------------------------------------------------------
-- the check

--- along a segment from (ox, oz) in direction (ux, uz): the range of a box (corners c[o+1..o+8]) within the band
--- |lateral| <= hw, or nil
local function bandRange(ox, oz, ux, uz, hw, c, o)
    local tmin, tmax = huge, -huge
    local pt, pl = 0, 0
    for i = 0, 4 do
        local j = o + (i % 4) * 2
        local px, pz = c[j + 1] - ox, c[j + 2] - oz
        local t = px * ux + pz * uz
        local l = pz * ux - px * uz
        if i < 4 and l <= hw and l >= -hw then
            if t < tmin then tmin = t end
            if t > tmax then tmax = t end
        end
        if i > 0 then
            if (pl - hw) * (l - hw) < 0 then
                local tt = pt + (t - pt) * (hw - pl) / (l - pl)
                if tt < tmin then tmin = tt end
                if tt > tmax then tmax = tt end
            end
            if (pl + hw) * (l + hw) < 0 then
                local tt = pt + (t - pt) * (-hw - pl) / (l - pl)
                if tt < tmin then tmin = tt end
                if tt > tmax then tmax = tt end
            end
        end
        pt, pl = t, l
    end
    if tmin > tmax then return nil end
    return tmin, tmax
end

--- where (s on a's way) o's outline first enters a's corridor, or nil; it looks no farther than `limit` (s)
function Traffic:corridorHit(a, o, limit)
    self:shape(o)
    local run = a.run
    local xs, zs, ss, ccx, ccz, ccr = run.xs, run.zs, run.ss, run.ccx, run.ccz, run.ccr
    local hw, c, nc = a.hw, o.corners, o.nCorners
    local hwOwn = hw - self.params.sideMargin  -- (oncoming: only its own width, see onc below)
    local bdx, bdz = o.bdx, o.bdz
    local ocx, ocz = o.cx, o.cz
    local reach = hw + o.cr + 0.3            -- (+ half a segment: they are at most 0.5 m long)
    local lim2 = reach * reach
    local first, last = a.cur + 1, a.hi
    limit = limit or huge
    for ch = chunkOf(first), chunkOf(last) do
        local k0 = (ch - 1) * CHUNK + 2
        if ss[k0 - 1] > limit then return nil end
        local ex, ez, er = ccx[ch] - ocx, ccz[ch] - ocz, ccr[ch] + hw + o.cr
        if ex * ex + ez * ez <= er * er then
            for k = max(first, k0), min(last, k0 + CHUNK - 1) do
                local x0, z0, s0
                if k == first then x0, z0, s0 = a.px, a.pz, a.s else x0, z0, s0 = xs[k - 1], zs[k - 1], ss[k - 1] end
                local x1, z1 = xs[k], zs[k]
                local mx, mz = (x0 + x1) * 0.5 - ocx, (z0 + z1) * 0.5 - ocz
                if mx * mx + mz * mz <= lim2 then
                    local dx, dz = x1 - x0, z1 - z0
                    local len = sqrt(dx * dx + dz * dz)
                    if len > 1e-9 then
                        local ux, uz = dx / len, dz / len
                        local best
                        local bi = 0
                        for o8 = 0, nc - 8, 8 do
                            -- a part of it facing me (oncoming, its own lane beside mine): on my way only within my
                            -- own width (decided 2026-12-10: the map's lanes are 3.0 - 3.5 m apart)
                            bi = bi + 1
                            local onc = ux * bdx[bi] + uz * bdz[bi] < ONCOMING
                            local tmin, tmax = bandRange(x0, z0, ux, uz, onc and hwOwn or hw, c, o8)
                            if tmin and tmax >= 0 and tmin <= len then
                                local s = s0 + max(0, tmin)
                                if best == nil or s < best then best = s end
                            end
                        end
                        if best then return best end
                    end
                end
            end
        end
    end
    return nil
end

--- do the ways run against each other at their points k (of run ar) and j (of run br)
--- (plain branches, no and/or chains: called for every close pair of points, it has to stay in compiled code)
local function oncomingAt(ar, k, br, j)
    local axs, azs, bxs, bzs = ar.xs, ar.zs, br.xs, br.zs
    local ux, uz, vx, vz
    if k < ar.n then
        ux, uz = axs[k + 1] - axs[k], azs[k + 1] - azs[k]
    else
        ux, uz = axs[k] - axs[k - 1], azs[k] - azs[k - 1]
    end
    if j < br.n then
        vx, vz = bxs[j + 1] - bxs[j], bzs[j + 1] - bzs[j]
    else
        vx, vz = bxs[j] - bxs[j - 1], bzs[j] - bzs[j - 1]
    end
    local d = ux * vx + uz * vz
    if d >= 0 then return false end
    return d * d > 0.25 * (ux * ux + uz * uz) * (vx * vx + vz * vz)
end

--- where a's and b's ways come within both corridors (and mergeMargin) of each other ahead of both: s on a's way
--- and on b's way, or nil; on a's way no farther than `limit` (s). Chunk circles first, then their points.
function Traffic:findConflict(a, b, limit)
    local D = a.hw + b.hw + self.params.mergeMargin
    local D2 = D * D
    local ar, br = a.run, b.run
    local axs, azs, ass, accx, accz, accr = ar.xs, ar.zs, ar.ss, ar.ccx, ar.ccz, ar.ccr
    local bxs, bzs, bss, bccx, bccz, bccr = br.xs, br.zs, br.ss, br.ccx, br.ccz, br.ccr
    local aFirst, aLast, bFirst, bLast = a.cur + 1, a.hi, b.cur + 1, b.hi
    local bc0, bc1 = chunkOf(bFirst), chunkOf(bLast)
    limit = limit or huge
    -- a lane running the other way (the other half of a two-way road) is no conflict: an oncoming one is on my way
    -- only once it is in my own width (corridorHit; decided 2026-12-10); see oncomingAt
    for ca = chunkOf(aFirst), chunkOf(aLast) do
        local ka0 = (ca - 1) * CHUNK + 2
        if ass[ka0 - 1] > limit then return nil end
        local bestK, bestJ
        for cb = bc0, bc1 do
            local ex, ez, er = accx[ca] - bccx[cb], accz[ca] - bccz[cb], accr[ca] + bccr[cb] + D
            if ex * ex + ez * ez <= er * er then
                local kb0 = (cb - 1) * CHUNK + 2
                local j0, j1 = max(bFirst, kb0), min(bLast, kb0 + CHUNK - 1)
                local rr = bccr[cb] + D
                for k = max(aFirst, ka0), min(aLast, ka0 + CHUNK - 1, bestK or huge) do
                    local x, z = axs[k], azs[k]
                    local fx, fz = x - bccx[cb], z - bccz[cb]
                    if fx * fx + fz * fz <= rr * rr then
                        for j = j0, j1 do
                            local dx, dz = bxs[j] - x, bzs[j] - z
                            if dx * dx + dz * dz <= D2 and not oncomingAt(ar, k, br, j) then
                                if bestK == nil or k < bestK or (k == bestK and j < bestJ) then
                                    bestK, bestJ = k, j
                                end
                                break
                            end
                        end
                    end
                end
            end
        end
        if bestK then
            return ass[bestK], bss[bestJ]
        end
    end
    return nil
end

--- does x stand held up before s on its way (by someone ahead of it, or waiting for another than `other`), as its
--- last check found (only standing: a queue that still moves may reach the merge point first after all)
local function blockedBefore(x, s, other)
    if abs(x.vehicle.speed) > 0.1 then return false end
    return (x.hitS ~= nil and x.hitS < s) or (x.lineS ~= nil and x.yieldTo ~= other.id and x.lineS < s)
end

--- who of a and b goes first at their merge (sA, sB: the merge point on each way), in this order:
---   1. one that cannot stop before it with rule A's gap any more goes first;
---   2. one standing held up before it (queued behind someone, or waiting for a third) does not (else a queue at
---      a crossing could wait for itself for ever);
---   3. else as decided before (held while the conflict lasts), or the one there first at its speed now.
function Traffic:priority(a, b, sA, sB)
    local P = self.params
    local vA, vB = abs(a.vehicle.speed), abs(b.vehicle.speed)
    local dA, dB = sA - (a.s + a.front), sB - (b.s + b.front)
    local stopA = dA >= Traffic.requiredGap(vA, a.decel, P)
    local stopB = dB >= Traffic.requiredGap(vB, b.decel, P)
    local forced
    if stopA ~= stopB then
        forced = stopA and b.id or a.id
    else
        local blockedA, blockedB = blockedBefore(a, sA, b), blockedBefore(b, sB, a)
        if blockedA ~= blockedB then forced = blockedA and b.id or a.id end
    end
    local k = a.id < b.id and a.id * 65536 + b.id or b.id * 65536 + a.id
    local p = self.pairs[k]
    local first = forced
    if first == nil then
        if p and self.time - p.seen <= P.pairMemory then
            first = p.first
        else
            local tA, tB = max(dA, 0) / max(vA, 0.5), max(dB, 0) / max(vB, 0.5)
            first = (tA < tB or (tA == tB and a.id < b.id)) and a.id or b.id
        end
    end
    if p == nil then
        p = {}
        self.pairs[k] = p
    end
    p.first, p.seen = first, self.time
    -- the merge point on each one's way (for the stop line kept until the first one is past it with all of it)
    local f, o = first == a.id and a or b, first == a.id and b or a
    local sFirst, sSecond = first == a.id and sA or sB, first == a.id and sB or sA
    -- (off the road network: the first one's front is past there, its wagon not yet: the line does not move on before that)
    local stays = not o.net and p.second == o.id and p.runFirst == f.run and p.runSecond == o.run and sSecond > p.sSecond
            and f.s - f.back < p.sFirst
    if not stays then p.sFirst, p.sSecond = sFirst, sSecond end
    p.second, p.runFirst, p.runSecond = o.id, f.run, o.run
    return first
end

--- where a, that lets o go first at their merge at s on its way, waits for it (Traffic:priority has just said so)
function Traffic:lineFor(a, o, s)
    return min(s, self.pairs[a.id < o.id and a.id * 65536 + o.id or o.id * 65536 + a.id].sSecond)
end

--- the stop line a keeps for o although o is already in its corridor: o went first at their merge and is not past
--- the merge point with all of its body yet (its trailer may still slide in from the side), or nil
--- (off the road network it moves on with the first one's wagon then: in a bend behind the merge, a gate, that cuts the corner
--- and comes into a's way nearer than it was)
function Traffic:keptStopLine(a, o)
    local p = self.pairs[a.id < o.id and a.id * 65536 + o.id or o.id * 65536 + a.id]
    if p and p.first == o.id and p.second == a.id and self.time - p.seen <= self.params.pairMemory
            and p.runFirst == o.run and p.runSecond == a.run then
        local past = o.s - o.back - p.sFirst
        if past < (o.net and 0 or self.params.joins) then
            p.seen = self.time
            return p.sSecond + max(0, past)
        end
    end
    return nil
end

--- one of a team, on a field: it would stand in a bend before its stop line at s (changing lanes, half in the way of the one
--- it lets go first) -> the line so much earlier that it stands straight on its lane, at most `earlier` m
--- (round a corner, or in the bend already: the line as it is)
local function lineBeforeBend(r, line, P)
    local xs, zs, ss = r.run.xs, r.run.zs, r.run.ss
    local stop = line - P.standstillGap - r.front
    if stop <= r.s then return line end
    local last = r.cur
    while last < r.run.n and ss[last + 1] <= stop do last = last + 1 end
    local k = last
    while k > 1 and k > r.cur and stop - ss[k] < P.earlier do
        local dx, dz = xs[k + 1] - xs[k], zs[k + 1] - zs[k]
        -- (2 sin cos of its heading: 0 along the sides of the field)
        if k < r.run.n and abs(2 * dx * dz) <= 0.05 * (dx * dx + dz * dz) then break end
        k = k - 1
    end
    if k == last or k <= r.cur or stop - ss[k] >= P.earlier then return line end
    return line - (stop - ss[k])
end

--- who is ahead on its way, where it has to wait; its level
function Traffic:check(r, gather)
    local P, stats = self.params, self.stats
    stats.checks = stats.checks + 1
    self.checkNo = self.checkNo + 1
    local stamp = self.checkNo
    local vs, cells, size = self.vehicles, self.grid.cells, self.grid.size
    local xs, zs = r.run.xs, r.run.zs
    -- the candidates: whoever has a point of its way or body in the cells along my way ahead (every 2 m, the
    -- squares a metre larger); gathered on its round-robin turn, in between (level 1) the same ones again: whoever
    -- could come onto my way within that time has published a way through it long before
    local list, nl = r.list, r.nList
    if gather then
        nl = 0
        local Q = r.hw + P.mergeMargin + 2
        local pcx0, pcx1, pcz0, pcz1
        for k = r.cur, r.hi + 3, 4 do
            if k > r.hi then k = r.hi end
            local x, z = xs[k], zs[k]
            local cx0, cx1 = floor((x - Q) / size), floor((x + Q) / size)
            local cz0, cz1 = floor((z - Q) / size), floor((z + Q) / size)
            if cx0 ~= pcx0 or cx1 ~= pcx1 or cz0 ~= pcz0 or cz1 ~= pcz1 then
                pcx0, pcx1, pcz0, pcz1 = cx0, cx1, cz0, cz1
                for cx = cx0, cx1 do
                    for cz = cz0, cz1 do
                        local cell = cells[key(cx, cz)]
                        if cell then
                            for id in pairs(cell) do
                                local o = vs[id]
                                if o.stamp ~= stamp and id ~= r.id then
                                    o.stamp = stamp
                                    nl = nl + 1
                                    list[nl] = o
                                end
                            end
                        end
                    end
                end
            end
        end
        for i = nl + 1, r.nList do list[i] = nil end
        r.nList = nl
        stats.candidates = stats.candidates + nl
    end
    local cands, nc = self.cands, nl
    for i = 1, nl do cands[i] = list[i] end
    -- first who is in my corridor (the nearest one bounds every further search), then the merges and crossings
    local hitS, hitId, lineS, lineId, nearS
    for i = 1, nc do
        local o = cands[i]
        local s = o.id ~= r.close and self:corridorHit(r, o, hitS)
        if s then
            if hitS == nil or s < hitS then hitS, hitId = s, o.id end
            cands[i] = false
            local line = self:keptStopLine(r, o)
            if line and (lineS == nil or line < lineS) then lineS, lineId = line, o.id end
        end
    end
    r.hitS = hitS
    for i = 1, nc do
        local o = cands[i]
        cands[i] = nil
        if o and not o.done and not o.held and not o.unknown and not (o.team and o.team == r.team and not (r.net and o.net)) then
            -- a merge or crossing, unless I am ahead of it on its way
            local sA, sB = self:findConflict(r, o, hitS)
            if sA and self:corridorHit(o, r) then sA = nil end
            -- in a junction area both pass, rule D decides (Junctions)
            if sA and r.net and Junctions.covers(self, r, o, sA) then sA = nil end
            if sA then
                if self:priority(r, o, sA, sB) == o.id then
                    local line = self:lineFor(r, o, sA)
                    if lineS == nil or line < lineS then lineS, lineId = line, o.id end
                end
                if nearS == nil or sA < nearS then nearS = sA end
            end
        end
    end
    if lineS and r.team and not r.net then lineS = lineBeforeBend(r, lineS, P) end
    -- rule D at its next stop line on the road network
    if r.passages then
        local jl, jy, jline = Junctions.check(self, r)
        if jl and (lineS == nil or jl < lineS) then lineS, lineId = jl, jy end
        if jline and (nearS == nil or jline < nearS) then nearS = jline end
    end
    r.ahead, r.yieldTo, r.lineS = hitId, lineId, lineS
    local limitS = hitS
    if lineS and (limitS == nil or lineS < limitS) then limitS = lineS end
    r.limitS = limitS
    -- the level, from what is nearest on its way
    local frontS = r.s + r.front
    local near = limitS and limitS - frontS
    if nearS and (near == nil or nearS - frontS < near) then near = nearS - frontS end
    local req = Traffic.requiredGap(r.vehicle.speed, r.decel, P)
    if r.level == 0 then
        if P.maxLevel >= 1 and near and near < P.enterFactor * req then
            r.level, r.levelSince = 1, self.time
        end
    elseif (near == nil or near > P.leaveFactor * req) and self.time - r.levelSince >= P.dwell - 1e-9 then
        r.level, r.levelSince = 0, self.time
    end
end

--- the first s in s0..s1 on a's way where o's outline enters a's corridor, or nil (any stretch of its way, not
--- only what it publishes). As corridorHit: a part of o facing against a's way (oncoming, on its own lane beside a's)
--- only within a's own width. Chunks of the way far from o are skipped whole.
function Traffic:hitBetween(a, o, s0, s1)
    self:shape(o)
    local run = a.run
    local xs, zs, ss, n = run.xs, run.zs, run.ss, run.n
    local ccx, ccz, ccr = run.ccx, run.ccz, run.ccr
    local lo, hi = 1, n
    while hi - lo > 1 do
        local mid = floor((lo + hi) / 2)
        if ss[mid] < s0 then lo = mid else hi = mid end
    end
    local hw, c, nc = a.hw, o.corners, o.nCorners
    local hwOwn = hw - self.params.sideMargin
    local bdx, bdz = o.bdx, o.bdz
    local ocx, ocz = o.cx, o.cz
    local reach = hw + o.cr + 0.3
    local lim2 = reach * reach
    local first = max(2, lo + 1)
    for ch = chunkOf(first), chunkOf(n) do
        local k0 = (ch - 1) * CHUNK + 2
        if ss[max(first, k0) - 1] > s1 then return nil end
        local ex, ez, er = ccx[ch] - ocx, ccz[ch] - ocz, ccr[ch] + reach
        if ex * ex + ez * ez <= er * er then
            for k = max(first, k0), min(n, k0 + CHUNK - 1) do
                local x0, z0, s0k = xs[k - 1], zs[k - 1], ss[k - 1]
                if s0k > s1 then return nil end
                local x1, z1 = xs[k], zs[k]
                local mx, mz = (x0 + x1) * 0.5 - ocx, (z0 + z1) * 0.5 - ocz
                if mx * mx + mz * mz <= lim2 then
                    local dx, dz = x1 - x0, z1 - z0
                    local len = sqrt(dx * dx + dz * dz)
                    if len > 1e-9 then
                        local ux, uz = dx / len, dz / len
                        local bi = 0
                        for o8 = 0, nc - 8, 8 do
                            bi = bi + 1
                            local onc = ux * bdx[bi] + uz * bdz[bi] < ONCOMING
                            local tmin, tmax = bandRange(x0, z0, ux, uz, onc and hwOwn or hw, c, o8)
                            if tmin and tmax >= 0 and tmin <= len then return s0k + max(0, tmin) end
                        end
                    end
                end
            end
        end
    end
    return nil
end

---------------------------------------------------------------------------------------------------------------------
-- each frame

function Traffic:update(dt)
    local P = self.params
    self.frame = self.frame + 1
    self.time = self.time + dt
    local vs = self.vehicles
    -- everyone's place and published way
    for id = 1, #vs do
        local r = vs[id]
        if not r.done then
            local driver = r.driver
            if driver:isFinished() then
                r.done = true
                r.limitS, r.ahead, r.yieldTo = nil, nil, nil
            elseif driver:sectionIndex() > r.run.last then
                self:place(r)
            elseif self:project(r, r.cur - P.window, r.cur + P.window) > P.lostDistance * P.lostDistance then
                self:project(r, 1, r.run.n - 1)
            end
            if r.passages then Junctions.advance(self, r) end
            if r.roadEnds and r.s >= r.roadEnds then self:offTheRoad(r) end
        elseif r.passages and r.pi <= #r.passages then
            Junctions.advance(self, r)
        end
        self:register(r)
    end
    -- the checks due, and everyone's cap
    local frame, checkFrames = self.frame, P.checkFrames
    for id = 1, #vs do
        local r = vs[id]
        if r.done then
            r.cap, r.gap = nil, nil
        else
            local turn = r.due or (frame + r.slot) % checkFrames == 0
            if turn or r.level >= 1 then
                self:check(r, turn or r.nList == nil)
                r.due = false
            end
            if r.limitS then
                -- held as if whatever is there stood still; one frame's travel and `safety` in hand
                r.gap = r.limitS - (r.s + r.front)
                r.cap = Traffic.capFor(r.gap - P.safety - abs(r.vehicle.speed) * dt, r.decel, P)
            else
                r.cap, r.gap = nil, nil
            end
        end
    end
end

--- the speed cap for the vehicle's driver (m/s), or nil: nothing on its way
function Traffic:cap(id) return self.vehicles[id].cap end
--- the gap to its limit (m), or nil
function Traffic:gap(id) return self.vehicles[id].gap end
--- the one ahead on its way (id), or nil
function Traffic:ahead(id) return self.vehicles[id].ahead end
--- the one it waits for at a merge or crossing (id), or nil
function Traffic:yieldTo(id) return self.vehicles[id].yieldTo end
function Traffic:level(id) return self.vehicles[id].level end
--- on the road network: the state at its next junction area ("approach", "held", "wait", "go", "committed",
--- "priority") and how far its front is before that area's stop line (m, nil without one), or nil
function Traffic:junction(id)
    local r = self.vehicles[id]
    local P = r.passages and r.passages[r.pi]
    if P == nil then return nil end
    return P.state, P.stopS and (P.stopS - (r.s + r.front)) or nil
end

--- only a field: no work, no allocation
function Traffic:setLevel(id, level)
    local r = self.vehicles[id]
    r.level, r.levelSince = level, self.time
end

return Traffic
