-- Background of field_logistics.feature: only stores the values in world.logistics.
-- Placeholder until features/steps/logistics_steps.lua defines these steps; then delete this file (two definitions
-- of the same step are ambiguous).
--   world.logistics = { fieldWidth, fieldHeight, roadDistance (m from the field edge), choppers,
--                       fullAfter (m of harvesting), unloadTime (s), siloDistance (m), unloaders, perChopper }

local function logistics(world)
    world.logistics = world.logistics or {}
    return world.logistics
end

Steps:define("^a field of ([%d%.]+) m by ([%d%.]+) m with a road around it ([%d%.]+) m from the edge$",
        function(world, w, h, d)
            local l = logistics(world)
            l.fieldWidth, l.fieldHeight, l.roadDistance = tonumber(w), tonumber(h), tonumber(d)
        end)
Steps:define("^(%d+) choppers harvest it in lands$", function(world, n)
    logistics(world).choppers = tonumber(n)
end)
Steps:define("^an unloader is full after ([%d%.]+) m of harvesting$", function(world, m)
    logistics(world).fullAfter = tonumber(m)
end)
Steps:define("^unloading at the silo takes ([%d%.]+) seconds$", function(world, s)
    logistics(world).unloadTime = tonumber(s)
end)
Steps:define("^a silo ([%d%.]+) m away$", function(world, m)
    logistics(world).siloDistance = tonumber(m)
end)
Steps:define("^(%d+) unloaders, (%d+) per chopper$", function(world, n, per)
    local l = logistics(world)
    l.unloaders, l.perChopper = tonumber(n), tonumber(per)
end)
