--[[
How long the mod's work takes in Luau, interpreted as in the game: whole fields of the lab (tests/fixture_field.lua) with
the modules as the lab has them and Luau's coroutines, and converted without any. Seconds of this computer: run it when
it is idle.

  luajit game/check/luau_times.lua <luau.exe>
]]
local root = (arg[0]:gsub("\\", "/"):match("^(.*)/game/check/[^/]*$")) or "."
local program = assert(arg[1], "usage: luajit game/check/luau_times.lua <luau.exe>")
local Build = dofile(root .. "/game/build.lua")
local LAB = root .. "/drive-lab"

local function read(path) return (Build.read(path):gsub("\r\n", "\n")) end

local modules = Build.modules(LAB .. "/lua")
for _, name in ipairs({ "Lab", "world.CropField" }) do
    local path = LAB .. "/lua/" .. name:gsub("%.", "/") .. ".lua"
    modules[#modules + 1] = { name = name, path = path, source = read(path) }
end
modules[#modules + 1] = { name = "Field", path = "", source = read(LAB .. "/tests/fixture_field.lua") }

local FIELDS = [[
Lotse.module("luaunit", function() return {} end)
Lotse.coroutine = LIBRARY or Lotse.coroutine
local clock = os.clock
local function field(name, className, drive)
    local class, Thinking = Lotse.require(className), Lotse.require("team.Thinking")
    local update, run = class.update, Thinking.run
    local frames, whole, thinking, units, most, over = 0, 0, 0, 0, 0, 0
    function Thinking.run(self, dt)
        local t = clock()
        run(self, dt)
        thinking, units = thinking + clock() - t, units + self.spent
    end
    function class.update(...)
        local t = clock()
        local a, b = update(...)
        t = clock() - t
        frames, whole, most = frames + 1, whole + t, math.max(most, t)
        if t > 0.005 then over = over + 1 end
        return a, b
    end
    local r = drive(Lotse.require("Field"))
    class.update, Thinking.run = update, run
    print(string.format("%-34s %6d frames, %d failures; a frame %.3f ms and %.3f ms of shared work, the longest %.2f ms, %d over 5 ms; a unit %.2f us",
        name, frames, #r.failures, (whole - thinking) / frames * 1000, thinking / frames * 1000, most * 1000, over, thinking / units * 1e6))
end
field("two choppers, five unloaders", "team.Crews", function(F) return F.severalChoppers(2, 120, 200, "near", 5) end)
field("one chopper on a spiral", "team.RowTeam", function(F) return F.drive("spiral", 120, 130, "near", nil, 2500) end)
]]

local function run(name, list, library)
    local parts = { Build.read(root .. "/game/FS25_Lotse/scripts/Loader.lua"), "\nlocal LIBRARY = " .. library .. "\n" }
    for _, m in ipairs(list) do
        -- (the lab asks where its own file is)
        local text = Build.wrap(m.name, m.source)
        if m.name == "Lab" then
            text = text:gsub("^(.-S_%) )", "%1local debug = { getinfo = function() return { source = '' } end } ", 1)
        end
        parts[#parts + 1] = text
    end
    parts[#parts + 1] = FIELDS
    local path = (os.getenv("TEMP") or "."):gsub("\\", "/") .. "/lotse_times.luau"
    local f = assert(io.open(path, "wb"))
    f:write(table.concat(parts))
    f:close()
    print(name)
    local pipe = io.popen('""' .. program:gsub("/", "\\") .. '" "' .. path .. '" 2>&1"')
    for line in pipe:lines() do print("  " .. line) end
    pipe:close()
    os.remove(path)
end

run("as in the lab, with Luau's coroutines", modules, "coroutine")
run("converted, without any", (Build.converted(modules)), "nil")
