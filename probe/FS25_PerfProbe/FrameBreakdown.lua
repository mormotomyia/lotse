--[[
FrameBreakdown - part of PerfProbe: shows where the whole frame time goes.

A frame (one picture) is split into
  * Lua time of the game itself: the mission's own code ("game:other"), vehicles ("game:vehicles"),
    placeables ("game:placeables") and the game systems with their own update ("game:<ClassName>");
  * Lua time of every mod ("mod:<modName>"): its specializations in vehicles and placeables and its own
    per-frame code (mod event listener);
  * the rest, which the engine needs outside Lua: graphics, physics, loading ("engine").
At every stutter it notes which parts took the time, how the Lua memory changed (a large drop means the Lua
garbage collector cleaned up in that frame) and what was going on in the game (vehicles, helpers, bales, ...).

How it measures
  * Time is "exclusive": while a mod's code runs inside a vehicle's update, the vehicle's clock pauses. So all
    parts add up to the Lua time of the frame, and frame time minus Lua time is the engine's rest.
  * A frame starts when the mission's update starts (g_currentMission.update is wrapped). If that is not
    possible, PerfProbe's own update marks the frames.
  * SpecializationUtil.raiseEvent is replaced, for the per-frame events only, by the same loop as the game's
    one that additionally reads the clock where the owner of the code changes (game -> mod -> game).
    Specializations of the game alone cost no clock reading.
  * Every wrapper calls the original with the same arguments and returns its results unchanged. Everything is
    put back when the savegame is left (uninstall, called by PerfProbe:deleteMap).

Output (log.txt, lines start with "[PerfProbe] "), semicolon separated:
  I;breakdown;...   what was hooked
  F;t;tag;frames;fps;frameAvg;frameMax;luaAvg;engineAvg;probeAvg;memMB;allocMBps;freedMBps;gcSuspects;
    slow33;slow50;tickSource;top             one line per second; top = "bucket=ms per frame|..."
  X;t;tag;frameMs;luaMs;engineMs;memDeltaKB;gcSuspect;top;vehicles;context    a stutter frame
  C;t;tag;context                            the situation in the game, every 10 s
  U;header;tag;reason;segmentSec=..;frames=..  and  U;tag;bucket;totalMs;msPerFrame;maxFrameMs;framesActive
  V;tag;vehicle;mod;totalMs;msPerFrame;maxFrameMs;framesActive   most expensive vehicles (incl. their mods)
]]

PerfBreakdown = {}
local B = PerfBreakdown

B.VERSION = "0.2.0"
B.PREFIX = "[PerfProbe] "
B.OWN_MOD = g_currentModName or "FS25_PerfProbe"

B.WINDOW_MS = 1000
B.CONTEXT_MS = 10000
B.REPORT_MS = 60000
B.SPIKE_MS = 50                  -- used when PerfProbe has no threshold
B.MAX_SPIKES_PER_WINDOW = 10
B.GC_DROP_KB = 16 * 1024         -- a frame that frees more Lua memory than this: suspected garbage collection
B.TOP_BUCKETS = 8
B.TOP_VEHICLES = 3
B.TOP_VEHICLE_TOTALS = 15

--- events raised once per frame / tick, or at the full hour etc. (Vehicle.lua, Placeable.lua)
B.FRAME_EVENTS = { "onPreUpdate", "onUpdateInterpolation", "onUpdate", "onUpdateDebug", "onPostUpdate",
                   "onUpdateTick", "onPostUpdateTick", "onUpdateEnd", "onDraw", "onDrawUIInfo",
                   "onMinuteChanged", "onHourChanged", "onDayChanged", "onPeriodChanged" }
B.VEHICLE_FUNCTIONS = { "update", "updateTick", "updateEnd", "draw" }
B.PLACEABLE_FUNCTIONS = { "update", "updateTick", "draw" }
--- game classes whose update gets an own bucket: names ending like this, plus a few by name
B.SYSTEM_PATTERNS = { "System$", "Manager$" }
B.SYSTEM_NAMES = { Environment = true, Player = true }
B.SYSTEM_SKIP = { Vehicle = true, Placeable = true, SpecializationUtil = true, PerfBreakdown = true,
                  PerfProbe = true }

