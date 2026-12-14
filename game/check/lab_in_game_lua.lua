--[[
The lab's own tests, with the modules as the mod has them: converted and wrapped by game/build.lua, run by the mod's
loader, in an environment with only what the game's Lua has (luau.lua). What passes here behaves in the game's Lua as in
the lab, as far as LuaJIT can tell; what waits for the next frame does so without coroutines.

  luajit game/check/lab_in_game_lua.lua [luaunit options, test names as for drive-lab/tests/run.lua]
  TEST_ONLY=<Lua pattern>: only matching test files

The lab itself (Lab.lua) is converted too, though it is not in the mod: what the crews work out calls back into it. So
are tests with work of their own that waits. 2026-12-14: all 642 pass.
]]
local root = (arg[0]:gsub("\\", "/"):match("^(.*)/game/check/[^/]*$")) or "."
local Build = dofile(root .. "/game/build.lua")
local Luau = dofile(root .. "/game/check/luau.lua")

local env = setmetatable(Luau.environment(), nil)
env.io = io                  -- (network.ADNetwork reads AutoDrive's file with it, in the lab only)
Luau.run(Build.read(root .. "/game/FS25_Lotse/scripts/Loader.lua"), "Loader.lua", env)

local modules = Build.modules(root .. "/drive-lab/lua")
local lab = { name = "Lab", path = root .. "/drive-lab/lua/Lab.lua" }
lab.source = Build.read(lab.path):gsub("\r\n", "\n")
modules[#modules + 1] = lab
--- runs a file of the lab as the mod's loader runs a module
local function run(source, path)
    local chunk = assert(loadstring("return function(require, coroutine, S_) " .. source .. "\nend", "@" .. path))
    return chunk()(require, env.Lotse.coroutine, env.Lotse.waits)
end
for _, m in ipairs((Build.converted(modules))) do
    if m.name == "Lab" then
        package.preload.Lab = function() return run(m.source, m.path) end
    else
        Luau.run(Build.wrap(m.name, m.source), m.path, env)
        package.preload[m.name] = function() return env.Lotse.require(m.name) end
    end
end
setmetatable(env, { __index = function(_, k) error("the game has no global " .. tostring(k), 2) end })

-- tests with work of their own that waits: converted with the modules they give it to
local plain = dofile
function dofile(path)
    local source = Build.read(path):gsub("\r\n", "\n")
    if not path:match("/tests/test_[%w_]+%.lua$") or path:match("/test_game_") then return plain(path) end
    modules[#modules + 1] = { name = path:match("([%w_]+)%.lua$"), path = path, source = source }
    local converted = Build.converted(modules)
    modules[#modules] = nil
    return run(converted[#converted].source, path)
end

arg[0] = root .. "/drive-lab/tests/run.lua"
assert(loadfile(arg[0]))(...)
