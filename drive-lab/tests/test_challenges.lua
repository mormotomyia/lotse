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

local names, dir = challengeFiles()
for _, name in ipairs(names) do
    TestChallenges["test_" .. name:gsub("%-", "_")] = function()
        local f = assert(io.open(dir .. "/" .. name .. ".json", "rb"))
        local challenge = Json.decode(f:read("*a"))
        f:close()
        assertPassed(name, judge(challenge))
    end
end
