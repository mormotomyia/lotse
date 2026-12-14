--[[
FS25_Lotse - Loader
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Runs the modules of drive-lab/lua in the game unchanged. drive-lab/tests/test_game_loader.lua describes it.

The game runs Luau (its own program file says so), not Lua 5.1 and not LuaJIT. It has no `require` and no `package`,
no `io` and `os`, and no `coroutine` either (Courseplay's pathfinder works around that too). game/build.lua wraps
every module into one line before and one line after its source, so line numbers in the game's log are those of
drive-lab/lua:
  Lotse.module("drive.Course", function(require, coroutine) <the file as it is>
  end)
Lotse.require(name) runs a module the first time it is asked for, as `require` does.

"table.new" (LuaJIT: a list made at its size) is the game's table.create.

coroutine: Lotse.coroutine stands in for it. A job runs to its end at the first resume; yield() does nothing. What is
worked out is the same, but in one go: a planner that shares its work among many frames (Planner.start, team.Thinking,
traffic.Fleet, team.Round) takes one long frame. Driving along a given course needs none of them.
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

local One = {}          -- the stand-in for coroutine
local running = nil

function One.create(body)
    return { body = body, state = "suspended" }
end

local function finish(co, before, ok, ...)
    co.state, running = "dead", before
    return ok, ...
end

function One.resume(co, ...)
    if co.state ~= "suspended" then
        return false, "cannot resume " .. (co.state == "dead" and "dead" or "non-suspended") .. " coroutine"
    end
    local before = running
    co.state, running = "running", co
    return finish(co, before, pcall(co.body, ...))
end

function One.status(co)
    return co.state
end

function One.running()
    return running
end

function One.yield()
end

function One.isyieldable()
    return false
end

Lotse.oneGo = One
-- (should a later version of the game bring the real one, the work is shared among frames again)
Lotse.coroutine = coroutine or One

function Lotse.require(name)
    if loaded[name] ~= nil then return loaded[name] end
    if provided[name] then return provided[name] end
    local body = bodies[name]
    if body == nil then error("module '" .. tostring(name) .. "' not found", 2) end
    if loading[name] then error("module '" .. name .. "' requires itself while it is loaded", 2) end
    loading[name] = true
    local value = body(Lotse.require, Lotse.coroutine)
    loading[name] = nil
    if value == nil then value = true end
    loaded[name] = value
    return value
end
