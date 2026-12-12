--[[
drive-lab - team.Rows (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The ways of a chopper and its unloader up and down rows side by side (features/row_end.feature), worked out before
they are driven; with two unloaders they take turns row by row (features/two_unloaders.feature). field as in world.CropField: the rows begin along +z, each next one lies towards -x, +x is harvested.

The chopper: along the row, past its end until the header is clear, then a turn in three moves: a quarter turn towards
the next row forwards, straight back, a quarter turn forwards into the row (2 x radius - width m back: no deeper into
the headland than one radius and the header).
The unloader: beside the chopper to the end of the row, then a planned way (plan.Planner: round the standing maize, on
the headland and the strip, not beyond) to its place beside the next row, on the chopper's other side. It shall get
there with the wagon `arriveAhead` m ahead of where the chopper stands before the maize, as far as the pipe reaches
forwards: each metre down the row is a metre more to turn in.
Where along the rows it is when a row ends depends on how full the wagon is then (team.Beside).
Two unloaders: the one that comes out of a row turns round away from the next row, drives back along the rows over the
harvested ground and to its place for the row after the next. That place is on the headland, as far out as need be,
across the rows and facing the side they go on to: the chopper turns between it and the maize; then one bend, forwards,
and it is beside the chopper. The chopper never has to drive round it, nor it behind the chopper.

Rows.plan(field, chopper, rigs, { fill (by unloader), tries (by turn: which of ATTEMPTS), known (a table it keeps ways
  found in) }) ->
  { chopper = sections, rigs = { sections, ... }, rows = { { course (the row for team.Beside), way, side, along, workTo,
    standAt, rig (which unloader), rigSection (its section beside this row), chopperSection; with two unloaders also
    waitSection, wait (the pose of its place before this row), leave (the pose on its way back where it is out of the
    way) } } } or nil, why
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
    settleRig = 11,         -- m straight before the unloader's place beside the chopper (plan.Planner: at least)
    waitAir = 1.5,          -- m between the waiting unloader and the chopper's turn
    waitBack = 3,           -- m straight on from its place before the bend
    edgeAir = 0.6,          -- m to the end of the strip round the field, with its front swung out at the start of a bend
    turnIn = 16,            -- m before the other end: from there the planned way to its place
    trailerOff = math.rad(10), -- two unloaders: the trailer need not be quite straight yet when one gets to its place
                            -- (it goes on from there) ...
    besideOff = math.rad(15), -- ... nor beside the chopper: it trails on the side away from the chopper
    backFrom = 26,          -- m before the end of the rows: the turn away is over there, the way back is straight
}

--- what is tried for a turn, one after the other: (two unloaders) the next one waits further back from the chopper's
--- turn; less far down the row, more room to everything
Rows.ATTEMPTS = { {}, { waitBack = 7 }, { arriveAhead = -1 }, { gap = 0.8 }, { arriveAhead = -4 }, { arriveAhead = 2, gap = 0.7 },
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

--- the place of a vehicle standing at pose: its outline `by` m larger, as obstacles
local function standing(v, pose, by)
    local s, c = math.sin(pose.yaw), math.cos(pose.yaw)
    local w = math.max(v.tractorWidth, v.trailerWidth) / 2 + by
    local rear = v.hitchOffset + v.trailerSpec.pivot + v.trailerRear
    local out = {}
    for _, p in ipairs({ { v.tractorFront + by, w }, { v.tractorFront + by, -w }, { -rear - by, -w }, { -rear - by, w } }) do
        out[#out + 1] = { x = pose.x + s * p[1] + c * p[2], z = pose.z + c * p[1] - s * p[2] }
    end
    return out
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
    local W, L, R, n = field.width, field.length, D.chopperRadius, #rigs
    assert(n <= 2, "rows: one unloader or two")
    local headerFront, headerBack = chopper.headerAhead + chopper.headerDepth, chopper.headerAhead
    local stand = -(headerFront + D.standBefore)        -- where the chopper stands before the maize, along the row
    local over = -stand + D.settle                      -- how far past the row's end it turns: there it comes back in
    local edge = W / 2 + field.headland + field.strip   -- as far as may be driven, to the harvested side ...
    local out = field.headland + field.strip            -- ... and beyond the rows' ends
    local plan = { chopper = {}, rigs = {}, rows = {} }
    -- how far out beyond that the corner of its header comes as it turns
    local sweep = math.sqrt((R + chopper.headerWidth / 2) ^ 2 + headerFront ^ 2)

    local function start(list, reverse)
        local s = { reverse = reverse, points = {} }
        list[#list + 1] = s
        return s
    end
    local function add(sec, x, z) sec.points[#sec.points + 1] = { x = x, z = z } end
    local cs = start(plan.chopper, false)
    local units = {}                    -- each unloader: what it is, its way so far, how full it is
    for k, rig in ipairs(rigs) do
        plan.rigs[k] = {}
        units[k] = { rig = rig, list = plan.rigs[k], sec = start(plan.rigs[k], false),
                     fill = D.fill and D.fill[k] or 0, width = math.max(rig.tractorWidth, rig.trailerWidth),
                     radius = Planner.limits({ tractor = rig.tractor, trailer = rig.trailer }).rigRadius,
                     lateral = Beside.lateralOf(chopper, rig) }
        local u = units[k]
        -- how close to the edge it may drive: its front swings out at the start of a bend
        local side = u.radius + u.width / 2
        u.toEdge = math.sqrt(side * side + rig.tractorFront * rig.tractorFront) - u.radius + D.edgeAir
    end
    local function unitOf(i) return units[(i - 1) % n + 1] end
    local function place(u, alongOfPipe) return alongOfPipe + u.rig.hitchOffset + u.rig:loadDistance(u.fill) end
    --- how turn i is tried
    local function attempt(i)
        local try = D.tries and D.tries[i] or 1
        return setmetatable({}, { __index = function(_, k)
            local v = Rows.ATTEMPTS[try][k]
            if v == nil then return D[k] end
            return v
        end })
    end
    --- z of a place `along` row i
    local function zOf(i, along) return i % 2 == 1 and along or L - along end
    --- an unloader's planned way on, added to its course
    local function drive(u, i, from, to, obstacles, gap, trailerOff)
        local key = string.format("%s %s %.2f %.2f %.2f > %.2f %.2f %.2f, %d %.2f", u.rig.tractor, tostring(u.rig.trailer),
                from.x, from.z, from.yaw, to.x, to.z, to.yaw, i, gap)
        local p = D.known and D.known[key] or Planner.plan({ vehicle = "rig", tractor = u.rig.tractor, trailer = u.rig.trailer,
                                                             start = from, goal = to, obstacles = obstacles, gap = gap,
                                                             goalArticulation = n > 1 and trailerOff or nil })
        if D.known then D.known[key] = p end
        if not p.sections then return nil, { row = i, reason = p.reason } end
        for k, sec in ipairs(p.sections) do
            if k > 1 or sec.reverse ~= u.sec.reverse then u.sec = start(u.list, sec.reverse) end
            for _, q in ipairs(sec.points) do add(u.sec, q.x, q.z) end
        end
        if u.sec.reverse then u.sec = start(u.list, false) end
        return true
    end
    --- two unloaders: where the next one waits while the chopper comes to the end of row i
    local function waitingPlace(i, u)
        local T = attempt(i)
        local lane = -i * W + u.lateral
        local far = math.max(-place(u, stand + T.arriveAhead) + D.settleRig + u.radius,
                over + sweep + D.waitAir + u.width / 2)
        far = math.min(far, out - u.toEdge)
        -- (the wagon's end inside the field too, beside the first rows)
        local rear = u.rig.hitchOffset + u.rig.trailerSpec.pivot + u.rig.trailerRear
        return { x = math.min(lane + u.radius + T.waitBack, edge - rear - 1.3), z = zOf(i, L + far), yaw = -math.pi / 2 }
    end

    for i = 1, field.rows do
        local up = i % 2 == 1
        local x, d = -(i - 1) * W, up and 1 or -1
        local yaw = up and 0 or math.pi
        local function zAt(along) return zOf(i, along) end
        local side = up and "left" or "right"           -- (+x, the harvested side)
        local u = unitOf(i)
        local course = Course.new({ { points = { { x = x, z = zAt(-20) }, { x = x, z = zAt(L + 20) } } } })
        local way, why = Beside.way(course, chopper, u.rig, { side = side })
        if not way then return nil, why end
        local row = { course = course, way = way, side = side, x = x, dir = d, along = function(z) return up and z or L - z end,
                      workFrom = -headerFront, workTo = L - headerBack, standAt = stand, rig = (i - 1) % n + 1,
                      chopperSection = #plan.chopper, rigSection = #u.list, wait = u.wait, waitSection = u.waitSection }
        plan.rows[i] = row
        -- along the row; the last one: until the header is out of the way
        add(cs, x, zAt(i == 1 and stand or -over))
        add(cs, x, zAt(L + over))
        local rx = x + way.lateral
        if i == 1 then u.arrived = place(u, stand - Beside.DEFAULTS.back) end
        row.rigStart = u.arrived
        add(u.sec, rx, zAt(u.arrived))
        u.fill = math.min(1, u.fill + W * L * (field.litresPerSquareMetre or 10) / u.rig.trailerSpec.load.capacity)
        local atEnd = place(u, row.workTo - Beside.DEFAULTS.back)
        row.rigEnd = math.max(u.arrived, atEnd)
        local leave = math.max(u.arrived + 1, atEnd + D.leadOut)
        add(u.sec, rx, zAt(leave))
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

        -- beside the next row: the same unloader or the other one, from where it is
        local T, back = attempt(i), up and math.pi or 0
        local coming = unitOf(i + 1)
        local from = { x = rx, z = zAt(leave), yaw = yaw }
        if n > 1 then
            if not coming.wait then       -- (its first row: there it starts)
                coming.wait, coming.waitSection = waitingPlace(i, coming), #coming.list
                add(coming.sec, coming.wait.x + 1, coming.wait.z)       -- (so it starts facing the way it stands)
                add(coming.sec, coming.wait.x, coming.wait.z)
            end
            from = coming.wait
        end
        coming.arrived = place(coming, stand + T.arriveAhead)
        local obstacles = Rows.obstacles(field, i + 1, T, chopper, zAt(L - stand), -d,
                coming.lateral - chopper.headerWidth / 2 - coming.width / 2)
        local ok
        ok, why = drive(coming, i, from, { x = x - W + coming.lateral, z = zOf(i + 1, coming.arrived), yaw = back }, obstacles, T.gap,
                D.besideOff)
        if not ok then return nil, why end

        -- the one that leaves: round, back along the rows and to its place for the row after the next
        if n > 1 then
            local again = i + 2 <= field.rows
            local wait = again and waitingPlace(i + 1, u) or nil
            local bx = rx + 2 * u.radius
            if wait then bx = math.max(bx, wait.x + u.radius + D.settleRig + 2) end
            bx = math.min(bx, edge - u.toEdge)
            row.leave = { x = bx, z = zAt(L - D.backFrom), yaw = back }
            local o = { standing(coming.rig, coming.wait, D.chopperMargin) }
            local ground = Rows.obstacles(field, i + 1, T, chopper, 0, 1)
            for k = 3, #ground do o[#o + 1] = ground[k] end
            ok, why = drive(u, i, { x = rx, z = zAt(leave), yaw = yaw }, row.leave, o, T.gap, D.trailerOff)
            if not ok then return nil, why end
            if again then
                local turnIn = { x = bx, z = zAt(D.turnIn), yaw = back }
                for along = L - D.backFrom, D.turnIn, -2 do add(u.sec, bx, zAt(along)) end
                add(u.sec, turnIn.x, turnIn.z)
                table.remove(o, 1)
                ok, why = drive(u, i + 1, turnIn, wait, o, T.gap, D.trailerOff)
                if not ok then return nil, why end
            end
            u.wait, u.waitSection = wait, #u.list
        end
    end
    clean(plan.chopper)
    for _, list in ipairs(plan.rigs) do clean(list) end
    return plan
end

return Rows
