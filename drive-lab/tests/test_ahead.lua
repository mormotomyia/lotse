--[[
Others on a vehicle's way that are not of the crew (features/crew_in_game.feature): work.Ahead.
]]
local lu = require("luaunit")
local Ahead = require("work.Ahead")
local Course = require("drive.Course")
local Driver = require("drive.Driver")
local Vehicles = require("sim.Vehicles")

TestAhead = {}

local function driver(sections)
    local v = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local d = Driver.new(v, Course.new(sections))
    d:update(0.05, { pose = v:pose(), trailer = v:trailerPose() })
    return d, v
end
local function straight() return driver({ { points = { { x = 0, z = 0 }, { x = 0, z = 100 } } } }) end
local function box(x, z, yaw) return { x = x, z = z, yaw = yaw, front = 2, rear = 3, width = 2 } end

function TestAhead:testOneOnItsWay()
    local d, v = straight()
    local gap, who = Ahead.gap(d, v, 4.3, 1.8, { box(50, 50, 0), box(1, 30, 0) }, 60)
    lu.assertAlmostEquals(gap, 30 - 3 - 4.3, 1)
    lu.assertEquals(who.z, 30)
    -- across its way: its side is nearer than its end
    gap = Ahead.gap(d, v, 4.3, 1.8, { box(0, 30, math.pi / 2) }, 60)
    lu.assertAlmostEquals(gap, 30 - 1 - 4.3, 1)
    -- only a corner of it in the corridor: 2.5 m to the side, turned by 45 degrees
    lu.assertNotNil(Ahead.gap(d, v, 4.3, 1.8, { box(3.4, 30, math.pi / 4) }, 60))
end

function TestAhead:testWhoIsNotOnIt()
    local d, v = straight()
    for name, b in pairs({ beside = box(3.5, 20, 0), behind = box(0, -20, 0), far = box(0, 90, 0), ["next to it already"] = box(3.2, 1, 0) }) do
        lu.assertNil(Ahead.gap(d, v, 4.3, 1.8, { b }, 60), name)
    end
end

function TestAhead:testRoundABend()
    local points = {}
    for a = 0, 90, 3 do points[#points + 1] = { x = 20 - 20 * math.cos(math.rad(a)), z = 20 * math.sin(math.rad(a)) } end
    points[#points + 1] = { x = 60, z = 20 }
    local d, v = driver({ { points = points } })
    lu.assertNil(Ahead.gap(d, v, 4.3, 1.8, { box(0, 40, 0) }, 60))            -- straight on, where it does not go
    lu.assertAlmostEquals(Ahead.gap(d, v, 4.3, 1.8, { box(45, 20, math.pi / 2) }, 60), 31.4 + 22 - 4.3, 1)
end

function TestAhead:testJustPastTheEndOfItsWay()
    local d, v = driver({ { points = { { x = 0, z = 0 }, { x = 0, z = 20 } } } })
    lu.assertAlmostEquals(Ahead.gap(d, v, 4.3, 1.8, { box(0, 27, 0) }, 60), 24 - 4.3, 1)
    lu.assertNil(Ahead.gap(d, v, 4.3, 1.8, { box(0, 34, 0) }, 60))
end
