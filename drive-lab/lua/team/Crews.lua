--[[
drive-lab - team.Crews (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Several choppers on one field, a bed each, and one pool of unloaders (features/several_choppers.feature). Each chopper and
its unloaders drive as ever (team.RowTeam); team.Ends says who may go where at the ends of the field. An unloader that is
empty in the yard goes to the chopper that needs one next: the one without a next one whose wagon is full first.

Crews.new(teams (team.RowTeam, by bed from +x on, all with the same pool), field (the whole one: world.CropField))
crews:update(fills (by unloader), dt) -> the choppers' speeds (by team), the unloaders' (by unloader)
]]
local Ends = require("team.Ends")

local Crews = {}
Crews.__index = Crews

function Crews.new(teams, field)
    local self = setmetatable({}, Crews)
    self.teams, self.pool, self.ends = teams, teams[1].pool, Ends.new(field, teams)
    self.speeds = {}
    for _, team in ipairs(teams) do team.ends = self.ends end
    return self
end

--- s until the wagon at a team's pipe is full; less than none: nobody is at it
local function fullIn(team, fills)
    local k = team.lead
    if not k then return -1 end
    local r = team.rows.rows[team.row]
    return (1 - fills[k]) * team.models[k].trailerSpec.load.capacity / (r.pass.width * team.litres * team.chopperWay.speed)
end

--- who works for whom: whoever has come to the yard belongs to nobody any more, an empty one to whoever needs it next
function Crews:assign(fills)
    local pool = self.pool
    for k, state in pairs(pool.state) do
        if state ~= "yard" and state ~= "road" then
            pool.called[k] = nil
        elseif pool.owner[k] and (not pool.called[k] or pool.owner[k].over
                or state == "road" and not pool.owner[k]:isNeeded(pool.owner[k].row, pool.owner[k].cut)) then
            pool.owner[k], pool.called[k] = nil, nil
        end
    end
    for k, state in ipairs(pool.state) do
        if (state == "yard" and pool.drivers[k]:isFinished() or state == "road") and not pool.owner[k] and fills[k] <= 0.001
                and (not pool.trips or pool.trips:isNext(k)) then
            local best, soonest
            for _, team in ipairs(self.teams) do
                if team:needsOne() then
                    local t = fullIn(team, fills)
                    if not best or t < soonest then best, soonest = team, t end
                end
            end
            if best then
                pool.owner[k], pool.called[k] = best, true
                best:takes(k)
            end
        end
    end
end

--- the unloader that stands in the way of one a chopper waits for, and is not needed yet itself, does that one's job
function Crews:changeJobs()
    local rigs = self.pool.rigs
    for _, urgent in ipairs(self.teams) do
        local c = urgent.called
        if c and not urgent.lead and not urgent.turning and not urgent.over and math.abs(rigs[c.k].speed) < 0.05 then
            local way = urgent:restOfWay(c.k)
            for _, other in ipairs(self.teams) do
                local o = other.called
                -- (or it is not let in where the other one is: its crew stands right there at the end of the field)
                local waits = o and (other.lead or self.ends and self.ends:stops(other, o.k) and not self.ends:stops(urgent, c.k))
                if o and other ~= urgent and waits and math.abs(rigs[o.k].speed) < 0.05 then
                    local v = rigs[o.k]
                    for m = 1, math.min(#way, 25) do
                        if (way[m].x - v.x) ^ 2 + (way[m].z - v.z) ^ 2 < 16 then
                            urgent:looksNoMore(c.k)
                            other:looksNoMore(o.k)
                            self.pool.owner[c.k], self.pool.owner[o.k] = other, urgent
                            urgent:takesOver(o.k)
                            other:takesOver(c.k)
                            return
                        end
                    end
                end
            end
        end
    end
end

function Crews:update(fills, dt)
    self.pool.thinking:run(dt)
    self:assign(fills)
    if self.pool.trips then self.pool.trips:update(dt, fills) end
    self:changeJobs()
    self.ends:update(dt)
    for i, team in ipairs(self.teams) do self.speeds[i] = team:update(fills, dt) end
    return self.speeds, self.pool.speeds
end

--- who is where, does what and may not go on, in lines: for the log when nobody moves any more
function Crews:explain()
    local out = {}
    local function add(...) out[#out + 1] = string.format(...) end
    local function name(k) return k and string.char(64 + k) or "-" end
    local function metres(m) return m < math.huge and string.format("%.0f m", m) or "free" end
    for _, t in ipairs(self.teams) do
        local row = t.rows.rows[t.row]
        add("  H%d at %.0f %.0f in row %d, %s; at the end of its row %s, on its way %s; at the pipe %s, next %s%s", t.bed, t.chopper.x,
            t.chopper.z, t.row, t.over and "done" or t.beside and "harvests" or t.turning and "turns" or "stands",
            self.ends:holds(t) and "held" or "free", metres(self.ends:room(t, "chopper")), name(t.lead), name(t.second),
            t.stuck and "; " .. t.stuck or "")
        for k, v in ipairs(t.rigs) do
            if t:owns(k) then
                local s = {}
                local c = t.called
                if c and c.k == k then
                    s[#s + 1] = string.format("alone, to join them in row %d at %.0f%s%s", c.row, c.along, c.waits and ", waits there" or "",
                            c.stale and ", but they are not there any more" or "")
                end
                if t.ending[k] then s[#s + 1] = "goes home from its end" end
                if row.enters[k] then s[#s + 1] = string.format("%.0f along the row, comes in at %.0f", t:alongRow(k, t.row), row.enters[k]) end
                if t:doing(k) ~= "yard" then
                    local way, w = t:restOfWay(k), {}
                    for m = 1, #way, math.max(1, math.floor(#way / 8)) do w[#w + 1] = string.format("%.0f,%.0f", way[m].x, way[m].z) end
                    s[#s + 1] = "way " .. table.concat(w, " ")
                end
                add("     %s %s at %.0f %.0f yaw %.0f, may drive %.1f m/s, %s; %s", name(k), t:doing(k), v.x, v.z,
                    math.deg(v.yaw) % 360, self.pool.speeds[k] or -1, metres(self.ends:room(t, k)), table.concat(s, "; "))
            end
        end
    end
    for n, E in pairs(self.ends.ends) do
        local s = {}
        for c in pairs(E.crews) do s[#s + 1] = "H" .. c.bed end
        for k in pairs(E.others) do s[#s + 1] = name(k) end
        for b, c in pairs(E.zones) do s[#s + 1] = string.format("strip %d is H%d's", b, c.bed) end
        add("  %s: %s", n, table.concat(s, ", "))
    end
    return table.concat(out, "\n")
end

return Crews
