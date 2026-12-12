--[[
A full unloader's way off the field (features/change_wagons.feature): team.Leave, forwards only, on the harvested ground
round the maize to the gate and out onto the road, whichever way round is shorter.
]]
local lu = require("luaunit")
local Leave = require("team.Leave")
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
    return Leave.way(Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }), q), q
end
local function length(points)
    local s = 0
    for i = 2, #points do s = s + math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].z - points[i - 1].z) ^ 2) end
    return s
end

TestLeave = {}

function TestLeave:testOutOfEveryGate()
    for name, G in pairs(GATES) do
        local points = way(name)
        lu.assertNotNil(points, name)
        local e = points[#points]
        lu.assertAlmostEquals((e.x - G.x) * math.sin(G.yaw) + (e.z - G.z) * math.cos(G.yaw), Leave.DEFAULTS.road, 0.1)
        lu.assertAlmostEquals((e.x - G.x) * math.cos(G.yaw) - (e.z - G.z) * math.sin(G.yaw), 0, 0.1)
        -- never near the maize or over the edge, but for the gate
        for _, p in ipairs(points) do
            lu.assertTrue(p.x > 1 or p.x < -46 or p.z < -1 or p.z > 201, name)
        end
    end
end

function TestLeave:testTheShorterWayRound()
    lu.assertTrue(length(way("far")) < 200)
end

function TestLeave:testItTurnsRoundWhereThereIsRoomForIt()
    -- (round the field to the near gate: more than 420 m; two rounds further in there is room to turn round)
    local further = { from = { x = -7, z = 150, yaw = 0 }, standing = { x0 = -30, x1 = -15, z0 = 0, z1 = 200 } }
    lu.assertTrue(length(way("near", further)) < 320)
    lu.assertTrue(length(way("near")) > 400)
end

function TestLeave:testOnlyAheadIfItMayNotTurnBack()
    local points = way("near", { ahead = true })
    local far = -math.huge
    for _, p in ipairs(points) do far = math.max(far, p.z) end
    lu.assertTrue(far > 201)
    lu.assertTrue(length(points) > 350)
end

function TestLeave:testRoundWhatIsInTheWay()
    local lane = { { x = -5, z = 0 }, { x = 5.5, z = 0 }, { x = 5.5, z = 215 }, { x = -5, z = 215 } }
    local points = way("far", { around = { lane } })
    lu.assertNotNil(points)
    local O = Obstacles.new({ lane })
    for _, p in ipairs(points) do lu.assertTrue(O:clearance({ { x = p.x, z = p.z, yaw = 0, front = 1, rear = 1, width = 2 } }) > 0) end
end

function TestLeave:testNoWayWhereThereIsNone()
    lu.assertNil(way("far", { around = { { { x = -80, z = 205 }, { x = 40, z = 205 }, { x = 40, z = 210 }, { x = -80, z = 210 } } } }))
end
