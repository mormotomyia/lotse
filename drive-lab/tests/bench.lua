--[[
drive-lab benchmarks: luajit drive-lab/tests/bench.lua [name ...]   (or: luajit drive-lab/tests/run.lua --bench [name ...])

The timing budgets live here, not in the test suite (decided by the user 2026-12-12): the suite (tests/run.lua) says
"red = broken"; a busy machine (the user plays Farming Simulator 25 on it at the same time) must not turn it red.

Runs every drive-lab/tests/bench_*.lua. A name on the command line picks the benchmarks whose name or file contains
it (plain text, any of them). BENCH_RUNS=<n> overrides every benchmark's number of measured runs.

A bench file registers its benchmarks with the global Bench:
    Bench.add {
        name = "...",                       -- shown in the table; what the command line matches
        from = "tests/test_x.lua TestX.testY", -- where the budget came from (informational)
        warmup = 1,                         -- runs before the measured ones (LuaJIT compiles; caches fill)
        runs = 5,                           -- measured runs
        setup = function() return ctx end, -- optional, once, not timed; Bench.skip(reason) skips the benchmark
        run = function(ctx) return { key = number, ... } end,   -- one sample: named values (smaller is better)
        budgets = {                         -- the rows of the table
            { what = "...", unit = "ms", value = function(s) return s.key end, max = 0.5 },
            { what = "...", value = ..., max = function(best) return best.other * 1.25 end }, -- a relative budget
            { what = "...", value = ... },  -- no max: shown for information only
        },
    }
Robust value: each key's best (the minimum) over the measured runs, which the machine's other work can only make
larger; a budget row's value is taken from the bests (and, for information, from the medians). A benchmark fails
when a row's best value is over its max. A full garbage collection runs before every measured run.

The user's budgets (2026-12-12): in the game the hard ceiling is 5 ms per frame for the whole mod (target 3 ms); in
the lab level 0 for 50 vehicles <= 0.5 ms, level-1 work <= 0.5 ms, total <= 2 ms.
]]
local script = (arg and arg[0] or "drive-lab/tests/bench.lua"):gsub("\\", "/")
local testsDir = script:match("^(.*)/[^/]*$") or "."
LAB = testsDir:gsub("/?tests$", "")
if LAB == "" then
    LAB = "."
end
package.path = table.concat({ LAB .. "/lua/?.lua", LAB .. "/../tests/lib/?.lua", package.path }, ";")

local isWindows = package.config:sub(1, 1) == "\\"

Bench = { list = {} }

local SKIP = {}

