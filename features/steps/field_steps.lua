-- Step definitions for field_three_choppers.feature: the whole field in the closed-loop simulation
local lu = require("luaunit")
dofile(ROOT .. "/tests/sim/FieldSim.lua")

-- the simulation takes a few seconds: every scenario of the same field reuses one run
local runs = {}

local function fieldResult(world)
    local f = world.field
    local key = string.format("%dx%d/%d", f.width, f.height, f.nVehicles)
    runs[key] = runs[key] or FieldSim.run(f)
    return runs[key]
end

Steps:define("^a field of ([%d%.]+) m by ([%d%.]+) m$", function(world, w, h)
    world.field = { width = tonumber(w), height = tonumber(h) }
end)
Steps:define("^(%d+) choppers with one unloader each harvest it in lands$", function(world, n)
    world.field.nVehicles = tonumber(n)
end)
Steps:define("^the field has been harvested$", function(world)
    world.sim = fieldResult(world)
    for i, u in ipairs(world.sim.units) do
        lu.assertNotNil(u.finishedAt, "chopper " .. i .. " did not finish")
        lu.assertTrue(u.arrived, "unloader " .. i .. " never reached its chopper")
    end
end)
Steps:define("^no unloader was ever outside the field$", function(world)
    for i, u in ipairs(world.sim.units) do
        lu.assertEquals(u.outsideTime, 0, string.format("unloader %d: %.1f s outside, up to %.1f m",
                i, u.outsideTime, u.maxOutside))
    end
end)
Steps:define("^no unloader was ever more than ([%d%.]+) m outside the field$", function(world, m)
    for i, u in ipairs(world.sim.units) do
        lu.assertTrue(u.maxOutside <= tonumber(m), string.format("unloader %d: up to %.1f m outside", i, u.maxOutside))
    end
end)
Steps:define("^no unloader was outside the field while its chopper was harvesting a land$", function(world)
    for i, u in ipairs(world.sim.units) do
        lu.assertEquals(u.outsideOnLand, 0, string.format("unloader %d: %.1f s outside", i, u.outsideOnLand))
    end
end)
Steps:define("^no unloader was ever more than ([%d%.]+) m away from its chopper$", function(world, m)
    for i, u in ipairs(world.sim.units) do
        lu.assertTrue(u.maxToHarvester <= tonumber(m),
                string.format("unloader %d: up to %.1f m from its chopper", i, u.maxToHarvester))
    end
end)
Steps:define("^on the headland no chopper ever came closer than ([%d%.]+) m behind the chopper on the next outer ring$",
        function(world, m)
            for i, u in ipairs(world.sim.units) do
                if u.minRingGap then
                    lu.assertTrue(u.minRingGap >= tonumber(m),
                            string.format("chopper %d: only %.1f m behind chopper %d", i, u.minRingGap, i - 1))
                end
            end
        end)
Steps:define("^no chopper ever got ahead of the chopper on the next outer ring$", function(world)
    for i, u in ipairs(world.sim.units) do
        if u.minRingGap then
            lu.assertTrue(u.minRingGap >= 0, string.format("chopper %d: %.1f m ahead of chopper %d", i, -u.minRingGap, i - 1))
        end
    end
end)
Steps:define("^no unloader drove through standing crop for longer than ([%d%.]+) seconds$", function(world, s)
    for i, u in ipairs(world.sim.units) do
        lu.assertTrue(u.cropTime <= tonumber(s), string.format("unloader %d: %.1f s in standing crop", i, u.cropTime))
    end
end)
Steps:define("^no two unloaders were ever closer than ([%d%.]+) m to each other$", function(world, m)
    lu.assertTrue(world.sim.minUnloaderDistance >= tonumber(m),
            string.format("smallest distance %.1f m", world.sim.minUnloaderDistance))
end)
Steps:define("^no unloader was ever closer than ([%d%.]+) m to another team's chopper$", function(world, m)
    lu.assertTrue(world.sim.minUnloaderToForeignHarvester >= tonumber(m),
            string.format("smallest distance %.1f m", world.sim.minUnloaderToForeignHarvester))
end)
Steps:define("^at least ([%d%.]+) percent is harvested$", function(world, pct)
    lu.assertTrue(world.sim.harvested * 100 >= tonumber(pct),
            string.format("harvested %.1f %%", world.sim.harvested * 100))
end)
