--[[
The decisions of the lab run in the game's Lua as they are (features/game_link.feature): game/build.lua wraps every
module of drive-lab/lua, the mod's loader (game/FS25_Lotse/scripts/Loader.lua) runs them. Here in an environment that
has only what the game's Lua has (game/check/luau.lua).
]]
local lu = require("luaunit")

local GAME = LAB .. "/../game"
local Build = dofile(GAME .. "/build.lua")
local Luau = dofile(GAME .. "/check/luau.lua")

local function loader()
    local env = Luau.environment()
    env.coroutine = nil
    -- (the game gives nil for a global that is not there; the loader asks for coroutine so)
    setmetatable(env, nil)
    Luau.run(Build.read(GAME .. "/FS25_Lotse/scripts/Loader.lua"), "Loader.lua", env)
    setmetatable(env, { __index = function(_, k) error("the game has no global " .. tostring(k), 2) end })
    return env
end

--- the modules as the build makes them (worked out once)
local made
local function converted()
    made = made or Build.converted(Build.modules(LAB .. "/lua"))
    return made
end

--- the mod's modules as the game would have them; -> its environment
local function bundle()
    local env = loader()
    for _, m in ipairs(converted()) do Luau.run(Build.wrap(m.name, m.source), m.name, env) end
    return env
end

TestGameLoader = {}

