--[[
The mod's time per frame in the roundabout (l3-1: 8 vehicles, all starting at once). Moved from
tests/test_right_of_way.lua TestRightOfWayScenarios.testTheModsTimePerFrameInTheRoundabout (2026-12-12); what the run
must show (everyone arrives, the ring never brakes, rule A) stays in testEightInTheRoundaboutAllStartingAtOnce.
]]
local Lab = require("Lab")
local Json = require("Json")

local function challenge(name)
    local f = assert(io.open(LAB .. "/challenges/" .. name .. ".json", "rb"))
    local c = Json.decode(f:read("*a"))
    f:close()
    return c
end

Bench.add {
    name = "roundabout l3-1 (8 vehicles): the mod's time per frame",
    from = "test_right_of_way.lua TestRightOfWayScenarios.testTheModsTimePerFrameInTheRoundabout",
    warmup = 1,
    runs = 5,
    run = function()
        -- (a fresh copy each run: the run may change the challenge it gets)
        local m = Lab.runMany(challenge("l3-1-kreisverkehr"), { timing = true, judge = "light" }).metrics.modTime
        return { perFrame = m.perFrame, checks = m.checksPerFrame }
    end,
    budgets = {
        { what = "per frame", unit = "ms", value = function(s) return s.perFrame end, max = 0.3 },
        { what = "checks per frame", value = function(s) return s.checks end },
    },
}
