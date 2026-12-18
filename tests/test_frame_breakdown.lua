-- Unit tests for probe/FS25_PerfProbe/FrameBreakdown.lua (the behaviour is in features/frame_breakdown.feature).
local lu = require("luaunit")
local Engine = require("engine")
local World = require("fsworld")

local TOL = 0.02

local function records(kind)
    local res = {}
    for _, line in ipairs(Engine.output) do
        local body = line:match("%[PerfProbe%] (.*)$")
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

local function closeFrame()
    World.idle = true
    World.frame(16)
    World.idle = false
end

local function start()
    PerfBreakdown, PerfProbe = nil, nil
    dofile(ROOT .. "/probe/FS25_PerfProbe/FrameBreakdown.lua")
    dofile(ROOT .. "/probe/FS25_PerfProbe/PerfProbe.lua")
    for _, l in ipairs(g_modEventListeners) do
        if l.loadMap ~= nil then
            l:loadMap("TestMap")
        end
    end
    return PerfBreakdown
end

local function stop()
    for _, l in ipairs(g_modEventListeners) do
        if l.deleteMap ~= nil then
            l:deleteMap()
        end
    end
end

TestFrameBreakdown = {}

function TestFrameBreakdown:setUp()
    World.reset()
end

function TestFrameBreakdown:tearDown()
    Engine.restore()
end

function TestFrameBreakdown:testSpecNamedWithModPrefixIsBookedToThatMod()
    local spec = World.newSpec("FS25_Hidden", "HiddenSpec", { onUpdate = 3 }, true)
    World.addVehicle({ name = "v", specs = { spec } })
    local B = start()
    World.frame(25)
    closeFrame()
    lu.assertAlmostEquals(B.bucketLastMs("mod:FS25_Hidden"), 3, TOL)
    lu.assertAlmostEquals(B.bucketLastMs("game:vehicles"), 0, TOL)
end

function TestFrameBreakdown:testOnlyGameSpecsCostNoExtraClockReadings()
    local spec = World.newSpec(nil, "Wheels", { onUpdate = 1 })
    local v = World.addVehicle({ name = "v", specs = { spec, spec, spec } })
    start()
    local before = Engine.timerReads
    SpecializationUtil.raiseEvent(v, "onUpdate", 16)
    lu.assertEquals(Engine.timerReads, before)
end

function TestFrameBreakdown:testConsecutiveSpecsOfOneModShareOneMeasurement()
    local a = World.newSpec("FS25_Mod", "A", { onUpdate = 1 })
    local b = World.newSpec("FS25_Mod", "B", { onUpdate = 1 })
    local v = World.addVehicle({ name = "v", specs = { a, b } })
    start()
    local before = Engine.timerReads
    SpecializationUtil.raiseEvent(v, "onUpdate", 16)
    lu.assertEquals(Engine.timerReads - before, 2)
end

function TestFrameBreakdown:testUntrackedEventsPassThrough()
    local spec = World.newSpec("FS25_Mod", "A", { onUpdate = 1 })
    spec.onLoad = function(object, x)
        spec.loaded = x
    end
    local v = World.addVehicle({ name = "v", specs = { spec } })
    v.eventListeners.onLoad = { spec }
    start()
    local before = Engine.timerReads
    SpecializationUtil.raiseEvent(v, "onLoad", 42)
    lu.assertEquals(spec.loaded, 42)
    lu.assertEquals(Engine.timerReads, before)
end

function TestFrameBreakdown:testUnknownEventKeepsTheGamesErrorMessage()
    local v = World.addVehicle({ name = "v" })
    v.eventListeners.onUpdate = nil
    start()
    Engine.output = {}
    SpecializationUtil.raiseEvent(v, "onUpdate", 16)
    lu.assertStrContains(Engine.output[1], 'Event "onUpdate" is not registered')
end

