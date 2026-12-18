local lu = require("luaunit")
local Engine = require("engine")

local PROBE_FILE = ROOT .. "/probe/FS25_PerfProbe/PerfProbe.lua"

---------------------------------------------------------------------------
-- fake AutoDrive / Courseplay mod environments
---------------------------------------------------------------------------
local function makeAutoDrive()
    local env = {}
    env.AutoDrive = {}
    function env.AutoDrive:update(dt)
        Engine.advance(2)
    end
    env.ADScheduler = { stepsPerFrame = 4, pathFinderVehicles = {} }
    function env.ADScheduler:update(dt)
    end
    env.ADPathCalculator = {}
    function env.ADPathCalculator:GetPath(a, b)
        Engine.advance(5)
        return { a, b }, "second", nil
    end
    env.PathFinderModule = {}
    function env.PathFinderModule:startPathPlanningTo(target)
        self.isFinished, self.smoothDone, self.steps = false, false, 0
    end
    function env.PathFinderModule:startPathPlanningToPipe(combine)
        -- like AutoDrive: the specific start calls the generic one
        self:startPathPlanningTo(combine)
    end
    function env.PathFinderModule:update(dt)
        self.delayTime = math.max(0, (self.delayTime or 0) - dt)
        if self.delayTime > 0 then
            return
        end
        Engine.advance(1)
        self.steps = self.steps + 1
        if self.steps >= self.finishAfter then
            self.isFinished, self.smoothDone = true, true
            self.wayPoints = { 1, 2, 3 }
        end
    end
    function env.PathFinderModule:abort()
        self.isFinished = true
    end
    function env.PathFinderModule:checkGridCell(cell)
        return true
    end
    return env
end

local function makeCourseplay()
    local env = {}
    env.PathfinderController = {}
    function env.PathfinderController:update(dt)
        if self.pathfinder then
            local result = self.pathfinder:resume()
            if result.done then
                self.pathfinder = nil
            end
        end
    end
    -- a pathfinder that needs `slices` calls and uses `sliceMs` per call
    env.HybridAStar = {}
    env.HybridAStar.__index = env.HybridAStar
    function env.HybridAStar:start()
        self.calls = 0
        return self:resume()
    end
    function env.HybridAStar:resume()
        Engine.advance(self.sliceMs)
        self.calls = self.calls + 1
        self.iterations = self.calls * 100
        if self.calls >= self.slices then
            return { done = true, path = { 1, 2, 3, 4 } }
        end
        return { done = false }
    end
    return env
end

local function newCpPathfinder(env, slices, sliceMs)
    return setmetatable({ slices = slices, sliceMs = sliceMs, vehicle = { id = 7 } }, env.HybridAStar)
end

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------
local function loadProbe()
    PerfProbe = nil
    PerfBreakdown = nil   -- these tests cover PerfProbe alone
    dofile(PROBE_FILE)
    return PerfProbe
end

