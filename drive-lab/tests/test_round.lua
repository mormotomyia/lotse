--[[
An unloader's ways off the field and back (features/change_wagons.feature, silo_trips.feature): team.Round, forwards
only, on the harvested ground round the maize, whichever way round is shorter.
]]
local lu = require("luaunit")
local Round = require("team.Round")
local Vehicles = require("sim.Vehicles")
local Obstacles = require("world.Obstacles")

--- 45 m x 200 m of maize from (0, 0) on towards -x, 26 m of ground round it
local BLOCK = { x0 = -45, x1 = 0, z0 = 0, z1 = 200 }
local EDGE = { x0 = -71, x1 = 26, z0 = -26, z1 = 226 }
local GATES = { near = { x = -20, z = -26, yaw = math.pi }, far = { x = -20, z = 226, yaw = 0 },
                left = { x = 26, z = 100, yaw = math.pi / 2 }, right = { x = -71, z = 100, yaw = -math.pi / 2 } }

local function way(gate, more)
    local q = { edge = EDGE, gate = GATES[gate], from = { x = 8, z = 150, yaw = 0 }, standing = BLOCK, around = {} }
    for k, v in pairs(more or {}) do q[k] = v end
    return Round.off(Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }), q), q
end
local function length(points)
    local s = 0
    for i = 2, #points do s = s + math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].z - points[i - 1].z) ^ 2) end
    return s
end

TestRound = {}

function TestRound:testOutOfEveryGate()
    for name, G in pairs(GATES) do
        local points = way(name)
        lu.assertNotNil(points, name)
        local e = points[#points]
        lu.assertAlmostEquals((e.x - G.x) * math.sin(G.yaw) + (e.z - G.z) * math.cos(G.yaw), Round.DEFAULTS.yard, 0.1)
        lu.assertAlmostEquals((e.x - G.x) * math.cos(G.yaw) - (e.z - G.z) * math.sin(G.yaw),
                -Round.DEFAULTS.roadLane, 0.1)         -- (on the right)
        -- never near the maize or over the edge, but for the gate
        for _, p in ipairs(points) do
            lu.assertTrue(p.x > 1 or p.x < -46 or p.z < -1 or p.z > 201, name)
        end
    end
end

function TestRound:testTheShorterWayRound()
    lu.assertTrue(length(way("far")) < 200)
end

function TestRound:testItTurnsRoundWhereThereIsRoomForIt()
    -- (round the field to the near gate: more than 420 m; two rounds further in there is room to turn round)
    local further = { from = { x = -7, z = 150, yaw = 0 }, standing = { x0 = -30, x1 = -15, z0 = 0, z1 = 200 } }
    lu.assertTrue(length(way("near", further)) < 340)
    lu.assertTrue(length(way("near")) > 400)
end

function TestRound:testOnlyAheadIfItMayNotTurnBack()
    local points = way("near", { ahead = true })
    local far = -math.huge
    for _, p in ipairs(points) do far = math.max(far, p.z) end
    lu.assertTrue(far > 201)
    lu.assertTrue(length(points) > 350)
end

function TestRound:testRoundWhatIsInTheWay()
    local lane = { { x = -5, z = 0 }, { x = 5.5, z = 0 }, { x = 5.5, z = 215 }, { x = -5, z = 215 } }
    local points = way("far", { around = { lane } })
    lu.assertNotNil(points)
    local O = Obstacles.new({ lane })
    for _, p in ipairs(points) do lu.assertTrue(O:clearance({ { x = p.x, z = p.z, yaw = 0, front = 1, rear = 1, width = 2 } }) > 0) end
end

function TestRound:testNoWayWhereThereIsNone()
    lu.assertNil(way("far", { around = { { { x = -80, z = 205 }, { x = 40, z = 205 }, { x = 40, z = 210 }, { x = -80, z = 210 } } } }))
end

--- back to a lane beside the maize, 7 m from its edge, `along` m up the side
local function back(gate, along, more)
    local q = { edge = EDGE, gate = GATES[gate], to = { x = 4, z = along, yaw = 0 }, standing = BLOCK }
    for k, v in pairs(more or {}) do q[k] = v end
    return Round.back(Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }), q)
end

