--[[
No frame of the crews' logic takes long (features/no_stutter.feature): whole fields in the lab, without the compiler as in
the game, and the steps of Lua's machine counted that each update takes. Steps, not seconds: the same on every machine,
however busy. (About 200000 of them are a millisecond without the compiler on the user's one.)
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")
local Crews, RowTeam = require("team.Crews"), require("team.RowTeam")
local Thinking = require("team.Thinking")

local EVERY = 500                       -- steps between two looks
local MOST = 5 * 200000                 -- (the lab's frames are 50 ms long: three of the game's shares in one)

--- the most steps of one update of `class` in a run, when that was, how many updates took more than MOST
local function worst(class, run)
    local update, steps = class.update, 0
    local most, at, over, time = 0, 0, 0, 0
    function class:update(fills, dt)
        steps, time = 0, time + dt
        debug.sethook(function() steps = steps + EVERY end, "", EVERY)
        local a, b = update(self, fills, dt)
        debug.sethook()
        if steps > most then most, at = steps, time end
        if steps > MOST then over = over + 1 end
        return a, b
    end
    jit.off()
    jit.flush()
    local ok, r = pcall(run)
    jit.on()
    debug.sethook()
    class.update = update
    if not ok then error(r, 0) end
    return r, string.format("%d steps at %.0f s, %d updates above %d", most, at, over, MOST), over
end

TestNoStutter = {}

function TestNoStutter:testSeveralChoppers()
    local r, what, over = worst(Crews, function() return F.severalChoppers(2, 120, 200, "near", 5) end)
    F.assertAllInTheWagons(r, "two choppers")
    lu.assertEquals(over, 0, what)
end

function TestNoStutter:testOneChopperAlone()
    local r, what, over = worst(RowTeam, function() return F.drive("spiral", 120, 130, "near", nil, 2500) end)
    F.assertAllInTheWagons(r, "spiral")
    lu.assertEquals(over, 0, what)
end

function TestNoStutter:testTheyDriveOnMeanwhile()
    local update = RowTeam.update
    local thinks, drives, early = 0, 0, 0
    function RowTeam:update(fills, dt)
        local row, turns = self.row, self.rows.rows[self.row + 1] ~= nil
        local known = self.planned[row] and not self.outdated
        local a, b = update(self, fills, dt)
        if self.beside and self.thinks and not self.thinks.now then
            thinks = thinks + 1
            if self.chopper.speed > 0.5 then drives = drives + 1 end
        end
        if self.row > row and turns and not known then early = early + 1 end
        return a, b
    end
    -- (a field of its own: the runs of the fixture are kept)
    local ok, r = pcall(F.severalChoppers, 2, 120, 200, "left", 5)
    RowTeam.update = update
    assert(ok, r)
    F.assertAllInTheWagons(r, "two choppers, gate left")
    lu.assertTrue(thinks > 100, "only " .. thinks .. " frames")
    lu.assertTrue(drives > 0.6 * thinks, drives .. " of " .. thinks .. " frames")
    lu.assertEquals(early, 0)
end

function TestNoStutter:testASlowComputer()
    local D = Thinking.DEFAULTS
    local perSecond = D.perSecond
    D.perSecond = perSecond / 6
    local ok, r = pcall(F.severalChoppers, 2, 120, 200, "far", 5)
    D.perSecond = perSecond
    assert(ok, r)
    F.assertAllInTheWagons(r, "two choppers, a slow computer")
end
