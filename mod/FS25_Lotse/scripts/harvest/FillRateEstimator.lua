--[[
FS25_Lotse - FillRateEstimator
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Measures how fast the harvester fills its unloader: litres per second over the last `window` seconds,
from samples of (time, cumulative harvested litres). With less data than the window: the average since
the first sample. Pure logic, no engine calls; feeds harvester.fillRate of the UnloaderCoordinator.
Behaviour: tests/test_fill_rate_estimator.lua, features/unloader_handover.feature.
]]

FillRateEstimator = {}
FillRateEstimator.__index = FillRateEstimator

FillRateEstimator.DEFAULTS = {
    window = 20,    -- s
}

function FillRateEstimator.new(params)
    local self = setmetatable({}, FillRateEstimator)
    self.window = (params and params.window) or FillRateEstimator.DEFAULTS.window
    self.samples = {}
    return self
end

---@param time number s
---@param litres number cumulative harvested litres
function FillRateEstimator:add(time, litres)
    table.insert(self.samples, { t = time, l = litres })
    -- keep one sample at or before the start of the window, drop everything older
    local startOfWindow = time - self.window
    while #self.samples > 2 and self.samples[2].t <= startOfWindow do
        table.remove(self.samples, 1)
    end
end

---@return number|nil litres per second
function FillRateEstimator:rate()
    local n = #self.samples
    if n < 2 then
        return nil
    end
    local first, last = self.samples[1], self.samples[n]
    local dt = last.t - first.t
    if dt <= 0 then
        return nil
    end
    return (last.l - first.l) / dt
end
