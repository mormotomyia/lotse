--[[
PerfProbe - measures where AutoDrive and Courseplay spend CPU time in FS25.
  FrameBreakdown.lua (loaded before this file) adds where the whole frame goes: game, every mod, engine.

How it works
  * On loadMap (all mod scripts are loaded by then) it replaces selected functions of
    FS25_AutoDrive and FS25_Courseplay with thin wrappers that time every call.
    The original function is always called unchanged; nothing about the behaviour changes.
  * Once per frame (our update) the time collected since the previous frame is booked
    to that frame. Every second one summary line is written to log.txt; frames that
    are slow, or in which the mods used a lot of time, get a detail line.
  * Pathfinding runs are tracked from start to finish ("sessions"): wall-clock time,
    frames, CPU time and the largest single slice.

Output (log.txt, every line starts with "[PerfProbe] "), semicolon separated:
  I;...   info
  H;...   hook installation summary
  M;...   marker (ppTag)
  W;...   one-second window summary
  S;...   spike frame detail
  P;...   finished pathfinding session
  T;...   per-function totals (every 60 s, on ppReport, on ppTag and on exit)
  Z;...   hooked functions that were never called (hook may not be effective)

Console (needs <development><controls>true</controls></development> in game.xml):
  ppTag <name>   start a new named measurement segment (prints totals of the old one)
  ppReport       print per-function totals now
  ppHud          toggle the on-screen overlay
  ppDetail       toggle detail hooks (inner pathfinder functions; adds overhead)
  ppSpike <ms>   frame time threshold for spike lines (default 50)
  ppEnable       toggle measuring on/off
]]

PerfProbe = {}
local P = PerfProbe

P.VERSION = "0.2.0"
P.PREFIX = "[PerfProbe] "
P.MOD_NAME = g_currentModName

P.AD_MOD = "FS25_AutoDrive"
P.CP_MOD = "FS25_Courseplay"

P.SPIKE_FRAME_MS = 50      -- frame slower than this -> S line
P.SPIKE_MOD_MS = 8         -- AD+CP used more than this in one frame -> S line
P.MAX_SPIKES_PER_WINDOW = 10
P.WINDOW_MS = 1000
P.REPORT_INTERVAL_MS = 60000
P.TOP_N = 6

P.enabled = true
P.showHud = true
P.detailEnabled = false
P.tag = "default"

---------------------------------------------------------------------------
-- clock
---------------------------------------------------------------------------
local clockTimer = nil

local function initClock()
    if openIntervalTimer ~= nil and readIntervalTimerMs ~= nil then
        clockTimer = openIntervalTimer()
        P.now = function()
            return readIntervalTimerMs(clockTimer)
        end
        P.clockName = "intervalTimer"
    else
        P.now = function()
            return getTimeSec() * 1000
        end
        P.clockName = "getTimeSec"
    end
end

--- smallest observable step of the clock, in ms
local function measureClockResolution()
    local best = math.huge
    for _ = 1, 5 do
        local a = P.now()
        local b = a
        local n = 0
        while b == a and n < 200000 do
            b = P.now()
            n = n + 1
        end
        if b > a and (b - a) < best then
            best = b - a
        end
    end
    return best
end

---------------------------------------------------------------------------
-- logging helpers
---------------------------------------------------------------------------
local function out(line)
    print(P.PREFIX .. line)
end

local function clean(v)
    return (string.gsub(tostring(v), "[;\r\n]", ","))
end

local function f2(v)
    return string.format("%.2f", v or 0)
end

local function f1(v)
    return string.format("%.1f", v or 0)
end

local function elapsedSec()
    return (P.now() - (P.startT or 0)) / 1000
end

local function vehName(v)
    if type(v) ~= "table" then
        return "-"
    end
    local name
    if type(v.getName) == "function" then
        local ok, n = pcall(v.getName, v)
        if ok then
            name = n
        end
    end
    return clean((name or "vehicle") .. "#" .. tostring(v.id or v.rootNode or "?"))
end

---------------------------------------------------------------------------
-- statistics
---------------------------------------------------------------------------
P.stats = {}        -- label -> stat
P.statList = {}
P.touched = {}      -- stats used in the current frame
P.touchedN = 0
P.depth = {}        -- nesting depth per key ("AD", "CP", "CPPF")
P.frameGroupMs = { AD = 0, CP = 0 }
P.frameIndex = 0

