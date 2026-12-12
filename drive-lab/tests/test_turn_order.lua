--[[ team.TurnOrder: who of two goes first where, worked out beforehand (features/row_end.feature) ]]
local lu = require("luaunit")
local TurnOrder = require("team.TurnOrder")

--- a 4 m x 2 m box going from (x0, z0) in direction yaw, 1 m a moment; way: 5 m ahead of it
local function walk(x0, z0, yaw, n)
    local out = {}
    for i = 0, n do
        local x, z = x0 + math.sin(yaw) * i, z0 + math.cos(yaw) * i
        out[#out + 1] = { boxes = { { x = x, z = z, yaw = yaw, front = 2, rear = 2, width = 2 } },
                          way = { { x = x, z = z, yaw = yaw, front = 7, rear = 0, width = 3 } } }
    end
    return out
end

TestTurnOrder = {}

function TestTurnOrder:testFarApartNobodyWaits()
    local o = TurnOrder.solve(walk(0, 0, 0, 20), walk(50, 0, 0, 20))
    lu.assertEquals(o.slots, 20)
    lu.assertEquals(o.needA[21], 1)
    lu.assertEquals(o.needB[21], 1)
end

function TestTurnOrder:testAtACrossingOneGoesFirstAndTheOtherWaitsBeforeIt()
    -- a along +z through (0, 20), b along +x through (0, 20): both there at the same time
    local o = TurnOrder.solve(walk(0, 0, 0, 40), walk(-20, 20, math.pi / 2, 40))
    local aWaits, bWaits = o.needA[41] > 1, o.needB[41] > 1
    lu.assertTrue(aWaits ~= bWaits, "exactly one waits")
    local need = aWaits and o.needA or o.needB
    lu.assertEquals(need[10], 1, "not before it comes near")
    lu.assertTrue(need[21] > 21, "through only when the other is past")
end

function TestTurnOrder:testTowardsEachOtherInOneLaneThereIsNoOrder()
    lu.assertNil(TurnOrder.solve(walk(0, 0, 0, 40), walk(0, 40, math.pi, 40)))
end
