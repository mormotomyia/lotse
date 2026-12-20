--[[
drive-lab - team.Alone (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The unloader that is on its way to a crew alone (features/crew_or_alone.feature, silo_trips.feature). It does not belong
to the crew (team.RowTeam) yet: it gives way as anyone, the crew turns without it. crew.called = { k (the unloader), row,
along (where it comes onto its lane there, m), waits (beside the lane until they have come by), stale } says where it is
to join.
Where to, the first that will do:
  waits   beside the lane further on in this row or in one of the next ones, if it gets there before them
  full    onto the lane where the one at the pipe will be full, in this row or the next one: it sets off before that is
  behind  onto the lane at the beginning of this row, if it comes up behind them before the row ends (or before the one
          at the pipe is full); several crews (team.Ends): of the next row too, once they are in it
  pipe    nobody is at the pipe: right there
With several crews it comes onto the lane where the one at the pipe will be full only behind that one, or when it has gone:
ahead of it, it stood in everybody's way (7 of 60 fields stood still, notes/sweep-several-choppers.md).
It belongs to the crew from the moment it has come up behind the one at the pipe (or to the pipe, if nobody is there);
where it stands waiting beside the lane already as they come into that row, from then on (Alone.isWaiting): they come by
for sure, and in a short row there is no time left to work out the turn again once it has come up. Its
way ends before the end of the row it was to join them in; to a chopper without a wagon it goes as far as the pipe. Have
they gone on without it, it stops where it stands straight and in nobody's way, and looks for another place from there;
if there is none for a while it drives home.

Alone.look(crew, k, what): begins to work out where to and its way there, a little each frame (RowTeam:looksFor)
Alone.send(crew, k), once that is done -> true, or "later" (nothing will do now), "outdated" (the crew is not where it was
  meanwhile), or nil, why
Alone.update(crew, i, cut, intoRow, dt): has it come up, does it look for another place
Alone.speed(crew, i, along) -> the most it may drive (m/s); along: the chopper's place along its row
Alone.isTooEarly(crew, k): it may not go into its row before the crew is in it
Alone.roundIn(crew, i, cut) -> s until the crew, in row i of the headland's first round, comes back to the gate's side of the field
Alone.from(crew, k) -> where it stands as the beginning of another way: on the field, or in its lane before the gate; else nil
Alone.isWaiting(crew, i): does the one called stand where it waits for them beside row i -> it, or nil
]]
local Beside = require("team.Beside")
local Round = require("team.Round")
local Rows = require("team.Rows")
local Ends = require("team.Ends")

local Alone = {}
Alone.DEFAULTS = {
    after = 8,                      -- s after the crew has come into the next row it is there at the earliest
    inTime = 5, beforeTurn = 20,    -- s it is there before them; ... where it has to get past the place they turn at
    turnTakes = 22, turnsWithin = 50,   -- s from the end of a row to the beginning of the next one, about, if that is so near (m)
    rowsAhead = 3,                  -- that many rows on it may wait for them
    fullAt = 0.97,                  -- the one at the pipe drives off about then
    lastsPast = 45, leavesBefore = 40,
    beforeLane = 35,                -- m before it is on its own side of the lane there it may belong to the crew
    roomBehind = 45,                -- m that are cut of the headland's first row behind the crew where it comes onto the lane
    lastPlace = 45,                 -- m before the end of a row: later than that the turn is not worked out again
    comesIn = 14,                   -- m behind its place at the pipe it comes onto the lane, if nobody is there
    nearer = { 5, 9 },              -- ... or so much nearer to its place, where that is no way
    behindFrom = 20,                -- m into the row it comes onto the lane behind them
    upTo = 12,                      -- m behind its place behind the one at the pipe: it has come up
    clearBehind = 15,               -- m more than rule A's gap it comes onto the lane behind the one at the pipe, several crews
    holdsBack = 60,                 -- m it waits there further back than it has to, to stand along the side on its lane
    straightens = 10,               -- m straight on if its way has ended in a bend, until its wagon stands straight behind it
    drivenOn = 1,                   -- m it may have driven on while its way round the corner was worked out (Alone.update)
    beyond = 2,                     -- m its way goes on past its place at the pipe, at least
    again = 5, tries = 4,           -- s until it looks again; so often, then home
    further = { 0, 1 / 3, 2 / 3, 1 },   -- where beside the next rows it may wait: as near to their beginning as it can, ...
    aligned = math.cos(math.rad(6)),
    clearOfGate = 30,               -- m from the gate on the field it may stand
    waitsBefore = 18,               -- ... and in its lane of the track before the gate, by a road of the network (that track is
                                    -- 19 to 30 m long: network.FieldAccess, there one waits)
}

local huge, max, min, abs = math.huge, math.max, math.min, math.abs

--- how far behind the first one's place on its way the second one's is, at speed v (rule A)
local function behind(first, second, v)
    local R = require("team.RowTeam").DEFAULTS
    return first.hitchOffset + first.trailerSpec.pivot + first.trailerRear + second.tractorFront
            + R.standstillGap + R.followGap + v + v * v / (2 * second.deceleration)
end

--- m along row r: the last place it comes onto the lane there, behind the one that will be full. Several crews: should they
--- go on without it, it must come to stand straight before the end of the field (it drives on `straightens` m for that)
function Alone.lastPlaceIn(crew, r)
    return crew.ends and r.length - crew.rows.D.stopsBefore - Alone.DEFAULTS.straightens - 2 or huge
end

--- s from the end of row r (Rows.rows[i]) to the beginning of the next one, about; v: the chopper's speed
function Alone.turnTakes(r, v)
    local D = Alone.DEFAULTS
    return D.turnTakes + max(0, abs(r.uNext or 0) - D.turnsWithin) / v
end

--- s until the crew, in row i of the headland's first round, cut to `cut`, has gone round and comes to the row by the gate
--- again (the round's last one); huge: it is in that one already. Whoever is sent round behind it has to be gone from there by then: else
--- they come up behind him in the one lane there is
function Alone.roundIn(crew, i, cut)
    local rows, v, seconds = crew.rows.rows, crew.chopperWay.speed, 0
    if rows[i].pass.maize then return huge end
    for j = i, #rows do
        local r = rows[j]
        if r.pass.round ~= 1 or r.pass.maize then break end
        seconds = seconds + (r.length - (j == i and cut or 0)) / v + Alone.turnTakes(r, v)
    end
    return seconds
end

--- where it can join, in order: { row, along, waits (beside the lane), full (the one at the pipe will be full there), starts (s
--- from now the row begins), turns (s the turn into it takes), next (a later row), most (it may wait that far
--- on; mostLate: if it is not there before they come into the row), latest (s after the row has begun), before (s from now:
--- it has to be there by then) }
local function places(crew, k, i, cut)
    local D, rows, v = Alone.DEFAULTS, crew.rows.rows, crew.chopperWay.speed
    local out = {}
    local own = crew.models[k]
    if not crew.lead then
        local last = crew.rows:atPipe(i, k, crew.fills[k], cut) - D.comesIn
        for _, back in ipairs({ 0, 15, 40 }) do out[#out + 1] = { row = i, along = last - back } end
        -- (the chopper stands shortly after a corner: nearer to it, else the rig has no room to come out of its bend straight)
        for _, nearer in ipairs(D.nearer) do out[#out + 1] = { row = i, along = last + nearer } end
        if last > D.behindFrom then out[#out + 1] = { row = i, along = D.behindFrom } end
        return out
    end
    if rows[i].pass.round == 1 then
        -- (the headland's first round: one lane, up from behind; nobody gets past a full one that goes round behind them)
        if next(crew.goRound) == nil and cut > D.behindFrom + D.roomBehind then
            out[1] = { row = i, along = D.behindFrom, before = Alone.roundIn(crew, i, cut) }
        end
        return out
    end
    local lead = crew.models[crew.second or crew.lead]
    local W = crew.rows.D
    local over = W.waitsOn + W.waitsIn + 1
    local gap, up = behind(lead, own, 0), crew.followSpeed or require("team.RowTeam").DEFAULTS.followSpeed
    local capacity = crew.models[crew.lead].trailerSpec.load.capacity
    local litres = (D.fullAt - crew.fills[crew.lead]) * capacity
    local starts, turns = -cut / v, 0
    for j = i, min(i + D.rowsAhead, #rows) do
        local r = rows[j]
        local perMetre = r.pass.width * crew.litres
        local from = j == i and cut or 0
        local full = from + litres / perMetre           -- (m of it cut when the one at the pipe is full)
        if rows[j + 1] and rows[j + 1].curve and full < r.maize + D.lastsPast then
            -- (or leaves before that, as it would not last past a corner through the maize: RowTeam:isFullNow)
            full = min(full, r.maize - D.leavesBefore)
        end
        -- it has to have come up by then
        local last = full < r.length and full or r.length - D.lastPlace - 10
        -- (one that stands there waiting as they come into the row: just before its end will do)
        local lastWaiting = j > i and min(full, r.length) or last
        if crew.rows:canWait(j, k) and not (j == i and crew:leavesBeside(i)) then
            local first = crew:clearOfTurn(k, j)
            local along = j > i and first or max(first, cut + 30 * v)
            if first and along + over + gap <= lastWaiting then
                local most = lastWaiting - over - gap
                for n, share in ipairs(D.further) do
                    local on = along + share * (most - along)
                    -- (this row: worked out from how long it takes, inTime)
                    if n == 1 or j > i and on > out[#out].along + 10 then
                        out[#out + 1] = { row = j, along = on, waits = true, starts = starts, turns = turns, most = most, next = j > i,
                                          mostLate = last - over - gap }
                    end
                end
            end
        end
        if j == i or j == i + 1 and crew.ends then
            out[#out + 1] = { row = j, along = D.behindFrom, starts = starts, next = j > i,
                              -- s after the row has begun it may come onto the lane at the latest
                              latest = (last - gap - D.behindFrom) * (1 / v - 1 / up), upTo = last }
        end
        if full < r.length and j <= i + 1 then
            local place = crew.rows:place(k, 0, full - crew.rows.headerFront) - D.comesIn
            for _, back in ipairs({ 0, 15, 40 }) do
                -- (several crews: not where it would stand in the end of the field, should they go on without it)
                if place - back <= Alone.lastPlaceIn(crew, r) then
                    out[#out + 1] = { row = j, along = place - back, starts = starts, next = j > i, full = full, gap = gap }
                end
            end
        end
        litres = litres - (r.length - from) * perMetre
        if litres <= 0 then break end
        turns = Alone.turnTakes(r, v)
        starts = starts + r.length / v + turns
    end
    return out
end

--- would it be where the crew turns into row j, on its way there (trace), when they do or shortly before
local function meetsTurn(crew, j, starts, turns, trace)
    local D, c = Alone.DEFAULTS, crew:turnPlace(j - 1)
    local from = max(0, starts - turns - D.beforeTurn)
    for n = math.floor(from / Round.DEFAULTS.checkEvery) + 1, #trace do
        local p = trace[n]
        if (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 < c.r ^ 2 or (p.tx - c.x) ^ 2 + (p.tz - c.z) ^ 2 < (c.r + 5) ^ 2 then return true end
    end
    return false
end

--- is unloader k in time for a place, as long as its way there takes (byRoad: s of it before its trace begins); or where else
--- along the row it would be
local function inTime(crew, p, seconds, trace, byRoad)
    local D, v = Alone.DEFAULTS, crew.chopperWay.speed
    if p.waits then
        local early = p.starts + p.along / v - D.inTime - seconds
        if p.next and crew.ends then return min(early, p.starts - p.turns - D.beforeTurn - seconds) >= 0 end
        if p.next then
            return early >= 0 and (p.along <= p.mostLate or seconds + D.inTime <= p.starts)
                    and not meetsTurn(crew, p.row, p.starts - byRoad, p.turns, trace)
        end
        if early >= 0 then return true end
        local on = p.along - early / (1 / v - 1 / require("team.RowTeam").DEFAULTS.followSpeed) + 2
        return false, on <= p.most and on or nil
    end
    if p.before and seconds + D.beforeTurn > p.before then return false, nil, true end
    if not p.latest and not p.full then return true end
    if p.full and crew.ends then
        -- (s after the row has begun it is there; the one at the pipe has gone by there then, or is full and gone)
        local there = seconds - p.starts
        local most = there * v - p.gap - D.clearBehind
        if there * v >= p.full + D.inTime * v or there >= D.after and p.along <= most then return true end
        if most >= D.behindFrom and most < p.along then return false, most end
        return false, nil, true
    end
    -- (onto the lane of the row they are in ahead of the one at the pipe: that could not get past it)
    if p.full and (seconds - p.starts) * v < min(p.full, p.along + p.gap) then return false, nil, true end
    -- (not there before them: it would stand in the way of everybody; a little later, then)
    if p.next and seconds < p.starts + D.after then return false, nil, true end
    return p.full or seconds - p.starts <= p.latest
end

local function rowsOf(crew) return crew.rows.rows end

--- the way it will take, laid on a draft, and what the driver and the traffic need of it, worked out here, inside the job: it may be
--- nearly a whole round of the field, too much for the frame it sets off in. One crew alone on its field
local function readied(crew, k, w)
    if crew.ends then return nil end
    local u = crew.rows.units[k]
    local R = { list = u.list, sections = #u.list, points = #u.list[#u.list].points, stands = u.stands, draft = crew.rows:draft(1, { k }, w.row) }
    R.draft:takeBack(k, w)
    R.ready = crew:readyWay(k, R.draft.units[k].list)
    return R
end

--- takes it, if its way is still the one it was laid on -> did it
local function takesReadied(crew, k, R)
    local u = crew.rows.units[k]
    if not R or u.list ~= R.list or #u.list ~= R.sections or #u.list[#u.list].points ~= R.points or u.stands ~= R.stands then return false end
    return crew.rows:take(R.draft)
end

--- -> true, the place, the way there, that way readied; or "later"; or nil, why. L: RowTeam:looksFor
local function find(crew, k, L)
    local i, cut = L.row, crew.cut
    -- (it comes by road yet: so long until it is at the gate, team.Trips)
    local byRoad = crew.pool.trips and crew.pool.trips:secondsToField(k) or 0
    -- (several crews: on lanes round the field and let in at its ends one after the other, team.Ends)
    if not crew.lead and rowsOf(crew)[i].pass.opens then
        -- (nobody is at the pipe: the side of the lane the first one has there. From the other side it would have to change over,
        -- 22 m on, and be past its place at the pipe by then)
        rowsOf(crew)[i].nextSlot = 1
    end
    local rows, others = crew.rows, not crew.ends and crew:onTheirWays(i, cut, k, require("team.RowTeam").DEFAULTS.thinksFor + byRoad) or {}
    local standing, met = rows.rows[i].pass.standing, false
    for n, p in ipairs(places(crew, k, i, cut)) do
        -- (too late for it once is too late for it as long as the chopper is in this row: not worked out again)
        local key = string.format("%d %d %d %s %s %s", k, i, p.row, p.waits and n or "-", tostring(p.full), tostring(L.lead))
        local standsStill = rows.units[k].stands ~= nil
        for _ = 1, 3 do
            if crew.tooLate[key] and not standsStill then break end
            local w, others_ = rows:wayBack(k, p.row, p.along, standing, p.waits, others)
            met = met or others_ == true
            if not w then break end
            -- (it sets off only now, the crew has driven on since)
            local ok, on, early = inTime(crew, p, byRoad + w.seconds + crew.time - L.time, w.trace, byRoad)
            if early then break end
            if ok then return true, p, w, readied(crew, k, w) end
            if not on then crew.tooLate[key] = true; break end
            p.along = on
        end
    end
    if L.lead or met then return "later" end
    return nil, "no way back to the chopper"
end

function Alone.look(crew, k, what) crew:looksFor(k, what, function(L) return find(crew, k, L) end) end

function Alone.send(crew, k)
    local L, rows = crew.looks[k], crew.rows
    crew:looksNoMore(k)
    if L.row ~= crew.row or L.lead ~= crew.lead or L.second ~= crew.second then return "outdated" end
    local ok, p, w, R = unpack(L.job.result, 1, 4)
    if ok ~= true then return ok, p end
    local taken = takesReadied(crew, k, R)
    if not taken then rows:takeBack(k, w) end
    crew.called = { k = k, row = p.row, along = p.along, waits = p.waits,
                    holds = p.full and crew.ends and p.gap + Alone.DEFAULTS.clearBehind or nil }
    crew.state[k] = "coming"
    crew:newWay(k, taken and R.ready or nil)
    return true
end

function Alone.isTooEarly(crew, k)
    local c = crew.called
    if not c or c.k ~= k or c.waits then return false end
    if c.row ~= crew.row or crew.turning then return c.row >= crew.row end
    -- (nor before all of them have gone by where it comes onto the lane)
    local last = crew.second or crew.lead
    return last ~= nil and crew:alongRow(last, c.row)
            < c.along + behind(crew.models[last], crew.models[k], crew.chopperWay.speed)
end

function Alone.isWaiting(crew, i)
    local c = crew.called
    if not c or not c.waits or c.row ~= i or c.stale or not crew.rows.units[c.k].spot then return nil end
    local there = abs(crew.rigs[c.k].speed) < 0.05 and crew:alongRow(c.k, i) > c.along - 3
    return there and crew.lead and crew:alongRow(crew.lead, i) < c.along and c.k or nil
end

local function isStraight(v)
    return math.cos(v.trailerYaw - v.yaw) >= Alone.DEFAULTS.aligned and abs(math.sin(2 * v.yaw)) <= 0.1
end

--- does it stand straight, and where nobody turns or comes through
local function isClear(crew, k)
    local v = crew.rigs[k]
    if not isStraight(v) then return false end
    if crew.ends then return not crew.ends:isInside(v) end
    local G = crew.field.gate
    if G.road then
        -- (it has not come in yet: in the track before the gate it stands in nobody's way)
        local here = Alone.from(crew, k)
        local on = (v.x - G.x) * math.sin(G.yaw) + (v.z - G.z) * math.cos(G.yaw)
        if here and here.road and on >= Alone.DEFAULTS.waitsBefore then return true end
    end
    return (v.x - G.x) ^ 2 + (v.z - G.z) ^ 2 > Alone.DEFAULTS.clearOfGate ^ 2
end

--- where it stands now as the beginning of another way; nil: not from there
function Alone.from(crew, k)
    local v, G = crew.rigs[k], crew.field.gate
    local on = (v.x - G.x) * math.sin(G.yaw) + (v.z - G.z) * math.cos(G.yaw)
    if on > 0 then
        -- on the road: in its lane before the gate, else not yet
        local aside = (v.x - G.x) * math.cos(G.yaw) - (v.z - G.z) * math.sin(G.yaw)
        if abs(aside - Round.DEFAULTS.roadLane) > 0.6 or math.cos(v.yaw - G.yaw) > -Alone.DEFAULTS.aligned
                or on < 8 or on > Round.straightRoad(G) + 0.5 then return nil end
    elseif not Rows.isInside(Rows.edge(crew.field), v) then
        -- (on a road that runs on the other side of the field: it is not there yet. It stopped there for good)
        return nil
    end
    local d, course = crew.rigDrivers[k], crew.ways[k].course
    local last = #course.sections
    return { pose = { x = v.x, z = v.z, yaw = v.yaw }, road = on > 0, section = min(d:sectionIndex(), last),
             s = d:isFinished() and course.sections[last].length or d.s or 0 }
end

--- does one that was to join them in the row before row i follow them round the corner: on the headland's first round, and out of it
function Alone.follows(crew, i)
    local pass, before = crew.rows.passes[i], crew.rows.passes[i - 1]
    return pass.round == 1 or before ~= nil and before.maize ~= nil
end

--- has the place it is to join them at become none
local function isStale(crew, i, cut)
    local c = crew.called
    local k = c.k
    -- (on the headland's first round there is one lane: it follows them round, Rows:comesRound)
    if c.row < i then return c.missed or not Alone.follows(crew, i) end
    -- (nobody is at the pipe: the chopper stands here, they do not come into the next row before it is there)
    if crew.turning then return false end
    if c.row > i then return not crew.lead end
    local r = crew.rows.rows[i]
    if not crew.lead then
        -- (beyond the place at the pipe of the standing chopper: it cannot back up to it)
        return r.enters[k] > crew.rows:atPipe(i, k, crew.fills[k], cut) + 3
    end
    return false
end

--- the one called comes round the corner into row i after them (Rows:comesRound): its way, and what the traffic needs of it,
--- worked out a little each frame on a draft (c.round), so that the frame it is taken in only swaps it in. It drives on
--- meanwhile: the way goes on from where it was then
local function goesRound(crew, c, i)
    local k, from = c.k, c.row
    local arrived = crew.rigDrivers[k]:isFinished()
    local R = { row = i, arrived = arrived, here = not arrived and crew:alongRow(k, from) or 0 }
    -- (urgent: the corner comes nearer as it waits)
    R.job = crew.pool.thinking:start(function()
        R.draft = crew.rows:draft(from, { k }, i)
        if not R.draft:comesRound(k, from, i, R.here, arrived) then return false end
        return true, crew:readyWay(k, R.draft.units[k].list)
    end, 3)
    c.round = R
end

function Alone.update(crew, i, cut, intoRow, dt)
    local D, c = Alone.DEFAULTS, crew.called
    if not c or crew.over then return end
    local k = c.k
    local r, v, u = crew.rows.rows[i], crew.rigs[k], crew.rows.units[k]
    if c.row == i and not crew.turning and intoRow and r.enters[k] and not c.taken then
        local here = crew:alongRow(k, i)
        if u.spot and here > c.along + 1 then u.spot = nil end
        if not crew.lead then
            local place = crew.rows:atPipe(i, k, crew.fills[k], cut)
            -- (the chopper stands close to the end of the row: the way of one alone ends before that)
            if crew.rows:reachesTo(i, k, place + D.beyond, crew.rigDrivers[k]:isFinished()) then
                crew:newWay(k)
                here = crew:alongRow(k, i)
            end
            if here > place - 6 and crew:onLane(k, r) then crew:joins(k, i, cut); return end
        elseif crew.beside and not crew.second and here >= r.enters[k] - (r.pass.round == 1 and D.beforeLane or 0) then
            local ahead = crew:alongRow(crew.lead, i) - here
            local rest = (r.length - cut) * r.pass.width * crew.litres / crew.models[crew.lead].trailerSpec.load.capacity
            -- (c.noRoom: worked out with it already, there is no way round for the two of them together)
            -- (nor is the one at the pipe in its bend yet: their turn cannot be worked out anew any more)
            local turns = r.bendFrom and crew:alongRow(crew.lead, i) > r.bendFrom - 3
            if c.noRoom ~= i and not turns and ahead > 0 and ahead < behind(crew.models[crew.lead], crew.models[k], crew.chopper.speed) + D.upTo
                    and (r.length - cut > D.lastPlace or crew.fills[crew.lead] + rest > D.fullAt) then
                crew:joins(k, i, cut)
                return
            end
        end
    end
    if c.row < i and not c.taken and Alone.follows(crew, i) and crew.rows.rows[c.row].enters[k] then
        -- (the headland's first round: there is one lane, on after them; as soon as they turn into the next row: by the time
        -- they are out of their bend round the corner it may be past where it has to come out onto the grass for it)
        local R = c.round
        if R and R.row ~= i then crew.pool.thinking:drop(R.job); R, c.round = nil, nil end
        if not R then
            goesRound(crew, c, i)
        elseif R.job.done then
            c.round = nil
            local ok, ready = R.job.result[1], R.job.result[2]
            if not ok then
                -- (too far on to come out onto the grass before the corner: its way stays as it was, it looks for another one)
                c.missed = true
            elseif crew.rigDrivers[k]:isFinished() == R.arrived and (R.arrived or crew:alongRow(k, c.row) <= R.here + D.drivenOn)
                    and crew.rows:take(R.draft) then
                c.row, c.along = i, r.enters[k]
                crew:newWay(k, ready)
            end
            -- (else it has driven on too far meanwhile: worked out again from where it is now)
        end
    end
    c.stale = c.taken or isStale(crew, i, cut)
    local L = crew.looks[k]
    if not c.stale then
        c.tries = nil
        if L then crew:looksNoMore(k); u.stands = nil end
        return
    end
    if L then
        if not L.job.done then return end
        local ok
        if L.what == "home" then
            ok = L.job.result[1] and crew.rows:take(L.draft)
            crew:looksNoMore(k)
            if ok then
                crew.called, crew.state[k] = nil, "leaving"
                crew:newWay(k, L.ready)
            end
            u.stands = nil
            return
        end
        local road = u.stands.road
        ok = Alone.send(crew, k)
        if ok == true then return end
        if ok == "outdated" then c.again = 0; u.stands = nil; return end
        Alone.findsNone(crew, c, road)
        return
    end
    if crew.rigDrivers[k]:isFinished() and not isStraight(v) and u.ends and abs(v.speed) < 0.02 and not crew.turning and intoRow
            and crew.rows:reachesTo(u.ends.row, k, u.ends.along + D.straightens, true) then
        crew:newWay(k)
        return
    end
    -- (has its way ended somebody else may have to go round it, but it does not get any further on this one)
    local ended = crew.rigDrivers[k]:isFinished() and isStraight(v)
    if abs(v.speed) > 0.02 or not (ended or isClear(crew, k)) or crew.time < (c.again or 0) or crew.turning or not intoRow then return end
    c.again = crew.time + D.again
    u.stands = Alone.from(crew, k)
    if not u.stands then return end
    if crew:isNeeded(i, cut) then Alone.look(crew, k, "on") else Alone.findsNone(crew, c, u.stands.road) end
end

--- there is no place for the one called from where it stands: it looks again in a while, at last for its way home
function Alone.findsNone(crew, c, road)
    c.tries = (c.tries or 0) + 1
    if c.tries >= Alone.DEFAULTS.tries and not road then
        crew:looksForHome(c.k, function(rows) return rows:goesHomeFrom(c.k) end)
    else
        crew.rows.units[c.k].stands = nil
    end
end

function Alone.speed(crew, i, along)
    local R, c = require("team.RowTeam").DEFAULTS, crew.called
    local k = c.k
    local v, rows = crew.rigs[k], crew.rows.rows
    local most = crew.pool.trips and crew.pool.trips:speedOf(k) or R.followSpeed
    -- (it is looking for another way from here)
    if crew.looks[k] then return 0 end
    local function upTo(room) return Beside.stopWithin(room, v.deceleration, 1) end
    -- (it stops where it can set off another way from)
    if c.stale then return isClear(crew, k) and Alone.from(crew, k) and 0 or most end
    if c.waits and crew.rows.units[k].spot then
        -- on to where it waits, and no further before the one at the pipe has gone by there
        most = min(most, upTo(c.along - crew:alongRow(k, c.row)))
    end
    if c.holds and (c.row > i or crew.turning) and rows[c.row].enters[k] then
        -- (there before them: it stays well away from the lane until they come by)
        -- (along the side on its lane, not across the others' way)
        local room, d = rows[c.row].enters[k] - crew:alongRow(k, c.row) - c.holds, crew.rigDrivers[k]
        local sec = crew.ways[k].course.sections[d:sectionIndex()]
        if sec and d.projected and d.s then
            room = Ends.straightRoom(sec.points, d.hint or 1, d.s, room, Alone.DEFAULTS.holdsBack, rows[c.row].pass.yaw)
        end
        most = min(most, upTo(room - 2))
    end
    if c.row == i and not crew.turning and rows[i].enters[k] then
        local last = crew.second or crew.lead
        if last and rows[i].enters[last] then
            local after = min(R.followSpeed, upTo(crew:alongRow(last, i) - crew:alongRow(k, i) - behind(crew.rigs[last], v, 0)))
            most = c.waits and crew.rows.units[k].spot and max(most, after) or min(most, after)
        elseif not last then
            -- to the standing chopper: to its place at the pipe, not past it
            most = min(R.followSpeed, upTo(crew.rows:standsAtPipe(i, k, crew.fills[k], along) - crew:alongRow(k, i)))
        end
    end
    return most
end

return Alone
