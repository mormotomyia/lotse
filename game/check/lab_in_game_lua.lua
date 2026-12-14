--[[
The lab's own tests, with the modules as the mod has them: wrapped by game/build.lua, run by the mod's loader, in an
environment with only what the game's Lua has (luau.lua) and its stand-in for coroutine. What passes here behaves in
the game's Lua as in the lab, as far as LuaJIT can tell.

  luajit game/check/lab_in_game_lua.lua [luaunit options, test names as for drive-lab/tests/run.lua]
  TEST_ONLY=<Lua pattern>: only matching test files

Tests that ask for work shared among many frames cannot pass: the game's Lua cannot pause a job (Loader.lua).
2026-12-14: those 25 fail (TestFleetBudget, -Queue, -Waiting, TestNoStutter, TestPlannerSlices, TestRoundSlices,
TestThinking, TestTours, TestToursAtMarkers), everything else passes, whole fields harvested included.
]]
local root = (arg[0]:gsub("\\", "/"):match("^(.*)/game/check/[^/]*$")) or "."
local Build = dofile(root .. "/game/build.lua")
local Luau = dofile(root .. "/game/check/luau.lua")

local env = setmetatable(Luau.environment(), nil)
env.io = io                  -- (network.ADNetwork reads AutoDrive's file with it, in the lab only)
Luau.run(Build.read(root .. "/game/FS25_Lotse/scripts/Loader.lua"), "Loader.lua", env)
for _, m in ipairs(Build.modules(root .. "/drive-lab/lua")) do
    Luau.run(Build.wrap(m.name, m.source), m.path, env)
    package.preload[m.name] = function() return env.Lotse.require(m.name) end
end
setmetatable(env, { __index = function(_, k) error("the game has no global " .. tostring(k), 2) end })

arg[0] = root .. "/drive-lab/tests/run.lua"
assert(loadfile(arg[0]))(...)
