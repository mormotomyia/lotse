-- Step definitions for chopper_corner.feature: one chopper drives its headland ring, closed loop
--   FieldCourse -> HarvesterDriver (mod code, all decisions) -> commands -> SimVehicle (physics)
-- Simulated here: only the vehicle and the field (what is cut: FieldSim's model, 1 m cells within
-- +-workingWidth/2 beside the chopper's reference point while it is working and moving).
local lu = require("luaunit")
for _, f in ipairs({ "course/CourseGeometry", "course/HeadlandPlan", "course/CourseCoverage", "course/ConflictChecker",
                     "course/FieldCourse", "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/PathFollower",
                     "drive/HarvesterDriver" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Vehicle.lua")

-- the chopper of the field simulations (tests/sim/FieldSim.lua)
local WORKING_WIDTH, TURNING_RADIUS = 7.5, 3.5
local DRIVER = { turningRadius = TURNING_RADIUS, turnRadiusMargin = 1.0, workingSpeed = 12 / 3.6,
                 turnSpeed = 10 / 3.6, maxLateralAcceleration = 2.5 }
local DT, MAX_TIME = 0.05, 600
local AROUND = 10       -- m: "around the corner" = from 10 m before it to 10 m along the next side

local function cellKey(ix, iz)
    return ix * 100000 + iz
end

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return d
end

local function boundaryOf(field)
    local W, H = field.width, field.height
    if field.bend == nil then
        return { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = 0, z = H } }
    end
    -- the top edge bends by `bend` degrees in its middle
    return { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = W / 2, z = H },
             { x = 0, z = H - W / 2 * math.tan(math.rad(field.bend)) } }
end

--- drive the course from its start until `until(state, sample, record)` says stop
local function simulate(field, course, stop)
    local boundary = boundaryOf(field)
    local function outside(x, z)
        if CourseGeometry.isInside(boundary, x, z) then
            return 0
        end
        return CourseGeometry.nearestOnPolygon(boundary, x, z).dist
    end
    local driver = HarvesterDriver.new(course, DRIVER)
    local a, b = course.waypoints[1], course.waypoints[2]
    local v = SimVehicle.new({ x = a.x, z = a.z, yaw = math.atan2(b.x - a.x, b.z - a.z), wheelbase = 3.5,
                               maxSteeringAngle = math.atan(3.5 / TURNING_RADIUS), maxSpeed = 6 })
    local rec = { driver = driver, cut = {}, samples = {}, maxOutside = 0, outside = outside }
    local half = WORKING_WIDTH / 2
    for _ = 1, MAX_TIME / DT do
        local pose = v:getPose()
        local cmd = driver:update(DT, pose)
        local state = driver:getState()
        if state.isWorking and pose.speed > 0.5 then
            for off = -half + 0.25, half - 0.25, 0.5 do
                local cx, cz = pose.x + pose.dirZ * off, pose.z - pose.dirX * off
                if outside(cx, cz) == 0 then
                    rec.cut[cellKey(math.floor(cx), math.floor(cz))] = true
                end
            end
        end
        rec.maxOutside = math.max(rec.maxOutside, outside(pose.x, pose.z))
        local sample = { x = pose.x, z = pose.z, yaw = pose.yaw, speed = v.speed, cmd = cmd,
                         s = driver:getProgress(), isTurning = state.isTurning, isReversing = state.isReversing }
        table.insert(rec.samples, sample)
        if stop(state, sample, rec) or cmd.finished then
            break
        end
        v:step(DT, cmd)
    end
    return rec
end

--- the first headland turn of the path whose heading change is about `deg` degrees (any if nil)
local function findCorner(path, deg)
    for _, turn in ipairs(path.turns) do
        local change = math.deg(math.abs(angleDiff(turn.endPose.yaw, turn.startPose.yaw)))
        if turn.kind == "corner" and (deg == nil or math.abs(change - deg) < 1) then
            return turn, change
        end
    end
end

--- drive around a corner: from the course start until AROUND m along the next side after the manoeuvre.
--- Keeps the samples from AROUND m before the corner on (record.window).
local function driveAround(field, course, deg)
    local turn, change
    local rec = simulate(field, course, function(_, sample, r)
        if turn == nil then
            turn, change = findCorner(r.driver:getPath(), deg)
            assert(turn, "no such corner in the course")
            r.turn, r.change = turn, change
        end
        local v = turn.startPose
        local outX, outZ = math.sin(turn.endPose.yaw), math.cos(turn.endPose.yaw)
        local along = (sample.x - v.x) * outX + (sample.z - v.z) * outZ
        return sample.s > turn.endS and not sample.isTurning and along >= AROUND
    end)
    rec.window = {}
    local before = rec.turn.startS - AROUND
    local inWindow = false
    for _, s in ipairs(rec.samples) do
        inWindow = inWindow or s.s >= before
        if inWindow then
            table.insert(rec.window, s)
        end
    end
    return rec
end

--- driving directions in order while moving, e.g. "FRF"
local function legs(samples)
    local word = ""
    for _, s in ipairs(samples) do
        if math.abs(s.speed) > 0.01 then
            local leg = s.speed > 0 and "F" or "R"
            if word:sub(-1) ~= leg then
                word = word .. leg
            end
        end
    end
    return word
end

local runs = {}
local function cornerRun(world)
    local f = world.field
    local key = string.format("%gx%g/%s/%s", f.width, f.height, tostring(f.bend), tostring(world.cornerAngle))
    if runs[key] == nil then
        local options = nil
        if f.bend then
            -- the course marks even the gentle bend as a corner turn: the driver itself decides how to drive it
            options = { maxCrossTrackError = 0.05 }
        end
        local courses, err = FieldCourse.generate({ boundary = boundaryOf(f), workingWidth = WORKING_WIDTH,
                                                    headerWidth = WORKING_WIDTH, nVehicles = 1, nHeadlands = 1,
                                                    turningRadius = TURNING_RADIUS, options = options })
        assert(courses, err)
        -- the corners of the headland round: the chopper starts on its round, the way in from the field edge
        -- (section "entry") is not part of these scenarios
        local course, wps = courses[1], {}
        for _, wp in ipairs(course.waypoints) do
            if wp.section ~= "entry" or #wps > 0 then
                table.insert(wps, wp)
            end
        end
        course.waypoints = wps
        runs[key] = driveAround(f, course, world.cornerAngle)
    end
    world.run = runs[key]
    return runs[key]
end

Steps:define("^a rectangular field of ([%d%.]+) m by ([%d%.]+) m$", function(world, w, h)
    world.field = { width = tonumber(w), height = tonumber(h) }
end)
Steps:define("^the chopper harvests the outermost headland$", function(world)
    world.field.headland = 1
end)
Steps:define("^the chopper reaches a ([%d%.]+) degree corner$", function(world, deg)
    world.cornerAngle = tonumber(deg)
    local run = cornerRun(world)
    lu.assertAlmostEquals(run.change, tonumber(deg), 1)
end)
Steps:define("^the chopper has driven around the first corner$", function(world)
    world.cornerAngle = nil
    cornerRun(world)
end)
Steps:define("^the headland bends by ([%d%.]+) degrees$", function(world, deg)
    world.field.bend = tonumber(deg)
end)
Steps:define("^the chopper drives through the bend$", function(world)
    world.cornerAngle = world.field.bend
    cornerRun(world)
end)

Steps:define("^it drives forwards past the corner, reverses once and then drives forwards into the next side$",
        function(world)
    local run, turn = world.run, world.run.turn
    lu.assertEquals(legs(run.window), "FRF")
    -- past the corner: up to where the header has cut the corner of the swath
    local v, inX, inZ = turn.startPose, math.sin(turn.startPose.yaw), math.cos(turn.startPose.yaw)
    local past = -math.huge
    for _, s in ipairs(run.window) do
        past = math.max(past, (s.x - v.x) * inX + (s.z - v.z) * inZ)
    end
    local needed = WORKING_WIDTH / 2 * math.tan(math.rad(run.change) / 2)
    lu.assertTrue(past >= needed - 0.5, string.format("only %.2f m past the corner", past))
    -- and then on the next side's line, facing along it
    local last = run.window[#run.window]
    local outYaw = turn.endPose.yaw
    local lateral = (last.x - v.x) * math.cos(outYaw) - (last.z - v.z) * math.sin(outYaw)
    lu.assertTrue(math.abs(lateral) < 0.5, string.format("%.2f m beside the next side", lateral))
    lu.assertTrue(math.abs(angleDiff(last.yaw, outYaw)) < math.rad(5))
end)
Steps:define("^its heading turns by no more than ([%d%.]+) degrees in total during the corner$", function(world, deg)
    local total, last = 0, nil
    for _, s in ipairs(world.run.window) do
        if last then
            total = total + math.abs(angleDiff(s.yaw, last))
        end
        last = s.yaw
    end
    lu.assertTrue(math.deg(total) <= tonumber(deg), string.format("heading turned by %.1f degrees", math.deg(total)))
end)
Steps:define("^at least ([%d%.]+) percent of the corner square of the headland is harvested$", function(world, pct)
    -- the square of the outermost headland at the corner: one working width each way, centred on the corner of
    -- the headland pass (its course corner)
    local run, turn = world.run, world.run.turn
    local v = turn.startPose
    local inX, inZ = math.sin(v.yaw), math.cos(v.yaw)
    local outX, outZ = math.sin(turn.endPose.yaw), math.cos(turn.endPose.yaw)
    local half = WORKING_WIDTH / 2
    local cells, cut = 0, 0
    for ix = math.floor(v.x - 2 * half), math.ceil(v.x + 2 * half) do
        for iz = math.floor(v.z - 2 * half), math.ceil(v.z + 2 * half) do
            local cx, cz = ix + 0.5 - v.x, iz + 0.5 - v.z
            if math.abs(cx * inX + cz * inZ) < half and math.abs(cx * outX + cz * outZ) < half
                    and run.outside(ix + 0.5, iz + 0.5) == 0 then
                cells = cells + 1
                if run.cut[cellKey(ix, iz)] then
                    cut = cut + 1
                end
            end
        end
    end
    lu.assertTrue(cells > 40, "corner square has only " .. cells .. " cells")
    lu.assertTrue(cut / cells * 100 >= tonumber(pct), string.format("%.1f %% of the corner square harvested (%d of %d)",
            cut / cells * 100, cut, cells))
end)
Steps:define("^it reversed at no more than ([%d%.]+) km/h$", function(world, kmh)
    local max = 0
    for _, s in ipairs(world.run.samples) do
        if s.speed < 0 then
            max = math.max(max, -s.speed)
        end
    end
    lu.assertTrue(max > 0, "it did not reverse")
    lu.assertTrue(max * 3.6 <= tonumber(kmh) + 1e-6, string.format("reversed at %.1f km/h", max * 3.6))
end)
Steps:define("^it was never more than ([%d%.]+) m outside the field$", function(world, m)
    lu.assertTrue(world.run.maxOutside <= tonumber(m), string.format("%.2f m outside the field", world.run.maxOutside))
end)
Steps:define("^it does not reverse$", function(world)
    local run = world.run
    lu.assertEquals(run.turn.kind, "corner")      -- the bend was a corner turn for the driver
    for _, s in ipairs(run.window) do
        lu.assertTrue(s.speed >= 0, "reversed in the bend")
        lu.assertTrue(s.cmd.moveForwards)
    end
    lu.assertEquals(legs(run.window), "F")
end)