function TestFrameBreakdown:testPlaceableCodeIsBookedToGameAndMod()
    local spec = World.newSpec("FS25_Production", "ProdSpec", { onUpdate = 2 })
    World.addPlaceable({ specs = { spec }, gameMs = { update = 1 }, updated = true })
    local B = start()
    World.frame(25)
    closeFrame()
    lu.assertAlmostEquals(B.bucketLastMs("game:placeables"), 1, TOL)
    lu.assertAlmostEquals(B.bucketLastMs("mod:FS25_Production"), 2, TOL)
end

function TestFrameBreakdown:testGameSystemsGetTheirOwnBucket()
    g_currentMission.weather = setmetatable({ ms = 1.5 }, { __index = WeatherSystem })
    g_currentMission.gameMs = 1
    local B = start()
    World.frame(25)
    closeFrame()
    lu.assertAlmostEquals(B.bucketLastMs("game:WeatherSystem"), 1.5, TOL)
    lu.assertAlmostEquals(B.bucketLastMs("game:other"), 1, TOL)
end

function TestFrameBreakdown:testInheritedListenerFunctionIsRestoredToInherited()
    local base = { update = function(self, dt) end }
    local l = setmetatable({}, { __index = base })
    World.addMod("FS25_Inherit").Inherit = l
    addModEventListener(l)
    start()
    lu.assertNotNil(rawget(l, "update"))
    stop()
    lu.assertNil(rawget(l, "update"))
    lu.assertIs(l.update, base.update)
end

function TestFrameBreakdown:testListenerOfUnknownOwnerIsStillMeasured()
    local l = { update = function(self, dt)
        Engine.advance(2)
    end }
    addModEventListener(l)
    local B = start()
    World.frame(25)
    closeFrame()
    lu.assertAlmostEquals(B.bucketLastMs("mod:unknown"), 2, TOL)
end

function TestFrameBreakdown:testOwnCodeIsBookedToPerfProbe()
    local B = start()
    World.frame(25, function()
        -- PerfProbe's own update runs in every frame
    end)
    closeFrame()
    lu.assertNotNil(B.bucketLastMs("mod:FS25_PerfProbe"))
end

function TestFrameBreakdown:testWithoutMissionUpdateFramesAreTakenFromPerfProbesUpdate()
    -- a game in which the mission object cannot be hooked: frames still get measured (less precisely)
    g_currentMission.update = nil
    local Mission = World.Mission
    World.Mission = nil
    setmetatable(g_currentMission, nil)
    local B = start()
    lu.assertEquals(B.tickSource, "listener")
    for _ = 1, 3 do
        Engine.advance(20)
        PerfProbe:update(20)
    end
    lu.assertAlmostEquals(B.lastFrame.frameMs, 20, TOL)
    World.Mission = Mission
end

function TestFrameBreakdown:testInstallReportsWhatWasHooked()
    World.addModListener("FS25_A", "A", 0)
    start()
    local i
    for _, r in ipairs(records("I")) do
        if r[2] == "breakdown" then
            i = r
        end
    end
    lu.assertNotNil(i)
    local line = table.concat(i, ";")
    lu.assertStrContains(line, "tick=mission")
    lu.assertStrContains(line, "raiseEvent=1")
    lu.assertStrContains(line, "listeners=1")    -- FS25_A; PerfProbe books its own time itself
    lu.assertStrContains(line, "vehicle=4")
    lu.assertStrContains(line, "placeable=3")
end

function TestFrameBreakdown:testTotalsPerModAndVehicleAtExit()
    World.addModListener("FS25_A", "A", 2)
    World.addVehicle({ name = "Fendt 942", mod = "FS25_Fendt900", gameMs = { update = 1 } })
    start()
    for _ = 1, 4 do
        World.frame(25)
    end
    closeFrame()
    Engine.output = {}
    stop()
    local u = records("U")
    lu.assertEquals(u[1][2], "header")
    local found
    for _, r in ipairs(u) do
        if r[3] == "mod:FS25_A" then
            found = r
        end
    end
    lu.assertNotNil(found)
    lu.assertAlmostEquals(tonumber(found[4]), 8, TOL)      -- total ms
    lu.assertAlmostEquals(tonumber(found[5]), 2, TOL)      -- per frame (4 finished frames)
    local v = records("V")
    lu.assertEquals(v[1][3], "Fendt 942")
    lu.assertEquals(v[1][4], "FS25_Fendt900")
