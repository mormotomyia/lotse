--[[ team.Thinking: what takes long to work out, a little each frame (features/no_stutter.feature) ]]
local lu = require("luaunit")
local Thinking = require("team.Thinking")

local FRAME = 1 / 60

--- work of `units` units, `piece` at a time; log: its name once it is done
local function work(name, units, piece, log)
    return function()
        for _ = 1, units / piece do Thinking.spend(piece) end
        if log then log[#log + 1] = name end
        return name, units
    end
end

TestThinking = {}

function TestThinking:testALittleEachFrame()
    local t = Thinking.new({ perSecond = 6000, most = 500 })
    local job = t:start(work("a", 1000, 10))
    local frames = 0
    while not job.done do
        t:run(FRAME)
        frames = frames + 1
        lu.assertTrue(t.spent <= 110, "a frame's share and one piece more: " .. t.spent)
    end
    lu.assertTrue(frames >= 10 and frames <= 11, frames .. " frames")
    lu.assertEquals(job.result, { "a", 1000 })
end

function TestThinking:testALongFrameGivesNoMoreThanTheMost()
    local t = Thinking.new({ perSecond = 6000, most = 500 })
    t:start(work("a", 5000, 10))
    t:run(3)
    lu.assertEquals(t.spent, 500)
end

function TestThinking:testOneAfterTheOther()
    local t, log = Thinking.new({ perSecond = 6000, most = 500 }), {}
    for _, name in ipairs({ "a", "b", "c" }) do t:start(work(name, 140, 10, log)) end
    for _ = 1, 3 do
        t:run(FRAME)
        lu.assertTrue(t.spent <= 110, "all of them together: " .. t.spent)
    end
    lu.assertEquals(log, { "a", "b" })
    for _ = 1, 3 do t:run(FRAME) end
    lu.assertEquals(log, { "a", "b", "c" })
end

function TestThinking:testUrgentOnesFirst()
    local t, log = Thinking.new({ perSecond = 6000, most = 500 }), {}
    t:start(work("yard", 300, 10, log), 1)
    t:run(FRAME)
    t:start(work("row", 300, 10, log), 2)
    t:start(work("chopper stands", 300, 10, log), 3)
    for _ = 1, 12 do t:run(FRAME) end
    lu.assertEquals(log, { "chopper stands", "row", "yard" })
end

function TestThinking:testDropped()
    local t, log = Thinking.new({ perSecond = 6000, most = 500 }), {}
    local a = t:start(work("a", 300, 10, log))
    t:start(work("b", 100, 10, log))
    t:run(FRAME)
    t:drop(a)
    lu.assertTrue(a.done)
    lu.assertNil(a.result)
    for _ = 1, 3 do t:run(FRAME) end
    lu.assertEquals(log, { "b" })
end

function TestThinking:testOutsideOfAJobItAllRunsInOneGo()
    lu.assertNil(Thinking.share())
    lu.assertEquals({ work("a", 1000, 10)() }, { "a", 1000 })
end

function TestThinking:testAnErrorIsNotSwallowed()
    local t = Thinking.new()
    t:start(function() error("broken", 0) end)
    lu.assertErrorMsgContains("broken", t.run, t, FRAME)
end
