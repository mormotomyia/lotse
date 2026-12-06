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
Steps:define("^every chopper started outside the field, at most ([%d%.]+) m from its edge$", function(world, m)
    local sim = world.sim
    for i, u in ipairs(sim.units) do
        local s = u.harvesterStart
        local out = math.max(-s.x, s.x - sim.width, -s.z, s.z - sim.height)
        lu.assertTrue(out > 0 and out <= tonumber(m), string.format("chopper %d started %.1f m outside the field", i, out))
    end
end)
Steps:define("^no chopper stood still in the field on its way in$", function(world)
    for i, u in ipairs(world.sim.units) do
        lu.assertEquals(u.stoodOnWayIn, 0, string.format("chopper %d stood %.1f s in the field on its way in", i,
                u.stoodOnWayIn))
    end
end)
Steps:define("^the lane across the middle of the field was cut within 2 minutes after the first chopper reached its land$", function(world)
    local f = world.sim.laneCutAtFirstLand
    lu.assertNotNil(f, "no chopper reached its land")
    lu.assertTrue(f >= 0.98, string.format("only %.0f %% of the middle cut 2 minutes after the first chopper reached its land", f * 100))
end)
Steps:define("^no chopper turned in the middle of the field$", function(world)
    for i, u in ipairs(world.sim.units) do
        lu.assertEquals(u.turnedInMiddle or 0, 0, string.format("chopper %d turned %.1f s in the middle", i, u.turnedInMiddle or 0))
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
Steps:define("^no unloader was ever closer than ([%d%.]+) m to another team's working chopper$", function(world, m)
    lu.assertTrue(world.sim.minUnloaderToForeignHarvester >= tonumber(m),
            string.format("smallest distance %.1f m", world.sim.minUnloaderToForeignHarvester))
end)
Steps:define("^no unloader ever came closer than ([%d%.]+) m to a parked chopper of another team$", function(world, m)
    lu.assertTrue(world.sim.minRoomToParkedHarvester >= tonumber(m),
            string.format("smallest room %.1f m", world.sim.minRoomToParkedHarvester))
end)

--- the last pass of a course before it parks: its last two waypoints (a row, or the rest of the innermost round
--- the cross lane left)
local function lastRowLine(course)
    local a, b
    for _, wp in ipairs(course.waypoints) do
        if wp.section ~= "park" and (b == nil or math.abs(wp.x - b.x) + math.abs(wp.z - b.z) > 1e-6) then
            a, b = b, wp
        end
    end
    return a, b
end

Steps:define("^every chopper finally stands with its front at the field edge, in line with its last pass$", function(world)
    local sim = world.sim
    for i, u in ipairs(sim.units) do
        local h = u.harvesterEnd
        local front = FieldSim.DEFAULTS.parkedOutline.front
        local fx, fz = h.x + math.sin(h.yaw) * front, h.z + math.cos(h.yaw) * front
        local toEdge = math.min(fx, sim.width - fx, fz, sim.height - fz)
        lu.assertTrue(math.abs(toEdge) <= 1.0, string.format("chopper %d: front %.1f m from the edge", i, toEdge))
        local a, b = lastRowLine(sim.courses[i])
        local dx, dz = b.x - a.x, b.z - a.z
        local len = math.sqrt(dx * dx + dz * dz)
        local across = math.abs((h.x - a.x) * dz - (h.z - a.z) * dx) / len
        lu.assertTrue(across <= 1.0, string.format("chopper %d: %.1f m beside its last row", i, across))
    end
end)
Steps:define("^it did not cut on its way there$", function(world)
    for i, u in ipairs(world.sim.units) do
        lu.assertFalse(u.cutWhileParking, "chopper " .. i .. " cut on its way to the edge")
    end
end)
Steps:define("^its unloader stands beside it$", function(world)
    for i, u in ipairs(world.sim.units) do
        local h, un = u.harvesterEnd, u.unloaderEnd
        local fx, fz = math.sin(h.yaw), math.cos(h.yaw)
        local along = (un.x - h.x) * fx + (un.z - h.z) * fz
        local across = math.abs((un.x - h.x) * fz - (un.z - h.z) * fx)
        lu.assertTrue(math.abs(along) <= 8 and across >= 3 and across <= 12,
                string.format("unloader %d: %.1f m ahead, %.1f m beside its chopper", i, along, across))
    end
end)
Steps:define("^at least ([%d%.]+) percent is harvested$", function(world, pct)
    lu.assertTrue(world.sim.harvested * 100 >= tonumber(pct),
            string.format("harvested %.1f %%", world.sim.harvested * 100))
end)
Steps:define("^the first and the last chopper finished within the working time of one row of each other$", function(world)
    local sim = world.sim
    local first, last, rowLength = math.huge, 0, 0
    for i, u in ipairs(sim.units) do
        first, last = math.min(first, u.finishedAt), math.max(last, u.finishedAt)
        local from = {}
        for _, wp in ipairs(sim.courses[i].waypoints) do
            if wp.section == "row" then
                local a = from[wp.rowIndex]
                if a then
                    rowLength = math.max(rowLength, math.sqrt((wp.x - a.x) ^ 2 + (wp.z - a.z) ^ 2))
                else
                    from[wp.rowIndex] = wp
                end
            end
        end
    end
    local rowTime = rowLength / FieldSim.DEFAULTS.workingSpeed
    lu.assertTrue(last - first <= rowTime, string.format("first done after %.0f s, last after %.0f s: %.0f s apart, one row takes %.0f s",
            first, last, last - first, rowTime))
end)
Steps:define("^two choppers on neighbouring rows at the same time always drove the same way, the one behind at least ([%d%.]+) m back$", function(world, m)
    local nb = world.sim.neighbours
    lu.assertEquals(nb.oppositeWay, 0, string.format("%.1f s on neighbouring rows towards each other", nb.oppositeWay))
    lu.assertTrue(nb.minGap >= tonumber(m), string.format("only %.1f m apart on neighbouring rows", nb.minGap))
end)
Steps:define("^every row was harvested by exactly one chopper$", function(world)
    local owner = {}
    for v, c in ipairs(world.sim.courses) do
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "row" then
                lu.assertTrue(owner[wp.rowIndex] == nil or owner[wp.rowIndex] == v,
                        string.format("row %d by choppers %s and %d", wp.rowIndex, tostring(owner[wp.rowIndex]), v))
                owner[wp.rowIndex] = v
            end
        end
    end
end)
Steps:define("^in the first row of a pair the second chopper never came closer than ([%d%.]+) m behind the first$", function(world, m)
    local nb = world.sim.neighbours
    lu.assertTrue(nb.minGap >= tonumber(m), string.format("only %.1f m apart on neighbouring rows", nb.minGap))
end)
Steps:define("^it never got ahead of the first$", function(world)
    lu.assertEquals(world.sim.neighbours.secondAhead, 0,
            string.format("%.1f s ahead of the first", world.sim.neighbours.secondAhead))
end)
