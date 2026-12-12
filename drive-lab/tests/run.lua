-- drive-lab test entry point: luajit drive-lab/tests/run.lua [luaunit options] [TestClass[.testMethod] ...]
-- Runs every drive-lab/tests/test_*.lua. TEST_ONLY=<Lua pattern> loads only matching files.
-- The whole suite (no test names, no -p / -x patterns, no TEST_ONLY) also runs the Pester tests of the web server's
-- helpers (tools/*.Tests.ps1, Windows PowerShell) at the end and counts them into the exit code. PESTER=0 leaves
-- them out, PESTER=1 runs them with a selection too.
-- Red here means broken: the suite asserts no timings. The time budgets are benchmarks (tests/bench_*.lua), run on
-- their own with luajit drive-lab/tests/bench.lua [name ...] or luajit drive-lab/tests/run.lua --bench [name ...]
-- (warm-up, best of several runs, a table of measured value against budget; see tests/bench.lua).
local script = (arg and arg[0] or "drive-lab/tests/run.lua"):gsub("\\", "/")
local testsDir = script:match("^(.*)/[^/]*$") or "."
LAB = testsDir:gsub("/?tests$", "")
if LAB == "" then
    LAB = "."
end
package.path = table.concat({ LAB .. "/lua/?.lua", LAB .. "/../tests/lib/?.lua", package.path }, ";")

if (...) == "--bench" then
    -- the benchmarks instead of the suite (bench.lua exits with their result)
    assert(loadfile(testsDir .. "/bench.lua"))(select(2, ...))
end

local lu = require("luaunit")
local isWindows = package.config:sub(1, 1) == "\\"

-- luaunit 3.3 has no skip. lu.skip(reason) ends the test early (as luaunit's success() does: it counts as passed)
-- and notes it; the skipped tests and their reasons are listed at the end.
local runner = lu.LuaUnit.new()
local skipped = {}
if lu.skip == nil then
    function lu.skip(reason)
        local node = runner.result and runner.result.currentNode
        skipped[#skipped + 1] = { test = node and node.testName or "?", reason = tostring(reason) }
        error(lu.SUCCESS_PREFIX, 2)
    end
end

local function listTestFiles()
    local cmd = isWindows and ('dir /b "' .. testsDir:gsub("/", "\\") .. '\\test_*.lua" 2>nul')
            or ('ls "' .. testsDir .. '" 2>/dev/null')
    local names = {}
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        local name = line:match("^(test_[%w_]+)%.lua%s*$")
        if name then
            table.insert(names, name)
        end
    end
    pipe:close()
    table.sort(names)
    return names
end

--- does the command line pick tests (names, -p / -x patterns), or only set options (-v, -o text, ...)
local function selects(args)
    local withValue = { ["-o"] = true, ["--output"] = true, ["-n"] = true, ["--name"] = true, ["-r"] = true,
                        ["--repeat"] = true }
    local i = 1
    while i <= #args do
        local a = args[i]
        if a == "-p" or a == "--pattern" or a == "-x" or a == "--exclude" then
            return true
        elseif withValue[a] then
            i = i + 1
        elseif a:sub(1, 1) ~= "-" then
            return true
        end
        i = i + 1
    end
    return false
end

--- the Pester tests (tools/*.Tests.ps1): -> failed (number, a run that gives no result counts as one), its summary
local function runPester()
    local shell = isWindows and "powershell" or "pwsh"
    local files = {}
    local cmd = isWindows and ('dir /b "' .. (LAB .. "/tools"):gsub("/", "\\") .. '\\*.Tests.ps1" 2>nul')
            or ('ls "' .. LAB .. '/tools" 2>/dev/null')
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        line = line:gsub("%s+$", "")
        if line:match("%.Tests%.ps1$") then files[#files + 1] = LAB .. "/tools/" .. line end
    end
    pipe:close()
    if #files == 0 then return 0, "no Pester tests" end
    local quoted = {}
    for i, f in ipairs(files) do quoted[i] = "'" .. f:gsub("'", "''") .. "'" end
    local ps = "Invoke-Pester -Script " .. table.concat(quoted, ",")
    local line = shell .. ' -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' .. ps .. '" 2>&1'
    local out = {}
    pipe = io.popen(line)
    for l in pipe:lines() do out[#out + 1] = l end
    pipe:close()
    local passed, failed
    for _, l in ipairs(out) do
        local p, f = l:match("Passed:%s*(%d+)%s+Failed:%s*(%d+)")
        if p then passed, failed = tonumber(p), tonumber(f) end
    end
    if passed == nil then
        return 1, "Pester gave no result (" .. shell .. "):\n" .. table.concat(out, "\n")
    end
    local report = {}
    if failed > 0 then
        -- the failed tests and what they said (Pester marks them [-], their messages follow indented)
        local inFailure = false
        for _, l in ipairs(out) do
            if l:match("^%s*%[%-%]") then inFailure = true
            elseif l:match("^%s*%[%+%]") or l:match("^Describing") then inFailure = false end
            if inFailure then report[#report + 1] = l end
        end
    end
    report[#report + 1] = string.format("Pester (%s): %d passed, %d failed", table.concat(files, ", "), passed, failed)
    return failed, table.concat(report, "\n")
end

local only = os.getenv("TEST_ONLY")
for _, name in ipairs(listTestFiles()) do
    if only == nil or name:find(only) then
        dofile(testsDir .. "/" .. name .. ".lua")
    end
end

local args = { ... }
local failures = runner:runSuite(...)

if #skipped > 0 then
    print(string.format("\nSkipped %d (counted as passed above):", #skipped))
    for _, s in ipairs(skipped) do print("  " .. s.test .. ": " .. s.reason) end
end

local pester = os.getenv("PESTER")
if pester == "1" or (pester ~= "0" and only == nil and not selects(args)) then
    local failed, report = runPester()
    print("\n" .. report)
    failures = failures + failed
    print(failures == 0 and "All green (luaunit and Pester)." or string.format("FAILED: %d (luaunit and Pester)", failures))
end
os.exit(math.min(failures, 255))
