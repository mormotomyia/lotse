--[[
FS25_Lotse - DriveSim (test helper)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Closed loop for the driver tests: driver:update(dt, pose) -> command -> SimVehicle:step(dt, command).
]]

DriveSim = {}

---@param driver table HarvesterDriver
---@param vehicle table SimVehicle
---@param opts table|nil dt (s, default 0.05), maxTime (s, default 600),
---       onStep(t, pose, cmd, state) called every step, return true to stop
---@return table {time, finished, steps}
function DriveSim.run(driver, vehicle, opts)
    opts = opts or {}
    local dt = opts.dt or 0.05
    local maxTime = opts.maxTime or 600
    local t, steps = 0, 0
    while t < maxTime do
        local pose = vehicle:getPose()
        local cmd = driver:update(dt, pose)
        if opts.onStep and opts.onStep(t, pose, cmd, driver:getState()) then
            break
        end
        if cmd.finished and pose.speed == 0 then
            break
        end
        vehicle:step(dt, cmd)
        t = t + dt
        steps = steps + 1
    end
    return { time = t, finished = driver:isFinished(), steps = steps }
end
