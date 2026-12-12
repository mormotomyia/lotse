--[[ team.TurnOrder: who goes first where, worked out beforehand (features/row_end.feature) ]]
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
    local o = TurnOrder.solve({ walk(0, 0, 0, 20), walk(50, 0, 0, 20) })
    lu.assertEquals(o.slots, 20)
    lu.assertEquals(o.need[1][21][2], 1)
    lu.assertEquals(o.need[2][21][1], 1)
end

function TestTurnOrder:testAtACrossingOneGoesFirstAndTheOtherWaitsBeforeIt()
    -- a along +z through (0, 20), b along +x through (0, 20): both there at the same time
    local o = TurnOrder.solve({ walk(0, 0, 0, 40), walk(-20, 20, math.pi / 2, 40) })
    local aWaits, bWaits = o.need[1][41][2] > 1, o.need[2][41][1] > 1
    lu.assertTrue(aWaits ~= bWaits, "exactly one waits")
    local of, other = aWaits and 1 or 2, aWaits and 2 or 1
    lu.assertEquals(o.need[of][10][other], 1, "not before it comes near")
    lu.assertTrue(o.need[of][21][other] > 21, "through only when the other is past")
end

function TestTurnOrder:testTowardsEachOtherInOneLaneThereIsNoOrder()
    lu.assertNil(TurnOrder.solve({ walk(0, 0, 0, 40), walk(0, 40, math.pi, 40) }))
end

--- driven at random speeds by what the order allows: they never meet and all get to the end
local function drive(lists, o, seed)
    math.randomseed(seed)
    local at = {}
    for p = 1, #lists do at[p] = 1 end
    for _ = 1, 4000 do
        local done = true
        for p, list in ipairs(lists) do
            if at[p] < #list then
                done = false
                local may = math.random() < 0.5
                for q = 1, #lists do if q ~= p and o.need[p][at[p] + 1][q] > at[q] then may = false end end
                if may then at[p] = at[p] + 1 end
            end
        end
        for p = 1, #lists - 1 do
            for q = p + 1, #lists do
                local a, b = lists[p][at[p] ].boxes[1], lists[q][at[q] ].boxes[1]
                -- (boxes along the axes)
                local function half(m, x) return math.abs(math.sin(m.yaw)) > 0.5 == x and 2 or 1 end
                lu.assertTrue(math.abs(a.x - b.x) > half(a, true) + half(b, true)
                        or math.abs(a.z - b.z) > half(a, false) + half(b, false), "met")
            end
        end
        if done then return true end
    end
    return false
end

function TestTurnOrder:testThreeWaysHaveOneOrder()
    -- round a small block, each way crosses the next one's
    local lists = { walk(-20, 0, math.pi / 2, 40), walk(6, -20, 0, 40), walk(20, 8, -math.pi / 2, 40) }
    local o = TurnOrder.solve(lists)
    for seed = 1, 20 do lu.assertTrue(drive(lists, o, seed), "all get to the end") end
end

function TestTurnOrder:testWhoOnlyLeavesLetsTheOthersGoFirst()
    -- both at the crossing at the same time: the one in a hurry goes first
    local lists = { walk(0, 0, 0, 40), walk(-20, 20, math.pi / 2, 40) }
    for p = 1, 2 do
        local o = TurnOrder.solve(lists, { unhurried = { [p] = true } })
        lu.assertEquals(o.need[3 - p][41][p], 1)
        lu.assertEquals(o.slots, 40)
    end
end
