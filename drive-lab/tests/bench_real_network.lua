--[[
Many vehicles on the user's real AutoDrive network (lesson 4): the timing budgets. Moved from tests/test_real_network.lua
(2026-12-12); what they show functionally (the same routes, the same conflict boxes, everyone arrives, rule A, no
touching) stays there:
  - TestRealRoutes.testTheFastSearchIsFast (now testTheFastSearchFindsTheRoutesAcrossTheMap): the fast search faster
    than AutoDrive's own, across the map well within a frame (10 ms);
  - TestRealConflictBoxes.testTheFastBoxIsTheSameBoxAndFaster (now testTheFastBoxIsTheSameBox): 5 x faster;
  - TestRealScenarios.testTheFarmyardTenRigs: the mod's time per frame < 2 ms;
  - TestRealScenarios.testFiftyVehiclesOnTheWholeMap: per frame < 2 ms, the worst frame's planning < 5 ms.
Fixture: tests/data/savegame3_ad.xml, the snapshot of the user's savegame3 network.
]]
local Lab = require("Lab")
local AD = require("network.ADNetwork")
local Json = require("Json")

local SNAPSHOT = LAB .. "/tests/data/savegame3_ad.xml"
local SNAPSHOT_REL = "tests/data/savegame3_ad.xml"

local snapshot
local function real()
    snapshot = snapshot or AD.load(SNAPSHOT)
    return snapshot
end

local function marker(g, name)
    return assert(AD.markerByName(g, name), "no marker " .. name).id
end

local function scenario(name, maxTime)
    local f = assert(io.open(LAB .. "/challenges/" .. name .. ".json", "rb"))
    local c = Json.decode(f:read("*a"))
    f:close()
    c.network = SNAPSHOT_REL
    if maxTime then c.maxTime = maxTime end
    return c
end

Bench.add {
    name = "real network: the fast route search across the map",
    from = "test_real_network.lua TestRealRoutes.testTheFastSearchIsFast",
    warmup = 1,
    runs = 5,
    setup = function()
        local g = real()
        local pairs_ = { { "Feld9-real", "Feld 25" }, { "Feld 20", "Silo3" }, { "Feld 22", "Feld 7" },
                         { "GeräteLaden", "Geräte" }, { "14-innen", "Feld8" } }
        local ids = {}
        for i, p in ipairs(pairs_) do ids[i] = { marker(g, p[1]), marker(g, p[2]) } end
        return { g = g, ids = ids }
    end,
    run = function(ctx)
        local worstFast, worstSlow = 0, 0
        for _, p in ipairs(ctx.ids) do
            local c0 = Lab.clock()
            AD.findRoute(ctx.g, p[1], p[2])
            local c1 = Lab.clock()
            AD.route(ctx.g, p[1], p[2])
            local c2 = Lab.clock()
            worstFast, worstSlow = math.max(worstFast, c1 - c0), math.max(worstSlow, c2 - c1)
        end
        return { fast = worstFast * 1000, slow = worstSlow * 1000 }
    end,
    budgets = {
        { what = "worst pair, the fast search", unit = "ms", value = function(s) return s.fast end, max = 10 },
        { what = "worst pair, the fast search (budget: AutoDrive's)", unit = "ms", value = function(s) return s.fast end,
          max = function(best) return best.slow end },
        { what = "worst pair, AutoDrive's own (Dijkstra)", unit = "ms", value = function(s) return s.slow end },
    },
}

Bench.add {
    name = "real network: the fast conflict boxes",
    from = "test_real_network.lua TestRealConflictBoxes.testTheFastBoxIsTheSameBoxAndFaster",
    warmup = 1,
    runs = 3,
    setup = function() return AD.junctionAreas(real(), { mode = "area" }) end,
    run = function(areas)
        local tFast, tSlow = 0, 0
        for ai = 1, #areas, 5 do
            local area = areas[ai]
            local paths = area.paths
            for i = 1, #paths, 3 do
                for j = 1, #paths, 4 do
                    local p, q = paths[i], paths[j]
                    if p ~= q then
                        for _, D in ipairs({ 4.8, 5.3 }) do
                            local key = p.id * 4096 + q.id
                            area.boxes[key] = nil
                            local c0 = Lab.clock()
                            AD.conflictBoxFast(area, p, q, D)
                            local c1 = Lab.clock()
                            area.boxes[key] = nil
                            AD.conflictBox(area, p, q, D)
                            local c2 = Lab.clock()
                            tFast, tSlow = tFast + c1 - c0, tSlow + c2 - c1
                        end
                    end
                end
            end
        end
        return { fast = tFast * 1000, slow = tSlow * 1000 }
    end,
    budgets = {
        { what = "the fast boxes (budget: a fifth of the plain ones)", unit = "ms", value = function(s) return s.fast end,
          max = function(best) return best.slow / 5 end },
        { what = "the plain boxes", unit = "ms", value = function(s) return s.slow end },
    },
}

Bench.add {
    name = "real network: the farmyard, 10 rigs, 15 min",
    from = "test_real_network.lua TestRealScenarios.testTheFarmyardTenRigs",
    warmup = 0,
    runs = 1,
    run = function()
        local M = Lab.runMany(scenario("l4-2-hof-10"), { timing = true }).metrics.modTime
        return { perFrame = M.perFrame, worst = M.worst, over5 = M.over5ms }
    end,
    budgets = {
        { what = "the mod's time per frame", unit = "ms", value = function(s) return s.perFrame end, max = 2 },
        { what = "the worst frame", unit = "ms", value = function(s) return s.worst end },
        { what = "frames over 5 ms", value = function(s) return s.over5 end },
    },
}

Bench.add {
    name = "real network: 50 vehicles on the whole map, 20 min",
    from = "test_real_network.lua TestRealScenarios.testFiftyVehiclesOnTheWholeMap",
    warmup = 0,
    runs = 1,
    run = function()
        local r = Lab.runMany(scenario("l4-1-echtes-netz-50"), { timing = true })
        local M = r.metrics.modTime
        local longest = 0
        for _, st in ipairs(r.longStands or {}) do longest = math.max(longest, st.duration) end
        return { perFrame = M.perFrame, planningWorst = M.planningWorst, worst = M.worst, worstLater = M.worstLater,
                 over2 = M.over2ms, over5 = M.over5ms, longStands = #(r.longStands or {}), longest = longest }
    end,
    budgets = {
        { what = "the mod's time per frame", unit = "ms", value = function(s) return s.perFrame end, max = 2 },
        { what = "the worst frame's planning", unit = "ms", value = function(s) return s.planningWorst end, max = 5 },
        -- waiting, information only (the user 2026-12-12: 50 vehicles to one farm is no realistic load; a deadlock is
        -- tested in TestRealScenarios)
        { what = "stands of 120 s or more", value = function(s) return s.longStands end },
        { what = "the longest stand", unit = "s", value = function(s) return s.longest end },
        { what = "the worst frame (the first: LuaJIT compiles)", unit = "ms", value = function(s) return s.worst end },
        { what = "the worst frame after the first", unit = "ms", value = function(s) return s.worstLater end },
        { what = "frames over 2 ms", value = function(s) return s.over2 end },
        { what = "frames over 5 ms", value = function(s) return s.over5 end },
    },
}
