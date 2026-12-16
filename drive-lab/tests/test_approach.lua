--[[
A way to where a vehicle's work begins (features/crew_in_game.feature): work.Approach.
]]
local lu = require("luaunit")
local Approach = require("work.Approach")
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Obstacles = require("world.Obstacles")
local Thinking = require("team.Thinking")
local Vehicles = require("sim.Vehicles")

TestApproach = {}

local function box(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
--- 45 m x 60 m of crop, 26.5 m of headland and strip round it
local FIELD = { box(-41.25, 3.75, 0, 60), box(-73.75, -67.75, -32.5, 92.5), box(30.25, 36.25, -32.5, 92.5), box(-67.75, 30.25, -32.5, -26.5), box(-67.75, 30.25, 86.5, 92.5) }
local MAKE = { chopper = function(p) return Vehicles.chopper(p, { headerWidth = 7.5 }) end,
               rig = function(p) return Vehicles.rig(p, { tractor = "fendt1050", trailer = "cargos750" }) end }
local GOAL = { chopper = { x = 0, z = -4.5, yaw = 0 }, rig = { x = 7.4, z = -8, yaw = 0 } }

--- from a pose to the place, worked out in a job, then driven -> units it took
local function there(kind, x, z, degrees)
    local make, goal = MAKE[kind], GOAL[kind]
    local v = make({ x = x, z = z, yaw = math.rad(degrees) })
    local name = string.format("%s from %.0f, %.0f, %.0f", kind, x, z, degrees)
    local thinking = Thinking.new({ perSecond = 1e9, most = 1e9 })
    local job = thinking:start(function() return Approach.find(v, make, goal, FIELD, 0.4) end)
    thinking:run(1)
    local way = job.result[1]
    lu.assertNotNil(way, name .. ": " .. tostring(job.result[2]))
    local ground = Obstacles.new(FIELD)
    local d, t = Driver.new(v, Course.new(way.sections), { reverseSpeed = 1.5 }), 0
    while not d:isFinished() and t < 300 do
        v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v.trailerPose and v:trailerPose() }))
        t = t + 0.05
        lu.assertTrue(ground:boxesClear(v:outline(), 0.01), name .. ": it touches something")
    end
    lu.assertTrue((v.x - goal.x) ^ 2 + (v.z - goal.z) ^ 2 < 0.36, name .. string.format(": it ends at %.1f %.1f", v.x, v.z))
    lu.assertAlmostEquals(v.yaw, goal.yaw, 0.1, name)
    return job.units
end

--- from anywhere near it on the headland
function TestApproach:testTheChopper()
    for _, s in ipairs({ { 10, -14, 0 }, { 15, -12, 180 }, { -10, -13, 90 }, { -20, -13, -90 }, { 17, 20, 180 }, { 17, 20, 0 }, { 12, -20, -90 }, { -8, -12, 180 } }) do
        lu.assertTrue(there("chopper", s[1], s[2], s[3]) < 5000)
    end
end

function TestApproach:testAnUnloader()
    for _, s in ipairs({ { 10, -14, 0 }, { -10, -13, 90 }, { 17, 20, 180 }, { 17, 20, 0 } }) do
        lu.assertTrue(there("rig", s[1], s[2], s[3]) < 200000)
    end
end

function TestApproach:testNoWay()
    local goal = { x = 0, z = 30, yaw = 0 }
    local way, why = Approach.find(MAKE.chopper({ x = 10, z = -14, yaw = 0 }), MAKE.chopper, goal, FIELD, 0.4)
    lu.assertNil(way)
    lu.assertEquals(type(why), "string")
end

--- open ground along a side of a field, a track off it at right angles (work.Around: a gate by the road): a rig on the open
--- ground backs into the track and comes to its place there facing the field, as a driver does it. Only when it is asked to:
--- elsewhere nobody backs a trailer round a bend
function TestApproach:testARigBacksIntoATrack()
    -- (the band z -20 .. 0, the track x -10 .. 10 off it to z 40)
    local list = { box(-86, 86, -26, -20), box(-86, -80, -20, 0), box(80, 86, -20, 0), box(-86, -10, 0, 6), box(10, 86, 0, 6),
                   box(-16, -10, 6, 46), box(10, 16, 6, 46), box(-16, 16, 40, 46) }
    local goal = { x = 0, z = 18, yaw = math.pi }
    for _, from in ipairs({ { 30, -10, -90 }, { -30, -10, 90 } }) do
        local v = MAKE.rig({ x = from[1], z = from[2], yaw = math.rad(from[3]) })
        local name = string.format("from %.0f, %.0f, %.0f", from[1], from[2], from[3])
        lu.assertNil(Approach.find(v, MAKE.rig, goal, list, 0.4, { quick = true }), name)
        local way, why = Approach.find(v, MAKE.rig, goal, list, 0.4, { quick = true, backIn = true })
        lu.assertNotNil(way, name .. ": " .. tostring(why))
        local ground = Obstacles.new(list)
        local d, t = Driver.new(v, Course.new(way.sections), { reverseSpeed = 1.5 }), 0
        while not d:isFinished() and t < 300 do
            v:step(0.05, d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() }))
            t = t + 0.05
            lu.assertTrue(ground:boxesClear(v:outline(), 0.01), name .. ": it touches something")
        end
        lu.assertTrue((v.x - goal.x) ^ 2 + (v.z - goal.z) ^ 2 < 0.36, name .. string.format(": it ends at %.1f %.1f", v.x, v.z))
        lu.assertAlmostEquals(math.cos(v.yaw - goal.yaw), 1, 0.005, name)
    end
end
