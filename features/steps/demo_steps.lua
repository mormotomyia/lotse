-- Step definitions for features/demo_run.feature: one LogisticsSim run of the demo (shared by all its scenarios,
-- the run takes about 15 s), every Then checks one measured rule on it. The sim only measures.
local lu = require("luaunit")

local runs = {}

local function demo(world)
    return assert(world.demo, "no demo run")
end

Steps:define("^the demo: a field of ([%d%.]+) m by ([%d%.]+) m, (%d+) choppers with (%d+) unloaders each$",
        function(world, w, h, nc, per)
            world.demoParams = { width = tonumber(w), height = tonumber(h), nChoppers = tonumber(nc),
                                 nUnloaders = tonumber(nc) * tonumber(per) }
        end)

Steps:define("^the demo has run for up to (%d+) minutes$", function(world, minutes)
    if LogisticsSim == nil then
        dofile(ROOT .. "/tests/sim/LogisticsSim.lua")
    end
    local p = world.demoParams
    local key = string.format("%dx%d/%d/%d/%s", p.width, p.height, p.nChoppers, p.nUnloaders, minutes)
    if runs[key] == nil then
        runs[key] = LogisticsSim.run({ width = p.width, height = p.height, nChoppers = p.nChoppers,
                                       nUnloaders = p.nUnloaders, maxTime = tonumber(minutes) * 60 })
    end
    world.demo = runs[key]
end)

Steps:define("^every chopper has finished its part of the field$", function(world)
    local r = demo(world)
    for v, c in ipairs(r.choppers) do
        lu.assertNotNil(c.finishedAt, string.format("H%d not finished: %.2f ha, waited %.0f s", v, (c.area or 0) / 1e4,
                c.waited or 0))
    end
    lu.assertTrue(r.harvested > 0.999, string.format("%.1f %% harvested", r.harvested * 100))
end)

Steps:define("^no chopper harvested more than ([%d%.]+) m without an unloader within reach of its pipe$", function(world, m)
    local v = demo(world).m.maxHandoverGap
    lu.assertTrue(v <= tonumber(m), string.format("%.1f m", v))
end)

Steps:define("^no unloader was in standing crop for more than ([%d%.]+) seconds$", function(world, s)
    local worst, who = 0, nil
    for id, t in pairs(demo(world).m.cropTime) do
        if t > worst then worst, who = t, id end
    end
    lu.assertTrue(worst <= tonumber(s), string.format("%s: %.1f s", tostring(who), worst))
end)

Steps:define("^on the field no two unloaders came closer than ([%d%.]+) m, except the two taking turns at one chopper$",
        function(world, m)
            local r = demo(world).m
            local at = r.minOnFieldAt
            lu.assertTrue(r.minOnField >= tonumber(m), string.format("%.1f m%s", r.minOnField,
                    at and string.format(" at %.0f s: %s (%s) / %s (%s)", at.t, at.a, at.sa, at.b, at.sb) or ""))
        end)

Steps:define("^on the road no two unloaders on the same lane came closer than ([%d%.]+) m$", function(world, m)
    local v = demo(world).m.minSameLane
    lu.assertTrue(v >= tonumber(m), string.format("%.1f m", v))
end)

Steps:define("^no unloader stood still on the road$", function(world)
    local r = demo(world).m
    local at = r.standOnRoadAt
    lu.assertTrue(r.maxStandOnRoad < 1, string.format("%.0f s%s", r.maxStandOnRoad,
            at and string.format(" (%s from %.0f s at %.0f, %.0f, %s)", at.id, at.t, at.x, at.z, tostring(at.state)) or ""))
end)

Steps:define("^no unloader drove against the direction of a lane$", function(world)
    local v = demo(world).m.wrongWay
    lu.assertTrue(v < 1, string.format("%.1f s", v))
end)

Steps:define("^no unloader drove beside the road, the field and the car park$", function(world)
    local r = demo(world).m
    lu.assertTrue(r.offRoad < 1, string.format("%.1f s", r.offRoad))
end)

Steps:define("^no unloader drove more than half way round the field in one go$", function(world)
    local r = demo(world).m
    lu.assertTrue(r.maxRound <= 180, string.format("%.0f degrees", r.maxRound))
end)

Steps:define("^every unloader that was not called waited only in its own bay$", function(world)
    local r = demo(world).m
    local at = r.waitingNotInBayAt
    lu.assertTrue(r.waitingNotInBay < 1, string.format("%.0f s%s", r.waitingNotInBay,
            at and string.format(" (%s from %.0f s)", at.id, at.t) or ""))
end)

Steps:define('^no vehicle said "nothing moves here" for more than ([%d%.]+) seconds in a row$', function(world, s)
    -- StuckWatch says it again every stuckTime s while the vehicle is still stuck: a row of them is one episode
    local again = StuckWatch.DEFAULTS.stuckTime + 0.5
    local open, worst = {}, { d = 0 }
    for _, e in ipairs(demo(world).events) do
        if e.kind == "stuck" and e.why and e.why:find("^nothing moves here") then
            local o = open[e.id]
            if o == nil or e.t - o.last > again then
                o = { first = e.t, last = e.t, why = e.why }
                open[e.id] = o
            end
            o.last = e.t
            if o.last - o.first > worst.d then
                worst = { d = o.last - o.first, id = e.id, t = o.first, why = e.why }
            end
        end
    end
    lu.assertTrue(worst.d <= tonumber(s), string.format("%s stuck %.0f s from %.0f s (%s)", tostring(worst.id),
            worst.d, worst.t or 0, tostring(worst.why)))
end)
