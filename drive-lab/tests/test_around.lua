--[[
Round the field over the open ground round it, to a place by the gate (features/crew_in_game.feature): work.Around.
]]
local lu = require("luaunit")
local Around = require("work.Around")
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Obstacles = require("world.Obstacles")
local Thinking = require("team.Thinking")
local Vehicles = require("sim.Vehicles")

TestAround = {}

local function box(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
--- as tests/test_field_work.lua's field by the road with nothing cut: 120 m x 130 m of maize, 4 m of strip round it, 20 m of
--- open ground round that, the gate in the side at the top with 30 m of track beyond it
local EDGE, OPEN = { x0 = -120.25, x1 = 7.75, z0 = -4, z1 = 134 }, 20
local GATE = { x = -60.25, z = 134, yaw = 0, width = 20, road = 30 }
local MAIZE = box(-116.25, 3.75, 0, 130)
local MAKE = { chopper = function(p) return Vehicles.chopper(p, { headerWidth = 7.5 }) end,
               rig = function(p) return Vehicles.rig(p, { tractor = "fendt1050", trailer = "cargos750" }) end }
local GOAL = { chopper = { x = -56.25, z = 135.6, yaw = math.pi }, rig = { x = -60.25, z = 165, yaw = math.pi } }

--- from a pose round the field to its place (goal; nil: GOAL's), worked out in a job, then driven: it keeps clear of everything,
--- of the others too (polygons) -> the way. The track beyond the gate (gate; nil: GATE) is open as far as GOAL's is
local function round(kind, x, z, degrees, others, goal, gate)
    local make = MAKE[kind]
    goal = goal or GOAL[kind]
    local v = make({ x = x, z = z, yaw = math.rad(degrees) })
    local name = string.format("%s from %.0f, %.0f, %.0f", kind, x, z, degrees)
    local boxes = {}
    for _, b in ipairs(v:outline()) do boxes[#boxes + 1] = b end
    for _, b in ipairs(make(goal):outline()) do boxes[#boxes + 1] = b end
    if not gate then for _, b in ipairs(make(GOAL[kind]):outline()) do boxes[#boxes + 1] = b end end
    local ground = { MAIZE }
    for _, p in ipairs(others or {}) do ground[#ground + 1] = p end
    for _, p in ipairs(Around.walls(EDGE, OPEN, gate or GATE, boxes)) do ground[#ground + 1] = p end
    local thinking = Thinking.new({ perSecond = 1e9, most = 1e9 })
    local job = thinking:start(function() return Around.find(v, make, goal, { edge = EDGE, open = OPEN, ground = ground, gap = 0.4 }) end)
    thinking:run(1)
    local way = job.result[1]
    lu.assertNotNil(way, name .. ": " .. tostring(job.result[2]))
    local obstacles = Obstacles.new(ground)
    local d, t = Driver.new(v, Course.new(way.sections), { reverseSpeed = 1.5 }), 0
    while not d:isFinished() and t < 600 do
        v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v.trailerPose and v:trailerPose() }))
        t = t + 0.05
        lu.assertTrue(obstacles:boxesClear(v:outline(), 0.01), name .. string.format(": it touches something at %.1f %.1f", v.x, v.z))
    end
    lu.assertTrue((v.x - goal.x) ^ 2 + (v.z - goal.z) ^ 2 < 0.36, name .. string.format(": it ends at %.1f %.1f", v.x, v.z))
    lu.assertAlmostEquals(math.cos(v.yaw - goal.yaw), 1, 0.005, name)
    return way, job.units
end

function TestAround:testAcross()
    lu.assertTrue(Around.isAcross(EDGE, { x = -60, z = -14 }, GOAL.chopper))
    lu.assertTrue(Around.isAcross(EDGE, { x = -130, z = 60 }, GOAL.chopper))
    -- (beyond the same side, or on the field)
    lu.assertFalse(Around.isAcross(EDGE, { x = -20, z = 150 }, GOAL.chopper))
    lu.assertFalse(Around.isAcross(EDGE, { x = -60, z = 60 }, GOAL.chopper))
    lu.assertFalse(Around.isAcross(EDGE, { x = 20, z = 140 }, GOAL.chopper))
    lu.assertTrue(Around.isBeyond(EDGE, { x = 20, z = 140 }))
    lu.assertTrue(Around.isBeyond(EDGE, GOAL.chopper))
    lu.assertFalse(Around.isBeyond(EDGE, { x = -60, z = 60 }))
end

--- beyond the open ground there are other fields: only by the gate the track is open
function TestAround:testWalls()
    local walls = Around.walls(EDGE, OPEN, GATE, {})
    for _, p in ipairs({ { -60, -14 }, { 17, 60 }, { -130, 60 }, { -100, 144 }, { -60, 160 }, { 17, -14 } }) do
        lu.assertTrue(Obstacles.exactDistance(walls, p[1], p[2]) > 0.5, p[1] .. " " .. p[2])
    end
    for _, p in ipairs({ { -60, -26 }, { 30, 60 }, { -100, 157 }, { -47, 160 }, { -60, 167 } }) do
        lu.assertTrue(Obstacles.exactDistance(walls, p[1], p[2]) <= 0, p[1] .. " " .. p[2])
    end
end

--- from each side, the way it faces or the other one, near the corners too
function TestAround:testTheChopper()
    for _, s in ipairs({ { -60, -14, 90 }, { -60, -14, -90 }, { -10, -16, 90 }, { -110, -14, -90 }, { 17, 60, 0 }, { 17, 60, 180 },
                         { 18, 0, 0 }, { -130, 60, 0 }, { -130, 120, 180 }, { 15, -12, 45 } }) do
        local _, units = round("chopper", s[1], s[2], s[3])
        lu.assertTrue(units < 40000, "units " .. units)
    end
end

--- the one for the pipe to its place on the track beyond the gate, facing the field: it backs into the track
function TestAround:testAnUnloader()
    for _, s in ipairs({ { -60, -14, 90 }, { -130, 60, 0 }, { 17, 60, 0 }, { -100, -14, -90 } }) do
        local _, units = round("rig", s[1], s[2], s[3])
        lu.assertTrue(units < 40000, "units " .. units)
    end
end

--- the chopper's outline where it stands, as polygons
local function chopperAt(pose)
    local out = {}
    for _, b in ipairs(MAKE.chopper(pose):outline()) do
        local s, c, h = math.sin(b.yaw), math.cos(b.yaw), b.width / 2
        local p = {}
        for i, q in ipairs({ { b.front, h }, { b.front, -h }, { -b.rear, -h }, { -b.rear, h } }) do
            p[i] = { x = b.x + s * q[1] + c * q[2], z = b.z + c * q[1] - s * q[2] }
        end
        out[#out + 1] = p
    end
    return out
end

--- the chopper stands at its place by the gate already: the one for the pipe comes past it, backs into the track past a place
--- on its way and pulls forward to it (work.FieldWork: there it has room behind it)
function TestAround:testPastTheChopper()
    local chopper = chopperAt(GOAL.chopper)
    for _, s in ipairs({ { -130, 60, 0 }, { 17, 60, 0 }, { -60, -14, 90 } }) do
        round("rig", s[1], s[2], s[3], chopper, { x = -60.25, z = 152, yaw = math.pi })
    end
end

function TestAround:testNoWay()
    -- (too little open ground for the chopper's header)
    local v = MAKE.chopper({ x = -60, z = -6.5, yaw = math.pi / 2 })
    local ground = { MAIZE }
    for _, p in ipairs(Around.walls(EDGE, 5, GATE, v:outline())) do ground[#ground + 1] = p end
    local way, why = Around.find(v, MAKE.chopper, GOAL.chopper, { edge = EDGE, open = 5, ground = ground, gap = 0.4 })
    lu.assertNil(way)
    lu.assertEquals(why, "no way round the field over the open ground")
end

--- beyond the side its place is by already: along that side, not round the whole field
function TestAround:testBeyondTheSameSide()
    local function length(way)
        local m = 0
        for _, sec in ipairs(way.sections) do
            for i = 2, #sec.points do m = m + math.sqrt((sec.points[i].x - sec.points[i - 1].x) ^ 2 + (sec.points[i].z - sec.points[i - 1].z) ^ 2) end
        end
        return m
    end
    for _, s in ipairs({ { "chopper", 18, 144, -90 }, { "chopper", -110, 146, 90 }, { "rig", -105, 144, 90 }, { "rig", -15, 144, -90 } }) do
        local way = round(s[1], s[2], s[3], s[4])
        lu.assertTrue(length(way) < 200, string.format("%s from %d, %d: %.0f m", s[1], s[2], s[3], length(way)))
    end
end

--- the one for the pipe on the track beyond another gate on that side (where the chopper stood before the gate was chosen),
--- the chopper at its place by the gate: along the side to the gate's track, or no way, but not round the field the other way
function TestAround:testToAnotherGateOnTheSameSide()
    local gate = { x = -30.25, z = 134, yaw = 0, width = 20, road = 30 }
    local goal = { x = -30.25, z = 165, yaw = math.pi }
    local v = MAKE.rig({ x = -60.25, z = 172, yaw = math.pi })
    local ground = chopperAt({ x = -26.25, z = 135.6, yaw = math.pi })
    ground[#ground + 1] = MAIZE
    local boxes = {}
    for _, b in ipairs(v:outline()) do boxes[#boxes + 1] = b end
    for _, b in ipairs(MAKE.rig(goal):outline()) do boxes[#boxes + 1] = b end
    for _, p in ipairs(Around.walls(EDGE, OPEN, gate, boxes)) do ground[#ground + 1] = p end
    local way = Around.find(v, MAKE.rig, goal, { edge = EDGE, open = OPEN, ground = ground, gap = 0.4 })
    local most = -math.huge
    for _, sec in ipairs(way and way.sections or {}) do for _, p in ipairs(sec.points) do most = math.max(most, p.x) end end
    lu.assertTrue(most < 10, "it went round by x " .. most)
end
