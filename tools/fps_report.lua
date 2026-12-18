--[[
fps_report - makes an HTML report (German, for the player) from PerfProbe's lines in log.txt and the graphics
card log written by tools/gpu-log.ps1 (nvidia-smi CSV).

usage: luajit tools/fps_report.lua <log.txt> <report.html> [gpu.csv ...]

What it answers
  * Where does the frame time go: engine (graphics, physics, loading), the game's Lua code, every mod.
  * Is the graphics card the bottleneck? In the seconds below 40 FPS: busy >= 90 % -> graphics card,
    <= 80 % -> the game's main thread (CPU), in between -> both.
  * Which mods and vehicles cost the most, and what happened at every stutter (with the engine's own log
    lines around it and the graphics card load in that second).
As a module (tests): FpsReport.build(logText, { gpuCsvText, ... }) -> analysis; FpsReport.render(analysis) -> html
]]

local M = {}

M.LOW_FPS = 40
M.GPU_BOUND = 90
M.CPU_BOUND = 80
M.MIN_GPU_SECONDS = 30   -- fewer seconds below LOW_FPS with graphics card data: no verdict

---------------------------------------------------------------------------
-- parsing
---------------------------------------------------------------------------
local function split(s, sep)
    local res = {}
    for f in (s .. sep):gmatch("([^" .. sep .. "]*)" .. sep) do
        res[#res + 1] = f
    end
    return res
end

local function absSeconds(y, mo, d, h, mi, s)
    local whole = math.floor(s)
    return os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = whole, isdst = false }) + (s - whole)
end

--- "2026-12-12 01:02:12.498 rest" -> seconds, "01:02:12.498", rest
local function logStamp(line)
    local y, mo, d, h, mi, s, rest = line:match("^(%d%d%d%d)%-(%d%d)%-(%d%d) (%d%d):(%d%d):([%d%.]+) (.*)$")
    if y == nil then
        return nil
    end
    local sec = absSeconds(tonumber(y), tonumber(mo), tonumber(d), tonumber(h), tonumber(mi), tonumber(s))
    return sec, string.format("%s:%s:%s", h, mi, s), rest
end

--- "a=1.5|b=2" -> { { name = "a", value = 1.5 }, ... }
local function pairList(field)
    local list = {}
    for name, value in (field or ""):gmatch("([^|=]+)=([^|]*)") do
        table.insert(list, { name = name, value = tonumber(value) or value })
    end
    return list
end

--- "veh=40,camH=85.0" -> { veh = 40, camH = 85 }
local function ctxTable(field)
    local ctx = {}
    for k, v in (field or ""):gmatch("([%w_]+)=([^,]*)") do
        ctx[k] = tonumber(v) or v
    end
    return ctx
end

function M.parseLog(text)
    local data = { F = {}, X = {}, C = {}, U = {}, V = {}, W = {}, engine = {}, info = {} }
    local uBlock, vSeg
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r$", "")
        local sec, clock, rest = logStamp(line)
        if sec ~= nil then
            local body = rest:match("^%[PerfProbe%] (.*)$")
            if body == nil then
                table.insert(data.engine, { sec = sec, clock = clock, text = rest })
            else
                local f = split(body, ";")
                local kind = f[1]
                if kind == "I" and f[2] == "start" then
                    -- a new savegame start: only the last one counts
                    data.F, data.X, data.C, data.U, data.V, data.W = {}, {}, {}, {}, {}, {}
                    data.startSec = sec
                elseif kind == "I" then
                    table.insert(data.info, body)
                elseif kind == "F" then
                    table.insert(data.F, { sec = sec, clock = clock, tag = f[3], frames = tonumber(f[4]),
                                           fps = tonumber(f[5]), frameAvg = tonumber(f[6]), frameMax = tonumber(f[7]),
                                           lua = tonumber(f[8]), engine = tonumber(f[9]), probe = tonumber(f[10]),
                                           memMB = tonumber(f[11]), alloc = tonumber(f[12]), freed = tonumber(f[13]),
                                           gc = tonumber(f[14]), slow33 = tonumber(f[15]), slow50 = tonumber(f[16]),
                                           tickSource = f[17], top = pairList(f[18]) })
                elseif kind == "W" then
                    table.insert(data.W, { sec = sec, clock = clock, frames = tonumber(f[4]), fps = tonumber(f[5]),
                                           frameAvg = tonumber(f[6]), slow50 = tonumber(f[9]), paused = f[19] == "1" })
                elseif kind == "X" then
                    table.insert(data.X, { sec = sec, clock = clock, tag = f[3], frameMs = tonumber(f[4]),
                                           luaMs = tonumber(f[5]), engineMs = tonumber(f[6]),
                                           memDeltaKB = tonumber(f[7]), gc = f[8] == "1", top = pairList(f[9]),
                                           vehicles = pairList(f[10]), ctx = ctxTable(f[11]), ctxText = f[11] or "" })
                elseif kind == "C" then
                    table.insert(data.C, { sec = sec, ctx = ctxTable(f[4]) })
                elseif kind == "U" and f[2] == "header" then
                    uBlock = { tag = f[3], reason = f[4], frames = tonumber((f[6] or ""):match("frames=(%d+)")) or 0,
                               buckets = {} }
                    data.U[uBlock.tag] = uBlock   -- the last block of a segment has its totals
                    vSeg = {}
                    data.V[uBlock.tag] = vSeg
                elseif kind == "U" and uBlock ~= nil then
                    table.insert(uBlock.buckets, { name = f[3], totalMs = tonumber(f[4]), msPerFrame = tonumber(f[5]),
                                                   maxFrameMs = tonumber(f[6]) })
                elseif kind == "V" and vSeg ~= nil then
                    table.insert(vSeg, { name = f[3], mod = f[4], totalMs = tonumber(f[5]),
                                         maxFrameMs = tonumber(f[7]), frames = uBlock and uBlock.frames or 0 })
                end
            end
        end
    end
    return data