local function getStat(label, group)
    local s = P.stats[label]
    if s == nil then
        s = { label = label, group = group, calls = 0, totalMs = 0, maxMs = 0,
              frameMs = 0, maxFrameMs = 0, framesActive = 0, touched = false }
        P.stats[label] = s
        table.insert(P.statList, s)
    end
    return s
end

local function resetStats()
    for _, s in ipairs(P.statList) do
        s.calls, s.totalMs, s.maxMs, s.maxFrameMs, s.framesActive = 0, 0, 0, 0, 0
    end
    P.segmentStartT = P.now()
end

local function record(s, group, topLevel, d)
    s.calls = s.calls + 1
    s.totalMs = s.totalMs + d
    if d > s.maxMs then
        s.maxMs = d
    end
    s.frameMs = s.frameMs + d
    if not s.touched then
        s.touched = true
        P.touchedN = P.touchedN + 1
        P.touched[P.touchedN] = s
    end
    if topLevel then
        P.frameGroupMs[group] = (P.frameGroupMs[group] or 0) + d
    end
end

---------------------------------------------------------------------------
-- hooking
---------------------------------------------------------------------------
P.hooks = {}        -- list of { owner, key, orig, wrapper, set, label }
P.isWrapper = {}    -- wrapper function -> true
P.hookedKeys = {}   -- owner table -> { key = true }
P.missing = {}

--- opts: group ("AD"/"CP"), set ("base"/"detail"), sessionKey (extra depth counter),
---       after(self, topLevelInSession, durationMs, firstResult)
local function makeWrapper(orig, s, opts)
    local group = opts.group
    local sessionKey = opts.sessionKey
    local after = opts.after

    local function finish(self, t0, topLevel, sessTop, ...)
        local d = P.now() - t0
        P.depth[group] = P.depth[group] - 1
        if sessionKey ~= nil then
            P.depth[sessionKey] = P.depth[sessionKey] - 1
        end
        record(s, group, topLevel, d)
        if after ~= nil then
            local ok, err = pcall(after, self, sessTop, d, (...))
            if not ok then
                P.afterErrors = (P.afterErrors or 0) + 1
                if P.afterErrors <= 5 then
                    out("I;afterHookError;" .. clean(s.label) .. ";" .. clean(err))
                end
            end
        end
        return ...
    end

    return function(self, ...)
        if not P.enabled then
            return orig(self, ...)
        end
        local topLevel = (P.depth[group] or 0) == 0
        P.depth[group] = (P.depth[group] or 0) + 1
        local sessTop = false
        if sessionKey ~= nil then
            sessTop = (P.depth[sessionKey] or 0) == 0
            P.depth[sessionKey] = (P.depth[sessionKey] or 0) + 1
        end
        local t0 = P.now()
        return finish(self, t0, topLevel, sessTop, orig(self, ...))
    end
end

local function hook(owner, ownerName, key, opts)
    if type(owner) ~= "table" then
        return false
    end
    local orig = rawget(owner, key)
    if type(orig) ~= "function" or P.isWrapper[orig] then
        return false
    end
    -- the same owner/key may be listed twice (explicit list + name scan): hook it only once
    P.hookedKeys[owner] = P.hookedKeys[owner] or {}
    if P.hookedKeys[owner][key] then
        return true
    end
    P.hookedKeys[owner][key] = true
    local label = opts.group .. " " .. ownerName .. "." .. key
    local s = getStat(label, opts.group)
    local wrapper = makeWrapper(orig, s, opts)
    P.isWrapper[wrapper] = true
    table.insert(P.hooks, { owner = owner, key = key, orig = orig, wrapper = wrapper,
                            set = opts.set or "base", label = label, installed = false, stat = s })
    return true
end

local function setHookSet(set, install)
    local n = 0
    for _, h in ipairs(P.hooks) do
        if h.set == set then
            if install and not h.installed then
                h.owner[h.key] = h.wrapper
                h.installed = true
                n = n + 1
            elseif not install and h.installed then
                if h.owner[h.key] == h.wrapper then
                    h.owner[h.key] = h.orig
                end
                h.installed = false
                n = n + 1
            end
        end
    end
    return n
