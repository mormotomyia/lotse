--[[
drive-lab - team.Alone (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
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

Alone.send(crew, k, i, cut) -> true, or "later" (nothing will do now), or nil, why
Alone.update(crew, i, cut, intoRow, dt): has it come up, does it look for another place
Alone.speed(crew, i, along) -> the most it may drive (m/s); along: the chopper's place along its row
Alone.isTooEarly(crew, k): it may not go into its row before the crew is in it
Alone.isWaiting(crew, i): does the one called stand where it waits for them beside row i -> it, or nil
]]
local Beside = require("team.Beside")
local Round = require("team.Round")
local Ends = require("team.Ends")

local Alone = {}
Alone.DEFAULTS = {
    after = 8,                      -- s after the crew has come into the next row it is there at the earliest
    inTime = 5, beforeTurn = 20,    -- s it is there before them; ... where it has to get past the place they turn at
    turnTakes = 22,                 -- s from the end of a row to the beginning of the next one, about
    rowsAhead = 3,                  -- that many rows on it may wait for them
    fullAt = 0.97,                  -- the one at the pipe drives off about then
    lastPlace = 45,                 -- m before the end of a row: later than that the turn is not worked out again
    comesIn = 14,                   -- m behind its place at the pipe it comes onto the lane, if nobody is there
    behindFrom = 20,                -- m into the row it comes onto the lane behind them
    upTo = 12,                      -- m behind its place behind the one at the pipe: it has come up
    clearBehind = 15,               -- m more than rule A's gap it comes onto the lane behind the one at the pipe, several crews
    holdsBack = 60,                 -- m it waits there further back than it has to, to stand along the side on its lane
    straightens = 10,               -- m straight on if its way has ended in a bend, until its wagon stands straight behind it
    beyond = 2,                     -- m its way goes on past its place at the pipe, at least
    again = 5, tries = 4,           -- s until it looks again; so often, then home
    further = { 0, 1 / 3, 2 / 3, 1 },   -- where beside the next rows it may wait: as near to their beginning as it can, ...
    aligned = math.cos(math.rad(6)),
}

local huge, max, min, abs = math.huge, math.max, math.min, math.abs

--- how far behind the first one's place on its way the second one's is, at speed v (rule A)
local function behind(first, second, v)
    local R = require("team.RowTeam").DEFAULTS
    return first.hitchOffset + first.trailerSpec.pivot + first.trailerRear + second.tractorFront
            + R.standstillGap + R.followGap + v + v * v / (2 * second.deceleration)
end

--- where it can join, in order: { row, along, waits (beside the lane), full (the one at the pipe will be full there), starts (s
--- from now the row begins), next (a later row), most (it may wait that far on; mostLate: if it is not there before they
--- come into the row), latest (s after the row has begun) }
local function places(crew, k, i, cut)
    local D, rows, v = Alone.DEFAULTS, crew.rows.rows, crew.chopperWay.speed
    local out = {}
    local own = crew.models[k]
    if not crew.lead then
        local last = crew.rows:place(k, crew.fills[k], cut - crew.rows.headerFront) - D.comesIn
        for _, back in ipairs({ 0, 15, 40 }) do out[#out + 1] = { row = i, along = last - back } end
        if last > D.behindFrom then out[#out + 1] = { row = i, along = D.behindFrom } end
        return out
    end
    local lead = crew.models[crew.second or crew.lead]
    local W = crew.rows.D
    local over = W.waitsOn + W.waitsIn + 1
    local gap, up = behind(lead, own, 0), crew.followSpeed or require("team.RowTeam").DEFAULTS.followSpeed
    local capacity = crew.models[crew.lead].trailerSpec.load.capacity
    local litres = (D.fullAt - crew.fills[crew.lead]) * capacity
    local starts = -cut / v
    for j = i, min(i + D.rowsAhead, #rows) do
        local r = rows[j]
        local perMetre = r.pass.width * crew.litres
        local from = j == i and cut or 0
        local full = from + litres / perMetre           -- (m of it cut when the one at the pipe is full)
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
                        out[#out + 1] = { row = j, along = on, waits = true, starts = starts, most = most, next = j > i,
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
                if not crew.ends or place - back + 2 <= r.length - W.stopsBefore then
                    out[#out + 1] = { row = j, along = place - back, starts = starts, next = j > i, full = full, gap = gap }
                end
            end
        end
        litres = litres - (r.length - from) * perMetre
        if litres <= 0 then break end
        starts = starts + r.length / v + D.turnTakes
    end
    return out
end

--- would it be where the crew turns into row j, on its way there (trace), when they do or shortly before
local function meetsTurn(crew, j, starts, trace)
    local D, c = Alone.DEFAULTS, crew:turnPlace(j - 1)
    local from = max(0, starts - D.turnTakes - D.beforeTurn)
    for n = math.floor(from / Round.DEFAULTS.checkEvery) + 1, #trace do
        local p = trace[n]
        if (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 < c.r ^ 2 or (p.tx - c.x) ^ 2 + (p.tz - c.z) ^ 2 < (c.r + 5) ^ 2 then return true end
    end
    return false
end

--- is unloader k in time for a place, as long as its way there takes; or where else along the row it would be
local function inTime(crew, p, seconds, trace)
    local D, v = Alone.DEFAULTS, crew.chopperWay.speed
    if p.waits then
        local early = p.starts + p.along / v - D.inTime - seconds
        if p.next and crew.ends then return min(early, p.starts - D.turnTakes - D.beforeTurn - seconds) >= 0 end
        if p.next then
            return early >= 0 and (p.along <= p.mostLate or seconds + D.inTime <= p.starts)
                    and not meetsTurn(crew, p.row, p.starts, trace)
        end
        if early >= 0 then return true end
        local on = p.along - early / (1 / v - 1 / require("team.RowTeam").DEFAULTS.followSpeed) + 2
        return false, on <= p.most and on or nil
    end
    if not p.latest and not p.full then return true end
    if p.full and crew.ends then
        -- (s after the row has begun it is there; the one at the pipe has gone by there then, or is full and gone)
        local there = seconds - p.starts
        local most = there * v - p.gap - D.clearBehind
        if there * v >= p.full + D.inTime * v or there >= D.after and p.along <= most then return true end
        if most >= D.behindFrom and most < p.along then return false, most end
        return false, nil, true
    end
    -- (not there before them: it would stand in the way of everybody; a little later, then)
    if p.next and seconds < p.starts + D.after then return false, nil, true end
    return p.full or seconds - p.starts <= p.latest
end

function Alone.send(crew, k, i, cut)
    -- (several crews: on lanes round the field and let in at its ends one after the other, team.Ends)
    local rows, others = crew.rows, not crew.ends and crew:onTheirWays(i, cut, k) or {}
    local met = false
    for n, p in ipairs(places(crew, k, i, cut)) do
        -- (too late for it once is too late for it as long as the chopper is in this row: not worked out again)
        local key = string.format("%d %d %d %s %s %s", k, i, p.row, p.waits and n or "-", tostring(p.full), tostring(crew.lead))
        local standsStill = rows.units[k].stands ~= nil
        for _ = 1, 3 do
            if crew.tooLate[key] and not standsStill then break end
            local w, others_ = rows:wayBack(k, p.row, p.along, rows.rows[i].pass.standing, p.waits, others)
            met = met or others_ == true
            if not w then break end
            local ok, on, early = inTime(crew, p, w.seconds, w.trace)
            if early then break end
            if ok then
                rows:takeBack(k, w)
                crew.called = { k = k, row = p.row, along = p.along, waits = p.waits,
                                holds = p.full and crew.ends and p.gap + Alone.DEFAULTS.clearBehind or nil }
                crew.state[k] = "coming"
                crew:newWay(k)
                return true
            end
            if not on then crew.tooLate[key] = true; break end
            p.along = on
        end
    end
    if crew.lead or met then return "later" end
    return nil, "no way back to the chopper"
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
    return (v.x - G.x) ^ 2 + (v.z - G.z) ^ 2 > 30 ^ 2
end

--- where it stands now as the beginning of another way
local function from(crew, k)
    local v, G = crew.rigs[k], crew.field.gate
    local on = (v.x - G.x) * math.sin(G.yaw) + (v.z - G.z) * math.cos(G.yaw)
    if on > 0 then
        -- on the road: in its lane before the gate, else not yet
        local aside = (v.x - G.x) * math.cos(G.yaw) - (v.z - G.z) * math.sin(G.yaw)
        if abs(aside - Round.DEFAULTS.roadLane) > 0.6 or math.cos(v.yaw - G.yaw) > -Alone.DEFAULTS.aligned
                or on < 8 or on > Round.DEFAULTS.yard - 22 then return nil end
    end
    local d, course = crew.rigDrivers[k], crew.ways[k].course
    local last = #course.sections
    return { pose = { x = v.x, z = v.z, yaw = v.yaw }, road = on > 0, section = min(d:sectionIndex(), last),
             s = d:isFinished() and course.sections[last].length or d.s or 0 }
end

--- has the place it is to join them at become none
local function isStale(crew, i, cut)
    local c = crew.called
    local k = c.k
    if c.row < i then return true end
    if c.row > i or crew.turning then return false end
    local r = crew.rows.rows[i]
    if not crew.lead then
        -- (beyond the place at the pipe of the standing chopper: it cannot back up to it)
        return r.enters[k] > crew.rows:place(k, crew.fills[k], cut - crew.rows.headerFront) + 3
    end
    return false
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
            local place = crew.rows:place(k, crew.fills[k], cut - crew.rows.headerFront)
            -- (the chopper stands close to the end of the row: the way of one alone ends before that)
            if crew.rows:reachesTo(i, k, place + D.beyond, crew.rigDrivers[k]:isFinished()) then
                crew:newWay(k)
                here = crew:alongRow(k, i)
            end
            if here > place - 6 and crew:onLane(k, r) then crew:joins(k, i, cut); return end
        elseif crew.beside and not crew.second and here >= r.enters[k] then
            local ahead = crew:alongRow(crew.lead, i) - here
            local rest = (r.length - cut) * r.pass.width * crew.litres / crew.models[crew.lead].trailerSpec.load.capacity
            -- (c.noRoom: worked out with it already, there is no way round for the two of them together)
            if c.noRoom ~= i and ahead > 0 and ahead < behind(crew.models[crew.lead], crew.models[k], crew.chopper.speed) + D.upTo
                    and (r.length - cut > D.lastPlace or crew.fills[crew.lead] + rest > D.fullAt) then
                crew:joins(k, i, cut)
                return
            end
        end
    end
    c.stale = c.taken or isStale(crew, i, cut)
    if not c.stale then c.tries = nil; return end
    if crew.rigDrivers[k]:isFinished() and not isStraight(v) and u.ends and abs(v.speed) < 0.02 and not crew.turning and intoRow
            and crew.rows:reachesTo(u.ends.row, k, u.ends.along + D.straightens, true) then
        crew:newWay(k)
        return
    end
    if abs(v.speed) > 0.02 or not isClear(crew, k) or crew.time < (c.again or 0) or crew.turning or not intoRow then return end
    c.again = crew.time + D.again
    u.stands = from(crew, k)
    if not u.stands then return end
    local road = u.stands.road
    if not crew:isNeeded(i, cut) or Alone.send(crew, k, i, cut) ~= true then
        c.tries = (c.tries or 0) + 1
        if c.tries >= D.tries and not road and crew.rows:goesHomeFrom(k) then
            crew.called, crew.state[k] = nil, "leaving"
            crew:newWay(k)
        end
        u.stands = nil
    end
end

function Alone.speed(crew, i, along)
    local R, c = require("team.RowTeam").DEFAULTS, crew.called
    local k = c.k
    local v, rows = crew.rigs[k], crew.rows.rows
    local most = R.followSpeed
    local function upTo(room) return Beside.stopWithin(room, v.deceleration, 1) end
    -- (it stops where it can set off another way from)
    if c.stale then return isClear(crew, k) and from(crew, k) and 0 or most end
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
            most = min(R.followSpeed, upTo(crew.rows:place(k, crew.fills[k], along - Beside.DEFAULTS.back) - crew:alongRow(k, i)))
        end
    end
    return most
end

return Alone