function TestRound:testBackInThroughEveryGate()
    for name in pairs(GATES) do
        for _, along in ipairs({ 20, 60, 150 }) do
            local points = back(name, along)
            lu.assertNotNil(points, name .. along)
            local e = points[#points]
            lu.assertAlmostEquals(e.x, 4, 0.1)
            lu.assertAlmostEquals(e.z, along, 0.1)
        end
    end
end

function TestRound:testBackAgainstTheChoppersWayWhereThereIsRoomToTurn()
    -- the gate at the far end, the lane at the near one: with the chopper it is all the way round
    local _, length = back("far", 20, { to = { x = -11, z = 20, yaw = 0 }, standing = { x0 = -30, x1 = -15, z0 = 0, z1 = 200 } })
    lu.assertTrue(length < 480, length)
    local _, round = back("far", 20)
    lu.assertTrue(round > length + 50, round)
end

--- four rounds of a spiral are cut, the gate in the side ahead and to the side: no driving out to the corner of the field
function TestRound:testOffFromDeepInside()
    local E = { x0 = -142.75, x1 = 30.25, z0 = -26.5, z1 = 156.5 }
    local M = { x0 = -93.75, x1 = -18.75, z0 = 15, z1 = 107.5 }
    -- the others' lane beside it
    local lane = { { x = -93.75, z = 75 }, { x = -93.75, z = 9 }, { x = -102, z = 9 }, { x = -102, z = 75 } }
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local points, _, seconds = Round.off(rig, { edge = E, gate = { x = -56.25, z = -26.5, yaw = math.pi }, standing = M,
                                                from = { x = -104.5, z = 15, yaw = math.pi }, around = { lane }, ahead = true })
    lu.assertNotNil(points)
    lu.assertTrue(length(points) < 190, length(points))     -- (60 m across, 41 m down, 80 m of road)
    -- (how long it takes is known with it)
    lu.assertTrue(seconds > length(points) / 7 and seconds < length(points) / 3, seconds)
end

function TestRound:testBackToALaneDeepInside()
    local E = { x0 = -142.75, x1 = 30.25, z0 = -26.5, z1 = 156.5 }
    local M = { x0 = -93.75, x1 = -18.75, z0 = 15, z1 = 107.5 }
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    -- beside the near side (towards +x), from a gate in the right one: round one corner
    local points = Round.back(rig, { edge = E, gate = { x = -142.75, z = 65, yaw = -math.pi / 2 }, standing = M,
                                     to = { x = -60, z = 6, yaw = math.pi / 2 } })
    lu.assertNotNil(points)
    lu.assertTrue(length(points) < 285, length(points))     -- (50 m of it round in the yard)
end

--- from where it waits to a lane beside another side, without the gate
function TestRound:testRoundFromAPlaceOnTheField()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local points = Round.back(rig, { edge = EDGE, gate = GATES.near, standing = BLOCK,
                                     from = { x = 8, z = 60, yaw = 0 }, to = { x = -49, z = 120, yaw = math.pi } })
    lu.assertNotNil(points)
    lu.assertAlmostEquals(points[1].x, 8, 0.1)
    lu.assertAlmostEquals(points[1].z, 60, 0.1)
    lu.assertTrue(length(points) < 330, length(points))
    for _, p in ipairs(points) do lu.assertTrue(p.z > 0 and p.z < 226) end
end

--- the closest two come to each other on their ways (middles of tractors and wagons), the second one `later` s later
local function closest(a, b, later)
    local every, best = Round.DEFAULTS.checkEvery, math.huge
    for m, p in ipairs(a) do
        local q = b[m - math.floor(later / every + 0.5)]
        if q then
            for _, u in ipairs({ { p.x, p.z }, { p.tx, p.tz } }) do
                for _, v in ipairs({ { q.x, q.z }, { q.tx, q.tz } }) do
                    best = math.min(best, math.sqrt((u[1] - v[1]) ^ 2 + (u[2] - v[2]) ^ 2))
                end
            end
        end
    end
    return best
end

--- one drives off the field, the other one comes back: never close to each other, whoever sets off when
function TestRound:testClearOfAnotherOnItsWay()
    local met, found = 0, 0
    for _, gate in ipairs({ "near", "left" }) do
        local _, _, _, out = Round.off(Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }),
                { edge = EDGE, gate = GATES[gate], standing = BLOCK, from = { x = 8, z = 60, yaw = 0 }, ahead = true })
        for at = 0, 60, 10 do
            local _, _, _, alone = back(gate, 60)
            if closest(out, alone, at) < 4 then met = met + 1 end
            local points, _, _, trace = back(gate, 60, { others = { { trace = out, at = at } } })
            if points then
                found = found + 1
                lu.assertTrue(closest(out, trace, at) > 4.5, string.format("%s %d: %.1f m", gate, at, closest(out, trace, at)))
            end
        end
    end
    lu.assertTrue(met > 0, "they never met anyway")
    lu.assertTrue(found >= 5, found .. " ways")       -- (of 14: else it waits a little)
end

function TestRound:testEveryoneHasItsPlaceInTheYard()
    local a, b = Round.yard(GATES.left, 1), Round.yard(GATES.left, 2)
    lu.assertAlmostEquals(math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2), Round.DEFAULTS.bays, 0.01)
    local points = way("left", { place = 2 })
    lu.assertAlmostEquals(points[#points].x, b.x, 0.1)
    lu.assertAlmostEquals(points[#points].z, b.z, 0.1)
end