end

function TestFrameBreakdown:testNewTagClosesTheSegment()
    World.addModListener("FS25_A", "A", 2)
    local B = start()
    World.frame(25)
    closeFrame()
    Engine.output = {}
    Engine.console("ppTag", "hof")
    World.frame(25)
    lu.assertEquals(#records("U") > 0, true)
    lu.assertEquals(records("U")[1][3], "default")
    closeFrame()
    lu.assertAlmostEquals(B.segmentFrames, 1, 0)
end

function TestFrameBreakdown:testPeriodicTotalsEveryMinute()
    start()
    Engine.output = {}
    for _ = 1, 61 do
        World.frame(1000)
    end
    lu.assertTrue(#records("U") >= 1)
end

function TestFrameBreakdown:testContextLineEveryTenSeconds()
    start()
    Engine.output = {}
    for _ = 1, 21 do
        World.frame(1000)
    end
    lu.assertEquals(#records("C"), 2)
    lu.assertStrContains(records("C")[1][4], "veh=0")
end

function TestFrameBreakdown:testContextWithoutCameraStillWorks()
    g_cameraManager = nil
    local B = start()
    local ctx = B.contextString()
    lu.assertStrContains(ctx, "veh=0")
    lu.assertNil(ctx:find("camH", 1, true))
end

function TestFrameBreakdown:testAtMostTenStuttersPerSecond()
    start()
    Engine.output = {}
    for _ = 1, 15 do
        World.frame(60)
    end
    lu.assertEquals(#records("X"), 10)
end

function TestFrameBreakdown:testStutterNamesTheVehicles()
    World.addVehicle({ name = "Jaguar", mod = "FS25_ClaasJaguar900", gameMs = { update = 30 } })
    start()
    Engine.output = {}
    World.frame(80)
    closeFrame()
    local x = records("X")[1]
    lu.assertStrContains(x[10], "Jaguar=30.00")
end

function TestFrameBreakdown:testDisabledMeasuringBooksNothing()
    World.addModListener("FS25_A", "A", 2)
    local B = start()
    Engine.console("ppEnable")
    World.frame(25)
    closeFrame()
    lu.assertAlmostEquals(B.bucketLastMs("mod:FS25_A"), 0, TOL)
end

function TestFrameBreakdown:testHudShowsTheBreakdownLine()
    start()
    for _ = 1, 3 do
        World.frame(500)
    end
    Engine.renderCalls = 0
    PerfProbe:draw()
    lu.assertEquals(Engine.renderCalls, 4)
end

function TestFrameBreakdown:testSmallMemoryDropIsNoCleanUpSuspect()
    World.setLuaMemMB(640)
    start()
    Engine.output = {}
    World.frame(70, function()
        World.setLuaMemMB(636)
    end)
    closeFrame()
    lu.assertEquals(records("X")[1][8], "0")
    lu.assertEquals(records("X")[1][7], "-4096")
end

function TestFrameBreakdown:testAnErrorLeavesNoOpenMeasurementBehind()
    local l = World.addModListener("FS25_A", "A", 1)
    local B = start()
    World.frame(25)
    l.fail = true
    local ok = World.frame(25)
    lu.assertFalse(ok)
    l.fail = false
    for _ = 1, 3 do
        World.frame(25)
    end
    -- between frames nothing is open: the measurement the error interrupted was closed at the next frame start
    lu.assertEquals(B.stackDepth(), 0)
    lu.assertEquals(B.healed, 1)
end