end

--- nvidia-smi CSV: "2026/12/12 01:12:51.162, 21, 9, 7230, 12282, 1695, 46.87, 42, P3, 0x..."
function M.parseGpu(texts)
    local samples = {}
    for _, text in ipairs(texts or {}) do
        for line in (text .. "\n"):gmatch("([^\n]*)\n") do
            local y, mo, d, h, mi, s, rest = line:match("^%s*(%d%d%d%d)/(%d%d)/(%d%d) (%d%d):(%d%d):([%d%.]+)%s*,(.*)$")
            if y ~= nil then
                local f = split(rest, ",")
                local util = tonumber((f[1] or ""):match("[%d%.]+"))
                if util ~= nil then
                    table.insert(samples, {
                        sec = absSeconds(tonumber(y), tonumber(mo), tonumber(d), tonumber(h), tonumber(mi), tonumber(s)),
                        util = util, memUsed = tonumber((f[3] or ""):match("[%d%.]+")),
                        memTotal = tonumber((f[4] or ""):match("[%d%.]+")) })
                end
            end
        end
    end
    table.sort(samples, function(a, b)
        return a.sec < b.sec
    end)
    return samples
end

---------------------------------------------------------------------------
-- analysis
---------------------------------------------------------------------------
--- average GPU load of the samples in (from, to]; nil if none
local function gpuBetween(samples, from, to)
    local sum, n, mem, memTotal = 0, 0, 0, nil
    -- samples are sorted; binary search for the first one after `from`
    local lo, hi = 1, #samples + 1
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if samples[mid].sec <= from then
            lo = mid + 1
        else
            hi = mid
        end
    end
    for i = lo, #samples do
        local s = samples[i]
        if s.sec > to then
            break
        end
        sum = sum + s.util
        n = n + 1
        if s.memUsed and s.memUsed > mem then
            mem = s.memUsed
            memTotal = s.memTotal
        end
    end
    if n == 0 then
        return nil
    end
    return sum / n, mem, memTotal
end

local function mergeTotals(data)
    local mods, game, vehicles = {}, {}, {}
    local frames, probe = 0, 0
    local byName = {}
    for _, block in pairs(data.U) do
        frames = frames + block.frames
        for _, b in ipairs(block.buckets) do
            byName[b.name] = (byName[b.name] or 0) + b.totalMs
        end
    end
    for name, total in pairs(byName) do
        local entry = { name = name:gsub("^mod:", ""):gsub("^game:", ""), totalMs = total,
                        msPerFrame = frames > 0 and total / frames or 0 }
        if name:sub(1, 4) == "mod:" then
            table.insert(mods, entry)
        elseif name == "probe" then
            probe = entry.msPerFrame
        else
            table.insert(game, entry)
        end
    end
    local vByKey = {}
    for _, seg in pairs(data.V) do
        for _, v in ipairs(seg) do
            local key = v.name .. "\0" .. v.mod
            local e = vByKey[key]
            if e == nil then
                e = { name = v.name, mod = v.mod, totalMs = 0, maxFrameMs = 0 }
                vByKey[key] = e
                table.insert(vehicles, e)
            end
            e.totalMs = e.totalMs + v.totalMs
            e.maxFrameMs = math.max(e.maxFrameMs, v.maxFrameMs or 0)
        end
    end
    for _, v in ipairs(vehicles) do
        v.msPerFrame = frames > 0 and v.totalMs / frames or 0
    end
    local byTotal = function(a, b)
        return a.totalMs > b.totalMs
    end
    table.sort(mods, byTotal)
    table.sort(game, byTotal)
    table.sort(vehicles, byTotal)
    return mods, game, vehicles, frames, probe