--- log lines of one record type, split into fields (without the "[PerfProbe] " prefix)
local function records(kind)
    local res = {}
    for _, line in ipairs(Engine.output) do
        local body = line:match("^%[PerfProbe%] (.*)$")
        if body and body:sub(1, #kind + 1) == kind .. ";" then
            local fields = {}
            for f in (body .. ";"):gmatch("([^;]*);") do
                fields[#fields + 1] = f
            end
            table.insert(res, fields)
        end
    end
    return res
end

--- one frame of `ms` milliseconds; work() runs inside the frame and may advance the clock
local function frame(probe, ms, work)
    local start = Engine.now
    if work then
        work()
    end
    assert(Engine.now - start <= ms, "work took longer than the frame")
    Engine.now = start + ms
    probe:update(ms)
end

local function stat(probe, label)
    return probe.stats[label]
end

---------------------------------------------------------------------------
TestPerfProbe = {}

function TestPerfProbe:setUp()
    Engine.reset()
    _G.FS25_AutoDrive = makeAutoDrive()
    _G.FS25_Courseplay = makeCourseplay()
    self.ad = _G.FS25_AutoDrive
    self.cp = _G.FS25_Courseplay
    self.origAdUpdate = self.ad.AutoDrive.update
    self.probe = loadProbe()
    self.probe:loadMap("TestMap")
    frame(self.probe, 16)   -- first update only sets the frame start
end

function TestPerfProbe:tearDown()
    Engine.restore()
    _G.FS25_AutoDrive = nil
    _G.FS25_Courseplay = nil
end

function TestPerfProbe:testRegistersAsModEventListener()
    lu.assertEquals(#Engine.listeners, 1)
    lu.assertIs(Engine.listeners[1], self.probe)
end

function TestPerfProbe:testWrappedFunctionKeepsAllReturnValues()
    local n = select("#", self.ad.ADPathCalculator:GetPath(1, 9))
    local path, second, third = self.ad.ADPathCalculator:GetPath(1, 9)
    lu.assertEquals(n, 3)
    lu.assertEquals(path, { 1, 9 })
    lu.assertEquals(second, "second")
    lu.assertNil(third)
end

function TestPerfProbe:testCountsCallsAndTime()
    frame(self.probe, 20, function()
        self.ad.ADPathCalculator:GetPath(1, 2)
        self.ad.ADPathCalculator:GetPath(1, 2)
    end)
    local s = stat(self.probe, "AD ADPathCalculator.GetPath")
    lu.assertEquals(s.calls, 2)
    lu.assertAlmostEquals(s.totalMs, 10, 1e-9)
    lu.assertAlmostEquals(s.maxMs, 5, 1e-9)
    lu.assertAlmostEquals(s.maxFrameMs, 10, 1e-9)
    lu.assertEquals(s.framesActive, 1)
end

function TestPerfProbe:testModTimePerFrameUsesOnlyTopLevelCalls()
    -- AutoDrive.update calls GetPath inside: the mod used 2 + 5 = 7 ms, not 2 + 5 + 5
    Engine.reset()
    local ad = makeAutoDrive()
    function ad.AutoDrive:update(dt)
        Engine.advance(2)
        ad.ADPathCalculator:GetPath(1, 2)   -- resolves to the wrapper at call time
    end
    _G.FS25_AutoDrive = ad
    _G.FS25_Courseplay = makeCourseplay()
    local probe = loadProbe()
    probe:loadMap("TestMap")
    frame(probe, 16)
    frame(probe, 20, function()
        ad.AutoDrive:update(16)
    end)
    lu.assertAlmostEquals(stat(probe, "AD AutoDrive.update").totalMs, 7, 1e-9)
    lu.assertAlmostEquals(stat(probe, "AD ADPathCalculator.GetPath").totalMs, 5, 1e-9)
    -- the window average must be 7 ms for AD in that frame, not 12
    Engine.output = {}
    frame(probe, 1000)
    local w = records("W")
    lu.assertEquals(#w, 1)
    -- fields: W;t;tag;frames;fps;avg;max;slow33;slow50;adAvg;adMax;...
    lu.assertEquals(w[1][4], "2")          -- two frames in the window
    lu.assertEquals(w[1][11], "7.00")      -- AD max per frame
end

function TestPerfProbe:testWindowLineSummarisesFrames()
    Engine.output = {}
    frame(self.probe, 500)
    frame(self.probe, 500)
    local w = records("W")
    lu.assertEquals(#w, 1)
    lu.assertEquals(w[1][3], "default")
    lu.assertEquals(w[1][4], "2")        -- frames
    lu.assertEquals(w[1][5], "2.0")      -- fps = 1000 / 500
    lu.assertEquals(w[1][6], "500.00")   -- avg frame ms
    lu.assertEquals(w[1][8], "2")        -- frames > 33 ms
    lu.assertEquals(w[1][14], "0")       -- AD pathfinder queue length
    lu.assertEquals(w[1][15], "4")       -- AD steps per frame
end

function TestPerfProbe:testSpikeLineNamesTheExpensiveFunction()
    Engine.output = {}
    frame(self.probe, 60, function()
        self.ad.ADPathCalculator:GetPath(1, 2)
    end)
    local s = records("S")
    lu.assertEquals(#s, 1)
    lu.assertEquals(s[1][4], "60.00")
    lu.assertStrContains(s[1][7], "AD ADPathCalculator.GetPath=5.00")
end

function TestPerfProbe:testNoSpikeForNormalFrame()
    Engine.output = {}
    frame(self.probe, 16, function()
        self.ad.AutoDrive:update(16)
    end)
    lu.assertEquals(#records("S"), 0)
end

function TestPerfProbe:testCourseplayPathfindingSession()
    local controller = setmetatable({}, { __index = self.cp.PathfinderController })
    local pf = newCpPathfinder(self.cp, 3, 4)
    Engine.output = {}
    frame(self.probe, 16, function()
        pf:start()
        controller.pathfinder = pf
    end)
    frame(self.probe, 16, function()
        controller:update(16)
    end)
    frame(self.probe, 16, function()
        controller:update(16)
    end)
    local p = records("P")
    lu.assertEquals(#p, 1)
    lu.assertEquals(p[1][4], "CP")
    lu.assertEquals(p[1][5], "HybridAStar")
    lu.assertEquals(p[1][8], "3")         -- frames
    lu.assertEquals(p[1][9], "12.00")     -- cpu ms = 3 slices * 4 ms
    lu.assertEquals(p[1][10], "4.00")     -- biggest slice
    lu.assertEquals(p[1][12], "path")
    lu.assertStrContains(p[1][13], "wp=4")
end

function TestPerfProbe:testAutoDrivePathfindingSessionCountsQueuedFrames()
    local pfm = setmetatable({ vehicle = { id = 3 }, finishAfter = 2 }, { __index = self.ad.PathFinderModule })
    Engine.output = {}
    frame(self.probe, 16, function()
        pfm:startPathPlanningToPipe({})
        pfm.delayTime = 40               -- scheduler pauses it for 3 frames
    end)
    for _ = 1, 5 do
        frame(self.probe, 16, function()
            pfm:update(16)
        end)
    end
    local p = records("P")
    lu.assertEquals(#p, 1)
    lu.assertEquals(p[1][4], "AD")
    lu.assertEquals(p[1][11], "2")        -- queued frames (delay 40 ms: 24 and 8 left after update)
    lu.assertEquals(p[1][8], "2")         -- frames with actual work
    lu.assertEquals(p[1][9], "2.00")      -- cpu ms
    lu.assertEquals(p[1][12], "path")
end

function TestPerfProbe:testNestedStartOpensOnlyOneSession()
    local pfm = setmetatable({ vehicle = { id = 3 }, finishAfter = 1 }, { __index = self.ad.PathFinderModule })
    Engine.output = {}
    frame(self.probe, 16, function()
        pfm:startPathPlanningToPipe({})
    end)
    frame(self.probe, 16, function()
        pfm:update(16)
    end)
    lu.assertEquals(#records("P"), 1)
    lu.assertEquals(records("P")[1][12], "path")
end

function TestPerfProbe:testAbortClosesSession()
    local pfm = setmetatable({ vehicle = { id = 3 }, finishAfter = 99 }, { __index = self.ad.PathFinderModule })
    Engine.output = {}
    frame(self.probe, 16, function()
        pfm:startPathPlanningTo({})
    end)
    frame(self.probe, 16, function()
        pfm:abort()
    end)
    lu.assertEquals(records("P")[1][12], "abort")
end

function TestPerfProbe:testDetailHooksOnlyWhenEnabled()
    local orig = self.ad.PathFinderModule.checkGridCell
    lu.assertFalse(self.probe.isWrapper[orig] == true)
    Engine.console("ppDetail")
    lu.assertTrue(self.probe.isWrapper[self.ad.PathFinderModule.checkGridCell] == true)
    Engine.console("ppDetail")
    lu.assertIs(self.ad.PathFinderModule.checkGridCell, orig)
end

function TestPerfProbe:testDeleteMapRestoresOriginalsAndRemovesCommands()
    lu.assertNotIs(self.ad.AutoDrive.update, self.origAdUpdate)
    self.probe:deleteMap()
    lu.assertIs(self.ad.AutoDrive.update, self.origAdUpdate)
    lu.assertNil(Engine.consoleCommands.ppTag)
    lu.assertTrue(#records("T") >= 1)
end

function TestPerfProbe:testMissingTargetsAreReported()
    local h = records("H")
    lu.assertTrue(#h >= 2)
    local missingLine = h[2]
    lu.assertEquals(missingLine[2], "missing")
    lu.assertStrContains(missingLine[3], "AD ADGraphManager.getPathTo")
end

function TestPerfProbe:testNeverCalledHooksAreListed()
    Engine.output = {}
    Engine.console("ppReport")
    local z = records("Z")
    lu.assertEquals(#z, 1)
    lu.assertStrContains(z[1][3], "AD ADScheduler.update")
end

function TestPerfProbe:testTagStartsNewSegmentAndResetsTotals()
    frame(self.probe, 16, function()
        self.ad.ADPathCalculator:GetPath(1, 2)
    end)
    Engine.output = {}
    Engine.console("ppTag", "cp", "feld")
    lu.assertEquals(self.probe.tag, "cp_feld")
    lu.assertEquals(stat(self.probe, "AD ADPathCalculator.GetPath").calls, 0)
    local t = records("T")
    lu.assertEquals(t[1][3], "default")   -- header of the closed segment
    lu.assertEquals(#records("M"), 1)
end

function TestPerfProbe:testErrorInHookedFunctionPropagatesAndCountersHeal()
    Engine.reset()
    local ad = makeAutoDrive()
    function ad.ADPathCalculator:GetPath()
        error("boom")
    end
    _G.FS25_AutoDrive = ad
    local probe = loadProbe()
    probe:loadMap("TestMap")
    frame(probe, 16)
    local ok, err = pcall(function()
        ad.ADPathCalculator:GetPath()
    end)
    lu.assertFalse(ok)
    lu.assertStrContains(tostring(err), "boom")
    lu.assertEquals(probe.depth.AD, 1)    -- left over by the error
    frame(probe, 16)
    lu.assertEquals(probe.depth.AD, 0)    -- healed at the next frame
end

function TestPerfProbe:testDisabledProbeDoesNotMeasure()
    Engine.console("ppEnable")
    frame(self.probe, 16, function()
        self.ad.ADPathCalculator:GetPath(1, 2)
    end)
    lu.assertEquals(stat(self.probe, "AD ADPathCalculator.GetPath").calls, 0)
end

function TestPerfProbe:testHudShowsWindowValues()
    frame(self.probe, 1000)
    self.probe:draw()
    lu.assertEquals(Engine.renderCalls, 3)
    Engine.console("ppHud")
    self.probe:draw()
    lu.assertEquals(Engine.renderCalls, 3)
end

function TestPerfProbe:testWorksWithoutAutoDriveAndCourseplay()
    Engine.reset()
    _G.FS25_AutoDrive = nil
    _G.FS25_Courseplay = nil
    local probe = loadProbe()
    probe:loadMap("TestMap")
    frame(probe, 16)
    frame(probe, 1000)
    lu.assertEquals(#records("W"), 1)
    local mods = records("I")[2]
    lu.assertEquals(mods[3], "FS25_AutoDrive=false")
end
