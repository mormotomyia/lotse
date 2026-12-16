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

--- ways across each other at random: straight, then round a bend
local function anyWay(n)
    local x, z, yaw, out = math.random(-18, 18), math.random(-18, 18), math.random() * 2 * math.pi, {}
    local bend, from = (math.random() - 0.5) * 0.3, math.random(n)
    for i = 1, n do
        out[i] = { boxes = { { x = x, z = z, yaw = yaw, front = 2, rear = 2, width = 2 } },
                   way = { { x = x, z = z, yaw = yaw, front = 5, rear = 0, width = 3 } } }
        if i > from then yaw = yaw + bend end
        x, z = x + math.sin(yaw), z + math.cos(yaw)
    end
    return out
end

--- (features/no_stutter.feature) it only looks where the quickest order may be, and finds the very same one
function TestTurnOrder:testTheSameOrderAsLookingAtEverything()
    local everything = dofile(LAB .. "/tests/reference_turn_order.lua")
    math.randomseed(14)
    local found, none = 0, 0
    for run = 1, 150 do
        local lists = { anyWay(math.random(8, 24)), anyWay(math.random(8, 24)) }
        if run % 2 == 0 then lists[3] = anyWay(math.random(8, 24)) end
        local opts = run % 3 == 0 and { unhurried = { [#lists] = true } } or nil
        local want, got = everything.solve(lists, opts), TurnOrder.solve(lists, opts)
        lu.assertEquals(got == nil, want == nil, "run " .. run)
        if want then
            found = found + 1
            lu.assertEquals(got.slots, want.slots, "run " .. run)
            lu.assertEquals(got.need, want.need, "run " .. run)
        else
            none = none + 1
        end
    end
    lu.assertTrue(found > 40 and none > 10, found .. " with an order, " .. none .. " without")
end

function TestTurnOrder:testItDoesNotLookAtEverything()
    local o = TurnOrder.solve({ walk(0, 0, 0, 60), walk(50, 0, 0, 60), walk(100, 0, 0, 60) })
    lu.assertEquals(o.slots, 60)
    lu.assertTrue(o.looked < 61 ^ 3 / 100, o.looked .. " states looked at")
end

--- what it charges team.Thinking is about what it costs (a unit about 1000 steps of Lua's machine without the compiler;
--- the rest of the preparing charges one for 400 to 630): it charged one for 200 to 260, and a crew that set off with nothing
--- cut waited for that (features/headland.feature, "The crew sets off soon"). On the moments of a corner of the headland
--- that a crew gets round (team.Headland)
function TestTurnOrder:testItChargesAboutWhatItCosts()
    local Headland, Thinking, Vehicles = require("team.Headland"), require("team.Thinking"), require("sim.Vehicles")
    local solve, got = TurnOrder.solve, nil
    TurnOrder.solve = function(lists, opts) got = { lists, opts }; return solve(lists, opts) end
    Headland.forget()
    local ok, why = pcall(Headland.rounds, { width = 7.5, strip = 4 }, function(p) return Vehicles.chopper(p, { headerWidth = 7.5 }) end,
            { function(p) return Vehicles.rig(p, { tractor = "fendt1050", trailer = "cargos750" }) end })
    TurnOrder.solve = solve
    assert(ok, why)
    lu.assertNotNil(got)
    jit.off()
    jit.flush()
    local steps, thinking = 0, Thinking.new()
    local job = thinking:start(function() return TurnOrder.solve(got[1], got[2]) end)
    debug.sethook(function() steps = steps + 100 end, "", 100)
    ok, why = pcall(function() while not job.done do thinking:run(1 / 60) end end)
    debug.sethook()
    jit.on()
    assert(ok, why)
    lu.assertNotNil(job.result[1])
    local each = steps / job.units
    lu.assertTrue(each >= 400 and each <= 900, string.format("%.0f steps a unit (%d units)", each, job.units))
end
