-- drive-lab: writes the planned challenges of stage 1 of the user's scenario catalogue (challenges/s1-6..s1-8).
-- luajit drive-lab/tools/make_planned.lua [name ...]   (no name: all of them; a rig challenge's base, e.g. s1-6-slalom:
-- it with every rig)
-- A rig challenge is written once per rig of RIGS: the lab's placeholder rig ("s1-6-slalom-rig") and the user's real
-- tractors and trailers ("s1-6-slalom-fendt1050-cargos750"), with the challenge's "tractor" and "trailer".
-- Each is planned with the current planner (plan.Planner) so that the web page shows the plan on load ("planned" and
-- "sections"); tests/test_challenges.lua plans it again and drives it. The planned way is driven here too and the
-- numbers printed. If the planner finds no way, the challenge is still written, with the plan saved before (if any).
local script = (arg and arg[0] or "drive-lab/tools/make_planned.lua"):gsub("\\", "/")
local toolsDir = script:match("^(.*)/[^/]*$") or "."
local labDir = toolsDir:gsub("/?tools$", "")
if labDir == "" then labDir = "." end
package.path = labDir .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local Planner = require("plan.Planner")
local Lab = require("Lab")

local function rect(x0, z0, x1, z1)
    return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } }
end

local function limits()
    return { endPosition = 0.3, endHeading = 3, lateral = 0.5, trailerLateral = 0.5, maxTime = 300 }
end

-- a road along x (z > -6) and a bay 5 m wide off it to -z, closed by a back wall at z = -32
local function bay()
    return { rect(-25, -32, -2.5, -6), rect(2.5, -32, 25, -6), rect(-2.5, -34, 2.5, -32) }
end

local CHALLENGES = {
    {
        base = "s1-6-slalom",
        vehicle = "rig",
        startPose = { x = 0, z = 0, yaw = 0 },
        goal = { x = 0, z = 150, yaw = 0 },
        obstacles = { rect(-0.5, 29.5, 0.5, 30.5), rect(-0.5, 59.5, 0.5, 60.5), rect(-0.5, 89.5, 0.5, 90.5),
                      rect(-0.5, 119.5, 0.5, 120.5) },
        waypoints = { { x = 6, z = 30 }, { x = -6, z = 60 }, { x = 6, z = 90 }, { x = -6, z = 120 } },
        gap = 1,
        description = "Slalom: the %s weaves round four posts 30 m apart, passing them on alternate sides.",
    },
    {
        base = "s1-7-reverse-park",
        vehicle = "rig",
        startPose = { x = -40, z = 0, yaw = math.pi / 2 },
        goal = { x = 0, z = -10, yaw = 0 },
        obstacles = bay(),
        waypoints = {},
        gap = 0.5,
        description = "Reverse parking: the %s comes along the road and backs its trailer into a bay 5 m wide; "
            .. "the tractor ends facing out of the bay.",
    },
    {
        name = "s1-8-reverse-park-chopper",
        vehicle = "chopper",
        startPose = { x = -40, z = 0, yaw = math.pi / 2 },
        goal = { x = 0, z = -4, yaw = 0 },
        obstacles = bay(),
        waypoints = {},
        gap = 0.5,
        description = "Reverse parking: the chopper comes along the road and backs its body into a bay 5 m wide; "
            .. "its 7.5 m wide header stays out on the road.",
    },
}

-- the rigs each rig challenge (`base`) is made with, named base .. "-" .. key: the lab's placeholder rig (the files
-- "...-rig", as they were) and the user's real rigs (decided by the user 2026-12-08: he drives the Cargos 750 and
-- looks at the 760, behind a Fendt 1050 or a Claas Axion 960)
local RIGS = {
    { key = "rig", label = "rig" },
    { key = "fendt1050-cargos750", tractor = "fendt1050", trailer = "cargos750",
      label = "rig (Fendt 1050 Vario + Claas Cargos 750)" },
    { key = "fendt1050-cargos760", tractor = "fendt1050", trailer = "cargos760",
      label = "rig (Fendt 1050 Vario + Claas Cargos 760)" },
    { key = "axion960-cargos760", tractor = "axion960", trailer = "cargos760",
      label = "rig (Claas Axion 960 + Claas Cargos 760)" },
}

