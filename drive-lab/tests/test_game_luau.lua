--[[
The converted modules in Luau itself, the Lua the game runs (features/game_link.feature): the official luau.exe, which is
nearer to the game than LuaJIT. It is looked for at LOTSE_LUAU (the program), then in build/luau*/bin; without it these
tests are skipped. What runs here gets no coroutine: only the mod's loader has a stand-in for it.
]]
local lu = require("luaunit")

local ROOT = LAB .. "/.."
local Build = dofile(ROOT .. "/game/build.lua")
local Convert = dofile(ROOT .. "/game/convert/convert.lua")
local isWindows = package.config:sub(1, 1) == "\\"

local function readable(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

local function luau()
    local given = os.getenv("LOTSE_LUAU")
    if given and given ~= "" then return given end
    if isWindows then
        local pipe = io.popen('dir /b /ad "' .. (ROOT .. "/build"):gsub("/", "\\") .. '\\luau*" 2>nul')
        for line in pipe:lines() do
            local path = ROOT .. "/build/" .. line:gsub("%s+$", "") .. "/bin/luau.exe"
            if readable(path) then
                pipe:close()
                return path
            end
        end
        pipe:close()
    end
    return lu.skip("no luau.exe (LOTSE_LUAU, or build/luau*/bin)")
end

--- runs a script in Luau -> what it prints, as lines
local function run(program, script)
    local path = os.tmpname()
    if isWindows and not path:match("^%a:") then path = (os.getenv("TEMP") or ".") .. path end
    path = path .. ".luau"
    local f = assert(io.open(path, "wb"))
    f:write(script)
    f:close()
    local pipe = io.popen('""' .. program:gsub("/", "\\") .. '" "' .. path .. '" 2>&1"')
    local out = {}
    for line in pipe:lines() do out[#out + 1] = (line:gsub("\r$", "")) end
    pipe:close()
    os.remove(path)
    return out
end

--- the loader and every converted module in one script
local function mod()
    local parts = { Build.read(ROOT .. "/game/FS25_Lotse/scripts/Loader.lua"), "\n" }
    for _, m in ipairs((Build.converted(Build.modules(LAB .. "/lua")))) do parts[#parts + 1] = Build.wrap(m.name, m.source) end
    return table.concat(parts)
end

--- what both Luas do: plans a way a little at a time; prints how often it waited and the way
local PLAN = [[
local job = Planner.start({ start = { x = 0, z = 0, yaw = 0 }, goal = { x = 14, z = 50, yaw = 0 }, vehicle = "rig",
    tractor = "fendt1050", trailer = "cargos750", obstacles = { { { x = -30, z = 24 }, { x = 8, z = 24 }, { x = 8, z = 28 }, { x = -30, z = 28 } },
        { { x = 18, z = 24 }, { x = 40, z = 24 }, { x = 40, z = 28 }, { x = 18, z = 28 } } } })
local waits = 0
while not job:step(300) do waits = waits + 1 end
print(waits, string.format("%.3f", job.units), job.result.expansions)
for _, s in ipairs(job.result.sections) do
    print(tostring(s.reverse), #s.points)
    for _, p in ipairs(s.points) do print(string.format("%.6f %.6f", p.x, p.z)) end
end
]]

local function here(source, values)
    local out = {}
    local env = setmetatable({ print = function(...)
        local parts = {}
        for n = 1, select("#", ...) do parts[n] = tostring((select(n, ...))) end
        out[#out + 1] = table.concat(parts, "\t")
    end }, { __index = _G })
    for k, v in pairs(values) do env[k] = v end
    setfenv(assert(loadstring(source)), env)()
    return out
end

TestGameLuau = {}

-- Scenario: In Luau itself
function TestGameLuau:testAPlanIsTheSame()
    local program = luau()
    local want = here(PLAN, { Planner = require("plan.Planner") })
    local got = run(program, mod() .. "\nlocal Planner = Lotse.require('plan.Planner')\n" .. PLAN)
    lu.assertTrue(#want > 80, #want)
    lu.assertEquals(got, want)
end

function TestGameLuau:testEveryModuleLoads()
    local got = run(luau(), mod() .. "\nfor _, n in ipairs(Lotse.moduleNames()) do print(n, type(Lotse.require(n))) end")
    lu.assertEquals(#got, #Build.modules(LAB .. "/lua"), table.concat(got, "\n"))
    for _, line in ipairs(got) do lu.assertStrContains(line, "\ttable") end
end

--- random programs (test_game_convert.lua's), with Luau's own coroutines and converted: the same happens
function TestGameLuau:testAnyProgram()
    local program = luau()
    if TestGameConvert == nil then dofile(LAB .. "/tests/test_game_convert.lua") end
    local parts = { Build.read(ROOT .. "/game/FS25_Lotse/scripts/Loader.lua"), [[
local real = coroutine
local function trace(start, lib)
    local out = {}
    local co = start(function(...)
        local p = { ... }
        for n = 1, select("#", ...) do p[n] = tostring(p[n]) end
        out[#out + 1] = "log " .. table.concat(p, " ")
    end)
    for n = 1, 2000 do
        local got = { lib.resume(co, n) }
        for k = 1, 6 do got[k] = tostring(got[k]) end
        out[#out + 1] = table.concat(got, " ")
        if lib.status(co) == "dead" then break end
    end
    -- (both stand in one file: an error is on another line)
    return (table.concat(out, "\n"):gsub("%S+%.luau:%d+:", "line:"))
end
local n, long = 0, 0
local function compare(seed, plain, converted)
    local want, got = trace(plain(real), real), trace(converted(Lotse.coroutine, Lotse.waits), Lotse.coroutine)
    n, long = n + 1, long + #want
    if want ~= got then print("seed " .. seed .. " is not the same:\n" .. want .. "\n--- got\n" .. got) end
end
]] }
    for seed = 1, 200 do
        local source = TestGameConvert.program(seed)
        parts[#parts + 1] = string.format("compare(%d, function(coroutine) %s\nend, function(coroutine, S_) %s\nend)\n", seed, source,
                                          Convert.modules({ m = source }).m)
    end
    parts[#parts + 1] = "print(n, long > 10000)"
    lu.assertEquals(run(program, table.concat(parts)), { "200\ttrue" })
end
