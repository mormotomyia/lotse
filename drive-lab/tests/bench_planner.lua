--[[
Planning a way in time slices (plan.Planner; tests/test_planner.lua TestPlannerSlices): the two hard cases, an unloader
with the user's Cargos 760 turning at the end of a row on a 22.5 m headland (team.Rows asks for it: the first turn of
the field in tests/test_row_end.lua), the one with the Axion and its joint limit of 45 degrees the hardest.
A frame gives the plan SLICE units; what counts is the longest such slice (garbage collector included). The user's
budget: 5 ms per frame for the whole mod at most, planning about 1 ms.
The game's Lua has no compiler of LuaJIT's kind: the same with it off is nearer to what the game will take.
]]
local Lab = require("Lab")
local Planner = require("plan.Planner")
local Rows = require("team.Rows")
local Vehicles = require("sim.Vehicles")

local SLICE = 600           -- units a frame gives it (traffic.Fleet's budget for its plans)

--- what team.Rows asks the planner for at the first turn of the field
local function firstTurn(tractor)
    local field = { rows = 2, length = 120, width = 7.5, headland = 22.5, strip = 4, litresPerSquareMetre = 10 }
    local at0 = { x = 0, z = 0, yaw = 0 }
    local plan, request = Planner.plan, nil
    Planner.plan = function(t)
        request = t
        return { reason = "only asked" }
    end
    Rows.plan(field, Vehicles.chopper(at0, { headerWidth = 7.5 }),
            Vehicles.rig(at0, { tractor = tractor, trailer = "cargos760" }), { fill = 0 })
    Planner.plan = plan
    return request
end

local function ms(from) return (Lab.clock() - from) * 1000 end

--- the worst of the slices' times, each the least of all runs: a slice does the same work in every run, and whatever
--- the machine does besides can only make it longer
local function slowest(least)
    local most = 0
    for _, v in ipairs(least) do most = math.max(most, v) end
    return most
end
local function keep(least, i, v)
    least[i] = math.min(least[i] or math.huge, v)
end

local function measure(request, runs)
    local s = { whole = math.huge, sliced = math.huge }
    local slices, pieces = {}, {}
    for _ = 1, runs do
        collectgarbage("collect")
        local t0 = Lab.clock()
        local whole = Planner.plan(request)
        s.whole = math.min(s.whole, ms(t0))
        assert(whole.sections, whole.reason)
        collectgarbage("collect")
        local job, n, sum = Planner.start(request), 0, 0
        repeat
            t0 = Lab.clock()
            local done = job:step(SLICE)
            local t = ms(t0)
            n, sum = n + 1, sum + t
            keep(slices, n, t)
        until done
        s.frames, s.units, s.sliced = n, job.units, math.min(s.sliced, sum)
        -- and the pieces it cannot be cut below: from one hand-over to the next
        collectgarbage("collect")
        n = 0
        t0 = Lab.clock()
        Planner.plan(request, function()
            n = n + 1
            keep(pieces, n, ms(t0))
            t0 = Lab.clock()
        end)
    end
    s.slice, s.piece = slowest(slices), slowest(pieces)
    -- what a slice makes (the garbage collector's work comes with it)
    collectgarbage("collect")
    collectgarbage("stop")
    local job, done = Planner.start(request), false
    s.kb, s.allKB = 0, 0
    while not done do
        local before = collectgarbage("count")
        done = job:step(SLICE)
        local made = collectgarbage("count") - before
        s.kb, s.allKB = math.max(s.kb, made), s.allKB + made
    end
    collectgarbage("restart")
    return s
end

--- worst: the most a slice may take (ms)
local function add(tractor, compiled, worst)
    Bench.add {
        name = "planner: " .. tractor .. " + cargos760, the turn at a row's end" .. (compiled and "" or ", not compiled"),
        from = "the user's budget per frame (2026-12-12)",
        warmup = 0,
        runs = 1,                       -- (each is several plans, see measure)
        setup = function() return firstTurn(tractor) end,
        run = function(request)
            if not compiled then
                jit.off()
                jit.flush()
            end
            local ok, s = pcall(measure, request, compiled and 8 or 3)
            jit.on()
            return assert(ok and s, s)
        end,
        budgets = {
            { what = "the worst slice of " .. SLICE .. " units", unit = "ms", value = function(s) return s.slice end, max = worst },
            { what = "the worst piece (hand-over to hand-over)", unit = "ms", value = function(s) return s.piece end },
            { what = "the whole plan in one go", unit = "ms", value = function(s) return s.whole end },
            { what = "... in slices", unit = "ms", value = function(s) return s.sliced end },
            { what = "... frames", value = function(s) return s.frames end },
            { what = "made in a slice at most", unit = "KB", value = function(s) return s.kb end },
            { what = "... by the whole plan", unit = "KB", value = function(s) return s.allKB end },
            { what = "a unit", unit = "us", value = function(s) return s.sliced * 1000 / s.units end },
        },
    }
end

for _, tractor in ipairs({ "fendt1050", "axion960" }) do
    add(tractor, true, 1.5)
    add(tractor, false)
end
