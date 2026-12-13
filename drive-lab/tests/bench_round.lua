--[[
An unloader's ways off the field and back (team.Round; tests/test_round.lua): on the fields of tests/test_silo_trips.lua
and on big ones in beds, through every gate, with and without another one on its way. What a call takes on average and
at worst, and the longest slice of a search in time slices (garbage collector included). The user's budget: 5 ms per
frame for the whole mod at most, planning about 1 ms.
The game's Lua has no compiler of LuaJIT's kind: the same with it off is nearer to what the game will take.
]]
local Lab = require("Lab")
local Round = require("team.Round")
local Vehicles = require("sim.Vehicles")

local SLICE = 200           -- units a frame gives it (not compiled: about a millisecond)
local OUT = 22.5 + 4        -- m of headland and strip round the maize

--- a field of `across` x `length` m with its gates; beds: lanes of 7.5 m cut between so many blocks
local function field(across, length, beds)
    local f = { edge = { x0 = -across - OUT, x1 = OUT, z0 = -OUT, z1 = length + OUT }, blocks = {}, lanes = {}, length = length }
    local x1 = 0
    for b = 1, beds do
        local x0 = -across * b / beds + (b < beds and 3.75 or 0)
        f.blocks[b] = { x0 = x0, x1 = x1, z0 = 0, z1 = length }
        if b < beds then f.lanes[b] = x0 - 3.75 end
        x1 = x0 - 7.5
    end
    f.gates = { { x = -across / 2, z = -OUT, yaw = math.pi }, { x = -across / 2, z = length + OUT, yaw = 0 },
                { x = OUT, z = length / 2, yaw = math.pi / 2 }, { x = -across - OUT, z = length / 2, yaw = -math.pi / 2 } }
    return f
end

local function rig() return Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }) end

local function request(f, gate, more)
    local q = { edge = f.edge, gate = gate, standing = f.blocks[1], around = {} }
    for b = 2, #f.blocks do
        local M = f.blocks[b]
        q.around[b - 1] = { { x = M.x0, z = M.z0 }, { x = M.x1, z = M.z0 }, { x = M.x1, z = M.z1 }, { x = M.x0, z = M.z1 } }
    end
    for k, v in pairs(more) do q[k] = v end
    return q
end

