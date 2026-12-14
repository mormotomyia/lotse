--[[
What waits for the next frame does so in the game without coroutines (features/game_link.feature): game/convert turns
the functions that wait into ones that can go on where they were. Here each piece runs twice, with Lua's coroutines as in
the lab and converted as in the game: what it hands out, gets, logs and returns has to be the same.
]]
local lu = require("luaunit")

local GAME = LAB .. "/../game"
local Build = dofile(GAME .. "/build.lua")
local Convert = dofile(GAME .. "/convert/convert.lua")
local Luau = dofile(GAME .. "/check/luau.lua")

--- the loader with its stand-in for coroutine
local function loader()
    local env = setmetatable(Luau.environment(), nil)
    Luau.run(Build.read(GAME .. "/FS25_Lotse/scripts/Loader.lua"), "Loader.lua", env)
    return env.Lotse
end

--- runs a module as it is (coroutine: Lua's) or converted; it returns a function: start(log) -> the coroutine
local function load(source, converted)
    if not converted then
        return assert(loadstring("local coroutine = ... " .. source, "=m"))(coroutine), coroutine
    end
    local Lotse = loader()
    local text = Convert.modules({ m = source }).m
    local chunk = assert(loadstring("local coroutine, S_ = ... " .. text, "=m"))
    return chunk(Lotse.coroutine, Lotse.waits), Lotse.coroutine
end

--- everything that happens, as text: what it logs, yields, returns or fails with. Each resume hands in a number.
local function trace(source, converted)
    local start, lib = load(source, converted)
    local out = {}
    local co = start(function(...)
        local parts = {}
        for n = 1, select("#", ...) do parts[n] = tostring((select(n, ...))) end
        out[#out + 1] = "log " .. table.concat(parts, " ")
    end)
    for n = 1, 2000 do
        local got = { lib.resume(co, n) }
        for k = 1, 8 do got[k] = tostring(got[k]) end
        out[#out + 1] = table.concat(got, " ")
        if lib.status(co) == "dead" then return out end
    end
    out[#out + 1] = "no end"
    return out
end

local function assertSame(source)
    local want = trace(source, false)
    local ok, got = pcall(trace, source, true)
    if not ok or table.concat(got, "\n") ~= table.concat(want, "\n") then
        local text = select(2, pcall(Convert.modules, { m = source }))
        lu.fail(string.format("not the same:\n%s\n--- converted\n%s\n--- wanted\n%s\n--- got\n%s", source,
                              type(text) == "table" and text.m or text, table.concat(want, "\n"),
                              ok and table.concat(got, "\n") or got))
    end
    return want
end

--- a module whose `main(log)` is the body of the coroutine
local function body(text)
    return "local wait = coroutine.yield\n" .. text .. "\nreturn function(log) return coroutine.create(function() return main(log) end) end"
end

TestGameConvert = {}

-- Scenario: What waits goes on where it was, without coroutines
function TestGameConvert:testLocalsLoopsAndBranches()
    local want = assertSame(body([[
        local function add(a, b) wait(a) return a + b end
        function main(log)
            local sum, list = 0, { 3, 5, 7 }
            for i = 1, 3 do
                for k, v in ipairs(list) do
                    if v == 5 then sum = add(sum, v) elseif i == 2 then wait("two", k) else sum = sum + i end
                    log(i, k, v, sum)
                end
            end
            for i = 3, 1, -0.5 do wait(i) end
            local n = 0
            while n < 4 do n = n + 1; if n == 3 then break end wait(n) end
            repeat local m = n; n = n + wait(m) until m > 100
            do local sum = 9; log(wait(sum), sum) end
            return sum, n
        end]]))
    lu.assertTrue(#want > 30)
end

function TestGameConvert:testCallsWithinExpressions()
    assertSame(body([[
        local function two(a) local b = wait(a) return a, b end
        local function one(a) wait("one", a) return a * 2 end
        local M = { deep = { one = one } }
        function M:own(a) wait(self.n) self.n = self.n + a return self.n end
        M.n = 1
        function main(log)
            local x = 1
            local a, b, c = 0, two(x)
            log(a, b, c)
            a, M.n = two(one(3))
            log(a, M.n, (two(4)))
            log(x + one(x) * one(2), #{ two(1) }, #{ two(1), 2 }, M:own(one(1)))
            local t = { one(1), k = one(2), [one(3)] = M.deep.one(4), two(5) }
            log(t[1], t.k, t[6], t[2], t[3])
            local yes = x == 1 and one(5) or one(6)
            local no = x == 2 and one(7) or two(8)
            log(yes, no, x == 2 and one(9), not one(1))
            if one(x) == 3 then log("no") elseif x == 1 and one(x) == 2 then log("yes") else log("else") end
            while one(x) < 8 do x = x + 1 end
            for i = one(1), one(2), one(1) / 2 do log(i, two(i)) end
            for k, v in ipairs({ two(1) }) do log(k, one(v)) end
            return x, two(x)
        end]]))
end

function TestGameConvert:testClosuresShareTheirVariables()
    assertSame(body([[
        function main(log)
            local n, made = 0, {}
            local function up() n = n + 1 return n end
            for i = 1, 3 do
                local own = i * 10
                made[i] = function() own = own + 1 return own, up() end
                wait(own)
                own = own + 0.5
            end
            for i = 1, 3 do log(made[i]()) wait(made[i]()) log(n) end
            local fact
            fact = function(k) wait(k) if k < 2 then return 1 end return k * fact(k - 1) end
            log(fact(5))
            local function each(t, f) for _, v in ipairs(t) do f(v) end end
            each({ 1, 2 }, function(v) n = n + wait(v) end)
            return n
        end]]))
end

function TestGameConvert:testTheSameNameTwice()
    assertSame(body([[
        local x = "outer"
        local function give(x) wait(x) return x end
        function main(log)
            log(x)
            local x = give(x) .. "1"
            wait(x)
            local x = give(x) .. "2"
            for x = 1, 2 do local x = give(x) log(x) end
            if x then local x = 5 wait(x) log(x) end
            return x
        end]]))
end

function TestGameConvert:testAParameterAnArgumentAndWhatComesBack()
    local source = body([[
        local function p(a, b) a = a + wait(a, b) local f = function() a = a + 1 return a end f() wait(a) return f(), b end
        function main(log) log(p(1, nil)) return p(2, "x") end]])
    local want = assertSame(source)
    lu.assertEquals(want[2], "true 4 nil nil nil nil nil nil")
end

function TestGameConvert:testAnIteratorGoesOn()
    assertSame(body([[
        local function words(s) local at = 0 return function() at = at + 1 if at <= #s then return s[at], at end end end
        function main(log)
            for w, n in words({ "a", "b", "c" }) do wait(w) log(w, n) end
            local t = { a = 1, b = 2, c = 3 }
            local sum = 0
            for k, v in pairs(t) do wait(k) t[k] = nil sum = sum + v end
            return sum, next(t)
        end]]))
end

function TestGameConvert:testACoroutineWithinOne()
    assertSame(body([[
        local function inner() for i = 1, 3 do wait("inner", i) end return "done" end
        function main(log)
            local co = coroutine.create(inner)
            while coroutine.status(co) ~= "dead" do log(coroutine.resume(co)) wait("outer") end
            return coroutine.resume(co)
        end]]))
end

-- Scenario: An error names the line of the lab's file
function TestGameConvert:testAnErrorKeepsItsLine()
    local source = [[
local wait = coroutine.yield
local function broken(t)
    wait(1)
    local a = t.x
    if a then
        wait(2)
    end

    return a +
        t.missing.y
end
return function(log) return coroutine.create(function() return broken({ x = 1 }) end) end]]
    local want = assertSame(source)
    lu.assertStrContains(want[3], "m:10: ")
    -- and nothing outside of them is touched
    local text = Convert.modules({ m = source }).m
    local _, before = source:gsub("\n", "")
    local _, after = text:gsub("\n", "")
    lu.assertEquals(after, before)
    lu.assertEquals(text:sub(1, 28), source:sub(1, 28))
end

function TestGameConvert:testWhatDoesNotWaitStaysLetterByLetter()
    local source = "-- a comment\nlocal function f ( a )  return a end  -- and one\nreturn { f = f }\n"
    lu.assertEquals(Convert.modules({ m = source }).m, source)
end

-- Scenario: What the converter cannot do stops the build
function TestGameConvert:testWhatItCannotDoIsAnError()
    local function why(text)
        local ok, err = pcall(Convert.modules, { ["team.X"] = body(text) })
        lu.assertFalse(ok, text)
        return err
    end
    lu.assertStrContains(why("function main(...)\n wait(1) return ... end"), "team.X:2: ")
    lu.assertStrContains(why("function main()\n pcall(function() wait(1) end) end"), "team.X:3: ")
    lu.assertStrContains(why("function main()\n\n table.sort({ 2, 1 }, function(a, b) wait(a) return a < b end) end"), "team.X:4: ")
    lu.assertStrContains(why("function main()\n for i = 1, 2 do wait(i) i = 2 end end"), "team.X:3: ")
    lu.assertStrContains(why("function main()\n for k in function() return wait(1) end do k() end end"), "team.X:3: ")
    lu.assertStrContains(why("function main()\n local pc_ = 1 wait(pc_) end"), "team.X:3: ")
    lu.assertStrContains(why("function main()\n goto x end"), "team.X:3: ")
    lu.assertStrContains(why("function main()\n local t = {} t[wait(1)] = 2 end"), "team.X:3: ")
end

--- what the converter did not see (here: handed in from outside) is noticed when it waits, not worked over
function TestGameConvert:testWaitingThroughSomethingUnconvertedIsNoticed()
    local Lotse = loader()
    local text = Convert.modules({ m = [[
        local function waits() coroutine.yield(1) return 5 end
        return { waits = waits, start = function(other) return coroutine.create(function() waits() return other(waits) end) end }]] }).m
    local m = assert(loadstring("local coroutine, S_ = ... " .. text, "=m"))(Lotse.coroutine, Lotse.waits)
    local co = m.start(function(f) return f() + 1 end)
    lu.assertEquals({ Lotse.coroutine.resume(co) }, { true, 1 })
    local ok, err = Lotse.coroutine.resume(co)
    lu.assertFalse(ok)
    lu.assertStrContains(err, "not converted")
    lu.assertEquals(Lotse.coroutine.status(co), "dead")
    -- and the next one is not disturbed
    co = Lotse.coroutine.create(m.waits)
    lu.assertEquals({ Lotse.coroutine.resume(co) }, { true, 1 })
    lu.assertEquals({ Lotse.coroutine.resume(co) }, { true, 5 })
end

---------------------------------------------------------------------------------------------------------------------
-- programs made at random
---------------------------------------------------------------------------------------------------------------------

local function program(seed)
    math.randomseed(seed)
    local random = math.random
    local out, names, depth, loops, made = {}, {}, 0, 0, 0
    local function line(s) out[#out + 1] = ("    "):rep(depth) .. s end
    local function pick(t) return t[random(#t)] end
    local function variable()
        if #names == 0 then return "1" end
        return names[random(#names)]
    end
    local expression
    local function call()
        local a = expression(1)
        return pick({ "wait(" .. a .. ")", "waits(" .. a .. ")", "calm(" .. a .. ")", "obj:turn(" .. a .. ")",
                      "lib.deep.two(" .. a .. ", " .. variable() .. ")", "up()" })
    end
    function expression(level)
        local r = random(10)
        if level > 2 or r <= 3 then return pick({ variable(), variable(), tostring(random(9)) }) end
        if r <= 5 then return call() end
        if r == 6 then return "(" .. expression(level + 1) .. " + " .. expression(level + 1) .. ")" end
        if r == 7 then return "num(" .. expression(level + 1) .. " > 3 and " .. expression(level + 1) .. ")" end
        if r == 8 then return "num(" .. expression(level + 1) .. " < 5 or " .. expression(level + 1) .. ")" end
        if r == 9 then return "#{ " .. expression(level + 1) .. ", " .. call() .. " }" end
        return "(" .. call() .. ")"
    end
    local function condition() return expression(1) .. pick({ " > ", " < ", " == " }) .. expression(1) end
    local statements
    local function scope(body)
        local before = #names
        depth = depth + 1
        body()
        depth = depth - 1
        for n = #names, before + 1, -1 do names[n] = nil end
    end
    local function name()
        -- (often one that is there already)
        local n = #names > 0 and random(4) == 1 and variable() or pick({ "a", "b", "c", "d", "e" }) .. random(3)
        return n:match("^%a%d$") and n or "a1"
    end
    local function statement(level)
        local r = random(15)
        if r <= 3 then
            local n, e = name(), expression(0)
            line("local " .. n .. " = " .. e)
            names[#names + 1] = n
        elseif r == 4 then
            local n, m = name(), name()
            if n == m then m = "z1" end
            line("local " .. n .. ", " .. m .. " = " .. pick({ "lib.deep.two(" .. expression(1) .. ", 1)",
                 expression(1) .. ", " .. expression(1), expression(1) .. ", " .. call() }))
            line(n .. ", " .. m .. " = num(" .. n .. "), num(" .. m .. ")")
            names[#names + 1], names[#names + 2] = n, m
        elseif r <= 6 and #names > 0 then
            line(variable() .. " = " .. expression(0))
        elseif r == 7 then
            line("log(" .. expression(0) .. ", " .. call() .. ")")
        elseif r == 8 and level < 3 then
            line("if " .. condition() .. " then")
            scope(function() statements(level + 1) end)
            if random(2) == 1 then line("elseif " .. condition() .. " then") scope(function() statements(level + 1) end) end
            if random(2) == 1 then line("else") scope(function() statements(level + 1) end) end
            line("end")
        elseif r == 9 and level < 3 then
            loops = loops + 1
            line("local n" .. loops .. "x = 0")
            local n = "n" .. loops .. "x"
            line("while " .. n .. " < " .. random(3) .. (random(2) == 1 and " and " .. condition() or "") .. " do")
            scope(function()
                line(n .. " = " .. n .. " + 1")
                statements(level + 1)
                if random(3) == 1 then line("if " .. condition() .. " then break end") end
            end)
            line("end")
        elseif r == 10 and level < 3 then
            line("for i" .. level .. " = " .. random(2) .. ", math.min(4, " .. expression(1) .. ")" .. pick({ "", ", 1", ", 0.75" }) .. " do")
            scope(function()
                line("local j" .. level .. " = i" .. level)
                names[#names + 1] = "j" .. level
                statements(level + 1)
            end)
            line("end")
        elseif r == 11 and level < 3 then
            line("for k, v" .. level .. " in " .. pick({ "ipairs", "pairs" }) .. "({ " .. expression(1) .. ", " .. call() .. " }) do")
            scope(function()
                line("local w" .. level .. " = num(v" .. level .. ") + k")
                names[#names + 1] = "w" .. level
                statements(level + 1)
            end)
            line("end")
        elseif r == 12 and #names > 0 then
            made = made + 1
            local v, f = variable(), "f" .. made .. "x"
            line("local function " .. f .. "(p)")
            scope(function()
                names[#names + 1] = "p"
                line(v .. " = num(" .. v .. ") + 1")
                statements(2)
                line("return " .. expression(1))
            end)
            line("end")
            line("log(" .. f .. "(" .. expression(1) .. "), " .. f .. "(2))")
        elseif r == 13 and level < 3 then
            loops = loops + 1
            local n = "n" .. loops .. "x"
            line("local " .. n .. " = 0")
            line("repeat")
            scope(function()
                line("local q" .. level .. " = " .. expression(1))
                names[#names + 1] = "q" .. level
                statements(level + 1)
                line(n .. " = " .. n .. " + 1")
            end)
            line("until " .. n .. " > 2 or q" .. level .. " == " .. expression(2))
        elseif r == 14 and level < 3 then
            line("do")
            scope(function() statements(level + 1) end)
            line("end")
        else
            line(call():gsub("^%((.*)%)$", "%1"))
        end
    end
    function statements(level)
        for _ = 1, random(level == 0 and 8 or 3) do statement(level) end
    end
    line([[local function num(v) return tonumber(v) or 0 end
local count = 0
local function up() count = count + 1 return count end
local function calm(a) return num(a) % 7 + 1 end
local function waits(a) local b = num(wait(a)) if b % 2 == 0 then wait("even") return calm(a) end return b % 5 end
local lib = { deep = { two = function(a, b) wait(a, b) return num(a) % 6, num(b) end } }
local obj = { n = 0 }
function obj:turn(a) self.n = self.n + 1 if a == 3 then return waits(self.n) end return num(wait(self.n)) % 4 end]])
    line("function main(log)")
    scope(function()
        statements(0)
        line("return " .. expression(0) .. ", " .. call())
    end)
    line("end")
    return body(table.concat(out, "\n"))
end

TestGameConvert.program = program

function TestGameConvert:testAnyProgram()
    local waited, ended = 0, 0
    for seed = 1, tonumber(os.getenv("PROGRAMS")) or 400 do
        local source = program(seed)
        assert(loadstring(source), "seed " .. seed)
        local want = assertSame(source)
        waited = waited + #want
        if want[#want]:match("^true") then ended = ended + 1 end
    end
    lu.assertTrue(waited > 8000, waited .. " things happened")
    lu.assertTrue(ended > 350, ended .. " came to their end without an error")
end