B.active = true
B.installed = false
B.tickSource = "none"
B.lastFrame = { frameMs = 0, luaMs = 0, engineMs = 0, memDeltaKB = 0, gcSuspect = false }
B.segmentFrames = 0
B.hudLine = nil

local trackedEvents = {}
for _, e in ipairs(B.FRAME_EVENTS) do
    trackedEvents[e] = true
end

---------------------------------------------------------------------------
-- clock
---------------------------------------------------------------------------
local clockTimer = nil
local now = function()
    return 0
end

local function initClock()
    if openIntervalTimer ~= nil and readIntervalTimerMs ~= nil then
        clockTimer = openIntervalTimer()
        local read, id = readIntervalTimerMs, clockTimer
        now = function()
            return read(id)
        end
    else
        now = function()
            return getTimeSec() * 1000
        end
    end
end

--- what one clock reading costs, in ms
function B.calibrate()
    local n = 1000
    local t0 = now()
    for _ = 1, n do
        now()
    end
    B.readCostMs = (now() - t0) / (n + 1)
    return B.readCostMs
end

---------------------------------------------------------------------------
-- output helpers
---------------------------------------------------------------------------
local function out(line)
    print(B.PREFIX .. line)
end

local function clean(v)
    return (string.gsub(tostring(v), "[;|=,\r\n]", " "))
end

local function f2(v)
    return string.format("%.2f", v or 0)
end

local function f1(v)
    return string.format("%.1f", v or 0)
end

local function currentTag()
    return (PerfProbe ~= nil and PerfProbe.tag) or "default"
end

local function spikeMs()
    return (PerfProbe ~= nil and PerfProbe.SPIKE_FRAME_MS) or B.SPIKE_MS
end

---------------------------------------------------------------------------
-- buckets and the zone stack (exclusive time)
---------------------------------------------------------------------------
local buckets = {}
local bucketList = {}
local touched = {}
local touchedN = 0
local stack = {}
local depth = 0
local lastT = 0
local reads = 0
local frameIndex = 0

local function bucket(name)
    local b = buckets[name]
    if b == nil then
        b = { name = name, isMod = string.sub(name, 1, 4) == "mod:", frameMs = 0, lastMs = 0, lastFrame = -1,
              winMs = 0, totalMs = 0, maxFrameMs = 0, framesActive = 0, touched = false }
        buckets[name] = b
        table.insert(bucketList, b)
    end
    return b
end

local otherBucket = bucket("game:other")
local vehicleBucket = bucket("game:vehicles")
local placeableBucket = bucket("game:placeables")
local probeBucket = bucket("probe")
local ownBucket = bucket("mod:" .. B.OWN_MOD)
local unknownBucket = bucket("mod:unknown")

local function book(b, ms)
    b.frameMs = b.frameMs + ms
    if not b.touched then
        b.touched = true
        touchedN = touchedN + 1
        touched[touchedN] = b
    end
end

local function enter(b)
    local t = now()
    reads = reads + 1
    if depth > 0 then
        book(stack[depth], t - lastT)
    end
    depth = depth + 1
    stack[depth] = b
    lastT = t
    return t
end

local function leave()
    local t = now()
    reads = reads + 1
    if depth > 0 then
        book(stack[depth], t - lastT)
        stack[depth] = nil
        depth = depth - 1
    end
    lastT = t
    return t
end

---------------------------------------------------------------------------
-- vehicles
---------------------------------------------------------------------------
local vstats = setmetatable({}, { __mode = "k" })   -- vehicle -> stat
local vstatList = {}
local vtouched = {}
local vtouchedN = 0

