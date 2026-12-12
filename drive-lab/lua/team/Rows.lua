--[[
drive-lab - team.Rows (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The ways of a chopper and its unloaders up and down rows side by side (features/row_end.feature), worked out before
they are driven. field as in world.CropField: the rows begin along +z, each next one lies towards -x, +x is harvested.

The chopper: along the row, past its end until the header is clear, then a turn in three moves: a quarter turn towards
the next row forwards, straight back, a quarter turn forwards into the row (2 x radius - width m back: no deeper into
the headland than one radius and the header).
An unloader: beside the chopper to the end of the row, then round the turning chopper to the other side of it
(decided by the user 2026-12-12), forwards: it swings out to the harvested side and comes round in one wide bend onto
the lane beside the next row. Where the headland is not deep enough for that behind the row's end, it starts to swing
out before it, the pipe still reaching the wagon. It shall get there with the wagon `arriveAhead` m ahead of where the
chopper stands before the maize, as far as the pipe reaches forwards: each metre down the row is a metre more to turn
in. Where that way is too tight, one is planned (plan.Planner: round the standing maize, on the headland and the strip,
not beyond, reversing if need be).
Two unloaders: the second one drives behind the first one, the same way round (its own bend, as wide as it needs).
Where along the rows they are when a row ends depends on how full the wagon at the pipe is then (team.Beside).

Rows.plan(field, chopper, rigs, { fill (by unloader), tries (by turn: which of ATTEMPTS), known (a table it keeps ways
  found in) }) ->
  { chopper = sections, rigs = { sections, ... }, rows = { { course (the row for team.Beside), way, side, along, workTo,
    standAt, rigSections (by unloader: its section beside this row), chopperSection, rigStart, rigEnd (along the row:
    where the one at the pipe comes in and is at its end), ground (the polygons nobody may be on in the turn after it) }
  } } or nil, why
]]
local Course = require("drive.Course")
local Planner = require("plan.Planner")
local Beside = require("team.Beside")

local Rows = {}
Rows.DEFAULTS = {
    chopperRadius = 9,      -- m, as plan.Planner has it
    standBefore = 0.5,      -- m the header stands before the maize
    settle = 1.5, settleLeast = 0.5, -- m straight before that
    arriveAhead = 1,        -- m the wagon's loading point is ahead of where the pipe turns when the unloader arrives
    leadOut = 1,            -- m straight on at the end of the row before the unloader turns
    gap = 0.5,              -- m the unloader keeps to maize and edge
    chopperMargin = 0.8,    -- m more it keeps to the standing chopper: rule A's side margin, and it drives up to 0.5 m off its way
    beyond = 20,            -- m of standing maize beyond the last row the planner knows of
    settleRig = 8,          -- m straight before the unloader's place beside the chopper, after the bend round it
    edgeAir = 0.6,          -- m between its front, swung out in the bend, and the end of the strip round the field
    step = 0.5,             -- m between the points of the bend
    outWith = 9,            -- m of the bend the wagon's loading point may be in when the row ends ...
    fallBack = 10,          -- ... and how long before the bend it begins to fall back if it would be further
    earlier = 0,            -- m before the place for that it swings out
    beside = 7.5, comesIn = 30, -- m: where the second one starts beside the first one's lane, and how far on it is in it
    behind = 30,            -- m before the first one's end the second one's way ends
}

--- what is tried for a turn, one after the other: round the chopper forwards, the same swinging out earlier; then a
--- planned way: less far down the row, more room to everything
Rows.ATTEMPTS = { { round = true }, { round = true, earlier = 3 }, { round = true, earlier = 6 }, {}, { arriveAhead = -1 },
                  { gap = 0.8 }, { arriveAhead = -4 }, { arriveAhead = 2, gap = 0.7 }, { arriveAhead = -6 }, { gap = 0.3 } }

local function polygon(x0, x1, z0, z1)
    return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } }
end

