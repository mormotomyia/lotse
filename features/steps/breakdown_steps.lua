-- Step definitions for features/frame_breakdown.feature: PerfProbe's frame breakdown in a fake game world
-- (tests/mocks/fsworld.lua), and the report made from a game log (tools/fps_report.lua).
local lu = require("luaunit")
local Engine = require("engine")
local World = require("fsworld")

local TOL = 0.02

local function num(s)
    return tonumber(s)
end

--- log lines of one record type, split into fields (without the "[PerfProbe] " prefix)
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

--- "a=1|b=2" -> list of { name, value }
local function pairsOf(field)
    local list = {}
    for name, value in field:gmatch("([^|=]+)=([^|]*)") do
        table.insert(list, { name = name, value = tonumber(value) or value })
    end
    return list
end

local function ctxOf(field)
    local ctx = {}
    for k, v in field:gmatch("([%w_]+)=([^,]*)") do
        ctx[k] = tonumber(v) or v
    end
    return ctx
end

--- closes the frames that ran: the breakdown books a frame when the next one starts
local function closeFrame()
    assert(PerfBreakdown.installed, "the map was not loaded")
    World.idle = true
    World.frame(16)
    World.idle = false
end

local function lastStutter(world)
    local x = records("X")
    lu.assertTrue(#x >= 1, "no stutter was written")
    return x[#x]
end

---------------------------------------------------------------------------
-- the game with PerfProbe
---------------------------------------------------------------------------
Steps:define('^the game runs with PerfProbe and the mods "([^"]+)" and "([^"]+)"$', function(world, modA, modB)
    World.reset()
    world.listeners = {}
    world.vehicles = {}
    for _, mod in ipairs({ modA, modB }) do
        world.listeners[mod] = World.addModListener(mod, mod:gsub("^FS25_", ""), 0)
    end
    PerfBreakdown, PerfProbe = nil, nil
    dofile(ROOT .. "/probe/FS25_PerfProbe/FrameBreakdown.lua")
    dofile(ROOT .. "/probe/FS25_PerfProbe/PerfProbe.lua")
    world.originals = {
        { Vehicle, "update", Vehicle.update }, { Vehicle, "updateTick", Vehicle.updateTick },
        { Vehicle, "updateEnd", Vehicle.updateEnd }, { Vehicle, "draw", Vehicle.draw },
        { Placeable, "update", Placeable.update }, { SpecializationUtil, "raiseEvent", SpecializationUtil.raiseEvent },
        { WeatherSystem, "update", WeatherSystem.update }, { g_currentMission, "update", rawget(g_currentMission, "update") },
        { g_currentMission, "draw", rawget(g_currentMission, "draw") },
    }
    for _, l in pairs(world.listeners) do
        table.insert(world.originals, { l, "update", rawget(l, "update") })
        table.insert(world.originals, { l, "draw", rawget(l, "draw") })
    end
    world.B = PerfBreakdown
    world.loaded = false
end)

--- the map loads when the first frame is about to run: by then, like in the game, every vehicle type and
--- specialization the scenario's Given steps set up exists
local function ensureLoaded(world)
    if world.loaded then
        return
    end
    world.loaded = true
    for _, l in ipairs(g_modEventListeners) do
        if l.loadMap ~= nil then
            l:loadMap("TestMap")
        end
    end
end

Steps:define("^every reading of the clock costs (%d+) microseconds?$", function(world, us)
    Engine.readCostMs = num(us) / 1000
    ensureLoaded(world)
    world.B.calibrate()
end)

Steps:define("^the Lua memory is at (%d+) MB$", function(world, mb)
    World.setLuaMemMB(num(mb))
    world.memMB = num(mb)
end)

local function addTractor(world, gameMs, modA, msA, modB, msB)
    local g = gameMs
    local specs = {
        World.newSpec(nil, "Drivable", { onUpdate = g / 2 }),
        World.newSpec(modA, modA .. "Spec", { onUpdate = msA }),
        World.newSpec(nil, "Motorized", { onUpdate = g / 4 }),
        World.newSpec(modB, modB .. "Spec", { onUpdate = msB }),
    }
    world.vehicles.tractor = World.addVehicle({ name = "tractor", mod = "FS25_Fendt900", gameMs = { update = g / 4 },
                                                specs = specs })
end

Steps:define('^a tractor whose update runs ([%d%.]+) ms of game code, ([%d%.]+) ms of "([^"]+)" and ([%d%.]+) ms of "([^"]+)"$',
        function(world, g, msA, modA, msB, modB)
            addTractor(world, num(g), modA, num(msA), modB, num(msB))
        end)

Steps:define("^a parked trailer whose update runs ([%d%.]+) ms of game code$", function(world, g)
    world.vehicles.trailer = World.addVehicle({ name = "trailer", gameMs = { update = num(g) } })
end)

Steps:define("^(%d+) vehicles of which (%d+) are moving and (%d+) are pallets$", function(world, n, moving, pallets)
    n, moving, pallets = num(n), num(moving), num(pallets)
    for i = 1, n do
        World.addVehicle({ name = "v" .. i, typeName = i <= pallets and "pallet" or "vehicle",
                           sleeping = i <= n - moving, notUpdated = true })
    end
end)

Steps:define("^(%d+) helpers are working$", function(world, n)
    for _ = 1, num(n) do
        table.insert(g_currentMission.aiSystem.activeJobs, {})
    end
end)

Steps:define("^(%d+) bales and (%d+) logs lie in the world$", function(world, bales, logs)
    World.addItems(Bale, num(bales))
    World.addItems(ForestryLog, num(logs))
end)

Steps:define("^(%d+) barns hold (%d+) animals$", function(world, barns, animals)
    for _ = 1, num(barns) do
        World.addPlaceable({ animals = num(animals) / num(barns) })
    end
end)

Steps:define("^the camera is (%d+) m above the ground$", function(world, h)
    World.terrainHeight = 10
    World.nodes[World.camera][2] = 10 + num(h)
end)

---------------------------------------------------------------------------
-- frames
---------------------------------------------------------------------------
Steps:define("^a frame of (%d+) ms runs (%d+) ms of the game's own Lua code and (%d+) ms in vehicles$",
        function(world, ms, game, veh)
            ensureLoaded(world)
            g_currentMission.gameMs = num(game)
            World.addVehicle({ name = "car", gameMs = { update = num(veh) } })
            World.frame(num(ms))
            closeFrame()
        end)

Steps:define("^a frame of (%d+) ms runs that tractor's update$", function(world, ms)
    ensureLoaded(world)
    World.frame(num(ms))
    closeFrame()
end)

Steps:define('^a frame of (%d+) ms runs (%d+) ms in the own update of "([^"]+)"$', function(world, ms, work, mod)
    ensureLoaded(world)
    world.listeners[mod].ms = num(work)
    World.frame(num(ms))
    world.listeners[mod].ms = 0
    closeFrame()
end)

Steps:define("^(%d+) frames of (%d+) ms run both updates$", function(world, n, ms)
    ensureLoaded(world)
    for _ = 1, num(n) do
        World.frame(num(ms))
    end
    closeFrame()
end)

Steps:define("^a frame of (%d+) ms frees (%d+) MB of Lua memory$", function(world, ms, mb)
    ensureLoaded(world)
    World.frame(num(ms), function()
        World.setLuaMemMB(world.memMB - num(mb))
    end)
    closeFrame()
end)

Steps:define("^a frame of (%d+) ms runs$", function(world, ms)
    ensureLoaded(world)
    World.frame(num(ms))
    closeFrame()
end)

Steps:define("^(%d+) frames of (%d+) ms each run (%d+) ms of the game's own Lua code and allocate ([%d%.]+) MB of Lua memory$",
        function(world, n, ms, game, mb)
            ensureLoaded(world)
            g_currentMission.gameMs = num(game)
            local mem = world.memMB
            for _ = 1, num(n) do
                World.frame(num(ms), function()
                    mem = mem + num(mb)
                    World.setLuaMemMB(mem)
                end)
            end
            g_currentMission.gameMs = 0
            closeFrame()
        end)

Steps:define('^a tractor\'s update and the own update of "([^"]+)" run with PerfProbe$', function(world, mod)
    addTractor(world, 1, "FS25_AutoDrive", 1, "FS25_DashboardLive", 1)
    ensureLoaded(world)
    local v = world.vehicles.tractor
    world.results = { { v:update(16) }, { world.listeners[mod]:update(17) } }
    world.specArgs = v.eventListeners.onUpdate[2].lastArgs
end)

Steps:define('^the own update of "([^"]+)" fails with an error in one frame$', function(world, mod)
    ensureLoaded(world)
    world.listeners[mod].fail = true
    local ok, err = World.frame(25)
    world.listeners[mod].fail = false
    world.frameError = { ok = ok, err = err }
end)

Steps:define("^the next frame of (%d+) ms runs (%d+) ms of the game's own Lua code$", function(world, ms, game)
    ensureLoaded(world)
    g_currentMission.gameMs = num(game)
    World.frame(num(ms))
    g_currentMission.gameMs = 0
    closeFrame()
end)

---------------------------------------------------------------------------
-- what PerfProbe says
---------------------------------------------------------------------------
local function assertFrame(world, lua, engine)
    local f = world.B.lastFrame
    lu.assertAlmostEquals(f.luaMs, num(lua), TOL)
    lu.assertAlmostEquals(f.engineMs, num(engine), TOL)
end

Steps:define("^the frame shows (%d+) ms Lua and (%d+) ms for the engine$", assertFrame)
Steps:define("^the next frame shows (%d+) ms Lua and (%d+) ms for the engine$", assertFrame)

Steps:define('^"([^"]+)" used ([%d%.]+) ms in that frame$', function(world, mod, ms)
    lu.assertAlmostEquals(world.B.bucketLastMs("mod:" .. mod), num(ms), TOL)
end)

Steps:define("^the game's vehicle code used ([%d%.]+) ms in that frame$", function(world, ms)
    lu.assertAlmostEquals(world.B.bucketLastMs("game:vehicles"), num(ms), TOL)
end)

Steps:define("^the list of vehicles starts with the (%a+) at ([%d%.]+) ms per frame$", function(world, name, ms)
    local list = world.B.vehicleList()
    lu.assertEquals(list[1].name, name)
    lu.assertAlmostEquals(list[1].msPerFrame, num(ms), TOL)
end)

Steps:define("^the (%a+) follows at ([%d%.]+) ms per frame$", function(world, name, ms)
    local list = world.B.vehicleList()
    lu.assertEquals(list[2].name, name)
    lu.assertAlmostEquals(list[2].msPerFrame, num(ms), TOL)
end)

-- X;t;tag;frameMs;luaMs;engineMs;memDeltaKB;gcSuspect;topBuckets;topVehicles;context
Steps:define("^a stutter of (%d+) ms is written$", function(world, ms)
    local x = lastStutter(world)
    lu.assertAlmostEquals(num(x[4]), num(ms), TOL)
end)

Steps:define('^the stutter names "([^"]+)" with (%d+) ms first$', function(world, mod, ms)
    local top = pairsOf(lastStutter(world)[9])
    lu.assertEquals(top[1].name, "mod:" .. mod)
    lu.assertAlmostEquals(top[1].value, num(ms), TOL)
end)

Steps:define("^the stutter shows (%d+) ms for the engine$", function(world, ms)
    lu.assertAlmostEquals(num(lastStutter(world)[6]), num(ms), TOL)
end)

Steps:define("^the stutter is marked as a suspected memory clean%-up$", function(world)
    local x = lastStutter(world)
    lu.assertEquals(x[8], "1")
    lu.assertTrue(num(x[7]) < 0, "memory delta " .. x[7])
end)

Steps:define("^the stutter records (%d+) vehicles, (%d+) moving, (%d+) pallets, (%d+) helpers, (%d+) bales, (%d+) logs, (%d+) animals and camera height (%d+) m$",
        function(world, veh, moving, pallets, ai, bales, logs, animals, camH)
            local ctx = ctxOf(lastStutter(world)[11])
            lu.assertEquals(ctx.veh, num(veh))
            lu.assertEquals(ctx.awake, num(moving))
            lu.assertEquals(ctx.pallets, num(pallets))
            lu.assertEquals(ctx.ai, num(ai))
            lu.assertEquals(ctx.bales, num(bales))
            lu.assertEquals(ctx.logs, num(logs))
            lu.assertEquals(ctx.animals, num(animals))
            lu.assertAlmostEquals(ctx.camH, num(camH), 0.05)
        end)

-- F;t;tag;frames;fps;frameAvg;frameMax;luaAvg;engineAvg;probeAvg;memMB;allocMBps;freedMBps;gcSuspects;slow33;slow50;tickSource;top
Steps:define("^the summary of that second shows (%d+) frames, (%d+) ms per frame, (%d+) ms Lua and (%d+) ms for the engine$",
        function(world, frames, ms, lua, engine)
            local f = records("F")
            lu.assertEquals(#f, 1)
            world.F = f[1]
            lu.assertEquals(f[1][4], frames)
            lu.assertAlmostEquals(num(f[1][6]), num(ms), TOL)
            lu.assertAlmostEquals(num(f[1][8]), num(lua), 0.05)
            lu.assertAlmostEquals(num(f[1][9]), num(engine), 0.05)
        end)

Steps:define("^it shows (%d+) MB Lua memory and (%d+) MB per second allocated$", function(world, mem, alloc)
    lu.assertAlmostEquals(num(world.F[11]), num(mem), 0.5)
    lu.assertAlmostEquals(num(world.F[12]), num(alloc), 0.5)
end)

Steps:define("^it shows what the measuring itself cost per frame$", function(world)
    local probe = num(world.F[10])
    -- every frame reads the clock a few times (frame start, the mission's update and draw, the listeners)
    lu.assertTrue(probe > 0.002 and probe < 0.05, "probe cost per frame " .. tostring(probe))
end)

Steps:define("^they get the same arguments and return the same values as without PerfProbe$", function(world)
    lu.assertEquals(world.results[1], { "vehicle-updated", 16 })
    lu.assertEquals(world.results[2], { "listener-updated", 17 })
    lu.assertEquals(world.specArgs, { 16 })
end)

Steps:define("^when the savegame is left every function is the original again$", function(world)
    for _, l in ipairs(g_modEventListeners) do
        if l.deleteMap ~= nil then
            l:deleteMap()
        end
    end
    for _, o in ipairs(world.originals) do
        lu.assertIs(rawget(o[1], o[2]), o[3], "not restored: " .. o[2])
    end
end)

Steps:define("^the error reaches the game unchanged$", function(world)
    lu.assertFalse(world.frameError.ok)
    lu.assertStrContains(tostring(world.frameError.err), "mod failure in DashboardLive")
end)

---------------------------------------------------------------------------
-- the report
---------------------------------------------------------------------------
local function report()
    if FpsReport == nil then
        FpsReport = dofile(ROOT .. "/tools/fps_report.lua")
    end
    return FpsReport
end

local function stamp(sec)
    -- seconds after 01:00:00 on 2026-12-12 -> "2026-12-12 01:mm:ss.fff"
    local m = math.floor(sec / 60)
    return string.format("2026-12-12 01:%02d:%06.3f", m, sec - m * 60)
end

local function gpuStamp(sec)
    local m = math.floor(sec / 60)
    return string.format("2026/12/12 01:%02d:%06.3f", m, sec - m * 60)
end

local function fLine(sec, fps, top)
    local frame = 1000 / fps
    return string.format("%s [PerfProbe] F;%.1f;default;%d;%.1f;%.2f;%.2f;%.2f;%.2f;0.01;640;12.0;11.0;0;0;0;mission;%s",
            stamp(sec), sec, math.floor(fps), fps, frame, frame, 5, frame - 5, top or "game:other=3.00")
end

local function ensureLog(world)
    world.log = world.log or {}
    world.gpu = world.gpu or {}
end

Steps:define("^a game log with (%d+) seconds below 40 FPS$", function(world, n)
    ensureLog(world)
    for s = 1, num(n) do
        table.insert(world.log, fLine(s, 35))
    end
    for s = num(n) + 1, num(n) + 60 do
        table.insert(world.log, fLine(s, 60))
    end
    world.lowSeconds = num(n)
end)

Steps:define("^the graphics card was busy (%d+) percent during those seconds$", function(world, pct)
    for s = 1, world.lowSeconds do
        table.insert(world.gpu, string.format("%s, %d, 40, 9000, 12282, 2700, 250.0, 65, P0, 0x0", gpuStamp(s + 0.5), num(pct)))
    end
end)

Steps:define('^a game log in which "([^"]+)" used ([%d%.]+) ms and "([^"]+)" ([%d%.]+) ms per frame$',
        function(world, modA, msA, modB, msB)
            ensureLog(world)
            table.insert(world.log, fLine(1, 45))
            table.insert(world.log, stamp(60) .. " [PerfProbe] U;header;default;periodic;segmentSec=60.0;frames=2700")
            table.insert(world.log, string.format("%s [PerfProbe] U;default;mod:%s;%.2f;%.2f;9.00;2700", stamp(60), modB,
                    num(msB) * 2700, num(msB)))
            table.insert(world.log, string.format("%s [PerfProbe] U;default;mod:%s;%.2f;%.2f;9.00;2700", stamp(60), modA,
                    num(msA) * 2700, num(msA)))
        end)

local function clock(hms)
    local h, m, s = hms:match("^(%d+):(%d+):([%d%.]+)$")
    return num(h) * 3600 + num(m) * 60 + num(s) - 3600
end

Steps:define("^a game log with a stutter at ([%d:%.]+)$", function(world, at)
    ensureLog(world)
    local sec = clock(at)
    table.insert(world.log, fLine(sec - 1, 45))
    table.insert(world.log, string.format("%s [PerfProbe] X;%.1f;default;82.62;6.00;76.62;-200;0;game:other=4.00;;veh=40",
            stamp(sec), sec))
    world.stutterAt = at
end)

Steps:define('^the engine wrote "([^"]+)" at ([%d:%.]+)$', function(world, text, at)
    table.insert(world.log, stamp(clock(at)) .. " " .. text)
    table.sort(world.log)
end)

Steps:define("^the report is made$", function(world)
    world.report = report().build(table.concat(world.log, "\n"), { table.concat(world.gpu or {}, "\n") })
    world.html = report().render(world.report)
end)

Steps:define("^the report says the graphics card is the bottleneck$", function(world)
    lu.assertEquals(world.report.verdict.kind, "gpu")
    lu.assertStrContains(world.html, "Die Grafikkarte ist der Engpass")
end)

Steps:define("^the report says the main thread of the game is the bottleneck$", function(world)
    lu.assertEquals(world.report.verdict.kind, "cpu")
    lu.assertStrContains(world.html, "Der Hauptthread des Spiels ist der Engpass")
end)

Steps:define('^the report lists "([^"]+)" before "([^"]+)"$', function(world, a, b)
    local mods = world.report.mods
    lu.assertEquals(mods[1].name, a)
    lu.assertEquals(mods[2].name, b)
    local ia = world.html:find(a, 1, true)
    local ib = world.html:find(b, 1, true)
    lu.assertTrue(ia ~= nil and ib ~= nil and ia < ib)
end)

local function stutterAt(world, at)
    for _, s in ipairs(world.report.stutters) do
        if s.clock:sub(1, #at) == at then
            return s
        end
    end
    lu.fail("no stutter at " .. at)
end

Steps:define('^the stutter at ([%d:%.]+) shows the line "([^"]+)"$', function(world, at, text)
    local s = stutterAt(world, at)
    world.lastStutter = s
    lu.assertStrContains(table.concat(s.engineLines, "\n"), text)
end)

Steps:define('^it does not show the line "([^"]+)"$', function(world, text)
    lu.assertNil(table.concat(world.lastStutter.engineLines, "\n"):find(text, 1, true))
end)