end

--- hook an explicit list of methods; remember the ones that do not exist
local function hookList(env, group, set, ownerName, keys, extra)
    local owner = env and env[ownerName]
    for _, key in ipairs(keys) do
        local opts = { group = group, set = set }
        if extra ~= nil then
            for k, v in pairs(extra) do
                opts[k] = v
            end
        end
        if not hook(owner, ownerName, key, opts) then
            table.insert(P.missing, group .. " " .. ownerName .. "." .. key)
        end
    end
end

--- hook the given methods on every table of the mod environment whose name matches pattern
local function hookScan(env, group, set, pattern, keys)
    if type(env) ~= "table" then
        return 0
    end
    local names = {}
    for name, value in pairs(env) do
        if type(name) == "string" and type(value) == "table" and string.find(name, pattern) then
            table.insert(names, name)
        end
    end
    table.sort(names)
    local n = 0
    for _, name in ipairs(names) do
        for _, key in ipairs(keys) do
            if hook(env[name], name, key, { group = group, set = set }) then
                n = n + 1
            end
        end
    end
    return n
end

local function getModEnv(name)
    local env = _G[name]
    if env == nil and getfenv ~= nil then
        local g = getfenv(0)
        env = g and g[name]
    end
    return env
end

---------------------------------------------------------------------------
-- pathfinding sessions
---------------------------------------------------------------------------
P.sessions = setmetatable({}, { __mode = "k" })   -- pathfinder object -> session
P.openSessions = { AD = 0, CP = 0 }

local function openSession(obj, mod, kind, vehicle)
    local sess = { mod = mod, kind = kind, vehicle = vehicle, startT = P.now(), startFrame = P.frameIndex,
                   frames = 0, cpuMs = 0, maxSliceMs = 0, queuedFrames = 0, lastFrame = -1 }
    P.sessions[obj] = sess
    P.openSessions[mod] = P.openSessions[mod] + 1
    return sess
end

local function addSlice(sess, d)
    sess.cpuMs = sess.cpuMs + d
    if d > sess.maxSliceMs then
        sess.maxSliceMs = d
    end
    if sess.lastFrame ~= P.frameIndex then
        sess.lastFrame = P.frameIndex
        sess.frames = sess.frames + 1
    end
end

local function closeSession(obj, result, extra)
    local sess = P.sessions[obj]
    if sess == nil then
        return
    end
    P.sessions[obj] = nil
    P.openSessions[sess.mod] = math.max(0, P.openSessions[sess.mod] - 1)
    local wall = P.now() - sess.startT
    out(table.concat({ "P", f1(elapsedSec()), clean(P.tag), sess.mod, clean(sess.kind), vehName(sess.vehicle),
                       f1(wall), tostring(sess.frames), f2(sess.cpuMs), f2(sess.maxSliceMs),
                       tostring(sess.queuedFrames), clean(result), clean(extra or "") }, ";"))
end