function Bench.add(b)
    assert(type(b.name) == "string" and type(b.run) == "function" and type(b.budgets) == "table",
            "Bench.add: name, run and budgets")
    b.file = Bench.currentFile
    Bench.list[#Bench.list + 1] = b
end

function Bench.skip(reason)
    error({ [SKIP] = tostring(reason) }, 0)
end

local function listBenchFiles()
    local cmd = isWindows and ('dir /b "' .. testsDir:gsub("/", "\\") .. '\\bench_*.lua" 2>nul')
            or ('ls "' .. testsDir .. '" 2>/dev/null')
    local names = {}
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        local name = line:match("^(bench_[%w_]+)%.lua%s*$")
        if name then names[#names + 1] = name end
    end
    pipe:close()
    table.sort(names)
    return names
end

local function median(values)
    local s = {}
    for i, v in ipairs(values) do s[i] = v end
    table.sort(s)
    local n = #s
    if n == 0 then return nil end
    if n % 2 == 1 then return s[(n + 1) / 2] end
    return (s[n / 2] + s[n / 2 + 1]) / 2
end

--- the samples ({ { key = value } }) -> best (minimum per key), median per key
local function summarize(samples)
    local byKey = {}
    for _, sample in ipairs(samples) do
        for k, v in pairs(sample) do
            byKey[k] = byKey[k] or {}
            table.insert(byKey[k], v)
        end
    end
    local best, med = {}, {}
    for k, values in pairs(byKey) do
        best[k] = math.min(unpack(values))
        med[k] = median(values)
    end
    return best, med
end

local function fmt(v)
    if v == nil then return "-" end
    if math.abs(v) >= 100 then return string.format("%.0f", v) end
    if math.abs(v) >= 10 then return string.format("%.1f", v) end
    return string.format("%.3f", v)
end

local function pad(s, w)
    s = tostring(s)
    return #s >= w and s or s .. string.rep(" ", w - #s)
end

local function lpad(s, w)
    s = tostring(s)
    return #s >= w and s or string.rep(" ", w - #s) .. s
end

--- one benchmark: -> "pass" | "fail" | "skip" | "error", its table lines
local function runBenchmark(b)
    local runs = tonumber(os.getenv("BENCH_RUNS")) or b.runs or 5
    local warmup = b.warmup or 1
    local ok, res = pcall(function()
        local ctx = b.setup and b.setup() or nil
        for _ = 1, warmup do b.run(ctx) end
        local samples = {}
        for i = 1, runs do
            collectgarbage("collect")
            samples[i] = b.run(ctx)
        end
        return samples
    end)
    if not ok then
        if type(res) == "table" and res[SKIP] then return "skip", { "  skipped: " .. res[SKIP] } end
        return "error", { "  error: " .. tostring(res) }
    end
    local best, med = summarize(res)
    local lines = {}
    local failed = false
    for _, row in ipairs(b.budgets) do
        local v, vm = row.value(best), row.value(med)
        local max = row.max
        if type(max) == "function" then max = max(best) end
        local result = "info"
        if max ~= nil then
            if v <= max then result = "ok" else result = "OVER"; failed = true end
        end
        local unit = row.unit or ""
        lines[#lines + 1] = "  " .. pad(row.what, 46) .. lpad(fmt(v), 9) .. lpad(fmt(vm), 9)
                .. lpad(max and ("<= " .. fmt(max)) or "-", 11) .. " " .. pad(unit, 3) .. "  " .. result
    end
    return failed and "fail" or "pass", lines
end

local picks = { ... }
local function picked(b)
    if #picks == 0 then return true end
    for _, p in ipairs(picks) do
        if b.name:find(p, 1, true) or (b.file and b.file:find(p, 1, true)) then return true end
    end
    return false
end

for _, name in ipairs(listBenchFiles()) do
    Bench.currentFile = name
    dofile(testsDir .. "/" .. name .. ".lua")
end
Bench.currentFile = nil

local counts = { pass = 0, fail = 0, skip = 0, error = 0 }
local failedNames = {}
print(string.format("drive-lab benchmarks (best of the measured runs after the warm-up; %s)",
        os.getenv("BENCH_RUNS") and ("BENCH_RUNS=" .. os.getenv("BENCH_RUNS")) or "runs per benchmark"))
for _, b in ipairs(Bench.list) do
    if picked(b) then
        local t0 = os.clock()
        print(string.format("\n%s  [%s; %s, warm-up %d, runs %d]", b.name, b.file, b.from or "-", b.warmup or 1,
                tonumber(os.getenv("BENCH_RUNS")) or b.runs or 5))
        local status, lines = runBenchmark(b)
        if status == "pass" or status == "fail" then
            print("  " .. pad("measured", 46) .. lpad("best", 9) .. lpad("median", 9) .. lpad("budget", 11))
        end
        for _, l in ipairs(lines) do print(l) end
        print(string.format("  -> %s (%.1f s)", status == "pass" and "within budget" or status == "fail"
                and "OVER BUDGET" or status, os.clock() - t0))
        counts[status] = counts[status] + 1
        if status == "fail" or status == "error" then failedNames[#failedNames + 1] = b.name end
    end
end

print(string.format("\nBenchmarks: %d within budget, %d over budget, %d errors, %d skipped", counts.pass, counts.fail,
        counts.error, counts.skip))
if #failedNames > 0 then print("  " .. table.concat(failedNames, "\n  ")) end
os.exit(math.min(counts.fail + counts.error, 255))
