--- Minimal stand-in for the GIANTS engine globals our mods use.
--- Time is fully controlled by the test: nothing advances unless Engine.advance() is called.
local Engine = {}

local realPrint = print
local realCollectgarbage = collectgarbage

function Engine.reset()
    Engine.now = 0
    Engine.output = {}
    Engine.listeners = {}
    Engine.consoleCommands = {}
    Engine.timerStart = {}
    Engine.nextTimer = 0
    Engine.renderCalls = 0
    Engine.timerReads = 0
    Engine.luaMemKB = nil      -- set to fake collectgarbage("count")
    Engine.readCostMs = 0      -- every clock reading advances time by this much

    _G.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = tostring((select(i, ...)))
        end
        table.insert(Engine.output, table.concat(parts, "\t"))
    end
    _G.printError = _G.print
    _G.printCallstack = function() end

    _G.collectgarbage = function(opt, ...)
        if (opt == "count" or opt == nil) and Engine.luaMemKB ~= nil then
            return Engine.luaMemKB
        end
        return realCollectgarbage(opt, ...)
    end

    _G.openIntervalTimer = function()
        Engine.nextTimer = Engine.nextTimer + 1
        Engine.timerStart[Engine.nextTimer] = Engine.now
        return Engine.nextTimer
    end
    _G.readIntervalTimerMs = function(id)
        Engine.timerReads = Engine.timerReads + 1
        Engine.now = Engine.now + Engine.readCostMs
        return Engine.now - Engine.timerStart[id]
    end
    _G.closeIntervalTimer = function(id)
        Engine.timerStart[id] = nil
    end
    _G.getTimeSec = function()
        return Engine.now / 1000
    end

    -- like the game's main.lua: listeners are kept in g_modEventListeners
    _G.g_modEventListeners = Engine.listeners
    _G.addModEventListener = function(listener)
        table.insert(Engine.listeners, listener)
    end
    _G.addConsoleCommand = function(name, description, functionName, object)
        Engine.consoleCommands[name] = { description = description, functionName = functionName, object = object }
    end
    _G.removeConsoleCommand = function(name)
        Engine.consoleCommands[name] = nil
    end

    _G.RenderText = { ALIGN_LEFT = 0, ALIGN_CENTER = 1, ALIGN_RIGHT = 2 }
    _G.renderText = function()
        Engine.renderCalls = Engine.renderCalls + 1
    end
    _G.setTextBold = function() end
    _G.setTextAlignment = function() end
    _G.setTextColor = function() end

    _G.g_currentModName = "FS25_PerfProbe"
    _G.g_currentMission = { paused = false }
end

--- restore what reset() replaced that the test runner itself needs
function Engine.restore()
    _G.print = realPrint
    _G.collectgarbage = realCollectgarbage
end

function Engine.advance(ms)
    Engine.now = Engine.now + ms
end

--- run a console command the way the game does: object[functionName](object, ...)
function Engine.console(name, ...)
    local c = Engine.consoleCommands[name]
    assert(c ~= nil, "console command not registered: " .. tostring(name))
    return c.object[c.functionName](c.object, ...)
end

return Engine