local function vehicleStat(v)
    local name
    if type(v.getName) == "function" then
        local ok, n = pcall(v.getName, v)
        if ok and n ~= nil then
            name = tostring(n)
        end
    end
    name = name or tostring(v.configFileName or "vehicle")
    local s = { name = name, mod = tostring(v.customEnvironment or "game"), frameMs = 0, totalMs = 0,
                maxFrameMs = 0, framesActive = 0, touched = false }
    vstats[v] = s
    table.insert(vstatList, s)
    return s
end

local function bookVehicle(v, ms)
    local s = vstats[v] or vehicleStat(v)
    s.frameMs = s.frameMs + ms
    if not s.touched then
        s.touched = true
        vtouchedN = vtouchedN + 1
        vtouched[vtouchedN] = s
    end
end

---------------------------------------------------------------------------
-- who owns which code
---------------------------------------------------------------------------
local tableOwner = {}                                  -- table of a mod's environment -> mod name
local specOwner = setmetatable({}, { __mode = "k" })    -- specialization class -> bucket or false (game)

local function activeModNames()
    local names = {}
    if g_modManager ~= nil and type(g_modManager.getActiveMods) == "function" then
        local ok, mods = pcall(g_modManager.getActiveMods, g_modManager)
        if ok and type(mods) == "table" then
            for _, m in pairs(mods) do
                if type(m) == "table" and type(m.modName) == "string" then
                    table.insert(names, m.modName)
                end
            end
        end
    end
    if #names == 0 then
        for k, v in pairs(_G) do
            if type(k) == "string" and type(v) == "table" and string.find(k, "^FS25_") then
                table.insert(names, k)
            end
        end
    end
    table.sort(names)
    return names
end

local function scanModEnvironments()
    tableOwner = {}
    local n = 0
    for _, name in ipairs(activeModNames()) do
        local env = rawget(_G, name)
        if type(env) == "table" then
            n = n + 1
            for k, v in pairs(env) do
                -- a table that also is a global of the game under the same name is the game's
                if type(v) == "table" and tableOwner[v] == nil and rawget(_G, k) ~= v then
                    tableOwner[v] = name
                end
            end
        end
    end
    return n
end

local function resolveSpecOwner(spec)
    local mod = tableOwner[spec]
    if mod == nil then
        local className = rawget(spec, "className")
        if type(className) == "string" then
            local prefix = string.match(className, "^([^%.]+)%.")
            if prefix ~= nil and type(rawget(_G, prefix)) == "table" then
                mod = prefix
            end
        end
    end
    local owner = false
    if mod ~= nil then
        owner = bucket("mod:" .. mod)
    end
    specOwner[spec] = owner
    return owner
end

---------------------------------------------------------------------------
-- hooks
---------------------------------------------------------------------------
local hooks = {}   -- { owner, key, raw, wrapper }

local function setHook(owner, key, wrapper)
    table.insert(hooks, { owner = owner, key = key, raw = rawget(owner, key), wrapper = wrapper })
    rawset(owner, key, wrapper)
end

local function finishZone(...)
    leave()
    return ...
end

local function zoneWrapper(orig, b)
    return function(...)
        if not B.active then
            return orig(...)
        end
        enter(b)
        return finishZone(orig(...))
    end
end

local function vehicleWrapper(orig)
    local function finish(self, t0, ...)
        local t1 = leave()
        bookVehicle(self, t1 - t0)
        return ...
    end
    return function(self, ...)
        if not B.active then
            return orig(self, ...)
        end
        local t0 = enter(vehicleBucket)
        return finish(self, t0, orig(self, ...))
    end
end

local function raiseEventWrapper(orig)
    return function(object, eventName, ...)
        if not B.active or not trackedEvents[eventName] then
            return orig(object, eventName, ...)
        end
        local listeners = object.eventListeners
        local list = listeners ~= nil and listeners[eventName] or nil
        if list == nil then
            return orig(object, eventName, ...)
        end
        local open = nil
        for _, spec in ipairs(list) do
            local owner = specOwner[spec]
            if owner == nil then
                owner = resolveSpecOwner(spec)
            end
            if owner ~= open then
                if open then
                    leave()
                end
                if owner then
                    enter(owner)
                end
                open = owner
            end
            spec[eventName](object, ...)
        end
        if open then
            leave()
        end
    end
