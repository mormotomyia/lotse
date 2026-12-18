--[[
drive-lab - team.Mow (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

How one mower goes over a field (features/mowing.feature, decided by the user 2026-12-18): round its edge first, as many
rounds as it needs to turn in, then straight lanes back and forth along the long side, turning on the headland.

All in the field's frame: the grass that stands is block = { x0, x1, z0, z1 }, its long side along z (facing +z the left is
+x). A pass is a strip the mower cuts in one go: its middle line, from where the grass begins on it (x, z) along yaw,
length m of grass, `width` m wide.
  rounds  clockwise (it turns to the right), the grass on its right. Each side from the corner it begins at to a step short
          of the next one: the next side begins at the edge and cuts that corner
  corner  on to where it has cut, back if need be, forwards in a bend of `radius` m into the line of the next side, back
          along it until its tools are behind where the grass begins there, forwards
  lanes   inside the headland, along z, the last one against the far edge (it overlaps the one before more: the mower
          mows it with part of its width). It leaves out every other lane, or as many as it needs to turn round forwards
          (the user, 2026-12-18): 1, 3, 5 ... to the other side, then ... 6, 4, 2 back
  turn    out of a lane onto the headland and into the next one: a bend, straight on, a bend; are the lanes closer than
          twice the radius (only from one series to the next), the straight piece backwards
The tools are down along a pass only, from where the mower stands before the grass to where all of them are past its end.

Mow.shape(vehicle) -> M: of the mower (sim.Vehicles.mower: tools, outline, minTurningRadius)
  M = { width (m its tools mow together), endOver (m beyond the end of the grass its reference point goes until every tool
  is there), startBefore (m before the grass begins it stands at most, so that no tool is past it; < 0: so far on it),
  reach (m from the reference point to the furthest corner of its outline), radius (m, of its bends), tightest (m, the
  tightest bend it is given: between two lanes closer than twice its radius) }
Mow.plan(block, vehicle, q) -> plan, or nil, why ("tooSmall")
  q = { overlap (m; DEFAULTS), from = { x, z } (where it stands: it begins at the nearer of two corners) }
  plan = { width, step (m from one lane to the next), rounds, headland (m), inner (the block inside the headland),
           passes, start = { x, z, yaw } (where it begins: before the first pass),
           sections = { { reverse, points = { { x, z } }, work (its tools are down), goesOn, pass (the one it mows, or
           comes to) } } (drive.Course's),
           turnSpeed (m/s it drives at most where it does not mow) }
]]
local Mow = {}
Mow.DEFAULTS = {
    overlap = 0.2,          -- m two strips overlap (the user: at most 0.3)
    radius = 6.5,           -- m of its bends at least (work.Approach's)
    wider = 1.5,            -- m wider than its tightest bend (0.5: out of a turn it swung past the lane and left grass)
    margin = 0.5,           -- m more headland than its turn needs
    step = 0.5,             -- m between the points of a bend
    past = 0.5,             -- m its tools go on past the end of the grass, and begin before it (it drives that exactly)
    edgeOver = 0.6,         -- m its outermost round mows beyond the edge of the grass, all round: where the grass ends is
                            -- known to half a metre (work.FieldShape.look)
    settle = 4,             -- m straight on a lane's line after a turn before a tool meets the grass (the steering lags)
    turnSpeed = 1.8,        -- m/s at most where it does not mow (6.5 km/h): faster, it swings out of its bend past the
                            -- lane, and leaves grass standing by the next one (2.5 m/s: 4 m^2 on 600 x 200 m, 2: none)
}

local sin, cos, pi, max, min, ceil, sqrt = math.sin, math.cos, math.pi, math.max, math.min, math.ceil, math.sqrt

function Mow.shape(v)
    local D = Mow.DEFAULTS
    local front, back, left, right = -math.huge, math.huge, -math.huge, math.huge
    local endOver, startBefore = 0, -math.huge
    for _, t in ipairs(v.tools) do
        local aside = t.aside or 0
        front, back = max(front, t.ahead), min(back, t.ahead - t.depth)
        left, right = max(left, aside + t.width / 2), min(right, aside - t.width / 2)
        endOver = max(endOver, -t.ahead)
        startBefore = max(startBefore, t.ahead - t.depth)
    end
    local reach = 0
    for _, b in ipairs(v:outline()) do
        for _, a in ipairs({ b.front, -b.rear }) do
            for _, s in ipairs({ b.width / 2, -b.width / 2 }) do
                -- (the box's corner, from the vehicle's reference point)
                local dx, dz = b.x - v.x, b.z - v.z
                local fx, fz = sin(b.yaw), cos(b.yaw)
                local cx, cz = dx + fx * a + fz * s, dz + fz * a - fx * s
                reach = max(reach, sqrt(cx * cx + cz * cz))
            end
        end
    end
    return { width = left - right, endOver = endOver + D.past, startBefore = startBefore + D.past, front = front, reach = reach,
             radius = max(D.radius, v.minTurningRadius + D.wider), tightest = max(D.radius, v.minTurningRadius + 0.5) }
end

---------------------------------------------------------------------------------------------------------------------
-- the way, drawn as a pen goes

local Pen = {}
Pen.__index = Pen

local function pen(x, z, yaw) return setmetatable({ x = x, z = z, yaw = yaw, sections = {} }, Pen) end

--- a point onto the way; a new section where it changes direction or begins or ends to mow
function Pen:put(reverse, work)
    local last = self.sections[#self.sections]
    if not last or last.reverse ~= reverse or last.work ~= work then
        if last and last.reverse == reverse then last.goesOn = true end
        local first = last and last.points[#last.points] or { x = self.x, z = self.z }
        last = { reverse = reverse, work = work, pass = self.pass, points = { { x = first.x, z = first.z } } }
        self.sections[#self.sections + 1] = last
    end
    local p = last.points[#last.points]
    if (p.x - self.x) ^ 2 + (p.z - self.z) ^ 2 > 1e-6 then last.points[#last.points + 1] = { x = self.x, z = self.z } end
end

--- d m straight on (d < 0: backwards)
function Pen:line(d, work)
    if math.abs(d) < 1e-6 then return end
    self:put(d < 0, work)
    local n = max(1, ceil(math.abs(d) / Mow.DEFAULTS.step))
    for _ = 1, n do
        self.x, self.z = self.x + sin(self.yaw) * d / n, self.z + cos(self.yaw) * d / n
        self:put(d < 0, work)
    end
end

--- forwards a quarter of a turn of radius r, to the right (side = -1) or the left (1)
function Pen:bend(r, side)
    self:put(false, false)
    local k, n = side / r, ceil(r * pi / 2 / Mow.DEFAULTS.step)
    local ds = r * pi / 2 / n
    for _ = 1, n do
        local y0, y1 = self.yaw, self.yaw + k * ds
        self.x = self.x + (cos(y0) - cos(y1)) / k
        self.z = self.z + (sin(y1) - sin(y0)) / k
        self.yaw = y1
        self:put(false, false)
    end
end

--- where it is along a line (x, z, yaw) and to its left
local function along(x, z, yaw, px, pz)
    local dx, dz = px - x, pz - z
    return dx * sin(yaw) + dz * cos(yaw), dx * cos(yaw) - dz * sin(yaw)
end

local function at(x, z, yaw, a, s) return x + sin(yaw) * a + cos(yaw) * s, z + cos(yaw) * a - sin(yaw) * s end

--- the pen on a pass's line at `a` m along it
local function onto(P, p, a)
    P.x, P.z = at(p.x, p.z, p.yaw, a, 0)
    P.yaw = p.yaw
end

--- along pass p to `to` m (mowing: its tools down)
local function mow(P, p, to)
    local a = along(p.x, p.z, p.yaw, P.x, P.z)
    P:line(to - a, true)
end

--- from where it stands on pass a's line (heading along it) onto pass b's (a turn to the right: b.yaw = a.yaw - 90 degrees),
--- standing before b's grass so far that its tools are behind it
local function corner(P, M, a, b)
    -- b's line, seen along a; how far along a the bend must begin
    local line = along(a.x, a.z, a.yaw, b.x, b.z)
    local here = along(a.x, a.z, a.yaw, P.x, P.z)
    P:line(line - M.radius - here, false)
    P:bend(M.radius, -1)
    P.yaw = b.yaw
    local now = along(b.x, b.z, b.yaw, P.x, P.z)
    P:line(-M.startBefore - now, false)
end

--- out of lane a onto the headland and into lane b (beside it, the other way round)
local function turn(P, M, a, b, level)
    local here = along(a.x, a.z, a.yaw, P.x, P.z)
    local _, aside = along(a.x, a.z, a.yaw, b.x, b.z)
    local side = aside < 0 and -1 or 1
    -- (a bend as wide as it can be; closer lanes than that in a tighter one, as long as it gets round it: forwards only)
    local r = math.abs(aside) >= 2 * M.tightest and min(M.radius, math.abs(aside) / 2) or M.radius
    P:line(a.length + level - here, false)
    P:bend(r, side)
    P:line(math.abs(aside) - 2 * r, false)
    P:bend(r, side)
    P.yaw = b.yaw
end

---------------------------------------------------------------------------------------------------------------------

--- the four sides of a rectangle, clockwise from the one along +z at its left edge: { x, z (where its grass begins on its
--- line), yaw, extent (m from corner to corner) }
local function sides(r, w)
    return {
        { x = r.x1 - w / 2, z = r.z0, yaw = 0, extent = r.z1 - r.z0 },
        { x = r.x1, z = r.z1 - w / 2, yaw = -pi / 2, extent = r.x1 - r.x0 },
        { x = r.x0 + w / 2, z = r.z1, yaw = pi, extent = r.z1 - r.z0 },
        { x = r.x0, z = r.z0 + w / 2, yaw = pi / 2, extent = r.x1 - r.x0 },
    }
end

local function shrunk(b, d) return { x0 = b.x0 + d, x1 = b.x1 - d, z0 = b.z0 + d, z1 = b.z1 - d } end

function Mow.plan(block, vehicle, q)
    q = q or {}
    local D, M = Mow.DEFAULTS, Mow.shape(vehicle)
    block = shrunk(block, -D.edgeOver)
    local w = M.width
    local step = w - (q.overlap or D.overlap)
    -- the headland: as wide as its turn out of a lane needs, its outline's furthest corner beyond the bend
    local level = max(M.endOver, M.startBefore, D.settle + M.front, 0)
    local rounds = max(1, ceil((level + M.radius + M.reach + D.margin) / step))
    local inner = shrunk(block, rounds * step)
    if inner.x1 - inner.x0 < w or inner.z1 - inner.z0 < 2 * w then return nil, "tooSmall" end
    -- where it begins: the corner of the side along +z or of the one along -z, the nearer one
    local first = 1
    if q.from then
        local s = sides(block, w)
        local d1 = (q.from.x - s[1].x) ^ 2 + (q.from.z - s[1].z) ^ 2
        local d3 = (q.from.x - s[3].x) ^ 2 + (q.from.z - s[3].z) ^ 2
        if d3 < d1 then first = 3 end
    end
    local passes = {}
    for round = 1, rounds do
        local s = sides(shrunk(block, (round - 1) * step), w)
        for k = 0, 3 do
            local side = s[(first - 1 + k) % 4 + 1]
            passes[#passes + 1] = { x = side.x, z = side.z, yaw = side.yaw, length = side.extent - step, width = w, round = round }
        end
    end
    -- the lanes, from the side it began at to the other one. It leaves out as many as it needs to turn round forwards only
    -- (the user, 2026-12-18: no backing up at the end of each lane), and mows them on its way back: lanes 1, 3, 5 ... there,
    -- then ... 6, 4, 2 (skip 2); from one series to the next it turns once into the lane beside it
    local across = inner.x1 - inner.x0
    local n = max(1, ceil((across - w) / step - 1e-6) + 1)
    local skip = max(1, min(n, ceil(2 * M.tightest / step - 1e-6)))
    local order = {}
    for r = 1, skip do
        local series = {}
        for i = r, n, skip do series[#series + 1] = i end
        if r % 2 == 0 then for k = #series, 1, -1 do order[#order + 1] = series[k] end
        else for _, i in ipairs(series) do order[#order + 1] = i end end
    end
    for k, i in ipairs(order) do
        local offset = min(w / 2 + (i - 1) * step, across - w / 2)
        local up = (k % 2 == 1) == (first == 1)
        local x = first == 1 and inner.x1 - offset or inner.x0 + offset
        passes[#passes + 1] = { x = x, z = up and inner.z0 or inner.z1, yaw = up and 0 or pi, length = inner.z1 - inner.z0,
                                width = w, round = 0, lane = i }
    end
    -- the way over all of them
    local p1 = passes[1]
    local start = {}
    start.x, start.z = at(p1.x, p1.z, p1.yaw, -M.startBefore, 0)
    start.yaw = p1.yaw
    local P = pen(start.x, start.z, start.yaw)
    for i, p in ipairs(passes) do
        local nextPass = passes[i + 1]
        P.pass = i
        mow(P, p, p.length + M.endOver)
        P.pass = i + 1
        if nextPass then
            if nextPass.round > 0 or p.round > 0 then corner(P, M, p, nextPass) else turn(P, M, p, nextPass, level) end
            onto(P, nextPass, along(nextPass.x, nextPass.z, nextPass.yaw, P.x, P.z))
        end
    end
    return { width = w, step = step, rounds = rounds, headland = rounds * step, inner = inner, passes = passes, start = start,
             sections = P.sections, shape = M, turnSpeed = D.turnSpeed }
end

return Mow
