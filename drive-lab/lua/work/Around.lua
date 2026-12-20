--[[
drive-lab - work.Around (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A way round the field over the open ground round it (field.openAround: m of grass beyond its edge all round), from where a
rig stands beyond another side of the field to its place by the gate (features/crew_in_game.feature, "Round the field to
the road over open ground"). As a driver takes it: from where it stands onto a lane along the middle of the open ground
(where somebody stands in the way there: one as far out as it fits, or as far in), on that round the corners in bends it
drives steadily, and off it to its place; onto it and off it as work.Approach drives to a place nearby (a rig may back into
the gate's track there, a chopper comes straight on to its place for a while: its header stops before the maize by where it
is along its first row). The whole way is driven in thought before it is taken.
Which way round: the one it faces, unless the other one is shorter by more than turning round on the open ground (`turning`);
the other one if that is no way (beyond the side its place is by: unless it is much longer, `longer`).
It keeps `gap` to the maize, to the outer edge of the open ground (beyond it there are mostly other fields) and to everybody
else; by the gate the track beyond it is open too (there one may turn, there the one at the pipe waits).

Around.isBeyond(edge, p) -> true: p ({ x, z }) lies beyond the field's edge
Around.isAcross(edge, at, goal) -> true: `at` and `goal` lie beyond the field's edge, on no side in common
Around.walls(edge, open, gate, boxes, room) -> polygons: what lies beyond the open ground round the field, but for the gate's track
  (gate.road m out from the edge, or as far as the boxes in it reach); further out where a box lies beyond it (outlines as
  sim.Vehicles has them: where a rig stands, where its place is), so many m of `room` round it (nil: just past it)
Around.find(vehicle, make, goal, q) -> { sections } or nil, why                          in a job of team.Thinking
  q = { edge, open (m), ground (polygons it may not drive on: the walls, the maize, the others), gap }
]]
local Approach = require("work.Approach")
local Obstacles = require("world.Obstacles")
local Thinking = require("team.Thinking")

local Around = {}
Around.DEFAULTS = {
    step = 0.5,                         -- m between the lane's points
    wider = 1.15,                       -- its bends round the corners: times those of its ways to a place (work.Approach)
    onto = { 14, 22, 32, 44, 58, 75 },  -- m on along the lane from beside where it stands, where it is on it ...
    off = { 6, 14, 22, 32, 44, 58 },    -- ... and m before beside its place, where it leaves it
    turning = 40,                       -- m: turning round on the open ground counts as so much further
    longer = 100,                       -- m: beyond the side its place is by, the other way round only if it is no longer
                                        -- than that more (it does not go round the whole field to come there)
    wall = 6,                           -- m thick: what lies beyond the open ground
    beyond = 0.8,                       -- m further out than a box that lies beyond it
    straightOn = 12,                    -- m a chopper drives straight onto its place at last
    edgeGap = 0.2,                      -- m more than `gap` a lane beside an edge of the open ground keeps to it
}

local sin, cos, pi, min, max, floor = math.sin, math.cos, math.pi, math.min, math.max, math.floor

local function polygon(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end

local function corners(b)
    local s, c, h, out = sin(b.yaw), cos(b.yaw), b.width / 2, {}
    for i, q in ipairs({ { b.front, h }, { b.front, -h }, { -b.rear, -h }, { -b.rear, h } }) do
        out[i] = { x = b.x + s * q[1] + c * q[2], z = b.z + c * q[1] - s * q[2] }
    end
    return out
end

--- the sides of the field a point lies beyond
local function sides(E, p)
    return { x0 = p.x < E.x0, x1 = p.x > E.x1, z0 = p.z < E.z0, z1 = p.z > E.z1 }
end

function Around.isBeyond(E, p)
    return p.x < E.x0 or p.x > E.x1 or p.z < E.z0 or p.z > E.z1
end

function Around.isAcross(E, at, goal)
    local a, b = sides(E, at), sides(E, goal)
    local beyondA, beyondB = false, false
    for k, yes in pairs(a) do
        if yes and b[k] then return false end
        beyondA = beyondA or yes
        beyondB = beyondB or b[k]
    end
    return beyondA and beyondB
end

function Around.walls(E, open, G, boxes, room)
    local D = Around.DEFAULTS
    local T = D.wall
    local O = { x0 = E.x0 - open, x1 = E.x1 + open, z0 = E.z0 - open, z1 = E.z1 + open }
    -- (as seen from the gate: along its side, and out of the field)
    local s, c = sin(G.yaw), cos(G.yaw)
    local function along(p) return (p.x - G.x) * c - (p.z - G.z) * s end
    local function out(p) return (p.x - G.x) * s + (p.z - G.z) * c end
    local hw = (G.width or 20) / 2
    local track = G.road or 0
    for _, b in ipairs(boxes) do
        for _, p in ipairs(corners(b)) do
            if math.abs(along(p)) < hw and out(p) > 0 then
                -- (in the track: so far out it is open)
                track = max(track, out(p) + D.beyond)
            else
                local by = room and (p.x < E.x0 - open or p.x > E.x1 + open or p.z < E.z0 - open or p.z > E.z1 + open) and room or D.beyond
                O.x0, O.x1 = min(O.x0, p.x - by), max(O.x1, p.x + by)
                O.z0, O.z1 = min(O.z0, p.z - by), max(O.z1, p.z + by)
            end
        end
    end
    -- (which side the gate is in: the one it looks out of)
    local gateSide = c > 0.7 and "z1" or c < -0.7 and "z0" or s > 0 and "x1" or "x0"
    local walls = {}
    local slabs = { x0 = { O.x0 - T, O.x0, O.z0 - T, O.z1 + T }, x1 = { O.x1, O.x1 + T, O.z0 - T, O.z1 + T },
                    z0 = { O.x0, O.x1, O.z0 - T, O.z0 }, z1 = { O.x0, O.x1, O.z1, O.z1 + T } }
    for _, side in ipairs({ "x0", "x1", "z0", "z1" }) do
        local q = slabs[side]
        if side ~= gateSide then walls[#walls + 1] = polygon(q[1], q[2], q[3], q[4]) end
    end
    -- the gate's side, open for its track: as seen from the gate
    local lo, hi, n0 = math.huge, -math.huge, -math.huge
    for _, p in ipairs({ { x = O.x0, z = O.z0 }, { x = O.x1, z = O.z0 }, { x = O.x1, z = O.z1 }, { x = O.x0, z = O.z1 } }) do
        lo, hi, n0 = min(lo, along(p)), max(hi, along(p)), max(n0, out(p))
    end
    local n1 = max(n0, track)
    local function piece(a0, a1, b0, b1)
        if a1 - a0 < 0.1 or b1 - b0 < 0.1 then return end
        local p = {}
        for i, q in ipairs({ { a0, b0 }, { a1, b0 }, { a1, b1 }, { a0, b1 } }) do
            p[i] = { x = G.x + q[1] * c + q[2] * s, z = G.z - q[1] * s + q[2] * c }
        end
        walls[#walls + 1] = p
    end
    piece(lo, -hw, n0, n0 + T)
    piece(hw, hi, n0, n0 + T)
    piece(-hw - T, -hw, n0, n1 + T)
    piece(hw, hw + T, n0, n1 + T)
    piece(-hw - T, hw + T, n1, n1 + T)
    return walls
end

--- a lane d m beyond the field's edge on the open ground, driven with the field on the right (as team.Round's sides): poses
--- `step` m apart, round once
local function lane(E, d, radius, step)
    local X0, X1, Z0, Z1 = E.x0 - d, E.x1 + d, E.z0 - d, E.z1 + d
    local R = min(radius, (X1 - X0) / 2, (Z1 - Z0) / 2)
    local out = {}
    local x, z, yaw = X1, Z0 + R, 0
    local function put() out[#out + 1] = { x = x, z = z, yaw = math.atan2(sin(yaw), cos(yaw)) } end
    local function straight(length)
        if length < step / 2 then return end
        local n = math.ceil(length / step)
        for _ = 1, n do x, z = x + sin(yaw) * length / n, z + cos(yaw) * length / n; put() end
    end
    local function bend()
        -- (a quarter round, turning towards the field)
        local length = R * pi / 2
        local n = math.ceil(length / step)
        local k, ds = -1 / R, length / n
        for _ = 1, n do
            local after = yaw + k * ds
            x, z, yaw = x + (cos(yaw) - cos(after)) / k, z + (sin(after) - sin(yaw)) / k, after
            put()
        end
    end
    put()
    for _ = 1, 2 do
        straight(Z1 - Z0 - 2 * R); bend()
        straight(X1 - X0 - 2 * R); bend()
    end
    out[#out] = nil
    Thinking.spend(#out / 10)
    return out
end

--- the index of the lane's point nearest to p
local function nearest(ring, p)
    local best, near = 1, math.huge
    for i, q in ipairs(ring) do
        local d = (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2
        if d < near then best, near = i, d end
    end
    Thinking.spend(#ring / 40)
    return best
end

local function copy(sec)
    local points = {}
    for i, p in ipairs(sec.points) do points[i] = { x = p.x, z = p.z } end
    return { reverse = sec.reverse, points = points }
end

--- onto the lane, along it, off it: one way
local function joined(onto, middle, off)
    local out = {}
    for i, sec in ipairs(onto) do out[i] = copy(sec) end
    local function put(sec, p)
        local last = sec.points[#sec.points]
        if not last or (p.x - last.x) ^ 2 + (p.z - last.z) ^ 2 > 0.01 then sec.points[#sec.points + 1] = { x = p.x, z = p.z } end
    end
    local along = out[#out]
    for _, p in ipairs(middle) do put(along, p) end
    for i, sec in ipairs(off) do
        if i == 1 and not sec.reverse then
            for _, p in ipairs(sec.points) do put(along, p) end
        else
            if i == 1 then put(along, sec.points[1]) end
            out[#out + 1] = copy(sec)
        end
    end
    return out
end

--- is a chopper clear of the ground all along the lane between two of its points
local function isClear(like, ground, poses, gap)
    for i = 1, #poses, 2 do
        local p = poses[i]
        like.x, like.z, like.yaw = p.x, p.z, p.yaw
        Thinking.spend(1)
        if not ground:boxesClear(like:outline(), gap) then return false end
    end
    return true
end

--- round the field on one lane
local function round(vehicle, make, goal, q, ring, like, ground, toPlace)
    local D, gap, rig = Around.DEFAULTS, q.gap, vehicle.kind == "rig"
    local n = #ring
    local from, to = nearest(ring, vehicle), nearest(ring, goal)
    -- each way round: how far, and does it face that way
    local ways = {}
    for _, dir in ipairs({ 1, -1 }) do
        local steps = ((to - from) * dir) % n
        local faces = cos(vehicle.yaw - ring[from].yaw - (dir < 0 and pi or 0)) >= 0
        ways[#ways + 1] = { dir = dir, steps = steps, cost = steps * D.step + (faces and 0 or D.turning) }
    end
    table.sort(ways, function(a, b) return a.cost < b.cost end)
    if not Around.isAcross(q.edge, vehicle, goal) and ways[2].steps > ways[1].steps + D.longer / D.step then ways[2] = nil end
    for _, w in ipairs(ways) do
        local function at(k)
            local p = ring[(from - 1 + w.dir * k) % n + 1]
            return { x = p.x, z = p.z, yaw = w.dir > 0 and p.yaw or math.atan2(-sin(p.yaw), -cos(p.yaw)) }
        end
        -- (off the lane to its place: worked out only once there is a way onto it, the nearest first, each once: a rig's
        -- ways backwards into the gate's track are driven in thought, that is most of the work)
        local offs = {}
        local function off(b)
            if offs[b] == nil then
                local k = w.steps - floor(b / D.step)
                local L = at(k)
                local way = Approach.find(make({ x = L.x, z = L.z, yaw = L.yaw }), make, goal, q.ground, gap, toPlace)
                offs[b] = way and { k = k, sections = way.sections } or false
            end
            return offs[b]
        end
        for _, a in ipairs(D.onto) do
            local k = floor(a / D.step)
            if k >= w.steps then break end
            local onto = Approach.find(vehicle, make, at(k), q.ground, gap, { quick = true })
            if onto then
                for _, b in ipairs(D.off) do
                    local o = w.steps - floor(b / D.step) > k and off(b)
                    if o then
                        local middle = {}
                        for j = k + 1, o.k - 1 do middle[#middle + 1] = at(j) end
                        local sections = joined(onto.sections, middle, o.sections)
                        Thinking.spend(#middle / 15)
                        local ok
                        if rig then ok = Approach.drives(make, vehicle, sections, goal, q.ground, gap)
                        else ok = isClear(like, ground, middle, gap) end
                        if ok then return { sections = sections } end
                    end
                end
            end
        end
    end
    return nil
end

function Around.find(vehicle, make, goal, q)
    local D = Around.DEFAULTS
    local ground, gap = Obstacles.new(q.ground), q.gap
    -- (to its place: a rig may back into the track; a chopper ends straight on for a while: its work begins exactly there,
    -- the header stops before the maize by where it is along its first row)
    local toPlace = { quick = true, backIn = true, last = D.straightOn }
    -- (near enough for one of a driver's ways: no need to go round. From beyond another side a rig finds none, and its ways are
    -- driven in thought: dear; a chopper's are only looked at, round a corner of the field it may find one)
    if not (vehicle.kind == "rig" and Around.isAcross(q.edge, vehicle, goal)) then
        local direct = Approach.find(vehicle, make, goal, q.ground, gap, toPlace)
        if direct then return direct end
    end
    -- (along the middle of the open ground; where somebody stands in the way there, as far out as it fits, or as far in)
    local like = make({ x = vehicle.x, z = vehicle.z, yaw = vehicle.yaw })
    local half = 0
    for _, b in ipairs(like:outline()) do half = max(half, b.width / 2) end
    local lanes, room = {}, half + gap + D.edgeGap
    for _, d in ipairs({ q.open / 2, q.open - room, room }) do
        local new = d >= room - 1e-6 and d <= q.open - room + 1e-6
        for _, other in ipairs(lanes) do if math.abs(other - d) < 1 then new = false end end
        if new then lanes[#lanes + 1] = d end
    end
    for _, d in ipairs(lanes) do
        local way = round(vehicle, make, goal, q, lane(q.edge, d, Approach.radius(vehicle) * D.wider, D.step), like, ground, toPlace)
        if way then return way end
    end
    return nil, "no way round the field over the open ground"
end

return Around
