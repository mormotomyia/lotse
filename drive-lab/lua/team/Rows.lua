--[[
drive-lab - team.Rows (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The ways of a chopper and its unloaders over a field, worked out before they are driven. team.Pattern says in which
order the passes (here: rows) are cut: a spiral, a bed or rows next to each other (features/field_pattern.feature).
field as in world.CropField.

The chopper, along a row and past its end until the header is clear, then
  back the other way   a quarter turn towards the next row, straight, a quarter turn into the row (the head end of a
                       bed); rows closer together than that: a quarter turn forwards, straight back, a quarter turn
                       forwards into the row (2 x radius - distance m back)
  round a corner       straight on past it, reversing a quarter turn, forwards into the next side (chopper_corner.feature)
An unloader: beside the chopper to the end of the row, then round the turning chopper to its place beside the next row
(decided by the user 2026-12-12), forwards. Where there is not room enough for that behind the row's end, it starts to
swing out before it, the pipe still reaching the wagon. It shall get there with the wagon `arriveAhead` m ahead of where
the chopper stands before the maize, as far as the pipe reaches forwards: each metre down the row is a metre more to
turn in. Where that is too tight, a way is planned (plan.Planner: round the standing maize, not beyond the strip round
the field, reversing if need be), with one unloader only.
Two unloaders: the second one drives behind the first one, the same way round (its own bend, as wide as it needs).
Where along the rows they are when a row ends depends on how full the wagon at the pipe is then (team.Beside).

There are several ways for each turn (Rows.attempts): team.RowTeam drives them in thought and takes one.

Where the next one takes over (team.Changes; features/change_wagons.feature):
  within a row      the one at the pipe pulls out to the side by `pullOut` m more than the two need beside each other,
                    the pipe still over its wagon; the next one drives straight on, up to the pipe. Once the pipe is over
                    the next one's wagon the full one drives on, off the field.
  at a row's end    the full one drives on straight, off the field; the next one turns with the chopper.
Off the field: team.Leave, over the harvested ground round the maize to field.gate, and out onto the road.

Rows.plan(field, chopper, rigs, { fill (by unloader), tries (by turn: which of its attempts), upTo (the turn after
  which it ends; nil: all), known (a table it keeps planned ways in), changes (team.Changes),
  ahead (by turn: the full one may not turn back along the row it comes from) }) ->
  { chopper = sections, rigs = { sections, ... }, rows = { { pass (team.Pattern), course (the row for team.Beside), way,
    side, length, aside (m, > 0 left: the unloaders' lane), workFrom, workTo, standAt (along the row), rigSections (by
    unloader: its section beside this row), chopperSection, rigStart, rigEnd (along the row: where the one at the pipe
    comes in and is at its end), ground (the polygons nobody may be on in the turn after it), attempts (how many ways
    that turn has), quick (how many of them cost no planning), crew (the unloaders in it: the one at the pipe, the next
    one), after (those in the turn after it), change (team.Changes), wayOut (within the row: the full one's way for
    team.Beside, `way` is the next one's), leavesAt (where along the row the full one is when the next one has taken
    over), from (the chopper's place along the row where the change begins) } } }
    or nil, why { row, reason, change = true (no way off the field) }
field.gate = { x, z, yaw (out of the field), width (default 12) }: the middle of the gate, at the outer edge of the strip
]]
local Course = require("drive.Course")
local Planner = require("plan.Planner")
local Dubins = require("plan.Dubins")
local Beside = require("team.Beside")
local Leave = require("team.Leave")
local Pattern = require("team.Pattern")

local Rows = {}
Rows.DEFAULTS = {
    chopperRadius = 9,      -- m, as plan.Planner has it
    standBefore = 0.5,      -- m the header stands before the maize
    settle = 1.5, settleLeast = 0.5, -- m straight before that
    arriveAhead = 1,        -- m the wagon's loading point is ahead of where the pipe turns when the unloader arrives
    leadOut = 1,            -- m straight on at the end of the row before a planned way
    gap = 0.5,              -- m a planned way keeps to maize and edge
    chopperMargin = 0.8,    -- m more it keeps to the standing chopper: rule A's side margin, and it drives up to 0.5 m off its way
    beyond = 20,            -- m of standing maize beyond the last of rows next to each other
    settleRig = 8,          -- m straight before the unloader's place beside the chopper, after the bend round it
    edgeAir = 0.6,          -- m between its front, swung out in the bend, and the end of the strip round the field
    step = 0.5,             -- m between the points of the bend
    outWith = 9,            -- m of the bend the wagon's loading point may be in when the row ends ...
    fallBack = 10,          -- ... and how long before the bend it begins to fall back if it would be further
    tighter = 1,            -- times the radius of its bend
    lag = 0,                -- m the wagon has fallen back by the end of the row anyway
    earlier = 0,            -- m before the place for that it swings out
    beside = 7.5, comesIn = 30, -- m: where the second one starts beside the first one's lane, and how far on it is in it
    pullOut = 1.4,          -- m of air between the full one, pulled out, and the next one
    pullOutOver = 24,       -- m along the row it pulls out over
    change = 62,            -- m the chopper harvests from where it begins to pull out to where the pipe turns over
    runOn = 4,              -- m the full one drives straight on before its way off the field begins
    crosses = 6,            -- m past the row's end the full one may cross in front of the chopper
    laneBack = 60,          -- m back along that lane it keeps clear of it
    laneGap = 1,            -- m between the full one, pulled out, and the lane its way off the field keeps clear of
}

local sin, cos, pi, min, max = math.sin, math.cos, math.pi, math.min, math.max

--- what is tried for a turn, one after the other; quick: how many cost no planning.
--- back the other way: outside, beside the turning chopper all the way (where the rows are far enough apart); round the
--- chopper; the same with the wagon fallen back as the row ends, out of the way of a chopper that reverses; round it,
--- swinging out earlier
--- round a corner: shortest, from `from` m after the wagon is past the maize to `settleRig` m before its place; loop:
--- straight on and round to the outside onto the next side's lane
--- then planned ways: less far down the row, more room to everything
local PLANNED = { {}, { arriveAhead = -1 }, { gap = 0.8 }, { arriveAhead = -4 }, { arriveAhead = 2, gap = 0.7 },
                  { arriveAhead = -6 }, { gap = 0.3 } }
local BACK = { { round = true, outside = true }, { round = true }, { round = true, outside = true, lag = 6 },
               { round = true, lag = 6 }, { round = true, earlier = 3 }, { round = true, earlier = 6 } }
local CORNER = { { corner = "loop" }, { corner = "loop", tighter = 0.92 } }
for _, from in ipairs({ -9, -4, 0, 5, 10 }) do
    for _, settle in ipairs({ 5, 8 }) do CORNER[#CORNER + 1] = { corner = "shortest", from = from, settleRig = settle } end
end
--- round a corner from one pass to the next (or back the other way)
function Rows.isCorner(pass, nextPass) return math.cos(nextPass.yaw - pass.yaw) > -0.7 end

function Rows.attempts(corner)
    local out = {}
    for _, list in ipairs({ corner and CORNER or BACK, PLANNED }) do
        for _, t in ipairs(list) do out[#out + 1] = t end
    end
    return out, corner and #CORNER or #BACK
end

local function normalise(a)
    while a > pi do a = a - 2 * pi end
    while a <= -pi do a = a + 2 * pi end
    return a
end

local function polygon(x0, x1, z0, z1)
    return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } }
end

--- the maize of a field: { x0, x1, z0, z1 } (the first row's middle is x = 0, its beginning z = 0)
function Rows.block(field)
    local x1 = field.width / 2
    return { x0 = x1 - (field.across or field.rows * field.width), x1 = x1, z0 = 0, z1 = field.length }
end

function Rows.passes(field)
    return Pattern[field.pattern or "rows"](Rows.block(field), field.width, field.rows)
end

--- what nobody may drive over while `pass` is the next one: what stands then, and beyond the strip round the field
function Rows.ground(field, pass)
    local b, s, out = Rows.block(field), pass.standing, field.headland + field.strip
    local open = (field.pattern or "rows") == "rows"        -- (more maize beyond the last row)
    local x0, x1, z0, z1 = b.x0 - (open and Rows.DEFAULTS.beyond or out), b.x1 + out, b.z0 - out, b.z1 + out
    local all = { polygon(open and x0 or s.x0, s.x1, s.z0, s.z1), polygon(x0, x1 + 5, z1, z1 + 5),
                  polygon(x0, x1 + 5, z0 - 5, z0), polygon(x1, x1 + 5, z0, z1) }
    if not open then all[#all + 1] = polygon(x0 - 5, x0, z0, z1) end
    return all
end

--- how far an unloader on the lane beside the one at the pipe is from it, from middle to middle
function Rows.pullOut(full, nextOne)
    return (max(full.tractorWidth, full.trailerWidth) + max(nextOne.tractorWidth, nextOne.trailerWidth)) / 2 + Rows.DEFAULTS.pullOut
end

--- the chopper standing before the maize of a pass, no more margin than fits between its header and the lane beside it
local function standing(pass, chopper, at, D, air)
    local m = max(0, min(D.chopperMargin, air - D.gap - 0.05))
    local function box(a0, a1, half)
        local out = {}
        for _, c in ipairs({ { a0, -half }, { a1, -half }, { a1, half }, { a0, half } }) do
            local x, z = Pattern.at(pass, at + c[1], c[2])
            out[#out + 1] = { x = x, z = z }
        end
        return out
    end
    return box(chopper.headerAhead - m, chopper.headerAhead + chopper.headerDepth + m, chopper.headerWidth / 2 + m),
           box(-chopper.bodyRear - m, chopper.headerAhead, chopper.bodyWidth / 2 + m)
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

--- round to the lane going back `d` m further towards the turn: points (u towards the turn, v on) every step m from
--- (0, 0) on. Closer than two radii: out by an angle to the other side first. -> points, rise (how far on it comes back)
local function back(d, r, step)
    local pts = {}
    if d >= 2 * r then
        local q, s = r * pi / 2, d - 2 * r
        for on = 0, 2 * q + s, step do
            if on <= q then
                pts[#pts + 1] = { r * (1 - cos(on / r)), r * sin(on / r) }
            elseif on <= q + s then
                pts[#pts + 1] = { r + on - q, r }
            else
                local a = (on - q - s) / r
                pts[#pts + 1] = { r + s + r * sin(a), r * cos(a) }
            end
        end
        pts[#pts + 1] = { d, 0 }
        return pts, 0
    end
    local a = math.acos(d / (2 * r))
    local rise, out, round = 2 * r * sin(a), r * a, r * (pi + a)
    for on = 0, out + round, step do
        if on <= out then
            pts[#pts + 1] = { -r * (1 - cos(on / r)), r * sin(on / r) }
        else
            local t = a - (on - out) / r
            pts[#pts + 1] = { d - r - r * cos(t), rise - r * sin(t) }
        end
    end
    pts[#pts + 1] = { d, rise }
    return pts, rise
end

function Rows.plan(field, chopper, rigs, opts)
    local D = setmetatable(opts or {}, { __index = Rows.DEFAULTS })
    local R = D.chopperRadius
    local headerFront, headerBack = chopper.headerAhead + chopper.headerDepth, chopper.headerAhead
    local stand = -(headerFront + D.standBefore)        -- where the chopper stands before the maize, along the row
    local out = field.headland + field.strip            -- as far as may be driven beyond the maize
    -- how far past the row's end it turns: there it comes back in (less straight on a narrow headland: the corner of
    -- its header comes `sweep` m out beyond that)
    local sweep = math.sqrt((R + chopper.headerWidth / 2) ^ 2 + headerFront ^ 2)
    local over = -stand + max(D.settleLeast, min(D.settle, out + stand - sweep - 0.2))
    local passes = Rows.passes(field)
    local plan = { chopper = {}, rigs = {}, rows = {} }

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
        local half = max(rig.tractorWidth, rig.trailerWidth) / 2
        units[k] = { rig = rig, list = plan.rigs[k], sec = start(plan.rigs[k], false), half = half, radius = radius,
                     lateral = Beside.lateralOf(chopper, rig),
                     -- how far its front comes out beyond its way in the bend
                     swing = math.sqrt((radius + half) ^ 2 + rig.tractorFront ^ 2) - radius }
    end
    local crew = {}                     -- who is with the chopper: the one at the pipe, the next one
    for k = 1, #units do crew[k] = k end
    local lead = units[1]
    local fill = D.fill and D.fill[1] or 0
    --- along the row: where the one at the pipe is with the pipe at alongOfPipe
    local function place(alongOfPipe) return alongOfPipe + lead.rig.hitchOffset + lead.rig:loadDistance(fill) end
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

    --- an unloader's way off the field from `from` on; around more than the maize and the edge
    local function leave(u, i, from, standing, around, ahead)
        local b = Rows.block(field)
        local key = string.format("leave %s %s %d %.2f %.2f %s", u.rig.tractor, tostring(u.rig.trailer), i, from.x, from.z,
                tostring(ahead))
        local points = D.known and D.known[key]
        if points == nil then
            points = Leave.way(u.rig, { edge = { x0 = b.x0 - out, x1 = b.x1 + out, z0 = b.z0 - out, z1 = b.z1 + out },
                                        gate = field.gate, from = from, standing = standing, around = around, ahead = ahead })
                    or false
            if D.known then D.known[key] = points end
        end
        if not points then return nil, { row = i, reason = "no way off the field", change = true } end
        for _, q in ipairs(points) do add(u.sec, q.x, q.z) end
        return true
    end

    local arrived = place(stand - Beside.DEFAULTS.back)
    for i, pass in ipairs(passes) do
        local L = pass.length
        local function at(along, aside) return Pattern.at(pass, along, aside) end
        local x0, z0 = at(-20)
        local x1, z1 = at(L + 20)
        local course = Course.new({ { points = { { x = x0, z = z0 }, { x = x1, z = z1 } } } })
        local change = D.changes and D.changes[i]
        local inRow = change and change.at
        local full = change and units[change.from]
        local way, why = Beside.way(course, chopper, units[inRow and change.to or crew[1] ].rig, { side = pass.side })
        if not way then return nil, why end
        local left = pass.side == "left" and 1 or -1
        local row = { pass = pass, course = course, way = way, side = pass.side, length = L, aside = left * lead.lateral,
                      workFrom = -headerFront, workTo = L - headerBack, standAt = stand, chopperSection = #plan.chopper,
                      rigSections = {}, rigStart = arrived, crew = crew, change = change }
        plan.rows[i] = row
        -- along the row; the last one: until the header is out of the way
        add(cs, at(i == 1 and stand or stand - D.settleLeast))
        add(cs, at(L - headerBack + 0.5))
        local perMetre = pass.width * (field.expected or field.litresPerSquareMetre or 10)
        local function load(m) fill = min(1, fill + m * perMetre / lead.rig.trailerSpec.load.capacity) end
        for _, k in ipairs(crew) do
            local u = units[k]
            row.rigSections[k] = #u.list
            if i > 1 or k == 1 then
                add(u.sec, at(arrived, left * u.lateral))
            else
                -- (the second one starts on the harvested ground beside the first one's lane and comes in behind it)
                local from = u.rig.hitchOffset + u.rig.trailerSpec.pivot + u.rig.trailerRear + 0.5 - out
                for m = 0, 1, 0.05 do
                    add(u.sec, at(from + (m > 0 and 1 or 0) + m * D.comesIn,
                            left * (u.lateral + D.beside * (1 - m * m * (3 - 2 * m)))))
                end
            end
        end
        if inRow then
            -- the full one: where it is when the change begins, out to the side from there on, on beside the next one
            load(change.at - D.change)
            row.from = change.at - D.change - headerFront
            local begins = place(row.from - Beside.DEFAULTS.back)
            load(D.change)
            local over = place(change.at - headerFront - Beside.DEFAULTS.back) + D.runOn
            local aside = Rows.pullOut(full.rig, units[change.to].rig)
            local function out(along)
                local m = max(0, min(1, (along - begins) / D.pullOutOver))
                return full.lateral + aside * m * m * (3 - 2 * m)
            end
            for along = begins, over, 1 do add(full.sec, at(along, left * out(along))) end
            add(full.sec, at(over, left * (full.lateral + aside)))
            row.leavesAt = over
            row.wayOut = Beside.way(course, chopper, full.rig, { side = pass.side })
            for _, p in ipairs(row.wayOut.sections[1].points) do
                local along = Pattern.along(pass, p.x, p.z)
                p.x, p.z = at(along, left * out(along))
            end
            -- (off the field beside the lane the other two go on in)
            local edge, half = left * (full.lateral + aside - full.half - D.laneGap), chopper.headerWidth / 2
            local lane = {}
            for _, c in ipairs({ { over - D.laneBack, -left * half }, { L, -left * half }, { L, edge },
                                  { over - D.laneBack, edge } }) do
                local x, z = at(c[1], c[2])
                lane[#lane + 1] = { x = x, z = z }
            end
            local x, z = at(over, left * (full.lateral + aside))
            if not D.upTo or i <= D.upTo then
                local ok
                ok, why = leave(full, i, { x = x, z = z, yaw = pass.yaw }, pass.standing, { lane }, D.ahead and D.ahead[i])
                if not ok then return nil, why end
            end
            crew = { change.to, crew[3] }
            lead, fill = units[change.to], D.fill and D.fill[change.to] or 0
            load(L - change.at)
        else
            load(L)
        end
        local atEnd = place(row.workTo - Beside.DEFAULTS.back)
        row.rigEnd = inRow and atEnd or max(arrived, atEnd)
        if i == #passes or i - 1 == (D.upTo or #passes) then
            add(cs, at(L + over))
            for _, k in ipairs(crew) do
                local u = units[k]
                add(u.sec, at(max(arrived + 1, atEnd + D.leadOut), left * u.lateral))
            end
            row.after = {}
            break
        end

        -- the turn, seen from the end of the maize: u m towards the next row, v m on
        local nextPass = passes[i + 1]
        local nextLeft = nextPass.side == "left" and 1 or -1
        local turned = normalise(nextPass.yaw - pass.yaw)
        local corner = Rows.isCorner(pass, nextPass)
        local bAlong, bAside = Pattern.along(pass, nextPass.x, nextPass.z)
        local t = corner and (turned > 0 and 1 or -1) or (bAside > 0 and 1 or -1)
        local uNext, vNext = t * bAside, bAlong - L      -- where the next row's maize begins
        local function to(u, v) return at(L + v, t * u) end

        -- the chopper
        if corner then
            local top = max(vNext + R, 0)
            for v = 0, top, 0.5 do add(cs, to(0, v)) end
            add(cs, to(0, top))
            cs = start(plan.chopper, true)
            for k = 0, 18 do
                local a = math.rad(5 * k)
                add(cs, to(-R * (1 - cos(a)), top - R * sin(a)))
            end
            local far = min(-R, uNext + stand - 3)
            add(cs, to(far, top - R))
            cs = start(plan.chopper, false)
            add(cs, to(far, top - R))
        else
            local zt = max(over, vNext + over)
            for k = 0, 18 do
                local a = math.rad(5 * k)
                add(cs, to(R * (1 - cos(a)), zt + R * sin(a)))
            end
            if uNext < 2 * R then
                cs = start(plan.chopper, true)
                add(cs, to(R, zt + R))
                add(cs, to(uNext - R, zt + R))
                cs = start(plan.chopper, false)
            end
            for k = 0, 18 do
                local a = math.rad(5 * k)
                add(cs, to(uNext - R + R * sin(a), zt + R * cos(a)))
            end
        end

        -- the unloaders
        local attempts, quick = Rows.attempts(corner)
        row.attempts, row.quick = #attempts, quick
        local try = attempts[D.tries and D.tries[i] or 1]
        local T = setmetatable({}, { __index = function(_, k)
            local v = try[k]
            if v == nil then return D[k] end
            return v
        end })
        row.ground = Rows.ground(field, nextPass)
        local before = inRow and 0 or arrived
        if change and not inRow then
            -- the full one drives on straight and off the field, round where the chopper drives on past the end
            local on = atEnd + D.runOn
            row.leavesAt = row.rigEnd
            local x, z = at(on, left * full.lateral)
            add(full.sec, x, z)
            local edge, half = left * (full.lateral - full.half - D.laneGap), chopper.headerWidth / 2
            local far = L + (corner and max(vNext + R, 0) or max(over, vNext + over) + R) + headerFront + 1
            -- (the other way round it may cross in front of the chopper: team.TurnOrder says who goes first)
            if D.ahead and D.ahead[i] then far = L + D.crosses end
            local lane = {}
            for _, c in ipairs({ { on - D.laneBack, -left * half }, { far, -left * half }, { far, edge },
                                  { on - D.laneBack, edge } }) do
                local px, pz = at(c[1], c[2])
                lane[#lane + 1] = { x = px, z = pz }
            end
            local ok
            ok, why = leave(full, i, { x = x, z = z, yaw = pass.yaw }, nextPass.standing, { lane },
                    D.ahead and D.ahead[i])
            if not ok then return nil, why end
            crew = { change.to, crew[3] }
            lead, fill = units[change.to], D.fill and D.fill[change.to] or 0
        end
        row.after = crew
        arrived = place(stand + T.arriveAhead)
        local aim = row.workTo - Beside.DEFAULTS.back       -- (along: where the wagon's loading point is when the row ends)
        for role, k in ipairs(crew) do
            local u = units[k]
            local lane = left * u.lateral
            if try.round or try.corner then
                local from, pts = nil, {}                   -- along the row: where its bend begins; the bend
                if try.round then
                    -- as late as there is room for, at the latest where the row's last metre is in the wagon; early
                    -- enough to be straight beside the chopper again
                    local uLane = t * lane
                    local bx, bz = Pattern.at(nextPass, 0, nextLeft * u.lateral)
                    local _, aside = Pattern.along(pass, bx, bz)
                    local bend, rise = back(t * aside - uLane, u.radius, D.step)
                    local last = L + out - rise - u.radius - u.swing - D.edgeAir
                    from = min(last, max(L + vNext - arrived + D.settleRig - rise, aim)) - T.earlier
                    if try.outside then
                        if rise > 12 then return nil, { row = i, reason = "the rows are too close together to stay outside" } end
                        from = min(last, L + max(over, vNext + over) + R + u.lateral - u.radius - rise)
                    end
                    if vNext - (from + rise - L) > arrived - 3 then
                        return nil, { row = i, reason = "not enough room for the bend" }
                    end
                    for _, q in ipairs(bend) do
                        local x, z = to(uLane + q[1], from - L + q[2])
                        pts[#pts + 1] = { x = x, z = z }
                    end
                else
                    local radius = u.radius * T.tighter
                    if try.corner == "loop" then
                        -- three quarters round to the outside, where that ends on the next row's lane
                        local ahead = Pattern.along(pass, Pattern.at(nextPass, 0, nextLeft * u.lateral))
                        from = ahead + radius
                        for on = 0, 1.5 * pi * radius, D.step do
                            local x, z = to(t * lane - radius + radius * cos(on / radius), ahead - L + radius + radius * sin(on / radius))
                            pts[#pts + 1] = { x = x, z = z }
                        end
                        local x, z = to(t * lane - radius, ahead - L)
                        pts[#pts + 1] = { x = x, z = z }
                    else
                        from = aim + T.from
                        local x, z = at(from, lane)
                        local goalX, goalZ = Pattern.at(nextPass, arrived - T.settleRig, nextLeft * u.lateral)
                        local path = Dubins.solve({ x = z, y = x, t = pass.yaw }, { x = goalZ, y = goalX, t = nextPass.yaw }, radius)
                        if not path then return nil, { row = i, reason = "no bend" } end
                        for _, q in ipairs(Dubins.sampleMany(path, D.step)) do pts[#pts + 1] = { x = q.y, z = q.x } end
                    end
                    if from < before + 1 then return nil, { row = i, reason = "the row is too short for the bend" } end
                end
                for _, q in ipairs(pts) do add(u.sec, q.x, q.z) end
                if role == 1 and (inRow or not change) then
                    -- (the row's way for team.Beside goes out with it)
                    local s, on = { 0 }, 1
                    for m = 2, #pts do
                        s[m] = s[m - 1] + math.sqrt((pts[m].x - pts[m - 1].x) ^ 2 + (pts[m].z - pts[m - 1].z) ^ 2)
                    end
                    local wp = way.sections[1].points
                    local first = Pattern.along(pass, wp[1].x, wp[1].z)
                    -- further out than the pipe reaches when the row ends: it falls back on its way out, as much as
                    -- that is too far (evenly, from a little before the bend to the end of the row)
                    local fallen = max(T.lag, aim - from - D.outWith)
                    local begins = min(from, aim - T.lag) - D.fallBack
                    local slower = (aim - begins) / (aim - fallen - begins)
                    for m = 1, #wp do
                        local along = first + way.rigS[m] - way.rigS[1]
                        local into = along - from
                        if into > 0 then
                            while on < #pts - 1 and s[on + 1] < into do on = on + 1 end
                            local f = min(1, (into - s[on]) / max(1e-9, s[on + 1] - s[on]))
                            wp[m] = { x = pts[on].x + (pts[on + 1].x - pts[on].x) * f, z = pts[on].z + (pts[on + 1].z - pts[on].z) * f }
                        end
                        if fallen > 0 and along > begins then way.chopS[m] = way.chopS[m] + (along - begins) * (slower - 1) end
                    end
                    row.rigEnd = max(row.rigStart, row.rigEnd - fallen)
                end
            else
                -- (planned ways may reverse: not with another one behind)
                if #crew > 1 then return nil, { row = i, reason = "no way round the chopper for two" } end
                local off = max(before + 1, atEnd + D.leadOut)
                local x, z = at(off, lane)
                add(u.sec, x, z)
                local gx, gz = Pattern.at(nextPass, arrived, nextLeft * u.lateral)
                -- (round a corner the chopper stands where the unloader comes from: there only the order keeps them apart)
                local obstacles = corner and {} or { standing(nextPass, chopper, stand, T, u.lateral - chopper.headerWidth / 2 - u.half) }
                for _, p in ipairs(row.ground) do obstacles[#obstacles + 1] = p end
                local ok
                ok, why = drive(u, i, { x = x, z = z, yaw = pass.yaw }, { x = gx, z = gz, yaw = nextPass.yaw }, obstacles, T.gap)
                if not ok then return nil, why end
            end
        end
    end
    clean(plan.chopper)
    for _, list in ipairs(plan.rigs) do clean(list) end
    return plan
end

return Rows
