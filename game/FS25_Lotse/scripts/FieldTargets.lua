--[[
FS25_Lotse - FieldTargets
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A destination in the running AutoDrive on each part of a field, with its way from and to the road, in a folder of their own
(features/field_targets.feature). network.FieldTargets decides which and where; Lotse.Network does it. Not with several players.
drive-lab/tests/test_game_field_targets.lua.

  Lotse.FieldTargets.load(made)     the map comes; made: those of the savegame (nil: none)
  Lotse.FieldTargets.made() -> { { name, x, z, points, joins } ... } (as network.FieldTargets has them)     those the Lotse has made and not deleted again, for the savegame
  Lotse.FieldTargets.look()         the fields (Lotse.FieldReader.fields) are there anew: look what is to be done
  Lotse.FieldTargets.update(dt)     each frame (s)
]]

local FieldTargets = {}
Lotse.FieldTargets = FieldTargets

local PER_FRAME = 400       -- units of team.Thinking a frame, beside everything else
-- after something was done it looks once more whether all is as it should be (s later, so many times at most): what is of no use any
-- more goes first, then the new ones are made; and in between the player may have changed AutoDrive's network
local AGAIN, MOST = 1, 4

local made, job, wait, left, said = {}, nil, 0, 0, ""

function FieldTargets.load(saved) made, job, wait, left, said = saved or {}, nil, 0, 0, "" end

function FieldTargets.made() return made end

function FieldTargets.look() job, wait, left = nil, 0, MOST end

local function start()
    local graph = Lotse.Network.graph(true)
    if graph == nil then return nil end
    local q = { made = made, isFree = Lotse.FieldReader.isFree, nameOf = function(field) return Lotse.Office.say({ "fieldTarget", field.name }) end }
    local fields = Lotse.FieldReader.fields()
    local thinking = Lotse.require("team.Thinking").new({ most = PER_FRAME, perSecond = PER_FRAME * 60 })
    -- (the module begins the job: what is begun here could not wait for the next frame, game/convert/convert.lua)
    return { graph = graph, thinking = thinking, work = Lotse.require("network.FieldTargets").start(thinking, graph, fields, q) }
end

function FieldTargets.update(dt)
    if g_server == nil or g_currentMission.missionDynamicInfo.isMultiplayer then return end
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
        print("FS25_Lotse: no destination in AutoDrive for " .. without .. ": no road along the field, or no room for a way from there")
    end
    said = without
end
