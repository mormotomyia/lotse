-- Test entry point: luajit tests/run.lua [luaunit options]
-- Runs every tests/test_*.lua. Set the environment variable TEST_ONLY to a Lua pattern to run only
-- matching files, e.g. TEST_ONLY=perfprobe runs test_perfprobe.lua.
-- Finds the repo root from its own path, so it works from any working directory.
local script = arg and arg[0] or "tests/run.lua"
local testsDir = script:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
ROOT = testsDir:gsub("/?tests$", "")
if ROOT == "" then
    ROOT = "."
end

package.path = table.concat({
    testsDir .. "/?.lua",
    testsDir .. "/lib/?.lua",
    testsDir .. "/mocks/?.lua",
    package.path,
}, ";")

local lu = require("luaunit")

local function listTestFiles()
    local isWindows = package.config:sub(1, 1) == "\\"
    local cmd
    if isWindows then
        cmd = 'dir /b "' .. testsDir:gsub("/", "\\") .. '\\test_*.lua" 2>nul'
    else
        cmd = 'ls "' .. testsDir .. '" 2>/dev/null'
    end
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

local only = os.getenv("TEST_ONLY")
local loaded = 0
for _, name in ipairs(listTestFiles()) do
    if only == nil or only == "" or name:find(only) then
        require(name)
        loaded = loaded + 1
    end
end
if loaded == 0 then
    print("no test files matched" .. (only and (" TEST_ONLY=" .. only) or ""))
    os.exit(1)
end

os.exit(lu.LuaUnit.run(...))
