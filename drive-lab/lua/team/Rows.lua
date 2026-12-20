--[[
drive-lab - team.Rows (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The ways of a chopper and its unloaders over a field. team.Pattern says in which order the passes (here: rows) are cut:
a spiral, a bed or rows next to each other (features/field_pattern.feature). field as in world.CropField.

The chopper's way is known for the whole field from the start (Rows.new). Along a row and past its end until the header
is clear, then
  back the other way   a quarter turn towards the next row, straight, a quarter turn into the row (the head end of a
                       bed); rows closer together than that: a quarter turn forwards, straight back, a quarter turn
                       forwards into the row (2 x radius - distance m back)
  round a corner       straight on past it, reversing a quarter turn, forwards into the next side (chopper_corner.feature)

The unloaders' ways grow row by row (features/silo_trips.feature): when the chopper comes into a row, that row and the
turn after it are worked out from how full the wagons really are and who is there (Rows:turn). What lies ahead on the
row can be worked out again as long as nobody has begun the turn.
An unloader: beside the chopper to the end of the row, then round the turning chopper to its place beside the next row
(decided by the user 2026-12-12), forwards. Where there is not room enough for that behind the row's end, it starts to
swing out before it, the pipe still reaching the wagon. It shall get there with the wagon `arriveAhead` m ahead of where
the chopper stands before the maize, as far as the pipe reaches forwards: each metre down the row is a metre more to
turn in. Where that is too tight, a way is planned (plan.Planner: round the standing maize, not beyond the strip round
the field, reversing if need be), with one unloader only.
Two unloaders: the second one drives behind the first one, the same way round (its own bend, as wide as it needs).
Where along the rows they are when a row ends depends on how full the wagon at the pipe is then (team.Beside).

A field split into beds (Rows.beds; features/opening_cut.feature): each chopper has its own, field.block, with what stands
next to it, field.others(); field.beside = polygons: a full one leaves the field clear of them if it can (work.FieldShape). pass.strip: how wide the harvested strip beside a pass is (no more than `narrow`: no room to
pull out there); pass.opens: none at all. There the unloaders drive behind the chopper, each on its own side of the lane
(row.slots), and a full one follows to the end.

The headland first (field.outer: all of the maize, field.rounds: rounds of it, team.Headland; features/headland.feature):
pass.opens in its first round, there they drive behind the chopper too, a full one follows round to the gate. Where a row
begins in a bend through the maize (pass.through; team.Corner) the unloaders go round on the outside and nobody crosses
another's way: one way, no order. The chopper stands at row.standAt, backed up, until the one at the pipe is in its place.

There are several ways for each turn (Rows.attempts): team.RowTeam drives them in thought and takes one.

Where the next one takes over (team.Changes; features/change_wagons.feature):
  within a row      the one at the pipe pulls out to the side by `pullOut` m more than the two need beside each other,
                    the pipe still over its wagon; the next one drives straight on, up to the pipe. Once the pipe is over
                    the next one's wagon the full one drives on, off the field.
  at a row's end    the full one drives on straight, off the field; the next one turns with the chopper.
Off the field, to the yard and back: team.Round, over the harvested ground round the maize and through field.gate = { x,
z, yaw (out of the field), width }: the middle of the gate, at the outer edge of the strip.

rows[i] = { pass (team.Pattern), course (the row for team.Beside), side, left (1 / -1), length, workFrom, workTo, standAt
  (along the row), chopperSection, corner, ground (the polygons nobody may be on in the turn after it), and for the
  unloaders: crew (the one at the pipe, the next one, as they come into it), rigStart (along the row: where the one at
  the pipe comes in), rigSections, enters, lanes (by unloader: its section beside this row, where it comes onto
  its lane, how far to the left that is), bends (by unloader: the one through the maize it came in by, team.Corner);
  after Rows:turn: after (the crew of the turn after it), way (team.Beside's, of the one at the pipe at its end), rigEnd,
  change (team.Changes), wayOut (within the row: the full one's way), from (the chopper's place along the row where the
  change begins), leavesAt, bendFrom }
]]
local Course = require("drive.Course")
local Planner = require("plan.Planner")
local Dubins = require("plan.Dubins")
local Beside = require("team.Beside")
local Behind = require("team.Behind")
local Round = require("team.Round")
local Pattern = require("team.Pattern")
local Corner = require("team.Corner")
local Thinking = require("team.Thinking")

local Rows = {}
Rows.__index = Rows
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
    waitsBeside = 5.5, waitsIn = 26,        -- m ... where one that comes back waits for the crew to come by;
    waitsStraight = 12,     -- before that straight: its wagon stands straight behind it, clear of the lane
    sharedBy = 37,          -- m harvested between two beds: from then on one may wait in there
    waitsOn = 4,            -- first straight on: the others go by clear of the room it needs ahead of it
    pullOut = 1.4,          -- m of air between the full one, pulled out, and the next one
    pullOutOver = 24,       -- m along the row it pulls out over
    change = 62,            -- m the chopper harvests from where it begins to pull out to where the pipe turns over
    runOn = 4,              -- m the full one drives straight on before its way off the field begins
    crosses = 6,            -- m past the row's end the full one may cross in front of the chopper
    settleOut = 18,         -- m it drives on out there before it turns off (pulled out at once, full)
    byTheGate = 200,        -- m of its way to the yard at most if it turns off by the gate there (past it: once more round the field)
    crewsRoom = 8,          -- m beside the maize, for the crew and whoever passes it
    settleRound = 6,        -- m ... where it has to go round a corner of the headland
    runOut = 10,            -- m past the end of a row an unloader's way goes until the turn after it is planned
    laneBack = 60,          -- m back along that lane it keeps clear of it
    laneGap = 1,            -- m between the full one, pulled out, and the lane its way off the field keeps clear of
    slotAir = 0.4, slotMost = 2.2, -- m between an unloader in the lane between two beds and the maize; from the middle, at most
    stopsRound = 48,        -- ... and on the headland's first round: from there it can still change to the other side of the lane
    stopsBefore = 22,       -- m before the end of the row one that is on its way alone stops at the latest
    parks = 45,             -- m back into its bed a chopper reverses when that is done
    clearAhead = 5,         -- m ... until then it stands at the end of the bed: so far ahead of its header nobody drives (rule A)
    oneWay = { 4.5, 5.2, 3.8 },                     -- team.Round's, on the first rounds of the headland
    sideMargin = 0.3,       -- m it keeps to the standing chopper on its way off from behind it (and team.Round's clear: rule A at the side)
    roadAside = 2,          -- m beside the middle of the open ground round the field its way along it may be too (Rows:outward) ...
    outwardOn = { 24, 34 }, -- ... and m further on than where it sets off it is on that way
    exitsTried = 6,         -- by a road of the network: so many of the nearest places to leave over the edge are tried
    pastPlace = 12, turnsRound = 60,    -- m beyond where a way back comes onto the lane ahead of the crew it keeps off that
                                        -- lane, and so far
    clearOfHeader = 1,      -- m its front stays behind the chopper's header, standing beside it in a corner through the maize
    with = { 10, 12, 14 }, against = { 3, 4.5 },    -- team.Round's, with several crews: two can always pass each other
    toMiddle = 24,          -- m before its end in which a full one comes to the middle of that lane
    opensIn = 5,            -- m straight before that lane, after the bend into it
    throughRadius = 8.2,    -- m, the chopper's bend through the maize (wider: its header leaves a piece standing outside) ...
    short = 0.1, ontoLine = 8, -- ... it ends so far short of its line (the steering lags: it comes out beyond), and m until it is on it
    cutsOn = 0.2,           -- m the header goes on past the edge of the field before the chopper backs up, ...
    cutsOver = 0.65,        -- ... further in past the end of the maize: what the bend on the round before has left there
    pastHeader = 0.6,      -- m more than half the header and half itself an unloader is beside a chopper that backs up (rule A: 0.5)
    toEdge = 0.4,           -- m of the grass that has to be left beside it
    toGrass = 35,           -- m an unloader takes to come out onto the grass before a corner of the first round, at least ...
    steeper = 5.5,          -- ... or so many times as far as it goes to the side
    inReach = 0.8,          -- m of the pipe's reach kept in hand while the chopper backs up
    wider = 1.05,           -- times the rig's tightest bend: round such a corner
    fallsOver = 24,         -- m of the chopper's before the end of the row it falls back over
    entersAt = 0,           -- m: they come in so far beside the middle of the gate, to where the chopper drives on
    outerRadius = 15,       -- m
    tighterBends = { 1, 0.95, 0.9 },    -- times its bend round a corner through the maize, where there is no room for that
    roomAhead = 6.2,        -- m from its front to the chopper's header, standing or nearly: rule A
    stopsWithin = 0.3,      -- m past the end of its work the chopper stops
    besideThem = 40,        -- m on from where a full one is out beside the others its wagon may cut in over their lane: it is ahead of them
    behindIt = 7,           -- m from its front to a chopper's rear an unloader is out on the grass where it goes past it
    pastFull = 12,          -- m from where a full one stands in their lane to where the next one changes to the other side before it
    ontoTrack = 4,              -- m of the gate's straight track beyond the open ground: there a way over the edge comes onto it
    toSide = 22,            -- m to change from one side of the lane to the other on the headland's first round
    straightOn = 8,         -- m it drives straight on out there, at least
    ontoGrass = 75, slotShort = 2.5, -- m: is the first row shorter, the one at the pipe drives so far beside the chopper's way there
    twoLanes = 80,          -- m of the first row, at least, for them to drive beside each other there
    startBehind = 2,        -- m more than its place the one at the pipe sets off behind the chopper: rule A's gap, standing
    startGap = 24,          -- m from one to the next that set off by the gate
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
local THROUGH = { { through = true } }
--- round a corner from one pass to the next (or back the other way)
function Rows.isCorner(pass, nextPass) return math.cos(nextPass.yaw - pass.yaw) > -0.7 end

--- through: the next row begins in a bend through the maize
function Rows.attempts(corner, through)
    if through then return THROUGH, 1 end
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
    if field.block then return field.block end
    local x1 = field.width / 2
    return { x0 = x1 - (field.across or field.rows * field.width), x1 = x1, z0 = 0, z1 = field.length }
end

function Rows.passes(field)
    if field.outer then
        local passes = Pattern.headland(field.outer, field.width, { rounds = field.rounds, gate = field.gate, radius = Rows.DEFAULTS.throughRadius,
                over = Rows.DEFAULTS.ontoLine, front = field.front, pattern = field.pattern, passes = field.rows })
        for i, p in ipairs(passes) do
            p.number = i
            p.strip = p.opens and 0 or p.round <= field.rounds and (p.round - 1) * field.width + field.strip or math.huge
        end
        return passes
    end
    local passes = Pattern[field.pattern or "rows"](Rows.block(field), field.width, field.rows)
    for i, p in ipairs(passes) do
        -- (a bed: up its left side, down its right one; what stands next to it is cut by its chopper in turn with this one:
        -- the left side is opened by this one, the right one by the other)
        local ring, up = math.ceil(i / 2), i % 2 == 1
        local next2 = field.next and (up and field.next.left or not up and field.next.right)
        local theirs = next2 == "cut" and (up and ring - 1 or ring) or 0
        p.number = i
        p.strip = next2 and (ring - 1 + theirs) * field.width or math.huge
        p.opens = p.strip < 1
    end
    return passes
end

--- the field split into beds, one per chopper: each as a field of its own (block, whole: the whole field's block, next =
--- { left, right }: is there another bed: "cut" (its chopper works too) or "stands"); others(j) (what stands in the others
--- when this one's chopper is in its j-th pass: the neighbours have done theirs up to there, team.Ends) is set by whoever knows
--- works: which beds have a chopper ({ [bed] = true }; nil: all)
function Rows.beds(field, works)
    local whole, out = Rows.block(field), {}
    assert(whole.x1 - whole.x0 <= whole.z1 - whole.z0, "beds run along the field's longer side: turn it round")
    local blocks = Pattern.beds(whole, field.beds)
    -- (from the first pass's side on: towards -x)
    table.sort(blocks, function(a, b) return a.x1 > b.x1 end)
    for b, block in ipairs(blocks) do
        local f = {}
        for k, v in pairs(field) do f[k] = v end
        local function beside(n) return blocks[n] and ((not works or works[n]) and "cut" or "stands") or nil end
        f.pattern, f.block, f.whole, f.bed = "bed", block, whole, b
        f.next = { left = beside(b - 1), right = beside(b + 1) }
        out[b] = f
    end
    return out
end

--- what stands in the other beds when this one's chopper is in its j-th pass: polygons
local function othersOf(field, j)
    local out = {}
    for _, s in ipairs(field.others and field.others(j) or {}) do out[#out + 1] = polygon(s.x0, s.x1, s.z0, s.z1) end
    return out
end

--- what of the headland's first round still stands when the chopper has cut `cut` m of row i: polygons
function Rows:uncut(i, cut)
    local out, pass, w = {}, self.passes[i], self.field.width / 2
    if not pass.round or pass.round > 1 then return out end
    for j = i, #self.passes do
        local p = self.passes[j]
        if p.round > 1 then break end
        if p.maize then
            -- (in the row it is in: what is left of it from where it has cut to)
            local cx, cz = Pattern.at(p, j == i and cut or -math.huge, 0)
            local fx, fz = math.sin(p.yaw), math.cos(p.yaw)
            for _, o in ipairs(p.others) do
                local x0, x1, z0, z1 = o.x0, o.x1, o.z0, o.z1
                if j == i and math.abs(fz) > 0.5 then
                    if fz > 0 then z0 = max(z0, cz) else z1 = min(z1, cz) end
                elseif j == i then
                    if fx > 0 then x0 = max(x0, cx) else x1 = min(x1, cx) end
                end
                if x1 > x0 and z1 > z0 then out[#out + 1] = polygon(x0, x1, z0, z1) end
            end
        else
            local x0, z0 = Pattern.at(p, j == i and min(cut or 0, p.length - 1) or 0, -w)
            local x1, z1 = Pattern.at(p, p.length, w)
            out[#out + 1] = polygon(min(x0, x1), max(x0, x1), min(z0, z1), max(z0, z1))
        end
    end
    return out
end

--- the block of maize that stands (with Rows:uncut) while the chopper is in row i: on the headland's first round they drive
--- in what it has cut of its row already
function Rows:standingIn(i, standing)
    local pass = self.passes[i]
    return pass.round == 1 and not pass.maize and self.passes[i + 1].standing or standing or pass.standing
end

--- along row i: where unloader k is at the pipe of the chopper standing there, `cut` m of it cut
function Rows:atPipe(i, k, fill, cut)
    if self.passes[i].round == 1 then return cut - self.headerFront - Behind.distance(self.vehicle, self.units[k].rig) end
    return self:place(k, fill, cut - self.headerFront)
end

--- the same, the chopper standing `along` row i, as far as it drives up to it (team.Beside's place)
function Rows:standsAtPipe(i, k, fill, along)
    if self.passes[i].round == 1 then return self:atPipe(i, k, fill, along + self.headerFront) end
    return self:place(k, fill, along - Beside.DEFAULTS.back)
end

--- the outer edge of what may be driven on
function Rows.edge(field)
    local b, out = field.whole or Rows.block(field), (field.headland or 0) + field.strip
    return { x0 = b.x0 - out, x1 = b.x1 + out, z0 = b.z0 - out, z1 = b.z1 + out }
end

--- what nobody may drive over while `pass` is the next one: what stands then, and beyond the strip round the field
function Rows.ground(field, pass)
    local b, s, out = field.whole or Rows.block(field), pass.standing, field.headland + field.strip
    local open = (field.pattern or "rows") == "rows"        -- (more maize beyond the last row)
    local x0, x1, z0, z1 = b.x0 - (open and Rows.DEFAULTS.beyond or out), b.x1 + out, b.z0 - out, b.z1 + out
    local all = { polygon(open and x0 or s.x0, s.x1, s.z0, s.z1), polygon(x0, x1 + 5, z1, z1 + 5),
                  polygon(x0, x1 + 5, z0 - 5, z0), polygon(x1, x1 + 5, z0, z1) }
    if not open then all[#all + 1] = polygon(x0 - 5, x0, z0, z1) end
    for _, o in ipairs(pass.others or {}) do all[#all + 1] = polygon(o.x0, o.x1, o.z0, o.z1) end
    for _, p in ipairs(othersOf(field, pass.number)) do all[#all + 1] = p end
    return all
end

--- how far an unloader on the lane beside the one at the pipe is from it, from middle to middle
function Rows.pullOut(full, nextOne)
    local function width(v) return max(v.tractorWidth, v.trailerWidth) end
    return (width(full) + width(nextOne or full)) / 2 + Rows.DEFAULTS.pullOut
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

--- a place along a pass in the polygon of four { along, aside }
local function area(pass, corners)
    local out = {}
    for i, c in ipairs(corners) do
        local x, z = Pattern.at(pass, c[1], c[2])
        out[i] = { x = x, z = z }
    end
    return out
end

local function newSection(list, reverse)
    local s = { reverse = reverse or false, points = {} }
    list[#list + 1] = s
    return s
end
--- a point further on (the same place twice, where two pieces meet, once)
local function add(sec, x, z)
    local l = sec.points[#sec.points]
    if not l or (l.x - x) ^ 2 + (l.z - z) ^ 2 > 1e-4 then sec.points[#sec.points + 1] = { x = x, z = z } end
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

---------------------------------------------------------------------------------------------------------------------

--- units: the unloaders' ways where several crews share them (RowTeam.newPool)
function Rows.new(field, chopper, rigs, opts, units)
    local self = setmetatable({}, Rows)
    local D = setmetatable(opts or {}, { __index = Rows.DEFAULTS })
    self.D, self.field, self.vehicle = D, field, chopper
    self.headerFront, self.headerBack = chopper.headerAhead + chopper.headerDepth, chopper.headerAhead
    self.stand = -(self.headerFront + D.standBefore)    -- where the chopper stands before the maize, along the row
    self.out = field.headland + field.strip             -- as far as may be driven beyond the maize
    -- how far past the row's end it turns: there it comes back in (less straight on a narrow headland: the corner of
    -- its header comes `sweep` m out beyond that)
    local sweep = math.sqrt((D.chopperRadius + chopper.headerWidth / 2) ^ 2 + self.headerFront ^ 2)
    self.over = -self.stand + max(D.settleLeast, min(D.settle, self.out + self.stand - sweep - 0.2))
    self.passes = Rows.passes(field)
    self.units, self.known = units or {}, {}
    for k, rig in ipairs(self.units[1] and {} or rigs) do self:addUnit(k, rig) end
    self.rows, self.chopper = {}, {}
    self:chopperWay()
    return self
end

--- the rows, and the chopper's way over all of them: it does not depend on the unloaders
function Rows:chopperWay()
    local D, R = self.D, self.D.chopperRadius
    local cs = newSection(self.chopper)
    for i, pass in ipairs(self.passes) do
        local L = pass.length
        local function at(along, aside) return Pattern.at(pass, along, aside) end
        local x0, z0 = at(-20)
        local x1, z1 = at(L + 20)
        local nextPass = self.passes[i + 1]
        local through = nextPass and nextPass.through
        local row = { number = i, pass = pass, side = pass.side, left = pass.side == "left" and 1 or -1, length = L,
                      course = Course.new({ { points = { { x = x0, z = z0 }, { x = x1, z = z1 } } } }, Thinking.SLICED),
                      workFrom = -self.headerFront, workTo = L - self.headerBack, standAt = self.stand,
                      chopperSection = #self.chopper, crew = {}, rigSections = {}, enters = {}, lanes = {},
                      slots = {}, nextSlot = 1, bends = {}, maize = pass.maize or L }
        self.rows[i] = row
        if pass.maize then
            -- (the rest of it is cut already: on to the next corner)
            row.workTo = pass.works - self.headerFront
        elseif through or pass.round and not nextPass then
            row.workTo = L - self.headerFront + (pass.round == 1 and D.cutsOn or D.cutsOver)
        end
        if pass.through then
            local C = Corner.chopper(self.field.width, D.throughRadius, pass.entry and 1 or -1,
                    pass.entry and Corner.strip(self.vehicle, D.throughRadius) or -D.short, D.ontoLine)
            row.curve, row.standAt = C, C.line
            -- (out of a row it steers for the bend's curvature where it is, not 0.5 s ahead (drive.Driver's lead): the course's
            -- curvature changes over 3 m there, slowly enough for its steering; steering ahead it came out under-turned, 0.2 m
            -- beyond its line, and its header left maize standing on the inside. Not in by the gate: there the bend's end further
            -- out (Corner.strip) is measured for how it steers ahead; where it is, the far end of its header left maize standing)
            if not pass.entry then cs.lead = 0 end
            for s = -D.settleLeast, C.length + C.over, 0.5 do add(cs, at(Corner.at(C, s))) end
            local points = {}
            for s = -20, C.length + C.over, 0.5 do
                local x, z = at(Corner.at(C, s))
                points[#points + 1] = { x = x, z = z }
            end
            points[#points + 1] = { x = x1, z = z1 }
            row.course, row.curveAt = Course.new({ { points = points } }), 20
        else
            add(cs, at(i == 1 and self.stand or self.stand - D.settleLeast))
        end
        add(cs, at(min(L, row.workTo + (row.workTo < L - self.headerBack and through and D.stopsWithin or 0.5))))
        if not nextPass and self.field.whole then
            -- (its bed is done: back into it, out of everybody's way)
            add(cs, at(L - 1))
            cs = newSection(self.chopper, true)
            add(cs, at(L - 1))
            add(cs, at(max(L - D.parks, 5)))
            break
        end
        if not nextPass then
            if not (pass.round and pass.round <= self.field.rounds) then add(cs, at(L + self.over)) end
            break
        end

        -- the turn, seen from the end of the maize: u m towards the next row, v m on
        row.corner = Rows.isCorner(pass, nextPass)
        local turned = normalise(nextPass.yaw - pass.yaw)
        local bAlong, bAside = Pattern.along(pass, nextPass.x, nextPass.z)
        local t = row.corner and (turned > 0 and 1 or -1) or (bAside > 0 and 1 or -1)
        local uNext, vNext = t * bAside, bAlong - L     -- where the next row's maize begins
        local function to(u, v) return at(L + v, t * u) end
        row.t, row.uNext, row.vNext = t, uNext, vNext
        row.ground = Rows.ground(self.field, nextPass)
        if through then
            -- (on to where its bend begins, or back to there)
            local begins = L + vNext - D.throughRadius - D.settleLeast
            local isAhead = begins > row.workTo
            if not isAhead then
                cs = newSection(self.chopper, true)
                add(cs, at(row.workTo + D.stopsWithin))
            end
            add(cs, at(begins))
            cs = newSection(self.chopper)
            row.comesOut = -self.headerFront
        elseif row.corner then
            local top = max(vNext + R, 0)
            for v = 0, top, 0.5 do add(cs, to(0, v)) end
            add(cs, to(0, top))
            cs = newSection(self.chopper, true)
            for k = 0, 18 do
                local a = math.rad(5 * k)
                add(cs, to(-R * (1 - cos(a)), top - R * sin(a)))
            end
            local far = min(-R, uNext + self.stand - 3)
            add(cs, to(far, top - R))
            cs = newSection(self.chopper)
            add(cs, to(far, top - R))
            row.comesOut = top
        else
            local zt = max(self.over, vNext + self.over)
            for k = 0, 18 do
                local a = math.rad(5 * k)
                add(cs, to(R * (1 - cos(a)), zt + R * sin(a)))
            end
            if uNext < 2 * R then
                cs = newSection(self.chopper, true)
                add(cs, to(R, zt + R))
                add(cs, to(uNext - R, zt + R))
                cs = newSection(self.chopper)
            end
            for k = 0, 18 do
                local a = math.rad(5 * k)
                add(cs, to(uNext - R + R * sin(a), zt + R * cos(a)))
            end
            row.comesOut = zt + R
        end
    end
end

--- along a row: where unloader k is, its wagon so full, with its loading point at `along`
function Rows:place(k, fill, along)
    local rig = self.units[k].rig
    return along + rig.hitchOffset + rig:loadDistance(fill)
end

--- how far to the left of the middle of row i unloader k drives beside it, or behind the chopper
function Rows:laneOf(i, k)
    local row, u, D = self.rows[i], self.units[k], self.D
    if not row.pass.opens then return row.left * u.lateral end
    return (row.slots[k] or row.nextSlot) * min(D.slotMost, self.vehicle.headerWidth / 2 - u.half - D.slotAir)
end

--- is there no room beside row i for unloader k to pull out with another one at the pipe
function Rows:isNarrow(i, k)
    local u = self.units[k]
    return self.rows[i].pass.strip < u.lateral - self.vehicle.headerWidth / 2 + u.half + Rows.pullOut(u.rig) + 0.3
end

--- does somebody but k wait beside the lane of row i for the crew to come by, further on than `along`
function Rows:isWaitedAt(i, along, k)
    for n, u in pairs(self.units) do
        if n ~= k and u.spot and not u.spot.ends and u.toRow == i and self.rows[i].enters[n] and u.field == self.field
                and self.rows[i].enters[n] > along then return true end
    end
    return false
end

--- may unloader k wait beside its lane there for the crew to come by
function Rows:canWait(i, k)
    local u = self.units[k]
    -- (in the strip between two beds the neighbours come by too; on the first rounds of the headland full ones have to get past)
    return (self.rows[i].pass.strip > self.D.sharedBy or not self.field.next) and not self:oneWay(i) and self.rows[i].pass.strip
            > u.lateral - self.vehicle.headerWidth / 2 + u.half + self.D.waitsBeside + 0.5
end

--- unloader k's way comes onto its lane beside row i at `along` (from there on it may be planned again)
function Rows:enter(i, k, along)
    local u, row = self.units[k], self.rows[i]
    local sec = u.list[#u.list] or newSection(u.list)
    if row.pass.opens and not row.slots[k] then row.slots[k], row.nextSlot = row.nextSlot, -row.nextSlot end
    local lane = self:laneOf(i, k)
    add(sec, Pattern.at(row.pass, along, lane))
    u.at[i] = { section = #u.list, points = #sec.points }
    row.rigSections[k], row.enters[k], row.lanes[k] = #u.list, along, lane
end

--- section s of a way ends after its point `points`. A new one takes its place: points are only ever added to a section,
--- so a draft (Rows:draft) may share them, and one with as many points as before is still the same (team.RowTeam's courses)
local function shortened(list, s, points)
    local sec = { reverse = list[s].reverse, points = {} }
    for p = 1, points do sec.points[p] = list[s].points[p] end
    list[s] = sec
    return sec
end

--- its way ends there again
function Rows:backTo(i, k)
    local u = self.units[k]
    local mark = u.at[i]
    for s = #u.list, mark.section + 1, -1 do u.list[s] = nil end
    return shortened(u.list, mark.section, mark.points)
end

--- straight on along row i, to a little past its end (until the rest is planned)
function Rows:runOut(i, k, past)
    local u, row = self.units[k], self.rows[i]
    local on = max(row.enters[k] + 1, past or row.length + self.D.runOut)
    add(u.list[#u.list], Pattern.at(row.pass, on, self:laneOf(i, k)))
    u.ends = { row = i, along = on }
end

--- unloader k's way goes on from `beside` m outside its lane at `from`, coming in over `over` m -> where it is in
function Rows:comeIn(k, row, sec, from, beside, over)
    for m = 0, 1, 0.05 do
        add(sec, Pattern.at(row.pass, from + m * over,
                row.left * (self.units[k].lateral + beside * (1 - m * m * (3 - 2 * m)))))
    end
    return from + over
end

---------------------------------------------------------------------------------------------------------------------
-- a draft: the ways are worked out on it a little each frame, while everyone drives on by what holds (team.Thinking)

local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end
local BY_UNLOADER = { "enters", "lanes", "rigSections", "slots", "bends" }      -- (of a row)

--- these rows as they are now, to be changed for the unloaders `who` in row i and the next one (nil: in none), or in
--- rows i to `last`
function Rows:draft(i, who, last)
    local d = setmetatable({ units = copy(self.units), rows = copy(self.rows), was = { units = {}, rows = {} } }, { __index = self })
    for _, k in pairs(who) do
        local u = copy(self.units[k])
        u.list, u.at = copy(u.list), copy(u.at)
        d.units[k], d.was.units[k] = u, copy(self.units[k])
    end
    for j = i or 1, i and math.min(last or i + 1, #self.rows) or 0 do
        local row, was = copy(self.rows[j]), copy(self.rows[j])
        for _, part in ipairs(BY_UNLOADER) do row[part], was[part] = copy(row[part]), copy(row[part]) end
        d.rows[j], d.was.rows[j] = row, was
    end
    return d
end

local function carry(to, from, was, but)
    for key, v in pairs(from) do if v ~= was[key] and not (but and but[key]) then to[key] = v end end
    for key in pairs(was) do if from[key] == nil then to[key] = nil end end
end

--- what was worked out on a draft holds from now on -> true, or false: somebody else has changed the same since
function Rows:take(d)
    for j, was in pairs(d.was.rows) do
        if self.rows[j].nextSlot ~= was.nextSlot and d.rows[j].nextSlot ~= was.nextSlot then return false end
    end
    local parts = {}
    for _, part in ipairs(BY_UNLOADER) do parts[part] = true end
    for j, was in pairs(d.was.rows) do
        carry(self.rows[j], d.rows[j], was, parts)
        for part in pairs(parts) do carry(self.rows[j][part], d.rows[j][part], was[part]) end
    end
    for k, was in pairs(d.was.units) do carry(self.units[k], d.units[k], was) end
    return true
end

--- row i until it is worked out: the crew straight on along it
function Rows:straight(i, lead, second)
    local row = self.rows[i]
    row.after = { lead, second }
    if not row.pass.opens then row.way = self:wayBeside(i, lead) end
end

---------------------------------------------------------------------------------------------------------------------
-- the headland: corners through the maize (team.Corner)

--- how far to the left of the chopper's way unloader k drives on the grass, where the chopper backs up past it; nil: no room
function Rows:onGrass(k)
    local u, D = self.units[k], self.D
    -- (close to the header: the rear end of its wagon swings out a little as it goes into the corner)
    local aside = self.vehicle.headerWidth / 2 + D.pastHeader + u.half
    return aside + u.half + D.toEdge <= self.field.width / 2 + self.field.strip and aside or nil
end

--- the way of unloader k beside the chopper in row i (team.Beside's): straight, or from the lane of the row before round the bend
--- it came in by. way.first: the first point's place along the row, as the way goes
function Rows:wayBeside(i, k)
    local row, rig = self.rows[i], self.units[k].rig
    if not row.curve then
        local way, why = Beside.way(row.course, self.vehicle, rig, { side = row.side })
        if way then way.first = (Pattern.along(row.pass, way.sections[1].points[1].x, way.sections[1].points[1].z)) end
        return way, why
    end
    local C, lateral = row.curve, self.units[k].lateral
    local bend = row.bends[k] or Corner.rig(C.line - lateral, lateral, max(self.units[k].radius, C.radius + lateral), C.from)
    local points, chopS, rigS, s = {}, {}, {}, 0
    local function put(along, aside)
        local x, z = Pattern.at(row.pass, along, aside)
        local l = points[#points]
        if l then
            local d = math.sqrt((l.x - x) ^ 2 + (l.z - z) ^ 2)
            if d < 1e-3 then return end
            s = s + d
        end
        points[#points + 1] = { x = x, z = z }
        chopS[#points], rigS[#points] = row.curveAt + Corner.along(C, along, aside), s
    end
    for d = 45, 0.5, -0.5 do put(bend.line, bend.begins + bend.from * d) end
    for _, p in ipairs(Corner.points(bend, 0.5)) do put(p[1], p[2]) end
    local first = bend.ends - s
    for along = bend.ends + 0.5, row.length + 34, 0.5 do put(along, bend.lane) end
    return { sections = { { reverse = false, points = points } }, lateral = lateral, side = row.side, chopS = chopS, rigS = rigS,
             first = first, round = true }
end

--- where the one at the pipe is (along row i) when the chopper is about to go into the next one, its wagon so full
function Rows:standsAt(i, k, fill)
    local D, row, u, chopper = self.D, self.rows[i], self.units[k], self.vehicle
    if self.passes[i + 1].opens then return row.workTo - Behind.distance(chopper, u.rig) end
    local from = row.length + row.vNext - D.throughRadius
    if row.pass.opens then return self:place(k, fill, from) end
    -- (it does not move while the chopper backs up: the pipe reaches it before and after)
    local B = Beside.DEFAULTS
    local reach = chopper.pipe.reach - B.reachMargin
    local back = math.sqrt(max(0, reach * reach - u.lateral * u.lateral)) - D.inReach
    local least = row.workTo + D.stopsWithin - from - back
    local most = u.lateral * math.tan(chopper.pipe.maxAngle - B.angleMargin - pi / 2) - 0.5
    if least > most then return nil, "the pipe does not reach that far while the chopper backs up" end
    -- (as far back as the pipe reaches: a full one's front is that much ahead, and the chopper's header goes to the end of the row)
    local at = from + min(most, least + 0.3)
    -- (nothing flows while the chopper backs up: the pipe may aim further forward into its wagon than its fill has it, so
    -- that it stands further back, its front `clearOfHeader` m behind the header: its way round the outside bends towards
    -- the chopper right there, rule A; else nearly full it stood level with the header)
    local front = row.workTo + chopper.headerAhead - D.clearOfHeader - u.rig.tractorFront
    if self:place(k, fill, at) <= front then return self:place(k, fill, at) end
    local lo, hi = 0, fill
    for _ = 1, 12 do
        local m = (lo + hi) / 2
        if self:place(k, m, at) <= front then lo = m else hi = m end
    end
    return self:place(k, lo, at)
end

--- unloader k's bend on the outside of the chopper's into the next row, from its line beside row i onto its lane there; stands: where it is
--- (from the next row's middle) while the chopper harvests up to the end of row i and backs up, nil: somewhere behind that
--- As little further out as it takes: its wagon clear of the chopper in the bend, the chopper's header not on its way round.
--- ahead: it goes before the chopper, round all that still stands there: where along the next row that begins
function Rows:outerBend(i, k, line, radius, stands, ahead)
    local D, row, next, u, nextPass = self.D, self.rows[i], self.rows[i + 1], self.units[k], self.passes[i + 1]
    local C, onto, base = next.curve, next.left * self.units[k].lateral, row.length + row.vNext
    for _, times in ipairs(D.tighterBends) do
        local r = radius * times
        local most = nextPass.strip - (onto - self.vehicle.headerWidth / 2) - math.sqrt((r + u.half) ^ 2 + u.rig.tractorFront ^ 2) + r - D.toEdge / 2
        local wide = Corner.wide(C, onto, { chopper = self.vehicle, pivot = u.rig.drawbarLength, half = u.half }, r)
        -- (its wagon's inner side round the corner of the maize)
        local inner = math.sqrt(max(0, r * r - u.rig.drawbarLength ^ 2)) - u.half - D.gap
        local function isPast()
            local beyond = onto + wide - r - self.field.width / 2
            return beyond >= 0 or (C.line - line + r - ahead) ^ 2 + beyond ^ 2 <= inner * inner
        end
        while ahead and wide <= most and not isPast() do wide = wide + 0.25 end
        while wide <= most do
            local bend = Corner.rig(C.line - line, onto, r, C.from, wide)
            -- (beside no row it cuts: the chopper stands before its bend already as it comes past)
            local at = row.pass.opens and C.from * (C.radius + D.settleLeast) or row.workTo + D.stopsWithin - base
            if not stands or Corner.room(C, self.vehicle, u.rig, u.half + 0.55, bend, row.pass.opens and at - 20 or stands, at)
                    > (row.pass.opens and 1000 or D.roomAhead) then return bend end
            wide = wide + 0.25
        end
    end
    return nil, "no room on the outside of the bend"
end

--- the full one round that corner too, ahead of the others, then off the field; now: along the row, where it is (nil: when the row
--- ends, its wagon so full)
function Rows:leavesRound(i, k, now, fill)
    local D, row, u, nextPass = self.D, self.rows[i], self.units[k], self.passes[i + 1]
    local sec, lane, base = u.list[#u.list], row.left * u.lateral, row.length + row.vNext
    local from, why = now, nil
    if not now then
        from, why = self:standsAt(i, k, fill)
        if not from then return nil, why end
    end
    local bend
    -- (does it go now, the row it is in stands up to its end)
    bend, why = self:outerBend(i, k, lane, u.radius * D.wider, from - base, now and -self.field.width or 0)
    if not bend then return nil, why end
    if now and base + bend.begins < now then return nil, "too near the corner for the full one" end
    if not now then self:fallsBack(i, k, from, bend, fill) end
    add(sec, Pattern.at(row.pass, base + bend.begins, lane))
    for _, p in ipairs(Corner.points(bend, D.step)) do add(sec, Pattern.at(nextPass, p[1], p[2])) end
    return self:leave(k, i + 1, bend.ends, bend.lane, now and row.pass.standing or nextPass.standing)
end

--- unloader k's way on round the corner through the maize after row i and onto its lane beside the next one. first: it is the one
--- at the pipe there; atPipe: in this row too; fill: how full it is at the end of this one; here: along row i, it is there already
--- -> true or nil, reason
function Rows:roundThrough(i, k, first, atPipe, fill, here)
    local D, row, next, u = self.D, self.rows[i], self.rows[i + 1], self.units[k]
    local pass, nextPass, C, sec = row.pass, self.passes[i + 1], next.curve, u.list[#u.list]
    local lane, half = self:laneOf(i, k), self.vehicle.headerWidth / 2
    local side = min(D.slotMost, half - u.half - D.slotAir)
    local line, why = lane, nil
    if pass.opens then
        line = (first or not nextPass.opens) and self:onGrass(k) or side
        if not line then return nil, "the strip round the field is too narrow" end
    end
    local radius, onto, bend = u.radius * D.wider, self:laneOf(i + 1, k), nil
    local shifts = nextPass.opens and onto < 0 and onto or nil
    if nextPass.opens then onto = side end
    local base = row.length + row.vNext             -- (the next row's middle, along this one)
    local stands
    if first then
        stands, why = self:standsAt(i, k, fill)
        if not stands then return nil, why end
    end
    -- (at the edge of the field as wide a bend as there is room for: the less its wagon's end swings out)
    if pass.opens then radius = max(radius, min(D.outerRadius, first and nextPass.opens and base + onto - stands - 1 or math.huge)) end
    if nextPass.opens then
        bend = Corner.rig(C.line - line, onto, radius, C.from)
    else
        bend, why = self:outerBend(i, k, line, radius, first and (atPipe or pass.opens) and stands - base)
        if not bend then return nil, why end
    end
    local begins = base + bend.begins
    stands = stands or begins
    -- (behind a chopper that goes straight on into its bend: not in its own already, its front would be in the chopper's way)
    if pass.opens and not nextPass.opens then stands = min(stands, begins) end
    local from = begins
    if math.abs(line - lane) > 0.01 then
        -- (out beside the chopper's way before it stands there)
        local to = min(stands, begins) - D.straightOn
        if not nextPass.opens then
            -- (the chopper stands before its bend already: past it only out there)
            to = min(to, base - D.throughRadius - self.vehicle.bodyRear - u.rig.tractorFront - D.behindIt)
        end
        -- (not before it is well past a full one that stands there now)
        local past = max(row.enters[k] + 1, here or 0, row.fullAt and row.fullAt + D.pastFull or 0)
        local over = min(max(D.toGrass, D.steeper * math.abs(line - lane)), to - past)
        if over < 3 * math.abs(line - lane) then return nil, "the row is too short to come out onto the grass" end
        from = to - over
        for m = 0, 1, 0.04 do add(sec, Pattern.at(pass, from + over * m, lane + (line - lane) * m * m * (3 - 2 * m))) end
    elseif from < row.enters[k] + 1 then
        return nil, "the row is too short for the bend"
    end
    for _, p in ipairs(Corner.points(bend, D.step)) do add(sec, Pattern.at(nextPass, p[1], p[2])) end
    local enters, rest = bend.ends, bend.length - (stands - begins)
    if shifts then
        for m = 0, 1, 0.04 do add(sec, Pattern.at(nextPass, bend.ends + D.toSide * m, onto + (shifts - onto) * m * m * (3 - 2 * m))) end
        local over = math.sqrt(D.toSide ^ 2 + (shifts - onto) ^ 2)
        enters, rest = bend.ends + D.toSide, rest + over
    end
    next.bends[k] = bend
    bend.stands = stands - base
    self:enter(i + 1, k, enters)
    if first then next.rigStart = enters - rest end
    if not atPipe then return true end
    row.bendFrom = from
    if not pass.opens then self:fallsBack(i, k, stands, bend, fill) end
    return true
end

--- the way of the one at the pipe beside row i (row.way, for team.Beside) goes round its bend too; by the end of the row it has
--- fallen back to where it stands then (stands, along the row)
function Rows:fallsBack(i, k, stands, bend, fill)
    local D, row, nextPass, way = self.D, self.rows[i], self.passes[i + 1], self.rows[i].way
    local begins, points = row.length + row.vNext + bend.begins, Corner.points(bend, D.step)
    local aim = row.workTo - Beside.DEFAULTS.back
    local fallen = aim - (stands - self:place(k, fill, 0))
    local falls = aim - D.fallsOver
    local slower = (D.fallsOver - fallen) / D.fallsOver
    local wp, on, s = way.sections[1].points, 1, { 0 }
    for m = 2, #points do
        s[m] = s[m - 1] + math.sqrt((points[m][1] - points[m - 1][1]) ^ 2 + (points[m][2] - points[m - 1][2]) ^ 2)
    end
    for m = 1, #wp do
        local along = way.first + way.rigS[m]
        local into = along - begins
        if into > 0 then
            while on < #points - 1 and s[on + 1] < into do on = on + 1 end
            local f = min(1, (into - s[on]) / max(1e-9, s[on + 1] - s[on]))
            local a, b = points[on], points[on + 1]
            wp[m].x, wp[m].z = Pattern.at(nextPass, a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f)
        end
        if along > falls then way.chopS[m] = way.chopS[m] + (along - falls) * (1 / slower - 1) end
    end
    row.rigEnd = max(row.enters[k], row.rigEnd - fallen)
    row.bendFrom = min(begins, falls)
end

--- (team.Corner.follow, once for each bend)
function Rows:followsIn(row, u, bend)
    if not bend.follow then bend.follow = Corner.follow(row.curve, self.vehicle, u.rig, u.half + 0.3, bend, bend.stands, Behind.DEFAULTS.gap) end
    return bend.follow
end

--- how far behind the chopper unloader k may be all through the bend into row i, in which it drives behind it (team.Corner.follow):
--- -> a function: the chopper's way since the beginning of its bend (m) -> the unloader's place, along the row as its way goes
function Rows:follows(i, k)
    local row, u = self.rows[i], self.units[k]
    local bend = row.bends[k]
    if not bend then return nil end
    local list = self:followsIn(row, u, bend)
    local from = bend.ends - bend.length - math.abs(bend.begins - bend.stands)
    return function(s)
        local n = s / Corner.STEP
        local a = math.floor(n)
        if a < 0 then return from + list[1] end
        if a + 2 > #list then return nil end
        return from + list[a + 1] + (list[a + 2] - list[a + 1]) * (n - a)
    end
end

--- where they set off: the first one at the pipe (filled to `fill`), the second one on the harvested ground beside the
--- first one's lane, coming in behind it
function Rows:setOff(lead, second, fill)
    local D, row = self.D, self.rows[1]
    if row.pass.entry then
        -- behind the chopper, in by the gate one after the other; a little on the inside of its bend: there the pipe reaches them
        row.crew = { lead, second }
        local C, gate = row.curve, self.field.gate
        local line, out = Pattern.along(row.pass, gate.x, gate.z)
        line = line + D.entersAt
        local from = max(C.radius + D.settleLeast + Behind.distance(self.vehicle, self.units[lead].rig) + D.startBehind,
                         out + (gate.road or 0))
        for n, k in ipairs(row.crew) do
            local u = self.units[k]
            u.waitsAtGate = gate.road ~= nil or nil
            -- (side by side only where the row is long enough to change lanes twice)
            row.slots[k], row.nextSlot = 1, -1
            if n == 1 and row.length < D.ontoGrass then
                -- (the next corner is so near: some of the way out onto the grass at once)
                row.slots[k] = D.slotShort / self:laneOf(1, k)
            end
            local lane = self:laneOf(1, k)
            local bend, ends = Corner.rig(line, lane, u.radius * D.wider, C.from), nil
            local sec = newSection(u.list)
            bend.stands = from
            add(sec, Pattern.at(row.pass, line, from + 1))
            add(sec, Pattern.at(row.pass, line, from))
            for _, p in ipairs(Corner.points(bend, D.step)) do add(sec, Pattern.at(row.pass, p[1], p[2])) end
            row.bends[k], ends = bend, bend.ends
            if n > 1 and row.length - bend.ends > D.twoLanes then
                for m = 0, 1, 0.04 do add(sec, Pattern.at(row.pass, ends + D.toSide * m, lane * (1 - 2 * m * m * (3 - 2 * m)))) end
                row.slots[k], ends = -1, ends + D.toSide
            end
            self:enter(1, k, ends)
            self:runOut(1, k)
            if n == 1 then row.rigStart = bend.ends - bend.length - (from - bend.begins) end
            from = from + D.startGap
        end
        return
    end
    if row.pass.opens then
        -- behind the chopper: round into the lane from the headland, one after the other
        row.crew = { lead, second }
        local back = 0
        for _, k in ipairs(row.crew) do
            local u = self.units[k]
            local R = u.radius * 1.1
            local lane = self:laneOf(1, k)
            local sec = newSection(u.list)
            add(sec, Pattern.at(row.pass, -D.opensIn - R, lane - row.left * (R + 1 + back)))
            for a = 0, 90, 3 do
                local s, c = sin(math.rad(a)), cos(math.rad(a))
                add(sec, Pattern.at(row.pass, -D.opensIn - R * c, lane - row.left * R * (1 - s)))
            end
            self:enter(1, k, 1)
            self:runOut(1, k)
            back = back + u.rig.hitchOffset + u.rig.trailerSpec.pivot + u.rig.trailerRear + u.rig.tractorFront + 8
        end
        row.rigStart = row.enters[lead]
        return
    end
    self:enter(1, lead, self:place(lead, fill, self.stand - Beside.DEFAULTS.back))
    self:runOut(1, lead)
    row.rigStart, row.crew = row.enters[lead], { lead, second }
    if not second then return end
    local u = self.units[second]
    local from = u.rig.hitchOffset + u.rig.trailerSpec.pivot + u.rig.trailerRear + 0.5 - self.out
    local sec = newSection(u.list)
    add(sec, Pattern.at(row.pass, from, row.left * (u.lateral + D.beside)))
    self:enter(1, second, self:comeIn(second, row, sec, from + 1, D.beside, D.comesIn) + 0.5)
    self:runOut(1, second)
end

--- unloader k's way goes on to the goal of a planned way
function Rows:drive(k, i, from, to, obstacles, gap)
    local u = self.units[k]
    local key = string.format("%s %s %.2f %.2f %.2f > %.2f %.2f %.2f, %d %.2f", u.rig.tractor, tostring(u.rig.trailer),
            from.x, from.z, from.yaw, to.x, to.z, to.yaw, i, gap)
    local p = self.known[key]
    if not p then
        local job = Planner.start({ vehicle = "rig", tractor = u.rig.tractor, trailer = u.rig.trailer, start = from, goal = to,
                                    obstacles = obstacles, gap = gap })
        repeat
            local done = job:step(Thinking.share())
            Thinking.spend(job.lastUnits)
        until done
        p = job.result
        self.known[key] = p
    end
    if not p.sections then return nil, p.reason end
    for s, sec in ipairs(p.sections) do
        if s > 1 or sec.reverse ~= u.list[#u.list].reverse then newSection(u.list, sec.reverse) end
        for _, q in ipairs(sec.points) do add(u.list[#u.list], q.x, q.z) end
    end
    if u.list[#u.list].reverse then newSection(u.list) end
    return true
end

--- the lanes round the field (m from its edge) while so little of the headland is cut in row i that everybody drives the same way round
function Rows:oneWay(i)
    local round = self.passes[i] and self.passes[i].round
    return round and round <= 2 and self.D.oneWay or nil
end

--- how far from the edge of the field a lane round it may be at most in row i, clear of the crew beside its maize; nil: no limit
function Rows:within(i)
    local pass = self.passes[i]
    if not pass or not pass.round or pass.round ~= 3 then return nil end
    return pass.strip - self.D.crewsRoom
end

--- the same request to team.Round, but outward over the edge of the field and on along the field road on the open ground
--- round it (field.openAround), to the gate's road beyond the gate; by a road of the network to the straight piece of track
--- beyond one of the places where a track joins the road (exit: one of field.exits, team.Trips); nil where there is no
--- open ground (or by a road, no exit given)
function Rows:outward(q, exit)
    local o, G, E = self.field.openAround, q.gate, q.edge
    if not o or G.road and not exit then return nil end
    local out = {}
    for key, v in pairs(q) do out[key] = v end
    out.edge = { x0 = E.x0 - o, x1 = E.x1 + o, z0 = E.z0 - o, z1 = E.z1 + o }
    out.gate = self:outwardGate()
    if exit then
        -- (that gate moved out onto the open ground, its straight piece the shorter)
        local X = exit.gate
        out.gate = { x = X.x + math.sin(X.yaw) * o, z = X.z + math.cos(X.yaw) * o, yaw = X.yaw, width = X.width, road = X.road - o }
    end
    out.oneWay = { o / 2, o / 2 - self.D.roadAside, o / 2 + self.D.roadAside }
    out.with, out.against, out.within, out.withOnly, out.out = nil, nil, nil, nil, self.D.outwardOn
    return out
end

--- the places by a road of the network where one may leave over the edge (field.exits; closed: from there it does not get to the silo,
--- team.Trips), the nearest first, not more than are tried; at last the gate's own track, where it is long enough to come onto it
--- beyond the open ground (isGate)
function Rows:exitsFrom(x, z)
    local exits, G, o = {}, self.field.gate, self.field.openAround
    for _, e in ipairs(G.road and self.field.exits or {}) do if not e.closed then exits[#exits + 1] = e end end
    table.sort(exits, function(a, b)
        return (a.gate.x - x) ^ 2 + (a.gate.z - z) ^ 2 < (b.gate.x - x) ^ 2 + (b.gate.z - z) ^ 2
    end)
    for n = #exits, self.D.exitsTried + 1, -1 do exits[n] = nil end
    if G.road and o and not G.outCrosses and G.road >= o + self.D.ontoTrack then exits[#exits + 1] = { gate = G, isGate = true } end
    return exits
end

--- the way out by the gate leads over where somebody but k waits in the track in (FieldAccess: outCrosses): not that way, if there is
--- another one. waitsInTrack(k): set by team.RowTeam
function Rows:isTrackTaken(k)
    local G = self.field.gate
    return G ~= nil and G.outCrosses == true and self.waitsInTrack ~= nil and self.waitsInTrack(k) and #self:exitsFrom(G.x, G.z) > 0
end

--- may a full one leave the field outward over its edge: open ground round it, by a road of the network a place where a
--- track joins the road too
function Rows:isOpen()
    local G = self.field.gate
    return self.field.openAround ~= nil and G ~= nil and (not G.road or #self:exitsFrom(G.x, G.z) > 0)
end

--- where a way outward over the edge of the field joins the gate's road: the gate moved out onto the open ground round
--- the field (from there on its road is the same, so is the yard); nil: the field is not open round it, or by a road
function Rows:outwardGate()
    local o, G = self.field.openAround, self.field.gate
    if not o or not G or G.road then return nil end
    return { x = G.x + math.sin(G.yaw) * o, z = G.z + math.cos(G.yaw) * o, yaw = G.yaw, width = G.width,
             yard = Round.DEFAULTS.yard - o, opens = Round.DEFAULTS.road - o }
end

--- unloader k's way goes on off the field, to the yard. Where there is no way inside, it leaves the field outward over its
--- edge (Rows:outward), if the field is open round it; by a road of the network over its edge where a track joins the road
--- (field.exits: team.Trips), the nearest first (u.exit: which one).
--- most: m it may be at most on the field (nil: any). more = { around = polygons (more to keep clear of), outward = true
--- (only outward: nobody can turn round inside) }
function Rows:leave(k, i, along, aside, standingThen, lane, ahead, withOnly, most, more)
    local D, u, row, G = self.D, self.units[k], self.rows[i], self.field.gate
    if not G then return nil, "the field has no gate" end
    local x, z = Pattern.at(row.pass, along, aside)
    -- (others: who is on a way then: RowTeam:plan)
    local others = self.others or {}
    local key = string.format("off %d %d %.2f %.2f %s %s %s %s %s", k, i, x, z, tostring(ahead), tostring(self.bothWays),
            tostring(most), tostring(more and more.outward), tostring(self:isTrackTaken(k)))
    local known = #others > 0 and others or self.known
    local w = known[key]
    if w == nil then
        local q = { edge = Rows.edge(self.field), gate = G, from = { x = x, z = z, yaw = row.pass.yaw }, place = k,
                    standing = standingThen, around = { lane }, ahead = ahead, others = others,
                    with = self.field.whole and D.with, against = self.field.whole and D.against,
                    -- (bothWays: nobody comes into that strip any more, RowTeam:plan)
                    withOnly = withOnly and self.field.whole and not self.bothWays and true or nil, oneWay = self:oneWay(i), within = self:within(i) }
        -- (what stands there now: its way may lead past it before the neighbour has cut it)
        for _, p in ipairs(othersOf(self.field, 0)) do q.around[#q.around + 1] = p end
        for _, p in ipairs(more and more.around or {}) do q.around[#q.around + 1] = p end
        -- (what stands beside this part of a field, and what is in the way there: work.FieldShape)
        local clear = #q.around
        for _, p in ipairs(self.field.beside or {}) do q.around[#q.around + 1] = p end
        local function find(q)
            local points, length, _, trace = Round.off(u.rig, q)
            if not points and #others > 0 then
                -- (they meet somewhere, whichever way: traffic.Traffic has to see to it)
                q.others = nil
                points, length, _, trace = Round.off(u.rig, q)
            end
            return points and { points = points, trace = trace, length = length } or false
        end
        local function look(byTheGate)
            w = not (more and more.outward) and byTheGate and find(q) or false
            if w and most and w.length > most then w = false end
            if not w then
                local out = self:outward(q)
                w = out and find(out) or false
                if w then w.outward = true end
            end
            if not w and G.road and self.field.exits then
                local exits = self:exitsFrom(x, z)
                for n = 1, #exits do
                    local e = self:outward(q, exits[n])
                    if not e then
                        -- (no open ground round it: straight out over the edge there)
                        e = {}
                        for key2, v in pairs(q) do e[key2] = v end
                        e.gate = exits[n].gate
                    end
                    w = find(e)
                    if w and most and w.length > most then w = false end
                    if w then w.exit, w.outward = not exits[n].isGate and exits[n] or nil, true; break end
                end
            end
        end
        local taken = self:isTrackTaken(k)
        look(not taken)
        if not w and taken then look(true) end
        if not w and #q.around > clear then
            -- (no way but through what stands beside it: rather that than that all of them stand)
            local around = {}
            for n = 1, clear do around[n] = q.around[n] end
            q.around = around
            look(true)
        end
        known[key] = w
    end
    if not w then return nil, "no way off the field" end
    u.exit = w.exit
    for _, q in ipairs(w.points) do add(u.list[#u.list], q.x, q.z) end
    u.trace, u.traceAt = w.trace, 1
    return true, nil, w.outward
end

--- unloader k's way goes on from its end beside a row (the bed is done), off the field
function Rows:goesHome(k)
    local u = self.units[k]
    newSection(u.list)
    -- (not where the chopper reverses to and stays, nor before its header while it still stands at the end of the bed)
    local row, half = self.rows[u.ends.row], self.vehicle.headerWidth / 2 + 0.5
    local ahead = row.length + self.vehicle.headerDepth + self.D.clearAhead
    local parked = area(row.pass, { { row.length - self.D.parks - self.vehicle.bodyRear - 2, -half },
                                    { ahead, -half }, { ahead, half },
                                    { row.length - self.D.parks - self.vehicle.bodyRear - 2, half } })
    local ok, why = self:leave(k, u.ends.row, u.ends.along, self:laneOf(u.ends.row, k), nil, parked)
    if not ok then u.list[#u.list] = nil end
    return ok, why
end

--- unloader k's pose where it waits beside its lane along row i for the crew to come by
function Rows:waitingPlace(k, i, along)
    local u, row = self.units[k], self.rows[i]
    local x, z = Pattern.at(row.pass, along, self:laneOf(i, k) + row.left * self.D.waitsBeside)
    return { x = x, z = z, yaw = row.pass.yaw }
end

--- unloader k's way from the yard, or from where it waits now (u.spot), back to its lane beside row i at `along`, or to
--- the place beside it where it waits for the crew (waits) -> { points, seconds, trace, row, along, waits } for
--- Rows:takeBack, or nil, true if only the others are in the way. others: who is on a way meanwhile (team.Round). Nothing is changed yet.
function Rows:wayBack(k, i, along, standingNow, waits, others)
    local u, row = self.units[k], self.rows[i]
    row.slots[k] = nil
    u.lateral = Beside.lateralOf(self.vehicle, u.rig)
    local to = self:waitingPlace(k, i, waits and along - self.D.waitsStraight or along)
    if not waits then
        -- (the headland's first round: onto the lane by the grass first, there is more room to come round the corner)
        local lane = self:laneOf(i, k)
        to.x, to.z = Pattern.at(row.pass, along, row.pass.round == 1 and math.abs(lane) or lane)
    end
    local now, cut = i, 0                           -- (the row the crew is in yet)
    if self.atRow then now, cut = self.atRow() end
    now = min(i, now)
    local around = othersOf(self.field, 0)
    for _, p in ipairs(self:uncut(now, cut)) do around[#around + 1] = p end
    -- (where it comes onto the lane of the one at the pipe ahead of the crew, it does not turn round to it on that lane
    -- beyond its place: the crew comes along there meanwhile)
    local crewRow = self.rows[now]
    if self.atRow and crewRow and not crewRow.pass.opens and i == now and along > cut then
        local from, to = along + self.D.pastPlace, min(crewRow.length, along + self.D.pastPlace + self.D.turnsRound)
        local wide, half, s = 0, self.vehicle.headerWidth / 2, crewRow.left
        for _, v in pairs(self.units) do wide = max(wide, v.lateral + v.half) end
        if from < to then
            around[#around + 1] = area(crewRow.pass, { { from, s * half }, { to, s * half }, { to, s * (wide + 1) }, { from, s * (wide + 1) } })
        end
    end
    standingNow = self:standingIn(now, standingNow)
    local points, met, seconds, trace = Round.back(u.rig, { edge = Rows.edge(self.field), gate = self.field.gate, to = to,
            standing = standingNow, from = u.stands and not u.stands.road and u.stands.pose or nil,
            onRoad = u.stands and u.stands.road and u.stands.pose or nil, place = k, others = others, around = around,
            with = self.field.whole and self.D.with, against = self.field.whole and self.D.against, oneWay = self:oneWay(now), within = self:within(now) })
    if not points then return nil, met end
    return { points = points, seconds = seconds, trace = trace, row = i, along = along, waits = waits }
end

--- an unloader's way ends where it stands (u.stands = { pose, section, s (m it has driven on that one), road }); a section
--- of its own goes on from there -> that
function Rows:goesOnHere(u)
    for s = #u.list, u.stands.section + 1, -1 do u.list[s] = nil end
    local sec = u.list[u.stands.section]
    -- (a way may go the same lane twice: where it is by how far it has driven on it)
    local at, near, best, s = u.stands.pose, 1, math.huge, 0
    for p, q in ipairs(sec.points) do
        local l = sec.points[p - 1]
        if l then s = s + math.sqrt((q.x - l.x) ^ 2 + (q.z - l.z) ^ 2) end
        local d = (q.x - at.x) ^ 2 + (q.z - at.z) ^ 2
        if d < best and math.abs(s - u.stands.s) < 12 then near, best = p, d end
    end
    if (at.x - sec.points[near].x) * sin(at.yaw) + (at.z - sec.points[near].z) * cos(at.yaw) < 0 and near > 1 then
        -- (that one is still ahead of it)
        near = near - 1
    end
    sec = shortened(u.list, u.stands.section, near)
    add(sec, at.x, at.z)
    u.stands = nil
    return newSection(u.list)
end

--- unloader k drives home from where it stands on the field (u.stands) -> has it a way
function Rows:goesHomeFrom(k)
    local D, u = self.D, self.units[k]
    -- (u.stands.around: more to keep clear of, team.RowTeam:comesAgain)
    local around = othersOf(self.field, 0)
    for _, p in ipairs(u.stands.around or {}) do around[#around + 1] = p end
    local q = { edge = Rows.edge(self.field), gate = self.field.gate, from = u.stands.pose,
                place = k, standing = self.now and self.now() or nil, around = around,
                with = self.field.whole and D.with, against = self.field.whole and D.against, oneWay = self.atRow and self:oneWay(self.atRow()), within = self.atRow and self:within(self.atRow()) }
    local points, trace, _
    if not self:isTrackTaken(k) then points, _, _, trace = Round.off(u.rig, q) end
    local exit
    local function outward(e)
        -- (a function of its own: what it is given is not changed in the loop, game/convert)
        local out = self:outward(q, e)
        if not out then return end
        local found, _, _, its = Round.off(u.rig, out)
        points, trace = found, its
    end
    if not points then
        -- (on the headland's first rounds there is one lane, and the gate may lie behind it: outward over the edge, as a full one
        -- leaves, Rows:leave)
        outward()
        for _, e in ipairs(not points and self:exitsFrom(q.from.x, q.from.z) or {}) do
            outward(e)
            if points then exit = not e.isGate and e or nil break end
        end
        -- (one waits in the track, and there is no other way: by the gate all the same)
        if not points and self:isTrackTaken(k) then points, _, _, trace = Round.off(u.rig, q) end
    end
    if not points then return false end
    u.exit = exit
    local sec = self:goesOnHere(u)
    for _, q in ipairs(points) do add(sec, q.x, q.z) end
    u.trace, u.traceAt, u.spot = trace, 1, nil
    return true
end

--- straight on along row i, to before its end: one that does not belong to the crew is not in the way of the turn there
function Rows:runTo(i, k)
    local row = self.rows[i]
    self:runOut(i, k, row.length - (row.pass.round == 1 and not row.pass.maize and self.D.stopsRound or self.D.stopsBefore))
end

--- unloader k, alone on its way behind the crew on the headland's first round, on round the corners from row i, where it is `here`, into
--- row j, where the crew is now; arrived: it stands at the end of its way -> has it a way (if not, its way is as it was: too
--- far on to come out onto the grass before a corner, the rest of its way would begin behind it)
function Rows:comesRound(k, i, j, here, arrived)
    local u = self.units[k]
    local list, ends, at, enters = {}, u.ends, {}, {}
    for s, sec in ipairs(u.list) do list[s] = { sec = sec, points = #sec.points } end
    for n = i, j do at[n], enters[n] = u.at[n], self.rows[n].enters[k] end
    local function asItWas()
        for s = #u.list, #list + 1, -1 do u.list[s] = nil end
        for s, w in ipairs(list) do
            u.list[s] = w.sec
            for p = #w.sec.points, w.points + 1, -1 do w.sec.points[p] = nil end
        end
        u.ends = ends
        for n = i, j do u.at[n], self.rows[n].enters[k] = at[n], enters[n] end
        return false
    end
    if arrived then
        -- (what it has driven is the same: a section of its own from there on)
        newSection(self.units[k].list)
        self:enter(i, k, self.units[k].ends.along)
    else
        self:backTo(i, k)
    end
    for n = i, j - 1 do
        local ok = self:roundThrough(n, k, false, false, 0, n == i and here + 2 or nil)
        if not ok then return asItWas() end
    end
    self:runTo(j, k)
    return true
end

--- unloader k is needed at the pipe, at `along` beside row i, but its way ends before that: on to there. arrived: it has
--- come to the end of its way already -> has the way changed
function Rows:reachesTo(i, k, along, arrived)
    local u = self.units[k]
    if not u.ends or u.ends.row ~= i or u.ends.along >= along then return false end
    if arrived then
        -- (what it has driven is the same: a section of its own from there on)
        newSection(u.list)
        self:enter(i, k, u.ends.along)
    else
        self:backTo(i, k)
    end
    self:runOut(i, k, along)
    return true
end

--- unloader k takes that way
function Rows:takeBack(k, w)
    local D, u, row = self.D, self.units[k], self.rows[w.row]
    local sec = u.stands and self:goesOnHere(u) or newSection(u.list)
    u.spot, u.exit = nil, nil
    for _, q in ipairs(w.points) do add(sec, q.x, q.z) end
    u.trace, u.traceAt, u.toRow, u.field = w.trace, 1, w.row, self.field
    -- (where it was before it left does not count any more)
    for i = 1, w.row do self.rows[i].enters[k], self.rows[i].lanes[k] = nil, nil end
    local along = w.along
    if w.waits then
        local p = self:waitingPlace(k, w.row, along)
        add(sec, p.x, p.z)
        u.spot = { section = #u.list, points = #sec.points, pose = self:waitingPlace(k, w.row, along) }
        along = self:comeIn(k, row, sec, along + D.waitsOn, D.waitsBeside, D.waitsIn)
    elseif row.pass.round == 1 and self:laneOf(w.row, k) < 0 then
        local lane = self:laneOf(w.row, k)
        for m = 0, 1, 0.04 do add(sec, Pattern.at(row.pass, along + D.toSide * m, -lane * (1 - 2 * m * m * (3 - 2 * m)))) end
        along = along + D.toSide
    end
    self:enter(w.row, k, along + 0.5)
    self:runTo(w.row, k)
end

--- is (p.x, p.z) within E (Rows.edge)
function Rows.isInside(E, p) return p.x >= E.x0 and p.x <= E.x1 and p.z >= E.z0 and p.z <= E.z1 end

--- unloader k (its model: rig) is one of them
function Rows:addUnit(k, rig)
    local radius = Planner.limits({ tractor = rig.tractor, trailer = rig.trailer }, function(n) Thinking.spend(n) end).rigRadius
    local half = max(rig.tractorWidth, rig.trailerWidth) / 2
    self.units[k] = { rig = rig, list = {}, at = {}, half = half, radius = radius, lateral = Beside.lateralOf(self.vehicle, rig),
                      -- how far its front comes out beyond its way in the bend
                      swing = math.sqrt((radius + half) ^ 2 + rig.tractorFront ^ 2) - radius }
end

--- unloader k's way begins where it stands now (pose): a short piece up to there
function Rows:beginsAt(k, pose)
    local sec = newSection(self.units[k].list)
    add(sec, pose.x - 2 * sin(pose.yaw), pose.z - 2 * cos(pose.yaw))
    add(sec, pose.x, pose.z)
end

--- one that starts in the yard, the place-th there
function Rows:inTheYard(k, place)
    local p = Round.yard(self.field.gate, place)
    if self.field.gate.road then
        -- (a field by a road: where one waits before the gate, there is room for one)
        for n, u in pairs(self.units) do
            assert(not u.waitsAtGate, "by road only one more unloader than set off with the choppers: there is room for one to wait")
        end
        self.units[k].waitsAtGate = true
        p = Round.waits(self.field.gate)
    end
    local sec = newSection(self.units[k].list)
    add(sec, p.x - 2 * sin(p.yaw), p.z - 2 * cos(p.yaw))
    add(sec, p.x, p.z)
end

--- unloader k's way on through the turn after row i, onto its lane beside the next one. T: the attempt with the
--- defaults; role 1: the one at the pipe. -> true (aim, from: for the row's way) or nil, reason
--- q (through the maize): Rows:roundThrough's first, fill
function Rows:bend(i, k, T, try, role, alone, q)
    local D, row, u = self.D, self.rows[i], self.units[k]
    local pass, nextPass, next = row.pass, self.passes[i + 1], self.rows[i + 1]
    local L, left, t, vNext, out = row.length, row.left, row.t, row.vNext, self.out
    local function at(along, aside) return Pattern.at(pass, along, aside) end
    local function to(u_, v) return at(L + v, t * u_) end
    if try.through then return self:roundThrough(i, k, q.first, role == 1, q.fill) end
    local lane, arrived, before = self:laneOf(i, k), next.rigStart, row.enters[k]
    local aim = row.workTo - Beside.DEFAULTS.back       -- (along: where the wagon's loading point is when the row ends)
    if pass.opens then aim = row.rigEnd end
    if not (try.round or try.corner) then
        -- (planned ways may reverse: not with another one behind)
        if not alone then return nil, "no way round the chopper for two" end
        local off = max(before + 1, row.atEnd + D.leadOut)
        local x, z = at(off, lane)
        add(u.list[#u.list], x, z)
        local gx, gz = Pattern.at(nextPass, arrived, next.left * u.lateral)
        -- (round a corner the chopper stands where the unloader comes from: there only the order keeps them apart)
        local obstacles = row.corner and {} or { standing(nextPass, self.vehicle, self.stand, T,
                u.lateral - self.vehicle.headerWidth / 2 - u.half) }
        for _, p in ipairs(row.ground) do obstacles[#obstacles + 1] = p end
        return self:drive(k, i, { x = x, z = z, yaw = pass.yaw }, { x = gx, z = gz, yaw = nextPass.yaw }, obstacles, T.gap)
    end
    local from, pts = nil, {}                   -- along the row: where its bend begins; the bend
    if try.round then
        -- as late as there is room for, at the latest where the row's last metre is in the wagon; early enough to be
        -- straight beside the chopper again
        local uLane = t * lane
        local bx, bz = Pattern.at(nextPass, 0, next.left * u.lateral)
        local _, aside = Pattern.along(pass, bx, bz)
        local bend, rise = back(t * aside - uLane, u.radius, D.step)
        local last = L + out - rise - u.radius - u.swing - D.edgeAir
        from = min(last, max(L + vNext - arrived + D.settleRig - rise, aim)) - T.earlier
        if try.outside then
            if rise > 12 then return nil, "the rows are too close together to stay outside" end
            from = min(last, L + max(self.over, vNext + self.over) + D.chopperRadius + u.lateral - u.radius - rise)
        end
        if vNext - (from + rise - L) > arrived - 3 then return nil, "not enough room for the bend" end
        for _, q in ipairs(bend) do
            local x, z = to(uLane + q[1], from - L + q[2])
            pts[#pts + 1] = { x = x, z = z }
        end
    else
        local radius = u.radius * T.tighter
        if try.corner == "loop" then
            -- three quarters round to the outside, where that ends on the next row's lane
            local ahead = Pattern.along(pass, Pattern.at(nextPass, 0, next.left * u.lateral))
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
            local goalX, goalZ = Pattern.at(nextPass, arrived - T.settleRig, next.left * u.lateral)
            local path = Dubins.solve({ x = z, y = x, t = pass.yaw }, { x = goalZ, y = goalX, t = nextPass.yaw }, radius)
            if not path then return nil, "no bend" end
            for _, q in ipairs(Dubins.sampleMany(path, D.step)) do pts[#pts + 1] = { x = q.y, z = q.x } end
        end
    end
    -- (its bend worked out, Dubins: about as much work as a course of as many points, team.Thinking)
    Thinking.spend(#pts / 8)
    if from < before + 1 then return nil, "the row is too short for the bend" end
    for _, q in ipairs(pts) do add(u.list[#u.list], q.x, q.z) end
    if role ~= 1 then return true end
    if pass.opens then row.bendFrom = from; return true end

    -- (the row's way for team.Beside goes out with it)
    local way = row.way
    local s, on = { 0 }, 1
    for m = 2, #pts do
        s[m] = s[m - 1] + math.sqrt((pts[m].x - pts[m - 1].x) ^ 2 + (pts[m].z - pts[m - 1].z) ^ 2)
    end
    local wp = way.sections[1].points
    local first = way.first
    -- further out than the pipe reaches when the row ends: it falls back on its way out, as much as that is too far
    -- (evenly, from a little before the bend to the end of the row)
    local fallen = max(T.lag, aim - from - D.outWith)
    local begins = min(from, aim - T.lag) - D.fallBack
    local slower = (aim - begins) / (aim - fallen - begins)
    for m = 1, #wp do
        local along = first + way.rigS[m]
        local into = along - from
        if into > 0 then
            while on < #pts - 1 and s[on + 1] < into do on = on + 1 end
            local f = min(1, (into - s[on]) / max(1e-9, s[on + 1] - s[on]))
            wp[m] = { x = pts[on].x + (pts[on + 1].x - pts[on].x) * f, z = pts[on].z + (pts[on + 1].z - pts[on].z) * f }
        end
        if fallen > 0 and along > begins then way.chopS[m] = way.chopS[m] + (along - begins) * (slower - 1) end
    end
    row.rigEnd = max(before, row.rigEnd - fallen)
    row.bendFrom = min(from, begins)
    return true
end

--- the full one's way out of the crew of row i: pulling out from `begins` on, on beside the next one to `over`, off
--- the field. -> a function: how far to the side it is at a place along the row; or nil, reason
function Rows:pullsOut(i, k, nextOne, begins, over, ahead)
    local D, row, u, chopper = self.D, self.rows[i], self.units[k], self.vehicle
    local left, L = row.left, row.length
    local aside = Rows.pullOut(u.rig, nextOne and self.units[nextOne].rig)
    local function out(along)
        local m = max(0, min(1, (along - begins) / D.pullOutOver))
        return u.lateral + aside * m * m * (3 - 2 * m)
    end
    row.change.out, row.pullsFrom = true, begins
    for along = begins, over, 1 do add(u.list[#u.list], Pattern.at(row.pass, along, left * out(along))) end
    add(u.list[#u.list], Pattern.at(row.pass, over, left * (u.lateral + aside)))
    -- (off the field beside the lane the others go on in)
    local edge, half = left * (u.lateral + aside - u.half - D.laneGap), chopper.headerWidth / 2
    -- (round a corner through the maize it goes long before them: its wagon cuts in a little before the end of the row)
    local to = self.rows[i + 1] and self.rows[i + 1].curve and min(L, over + D.besideThem) or L
    local lane = area(row.pass, { { over - D.laneBack, -left * half }, { to, -left * half }, { to, edge }, { over - D.laneBack, edge } })
    -- (out of the strip between two beds only the way the next crew does not come from)
    local ok, why = self:leave(k, i, over, left * (u.lateral + aside), row.pass.standing, lane, ahead,
            row.pass.strip < math.huge)
    if not ok then return nil, why end
    row.leavesAt = over
    return out
end

--- the full one on the first round of the headland: where the field is open round it, it leaves it outward over its edge
--- from where it is (once the others are by); else it follows them round to its last row, and leaves by the gate there
function Rows:followsRound(i, k, now)
    local D, u = self.D, self.units[k]
    local sec, lane = u.list[#u.list], self:laneOf(i, k)
    if self:isOpen() then
        -- (alone, close behind the standing chopper: from where it stands)
        local alone = not (self.rows[i].change and self.rows[i].change.to)
        local at = alone and now - 1 or now + 1
        add(sec, Pattern.at(self.passes[i], at, lane))
        -- (what stands of the first round; with nobody to take over the chopper stands meanwhile: it too)
        local _, cut = i, 0
        if self.atRow then _, cut = self.atRow() end
        local around, C = self:uncut(i, cut), self.vehicle
        if alone then
            local body, header, axle = C.bodyWidth / 2 + D.sideMargin, C.headerWidth / 2 + D.sideMargin, cut - self.headerFront
            around[#around + 1] = area(self.passes[i], { { axle - C.bodyRear - D.sideMargin, -body }, { axle + C.headerAhead, -body },
                                                         { axle + C.headerAhead, body }, { axle - C.bodyRear - D.sideMargin, body } })
            around[#around + 1] = area(self.passes[i], { { axle + C.headerAhead, -header }, { cut + 1, -header }, { cut + 1, header },
                                                         { axle + C.headerAhead, header } })
        end
        return self:leave(k, i, at, lane, self:standingIn(i), nil, nil, nil, nil, { around = around, outward = true })
    end
    local side = min(D.slotMost, self.vehicle.headerWidth / 2 - u.half - D.slotAir)
    local radius = u.radius * D.wider
    local at = now + 1
    while not self.passes[i].maize do
        local pass, nextPass = self.passes[i], self.passes[i + 1]
        local bend = Corner.rig(-self.field.width / 2 - side, side, radius, -1)
        local begins = self.rows[i].length + self.rows[i].vNext + bend.begins
        if lane ~= side then
            local over = min(25, begins - at)
            if over < 3 * math.abs(side - lane) then return nil, "too near the corner for the full one" end
            for m = 0, 1, 0.04 do add(sec, Pattern.at(pass, at + over * m, lane + (side - lane) * m * m * (3 - 2 * m))) end
            at = at + over
        end
        add(sec, Pattern.at(pass, max(at, begins), side))
        for _, p in ipairs(Corner.points(bend, D.step)) do add(sec, Pattern.at(nextPass, p[1], p[2])) end
        i, at, lane = i + 1, bend.ends, side
    end
    add(sec, Pattern.at(self.passes[i], at + 1, lane))
    return self:leave(k, i, at + 1, lane, self.passes[i].standing)
end

--- the full one in the lane between two beds follows the others to its end and leaves there
function Rows:followsOut(i, k, now)
    if self.rows[i].pass.round == 1 then return self:followsRound(i, k, now) end
    local row = self.rows[i]
    local on, nextPass = max(now + 1, row.length + 1), self.passes[i + 1]
    local sec, lane = self.units[k].list[#self.units[k].list], self:laneOf(i, k)
    -- (alone there by then it comes to the middle of the lane: else its wagon's end swings into the maize as it turns)
    local over = min(self.D.toMiddle, on - now - 1)
    if over >= self.D.toMiddle / 2 then
        for m = 0, 1, 0.1 do
            add(sec, Pattern.at(row.pass, on - over * (1 - m), lane * (1 - m * m * (3 - 2 * m))))
        end
        lane = 0
    end
    add(sec, Pattern.at(row.pass, on, lane))
    return self:leave(k, i, on, lane, nextPass and nextPass.standing or nil, nil, nil, lane == 0)
end

--- the full one's way on straight from the end of row i (or from where it is, near the end) and off the field
function Rows:runsOn(i, k, on, ahead)
    local D, row, u = self.D, self.rows[i], self.units[k]
    local left, half = row.left, self.vehicle.headerWidth / 2
    if row.pass.opens then
        -- (the last row of the headland's first round: straight out by the gate)
        local lane = self:laneOf(i, k)
        on = on - D.runOn + 0.5
        add(u.list[#u.list], Pattern.at(row.pass, on, lane))
        return self:leave(k, i, on, lane, row.pass.standing, nil, ahead, nil, D.byTheGate)
    end
    add(u.list[#u.list], Pattern.at(row.pass, on, left * u.lateral))
    local edge = left * (u.lateral - u.half - D.laneGap)
    -- round where the chopper drives on past the end; the other way round it may cross in front of the chopper:
    -- team.TurnOrder says who goes first
    local far = row.length + (ahead and D.crosses or (row.comesOut or self.over) + self.headerFront + 1)
    local lane = area(row.pass, { { on - D.laneBack, -left * half }, { far, -left * half }, { far, edge }, { on - D.laneBack, edge } })
    local nextPass = self.passes[i + 1]
    return self:leave(k, i, on, left * u.lateral, nextPass and nextPass.standing or nil, lane, ahead, true)
end

--- Row i from where its crew is on it, and the turn after it, for the unloaders. Can be planned again.
--- q = { crew = { the one at the pipe (nil: none), the second one }, fillAt(k, cut) (how full unloader k is expected to
---   be when `cut` m of the row are cut), change = { from, to, and at (m of it cut when the next one takes over), or now
---   (along the row: the full one leaves from here, at once), or neither (at the row's end) },
---   try (which of the turn's attempts), ahead (the full one may not turn back) }
--- -> true or nil, reason, off = true (the full one has no way off the field)
function Rows:turn(i, q)
    local D, row, next = self.D, self.rows[i], self.rows[i + 1]
    local L, left, c = row.length, row.left, q.change
    local after = c and { c.to } or { q.crew[1], q.crew[2] }
    for _, k in ipairs(after) do self:backTo(i, k) end
    if c then self:backTo(i, c.from) end
    local inRow = c and (c.at or c.now)
    local atEnd = c and not inRow and c.from or after[1]        -- who is at the pipe when the row ends
    row.change, row.after, row.way, row.wayOut, row.leavesAt, row.bendFrom = c, after, nil, nil, nil, nil
    local why
    if atEnd and row.pass.opens then
        row.rigEnd = max(row.enters[atEnd], row.workTo - Behind.distance(self.vehicle, self.units[atEnd].rig))
        row.atEnd = row.rigEnd
    elseif atEnd then
        row.way, why = self:wayBeside(i, atEnd)
        if not row.way then return nil, "the pipe's lane: " .. tostring(why.radius) end
        row.atEnd = self:place(atEnd, q.fillAt(atEnd, L), row.workTo - Beside.DEFAULTS.back)
        row.rigEnd = max(row.enters[atEnd], row.atEnd)
    end
    if c and c.at then
        -- where it is when the change begins, out to the side from there on, on beside the next one
        local full = self.units[c.from]
        row.from = c.at - D.change - self.headerFront
        local begins = self:place(c.from, q.fillAt(c.from, c.at - D.change), row.from - Beside.DEFAULTS.back)
        local over = self:place(c.from, q.fillAt(c.from, c.at), c.at - self.headerFront - Beside.DEFAULTS.back) + D.runOn
        local out
        out, why = self:pullsOut(i, c.from, c.to, begins, over, q.ahead)
        if not out then return nil, why, true end
        row.wayOut = self:wayBeside(i, c.from)
        for _, p in ipairs(row.wayOut.sections[1].points) do
            local along = Pattern.along(row.pass, p.x, p.z)
            if along > begins - 1 then p.x, p.z = Pattern.at(row.pass, along, left * out(along)) end
        end
    elseif c and c.now and row.pass.opens then
        local ok
        c.follows, row.leavesAt, row.fullAt = true, c.now, c.now
        local outward
        ok, why, outward = self:followsOut(i, c.from, c.now)
        if not ok then return nil, why, true end
        -- (over the edge: it waits only until the next one is by, if there is one)
        if outward then c.follows, c.outward = c.to ~= nil, true end
    elseif c and c.now and c.now + D.pullOutOver + (next and next.curve and D.settleRound or D.settleOut) < L and not self:isNarrow(i, c.from)
            and not self:isWaitedAt(i, c.now, c.from) then
        local ok
        ok, why = self:pullsOut(i, c.from, c.to, c.now, c.now + D.pullOutOver + (next and next.curve and D.settleRound or D.settleOut), q.ahead)
        if not ok then return nil, why, true end
    elseif c then
        local ok
        row.leavesAt = c.now or row.rigEnd
        if next and next.curve and not row.pass.opens then
            ok, why = self:leavesRound(i, c.from, c.now and c.now + 1, q.fillAt(c.from, L))
        else
            ok, why = self:runsOn(i, c.from, c.now and max(c.now + 1, L) or row.atEnd + D.runOn, q.ahead)
        end
        if not ok then return nil, why, true end
    end
    if not next then
        for _, k in ipairs(after) do self:runOut(i, k, (row.atEnd or L) + D.leadOut) end
        return true
    end

    local attempts = Rows.attempts(row.corner, next.curve ~= nil)
    local try = attempts[q.try or 1]
    local T = setmetatable({}, { __index = function(_, key)
        local v = try[key]
        if v == nil then return D[key] end
        return v
    end })
    next.crew = after
    -- (nobody is in there yet: the one at the pipe on the side of the grass again)
    if next.curve and next.pass.opens then next.slots, next.nextSlot = {}, 1 end
    next.rigStart = self:place(after[1] or 1, after[1] and q.fillAt(after[1], L) or 0, self.stand + T.arriveAhead)
    for role, k in ipairs(after) do
        local ok
        ok, why = self:bend(i, k, T, try, role == 1 and atEnd == k and 1 or 2, #after == 1,
                next.curve and { first = role == 1, fill = q.fillAt(k, L) })
        if not ok then return nil, why end
        if not next.curve then self:enter(i + 1, k, next.rigStart) end
        self:runOut(i + 1, k)
    end
    return true
end

return Rows
