--[[
FS25_Lotse - FieldTargets
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A destination in the running AutoDrive for each part of a field, in a folder of their own (features/field_targets.feature).
network.FieldTargets decides which; Lotse.Network does it. Only whoever hosts the game.
drive-lab/tests/test_game_field_targets.lua.

  Lotse.FieldTargets.load(made)     the map comes; made: those of the savegame (nil: none)
  Lotse.FieldTargets.made() -> { { name, x, z } ... }     those the Lotse has made and not deleted again, for the savegame
  Lotse.FieldTargets.look()         the fields (Lotse.FieldReader.fields) are there anew: look what is to be done
  Lotse.FieldTargets.update(dt)     each frame (s)
]]

local FieldTargets = {}
Lotse.FieldTargets = FieldTargets

local PER_FRAME = 400       -- units of team.Thinking a frame, beside everything else
-- after something was done it looks once more whether all is as it should be (s later, so many times at most): in between the
-- player may have changed AutoDrive's list, or AutoDrive has not done it yet
local AGAIN, MOST = 1, 3

local made, job, wait, left, said = {}, nil, 0, 0, ""

function FieldTargets.load(saved) made, job, wait, left, said = saved or {}, nil, 0, 0, "" end

function FieldTargets.made() return made end

function FieldTargets.look() job, wait, left = nil, 0, MOST end

local function start()
    local graph = Lotse.Network.graph()
    if graph == nil then return nil end
    local q = { made = made, nameOf = function(field) return Lotse.Office.say({ "fieldTarget", field.name }) end }
    local fields = Lotse.FieldReader.fields()
    local thinking = Lotse.require("team.Thinking").new({ most = PER_FRAME, perSecond = PER_FRAME * 60 })
    local plan = Lotse.require("network.FieldTargets").plan
    return { graph = graph, thinking = thinking, work = thinking:start(function() return plan(graph, fields, q) end) }
end

function FieldTargets.update(dt)
    if g_server == nil then return end
    if job == nil then
        wait = wait - dt
        if left == 0 or wait > 0 then return end
        left, job = left - 1, start()
        if job == nil then left = 0 return end
    end
    job.thinking:run(dt)
    if not job.work.done then return end
    local graph, plan = job.graph, job.work.result[1]
    job, wait = nil, AGAIN
    if plan.changes then
        if not Lotse.Network.change(graph, plan) then return end
    else
        left = 0
    end
    made = plan.made
    local without = table.concat(plan.without, ", ")
    if without ~= "" and without ~= said then
        print("FS25_Lotse: no destination in AutoDrive for " .. without .. ": no road near the field that AutoDrive gets to and away from")
    end
    said = without
end
