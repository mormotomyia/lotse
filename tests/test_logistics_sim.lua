--[[
LogisticsSim (test helper): what its world exports for a viewer. The closed loop itself is checked by
features/field_logistics.feature and features/demo_run.feature.
]]
local lu = require("luaunit")
dofile(ROOT .. "/tests/sim/LogisticsSim.lua")

TestLogisticsSim = {}

--- the 4 m grass shoulders beside the road (decided by the user, 2026-12-07), so a viewer can draw them
function TestLogisticsSim:testTheRunResultCarriesTheShoulders()
    local r = LogisticsSim.run({ maxTime = 0.5 })
    lu.assertEquals(r.roads.shoulder, 4)
    lu.assertTrue(r.roads.isShoulder(300, -14))
    lu.assertFalse(r.roads.isShoulder(300, -10.25))
    lu.assertEquals(LogisticsSim.run({ maxTime = 0.5, shoulder = 6 }).roads.shoulder, 6)
end
