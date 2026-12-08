-- drive-lab test entry point: luajit drive-lab/tests/run.lua [luaunit options]
-- Runs every drive-lab/tests/test_*.lua. TEST_ONLY=<Lua pattern> runs only matching files.
local script = (arg and arg[0] or "drive-lab/tests/run.lua"):gsub("\\", "/")
local testsDir = script:match("^(.*)/[^/]*$") or "."
LAB = testsDir:gsub("/?tests$", "")
if LAB == "" then
    LAB = "."
end
package.path = table.concat({ LAB .. "/lua/?.lua", LAB .. "/../tests/lib/?.lua", package.path }, ";")

local lu = require("luaunit")

local function listTestFiles()
    local isWindows = package.config:sub(1, 1) == "\\"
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

local only = os.getenv("TEST_ONLY")
for _, name in ipairs(listTestFiles()) do
    if only == nil or name:find(only) then
        dofile(testsDir .. "/" .. name .. ".lua")
    end
end
os.exit(lu.LuaUnit.run(...))