end

local function verdictOf(lowSeconds, gpuLow, luaShareLow, gpuSeconds)
    local v = { lowSeconds = lowSeconds, gpuLow = gpuLow, luaShareLow = luaShareLow, gpuSeconds = gpuSeconds }
    if lowSeconds == 0 then
        v.kind = "ok"
        v.title = "Keine Sekunde unter " .. M.LOW_FPS .. " FPS"
        v.text = "In dieser Messung lag das Spiel immer bei mindestens " .. M.LOW_FPS .. " Bildern pro Sekunde."
    elseif gpuLow == nil then
        v.kind = "nogpu"
        v.title = "Keine Daten der Grafikkarte"
        v.text = "Ohne die Mitschrift der Grafikkarte lässt sich nicht sagen, ob sie der Engpass ist."
    elseif gpuSeconds < M.MIN_GPU_SECONDS then
        v.kind = "fewgpu"
        v.title = "Zu wenige Daten der Grafikkarte"
        v.text = string.format("Nur %d Sekunden unter %d FPS haben Werte der Grafikkarte; für ein Urteil braucht es "
                .. "mindestens %d.", gpuSeconds, M.LOW_FPS, M.MIN_GPU_SECONDS)
        v.gpuLow = nil
    elseif gpuLow >= M.GPU_BOUND then
        v.kind = "gpu"
        v.title = "Die Grafikkarte ist der Engpass"
        v.text = string.format("In den Sekunden unter %d FPS war die Grafikkarte im Schnitt zu %.0f %% ausgelastet. "
                .. "Mods und Spiel-Code zu beschleunigen bringt hier wenig; Grafikeinstellungen (Schatten, "
                .. "Sichtweite, Auflösung, Gras) wirken direkt.", M.LOW_FPS, gpuLow)
    elseif gpuLow <= M.CPU_BOUND then
        v.kind = "cpu"
        v.title = "Der Hauptthread des Spiels ist der Engpass"
        v.text = string.format("In den Sekunden unter %d FPS war die Grafikkarte nur zu %.0f %% ausgelastet: "
                .. "sie wartet auf den Prozessor.", M.LOW_FPS, gpuLow)
        if luaShareLow ~= nil then
            v.text = v.text .. string.format(" Davon war %.0f %% Lua-Code (Spiel und Mods), der Rest ist Arbeit der "
                    .. "Engine auf dem Prozessor (Physik, Vorbereiten der Bilder, Nachladen).", luaShareLow * 100)
        end
    else
        v.kind = "mixed"
        v.title = "Grafikkarte und Hauptthread bremsen beide"
        v.text = string.format("In den Sekunden unter %d FPS war die Grafikkarte zu %.0f %% ausgelastet: "
                .. "mal wartet sie auf den Prozessor, mal der Prozessor auf sie.", M.LOW_FPS, gpuLow)
    end
    return v
end