-- Scenario: Every module of the lab runs in the game's Lua
function TestGameLoader:testEveryModuleLoads()
    Luau.within(function()
        local env = bundle()
        local names = env.Lotse.moduleNames()
        lu.assertTrue(#names >= 25, #names)
        for _, name in ipairs(names) do
            lu.assertEquals(type(env.Lotse.require(name)), "table", name)
        end
    end)
end

function TestGameLoader:testNothingInTheSourcesTheGameDoesNotKnow()
    local allowed = { io = { ["network.ADNetwork"] = true } }      -- (reads and writes AutoDrive's file: the lab only)
    for _, m in ipairs(converted()) do
        lu.assertEquals(Luau.problems(m.source, m.name), {})
        for global, line in pairs(Luau.globals(Build.wrap(m.name, m.source), m.name)) do
            local known = Luau.BASE[global] or Luau.LIBRARY[global] or global == "Lotse"
                    or (allowed[global] and allowed[global][m.name])
            lu.assertTrue(known ~= nil, string.format("%s:%d: the game has no %s", m.name, line, global))
        end
    end
end

-- Scenario: The lab and the mod use the same files
function TestGameLoader:testTheSourceIsTakenAsItIs()
    local same, now = 0, converted()
    for n, m in ipairs(Build.modules(LAB .. "/lua")) do
        lu.assertEquals(now[n].name, m.name)
        lu.assertNotNil(Build.wrap(m.name, m.source):find(m.source, 1, true), m.name)
        -- only functions that wait are written anew, and what the game's log says is the line of the lab's file
        local _, before = m.source:gsub("\n", "")
        local _, after = now[n].source:gsub("\n", "")
        lu.assertEquals(after, before, m.name)
        if now[n].source == m.source then same = same + 1 else lu.assertStrContains(now[n].source, "S_.is(") end
    end
    lu.assertTrue(same >= 14, same)
end

function TestGameLoader:testALineInAnErrorIsTheLineInTheLab()
    local env = loader()
    Luau.run(Build.wrap("a.B", "local B = {}\n\nerror('here')\nreturn B\n"), "a_B.lua", env)
    local ok, err = pcall(env.Lotse.require, "a.B")
    lu.assertFalse(ok)
    lu.assertStrContains(err, "a_B.lua:3: here")
end

function TestGameLoader:testWhatTheLabOnlyNeedsStaysThere()
    local there = {}
    for _, m in ipairs(Build.modules(LAB .. "/lua")) do there[m.name] = true end
    for _, name in ipairs({ "drive.Driver", "drive.Course", "plan.Planner", "team.RowTeam", "traffic.Traffic",
                            "network.ADNetwork", "sim.Vehicles", "world.Obstacles" }) do
        lu.assertTrue(there[name], name)
    end
    for _, name in ipairs({ "Lab", "Json", "world.CropField" }) do lu.assertNil(there[name], name) end
end

function TestGameLoader:testAModuleRunsOnceAndOnlyWhenAskedFor()
    local env = loader()
    env.runs = 0
    Luau.run(Build.wrap("a.A", "runs = runs + 1\nreturn { b = function() return require('a.B') end }"), "A", env)
    Luau.run(Build.wrap("a.B", "local A = require('a.A')\nreturn { a = A }"), "B", env)
    lu.assertEquals(env.runs, 0)
    local A = env.Lotse.require("a.A")
    lu.assertEquals(A.b().a, A)           -- (each other's, asked for later: as in the lab)
    lu.assertEquals(env.Lotse.require("a.A"), A)
    lu.assertEquals(env.runs, 1)
end

function TestGameLoader:testAModuleThatIsMissingSaysSo()
    local env = loader()
    local ok, err = pcall(env.Lotse.require, "no.Such")
    lu.assertFalse(ok)
    lu.assertStrContains(err, "module 'no.Such' not found")
end

function TestGameLoader:testAJobThatNeverWaitsRunsToItsEnd()
    local co = loader().Lotse.coroutine
    local job = co.create(function(a) return "done", a end)
    lu.assertEquals(co.status(job), "suspended")
    lu.assertEquals({ co.resume(job, 2) }, { true, "done", 2 })
    lu.assertEquals(co.status(job), "dead")
    lu.assertFalse((co.resume(job)))
end

function TestGameLoader:testAnErrorInAJobComesBackAsResumeGivesIt()
    local co = loader().Lotse.coroutine
    local job = co.create(function() error("lost", 0) end)
    lu.assertEquals({ co.resume(job) }, { false, "lost" })
    lu.assertEquals(co.status(job), "dead")
end

-- Scenario: A planner finds the same way in the game's Lua
function TestGameLoader:testAPlannerFindsTheSameWay()
    local task = {
        start = { x = 0, z = 0, yaw = 0 }, goal = { x = 14, z = 40, yaw = 0 }, vehicle = "rig",
        tractor = "fendt1050", trailer = "cargos750", obstacles = { { { x = -4, z = 22 }, { x = 6, z = 22 }, { x = 1, z = 26 } } },
    }
    local here = require("plan.Planner").plan(task)
    lu.assertTrue(here.length > 40, here.reason)
    Luau.within(function()
        local Planner = bundle().Lotse.require("plan.Planner")
        local job = Planner.start(task)
        local steps = 0
        while not job:step(50) do steps = steps + 1 end
        lu.assertTrue(steps > 5, steps)     -- (a little at a time, without coroutines)
        local there = job.result
        lu.assertEquals(there.sections, here.sections)
    end)
end

TestGameLua = {}

function TestGameLua:testWhatLuauDoesNotTakeIsFound()
    local function found(source) return table.concat(Luau.problems(source, "f"), "\n") end
    lu.assertEquals(found("local a = 'goto x ::y::' -- goto z\nlocal goTo = { label = 1 }\nreturn a, goTo"), "")
    lu.assertStrContains(found("for i = 1, 2 do goto on ::on:: end"), "f:1: goto")
    lu.assertStrContains(found("\nlocal n = 10LL\nreturn n"), "f:2: a 64 bit number")
    lu.assertStrContains(found("local s = math.ult(1, 2)"), "math.ult: not in the game's Lua")
    lu.assertStrContains(found("local s = table.foo"), "table.foo")
    lu.assertStrContains(found("local a = "), "f:1:")
    lu.assertEquals(found("local a = (1)\nif a then\n  (print)(a)\nend"), "")
end

function TestGameLua:testReadingWhatIsNotThereIsAnError()
    local env = Luau.environment()
    for _, source in ipairs({ "return math.tointeger", "return string.pack", "return table.getFoo" }) do
        local ok, err = pcall(Luau.run, source, "f", env)
        lu.assertFalse(ok, source)
        lu.assertStrContains(err, "the game's Lua has no ")
    end
    for _, name in ipairs({ "coroutine", "io", "os", "require", "package", "jit" }) do lu.assertNil(env[name]) end
end

function TestGameLua:testFormatTakesOnlyTextAndNumbersForS()
    local ok = pcall(Luau.run, "return string.format('%s', true)", "f", Luau.environment())
    lu.assertFalse(ok)
    lu.assertEquals(Luau.run("return string.format('%s %.1f%%', 3, 2)", "f", Luau.environment()), "3 2.0%")
    Luau.within(function() lu.assertFalse((pcall(function() return ("%s"):format(nil) end))) end)
    lu.assertEquals(("%s"):format(nil), "nil")
end