--- what the unloader must not drive over while row `next` is the next one to harvest
--- (the chopper stands before the next row by then: round that too, zChopper, going dir along z)
function Rows.obstacles(field, next, D, chopper, zChopper, dir, air)
    local W, L, out = field.width, field.length, field.headland + field.strip
    local edge, far, right = W / 2 - (next - 1) * W, W / 2 - field.rows * W - (D or Rows.DEFAULTS).beyond, W / 2 + out
    local xc, m = -(next - 1) * W, D.chopperMargin
    -- (no more than fits between its header and the unloader's own lane beside it, `air` m)
    if air then m = math.max(0, math.min(m, air - D.gap - 0.05)) end
    local hw, bw = chopper.headerWidth / 2 + m, chopper.bodyWidth / 2 + m
    return { polygon(xc - hw, xc + hw, zChopper + dir * (chopper.headerAhead - m),
                     zChopper + dir * (chopper.headerAhead + chopper.headerDepth + m)),
             polygon(xc - bw, xc + bw, zChopper - dir * (chopper.bodyRear + m), zChopper + dir * chopper.headerAhead),
             polygon(far, edge, 0, L), polygon(far, right + 5, L + out, L + out + 5),
             polygon(far, right + 5, -out - 5, -out), polygon(right, right + 5, -out, L + out) }
end

--- the bend round the chopper: from (x, along) straight on, out by the angle a towards +x, then round to the left
--- until it goes straight back on the lane at xNext; f(m along it) -> x, along. rise: how far it goes beyond `along`
--- until it is on that lane
local function bend(x, along, xNext, r)
    local a = math.acos(math.max(-1, math.min(1, (x - xNext) / (2 * r))))
    local out, round = r * a, r * (math.pi + a)
    local cx, cz = x + r * (1 - 2 * math.cos(a)), along + 2 * r * math.sin(a)       -- the middle of the wide bend
    return function(s)
        if s <= 0 then return x, along + s end
        if s <= out then return x + r * (1 - math.cos(s / r)), along + r * math.sin(s / r) end
        if s <= out + round then
            local t = a - (s - out) / r             -- the way it faces, from straight on towards +x
            return cx + r * math.cos(t), cz - r * math.sin(t)
        end
        return xNext, cz - (s - out - round)
    end, cz - along, out + round
end

--- every point twice in a row (where two pieces meet) once
local function clean(sections)
    for _, sec in ipairs(sections) do
        local pts = {}
        for _, q in ipairs(sec.points) do
            local l = pts[#pts]
            if not l or (l.x - q.x) ^ 2 + (l.z - q.z) ^ 2 > 1e-4 then pts[#pts + 1] = q end
        end
        sec.points = pts
    end
end

function Rows.plan(field, chopper, rigs, opts)
    local D = setmetatable(opts or {}, { __index = Rows.DEFAULTS })
    local W, L, R = field.width, field.length, D.chopperRadius
    local headerFront, headerBack = chopper.headerAhead + chopper.headerDepth, chopper.headerAhead
    local stand = -(headerFront + D.standBefore)        -- where the chopper stands before the maize, along the row
    local out = field.headland + field.strip            -- as far as may be driven beyond the rows' ends
    -- how far past the row's end it turns: there it comes back in (less straight on a narrow headland: the corner of
    -- its header comes `sweep` m out beyond that)
    local sweep = math.sqrt((R + chopper.headerWidth / 2) ^ 2 + headerFront ^ 2)
    local over = -stand + math.max(D.settleLeast, math.min(D.settle, out + stand - sweep - 0.2))
    local plan = { chopper = {}, rigs = {}, rows = {}, length = L }

    local function start(list, reverse)
        local s = { reverse = reverse, points = {} }
        list[#list + 1] = s
        return s
    end
    local function add(sec, x, z) sec.points[#sec.points + 1] = { x = x, z = z } end
    local cs = start(plan.chopper, false)
    local units = {}                    -- each unloader: what it is, its way so far; the first one is at the pipe
    for k, rig in ipairs(rigs) do
        plan.rigs[k] = {}
        local radius = Planner.limits({ tractor = rig.tractor, trailer = rig.trailer }).rigRadius
        local half = math.max(rig.tractorWidth, rig.trailerWidth) / 2
        units[k] = { rig = rig, list = plan.rigs[k], sec = start(plan.rigs[k], false), half = half, radius = radius,
                     lateral = Beside.lateralOf(chopper, rig),
                     -- how far its front comes out beyond its way in the bend
                     swing = math.sqrt((radius + half) ^ 2 + rig.tractorFront ^ 2) - radius }
    end
    local lead = units[1]
    local fill = D.fill and D.fill[1] or 0
    --- along the row: where the one at the pipe is with the pipe at alongOfPipe
    local function place(alongOfPipe) return alongOfPipe + lead.rig.hitchOffset + lead.rig:loadDistance(fill) end
    --- z of a place `along` row i
    local function zOf(i, along) return i % 2 == 1 and along or L - along end
    --- an unloader's planned way on, added to its course
    local function drive(u, i, from, to, obstacles, gap)
        local key = string.format("%s %s %.2f %.2f %.2f > %.2f %.2f %.2f, %d %.2f", u.rig.tractor, tostring(u.rig.trailer),
                from.x, from.z, from.yaw, to.x, to.z, to.yaw, i, gap)
        local p = D.known and D.known[key] or Planner.plan({ vehicle = "rig", tractor = u.rig.tractor, trailer = u.rig.trailer,
                                                             start = from, goal = to, obstacles = obstacles, gap = gap })
        if D.known then D.known[key] = p end
        if not p.sections then return nil, { row = i, reason = p.reason } end
        for k, sec in ipairs(p.sections) do
            if k > 1 or sec.reverse ~= u.sec.reverse then u.sec = start(u.list, sec.reverse) end
            for _, q in ipairs(sec.points) do add(u.sec, q.x, q.z) end
        end
        if u.sec.reverse then u.sec = start(u.list, false) end
        return true
    end

    local arrived = place(stand - Beside.DEFAULTS.back)
    for i = 1, field.rows do
        local up = i % 2 == 1
        local x, d = -(i - 1) * W, up and 1 or -1
        local function zAt(along) return zOf(i, along) end
        local course = Course.new({ { points = { { x = x, z = zAt(-20) }, { x = x, z = zAt(L + 20) } } } })
        local side = up and "left" or "right"           -- (+x, the harvested side)
        local way, why = Beside.way(course, chopper, lead.rig, { side = side })
        if not way then return nil, why end
        local row = { course = course, way = way, side = side, x = x, dir = d, along = function(z) return up and z or L - z end,
                      workFrom = -headerFront, workTo = L - headerBack, standAt = stand, chopperSection = #plan.chopper,
                      rigSections = {}, rigStart = arrived }
        plan.rows[i] = row
        -- along the row; the last one: until the header is out of the way
        add(cs, x, zAt(i == 1 and stand or -over))
        add(cs, x, zAt(L + over))
        fill = math.min(1, fill + W * L * (field.litresPerSquareMetre or 10) / lead.rig.trailerSpec.load.capacity)
        local atEnd = place(row.workTo - Beside.DEFAULTS.back)
        row.rigEnd = math.max(arrived, atEnd)
        for k, u in ipairs(units) do
            row.rigSections[k] = #u.list
            if i > 1 or k == 1 then
                add(u.sec, x + u.lateral, zAt(arrived))
            else
                -- (the second one starts on the harvested ground beside the first one's lane and comes in behind it)
                local rear = u.rig.hitchOffset + u.rig.trailerSpec.pivot + u.rig.trailerRear
                local from = rear + 0.5 - out
                for m = 0, 1, 0.05 do
                    add(u.sec, x + u.lateral + D.beside * (1 - m * m * (3 - 2 * m)), zAt(from + 1 + m * D.comesIn))
                end
                u.sec.points[1].z = zAt(from)
            end
        end
        if i == field.rows then
            for k, u in ipairs(units) do
                add(u.sec, x + u.lateral, zAt(math.max(arrived + 1, atEnd + D.leadOut) - (k - 1) * D.behind))
            end
            break
        end

        -- the chopper's turn: to the next row (towards -x)
        local zt = L + over
        for k = 1, 18 do
            local a = math.rad(5 * k)
            add(cs, x - R * (1 - math.cos(a)), zAt(zt + R * math.sin(a)))
        end
        cs = start(plan.chopper, true)
        add(cs, x - R, zAt(zt + R))
        add(cs, x - W + R, zAt(zt + R))
        cs = start(plan.chopper, false)
        for k = 0, 17 do
            local a = math.rad(5 * k)
            add(cs, x - W + R - R * math.sin(a), zAt(zt + R * math.cos(a)))
        end

        -- the unloaders' way to the other side of it
        local try = D.tries and D.tries[i] or 1
        local T = setmetatable({}, { __index = function(_, k)
            local v = Rows.ATTEMPTS[try][k]
            if v == nil then return D[k] end
            return v
        end })
        arrived = place(stand + T.arriveAhead)
        local obstacles = Rows.obstacles(field, i + 1, T, chopper, zAt(L - stand), -d,
                lead.lateral - chopper.headerWidth / 2 - lead.half)
        row.ground = {}
        for k = 3, #obstacles do row.ground[#row.ground + 1] = obstacles[k] end
        for k, u in ipairs(units) do
            local lane, next = x + u.lateral, x - W + u.lateral
            if T.round then
                -- as late as the headland allows, at the latest where the row's last metre is in the wagon; early enough
                -- to be straight beside the chopper again
                local _, rise, length = bend(lane, 0, next, u.radius)
                local last = L + out - rise - u.radius - u.swing - D.edgeAir
                local from = math.min(last, math.max(L - rise - arrived + D.settleRig,
                        row.workTo - Beside.DEFAULTS.back)) - T.earlier
                if L - from - rise > arrived - 3 then return nil, { row = i, reason = "the headland is not deep enough for the bend" } end
                local f = bend(lane, from, next, u.radius)
                for s = 0, length + D.step, D.step do
                    local px, pa = f(s)
                    add(u.sec, px, zAt(pa))
                end
                if k == 1 then
                    -- (the row's way for team.Beside goes out with it)
                    local pts = way.sections[1].points
                    for m = 1, #pts do
                        local on = way.rigS[m] - way.rigS[1] + row.along(pts[1].z) - from
                        if on > 0 then
                            local px, pa = f(on)
                            pts[m] = { x = px, z = zAt(pa) }
                        end
                    end
                    -- further out than the pipe reaches when the row ends: it falls back on its way out, as much as
                    -- that is too far (evenly, from a little before the bend to the end of the row)
                    local aim = row.workTo - Beside.DEFAULTS.back       -- (where the wagon's loading point is then)
                    local back = math.max(0, aim - from - D.outWith)
                    if back > 0 then
                        local begins = from - D.fallBack
                        local slower = (aim - begins) / (aim - back - begins)
                        for m = 1, #pts do
                            local on = way.rigS[m] - way.rigS[1] + row.along(pts[1].z) - begins
                            if on > 0 then way.chopS[m] = way.chopS[m] + on * (slower - 1) end
                        end
                        row.rigEnd = math.max(row.rigStart, row.rigEnd - back)
                    end
                end
            else
                -- (planned ways may reverse: not with another one behind)
                if #units > 1 then return nil, { row = i, reason = "no way round the chopper for two" } end
                local leave = math.max(row.rigStart + 1, atEnd + D.leadOut)
                add(u.sec, lane, zAt(leave))
                local ok
                ok, why = drive(u, i, { x = lane, z = zAt(leave), yaw = up and 0 or math.pi },
                        { x = next, z = zOf(i + 1, arrived), yaw = up and math.pi or 0 }, obstacles, T.gap)
                if not ok then return nil, why end
            end
        end
    end
    clean(plan.chopper)
    for _, list in ipairs(plan.rigs) do clean(list) end
    return plan
end

return Rows
