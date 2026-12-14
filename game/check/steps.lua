--[[
What waiting without coroutines costs: the steps of Lua's machine (LuaJIT without its compiler) for the same work, the
lab's modules as they are with coroutines and converted as in the mod. Steps, not seconds: the same on every machine.

  luajit game/check/steps.lua [name ...]        (only the pieces of work whose name contains one of the names)
]]
local root = (arg[0]:gsub("\\", "/"):match("^(.*)/game/check/[^/]*$")) or "."
LAB = root .. "/drive-lab"
package.path = LAB .. "/lua/?.lua;" .. root .. "/tests/lib/?.lua;" .. package.path
local Build = dofile(root .. "/game/build.lua")
local Luau = dofile(root .. "/game/check/luau.lua")

--- what waits has to be converted with the modules it uses: work given to them by name
local OWN = [=[
local TurnOrder, Thinking = require("team.TurnOrder"), require("team.Thinking")
local Work = {}
function Work.order(t, lists, out)
    return t:start(function() out[1] = TurnOrder.solve(lists) end)
end
return Work
]=]

--- require() for a set of modules of its own: the lab's, or the mod's
local function modules(converted)
    local env = setmetatable({}, { __index = _G })
    local list = Build.modules(LAB .. "/lua")
    list[#list + 1] = { name = "Lab", path = LAB .. "/lua/Lab.lua", source = Build.read(LAB .. "/lua/Lab.lua"):gsub("\r\n", "\n") }
    list[#list + 1] = { name = "Work", path = "Work", source = OWN }
    if converted then list = Build.converted(list) end
    Luau.run(Build.read(root .. "/game/FS25_Lotse/scripts/Loader.lua"), "Loader.lua", env)
    local of, loaded = {}, {}
    for _, m in ipairs(list) do of[m.name] = m end
    local coroutines = converted and env.Lotse.coroutine or coroutine
    local function need(name)
        if loaded[name] then return loaded[name] end
        local m = of[name]
        if not m then return require(name) end
        local chunk = assert(loadstring("return function(require, coroutine, S_) " .. m.source .. "\nend", "@" .. m.path))()
        loaded[name] = chunk(need, coroutines, env.Lotse.waits)
        return loaded[name]
    end
    return need
end

local EVERY = 100
local steps = 0
local function count() steps = steps + EVERY end

--- what a field's fixture needs, with the given modules
local function fixture(need)
    local chunk = assert(loadfile(LAB .. "/tests/fixture_field.lua"))
    return setfenv(chunk, setmetatable({ require = need }, { __index = _G }))()
end

--- each makes the work: a function, done once, -> two things to compare
local WORK = {
    { "who goes first in a turn (TurnOrder)", function(need)
        local Thinking = need("team.Thinking")
        local function walk(x0, z0, yaw, n)
            local out = {}
            for i = 0, n do
                local x, z = x0 + math.sin(yaw) * i, z0 + math.cos(yaw) * i
                out[#out + 1] = { boxes = { { x = x, z = z, yaw = yaw, front = 2, rear = 2, width = 2 } },
                                  way = { { x = x, z = z, yaw = yaw, front = 7, rear = 0, width = 3 } } }
            end
            return out
        end
        return function()
            local t, frames = Thinking.new({ perSecond = 12000, most = 600 }), 0
            local lists, out = { walk(-20, 0, math.pi / 2, 40), walk(6, -20, 0, 40), walk(20, 8, -math.pi / 2, 40) }, {}
            local job = need("Work").order(t, lists, out)
            while not job.done do t:run(1 / 60) frames = frames + 1 end
            return out[1].slots, frames
        end
    end },
    { "a course of 4 km (Course)", function(need)
        local Course, Thinking = need("drive.Course"), need("team.Thinking")
        local points = {}
        for i = 1, 400 do points[i] = { x = i * 10, z = math.sin(i / 5) * 40 } end
        return function()
            local course = Course.new({ { points = points } }, { yield = function(n) Thinking.spend(n / 8) end, yieldEvery = 400 })
            return #course.sections[1].points, course.length
        end
    end },
    { "a way round a corner (Planner)", function(need)
        local Planner = need("plan.Planner")
        return function()
            local job = Planner.start({ start = { x = 0, z = 0, yaw = 0 }, goal = { x = 14, z = 40, yaw = 0 }, vehicle = "rig",
                tractor = "fendt1050", trailer = "cargos750", obstacles = { { { x = -4, z = 22 }, { x = 6, z = 22 }, { x = 1, z = 26 } } } })
            local n = 0
            while not job:step(600) do n = n + 1 end
            return job.result.length, n
        end
    end },
    { "a field: two choppers, five unloaders", function(need)
        local F = fixture(need)
        return function() return F.severalChoppers(2, 120, 200, "near", 5) end, need("team.Crews"), need("team.Thinking")
    end },
    { "a field: one chopper on a spiral", function(need)
        local F = fixture(need)
        return function() return F.drive("spiral", 120, 130, "near", nil, 2500) end, need("team.RowTeam"), need("team.Thinking")
    end },
}

--- the steps of the work; of a field only the crews' logic: what they work out, the rest of every frame, its longest one
local function measure(make, need)
    local work, class, Thinking = make(need)
    if not class then
        steps = 0
        debug.sethook(count, "", EVERY)
        local a, b = work()
        debug.sethook()
        return { a, b }, steps
    end
    local thinking, rest, most, frames = 0, 0, 0, 0
    local update, run = class.update, Thinking.run
    local inside
    function Thinking.run(...)
        local before = steps
        run(...)
        if inside then inside = inside + steps - before end
    end
    function class.update(...)
        steps, inside = 0, 0
        debug.sethook(count, "", EVERY)
        local a, b = update(...)
        debug.sethook()
        thinking, rest, most, frames = thinking + inside, rest + steps - inside, math.max(most, steps), frames + 1
        inside = nil
        return a, b
    end
    work()
    return { frames }, thinking, rest, most
end

jit.off()
jit.flush()
local labs, mods = modules(false), modules(true)
print(string.format("%-42s %14s %14s %7s", "steps", "coroutines", "converted", "times"))
for _, w in ipairs(WORK) do
    local wanted = #arg == 0
    for _, name in ipairs(arg) do if w[1]:find(name, 1, true) then wanted = true end end
    if wanted then
        local want, a, aRest, aMost = measure(w[2], labs)
        local got, b, bRest, bMost = measure(w[2], mods)
        local function row(name, x, y) print(string.format("%-42s %14d %14d %7.2f", name, x, y, y / x)) end
        row(w[1], a, b)
        if aRest then
            row("    the rest of every frame", aRest, bRest)
            row("    the longest frame", aMost, bMost)
        end
        if want[1] ~= got[1] or want[2] ~= got[2] then
            print("    NOT THE SAME: " .. tostring(want[1]) .. " " .. tostring(want[2]) .. " / " .. tostring(got[1]) .. " " .. tostring(got[2]))
        end
    end
end