--- beside the outer side of a field that is one block
local function roundOneBlock()
    local all = {}
    for _, size in ipairs({ { 45, 260 }, { 120, 130 }, { 90, 300 } }) do
        local f = field(size[1], size[2], 1)
        for _, gate in ipairs(f.gates) do
            local from = { x = 8, z = size[2] / 2, yaw = 0 }
            all[#all + 1] = { "Off", request(f, gate, { from = from }) }
            all[#all + 1] = { "Off", request(f, gate, { from = from, ahead = true }) }
            local _, _, _, out = Round.off(rig(), all[#all][2])
            for _, z in ipairs({ 20, 80 }) do
                all[#all + 1] = { "Back", request(f, gate, { to = { x = 4, z = z, yaw = 0 } }) }
                for at = -10, 50, 20 do
                    all[#all + 1] = { "Back", request(f, gate, { to = { x = 4, z = z, yaw = 0 }, others = { { trace = out, at = at } } }) }
                end
            end
        end
    end
    return all
end

--- the lanes between the blocks of big fields
local function betweenBlocks()
    local all = {}
    for _, size in ipairs({ { 200, 600, 3 }, { 300, 900, 3 }, { 300, 900, 4 } }) do
        local f = field(unpack(size))
        for _, gate in ipairs(f.gates) do
            for _, x in ipairs(f.lanes) do
                for _, yaw in ipairs({ 0, math.pi }) do
                    all[#all + 1] = { "Off", request(f, gate, { from = { x = x, z = size[2] / 2 + 20, yaw = yaw } }) }
                    all[#all + 1] = { "Back", request(f, gate, { to = { x = x, z = yaw == 0 and 60 or size[2] - 60, yaw = yaw } }) }
                end
            end
        end
    end
    return all
end

--- several crews on them, as team.Rows asks: the lanes round the field given, one on its way off already
local function severalCrews()
    local all = {}
    local with, against = { 10, 12, 14 }, { 3, 4.5 }
    for _, size in ipairs({ { 120, 200, 2 }, { 200, 300, 3 }, { 210, 420, 3 } }) do
        local f = field(unpack(size))
        for _, gate in ipairs(f.gates) do
            local _, _, _, out = Round.off(rig(), request(f, gate, { from = { x = 8, z = size[2] + 1, yaw = 0 }, with = with, against = against }))
            local places = { { x = 4.5, yaw = 0 }, { x = -size[1] - 4.5, yaw = math.pi } }
            for _, x in ipairs(f.lanes) do
                places[#places + 1] = { x = x, yaw = 0 }
                places[#places + 1] = { x = x, yaw = math.pi }
            end
            for _, p in ipairs(places) do
                local function at(along) return { x = p.x, z = p.yaw == 0 and along or size[2] - along, yaw = p.yaw } end
                for _, others in ipairs({ {}, { out and { trace = out, at = 10 } } }) do
                    all[#all + 1] = { "Off", request(f, gate, { from = at(size[2] / 2), with = with, against = against, others = others }) }
                    all[#all + 1] = { "Off", request(f, gate, { from = at(size[2] + 1), with = with, against = against, others = others,
                                                                withOnly = true }) }
                    for _, along in ipairs({ 20, size[2] / 2 }) do
                        all[#all + 1] = { "Back", request(f, gate, { to = at(along), with = with, against = against, others = others }) }
                    end
                end
            end
        end
    end
    return all
end

local function ms(from) return (Lab.clock() - from) * 1000 end

--- every time the least of all runs: a slice does the same work in every run, and whatever the machine does besides can
--- only make it longer
local function measure(requests, runs)
    local model, calls, slices, frames, units = rig(), {}, {}, 0, 0
    for _ = 1, runs do
        collectgarbage("collect")
        local n = 0
        frames, units = 0, 0
        for c, r in ipairs(requests) do
            local t0 = Lab.clock()
            Round[r[1] == "Off" and "off" or "back"](model, r[2])
            calls[c] = math.min(calls[c] or math.huge, ms(t0))
            local job, done = Round["start" .. r[1]](model, r[2]), false
            repeat
                t0 = Lab.clock()
                done = job:step(SLICE)
                n = n + 1
                slices[n] = math.min(slices[n] or math.huge, ms(t0))
            until done
            units = units + job.units
        end
        frames = n
    end
    local s = { mean = 0, worst = 0, slice = 0, frames = frames / #requests, units = units / #requests }
    for _, t in ipairs(calls) do s.mean, s.worst = s.mean + t / #calls, math.max(s.worst, t) end
    for _, t in ipairs(slices) do s.slice = math.max(s.slice, t) end
    return s
end

local function add(name, requests, compiled, worst)
    Bench.add {
        name = "round: " .. name .. (compiled and "" or ", not compiled"),
        from = "the user's budget per frame (2026-12-12)",
        warmup = 0,
        runs = 1,                       -- (each is several searches, see measure)
        setup = requests,
        run = function(all)
            if not compiled then
                jit.off()
                jit.flush()
            end
            local ok, s = pcall(measure, all, 4)
            jit.on()
            return assert(ok and s, s)
        end,
        budgets = {
            { what = "the worst slice of " .. SLICE .. " units", unit = "ms", value = function(s) return s.slice end, max = worst },
            { what = "a call in one go, on average", unit = "ms", value = function(s) return s.mean end },
            { what = "... at worst", unit = "ms", value = function(s) return s.worst end },
            { what = "slices a call, on average", value = function(s) return s.frames end },
            { what = "a unit", unit = "us", value = function(s) return s.mean * 1000 / s.units end },
        },
    }
end

for _, compiled in ipairs({ true, false }) do
    add("round one block", roundOneBlock, compiled, compiled and 1 or nil)
    add("lanes between blocks", betweenBlocks, compiled, compiled and 1 or nil)
    add("several crews", severalCrews, compiled, compiled and 1 or nil)
end