function M.build(logText, gpuTexts)
    local data = M.parseLog(logText)
    local gpu = M.parseGpu(gpuTexts)
    local a = { data = data, gpu = gpu }

    -- seconds, joined with the graphics card and the latest situation
    local seconds = {}
    local ctxIdx = 0
    local frames, sumFrame, sumLua, sumEngine, sumProbe, slowFrames = 0, 0, 0, 0, 0, 0
    local low, lowGpuSum, lowGpuN, lowLua, lowFrame = 0, 0, 0, 0, 0
    -- logs of PerfProbe 0.1 have no breakdown, only its seconds (W lines): FPS without Lua/engine split
    local source = data.F
    if #source == 0 then
        source = {}
        for _, w in ipairs(data.W) do
            if not w.paused and w.fps ~= nil and w.frames ~= nil and w.frames > 0 then
                table.insert(source, w)
            end
        end
        a.oldLog = #source > 0
    end
    for _, f in ipairs(source) do
        while ctxIdx < #data.C and data.C[ctxIdx + 1].sec <= f.sec do
            ctxIdx = ctxIdx + 1
        end
        local util, mem, memTotal = gpuBetween(gpu, f.sec - 1, f.sec)
        local s = { sec = f.sec, clock = f.clock, fps = f.fps, frameAvg = f.frameAvg, lua = f.lua, engine = f.engine,
                    gpu = util, gpuMem = mem, gpuMemTotal = memTotal, ctx = ctxIdx > 0 and data.C[ctxIdx].ctx or nil,
                    memMB = f.memMB }
        table.insert(seconds, s)
        frames = frames + f.frames
        sumFrame = sumFrame + f.frameAvg * f.frames
        sumLua = sumLua + (f.lua or 0) * f.frames
        sumEngine = sumEngine + (f.engine or f.frameAvg) * f.frames
        sumProbe = sumProbe + (f.probe or 0) * f.frames
        slowFrames = slowFrames + (f.slow50 or 0)
        if f.fps < M.LOW_FPS then
            low = low + 1
            lowLua = lowLua + (f.lua or 0)
            lowFrame = lowFrame + f.frameAvg
            if util ~= nil then
                lowGpuSum = lowGpuSum + util
                lowGpuN = lowGpuN + 1
            end
        end
    end
    a.seconds = seconds
    a.frames = frames
    a.slowFrames = slowFrames
    a.avg = { frame = frames > 0 and sumFrame / frames or 0, lua = frames > 0 and sumLua / frames or 0,
              engine = frames > 0 and sumEngine / frames or 0, probe = frames > 0 and sumProbe / frames or 0 }
    a.verdict = verdictOf(low, lowGpuN > 0 and lowGpuSum / lowGpuN or nil,
            (lowFrame > 0 and not a.oldLog) and lowLua / lowFrame or nil, lowGpuN)

    a.mods, a.game, a.vehicles, a.totalFrames, a.probePerFrame = mergeTotals(data)
    a.modsPerFrame, a.gamePerFrame = 0, 0
    for _, m in ipairs(a.mods) do
        a.modsPerFrame = a.modsPerFrame + m.msPerFrame
    end
    for _, g in ipairs(a.game) do
        a.gamePerFrame = a.gamePerFrame + g.msPerFrame
    end

    -- stutters with the engine's lines around them
    a.stutters = {}
    for _, x in ipairs(data.X) do
        local from = x.sec - (x.frameMs or 0) / 1000 - 1.0
        local to = x.sec + 0.5
        local lines = {}
        for _, e in ipairs(data.engine) do
            if e.sec >= from and e.sec <= to then
                table.insert(lines, e.clock .. "  " .. e.text)
            end
        end
        local util = gpuBetween(gpu, x.sec - 1, x.sec)
        local cause
        if x.gc then
            cause = "Lua-Speicher aufgeräumt"
        elseif x.top[1] ~= nil and x.top[1].value >= 0.5 * x.frameMs then
            cause = x.top[1].name
        elseif (x.engineMs or 0) >= 0.5 * x.frameMs then
            cause = "Engine"
        else
            cause = "verteilt"
        end
        table.insert(a.stutters, { clock = x.clock, sec = x.sec, frameMs = x.frameMs, luaMs = x.luaMs,
                                   engineMs = x.engineMs, memDeltaKB = x.memDeltaKB, gc = x.gc, top = x.top,
                                   vehicles = x.vehicles, ctx = x.ctx, ctxText = x.ctxText, gpu = util,
                                   engineLines = lines, cause = cause })
    end
    a.causes = {}
    for _, s in ipairs(a.stutters) do
        a.causes[s.cause] = (a.causes[s.cause] or 0) + 1
    end

    -- FPS by situation
    local function group(keyFn, labels)
        local g = {}
        for _, s in ipairs(seconds) do
            if s.ctx ~= nil then
                local k = keyFn(s.ctx)
                if k ~= nil then
                    g[k] = g[k] or { n = 0, fps = 0, low = 0 }
                    g[k].n = g[k].n + 1
                    g[k].fps = g[k].fps + s.fps
                    if s.fps < M.LOW_FPS then
                        g[k].low = g[k].low + 1
                    end
                end
            end
        end
        local rows = {}
        for i, label in ipairs(labels) do
            local e = g[i]
            if e ~= nil then
                table.insert(rows, { label = label, seconds = e.n, fps = e.fps / e.n, low = e.low })
            end
        end
        return rows
    end
    a.byCamera = group(function(c)
        if c.camH == nil then
            return nil
        end
        return c.camH < 5 and 1 or (c.camH < 30 and 2 or 3)
    end, { "am Boden (unter 5 m)", "niedrig (5 bis 30 m)", "hoch (über 30 m)" })
    a.byAwake = group(function(c)
        if c.awake == nil then
            return nil
        end
        return c.awake <= 2 and 1 or (c.awake <= 6 and 2 or 3)
    end, { "0 bis 2", "3 bis 6", "mehr als 6" })
    return a
end