--- Courseplay pathfinders: start()/resume() return a PathfinderResult with .done
local function cpPathfinderAfter(kind)
    return function(self, sessTop, d, result)
        if not sessTop or type(self) ~= "table" then
            return
        end
        local sess = P.sessions[self]
        if sess == nil then
            sess = openSession(self, "CP", kind, self.vehicle)
        end
        addSlice(sess, d)
        if type(result) == "table" and result.done then
            local outcome = result.path and "path" or (result.goalNodeInvalid and "goalInvalid" or "noPath")
            local extra = string.format("iter=%s;wp=%d", tostring(self.iterations or "?"),
                    type(result.path) == "table" and #result.path or 0)
            closeSession(self, outcome, extra)
        end
    end
end

--- AutoDrive PathFinderModule
local function adStartAfter(self, _, _, _)
    if type(self) ~= "table" then
        return
    end
    local sess = P.sessions[self]
    if sess ~= nil then
        if sess.startFrame == P.frameIndex then
            return  -- nested start*() call within the same request
        end
        closeSession(self, "restarted")
    end
    openSession(self, "AD", "PathFinderModule", self.vehicle)
end

local function adUpdateAfter(self, _, d, _)
    if type(self) ~= "table" then
        return
    end
    local sess = P.sessions[self]
    if sess == nil then
        return
    end
    if (self.delayTime or 0) > 0 then
        sess.queuedFrames = sess.queuedFrames + 1
    else
        addSlice(sess, d)
    end
    if self.isFinished and self.smoothDone then
        local wp = type(self.wayPoints) == "table" and #self.wayPoints or 0
        local extra = string.format("steps=%s;wp=%d;fallback=%s%s%s;newPF=%s", tostring(self.steps or "?"), wp,
                self.fallBackMode1 and "1" or "", self.fallBackMode2 and "2" or "", self.fallBackMode3 and "3" or "",
                tostring(self.isNewPF == true))
        closeSession(self, wp > 0 and "path" or "noPath", extra)
    end
end

local function adAbortAfter(self, _, _, _)
    if type(self) == "table" and P.sessions[self] ~= nil then
        closeSession(self, "abort")
    end
end

---------------------------------------------------------------------------
-- hook targets
---------------------------------------------------------------------------
local function installAutoDriveHooks(env)
    local G = "AD"
    -- per-frame entry points
    hookList(env, G, "base", "AutoDrive", { "update", "draw", "onUpdate", "onUpdateTick", "onPostUpdate", "onDraw" })
    -- all AD* managers/modules: update/draw
    hookScan(env, G, "base", "^AD", { "update", "draw" })
    -- road network routing (synchronous)
    hookList(env, G, "base", "ADGraphManager", { "getPathTo", "pathFromTo", "pathFromToMarker" })
    hookList(env, G, "base", "ADPathCalculator", { "GetPath" })
    -- off-road pathfinder (time sliced through ADScheduler)
    hookList(env, G, "base", "PathFinderModule", { "update" }, { after = adUpdateAfter })
    hookList(env, G, "base", "PathFinderModule", { "startPathPlanningTo", "startPathPlanningToNetwork",
        "startPathPlanningToWayPoint", "startPathPlanningToPipe", "startPathPlanningToVehicle" }, { after = adStartAfter })
    hookList(env, G, "base", "PathFinderModule", { "abort" }, { after = adAbortAfter })
    hookList(env, G, "base", "PathFinderModule", { "createWayPoints", "createWayPointsNew" })
    -- inner functions (many calls, measurable overhead)
    hookList(env, G, "detail", "PathFinderModule", { "checkGridCell", "getShapeDefByDirectionType" })
    hookList(env, G, "detail", "ADCollisionDetectionModule", { "detectObstacle", "detectAdTrafficOnRoute",
        "detectTrafficOnUpcomingReverseSection", "checkReverseCollision" })
end

local CP_PATHFINDERS = { "PathfinderInterface", "HybridAStar", "AStar", "JumpPointSearch", "GraphPathfinder",
                         "HybridAStarWithAStarInTheMiddle", "HybridAStarWithJpsInTheMiddle",
                         "HybridAStarWithPathInTheMiddle" }

local function installCourseplayHooks(env)
    local G = "CP"
    hookList(env, G, "base", "Courseplay", { "update", "draw" })
    -- vehicle specializations and drive strategies
    hookScan(env, G, "base", "^Cp", { "onUpdate", "onUpdateTick", "onPostUpdate", "onDraw" })
    hookScan(env, G, "base", "^AIDriveStrategy", { "getDriveData", "update" })
    hookList(env, G, "base", "PathfinderController", { "update", "start" })
    -- pathfinders: CpObject subclasses are shallow copies, so every class is hooked on its own
    for _, className in ipairs(CP_PATHFINDERS) do
        if env[className] ~= nil then
            for _, key in ipairs({ "start", "resume" }) do
                hook(env[className], className, key, { group = G, set = "base", sessionKey = "CPPF",
                                                       after = cpPathfinderAfter(className) })
            end
            hook(env[className], className, "run", { group = G, set = "base" })
            hook(env[className], className, "initRun", { group = G, set = "base" })
        else
            table.insert(P.missing, G .. " " .. className)
        end
    end
    hookList(env, G, "detail", "PathfinderConstraints", { "isValidNode", "isValidAnalyticSolutionNode", "getNodePenalty" })
    hookList(env, G, "detail", "PathfinderCollisionDetector", { "findCollidingShapes" })
    hookList(env, G, "detail", "DubinsSolver", { "solve" })
    hookList(env, G, "detail", "ReedsSheppSolver", { "solve" })
end

---------------------------------------------------------------------------
-- reports
---------------------------------------------------------------------------
local function printTotals(reason)
    local segMs = P.now() - (P.segmentStartT or P.startT)
    local list = {}
    local zero = {}
    for _, s in ipairs(P.statList) do
        if s.calls > 0 then
            table.insert(list, s)
        end
    end
    for _, h in ipairs(P.hooks) do
        if h.installed and h.stat.calls == 0 then
            table.insert(zero, h.label)
        end
    end
    table.sort(list, function(a, b)
        return a.totalMs > b.totalMs
    end)
    out(string.format("T;header;%s;%s;segmentSec=%.1f;label;calls;totalMs;avgMs;maxCallMs;maxFrameMs;framesActive;pctOfWall",
            clean(P.tag), clean(reason), segMs / 1000))
    for _, s in ipairs(list) do
        out(table.concat({ "T", clean(P.tag), clean(s.label), tostring(s.calls), f2(s.totalMs),
                           string.format("%.4f", s.totalMs / s.calls), f2(s.maxMs), f2(s.maxFrameMs),
                           tostring(s.framesActive), string.format("%.3f", segMs > 0 and 100 * s.totalMs / segMs or 0) }, ";"))
    end
    if #zero > 0 then
        out("Z;" .. clean(P.tag) .. ";" .. clean(table.concat(zero, ",")))
    end
end

local function resetWindow(t)
    P.win = { startT = t, frames = 0, sumFrame = 0, sumDt = 0, maxFrame = 0, slow33 = 0, slow50 = 0,
              adSum = 0, adMax = 0, cpSum = 0, cpMax = 0, spikes = 0 }
end

local function emitWindow(t)
    local w = P.win
    if w.frames == 0 then
        return
    end
    local avg = w.sumFrame / w.frames
    local ad = getModEnv(P.AD_MOD)
    local sched = ad and ad.ADScheduler
    local queue = (sched and type(sched.pathFinderVehicles) == "table") and #sched.pathFinderVehicles or -1
    local steps = sched and sched.stepsPerFrame or -1
    local paused = g_currentMission ~= nil and g_currentMission.paused and 1 or 0
    out(table.concat({ "W", f1(elapsedSec()), clean(P.tag), tostring(w.frames), f1(1000 / avg), f2(avg), f2(w.maxFrame),
                       tostring(w.slow33), tostring(w.slow50), f2(w.adSum / w.frames), f2(w.adMax),
                       f2(w.cpSum / w.frames), f2(w.cpMax), tostring(queue), tostring(steps),
                       tostring(P.openSessions.AD), tostring(P.openSessions.CP),
                       string.format("%.3f", w.sumDt > 0 and w.sumFrame / w.sumDt or 0), tostring(paused) }, ";"))
    P.hudLines = {
        string.format("PerfProbe [%s]  %.0f FPS  frame avg %.1f / max %.1f ms  slow>33ms: %d", P.tag, 1000 / avg, avg, w.maxFrame, w.slow33),
        string.format("AutoDrive  %.2f ms/frame (max %.1f)  PF queue %d  steps/frame %s  open %d",
                w.adSum / w.frames, w.adMax, queue, tostring(steps), P.openSessions.AD),
        string.format("Courseplay %.2f ms/frame (max %.1f)  open pathfinders %d",
                w.cpSum / w.frames, w.cpMax, P.openSessions.CP),
    }
    resetWindow(t)
end

local function emitSpike(frameMs)
    -- top N labels of this frame, by time
    local top = {}
    for i = 1, P.touchedN do
        table.insert(top, P.touched[i])
    end
    table.sort(top, function(a, b)
        return a.frameMs > b.frameMs
    end)
    local parts = {}
    for i = 1, math.min(P.TOP_N, #top) do
        table.insert(parts, clean(top[i].label) .. "=" .. f2(top[i].frameMs))
    end
    out(table.concat({ "S", f1(elapsedSec()), clean(P.tag), f2(frameMs), f2(P.frameGroupMs.AD), f2(P.frameGroupMs.CP),
                       table.concat(parts, "|") }, ";"))
end

local function finalizeFrame(frameMs, dt)
    local w = P.win
    local adMs, cpMs = P.frameGroupMs.AD, P.frameGroupMs.CP
    w.frames = w.frames + 1
    w.sumFrame = w.sumFrame + frameMs
    w.sumDt = w.sumDt + (dt or 0)
    if frameMs > w.maxFrame then
        w.maxFrame = frameMs
    end
    if frameMs > 33.4 then
        w.slow33 = w.slow33 + 1
    end
    if frameMs > 50 then
        w.slow50 = w.slow50 + 1
    end
    w.adSum = w.adSum + adMs
    w.cpSum = w.cpSum + cpMs
    if adMs > w.adMax then
        w.adMax = adMs
    end
    if cpMs > w.cpMax then
        w.cpMax = cpMs
    end

    if (frameMs >= P.SPIKE_FRAME_MS or adMs + cpMs >= P.SPIKE_MOD_MS) and w.spikes < P.MAX_SPIKES_PER_WINDOW then
        w.spikes = w.spikes + 1
        emitSpike(frameMs)
    end

    for i = 1, P.touchedN do
        local s = P.touched[i]
        if s.frameMs > s.maxFrameMs then
            s.maxFrameMs = s.frameMs
        end
        s.framesActive = s.framesActive + 1
        s.frameMs = 0
        s.touched = false
        P.touched[i] = nil
    end
    P.touchedN = 0
    P.frameGroupMs.AD = 0
    P.frameGroupMs.CP = 0
end

---------------------------------------------------------------------------
-- mod event listener
---------------------------------------------------------------------------
function PerfProbe:loadMap(name)
    initClock()
    P.startT = P.now()
    P.segmentStartT = P.startT
    out(string.format("I;start;version=%s;clock=%s;resolutionMs=%.6f;map=%s", P.VERSION, P.clockName,
            measureClockResolution(), clean(name)))

    local adEnv = getModEnv(P.AD_MOD)
    local cpEnv = getModEnv(P.CP_MOD)
    out(string.format("I;mods;%s=%s;%s=%s", P.AD_MOD, tostring(adEnv ~= nil), P.CP_MOD, tostring(cpEnv ~= nil)))
    if adEnv ~= nil then
        installAutoDriveHooks(adEnv)
    end
    if cpEnv ~= nil then
        installCourseplayHooks(cpEnv)
    end
    local nBase = setHookSet("base", true)
    local nDetail = 0
    for _, h in ipairs(P.hooks) do
        if h.set == "detail" then
            nDetail = nDetail + 1
        end
    end
    out(string.format("H;installed=%d;detailAvailable=%d;missing=%d", nBase, nDetail, #P.missing))
    if #P.missing > 0 then
        out("H;missing;" .. clean(table.concat(P.missing, ",")))
    end

    addConsoleCommand("ppTag", "PerfProbe: start a named measurement segment", "consoleTag", self)
    addConsoleCommand("ppReport", "PerfProbe: print per-function totals", "consoleReport", self)
    addConsoleCommand("ppHud", "PerfProbe: toggle overlay", "consoleHud", self)
    addConsoleCommand("ppDetail", "PerfProbe: toggle detail hooks", "consoleDetail", self)
    addConsoleCommand("ppSpike", "PerfProbe: spike threshold in ms", "consoleSpike", self)
    addConsoleCommand("ppEnable", "PerfProbe: toggle measuring", "consoleEnable", self)

    P.lastT = nil
    P.lastReportT = P.now()
    resetWindow(P.now())

    -- after our own hooks, so that leaving the savegame removes them in reverse order
    if PerfBreakdown ~= nil then
        PerfBreakdown.install()
    end
end

function PerfProbe:deleteMap()
    if PerfBreakdown ~= nil then
        PerfBreakdown.uninstall()
    end
    if P.startT ~= nil then
        printTotals("exit")
    end
    setHookSet("base", false)
    setHookSet("detail", false)
    for _, c in ipairs({ "ppTag", "ppReport", "ppHud", "ppDetail", "ppSpike", "ppEnable" }) do
        removeConsoleCommand(c)
    end
    if clockTimer ~= nil and closeIntervalTimer ~= nil then
        closeIntervalTimer(clockTimer)
        clockTimer = nil
    end
end

local function updateProbe(dt)
    if P.startT == nil then
        return
    end
    local t = P.now()
    if P.lastT ~= nil and P.enabled then
        finalizeFrame(t - P.lastT, dt)
    else
        -- drop whatever was booked before the first measured frame
        for i = 1, P.touchedN do
            P.touched[i].frameMs = 0
            P.touched[i].touched = false
            P.touched[i] = nil
        end
        P.touchedN = 0
        P.frameGroupMs.AD, P.frameGroupMs.CP = 0, 0
    end
    P.lastT = t
    P.frameIndex = P.frameIndex + 1
    -- self-heal nesting counters (an error inside a hooked function skips the decrement)
    for k, _ in pairs(P.depth) do
        P.depth[k] = 0
    end

    if t - P.win.startT >= P.WINDOW_MS then
        emitWindow(t)
    end
    if t - P.lastReportT >= P.REPORT_INTERVAL_MS then
        P.lastReportT = t
        printTotals("periodic")
    end
end

function PerfProbe:update(dt)
    local breakdown = PerfBreakdown
    if breakdown ~= nil then
        breakdown.beginOwn(true)
    end
    updateProbe(dt)
    if breakdown ~= nil then
        breakdown.endOwn()
    end
end

local function drawProbe()
    if not P.showHud or P.hudLines == nil then
        return
    end
    setTextBold(false)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextColor(1, 1, 0.6, 1)
    local y = 0.975
    for _, line in ipairs(P.hudLines) do
        renderText(0.32, y, 0.011, line)
        y = y - 0.014
    end
    if PerfBreakdown ~= nil and PerfBreakdown.hudLine ~= nil then
        renderText(0.32, y, 0.011, PerfBreakdown.hudLine)
    end
    setTextColor(1, 1, 1, 1)
end

function PerfProbe:draw()
    local breakdown = PerfBreakdown
    if breakdown ~= nil then
        breakdown.beginOwn(false)
    end
    drawProbe()
    if breakdown ~= nil then
        breakdown.endOwn()
    end
end

---------------------------------------------------------------------------
-- console commands
---------------------------------------------------------------------------
function PerfProbe:consoleTag(...)
    local name = table.concat({ ... }, "_")
    if name == "" then
        return "usage: ppTag <name>   (current: " .. P.tag .. ")"
    end
    printTotals("segmentEnd")
    P.tag = name
    resetStats()
    out("M;" .. f1(elapsedSec()) .. ";" .. clean(P.tag))
    return "PerfProbe: segment '" .. P.tag .. "' started"
end

function PerfProbe:consoleReport()
    printTotals("manual")
    return "PerfProbe: totals written to log.txt"
end

function PerfProbe:consoleHud()
    P.showHud = not P.showHud
    return "PerfProbe: overlay " .. (P.showHud and "on" or "off")
end

function PerfProbe:consoleDetail()
    P.detailEnabled = not P.detailEnabled
    local n = setHookSet("detail", P.detailEnabled)
    out("M;" .. f1(elapsedSec()) .. ";" .. clean(P.tag) .. ";detail=" .. tostring(P.detailEnabled))
    return string.format("PerfProbe: detail hooks %s (%d)", P.detailEnabled and "on" or "off", n)
end

function PerfProbe:consoleSpike(ms)
    local v = tonumber(ms)
    if v ~= nil and v > 0 then
        P.SPIKE_FRAME_MS = v
    end
    return "PerfProbe: spike threshold " .. tostring(P.SPIKE_FRAME_MS) .. " ms"
end

function PerfProbe:consoleEnable()
    P.enabled = not P.enabled
    P.lastT = nil
    if PerfBreakdown ~= nil then
        PerfBreakdown.active = P.enabled
    end
    out("M;" .. f1(elapsedSec()) .. ";" .. clean(P.tag) .. ";enabled=" .. tostring(P.enabled))
    return "PerfProbe: measuring " .. (P.enabled and "on" or "off")
end

addModEventListener(PerfProbe)
