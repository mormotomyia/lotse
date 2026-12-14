--[[
One pool of unloaders for several crews (features/several_choppers.feature): team.Crews, with crews that are only moved
by hand here.
]]
local lu = require("luaunit")
local Crews = require("team.Crews")

local function crew(pool, bed)
    local c = { pool = pool, bed = bed, took = nil }
    function c:restOfWay() return self.way or {} end
    function c:takesOver(k) self.took = k end
    function c:looksNoMore(k) self.let = k end
    return c
end

TestCrews = {}

function TestCrews:testTheFirstInTheQueueTakesTheUrgentJob()
    local pool = { rigs = { [1] = { x = 0, z = -40, speed = 0 }, [2] = { x = 0, z = -62, speed = 0 } }, owner = {} }
    local early, urgent = crew(pool, 1), crew(pool, 2)
    early.called, early.lead = { k = 1 }, 5
    urgent.called, urgent.way = { k = 2 }, {}
    for z = -62, 0, 2 do urgent.way[#urgent.way + 1] = { x = 0, z = z } end
    pool.owner = { early, urgent }
    local crews = setmetatable({ teams = { early, urgent }, pool = pool }, Crews)
    crews:changeJobs()
    lu.assertEquals(urgent.took, 1)
    lu.assertEquals(early.took, 2)
    lu.assertTrue(pool.owner[1] == urgent and pool.owner[2] == early)
    -- (what was being worked out for them is for nothing)
    lu.assertEquals({ urgent.let, early.let }, { 2, 1 })
    -- nobody in its way: nothing changes
    early.took, urgent.took, pool.owner = nil, nil, { early, urgent }
    pool.rigs[1].x = 8
    crews:changeJobs()
    lu.assertNil(urgent.took)
end
