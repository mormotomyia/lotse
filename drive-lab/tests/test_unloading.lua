--[[
A full wagon at the silo (features/crew_in_game.feature): work.Unloading.
]]
local lu = require("luaunit")
local Unloading = require("work.Unloading")

TestUnloading = {}

local function frames(u, n, now)
    local out
    for _ = 1, n do out = u:update(0.1, now) end
    return out
end

function TestUnloading:testWhereTheTriggerIsBeforeTheMarker()
    local u = Unloading.new()
    local out = frames(u, 1, { fill = 1, can = true, speed = 5, left = 40 })
    lu.assertFalse(out.stands, "somebody else's trigger on the way")
    out = frames(u, 1, { fill = 1, can = true, speed = 5, left = 12 })
    lu.assertTrue(out.stands)
    lu.assertFalse(out.unload, "it still rolls")
    out = frames(u, 1, { fill = 1, can = true, speed = 0, left = 10 })
    lu.assertTrue(out.unload)
    out = frames(u, 5, { fill = 0.5, can = true, speed = 0, left = 10 })
    lu.assertTrue(out.stands and out.unload)
    -- empty: it closes, then drives on
    out = frames(u, 10, { fill = 0, can = false, speed = 0, left = 10 })
    lu.assertTrue(out.stands)
    lu.assertFalse(out.unload)
    out = frames(u, 15, { fill = 0, can = false, speed = 0, left = 10 })
    lu.assertFalse(out.stands)
end

function TestUnloading:testOnlyAtTheMarker()
    local u = Unloading.new()
    lu.assertFalse(frames(u, 10, { fill = 1, can = false, speed = 3, left = 5 }).stands)
    local out = frames(u, 1, { fill = 1, can = true, speed = 0, left = 0 })
    lu.assertTrue(out.stands and out.unload)
end

function TestUnloading:testItIsFull()
    local u = Unloading.new()
    frames(u, 5, { fill = 1, can = true, speed = 0, left = 0 })
    local out = frames(u, 50, { fill = 0.6, can = false, speed = 0, left = 0 })
    lu.assertNil(out.why)
    lu.assertTrue(out.stands)
    lu.assertFalse(out.unload)
    out = frames(u, 60, { fill = 0.6, can = false, speed = 0, left = 0 })
    lu.assertEquals(out.why, "nothing takes the crop where it stands")
    -- there is room again
    lu.assertTrue(frames(u, 1, { fill = 0.6, can = true, speed = 0, left = 0 }).unload)
end

function TestUnloading:testItFillsUpBeforeTheMarker()
    local u = Unloading.new()
    frames(u, 5, { fill = 1, can = true, speed = 0, left = 8 })
    frames(u, 101, { fill = 0.6, can = false, speed = 0, left = 8 })
    lu.assertFalse(frames(u, 1, { fill = 0.6, can = false, speed = 0, left = 8 }).stands, "it looks further on, up to the marker")
end