--- every challenge to write: a rig challenge once per rig
local function specs()
    local out = {}
    for _, c in ipairs(CHALLENGES) do
        local rigs = c.base and RIGS or { {} }
        for _, rig in ipairs(rigs) do
            local s = {}
            for k, v in pairs(c) do s[k] = v end
            if c.base then
                s.name = c.base .. "-" .. rig.key
                s.tractor, s.trailer = rig.tractor, rig.trailer
                s.description = string.format(c.description, rig.label)
            end
            table.insert(out, s)
        end
    end
    return out
end

local function readOld(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local ok, c = pcall(Json.decode, f:read("*a"))
    f:close()
    return ok and c or nil
end

local function summary(sections)
    local fwd, bwd = 0, 0
    for _, s in ipairs(sections) do
        if s.reverse then bwd = bwd + 1 else fwd = fwd + 1 end
    end
    return fwd, bwd
end

local wanted = {}
for _, a in ipairs(arg) do wanted[a] = true end

for _, spec in ipairs(specs()) do
    if next(wanted) == nil or wanted[spec.name] or (spec.base and wanted[spec.base]) then
        local path = labDir .. "/challenges/" .. spec.name .. ".json"
        local t0 = os.clock()
        local plan = Planner.plan({ vehicle = spec.vehicle, tractor = spec.tractor, trailer = spec.trailer,
                                    start = spec.startPose, goal = spec.goal,
                                    waypoints = spec.waypoints, obstacles = spec.obstacles, gap = spec.gap })
        local seconds = os.clock() - t0
        local planned = plan.sections
        if planned then
            local fwd, bwd = summary(planned)
            print(string.format("%s: planned %.1f m, %d sections (%d forwards, %d backwards), %d expansions, %.1f s",
                spec.name, plan.length or -1, #planned, fwd, bwd, plan.expansions or -1, seconds))
        else
            print(string.format("%s: NO WAY after %.1f s: %s", spec.name, seconds, tostring(plan.reason)))
            local old = readOld(path)
            planned = old and old.planned
            if planned then print("  keeping the plan saved before") end
        end
        local c = {
            vehicle = spec.vehicle, tractor = spec.tractor, trailer = spec.trailer,
            drawn = {}, sections = planned or {}, planned = planned,
            startPose = spec.startPose, start = spec.startPose, goal = spec.goal,
            obstacles = spec.obstacles, waypoints = spec.waypoints, gap = spec.gap,
            limits = limits(), description = spec.description,
        }
        local f = assert(io.open(path, "wb"))
        f:write(Json.encode(c), "\n")
        f:close()
        if planned then
            local r = Lab.run({ vehicle = c.vehicle, tractor = c.tractor, trailer = c.trailer, sections = planned,
                                start = c.startPose, goal = c.goal,
                                obstacles = c.obstacles, limits = c.limits })
            local worst = 0
            for _, m in ipairs(r.metrics.sections) do worst = math.max(worst, m.worstLateral) end
            local g = r.metrics.goal
            print(string.format("  driven: %s; goal %.2f m, heading %.1f deg, trailer %.1f deg; clearance %.2f m; "
                .. "worst lateral %.2f m; articulation %.1f deg; time %.1f s", r.passed and "PASSED" or "FAILED",
                g.position, g.heading, g.trailerHeading, r.metrics.minClearance or -1, worst,
                r.metrics.worstArticulation, r.metrics.time or -1))
            if not r.passed then print("  " .. table.concat(r.failures, "; ")) end
        end
    end
end