---------------------------------------------------------------------------
-- HTML
---------------------------------------------------------------------------
local function esc(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function ms(v)
    return string.format("%.2f", v or 0):gsub("%.", ",")
end

local function n1(v)
    return string.format("%.1f", v or 0):gsub("%.", ",")
end

local function n0(v)
    return string.format("%.0f", v or 0)
end

local function bucketLabel(name)
    local map = { ["other"] = "Spiel: sonstiger Lua-Code", vehicles = "Spiel: Fahrzeuge", placeables = "Spiel: Gebäude",
                  ["game:other"] = "Spiel: sonstiger Lua-Code", ["game:vehicles"] = "Spiel: Fahrzeuge",
                  ["game:placeables"] = "Spiel: Gebäude", probe = "PerfProbe (Messung)" }
    if map[name] then
        return map[name]
    end
    return (name:gsub("^mod:", ""):gsub("^game:", "Spiel: "))
end

local CSS = [[
.viz-root{color-scheme:light;--surface-1:#ffffff;--surface-2:#f5f5f4;--text-primary:#191919;--text-secondary:#666666;
--grid:#e4e4e4;--series-1:#257de0;--series-2:#f47230;--series-3:#00b894;--series-4:#f2a600;--critical:#dc3c3d;--good:#0aac23;
font-family:system-ui,-apple-system,"Segoe UI",sans-serif;background:var(--surface-1);color:var(--text-primary);
max-width:1100px;margin:0 auto;padding:24px;line-height:1.45}
@media (prefers-color-scheme:dark){:root:where(:not([data-theme="light"])) .viz-root{color-scheme:dark;--surface-1:#191919;
--surface-2:#232323;--text-primary:#efefef;--text-secondary:#9c9c9c;--grid:#333333;--series-1:#338ced;--series-2:#e76624;
--series-3:#00a888;--series-4:#d28e05}}
body{margin:0;background:var(--surface-1)}
h1{font-size:24px;margin:0 0 4px} h2{font-size:18px;margin:32px 0 8px} .sub{color:var(--text-secondary);font-size:14px}
.verdict{border-left:4px solid var(--series-1);background:var(--surface-2);padding:12px 16px;margin:16px 0;border-radius:4px}
.verdict b{font-size:18px}
.tiles{display:flex;gap:12px;flex-wrap:wrap;margin:12px 0}
.tile{background:var(--surface-2);border-radius:6px;padding:10px 14px;min-width:150px}
.tile .v{font-size:24px;font-weight:600} .tile .l{font-size:13px;color:var(--text-secondary)}
table{border-collapse:collapse;width:100%;font-size:14px;margin:6px 0}
th,td{text-align:left;padding:5px 8px;border-bottom:1px solid var(--grid);vertical-align:top}
th{color:var(--text-secondary);font-weight:600} td.n,th.n{text-align:right;font-variant-numeric:tabular-nums}
.legend{display:flex;gap:16px;flex-wrap:wrap;font-size:13px;margin:6px 0}
.sw{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:6px;vertical-align:middle}
svg text{fill:var(--text-secondary);font-size:14px} .lines{font-family:ui-monospace,Consolas,monospace;font-size:12px;
color:var(--text-secondary);white-space:pre-wrap}
details summary{cursor:pointer;color:var(--text-secondary);font-size:13px}
]]

--- one stacked horizontal bar: where the average frame goes
local function breakdownBar(parts, total)
    local w, h = 1000, 36
    local x = 0
    local out = { string.format('<svg viewBox="0 0 %d %d" width="100%%" role="img" aria-label="Aufteilung eines Bildes">', w, h) }
    for i, p in ipairs(parts) do
        local pw = total > 0 and p.ms / total * w or 0
        if pw > 0 then
            local gap = i < #parts and 2 or 0
            table.insert(out, string.format('<rect x="%.1f" y="0" width="%.1f" height="%d" rx="4" fill="var(%s)"><title>%s: %s ms</title></rect>',
                    x, math.max(pw - gap, 0.5), h, p.color, esc(p.label), ms(p.ms)))
            x = x + pw
        end
    end
    table.insert(out, "</svg>")
    local legend = { '<div class="legend">' }
    for _, p in ipairs(parts) do
        table.insert(legend, string.format('<span><span class="sw" style="background:var(%s)"></span>%s: <b>%s ms</b> (%s %%)</span>',
                p.color, esc(p.label), ms(p.ms), n0(total > 0 and p.ms / total * 100 or 0)))
    end
    table.insert(legend, "</div>")
    return table.concat(out) .. table.concat(legend)
end

--- a line over the seconds of the measurement; one series, one axis
local function lineChart(seconds, field, maxY, unit, label, guide)
    local w, h, padL, padB, padT = 1000, 170, 40, 22, 8
    local n = #seconds
    if n < 2 then
        return '<p class="sub">Zu wenige Messwerte.</p>'
    end
    local t0, t1 = seconds[1].sec, seconds[n].sec
    local function px(sec)
        return padL + (sec - t0) / math.max(t1 - t0, 1) * (w - padL - 4)
    end
    local function py(v)
        return padT + (1 - math.min(v, maxY) / maxY) * (h - padT - padB)
    end
    local out = { string.format('<svg viewBox="0 0 %d %d" width="100%%" role="img" aria-label="%s">', w, h, esc(label)) }
    for _, gv in ipairs({ 0, maxY / 2, maxY }) do
        table.insert(out, string.format('<line x1="%d" x2="%d" y1="%.1f" y2="%.1f" stroke="var(--grid)" stroke-width="1"/>'
                .. '<text x="%d" y="%.1f" text-anchor="end">%s</text>', padL, w - 4, py(gv), py(gv), padL - 6, py(gv) + 4, n0(gv)))
    end
    if guide ~= nil then
        table.insert(out, string.format('<line x1="%d" x2="%d" y1="%.1f" y2="%.1f" stroke="var(--critical)" stroke-width="1" stroke-dasharray="4 4"/>'
                .. '<text x="%d" y="%.1f">%s</text>', padL, w - 4, py(guide.value), py(guide.value), padL + 4, py(guide.value) - 4,
                esc(guide.label)))
    end
    local pts, gapOpen = {}, false
    local paths = {}
    for _, s in ipairs(seconds) do
        local v = s[field]
        if v ~= nil then
            table.insert(pts, string.format("%.1f,%.1f", px(s.sec), py(v)))
        elseif #pts > 0 then
            table.insert(paths, pts)
            pts = {}
        end
    end
    if #pts > 0 then
        table.insert(paths, pts)
    end
    for _, p in ipairs(paths) do
        table.insert(out, '<polyline fill="none" stroke="var(--series-1)" stroke-width="2" stroke-linejoin="round" points="'
                .. table.concat(p, " ") .. '"/>')
    end
    -- hover: one invisible strip per 5 s with the values
    local step = math.max(1, math.floor(n / 400))
    for i = 1, n, step do
        local s = seconds[i]
        local x = px(s.sec)
        local nextX = px(seconds[math.min(i + step, n)].sec)
        local v = s[field]
        table.insert(out, string.format('<rect x="%.1f" y="%d" width="%.1f" height="%d" fill="transparent"><title>%s: %s %s</title></rect>',
                x, padT, math.max(nextX - x, 1), h - padT - padB, s.clock:sub(1, 8), v and n1(v) or "–", unit))
    end
    -- time labels
    for k = 0, 4 do
        local i = math.max(1, math.floor(k / 4 * (n - 1)) + 1)
        local s = seconds[i]
        table.insert(out, string.format('<text x="%.1f" y="%d" text-anchor="%s">%s</text>', px(s.sec), h - 6,
                k == 0 and "start" or (k == 4 and "end" or "middle"), s.clock:sub(1, 5)))
    end
    table.insert(out, "</svg>")
    return table.concat(out)
end

local function tableHtml(headers, rows, numeric)
    local out = { "<table><tr>" }
    for i, hd in ipairs(headers) do
        table.insert(out, string.format('<th%s>%s</th>', numeric[i] and ' class="n"' or "", esc(hd)))
    end
    table.insert(out, "</tr>")
    for _, r in ipairs(rows) do
        table.insert(out, "<tr>")
        for i, c in ipairs(r) do
            table.insert(out, string.format('<td%s>%s</td>', numeric[i] and ' class="n"' or "", c))
        end
        table.insert(out, "</tr>")
    end
    table.insert(out, "</table>")
    return table.concat(out)
end

local CTX_LABELS = { { "veh", "Fahrzeuge" }, { "awake", "davon in Bewegung" }, { "pallets", "Paletten" },
                     { "ai", "Helfer" }, { "bales", "Ballen" }, { "logs", "Stämme" }, { "animals", "Tiere" },
                     { "camH", "Kamerahöhe m" }, { "hour", "Uhrzeit im Spiel" } }

local function ctxText(ctx)
    if ctx == nil then
        return "–"
    end
    local parts = {}
    for _, l in ipairs(CTX_LABELS) do
        if ctx[l[1]] ~= nil then
            table.insert(parts, l[2] .. " " .. esc(ctx[l[1]]))
        end
    end
    return table.concat(parts, ", ")
end

function M.render(a)
    local h = {}
    local function add(s)
        h[#h + 1] = s
    end
    add('<!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">')
    add("<title>FS25 – Wohin die Bildzeit geht</title><style>" .. CSS .. "</style></head><body><div class=\"viz-root\">")
    add("<h1>Wohin die Bildzeit geht</h1>")
    local first, last = a.seconds[1], a.seconds[#a.seconds]
    add(string.format('<div class="sub">Messung %s bis %s, %d Sekunden, %d Bilder. Gemessen hat PerfProbe; '
            .. 'die Grafikkarte hat nvidia-smi mitgeschrieben (%d Werte).</div>',
            first and first.clock:sub(1, 8) or "–", last and last.clock:sub(1, 8) or "–", #a.seconds, a.frames, #a.gpu))

    add(string.format('<div class="verdict"><b>%s</b><br>%s</div>', esc(a.verdict.title), esc(a.verdict.text)))

    local low = a.verdict.lowSeconds
    add('<div class="tiles">')
    add(string.format('<div class="tile"><div class="v">%s</div><div class="l">FPS im Schnitt (ohne Frame Generation)</div></div>',
            n1(a.avg.frame > 0 and 1000 / a.avg.frame or 0)))
    add(string.format('<div class="tile"><div class="v">%d von %d</div><div class="l">Sekunden unter %d FPS</div></div>',
            low, #a.seconds, M.LOW_FPS))
    add(string.format('<div class="tile"><div class="v">%d</div><div class="l">Ruckler (Bilder über 50 ms)</div></div>',
            a.slowFrames))
    if a.verdict.gpuLow ~= nil then
        add(string.format('<div class="tile"><div class="v">%s %%</div><div class="l">Grafikkarte ausgelastet, wenn unter %d FPS</div></div>',
                n0(a.verdict.gpuLow), M.LOW_FPS))
    end
    add("</div>")

    if a.oldLog then
        add('<p class="sub">Dieses Log stammt von PerfProbe 0.1: es zeigt nur die FPS, noch keine Aufteilung auf '
                .. 'Spiel, Mods und Engine.</p>')
    else
    add("<h2>Ein Bild im Schnitt</h2>")
    local game = math.max(a.avg.lua - a.modsPerFrame - a.probePerFrame, 0)
    if a.gamePerFrame > 0 then
        game = a.gamePerFrame
    end
    local parts = {
        { label = "Engine (Grafik, Physik, Laden)", ms = a.avg.engine, color = "--series-1" },
        { label = "Spiel (Lua)", ms = game, color = "--series-2" },
        { label = "Mods (Lua)", ms = a.modsPerFrame, color = "--series-3" },
        { label = "Messung", ms = a.probePerFrame, color = "--series-4" },
    }
    add(breakdownBar(parts, a.avg.frame))
    add('<p class="sub">Die Engine-Zeit misst PerfProbe nicht direkt, sie ist der Rest: Bildzeit minus Lua-Zeit. '
            .. 'Ob sie auf der Grafikkarte oder dem Prozessor liegt, sagt die Auslastung der Grafikkarte.</p>')
    end

    add("<h2>FPS über die Zeit</h2>")
    add(lineChart(a.seconds, "fps", 120, "FPS", "FPS pro Sekunde", { value = M.LOW_FPS, label = M.LOW_FPS .. " FPS" }))
    if #a.gpu > 0 then
        add("<h2>Auslastung der Grafikkarte</h2>")
        add(lineChart(a.seconds, "gpu", 100, "%", "Auslastung der Grafikkarte in Prozent"))
        local memMax, memTotal = 0, nil
        for _, s in ipairs(a.seconds) do
            if s.gpuMem and s.gpuMem > memMax then
                memMax, memTotal = s.gpuMem, s.gpuMemTotal
            end
        end
        if memTotal ~= nil then
            add(string.format('<p class="sub">Grafikspeicher höchstens %s von %s MB belegt.%s</p>', n0(memMax), n0(memTotal),
                    memMax > 0.95 * memTotal and " Das ist fast voll: dann muss die Karte Texturen nachladen, das ruckelt." or ""))
        end
    end

    local rows = {}
    if #a.mods > 0 then
    add("<h2>Mods nach Zeit pro Bild</h2>")
    for i, m in ipairs(a.mods) do
        if i > 25 then
            break
        end
        table.insert(rows, { esc(m.name), ms(m.msPerFrame) })
    end
    add(tableHtml({ "Mod", "ms pro Bild" }, rows, { false, true }))
    end
    if #a.game > 0 then
    add("<h2>Spiel-Code nach Zeit pro Bild</h2>")
    rows = {}
    for _, g in ipairs(a.game) do
        table.insert(rows, { esc(bucketLabel(g.name)), ms(g.msPerFrame) })
    end
    add(tableHtml({ "Teil", "ms pro Bild" }, rows, { false, true }))
    end

    if #a.vehicles > 0 then
    add("<h2>Teuerste Fahrzeuge (mit dem Code ihrer Mods)</h2>")
    rows = {}
    for i, v in ipairs(a.vehicles) do
        if i > 15 then
            break
        end
        table.insert(rows, { esc(v.name), esc(v.mod), ms(v.msPerFrame), ms(v.maxFrameMs) })
    end
    add(tableHtml({ "Fahrzeug", "aus Mod", "ms pro Bild", "höchstens in einem Bild" }, rows, { false, false, true, true }))
    end

    if #a.byCamera > 0 or #a.byAwake > 0 then
        add("<h2>FPS nach Lage im Spiel</h2>")
        rows = {}
        for _, r in ipairs(a.byCamera) do
            table.insert(rows, { "Kamera " .. esc(r.label), n1(r.fps), tostring(r.seconds), tostring(r.low) })
        end
        for _, r in ipairs(a.byAwake) do
            table.insert(rows, { esc(r.label) .. " Fahrzeuge in Bewegung", n1(r.fps), tostring(r.seconds), tostring(r.low) })
        end
        add(tableHtml({ "Lage", "FPS im Schnitt", "Sekunden", "davon unter " .. M.LOW_FPS .. " FPS" }, rows,
                { false, true, true, true }))
    end

    if #a.stutters > 0 then
    add("<h2>Ruckler</h2>")
    local causeRows = {}
    for cause, n in pairs(a.causes) do
        table.insert(causeRows, { cause = cause, n = n })
    end
    table.sort(causeRows, function(x, y)
        return x.n > y.n
    end)
    rows = {}
    for _, c in ipairs(causeRows) do
        table.insert(rows, { esc(bucketLabel(c.cause)), tostring(c.n) })
    end
    add(tableHtml({ "Hauptursache", "Ruckler" }, rows, { false, true }))
    rows = {}
    local sorted = {}
    for _, s in ipairs(a.stutters) do
        table.insert(sorted, s)
    end
    table.sort(sorted, function(x, y)
        return x.frameMs > y.frameMs
    end)
    for i, s in ipairs(sorted) do
        if i > 40 then
            break
        end
        local top = {}
        for j, t in ipairs(s.top) do
            if j > 3 then
                break
            end
            table.insert(top, esc(bucketLabel(t.name)) .. " " .. ms(t.value))
        end
        local veh = {}
        for _, v in ipairs(s.vehicles) do
            table.insert(veh, esc(v.name) .. " " .. ms(v.value))
        end
        local lines = #s.engineLines > 0 and ('<details><summary>' .. #s.engineLines .. ' Zeilen der Engine</summary><div class="lines">'
                .. esc(table.concat(s.engineLines, "\n")) .. '</div></details>') or ""
        table.insert(rows, { esc(s.clock:sub(1, 12)), n0(s.frameMs), n0(s.luaMs), n0(s.engineMs),
                             n1((s.memDeltaKB or 0) / 1024) .. (s.gc and " (aufgeräumt)" or ""),
                             s.gpu and n0(s.gpu) or "–", table.concat(top, "<br>") .. (#veh > 0 and ("<br>Fahrzeuge: " .. table.concat(veh, ", ")) or ""),
                             ctxText(s.ctx) .. lines })
    end
    add('<p class="sub">Die 40 längsten Ruckler. Zeiten in ms; Speicher = Änderung des Lua-Speichers in MB.</p>')
    add(tableHtml({ "Uhrzeit", "Bild", "Lua", "Engine", "Speicher", "Grafikkarte %", "Am meisten Zeit", "Lage im Spiel" }, rows,
            { false, true, true, true, true, true, false, false }))
    end
    add("</div></body></html>")
    return table.concat(h, "\n")
end

---------------------------------------------------------------------------
-- command line
---------------------------------------------------------------------------
local function readFile(path)
    local f = assert(io.open(path, "rb"))
    local t = f:read("*a")
    f:close()
    return t
end

local function main(args)
    assert(args[1] and args[2], "usage: luajit tools/fps_report.lua <log.txt> <report.html> [gpu.csv ...]")
    local gpuTexts = {}
    for i = 3, #args do
        table.insert(gpuTexts, readFile(args[i]))
    end
    local a = M.build(readFile(args[1]), gpuTexts)
    local f = assert(io.open(args[2], "wb"))
    f:write(M.render(a))
    f:close()
    print(string.format("%d seconds, %d stutters, verdict: %s -> %s", #a.seconds, #a.stutters, a.verdict.kind, args[2]))
end

if arg ~= nil and arg[0] ~= nil and arg[0]:gsub("\\", "/"):match("fps_report%.lua$") then
    main(arg)
end

FpsReport = M
return M
