--[[
drive-lab - sweep_several
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

How often do several choppers on one field get stuck or break a rule? Many different fields (size, gate, unloaders, rig,
how long unloading takes, more or less maize than reckoned with), several at once, each in a process of its own.

  cd drive-lab && luajit tools/sweep_several.lua [first] [last] [at once]      fields first..last (1..60), a line each and
                                                                              the share that came through
  cd drive-lab && luajit tools/sweep_several.lua big [at once]                the big fields (BIG below), and when each
                                                                              chopper has done its bed
  cd drive-lab && luajit tools/sweep_several.lua one <n or name> [why]         that field alone; why: who waits for whom
                                                                              when nobody moves any more
The fields are always the same ones: n decides everything. The big ones have names, they are not among the 60.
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

--- the big fields: name, choppers, unloaders, across, length (m), side of the gate, s unloading takes
local BIG = {}
for _, f in ipairs({
    { "600x200-3", 3, 9, 200, 600, "near", 30 }, { "600x200-4", 4, 12, 200, 600, "near", 30 },
    { "900x300-3-near", 3, 12, 300, 900, "near", 20 }, { "900x300-3-left", 3, 12, 300, 900, "left", 60 },
    { "900x300-4-near", 4, 16, 300, 900, "near", 20 }, { "900x300-4-left", 4, 16, 300, 900, "left", 60 },
}) do
    BIG[#BIG + 1] = f[1]
    BIG[f[1]] = { choppers = f[2], unloaders = f[3], across = f[4], length = f[5], side = f[6], unload = f[7], rig = RIGS[1], ratio = 1 }
end

local function describe(n, q)
    return string.format("%3s: %d choppers %dx%d gate %-5s %2d unloaders %s %2d s maize x%.2f", n, q.choppers, q.across, q.length,
            q.side, q.unloaders, q.rig[1], q.unload, q.ratio)
end

--- n: a number (of the 60), or the name of a big one
local function one(n, why)
    local Lab, Crews = require("Lab"), require("team.Crews")
    local q = BIG[n] or fieldOf(assert(tonumber(n), "no such field"))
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
    local done = {}         -- (by chopper: when its bed is done, min)
    function Crews:update(fills, dt)
        local a, b = update(self, fills, dt)
        local moves = false
        for c, t in ipairs(self.teams) do if t.over then done[c] = done[c] or string.format("%.0f", t.time / 60) end end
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
    if BIG[n] then
        for c = 1, q.choppers do done[c] = done[c] or "-" end
        result = result .. " (beds done at " .. table.concat(done, ", ") .. " min)"
    end
    print(describe(n, q) .. "  " .. result)
end

if arg[1] == "one" then one(arg[2], arg[3] ~= nil); return end
local fields, atOnce = BIG, tonumber(arg[2] or 6)
if arg[1] ~= "big" then
    fields, atOnce = {}, tonumber(arg[3] or 10)
    for n = tonumber(arg[1] or 1), tonumber(arg[2] or 60) do fields[#fields + 1] = n end
end
local running, counts, n = {}, { ok = 0, BREAKS = 0, other = 0 }, 1
local interpreter = arg[-1] or "luajit"
while n <= #fields or #running > 0 do
    while n <= #fields and #running < atOnce do
        running[#running + 1] = io.popen('""' .. interpreter .. '" "' .. script .. '" one ' .. fields[n] .. ' 2>&1"')
        n = n + 1
    end
    local line = running[1]:read("*a"):gsub("%s+$", "")
    running[1]:close()
    table.remove(running, 1)
    print(line:sub(1, 300))
    io.stdout:flush()
    local kind = line:match("  (%u+) ") or line:match("  (ok) ") or "other"
    if counts[kind] then counts[kind] = counts[kind] + 1 else counts.other = counts.other + 1 end
end
print(string.format("\n%d fields: %d clean, %d came through with a rule broken, %d stuck or crashed", #fields, counts.ok,
        counts.BREAKS, counts.other))
