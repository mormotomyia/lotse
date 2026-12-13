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
        if state ~= "yard" then
            pool.called[k] = nil
        elseif pool.owner[k] and (not pool.called[k] or pool.owner[k].over) then
            pool.owner[k], pool.called[k] = nil, nil
        end
    end
    for k, state in ipairs(pool.state) do
        if state == "yard" and not pool.owner[k] and fills[k] <= 0.001 and pool.drivers[k]:isFinished() then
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

function Crews:update(fills, dt)
    self:assign(fills)
    self.ends:update(dt)
    for i, team in ipairs(self.teams) do self.speeds[i] = team:update(fills, dt) end
    return self.speeds, self.pool.speeds
end

return Crews
