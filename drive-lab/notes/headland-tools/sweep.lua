-- luajit notes/headland-tools/sweep.lua part parts: every `parts`-th run of the list from `part` on, one line each
-- (from drive-lab; open ground round the field as in tests/test_headland.lua, OPEN=0: none)
package.path = "lua/?.lua;tests/?.lua;" .. package.path
local Lab = require("Lab")
local part, parts = tonumber(arg[1] or 1), tonumber(arg[2] or 1)
local list = {}
for _, f in ipairs({ { 120, 130 }, { 120, 200 }, { 160, 220 }, { 200, 300 }, { 230, 180 } }) do
    for _, side in ipairs({ "left", "near", "far" }) do
        for _, rig in ipairs({ { "fendt1050", "cargos750" }, { "fendt930", "cargos760" }, { "axion960", "cargos750" }, { "axion960", "cargos760" } }) do
            list[#list + 1] = { f[1], f[2], side, 2, rig[1], rig[2] }
        end
        list[#list + 1] = { f[1], f[2], side, 1, "fendt1050", "cargos750" }
        list[#list + 1] = { f[1], f[2], side, 3, "fendt1050", "cargos750" }
    end
end
local open = os.getenv("OPEN") ~= "0" and tonumber(os.getenv("OPEN") or 20) or nil
for n = part, #list, parts do
    local a, l, side, u, tractor, trailer = unpack(list[n])
    local x1 = 3.75; local x0 = x1 - a; local mx, mz = (x0 + x1) / 2, l / 2
    local gate = side == "near" and { x = mx, z = -4, yaw = math.pi } or side == "far" and { x = mx, z = l + 4, yaw = 0 }
            or { x = x1 + 4, z = mz, yaw = math.pi / 2 }
    local vs = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = 10 / 3.6 } }
    for i = 1, u do vs[1 + i] = { name = string.char(64 + i), vehicle = "rig", tractor = tractor, trailer = trailer, beside = { of = "H" } } end
    local field = { pattern = "spiral", across = a, length = l, width = 7.5, strip = 4, roundsCut = 0, litresPerSquareMetre = 10,
                    gate = gate, unload = 20, openAround = open }
    local c0 = os.clock()
    local ok, r = pcall(Lab.runMany, { field = field, vehicles = vs, maxTime = 9000 }, { stuckTime = 120 })
    if not ok then
        print(string.format("%dx%d %s %d %s+%s: ERROR %s", a, l, side, u, tractor, trailer, tostring(r)))
    else
        local why = r.failures[1] and r.failures[#r.failures] or ""
        for _, x in ipairs(r.failures) do if x:find("no way") or x:find("stuck") then why = x; break end end
        print(string.format("%dx%d %s %d %s+%s: %s time %.0f harvested %.4f breaches %d driven %.1f outside %.2f cpu %.0f %s",
                a, l, side, u, tractor, trailer, (#r.failures == 0 and r.finished) and "CLEAN" or "RED", r.time, r.field.harvested,
                #r.metrics.breaches, r.field.drivenDown, r.field.outside, os.clock() - c0, #r.failures > 0 and ("| " .. why) or ""))
    end
    io.stdout:flush()
end
