--[[
drive-lab - traffic.Fleet (the mod side: tours on the road network)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Many vehicles on the user's AutoDrive network (lesson 4). tests/test_real_network.lua describes it.

Each vehicle has a tour: markers it drives to in turn (the tour starts again at its end). On arrival it waits
(dwell s: the unloading, a default for now) and meanwhile plans its way to the next marker; it drives on when both
are done:
  - the route as AutoDrive weighs it (network.ADNetwork routeJob: A*), from the marker, coming from the node it came
    from (AutoDrive's turn rule at the start too: it turns round via the network, not on the spot);
  - the course a vehicle can drive (drive.RouteCourse: reverse connections backwards, corners rounded to its
    radius, at most maxCut off AutoDrive's line; a corner right where it stands rounded with the way it came along);
  - a corner it still cannot drive is avoided: that turn is forbidden for vehicles of its radius (and kept: the
    next plan knows it at once) and the route planned again, up to maxReplans times; if there is no other way it
    drives the best it has (noted: leg.undrivable);
  - a marker it cannot reach is skipped (noted), the next one taken.
Planning runs as a job in time slices (coroutines): every frame all jobs together get `budget` units of work and
`allocBudget` KB of memory to make, so no frame waits for a long search (AutoDrive's own search on the user's network:
up to 20 ms) and none makes so much that the garbage collector's work for it lands in that frame (lesson 4: a slice
making 1.3 MB of course points made the frame 4-8 ms). A frame's planning stops as soon as either is used; every
piece of the work hands on in small steps (at most about 100 units, 30 KB), so it does not run on past it. A unit is
about a microsecond with the garbage collector running (measured 2026-12-10 night, the 50-vehicle run; the units
below). The job does all the work (route, course, the driver's speed profiles, Traffic's way: Traffic:prepareWay);
the frame that finishes it only swaps the new way in: a leg start (Traffic:reroute, about legStartUnits) counts
against that frame's budget, at most startsPerFrame legs start in a frame.

  fleet = Fleet.new(g, traffic, { budget, allocBudget, dwell = { lo, hi } or s, maxCut, ... })
  fleet:add(id, { vehicle, driver, tour = { node ids }, names = { marker names }, at = node, prev = node,
                  dwell = { lo, hi } or s })                -- its first leg: fleet:planNow(id) (at setup) or later
  fleet:update(dt)                                          -- each frame, before Traffic:update
  fleet.onLeg = function(id, leg, course) end               -- an observer (the lab): a new leg was started
Per vehicle (fleet.members[id]): state ("driving", "dwell", "planning", "idle"), arrivals { marker, node, t, left },
legs { from, to, start, arrive, length, cuts, maxCut, undrivable, replans, reverse, planFrames, planUnits, planKB },
skipped. fleet.lastFrame: the last frame's planning { units, kb, starts, ... } (see update).
]]

local AD = require("network.ADNetwork")
local Course = require("drive.Course")
local RouteCourse = require("drive.RouteCourse")

local Fleet = {}
Fleet.__index = Fleet

Fleet.DEFAULTS = {
    budget = 600,           -- units (about us) of planning work per frame, all jobs together
    allocBudget = 32,       -- KB the planning may make per frame, all jobs together
    routeSlice = 25,        -- states the route search expands per step
    routeUnit = 2,          -- units per state
    routeKB = 0.005,        -- KB per state besides the tables' lumps (counted: see planWork)
    courseSlice = 2000,     -- steps of the rounding (distances worked out) per step
    courseUnit = 0.015,     -- units per step of the rounding (drive.RouteCourse; its KB: it counts them)
    pointSlice = 150,       -- steps of the course per step (drive.Course: a point made, its heading, its curvature)
    pointUnit = 0.15,       -- units per step of the course (its KB: drive.Course counts them)
    waySlice = 300,         -- points of its way per step (Traffic:prepareWay), of the speed profiles
    wayUnit = 0.03,         -- units per point of its way
    wayKB = 0.03,           -- KB per point of its way (flat arrays)
    profileUnit = 0.07,     -- units per point of a speed profile (drive.Driver:prepareProfiles)
    profileKB = 0.016,      -- KB per point of a speed profile
    legStartUnits = 700,    -- units a leg start takes in its frame (Traffic:reroute: its passages, its published way)
    startsPerFrame = 1,     -- legs started per frame at most (the others the next frame)
    dwell = { 10, 30 },     -- s at a marker
    maxCut = 4,             -- m (drive.RouteCourse)
    maxReplans = 6,
    cameAlong = 25,         -- m of the way it came along, to round a corner right where it starts
    junctionCut = 2,        -- m it may cut at most within junctionReach of a junction area's node (areas given)
    junctionReach = 15,
    steerShare = 0.65,      -- a corner cut less in a junction area: driven down to this share of its radius
    driveUndrivable = false, -- a way with a corner it cannot drive: skip that marker (true: drive it anyway)
}

local KEY = AD.KEY
local SEARCH_SLOT_KB = 2 * 24 / 1024    -- KB a slot of the route search's two tables takes (best, parent: 24 B a slot)
local ROUTE_NODE_KB = 0.13              -- KB a node of a route found takes (its id, a point { x, z } for it)

function Fleet.new(g, traffic, opts)
    local self = setmetatable({}, Fleet)
    self.p = {}
    for k, v in pairs(Fleet.DEFAULTS) do self.p[k] = v end
    for k, v in pairs(opts or {}) do self.p[k] = v end
    self.g, self.traffic = g, traffic
    self.members, self.order, self.queue = {}, {}, {}
    self.time, self.frame = 0, 0
    self.forbids = {}               -- per radius class (0.5 m): turns that class cannot drive
    self.stats = { plans = 0, maxUnitsPerFrame = 0, maxKBPerFrame = 0, maxStepUnits = 0, maxFrames = 0, units = 0,
                   kb = 0, routes = 0, ms = 0, worstMs = 0, phases = {} }
    self.lastFrame = { units = 0, kb = 0, starts = 0, lastUnits = 0, lastKB = 0 }    -- (last: its last step's)
    self.clock = self.p.clock         -- (a wall clock, s: the time each plan takes, for the report)
    self.cutAt = Fleet.cutLimit(self)
    return self
end

--- the turns a vehicle of radius R cannot drive (shared by the vehicles of its class), and those it cannot drive but
--- needs (forbidding them left no way: never forbidden again; key (prev * KEY + node) * KEY + next)
function Fleet:forbidFor(R)
    local k = math.floor(R * 2 + 0.5)
    local f = self.forbids[k]
    if f == nil then
        f = { forbid = {}, needed = {} }
        self.forbids[k] = f
    end
    return f.forbid, f.needed
end

--- a corner the vehicle cannot drive: not rounded to its radius, unless it is in a junction area (cut less there,
--- see cutAt) and it can still steer it (its trailer kept off the joint's limit by drive.Driver's guard)
function Fleet.cannotDrive(c)
    return not c.drivable and not (c.limited and c.steerable)
end

--- how much the course may cut at (x, z): less near a junction area's nodes (the right of way there is worked out on
--- AutoDrive's lines; lesson 4: a left-turner cutting 4 m crossed the oncoming lane 8 m early and locked with it)
function Fleet.cutLimit(self)
    local areas = self.p.areas
    if areas == nil then return nil end
    local cell, reach = 10, self.p.junctionReach
    local grid = {}
    for _, area in ipairs(areas) do
        for id in pairs(area.nodeSet) do
            local n = self.g.byId[id]
            local k = math.floor(n.x / cell) * 65536 + math.floor(n.z / cell)
            local list = grid[k]
            if list == nil then list = {} grid[k] = list end
            list[#list + 1] = n
        end
    end
    local junctionCut, maxCut, r2 = self.p.junctionCut, self.p.maxCut, reach * reach
    return function(x, z)
        local cx, cz = math.floor(x / cell), math.floor(z / cell)
        local span = math.ceil(reach / cell)
        for i = cx - span, cx + span do
            for j = cz - span, cz + span do
                local list = grid[i * 65536 + j]
                if list then
                    for _, n in ipairs(list) do
                        if (n.x - x) ^ 2 + (n.z - z) ^ 2 <= r2 then return junctionCut end
                    end
                end
            end
        end
        return maxCut
    end
end

--- a deterministic dwell time for its n-th stop (no random numbers: the same run every time)
local function dwellOf(m, n)
    local d = m.dwell
    if type(d) == "number" then return d end
    local x = math.sin(m.id * 12.9898 + n * 78.233) * 43758.5453
    x = x - math.floor(x)
    return d[1] + (d[2] - d[1]) * x
end

function Fleet:add(id, spec)
    local m = { id = id, vehicle = spec.vehicle, driver = spec.driver, tour = spec.tour, names = spec.names or {},
                at = spec.at, prev = spec.prev, next = 1, state = "idle", arrivals = {}, legs = {}, skipped = {},
                dwell = spec.dwell or self.p.dwell, stops = 0 }
    m.radius = RouteCourse.minRadius(spec.vehicle)
    -- (a corner in a junction area, cut less there: driven if no tighter than this; the Driver keeps the trailer off
    -- its joint's limit and swings out a little: for 90 deg at 0.65 of its radius about (1 - 0.65) R (sqrt 2 - 1) m)
    m.steerRadius = math.max(spec.vehicle.minTurningRadius + 1, self.p.steerShare * m.radius)
    self.members[id] = m
    self.order[#self.order + 1] = m
    return m
end

--- the nodes it came along to where it stands (m.at), about `len` m: from its last route, else back along the only
--- way in
local function cameAlong(g, m, len)
    local out = {}
    local function d(a, b)
        local A, B = g.byId[a], g.byId[b]
        return math.sqrt((B.x - A.x) ^ 2 + (B.z - A.z) ^ 2)
    end
    local route = m.route
    if route and #route >= 2 and AD.edgeKind(g, route[#route - 1], route[#route]) == "reverse" then
        return out                          -- (it backed in: it does not face the way it came)
    end
    if route and route[#route] == m.at then
        local s, i = 0, #route - 1
        while i >= 1 and s < len do
            table.insert(out, 1, route[i])
            s = s + d(route[i], route[i + 1])
            i = i - 1
        end
    elseif m.prev and g.byId[m.prev] then
        local cur, nxt = m.prev, m.at
        local s = d(cur, nxt)
        out[1] = cur
        while s < len do
            local n = g.byId[cur]
            if #n.incoming ~= 1 or n.incoming[1] == nxt or g.byId[n.incoming[1]] == nil then break end
            local p = n.incoming[1]
            table.insert(out, 1, p)
            s = s + d(p, cur)
            nxt, cur = cur, p
        end
    end
    return out
end

local yield = coroutine.yield

--- the work of planning m's way to marker node `to` (in a coroutine: it yields its steps of work: units, the kind
--- of work, KB made, KB the next step makes at once (a lump) or nil)
local function planWork(self, m, to)
    local p, g = self.p, self.g
    local forbid, needed = self:forbidFor(m.radius)
    local cameFrom = cameAlong(g, m, p.cameAlong)
    local replans = 0
    local route, built, lastK, lastNext
    -- (the hand-overs of the parts' work: made once per plan)
    local courseUnit, pointUnit, wayUnit, wayKB = p.courseUnit, p.pointUnit, p.wayUnit, p.wayKB
    local rounding = function(work, kb, ahead) yield(work * courseUnit, "rounding", kb, ahead) end
    local routeOpts = { minRadius = m.radius, maxCut = p.maxCut, before = cameFrom, steerRadius = m.steerRadius,
                        maxCutAt = self.cutAt, yieldEvery = p.courseSlice, yield = rounding }
    while true do
        local job = AD.routeJob(g, m.at, to, { prev = m.prev, forbid = forbid })
        local before, cap = 0, 0
        repeat
            local done = job:run(p.routeSlice)
            local n = job.expanded - before
            before = job.expanded
            -- (the search's tables best and parent grow by doubling, each a hash of 24 B a slot: the KB they make
            -- come in lumps, when the states it knows (expanded + waiting) pass a power of two)
            local kb = n * p.routeKB
            local states = job.expanded + job.hn
            while states > cap do
                cap = cap == 0 and 1 or cap * 2
                kb = kb + cap * SEARCH_SLOT_KB
            end
            -- (and its result: the route's nodes and a point { x, z } for each)
            if done and job.result then kb = kb + #job.result.nodes * ROUTE_NODE_KB end
            yield(n * p.routeUnit, "route", kb)
        until done
        self.stats.routes = self.stats.routes + 1
        if job.result == nil then
            if route == nil then return nil end
            -- forbidding that turn left no way at all: it is needed (never forbidden again); the way before kept
            forbid[lastK][lastNext] = nil
            needed[lastK * KEY + lastNext] = true
            break
        end
        route = job.result
        built = RouteCourse.build(g, route.nodes, routeOpts)
        -- the first corner it cannot drive: that turn forbidden, planned again
        local bad
        for _, c in ipairs(built.cuts) do
            if Fleet.cannotDrive(c) then bad = c break end
        end
        if bad == nil or replans >= p.maxReplans then break end
        local nodes, idx = route.nodes, nil
        for i = 2, #nodes - 1 do
            if nodes[i] == bad.node then idx = i break end
        end
        if idx == nil then break end
        local k = nodes[idx - 1] * KEY + nodes[idx]
        local nxt = nodes[idx + 1]
        if needed[k * KEY + nxt] then break end
        forbid[k] = forbid[k] or {}
        forbid[k][nxt] = true
        lastK, lastNext = k, nxt
        replans = replans + 1
    end
    -- the course and Traffic's way, here (not in the frame that switches to them)
    local course, prepared
    if #built.sections > 0 then
        local points = function(n, kb, ahead) yield(n * pointUnit, "course", kb, ahead) end
        course = Course.new(built.sections, { yieldEvery = p.pointSlice, yield = points })
        -- the driver's speed profiles for it (else the frame it starts in works them out)
        local driver = m.driver
        if driver and driver.prepareProfiles then
            local count, every, unit, kb = 0, p.waySlice, p.profileUnit, p.profileKB
            driver:prepareProfiles(course, function()
                count = count + 1
                if count >= every then
                    yield(count * unit, "profile", count * kb)
                    count = 0
                end
            end)
            if count > 0 then yield(count * unit, "profile", count * kb) end
        end
        if self.traffic and self.traffic.vehicles[m.id] then
            prepared = self.traffic:prepareWay(m.id, course, route.nodes,
                    function(n) yield(n * wayUnit, "way", n * wayKB) end, p.waySlice)
        end
    end
    return route, built, replans, course, prepared
end

--- the same, for whoever has a queue of its own (team.Trips): to be called in a coroutine, which yields as planWork does
function Fleet:wayTo(m, to) return planWork(self, m, to) end

--- starts planning m's next leg (to its tour's next marker); it plans while it waits at the marker
function Fleet:startPlan(m)
    local to = m.tour[m.next]
    m.plan = { to = to, co = coroutine.create(function() return planWork(self, m, to) end), frames = 0, units = 0,
               started = self.time }
    m.ready = nil
    self.queue[#self.queue + 1] = m
end

--- one step of m's plan within `budget` units and `allocBudget` KB (nil: no limit); madeBefore: KB the frame made
--- before it. -> units used, KB made; when done its result waits in m.ready. A step that announces a lump (a list
--- made at its size at once: `ahead` KB) the budget cannot take starts the next frame, unless the frame made nothing
--- yet: no frame makes a lump on top of its budget.
function Fleet:stepPlan(m, budget, allocBudget, madeBefore)
    local plan = m.plan
    local used, made = 0, 0
    allocBudget = allocBudget or math.huge
    local c0 = self.clock and self.clock()
    plan.frames = plan.frames + 1
    local clock = self.clock
    while used < budget and made < allocBudget do
        local r0 = clock and clock()
        local ok, a, b, c, d, e = coroutine.resume(plan.co)
        if not ok then error(a, 0) end
        if coroutine.status(plan.co) == "dead" then
            m.ready = { a, b, c, d, e, n = 5 }
            m.plan, m.lastPlan = nil, plan
            break
        end
        used, made = used + (a or 0), made + (c or 0)
        local f = self.lastFrame
        f.lastUnits, f.lastKB, f.lastPhase = a or 0, c or 0, b
        if (a or 0) > self.stats.maxStepUnits then self.stats.maxStepUnits = a end
        if b then
            -- what a unit costs, per kind of work (to keep the units near microseconds)
            local ph = self.stats.phases[b]
            if ph == nil then
                ph = { units = 0, kb = 0, ms = 0, steps = 0, worstMs = 0 }
                self.stats.phases[b] = ph
            end
            ph.units, ph.kb, ph.steps = ph.units + (a or 0), ph.kb + (c or 0), ph.steps + 1
            if r0 then
                local ms = (clock() - r0) * 1000
                ph.ms = ph.ms + ms
                if ms > ph.worstMs then ph.worstMs, ph.worstUnits = ms, a end
            end
        end
        -- (a lump next that the budget cannot take: the next frame, unless this one made nothing yet)
        if d and (madeBefore or 0) + made > 0 and made + d > allocBudget then break end
    end
    if c0 then plan.ms = (plan.ms or 0) + (self.clock() - c0) * 1000 end
    plan.units = plan.units + used
    plan.kb = (plan.kb or 0) + made
    if m.ready then
        self.stats.plans = self.stats.plans + 1
        self.stats.ms = self.stats.ms + (plan.ms or 0)
        self.stats.worstMs = math.max(self.stats.worstMs, plan.ms or 0)
        self.stats.maxFrames = math.max(self.stats.maxFrames, plan.frames)
    end
    return used, made
end

--- the plan done: the leg starts (-> true), or the marker is skipped
function Fleet:finishPlan(m)
    local plan = m.lastPlan
    local route, built, replans, course, prepared = unpack(m.ready, 1, 5)
    m.ready = nil
    local tight
    if route and not self.p.driveUndrivable then
        for _, c in ipairs(built.cuts) do
            if Fleet.cannotDrive(c) then tight = c break end
        end
    end
    if route == nil or #built.sections == 0 or tight then
        local why = route == nil and "no route" or (tight and string.format(
                "a corner too tight at node %d (x %.0f, z %.0f): radius %.1f m after cutting %.1f m, needs %.1f m",
                tight.node, tight.x, tight.z, tight.radius, tight.cut, m.radius)) or "already there"
        table.insert(m.skipped, { marker = m.names[m.next] or tostring(plan.to), node = plan.to, t = self.time,
                                  why = why, corner = tight and tight.node })
        m.next = m.next % #m.tour + 1
        m.skips = (m.skips or 0) + 1
        -- the next one at once; none of its markers reachable: it stays
        m.state = m.skips >= #m.tour and "idle" or "dwell"
        m.dwellUntil = self.time
        return false
    end
    local undrivable, reverse = 0, false
    for _, c in ipairs(built.cuts) do if Fleet.cannotDrive(c) then undrivable = undrivable + 1 end end
    for _, s in ipairs(built.sections) do if s.reverse then reverse = true end end
    m.course = course
    if m.driver then m.driver:setCourse(course) end
    if self.traffic and self.traffic.vehicles[m.id] then
        self.traffic:reroute(m.id, { route = route.nodes, prepared = prepared })
    end
    local leg = { from = m.at, start = self.time, length = route.length,
                  nodes = route.nodes, cuts = built.cuts, maxCut = built.maxCut, undrivable = undrivable,
                  replans = replans or 0, reverse = reverse, planFrames = plan.frames, planUnits = plan.units,
                  planKB = plan.kb, planStarted = plan.started, planMs = plan.ms }
    leg.to = m.names[m.next] or tostring(plan.to)
    leg.toNode = plan.to
    m.legs[#m.legs + 1] = leg
    m.route = route.nodes
    m.state = "driving"
    local last = m.arrivals[#m.arrivals]
    if last and last.left == nil then last.left = self.time end
    m.skips = 0
    if self.onLeg then self.onLeg(m.id, leg, course) end
    return true
end

--- plans m's next leg at once (at setup: not in a frame)
function Fleet:planNow(m)
    if type(m) == "number" then m = self.members[m] end
    self:startPlan(m)
    self.queue[#self.queue] = nil       -- (planned here and now, not in the frames)
    while m.plan do self:stepPlan(m, math.huge) end
    self:finishPlan(m)
end

--- each frame: arrivals (it waits and plans), leg starts (at most startsPerFrame, each counted as legStartUnits of
--- the frame's budget), then the plans with what is left of the budget (units and KB). fleet.lastFrame: this frame's
--- { units, kb, starts, lastUnits, lastKB, lastPhase } (last: its last step's; before it the frame was within its
--- budget).
function Fleet:update(dt)
    self.time = self.time + dt
    self.frame = self.frame + 1
    local p = self.p
    local budget, allocBudget = p.budget, p.allocBudget
    local used, made, starts = 0, 0, 0
    local frame = self.lastFrame
    frame.lastUnits, frame.lastKB, frame.lastPhase = 0, 0, nil
    for _, m in ipairs(self.order) do
        if m.state == "driving" and m.driver:isFinished() then
            -- arrived: it waits, and plans its next leg meanwhile
            local leg = m.legs[#m.legs]
            leg.arrive = self.time
            m.stops = m.stops + 1
            m.arrivals[#m.arrivals + 1] = { marker = m.names[m.next] or tostring(m.tour[m.next]), node = m.tour[m.next],
                                            t = self.time }
            m.at = m.tour[m.next]
            m.prev = m.route and m.route[#m.route - 1] or m.prev
            m.next = m.next % #m.tour + 1
            m.state = "dwell"
            m.dwellUntil = self.time + dwellOf(m, m.stops)
            self:startPlan(m)
        end
        if (m.state == "dwell" or m.state == "planning") and self.time >= m.dwellUntil - 1e-9 then
            if m.ready then
                -- (its leg starts; another started in this frame already: the next frame)
                if starts < p.startsPerFrame and self:finishPlan(m) then
                    starts = starts + 1
                    used = used + p.legStartUnits
                    frame.lastUnits, frame.lastKB, frame.lastPhase = p.legStartUnits, 0, "start"
                end
            elseif not m.plan then
                self:startPlan(m)               -- (after a marker skipped)
                m.state = "planning"
            else
                m.state = "planning"            -- waited long enough, the plan is not ready yet
            end
        end
    end
    -- the plans in the order they were started (first come, first served: none starves)
    local queue = self.queue
    local i = 1
    while i <= #queue and used < budget and made < allocBudget do
        local m = queue[i]
        if m.plan then
            local u, k = self:stepPlan(m, budget - used, allocBudget - made, made)
            used, made = used + u, made + k
        end
        if m.plan == nil then table.remove(queue, i) else i = i + 1 end
    end
    local s = self.stats
    s.units, s.kb = s.units + used, s.kb + made
    if used > s.maxUnitsPerFrame then s.maxUnitsPerFrame = used end
    if made > s.maxKBPerFrame then s.maxKBPerFrame = made end
    frame.units, frame.kb, frame.starts = used, made, starts
end

return Fleet
