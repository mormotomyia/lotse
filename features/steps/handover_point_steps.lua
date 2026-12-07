-- Step definitions for features/handover_point.feature: one chopper (HarvestTeam, the mod's) on two rows of 300 m
-- (row 1 up +z at x = 0, its harvested side +x; row 2 back down at x = -7.5), the next unloader (UnloaderDriver,
-- the mod's, with its default approach) and a navigator that only records where it is asked to go.
--   world.hp = { team, driver, nav, z (chopper), handoverIn, goal }
local lu = require("luaunit")
for _, f in ipairs({ "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/HarvesterDriver",
                     "drive/PathFollower", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam", "harvest/NarrowPassages", "harvest/ParkingLot",
                     "harvest/ApproachStrategies", "harvest/UnloaderDriver" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Courses.lua")

local SPEED, ROW = 3, 300

local function pose(x, z, speed, dirX, dirZ)
    return { x = x, z = z, dirX = dirX or 0, dirZ = dirZ or 1, speed = speed or 0 }
end

local function recordingNav()
    local nav = { asked = {} }
    function nav:tripTo(from, goal)
        table.insert(self.asked, { from = from, goal = goal })
        local leg = { calls = 0 }
        function leg:update() self.calls = self.calls + 1; return { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true } end
        function leg:isFinished() return self.calls >= 2 end
        return { leg }
    end
    function nav:eta(from, goal)
        return math.sqrt((goal.x - from.x) ^ 2 + (goal.z - from.z) ^ 2) / 4
    end
    return nav
end

local function hp(world)
    world.hp = world.hp or {}
    return world.hp
end

Steps:define("^a chopper harvests rows of 300 m at 3 m/s, its pipe on the harvested side$", function(world)
    local w = hp(world)
    w.team = HarvestTeam.new(SimCourses.twoRows(ROW, 7.5, "right"), { driver = { workingSpeed = SPEED, turnSpeed = 2 } })
end)

Steps:define("^the unloader at its pipe is full in (%d+) seconds$", function(world, s)
    hp(world).handoverIn = tonumber(s)
end)

Steps:define("^the chopper is (%d+) m into its row$", function(world, m)
    local w = hp(world)
    for z = 0, tonumber(m), 0.5 do
        w.team:update(0.05, pose(0, z, SPEED), pose(7, z - 2, SPEED))
    end
    w.z = tonumber(m)
end)

local function context(w, p, role)
    return { pose = p, role = role, team = w.team, nav = w.nav, fill = 0, traffic = {}, handoverIn = w.handoverIn,
             activePose = pose(7, w.z - 2, SPEED), escortCommand = w.escort,
             waitingSpot = function() return nil end }
end

local function call(world)
    local w = hp(world)
    w.nav = recordingNav()
    w.driver = UnloaderDriver.new("B")
    w.escort = { localX = 0, localZ = 5, speed = 3, moveForwards = true, allowedToDrive = true }
    w.driver:update(context(w, pose(60, w.z, 0, -1, 0), "approaching"))
    w.goal = assert(w.driver.legs and w.driver.legs.goal, "it planned no way")
end

Steps:define("^the next unloader is called from 60 m beside the row$", call)

Steps:define("^it drives to a place beside the chopper's way, on the harvested side$", function(world)
    local g = hp(world).goal
    lu.assertTrue(g.meet == true, "a place to wait at")
    lu.assertTrue(g.x > 0, string.format("on the harvested side (+x): x %.1f", g.x))
end)

Steps:define("^the chopper gets there between (%d+) and (%d+) seconds from now$", function(world, a, b)
    local w = hp(world)
    local t = (w.goal.z - w.z) / SPEED
    lu.assertTrue(t >= tonumber(a) and t <= tonumber(b), string.format("in %.0f s", t))
end)

Steps:define("^it is ahead of the chopper, not behind it$", function(world)
    local w = hp(world)
    lu.assertTrue(w.goal.z > w.z, string.format("z %.1f, the chopper at %.1f", w.goal.z, w.z))
end)

Steps:define("^its place is at least (%d+) m beside the chopper's way$", function(world, m)
    local g = hp(world).goal
    lu.assertTrue(math.abs(g.x) >= tonumber(m) - 1e-6, string.format("%.1f m", math.abs(g.x)))
end)

Steps:define("^it drives to a place beside the chopper's next row, on the harvested side there$", function(world)
    local g = hp(world).goal
    lu.assertTrue(g.meet == true, "a place to wait at")
    lu.assertTrue(g.z < ROW - 10, string.format("on the next row: z %.1f", g.z))
    -- row 2 runs back along -z at x = -7.5; its harvested side is toward row 1 (+x)
    lu.assertTrue(g.x > -7.5 + 7, string.format("beside row 2 toward row 1: x %.1f", g.x))
end)

Steps:define("^the next unloader waits at its handover point$", function(world)
    call(world)
    local w = hp(world)
    local g = w.goal
    w.at = pose(g.x, g.z, 0, 0, 1)
    for _ = 1, 4 do
        w.driver:update(context(w, w.at, "approaching"))
    end
    lu.assertEquals(w.driver:getState(), "meeting", "it waits there")
end)

Steps:define("^the unloader at the pipe is full and the chopper comes level with the next one$", function(world)
    local w = hp(world)
    for z = w.z + 0.5, w.goal.z, 0.5 do
        w.team:update(0.05, pose(0, z, SPEED), nil)
    end
    w.z = w.goal.z
    w.cmd = w.driver:update(context(w, w.at, "active"))
end)

Steps:define("^the next one takes over at the pipe$", function(world)
    local w = hp(world)
    lu.assertEquals(w.driver:getState(), "escort")
    lu.assertIs(w.cmd, w.escort)
end)

Steps:define("^the unloader at the pipe is full and the chopper stops (%d+) m before the handover point$",
        function(world, m)
            local w = hp(world)
            local stopZ = w.goal.z - tonumber(m)
            for z = w.z + 0.5, stopZ, 0.5 do
                w.team:update(0.05, pose(0, z, SPEED), nil)
            end
            w.z = stopZ
            w.askedBefore = #w.nav.asked
            w.plannedAfter = nil
            for i = 1, 20 / 0.05 do
                w.team:update(0.05, pose(0, stopZ, 0), nil)
                w.driver:update(context(w, w.at, "active"))
                if #w.nav.asked > w.askedBefore and w.plannedAfter == nil then
                    w.plannedAfter = i * 0.05
                end
            end
        end)

Steps:define("^within (%d+) seconds the next one plans a way to the chopper$", function(world, s)
    local w = hp(world)
    lu.assertNotNil(w.plannedAfter, "it never planned a way")
    lu.assertTrue(w.plannedAfter <= tonumber(s), string.format("after %.1f s", w.plannedAfter))
end)
