--[[
drive-lab - team.Rows (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The ways of a chopper and its unloader up and down rows side by side (features/row_end.feature), worked out before
they are driven. field as in world.CropField: the rows begin along +z, each next one lies towards -x, +x is harvested.

The chopper: along the row, past its end until the header is clear, then a turn in three moves: a quarter turn towards
the next row forwards, straight back, a quarter turn forwards into the row (2 x radius - width m back: no deeper into
the headland than one radius and the header).
The unloader: beside the chopper to the end of the row, then a planned way (plan.Planner: round the standing maize, on
the headland and the strip, not beyond) to its place beside the next row, on the chopper's other side. It shall get
there with the wagon `arriveAhead` m ahead of where the chopper stands before the maize, as far as the pipe reaches
forwards: each metre down the row is a metre more to turn in.
Where along the rows it is when a row ends depends on how full the wagon is then (team.Beside).

Rows.plan(field, chopper, rig, { fill, tries (by turn: which of ATTEMPTS), known (a table it keeps ways found in) }) ->
  { chopper = sections, rig = sections, rows = { { course (the row for team.Beside), way, side, along, workTo,
    standAt, rigSection (the unloader's section beside this row), chopperSection } } } or nil, why
]]
local Course = require("drive.Course")
local Planner = require("plan.Planner")
local Beside = require("team.Beside")

local Rows = {}
Rows.DEFAULTS = {
    chopperRadius = 9,      -- m, as plan.Planner has it
    standBefore = 0.5,      -- m the header stands before the maize
    settle = 1.5,           -- m straight before that
    arriveAhead = 1,        -- m the wagon's loading point is ahead of where the pipe turns when the unloader arrives
    leadOut = 1,            -- m straight on at the end of the row before the unloader turns
    gap = 0.5,              -- m the unloader keeps to maize and edge
    chopperMargin = 0.8,    -- m more it keeps to the standing chopper: rule A's side margin, and it drives up to 0.5 m off its way
    beyond = 20,            -- m of standing maize beyond the last row the planner knows of
}

--- what is tried for a turn, one after the other: less far down the row, more room to everything
Rows.ATTEMPTS = { {}, { arriveAhead = -1 }, { gap = 0.8 }, { arriveAhead = -4 }, { arriveAhead = 2, gap = 0.7 },
                  { arriveAhead = -6 }, { gap = 0.3 } }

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

function Rows.plan(field, chopper, rig, opts)
    local D = setmetatable(opts or {}, { __index = Rows.DEFAULTS })
    local W, L, R = field.width, field.length, D.chopperRadius
    local headerFront, headerBack = chopper.headerAhead + chopper.headerDepth, chopper.headerAhead
    local stand = -(headerFront + D.standBefore)        -- where the chopper stands before the maize, along the row
    local over = -stand + D.settle                      -- how far past the row's end it turns: there it comes back in
    local capacity = rig.trailerSpec.load.capacity
    local fill = D.fill or 0
    local plan = { chopper = {}, rig = {}, rows = {}, capacity = capacity }

    local cs, rs                                        -- the sections being made
    local function start(list, reverse)
        local s = { reverse = reverse, points = {} }
        list[#list + 1] = s
        return s
    end
    cs, rs = start(plan.chopper, false), start(plan.rig, false)
    local function add(sec, x, z) sec.points[#sec.points + 1] = { x = x, z = z } end

    local arrived                                       -- along the row: where the unloader comes into it
    for i = 1, field.rows do
        local up = i % 2 == 1
        local x, d = -(i - 1) * W, up and 1 or -1
        local yaw = up and 0 or math.pi
        local function zAt(along) return up and along or L - along end
        local side = up and "left" or "right"           -- (+x, the harvested side)
        local course = Course.new({ { points = { { x = x, z = zAt(-20) }, { x = x, z = zAt(L + 20) } } } })
        local way, why = Beside.way(course, chopper, rig, { side = side })
        if not way then return nil, why end
        local row = { course = course, way = way, side = side, x = x, dir = d, along = function(z) return up and z or L - z end,
                      workFrom = -headerFront, workTo = L - headerBack, standAt = stand,
                      chopperSection = #plan.chopper, rigSection = #plan.rig }
        plan.rows[i] = row
        -- along the row; the last one: until the header is out of the way
        add(cs, x, zAt(i == 1 and stand or -over))
        add(cs, x, zAt(L + over))
        local rx = x + way.lateral
        local function place(alongOfPipe, f) return alongOfPipe + rig.hitchOffset + rig:loadDistance(f) end
        if i == 1 then arrived = place(stand - Beside.DEFAULTS.back, fill) end
        row.rigStart = arrived
        add(rs, rx, zAt(arrived))
        fill = math.min(1, fill + W * L * (field.litresPerSquareMetre or 10) / capacity)
        row.rigEnd = math.max(arrived, place(row.workTo - Beside.DEFAULTS.back, fill))
        local leave = math.max(arrived + 1, place(row.workTo - Beside.DEFAULTS.back, fill) + D.leadOut)
        add(rs, rx, zAt(leave))
        if i == field.rows then break end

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

        -- the unloader's way round
        local nextUp = not up
        local try = D.tries and D.tries[i] or 1
        local T = setmetatable({}, { __index = function(_, k)
            local v = Rows.ATTEMPTS[try][k]
            if v == nil then return D[k] end
            return v
        end })
        arrived = place(stand + T.arriveAhead, fill)
        local goalZ = nextUp and arrived or L - arrived
        local key = string.format("%d %d %.2f", i, try, leave)
        local p = D.known and D.known[key] or Planner.plan({ vehicle = "rig", tractor = rig.tractor, trailer = rig.trailer,
                                 start = { x = rx, z = zAt(leave), yaw = yaw },
                                 goal = { x = rx - W, z = goalZ, yaw = nextUp and 0 or math.pi },
                                 obstacles = Rows.obstacles(field, i + 1, T, chopper, zAt(L - stand), -d, way.lateral
                                         - chopper.headerWidth / 2 - math.max(rig.tractorWidth, rig.trailerWidth) / 2), gap = T.gap })
        if D.known then D.known[key] = p end
        if not p.sections then return nil, { row = i, reason = p.reason } end
        for k, sec in ipairs(p.sections) do
            if not (k == 1 and not sec.reverse) then rs = start(plan.rig, sec.reverse) end
            for _, q in ipairs(sec.points) do add(rs, q.x, q.z) end
        end
        if rs.reverse then rs = start(plan.rig, false) end
    end
    -- (a point twice, where two pieces meet: once)
    for _, list in ipairs({ plan.chopper, plan.rig }) do
        for _, sec in ipairs(list) do
            local pts = {}
            for _, q in ipairs(sec.points) do
                local l = pts[#pts]
                if not l or (l.x - q.x) ^ 2 + (l.z - q.z) ^ 2 > 1e-4 then pts[#pts + 1] = q end
            end
            sec.points = pts
        end
    end
    return plan
end

return Rows