end

local tick   -- defined below

local function missionUpdateWrapper(orig)
    return function(self, ...)
        tick()
        if not B.active then
            return orig(self, ...)
        end
        enter(otherBucket)
        return finishZone(orig(self, ...))
    end
end

local function hookClassFunctions(cls, keys, wrapperFn)
    local n = 0
    if type(cls) ~= "table" then
        return 0
    end
    for _, key in ipairs(keys) do
        local f = rawget(cls, key)
        if type(f) == "function" then
            setHook(cls, key, wrapperFn(f))
            n = n + 1
        end
    end
    return n
end

local function isSystemName(name)
    if B.SYSTEM_SKIP[name] or string.find(name, "^g_") then
        return false
    end
    if B.SYSTEM_NAMES[name] then
        return true
    end
    for _, p in ipairs(B.SYSTEM_PATTERNS) do
        if string.find(name, p) then
            return true
        end
    end
    return false
end

local function hookSystems()
    local names = {}
    for name, cls in pairs(_G) do
        if type(name) == "string" and type(cls) == "table" and isSystemName(name)
                and type(rawget(cls, "update")) == "function" then
            table.insert(names, name)
        end
    end
    table.sort(names)
    local n = 0
    for _, name in ipairs(names) do
        local cls = rawget(_G, name)
        local mod = tableOwner[cls]
        local b = bucket(mod ~= nil and ("mod:" .. mod) or ("game:" .. name))
        n = n + hookClassFunctions(cls, { "update" }, function(f)
            return zoneWrapper(f, b)
        end)
    end
    return n
end

local function hookListeners()
    local list = rawget(_G, "g_modEventListeners")
    if type(list) ~= "table" then
        return -1
    end
    local n = 0
    for _, l in ipairs(list) do
        if type(l) == "table" and l ~= PerfProbe and l ~= B then
            local mod = tableOwner[l]
            local b = mod ~= nil and bucket("mod:" .. mod) or unknownBucket
            local any = false
            for _, key in ipairs({ "update", "draw" }) do
                local f = l[key]
                if type(f) == "function" then
                    setHook(l, key, zoneWrapper(f, b))
                    any = true
                end
            end
            if any then
                n = n + 1
            end
        end
    end
    return n
end

local function hookMission()
    local m = g_currentMission
    if type(m) ~= "table" or type(m.update) ~= "function" then
        return false
    end
    setHook(m, "update", missionUpdateWrapper(m.update))
    if type(m.draw) == "function" then
        setHook(m, "draw", zoneWrapper(m.draw, otherBucket))
    end
    return true
end

---------------------------------------------------------------------------
-- the situation in the game
---------------------------------------------------------------------------
local function countPairs(t)
    local n = 0
    if type(t) == "table" then
        for _ in pairs(t) do
            n = n + 1
        end
    end
    return n
end

local function isA(obj, cls)
    if cls == nil or type(obj) ~= "table" or type(obj.isa) ~= "function" then
        return false
    end
    local ok, res = pcall(obj.isa, obj, cls)
    return ok and res == true
end

local function contextVehicles(parts)
    local vehicles = g_currentMission.vehicleSystem.vehicles
    local n, awake, pallets = 0, 0, 0
    for _, v in pairs(vehicles) do
        n = n + 1
        if getIsSleeping ~= nil and v.rootNode ~= nil and not getIsSleeping(v.rootNode) then
            awake = awake + 1
        end
        if type(v.typeName) == "string" and string.find(string.lower(v.typeName), "pallet") then
            pallets = pallets + 1
        end
    end
    table.insert(parts, "veh=" .. n)
    table.insert(parts, "awake=" .. awake)
    table.insert(parts, "pallets=" .. pallets)
end

local function contextAI(parts)
    table.insert(parts, "ai=" .. countPairs(g_currentMission.aiSystem.activeJobs))
end

