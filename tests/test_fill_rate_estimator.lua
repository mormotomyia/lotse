--[[
How fast does the harvester fill its unloader right now?

Input: samples (time in s, cumulative harvested litres), in time order.
Output: rate() = litres per second over the last `window` seconds (default 20 s);
        with less data than that, the average since the first sample; nil without at least two samples.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/FillRateEstimator.lua")

--- feed samples every second from `fromT` to `toT` at `litresPerSecond`, continuing from `startLitres`
local function feed(est, fromT, toT, litresPerSecond, startLitres)
    local litres = startLitres or 0
    for t = fromT, toT do
        est:add(t, litres + (t - fromT) * litresPerSecond)
    end
    return litres + (toT - fromT) * litresPerSecond
end

TestFillRateEstimator = {}

function TestFillRateEstimator:testNoDataNoRate()
    local est = FillRateEstimator.new()
    lu.assertNil(est:rate())
    est:add(0, 0)
    lu.assertNil(est:rate())
    est:add(0, 10)    -- no time has passed yet
    lu.assertNil(est:rate())
end

function TestFillRateEstimator:testShortlyAfterStartTheAverageSinceStart()
    local est = FillRateEstimator.new()
    est:add(0, 0)
    est:add(1, 40)
    est:add(2, 100)
    lu.assertAlmostEquals(est:rate(), 50, 1e-9)
end

function TestFillRateEstimator:testSteadyRateOverTheWindow()
    local est = FillRateEstimator.new()
    feed(est, 0, 20, 200)
    lu.assertAlmostEquals(est:rate(), 200, 1e-9)
end

function TestFillRateEstimator:testOnlyTheLastWindowCounts()
    local est = FillRateEstimator.new()
    local litres = feed(est, 0, 30, 100)
    feed(est, 30, 50, 200, litres)
    lu.assertAlmostEquals(est:rate(), 200, 1e-9)
end

function TestFillRateEstimator:testTheWindowAveragesWhatHappenedInIt()
    local est = FillRateEstimator.new()
    local litres = feed(est, 0, 30, 100)
    feed(est, 30, 40, 300, litres)
    -- last 20 s: 10 s at 100 l/s and 10 s at 300 l/s
    lu.assertAlmostEquals(est:rate(), 200, 1e-9)
end

function TestFillRateEstimator:testWindowCanBeSet()
    local est = FillRateEstimator.new({ window = 10 })
    local litres = feed(est, 0, 30, 100)
    feed(est, 30, 40, 300, litres)
    lu.assertAlmostEquals(est:rate(), 300, 1e-9)
end

function TestFillRateEstimator:testDefaultWindowIs20Seconds()
    lu.assertEquals(FillRateEstimator.DEFAULTS.window, 20)
end

function TestFillRateEstimator:testOldSamplesAreDropped()
    local est = FillRateEstimator.new()
    feed(est, 0, 1000, 100)
    lu.assertTrue(#est.samples <= 22, "kept " .. #est.samples .. " samples")
    lu.assertAlmostEquals(est:rate(), 100, 1e-9)
end
