--[[
The chopper at each place along the road side of a field with nothing cut (features/crew_in_game.feature, "The chopper begins by
the road, where it is nearest to it"): the gate is where it stands, so every place along that side has to work. As the mod does
it (work.FieldWork with the fixture of tests/test_field_work.lua), not the lab's runs.
  luajit notes/headland-tools/gates.lua [unloaders ...]     (from drive-lab/)
]]
LAB = "."
package.path = table.concat({ LAB .. "/lua/?.lua", LAB .. "/../tests/lib/?.lua", package.path }, ";")
local Work = dofile(LAB .. "/tests/fixture_work.lua")
local AD = require("network.ADNetwork")
local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
local network = AD.parse(f:read("*a"))
f:close()
local counts = {}
for _, a in ipairs(arg) do counts[#counts + 1] = tonumber(a) end
if #counts == 0 then counts = { 2, 3 } end
local clean, all = 0, 0
for _, n in ipairs(counts) do
    for x = -110, -5, 15 do
        local starts = { { x = x, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 }, { x = -95, z = 174, yaw = math.pi } }
        local fills = {}
        for k = 1, n do fills[k] = 0 end
        local w = Work.new({ across = 120, length = 130, roundsCut = 0, openAround = 20, unloaders = n, fills = fills, starts = starts,
                             network = network, silo = AD.markerByName(network, "Silage-1").id, place = { x = 1056.25, z = -1464.5, yaw = 0 } })
        local t0 = os.clock()
        local ok, err = pcall(function() w:run(4000, function() return w.work.phase == "done" or w.work.phase == "failed" end) end)
        local done = ok and w.work.phase == "done" and not w.touched and w.lost == 0 and #w.log == 0 and w.crop:share() > 0.995
        all = all + 1
        if done then clean = clean + 1 end
        local G = w.work.field and w.work.field.gate
        print(string.format("%d unloaders, chopper x %4d: %s  gate x %s  t %.0f s  (%.1f s)%s", n, x, done and "clean" or "NOT CLEAN",
              G and string.format("%.0f", G.x) or "-", w.t or 0, os.clock() - t0,
              done and "" or "\n    " .. (ok and (w.work.phase .. " " .. tostring(w.work.why) .. " touched " .. tostring(w.touched)
                    .. " lost " .. tostring(w.lost) .. " " .. table.concat(w.log, "; ")) or tostring(err))))
    end
end
print(string.format("%d of %d clean", clean, all))
