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

Steps:define("^no vehicle stood for another one for more than ([%d%.]+) seconds in a row$", function(world, s)
    local r = demo(world).m
    local at = r.trafficWaitAt
    lu.assertTrue(r.maxTrafficWait <= tonumber(s), string.format("%.0f s%s", r.maxTrafficWait,
            at and string.format(" (%s for %s, until %.0f s)", at.id, at.other, at.t) or ""))
end)

Steps:define("^no called unloader drove from the field back onto the road$", function(world)
    local r = demo(world).m
    local at = r.backToRoadAt
    lu.assertTrue(r.backToRoad == 0, string.format("%d times%s", r.backToRoad,
            at and string.format(", the first: %s at %.0f s at %.0f, %.0f", at.id, at.t, at.x, at.z) or ""))
end)

Steps:define("^no unloader on its way stood still for more than ([%d%.]+) seconds in a row$", function(world, s)
    local r = demo(world).m
    local at = r.idleAt
    lu.assertTrue(r.maxIdle <= tonumber(s), string.format("%.0f s%s", r.maxIdle,
            at and string.format(" (%s, %s, until %.0f s at %.0f, %.0f)", at.id, at.state, at.t, at.x, at.z) or ""))
end)

Steps:define("^no rig's trailer turned more than ([%d%.]+) degrees against its tractor$", function(world, deg)
    local r = demo(world).m
    local at = r.articulationAt
    lu.assertTrue(math.deg(r.maxArticulation) <= tonumber(deg), string.format("%.0f degrees%s", math.deg(r.maxArticulation),
            at and string.format(" (%s at %.0f s)", at.id, at.t) or ""))
end)

Steps:define("^no unloader reversed more than ([%d%.]+) m in one go$", function(world, m)
    local r = demo(world).m
    local at = r.reverseAt
    lu.assertTrue(r.maxReverse <= tonumber(m), string.format("%.0f m%s", r.maxReverse,
            at and string.format(" (%s at %.0f s)", at.id, at.t) or ""))
end)

Steps:define("^no two vehicles touched each other$", function(world)
    local r = demo(world)
    local n = r.loss.parts.collision / SimLoss.DEFAULTS.collisionPenalty
    local first
    for _, e in ipairs(r.loss.events) do
        if e.kind == "collision" then first = e; break end
    end
    lu.assertTrue(n == 0, string.format("%d collisions%s", n,
            first and string.format(", the first at %.0f s: %s / %s at %.0f, %.0f", first.t, first.id,
                    tostring(first.other), first.x or 0, first.z or 0) or ""))
end)

Steps:define("^no chopper stood for more than ([%d%.]+) seconds while its unloader was within reach of its pipe$",
        function(world, s)
            local r = demo(world).m
            local at = r.pipeStandAt
            lu.assertTrue(r.maxPipeStand <= tonumber(s), string.format("%.0f s%s", r.maxPipeStand,
                    at and string.format(" (%s with %s, until %.0f s)", at.id, at.unloader, at.t) or ""))
        end)

Steps:define("^no chopper stood for more than ([%d%.]+) percent of its time on the field$", function(world, p)
    local r = demo(world)
    for v, c in ipairs(r.choppers) do
        local share = (c.waited or 0) / math.max(1, c.finishedAt or r.time)
        lu.assertTrue(share <= tonumber(p) / 100, string.format("H%d stood %.0f %% (%.0f s)", v, share * 100,
                c.waited or 0))
    end
end)
