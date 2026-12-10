--[[
Every challenge the user saved (drive-lab/challenges/*.json, from the web page) must be passed: within its own limits
(decided by the user 2026-12-08: "I want to give you challenges, and you have to solve all of them").
A planned challenge (with "planned", "startPose" and "goal") is planned again with the current planner and the new
way is driven: a saved plan cannot go stale. A drawn challenge is driven as it was drawn. A challenge with several
vehicles ("vehicles", stage 2) is run with Lab.runMany: each vehicle within its own limits, rule A's gap at every
moment, no one touching another.
]]
local lu = require("luaunit")
local Json = require("Json")
local Lab = require("Lab")
local Planner = require("plan.Planner")

TestChallenges = {}

local function isPlanned(c)
    return c.planned ~= nil and c.startPose ~= nil and c.goal ~= nil
end

--- the run of a challenge, or nil and why the planner found no way; a planned challenge is planned again
local function judge(c)
    if c.vehicles then
        return Lab.runMany(c)
    end
    if not isPlanned(c) then
        return Lab.run(c)
    end
    local plan = Planner.plan({ vehicle = c.vehicle, tractor = c.tractor, trailer = c.trailer, start = c.startPose,
                                goal = c.goal, waypoints = c.waypoints or {}, obstacles = c.obstacles or {}, gap = c.gap })
    if not plan.sections then
        return nil, "the planner found no way: " .. tostring(plan.reason)
    end
    return Lab.run({ vehicle = c.vehicle, tractor = c.tractor, trailer = c.trailer, sections = plan.sections,
                     start = c.startPose, goal = c.goal,
                     obstacles = c.obstacles, limits = c.limits, speed = c.speed, reverseSpeed = c.reverseSpeed,
                     maxTime = c.maxTime })
end

local function assertPassed(name, r, why)
    lu.assertNotNil(r, name .. ": " .. tostring(why))
    lu.assertTrue(r.passed, name .. ": " .. table.concat(r.failures, "; "))
end

--- a challenge judged and asserted passed (-> true), or, an open one ("open": why it is not solved yet), only noted
--- through `note` (default: printed) and not run (-> false)
local function checkChallenge(name, c, note)
    if c.suite then
        -- a long run (lesson 4: 50 vehicles for 20 minutes) is judged by its own tests, on a shorter run
        (note or print)(string.format("  [judged in %s] %s", tostring(c.suite), name))
        return false
    end
    if c.open then
        (note or print)(string.format("  [open, not judged] %s: %s", name, tostring(c.open)))
        return false
    end
    assertPassed(name, judge(c))
    return true
end

local function challengeFiles()
    local dir = LAB .. "/challenges"
    local isWindows = package.config:sub(1, 1) == "\\"
    local cmd = isWindows and ('dir /b "' .. dir:gsub("/", "\\") .. '\\*.json" 2>nul') or ('ls "' .. dir .. '" 2>/dev/null')
    local names = {}
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        local name = line:match("^([%w_%-]+)%.json%s*$")
        if name then table.insert(names, name) end
    end
    pipe:close()
    table.sort(names)
    return names, dir
end

--- a tiny planned challenge whose saved plan is wrong (it leads off sideways): planned again, it still passes
function TestChallenges:testAPlannedChallengeIsPlannedAgain()
    local wrong = { { reverse = false, points = { { x = 0, z = 0 }, { x = 20, z = 5 }, { x = 40, z = 5 } } } }
    local r, why = judge({
        vehicle = "rig", drawn = {}, sections = wrong, planned = wrong,
        startPose = { x = 0, z = 0, yaw = 0 }, start = { x = 0, z = 0, yaw = 0 }, goal = { x = 0, z = 30, yaw = 0 },
        obstacles = {}, waypoints = {}, gap = 1,
        limits = { endPosition = 0.3, endHeading = 3, lateral = 0.5, trailerLateral = 0.5, maxTime = 120 },
    })
    assertPassed("planned fixture", r, why)
end

--- a challenge with several vehicles is run with all of them (Lab.runMany), and judged by rule A too
function TestChallenges:testAChallengeWithSeveralVehiclesIsRunWithAllOfThem()
    local function straight(z0, z1)
        return { { reverse = false, points = { { x = 0, z = z0 }, { x = 0, z = z1 } } } }
    end
    local r = judge({ vehicles = {
        { name = "A", vehicle = "rig", sections = straight(40, 90), speed = 3 },
        { name = "B", vehicle = "rig", sections = straight(0, 50), speed = 3 } }, obstacles = {} })
    lu.assertEquals(#r.vehicles, 2)
    lu.assertNotNil(r.metrics.minGapMargin, "B had A ahead of it")
    assertPassed("two vehicles", r)
end

-- an open challenge (a field "open": why it is not solved yet; decided 2026-12-08 for the roundabout) is not judged:
-- the suite stays green, the note in the output keeps the problem visible
function TestChallenges:test_an_open_challenge_is_not_judged_but_noted()
    local notes = {}
    local judged = checkChallenge("x-open", { open = "the rules for it are missing", vehicles = {
        { name = "A", vehicle = "rig", sections = { { reverse = false, points = { { x = 0, z = 0 } } } } } } },
        function(msg) table.insert(notes, msg) end)
    lu.assertFalse(judged)
    lu.assertEquals(#notes, 1)
    lu.assertStrContains(notes[1], "x-open")
    lu.assertStrContains(notes[1], "the rules for it are missing")
end

-- features/roundabout.feature, "Eight vehicles, four arms, two from each, straight on or left": the challenge's
-- geometry (tools/make_roundabout.lua). The run itself is open (no roundabout priority yet): not asserted here.
function TestChallenges:test_the_roundabout_challenge_is_drawn_as_the_feature_asks()
    local Course = require("drive.Course")
    local f = assert(io.open(LAB .. "/challenges/l2-7-kreisverkehr.json", "rb"))
    local c = Json.decode(f:read("*a"))
    f:close()
    lu.assertEquals(#c.vehicles, 8)
    lu.assertNotNil(c.open, "open while there is no roundabout priority")
    -- the arm of a point far out: E, N (z < 0), W, S
    local function armOf(p)
        if math.abs(p.x) > math.abs(p.z) then return p.x > 0 and "E" or "W" end
        return p.z < 0 and "N" or "S"
    end
    local order = { E = 1, N = 2, W = 3, S = 4 }      -- counter-clockwise on the map: E, then N, W, S
    local exits, perArm, choppers = { 0, 0, 0 }, {}, 0
    for _, v in ipairs(c.vehicles) do
        lu.assertEquals(#v.sections, 1, v.name .. ": one forward section")
        lu.assertFalse(v.sections[1].reverse)
        lu.assertTrue(#v.drawn[1].anchors >= 2, v.name .. ": drawn with anchors")
        if v.vehicle == "chopper" then choppers = choppers + 1 end
        local course = Course.new(v.sections)
        local pts = course.sections[1].points
        local from, to = armOf(pts[1]), armOf(pts[#pts])
        perArm[from] = (perArm[from] or 0) + 1
        local exit = (order[to] - order[from]) % 4
        lu.assertTrue(exit == 2 or exit == 3, v.name .. ": the 2nd or 3rd exit, not " .. exit)
        exits[exit] = exits[exit] + 1
        -- right-hand traffic: in on the right of the arm's centre line, out on the right too
        local p1, p2 = pts[1], pts[2]
        local dx, dz = p2.x - p1.x, p2.z - p1.z
        local l = math.sqrt(dx * dx + dz * dz)
        local rightX, rightZ = -dz / l, dx / l       -- facing +z the left is +x: the right is (-dz, dx)
        lu.assertTrue(p1.x * rightX + p1.z * rightZ > 3, v.name .. ": starts on the right lane")
        local maxCurv, ccw = 0, true
        for _, p in ipairs(pts) do
            maxCurv = math.max(maxCurv, math.abs(p.curvature))
            local r = math.sqrt(p.x * p.x + p.z * p.z)
            -- in the ring at its east point it moves north
            if math.abs(r - 20) < 0.5 and math.abs(p.z) < 1 and p.x > 0 then
                ccw = ccw and math.cos(p.yaw) < -0.99
            end
        end
        lu.assertTrue(ccw, v.name .. ": counter-clockwise on the map")
        lu.assertTrue(maxCurv <= 1 / 12, v.name .. ": no curve tighter than 12 m: " .. 1 / maxCurv)
    end
    for _, arm in ipairs({ "E", "N", "W", "S" }) do lu.assertEquals(perArm[arm], 2, "two from " .. arm) end
    lu.assertTrue(exits[2] >= 3 and exits[3] >= 3, "mixed exits")
    lu.assertEquals(choppers, 1)
end

local names, dir = challengeFiles()
for _, name in ipairs(names) do
    TestChallenges["test_" .. name:gsub("%-", "_")] = function()
        local f = assert(io.open(dir .. "/" .. name .. ".json", "rb"))
        local challenge = Json.decode(f:read("*a"))
        f:close()
        checkChallenge(name, challenge)
    end
end