local function contextItems(parts)
    local seen = {}
    local bales, logs, other = 0, 0, 0
    local function consider(o)
        if type(o) ~= "table" or seen[o] or type(o.isa) ~= "function" then
            return
        end
        seen[o] = true
        if isA(o, rawget(_G, "Bale")) then
            bales = bales + 1
        elseif isA(o, rawget(_G, "ForestryLog")) then
            logs = logs + 1
        else
            other = other + 1
        end
    end
    for _, list in pairs(g_currentMission.itemSystem) do
        if type(list) == "table" and list ~= g_currentMission and type(list.isa) ~= "function" then
            for k, v in pairs(list) do
                consider(k)
                consider(v)
                if type(v) == "table" then
                    consider(rawget(v, "item"))
                end
            end
        end
    end
    table.insert(parts, "bales=" .. bales)
    table.insert(parts, "logs=" .. logs)
    table.insert(parts, "items=" .. other)
end

local function contextPlaceables(parts)
    local n, animals = 0, 0
    for _, p in pairs(g_currentMission.placeableSystem.placeables) do
        n = n + 1
        if type(p.getNumOfAnimals) == "function" then
            local ok, a = pcall(p.getNumOfAnimals, p)
            if ok and type(a) == "number" then
                animals = animals + a
            end
        end
    end
    table.insert(parts, "placeables=" .. n)
    table.insert(parts, "animals=" .. animals)
end

local function contextCamera(parts)
    local cam = g_cameraManager:getActiveCamera()
    local x, y, z = getWorldTranslation(cam)
    local ground = getTerrainHeightAtWorldPos(g_currentMission.terrainRootNode, x, 0, z)
    table.insert(parts, "camH=" .. f1(y - ground))
    table.insert(parts, string.format("camX=%.0f", x))
    table.insert(parts, string.format("camZ=%.0f", z))
end

local function contextTime(parts)
    table.insert(parts, "hour=" .. f1(g_currentMission.environment.dayTime / 3600000))
end

local CONTEXT_PARTS = { contextVehicles, contextAI, contextItems, contextPlaceables, contextCamera, contextTime }

--- "veh=40,awake=6,pallets=12,ai=2,bales=350,logs=20,items=0,placeables=3,animals=210,camH=85.0,camX=..,camZ=..,hour=14.5"
--- every part on its own: a part that fails (unknown in this game version) is left out
function B.contextString()
    local parts = {}
    for _, fn in ipairs(CONTEXT_PARTS) do
        pcall(fn, parts)
    end
    return table.concat(parts, ",")
end

local ctxCache, ctxT = nil, nil

local function context(t)
    if ctxCache == nil or ctxT == nil or t - ctxT > 1000 then
        ctxCache, ctxT = B.contextString(), t
    end
    return ctxCache
end

---------------------------------------------------------------------------
-- frames, windows, totals
---------------------------------------------------------------------------
local lastTickT = nil
local lastMemKB = nil
local win
local lastContextT = nil
local lastReportT = 0
local segTag = "default"
local segStartT = 0
B.healed = 0

local function resetWindow(t)
    win = { startT = t, frames = 0, sumFrame = 0, maxFrame = 0, sumLua = 0, sumEngine = 0, sumProbe = 0,
            reads = 0, allocKB = 0, freedKB = 0, gcSuspects = 0, slow33 = 0, slow50 = 0, spikes = 0 }
    for _, b in ipairs(bucketList) do
        b.winMs = 0
    end
end

