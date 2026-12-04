-- Test entry point: luajit tests/run.lua [luaunit options]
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

-- every file tests/test_*.lua registers its Test* tables as globals
local testFiles = { "test_perfprobe" }
for _, name in ipairs(testFiles) do
    require(name)
end

os.exit(lu.LuaUnit.run(...))
