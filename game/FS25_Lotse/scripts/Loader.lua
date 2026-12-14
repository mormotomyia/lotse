--[[
FS25_Lotse - Loader
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Runs the modules of drive-lab/lua in the game. drive-lab/tests/test_game_loader.lua describes it.

The game runs Luau (its own program file says so), not Lua 5.1 and not LuaJIT. It has no `require` and no `package`,
no `io` and `os`, and no `coroutine` either (Courseplay's pathfinder works around that too). game/build.lua wraps
every module into one line before and one line after its source, so line numbers in the game's log are those of
drive-lab/lua:
  Lotse.module("drive.Course", function(require, coroutine, S_) <the file>
  end)
Lotse.require(name) runs a module the first time it is asked for, as `require` does.

"table.new" (LuaJIT: a list made at its size) is the game's table.create.

coroutine: what the lab shares among many frames (Planner.start, team.Thinking, traffic.Fleet, team.Round) waits with
coroutine.yield. The build converts every function that may be under way then (game/convert/convert.lua); with them
Lotse.coroutine below does what coroutines do. A function that waits and was not converted is an error when it waits.
]]

Lotse = {}

local bodies, loaded, loading = {}, {}, {}

--- a module of drive-lab/lua, as game/build.lua wraps it: run when it is first required
function Lotse.module(name, body)
    bodies[name] = body
    loaded[name] = nil
end

--- the names of all modules, sorted
function Lotse.moduleNames()
    local names = {}
    for name in pairs(bodies) do names[#names + 1] = name end
    table.sort(names)
    return names
end

local provided = {
    ["table.new"] = function(size) return table.create(size) end,
}

---------------------------------------------------------------------------------------------------------------------
-- waiting without coroutines: game/convert/convert.lua makes the functions that wait call these (as S_)
---------------------------------------------------------------------------------------------------------------------

-- w  the work waits: whoever called what waited puts its variables into a frame and returns, down to the resume
-- r  it goes on: whoever is called takes its frame and goes to where it was
local S = { w = nil, r = nil }
Lotse.waits = S

local ids = setmetatable({}, { __mode = "k" })          -- [a function that can wait] = what its frames begin with
-- of the coroutine that runs: its frames, the innermost first (kept and filled anew each time: waiting makes no
-- garbage), and those of them that only return what the next one gives, while it goes on
local frames, passed
local at, last = 0, nil         -- how many frames are in use; whose was made last
local handed                    -- what yield was given, or resume

local YIELD = "yield"
local NOTHING = { n = 0 }

local function pack(...)
    local n = select("#", ...)
    if n == 0 then return NOTHING end
    return { n = n, ... }
end
S.pack = pack
function S.unpack(t) return unpack(t, 1, t.n) end

--- f, a function that can wait
function S.is(id, f)
    ids[f] = id
    return f
end

local function unconverted(id, number)
    error(id .. ": what it called waits (" .. tostring(last) .. ") through something that was not converted"
          .. (number and " (its call " .. number .. ")" or ""), 0)
end

--- the frame of a function whose call number `number`, of f, waits: { id, number, f, its variables ... }
function S.frame(id, number, f)
    if ids[f] ~= last then unconverted(id, number) end
    last, at = id, at + 1
    local frame = frames[at]
    if frame == nil then
        frame = {}
        frames[at] = frame
    end
    frame[1], frame[2], frame[3] = id, number, f
    return frame
end

--- return f(...): nothing is left of the function that does it
function S.tail(id, f, ...)
    if S.w then
        S.frame(id, 0, f)
        return
    end
    return ...
end

--- the frame of the function that is called to go on
function S.enter(id)
    local frame = frames[at]
    if at == 0 or frame[1] ~= id then
        error(id .. " was called while " .. (at > 0 and frame[1] or "nobody") .. " was to go on", 0)
    end
    at = at - 1
    return frame
end

--- waits it again: the frames of the `n` that only return what it gives, the outermost first
local function again(n, ...)
    local top = passed.n
    passed.n = top - 2 * n
    if S.w then
        for k = top, top - 2 * n + 2, -2 do S.frame(passed[k - 1], 0, passed[k]) end
        return
    end
    return ...
end

--- on with f; nothing is left to call: the place where it waited
local function on(f)
    local n = 0
    while at > 0 and frames[at][2] == 0 do
        local frame, top = frames[at], passed.n
        f, at, n = frame[3], at - 1, n + 1
        passed[top + 1], passed[top + 2], passed.n = frame[1], f, top + 2
    end
    if at == 0 then
        S.r = nil
        passed.n = passed.n - 2 * n
        return unpack(handed, 1, handed.n)
    end
    if n > 0 then return again(n, f()) end
    return f()
end

function S.go(frame) return on(frame[3]) end

--- the iterator of a loop that goes on: first the round that was under way
function S.again(f, ...)
    local round = pack(...)
    return function(s, c)
        if round then
            local r = round
            round = nil
            return unpack(r, 1, r.n)
        end
        return f(s, c)
    end
end

local Waiting = {}              -- the stand-in for coroutine
Lotse.coroutine = Waiting
local running = nil

function Waiting.create(body)
    return { body = body, state = "suspended", frames = {}, passed = { n = 0 }, n = 0 }
end

function Waiting.yield(...)
    if running == nil then error("attempt to yield outside a coroutine", 2) end
    S.w, handed, at, last = true, pack(...), 0, YIELD
end
ids[Waiting.yield] = YIELD

--- which coroutine runs now
local function runs(co)
    running = co
    if co then frames, passed = co.frames, co.passed end
end

local function finish(co, before, ok, ...)
    runs(before)
    local lost = S.w
    S.w, S.r = nil, nil
    if ok and lost then
        if ids[co.body] == last then
            co.state, co.n = "suspended", at
            return true, unpack(handed, 1, handed.n)
        end
    end
    co.state, co.frames, co.passed = "dead", nil, nil
    if lost then
        -- (something waited, and it went on in a function that was not converted)
        return pcall(unconverted, ok and "the body of a coroutine" or tostring((...)))
    end
    return ok, ...
end

function Waiting.resume(co, ...)
    if co.state ~= "suspended" then
        return false, "cannot resume " .. (co.state == "dead" and "dead" or "non-suspended") .. " coroutine"
    end
    local before = running
    co.state = "running"
    runs(co)
    if co.n == 0 then return finish(co, before, pcall(co.body, ...)) end
    at, handed, S.r, co.n, passed.n = co.n, pack(...), true, 0, 0
    return finish(co, before, pcall(on, co.body))
end

function Waiting.status(co) return co.state end

function Waiting.running() return running end

function Lotse.require(name)
    if loaded[name] ~= nil then return loaded[name] end
    if provided[name] then return provided[name] end
    local body = bodies[name]
    if body == nil then error("module '" .. tostring(name) .. "' not found", 2) end
    if loading[name] then error("module '" .. name .. "' requires itself while it is loaded", 2) end
    loading[name] = true
    local value = body(Lotse.require, Lotse.coroutine, S)
    loading[name] = nil
    if value == nil then value = true end
    loaded[name] = value
    return value
end