local function sortedBuckets(field, divisor)
    local list = {}
    for _, b in ipairs(bucketList) do
        if b[field] > 0 then
            table.insert(list, b)
        end
    end
    table.sort(list, function(a, b)
        return a[field] > b[field]
    end)
    local parts = {}
    for i = 1, math.min(B.TOP_BUCKETS, #list) do
        table.insert(parts, clean(list[i].name) .. "=" .. f2(list[i][field] / divisor))
    end
    return table.concat(parts, "|"), list
end

local function emitSpike(frameMs, luaMs, engineMs, memDelta, gc, t)
    local list = {}
    for i = 1, touchedN do
        table.insert(list, touched[i])
    end
    table.sort(list, function(a, b)
        return a.frameMs > b.frameMs
    end)
    local top = {}
    for i = 1, math.min(B.TOP_BUCKETS, #list) do
        table.insert(top, clean(list[i].name) .. "=" .. f2(list[i].frameMs))
    end
    local vlist = {}
    for i = 1, vtouchedN do
        table.insert(vlist, vtouched[i])
    end
    table.sort(vlist, function(a, b)
        return a.frameMs > b.frameMs
    end)
    local vtop = {}
    for i = 1, math.min(B.TOP_VEHICLES, #vlist) do
        table.insert(vtop, clean(vlist[i].name) .. "=" .. f2(vlist[i].frameMs))
    end
    out(table.concat({ "X", f1((t - segStartT) / 1000), clean(currentTag()), f2(frameMs), f2(luaMs), f2(engineMs),
                       string.format("%.0f", memDelta), gc and "1" or "0", table.concat(top, "|"),
                       table.concat(vtop, "|"), context(t) }, ";"))
end

local function closeFrame(frameMs, t)
    frameIndex = frameIndex + 1
    B.segmentFrames = B.segmentFrames + 1
    local luaMs = 0
    for i = 1, touchedN do
        luaMs = luaMs + touched[i].frameMs
    end
    local engineMs = frameMs - luaMs
    if engineMs < 0 then
        engineMs = 0
    end
    local mem = collectgarbage("count")
    local memDelta = lastMemKB ~= nil and (mem - lastMemKB) or 0
    lastMemKB = mem
    local gc = memDelta <= -B.GC_DROP_KB

    local lf = B.lastFrame
    lf.frameMs, lf.luaMs, lf.engineMs, lf.memDeltaKB, lf.gcSuspect = frameMs, luaMs, engineMs, memDelta, gc

    local w = win
    w.frames = w.frames + 1
    w.sumFrame = w.sumFrame + frameMs
    if frameMs > w.maxFrame then
        w.maxFrame = frameMs
    end
    w.sumLua = w.sumLua + luaMs
    w.sumEngine = w.sumEngine + engineMs
    w.sumProbe = w.sumProbe + probeBucket.frameMs
    if memDelta > 0 then
        w.allocKB = w.allocKB + memDelta
    else
        w.freedKB = w.freedKB - memDelta
    end
    if gc then
        w.gcSuspects = w.gcSuspects + 1
    end
    if frameMs > 33.4 then
        w.slow33 = w.slow33 + 1
    end
    if frameMs > 50 then
        w.slow50 = w.slow50 + 1
    end
    if frameMs >= spikeMs() and w.spikes < B.MAX_SPIKES_PER_WINDOW then
        w.spikes = w.spikes + 1
        emitSpike(frameMs, luaMs, engineMs, memDelta, gc, t)
    end

    for i = 1, touchedN do
        local b = touched[i]
        local ms = b.frameMs
        b.lastMs = ms
        b.lastFrame = frameIndex
        b.winMs = b.winMs + ms
        b.totalMs = b.totalMs + ms
        if ms > b.maxFrameMs then
            b.maxFrameMs = ms
        end
        b.framesActive = b.framesActive + 1
        b.frameMs = 0
        b.touched = false
        touched[i] = nil
    end
    touchedN = 0
    for i = 1, vtouchedN do
        local s = vtouched[i]
        s.totalMs = s.totalMs + s.frameMs
        if s.frameMs > s.maxFrameMs then
            s.maxFrameMs = s.frameMs
        end
        s.framesActive = s.framesActive + 1
        s.frameMs = 0
        s.touched = false
        vtouched[i] = nil
    end
    vtouchedN = 0
end

--- drop what was booked without a frame to belong to (first frame, measuring off, after an error)
local function dropBookings()
    for i = 1, touchedN do
        touched[i].frameMs = 0
        touched[i].touched = false
        touched[i] = nil
    end
    touchedN = 0
    for i = 1, vtouchedN do
        vtouched[i].frameMs = 0
        vtouched[i].touched = false
        vtouched[i] = nil
    end
    vtouchedN = 0
end

local function emitWindow(t)
    local w = win
    if w.frames == 0 then
        resetWindow(t)
        return
    end
    local n = w.frames
    local secs = (t - w.startT) / 1000
    local frameAvg = w.sumFrame / n
    local probeAvg = w.sumProbe / n + (reads - w.reads) * (B.readCostMs or 0) / n
    local top = sortedBuckets("winMs", n)
    local gameMs, modMs = 0, 0
    for _, b in ipairs(bucketList) do
        if b.isMod then
            modMs = modMs + b.winMs
        elseif b ~= probeBucket then
            gameMs = gameMs + b.winMs
        end
    end
    local memMB = (lastMemKB or 0) / 1024
    out(table.concat({ "F", f1((t - segStartT) / 1000), clean(currentTag()), tostring(n), f1(1000 / frameAvg),
                       f2(frameAvg), f2(w.maxFrame), f2(w.sumLua / n), f2(w.sumEngine / n),
                       string.format("%.3f", probeAvg), string.format("%.0f", memMB),
                       f1(w.allocKB / 1024 / secs), f1(w.freedKB / 1024 / secs), tostring(w.gcSuspects),
                       tostring(w.slow33), tostring(w.slow50), B.tickSource, top }, ";"))
    B.hudLine = string.format("Frame %.1f ms = Lua %.1f (game %.1f, mods %.1f) + engine/GPU %.1f | Lua mem %.0f MB",
            frameAvg, w.sumLua / n, gameMs / n, modMs / n, w.sumEngine / n, memMB)
    resetWindow(t)
    win.reads = reads
end

local function printTotals(reason, t)
    local frames = B.segmentFrames
    out(string.format("U;header;%s;%s;segmentSec=%.1f;frames=%d", clean(segTag), clean(reason),
            (t - segStartT) / 1000, frames))
    local _, list = sortedBuckets("totalMs", 1)
    for _, b in ipairs(list) do
        out(table.concat({ "U", clean(segTag), clean(b.name), f2(b.totalMs), string.format("%.3f",
                b.totalMs / math.max(frames, 1)), f2(b.maxFrameMs), tostring(b.framesActive) }, ";"))
    end
    local vl = B.vehicleList()
    for i = 1, math.min(B.TOP_VEHICLE_TOTALS, #vl) do
        local s = vl[i]
        out(table.concat({ "V", clean(segTag), clean(s.name), clean(s.mod), f2(s.totalMs),
                           string.format("%.3f", s.msPerFrame), f2(s.maxFrameMs), tostring(s.framesActive) }, ";"))
    end
end

local function resetSegment(t)
    for _, b in ipairs(bucketList) do
        b.totalMs, b.maxFrameMs, b.framesActive = 0, 0, 0
    end
    for _, s in ipairs(vstatList) do
        s.totalMs, s.maxFrameMs, s.framesActive = 0, 0, 0
    end
    B.segmentFrames = 0
    segStartT = t
end

tick = function()
    local t = now()
    reads = reads + 1
    if depth ~= 0 then
        -- an error inside a measured function skipped its leave(): the time since then is not Lua's
        B.healed = B.healed + 1
        for i = 1, depth do
            stack[i] = nil
        end
        depth = 0
        dropBookings()
    end
    if not B.active then
        lastTickT = nil
        dropBookings()
        return
    end
    if lastTickT ~= nil then
        closeFrame(t - lastTickT, t)
    else
        dropBookings()
        lastMemKB = collectgarbage("count")
        if lastContextT == nil then
            lastContextT = t
        end
    end
    lastTickT = t
    lastT = t

    if t - win.startT >= B.WINDOW_MS then
        emitWindow(t)
    end
    if t - lastContextT >= B.CONTEXT_MS then
        lastContextT = t
        out("C;" .. f1((t - segStartT) / 1000) .. ";" .. clean(currentTag()) .. ";" .. context(t))
    end
    local tag = currentTag()
    if tag ~= segTag then
        printTotals("segmentEnd", t)
        segTag = tag
        resetSegment(t)
        lastReportT = t
    elseif t - lastReportT >= B.REPORT_MS then
        lastReportT = t
        printTotals("periodic", t)
    end

    -- the time this took belongs to the new frame
    local t2 = now()
    reads = reads + 1
    book(probeBucket, t2 - t)
    lastT = t2
end

---------------------------------------------------------------------------
-- public
---------------------------------------------------------------------------
--- how many measurements are open right now (0 between frames)
function B.stackDepth()
    return depth
end

--- ms the bucket used in the last finished frame
function B.bucketLastMs(name)
    local b = buckets[name]
    if b == nil or b.lastFrame ~= frameIndex then
        return 0
    end
    return b.lastMs
end

--- vehicles by time per frame in the current segment (their mods' code included)
function B.vehicleList()
    local frames = math.max(B.segmentFrames, 1)
    local list = {}
    for _, s in ipairs(vstatList) do
        if s.totalMs > 0 then
            table.insert(list, { name = s.name, mod = s.mod, totalMs = s.totalMs, msPerFrame = s.totalMs / frames,
                                 maxFrameMs = s.maxFrameMs, framesActive = s.framesActive })
        end
    end
    table.sort(list, function(a, b)
        return a.totalMs > b.totalMs
    end)
    return list
end

function B.install()
    if B.installed then
        return
    end
    initClock()
    B.calibrate()
    B.active = PerfProbe == nil or PerfProbe.enabled ~= false
    local nMods = scanModEnvironments()
    local nRaise = 0
    if type(SpecializationUtil) == "table" and type(rawget(SpecializationUtil, "raiseEvent")) == "function" then
        setHook(SpecializationUtil, "raiseEvent", raiseEventWrapper(SpecializationUtil.raiseEvent))
        nRaise = 1
    end
    local nVehicle = hookClassFunctions(rawget(_G, "Vehicle"), B.VEHICLE_FUNCTIONS, vehicleWrapper)
    local nPlaceable = hookClassFunctions(rawget(_G, "Placeable"), B.PLACEABLE_FUNCTIONS, function(f)
        return zoneWrapper(f, placeableBucket)
    end)
    local nSystems = hookSystems()
    local nListeners = hookListeners()
    B.tickSource = hookMission() and "mission" or "listener"
    B.installed = true

    local t = now()
    segTag = currentTag()
    segStartT = t
    lastReportT = t
    lastTickT = nil
    lastContextT = nil
    resetWindow(t)
    out(string.format("I;breakdown;version=%s;tick=%s;raiseEvent=%d;vehicle=%d;placeable=%d;systems=%d;listeners=%d;mods=%d;readCostUs=%.3f",
            B.VERSION, B.tickSource, nRaise, nVehicle, nPlaceable, nSystems, nListeners, nMods,
            (B.readCostMs or 0) * 1000))
end

function B.uninstall()
    if not B.installed then
        return
    end
    printTotals("exit", now())
    local notRestored = 0
    for i = #hooks, 1, -1 do
        local h = hooks[i]
        if rawget(h.owner, h.key) == h.wrapper then
            rawset(h.owner, h.key, h.raw)
        else
            notRestored = notRestored + 1
        end
        hooks[i] = nil
    end
    if notRestored > 0 then
        out("I;breakdownNotRestored;" .. notRestored)
    end
    B.installed = false
    if clockTimer ~= nil and closeIntervalTimer ~= nil then
        closeIntervalTimer(clockTimer)
        clockTimer = nil
    end
end

local ownOpen = false

--- PerfProbe's own update/draw: marks frames if the mission could not be hooked, books its own time
function B.beginOwn(isUpdate)
    if not B.installed then
        return
    end
    if isUpdate and B.tickSource == "listener" then
        tick()
    end
    if B.active then
        enter(ownBucket)
        ownOpen = true
    end
end

function B.endOwn()
    if ownOpen then
        ownOpen = false
        leave()
    end
end
