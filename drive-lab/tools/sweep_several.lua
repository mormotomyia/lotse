--[[
drive-lab - sweep_several
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

How often do several choppers on one field get stuck or break a rule? Many different fields (size, gate, unloaders, rig,
how long unloading takes, more or less maize than reckoned with), several at once, each in a process of its own.

  cd drive-lab && luajit tools/sweep_several.lua [first] [last] [at once]      fields first..last (1..60), a line each and
                                                                              the share that came through
  cd drive-lab && luajit tools/sweep_several.lua one <n> [why]                 field n alone; why: who waits for whom
                                                                              when nobody moves any more
The fields are always the same ones: n decides everything.
]]
local script = (arg and arg[0] or "tools/sweep_several.lua"):gsub("\\", "/")
local LAB = (script:match("^(.*)/[^/]*$") or "."):gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path

local SIZES = { { 2, 120, 200 }, { 2, 150, 260 }, { 3, 200, 300 }, { 3, 180, 240 }, { 2, 120, 320 }, { 3, 210, 420 } }
local SIDES = { "near", "left", "far", "right" }
local RIGS = { { "fendt1050", "cargos750" }, { "fendt930", "cargos750" } }

--- field n: everything from n (a small generator of its own: the same on every machine)
local function fieldOf(n)
    local seed = (n * 7919 + 104729) % 233280
    local function pick(list)
        seed = (seed * 9301 + 49297) % 233280
        return list[1 + math.floor(seed / 233280 * #list)]
    end
    local size = SIZES[(n - 1) % #SIZES + 1]
    local q = { choppers = size[1], across = size[2], length = size[3], side = SIDES[math.floor((n - 1) / #SIZES) % #SIDES + 1] }
    q.unloaders = q.choppers * 2 + pick({ 0, 1, 2, 3 })
    q.rig, q.unload, q.ratio = pick(RIGS), pick({ 15, 20, 45, 90 }), pick({ 0.92, 1, 1, 1.08 })
    return q
end

local function describe(n, q)
    return string.format("%3d: %d choppers %dx%d gate %-5s %2d unloaders %s %2d s maize x%.2f", n, q.choppers, q.across, q.length,
            q.side, q.unloaders, q.rig[1], q.unload, q.ratio)
end

local function one(n, why)
    local Lab, Crews = require("Lab"), require("team.Crews")
    local q = fieldOf(n)
    local out, x0, x1 = 26.5, 3.75 - q.across, 3.75
    local mx, mz = (x0 + x1) / 2, q.length / 2
    local gate = q.side == "near" and { x = mx, z = -out, yaw = math.pi } or q.side == "far" and { x = mx, z = q.length + out, yaw = 0 }
            or q.side == "left" and { x = x1 + out, z = mz, yaw = math.pi / 2 } or { x = x0 - out, z = mz, yaw = -math.pi / 2 }
    local vehicles = {}
    for c = 1, q.choppers do
        vehicles[c] = { name = "H" .. c, vehicle = "chopper", headerWidth = 7.5, speed = 10 / 3.6, bed = c }
    end
    for i = 1, q.unloaders do
        vehicles[#vehicles + 1] = { name = string.char(64 + i), vehicle = "rig", tractor = q.rig[1], trailer = q.rig[2],
                                    beside = { of = "H" .. ((i - 1) % q.choppers + 1) } }
    end
    -- nobody has moved for two minutes: that is it
    local update, still, stuck = Crews.update, 0, nil
    function Crews:update(fills, dt)
        local a, b = update(self, fills, dt)
        local moves = false
        for _, t in ipairs(self.teams) do if math.abs(t.chopper.speed) > 0.05 then moves = true end end
        for _, v in ipairs(self.teams[1].rigs) do if math.abs(v.speed) > 0.05 then moves = true end end
        still = moves and 0 or still + dt
        if still > 120 then
            stuck = self.teams[1].time - still
            if why and self.explain then print(self:explain()) end
            error({ stuck = stuck })
        end
        return a, b
    end
    local ok, r = pcall(Lab.runMany, { field = { beds = q.choppers, across = q.across, length = q.length, width = 7.5, headland = 22.5,
            strip = 4, litresPerSquareMetre = 10, expected = 10 / q.ratio, unload = q.unload, gate = gate },
            vehicles = vehicles, maxTime = 9000 }, { compact = true, sampleEvery = 5 })
    local result
    if not ok then
        result = type(r) == "table" and r.stuck and string.format("STUCK since %.0f s", r.stuck) or "CRASH " .. tostring(r)
    else
        local last = r.vehicles[1].samples[#r.vehicles[1].samples].t
        result = not r.finished and "NOT DONE" or #r.failures > 0 and "BREAKS " or "ok"
        result = string.format("%s %.0f s  %s", result, last, r.finished and table.concat(r.failures, "; "):sub(1, 110) or "")
    end
    print(describe(n, q) .. "  " .. result)
end

if arg[1] == "one" then one(tonumber(arg[2]), arg[3] ~= nil); return end
local first, last, atOnce = tonumber(arg[1] or 1), tonumber(arg[2] or 60), tonumber(arg[3] or 10)
local running, counts, n = {}, { ok = 0, BREAKS = 0, other = 0 }, first
local interpreter = arg[-1] or "luajit"
while n <= last or #running > 0 do
    while n <= last and #running < atOnce do
        running[#running + 1] = io.popen('""' .. interpreter .. '" "' .. script .. '" one ' .. n .. ' 2>&1"')
        n = n + 1
    end
    local line = running[1]:read("*a"):gsub("%s+$", "")
    running[1]:close()
    table.remove(running, 1)
    print(line:sub(1, 230))
    io.stdout:flush()
    local kind = line:match("  (%u+) ") or line:match("  (ok) ") or "other"
    if counts[kind] then counts[kind] = counts[kind] + 1 else counts.other = counts.other + 1 end
end
print(string.format("\n%d fields: %d clean, %d came through with a rule broken, %d stuck or crashed", last - first + 1, counts.ok,
        counts.BREAKS, counts.other))
