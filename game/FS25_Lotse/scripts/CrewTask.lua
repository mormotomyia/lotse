--[[
FS25_Lotse - CrewTask
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What a helper of the game does for one rig of a crew: every frame it steers and drives as the crew has said (rig.command,
work.Crews in Main:update), with Controls; nil: it stands. The machines are the crew's (Crew: read, apply). Server only.
drive-lab/tests/test_game_crew.lua.
]]

LotseCrewTask = {}
local LotseCrewTask_mt = Class(LotseCrewTask, AITask)

function LotseCrewTask.new(isServer, job, customMt)
    return AITask.new(isServer, job, customMt or LotseCrewTask_mt)
end

function LotseCrewTask:setRig(vehicle, rig)
    self.vehicle, self.rig = vehicle, rig
end

function LotseCrewTask:update(dt)
    if not self.isServer or not self.isRunning or self.rig == nil then return end
    Lotse.Controls.apply(self.rig.game.reader, dt, self.rig.command or Lotse.Crew.STAND)
end

function LotseCrewTask:stop(wasJobStopped)
    LotseCrewTask:superClass().stop(self, wasJobStopped)
    if self.isServer and self.vehicle ~= nil then Lotse.Controls.release(self.vehicle) end
end
