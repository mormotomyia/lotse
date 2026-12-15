--[[
Where the unloaders change (features/change_wagons.feature): team.Changes works it out from how much maize stands on
each pass, before they set off.
]]
local lu = require("luaunit")
local Changes = require("team.Changes")

--- passes of these lengths, 7.5 m wide, 10 l/m^2: 75 l per metre; a wagon of 44500 l is 95 % full after 563.7 m
local function changes(lengths, opts)
    local passes = {}
    for i, l in ipairs(lengths) do passes[i] = { length = l, width = 7.5 } end
    opts = opts or {}
    return Changes.plan(passes, { litresPerSquareMetre = 10, capacity = opts.capacity or { 44500, 44500 }, fill = opts.fill,
                                  refused = opts.refused })
end

TestRowsChanges = {}

function TestRowsChanges:testWithinALongRowWhenTheWagonIsFull()
    local c = changes({ 300, 300, 300 })
    lu.assertEquals({ c[2].from, c[2].to }, { 1, 2 })
    lu.assertAlmostEquals(c[2].at, 0.95 * 44500 / 75 - 300, 0.01)
    lu.assertNil(c[1])
    lu.assertNil(c[3])
end

function TestRowsChanges:testTheLastPlaceBeforeItWouldBeFull()
    -- full 3.7 m before the end of the third row: too late, a little earlier in the same row
    local D = Changes.DEFAULTS
    lu.assertEquals(changes({ 189, 189, 189, 189 })[3], { from = 1, to = 2, at = 189 - D.toEnd })
    -- full 23.7 m into the third: too early there; at the end of the second
    lu.assertEquals(changes({ 270, 270, 270 })[2], { from = 1, to = 2 })
    -- rows too short to change in: the end of the seventh (560 m), the eighth would be too much
    lu.assertEquals(changes({ 80, 80, 80, 80, 80, 80, 80, 80, 80 })[7], { from = 1, to = 2 })
end

function TestRowsChanges:testAtTheEndOfTheRowWhereThereIsNoRoomInIt()
    -- 80 % full, a row of 107 m: 98 % at its end; within it no room to change (80 m from where it is at least, 35 m before
    -- its end); the next one takes over at its end, not none at all (the full one would turn with 98 %)
    lu.assertEquals(changes({ 107, 200 }, { fill = { 0.8, 0 } })[1], { from = 1, to = 2 })
    -- (where there is room within the row: there, as ever)
    lu.assertEquals(changes({ 120, 200 }, { fill = { 0.8, 0 } })[1], { from = 1, to = 2, at = 120 - Changes.DEFAULTS.toEnd })
end

function TestRowsChanges:testNoChangeWhereOneWagonIsEnough()
    lu.assertEquals(changes({ 200, 200, 150 }), {})
    lu.assertEquals(changes({ 200, 200, 190 }), {})       -- (99.4 %: that still goes into it)
    lu.assertNotNil(next(changes({ 200, 200, 195 })))
end

function TestRowsChanges:testNoChangeWithoutANextOne()
    lu.assertEquals(changes({ 300, 300, 300 }, { capacity = { 44500 } }), {})
end

function TestRowsChanges:testEachOneOnce()
    -- 1500 m: three wagons
    local c = changes({ 300, 300, 300, 300, 300 }, { capacity = { 44500, 44500, 44500 } })
    lu.assertEquals(c[2].to, 2)
    lu.assertEquals({ c[4].from, c[4].to }, { 2, 3 })
    lu.assertAlmostEquals(c[4].at, 2 * 0.95 * 44500 / 75 - 900, 0.01)
end

function TestRowsChanges:testWhatIsInTheWagonsAlreadyCounts()
    local c = changes({ 300, 300, 300 }, { fill = { 0.5 } })
    lu.assertAlmostEquals(c[1].at, 265, 0.01)           -- (267 m: 33 m before the end)
end

function TestRowsChanges:testWhereThereIsNoWayOffTheFieldTheOneBeforeThat()
    local all = changes({ 300, 300, 300 })
    lu.assertNotNil(all[2].at)
    lu.assertEquals(changes({ 300, 300, 300 }, { refused = { ["1 2"] = true } })[1], { from = 1, to = 2 })
    local D = Changes.DEFAULTS
    lu.assertEquals(changes({ 300, 300, 300 }, { refused = { ["1 2"] = true, ["1 1 end"] = true } })[1],
            { from = 1, to = 2, at = 300 - D.toEnd })
end

function TestRowsChanges:testNotBeforeTheNextOneIsBehindIt()
    -- it comes up only 150 m into the row the chopper is in: no change before 150 + 80 m of it
    local passes = {}
    for i = 1, 3 do passes[i] = { length = 300, width = 7.5 } end
    local function plan(ready)
        return Changes.plan(passes, { litresPerSquareMetre = 10, capacity = { 44500, 44500 }, fill = { 0.65 }, ready = ready })
    end
    lu.assertAlmostEquals(plan(nil)[1].at, 0.3 * 44500 / 75, 0.01)      -- (178 m)
    lu.assertNil(plan(150)[1])
end
