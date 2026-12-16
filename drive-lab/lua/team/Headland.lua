--[[
drive-lab - team.Headland (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A field with nothing cut yet (features/headland.feature): how many rounds of headland its crew needs, and the field as
team.Rows takes it. The chopper cuts them itself, from the outside inwards, then the field inside.

How many: as few as a crew of two gets round the outermost corner of the field inside with, the chopper turning there as it
does all over that field (team.Rows, chopper_corner.feature): the ways are driven in thought (team.RowTeam:foresee). So it
comes from the rigs, the header and the grass round the field, no table says it.

Headland.rounds(field (width, strip), makeChopper(pose), makeRigs (each make(pose))) -> rounds, or nil, why
Headland.field(field, makeChopper, makeRigs) -> the field for team.RowTeam, or nil, why
  field: as world.CropField, with roundsCut = 0: across x length are all of its maize, and its gate. rounds: so many, whatever they need.
  The result: rounds, headland (m), outer (all of the maize), block (the field inside), front
What takes long hands on by team.Thinking.
]]
local Pattern = require("team.Pattern")
local RowTeam = require("team.RowTeam")
local Rows = require("team.Rows")

local Headland = {}
Headland.DEFAULTS = {
    most = 6,                   -- rounds
    least = 20,                 -- m the field inside has to be wide and long at least
    speed = 10 / 3.6, reverseSpeed = 2,     -- m/s, the chopper in thought
}

local at0 = { x = 0, z = 0, yaw = 0 }

-- (whether a crew gets round with so many rounds is kept for the rest of the game: a second order with the same rigs sets
-- off at once, and two unloaders of the same make are worked out once. By what decides it: the header's width, the strip of
-- grass, all the numbers of the chopper and of the rig, how fast the chopper drives in thought)
local tried = {}

--- a vehicle's numbers as text, all of them, in the order of their names: two made alike give the same text (in the game
--- each one's tractor is a table of its own); what it can do (its functions) is the same for all of a kind
local function written(v, out, within)
    out, within = out or {}, within or {}
    within[v] = true
    local names = {}
    for k in pairs(v) do names[#names + 1] = k end
    table.sort(names, function(a, b) return type(a) .. tostring(a) < type(b) .. tostring(b) end)
    for _, k in ipairs(names) do
        local x, t = v[k], type(v[k])
        if t == "number" then out[#out + 1] = string.format("%s=%.17g", tostring(k), x)
        elseif t == "string" or t == "boolean" then out[#out + 1] = tostring(k) .. "=" .. tostring(x)
        elseif t == "table" and not within[x] then
            out[#out + 1] = tostring(k) .. "{"
            written(x, out, within)
            out[#out + 1] = "}"
        end
    end
    within[v] = nil
    return out
end

local function textOf(v) return table.concat(written(v), " ") end

--- forget what was worked out (a test that wants to see it worked out)
function Headland.forget() tried = {} end

function Headland.rounds(field, makeChopper, makeRigs)
    local D, most, known = Headland.DEFAULTS, 1, {}
    local same = string.format("%s %.17g %.17g %.17g %.17g | ", textOf(makeChopper(at0)), field.width, field.strip, D.speed, D.reverseSpeed)
    for _, make in ipairs(makeRigs) do
        local key = same .. textOf(make(at0))
        if not known[key] then
            known[key] = true
            local rounds
            for n = most, D.most do
                local gets = tried[key .. " | " .. n]
                if gets == nil then
                    local try = { pattern = "spiral", across = 100, length = 110, rows = 2, width = field.width, headland = n * field.width,
                                  strip = field.strip, litresPerSquareMetre = 1 }
                    gets = RowTeam.getsRound(try, makeChopper, { make, make }, { speed = D.speed, reverseSpeed = D.reverseSpeed })
                    tried[key .. " | " .. n] = gets
                end
                if gets then rounds = n; break end
            end
            if not rounds then return nil, "the rigs do not get round a corner of the field, however wide the headland" end
            most = math.max(most, rounds)
        end
    end
    return most
end

function Headland.field(field, makeChopper, makeRigs)
    local D, out, why = Headland.DEFAULTS, {}, nil
    for k, v in pairs(field) do out[k] = v end
    if field.roundsCut ~= 0 then return nil, "either all of the headland is cut already, or nothing" end
    if not field.gate then return nil, "the field has no gate" end
    out.rounds = field.rounds
    if not out.rounds then
        out.rounds, why = Headland.rounds(field, makeChopper, makeRigs)
        if not out.rounds then return nil, why end
    end
    local chopper = makeChopper(at0)
    local whole = Rows.block(field)
    local wide = out.rounds * field.width
    out.outer, out.headland, out.front = whole, wide, chopper.headerAhead + chopper.headerDepth
    out.block = { x0 = whole.x0 + wide, x1 = whole.x1 - wide, z0 = whole.z0 + wide, z1 = whole.z1 - wide }
    if out.block.x1 - out.block.x0 < D.least or out.block.z1 - out.block.z0 < D.least then return nil, "the field is too small for that headland" end
    -- (however much the first round holds: a full one leaves the field outward over its edge, team.Rows:leave; decided by
    -- the user on 2026-12-15)
    return out
end

return Headland
