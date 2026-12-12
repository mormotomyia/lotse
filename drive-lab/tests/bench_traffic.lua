--[[
The mod's time per frame (Traffic and the drivers, not the physics) for 50 vehicles in the lab, on autopilot. Moved
from tests/test_traffic.lua TestTrafficLoad (2026-12-12); rule A and no touching for the same load stay there.
The user's lab budgets: level 0 for all 50 <= 0.5 ms, level 1's work <= 0.5 ms; the total for this load <= 1 ms (the
budget TestTrafficLoad had).
]]
local Lab = require("Lab")
local loadChallenge = dofile(LAB .. "/tests/fixture_traffic_load.lua")

local function modTime(opts)
    return Lab.runMany(loadChallenge(), opts).metrics.modTime
end

Bench.add {
    name = "50 vehicles: level 0, level 1's work, total",
    from = "test_traffic.lua TestTrafficLoad.testFiftyVehiclesWithinTheModsTimeBudget",
    warmup = 1,
    runs = 3,
    -- one sample: the run as it comes (some vehicles in level 1) and the same with all in level 0, in turns
    run = function()
        local m = modTime({ timing = true, judge = "light" })
        local m0 = modTime({ timing = true, judge = "light", trafficParams = { maxLevel = 0 } })
        return { total = m.perFrame, level0 = m0.perFrame, level1 = m.level1, checks = m.checksPerFrame }
    end,
    budgets = {
        { what = "all 50 in level 0", unit = "ms", value = function(s) return s.level0 end, max = 0.5 },
        { what = "level 1's work (total - all in level 0)", unit = "ms",
          value = function(s) return s.total - s.level0 end, max = 0.5 },
        { what = "total per frame", unit = "ms", value = function(s) return s.total end, max = 1 },
        { what = "in level 1 on average", value = function(s) return s.level1 end },
        { what = "checks per frame", value = function(s) return s.checks end },
    },
}

--- every frame all 50 change level (0 <-> 1), or the same number stay in level 1
local function switching(storm)
    return Lab.runMany(loadChallenge(), { timing = true, judge = "light", beforeTraffic = function(_, traffic)
        for id = 1, traffic:count() do
            if storm then
                traffic:setLevel(id, traffic:level(id) == 1 and 0 or 1)
            else
                traffic:setLevel(id, id % 2)
            end
        end
    end }).metrics.modTime
end

Bench.add {
    name = "50 vehicles: a switch storm costs nothing",
    from = "test_traffic.lua TestTrafficLoad.testASwitchStormCostsNothing",
    warmup = 1,
    runs = 3,
    run = function()
        local steady, storm = switching(false), switching(true)
        return { steady = steady.perFrame, storm = storm.perFrame, steadyLevel1 = steady.level1,
                 stormLevel1 = storm.level1 }
    end,
    budgets = {
        { what = "switch storm (budget: steady x 1.25 + 0.02)", unit = "ms", value = function(s) return s.storm end,
          max = function(best) return best.steady * 1.25 + 0.02 end },
        { what = "steady, the same number in level 1", unit = "ms", value = function(s) return s.steady end },
        { what = "in level 1 on average (storm)", value = function(s) return s.stormLevel1 end },
        { what = "in level 1 on average (steady)", value = function(s) return s.steadyLevel1 end },
    },
}
