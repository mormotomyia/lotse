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
    full = 0.97,                -- so full the wagons get on the first round
}

local at0 = { x = 0, z = 0, yaw = 0 }

function Headland.rounds(field, makeChopper, makeRigs)
    local D, most, known = Headland.DEFAULTS, 1, {}
    for _, make in ipairs(makeRigs) do
        local rig = make(at0)
        local key = tostring(rig.tractor) .. " " .. tostring(rig.trailer)
        if not known[key] then
            known[key] = true
            local rounds
            for n = most, D.most do
                local try = { pattern = "spiral", across = 100, length = 110, rows = 2, width = field.width, headland = n * field.width,
                              strip = field.strip, litresPerSquareMetre = 1 }
                if RowTeam.getsRound(try, makeChopper, { make, make }, { speed = D.speed, reverseSpeed = D.reverseSpeed }) then rounds = n; break end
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
    -- (nobody gets off the field before the first round is closed)
    local litres, room = 0, 0
    for _, p in ipairs(Rows.passes(out)) do
        if p.round == 1 then litres = litres + (p.maize or p.length) * p.width * (field.expected or field.litresPerSquareMetre or 10) end
    end
    for _, make in ipairs(makeRigs) do room = room + D.full * make(at0).trailerSpec.load.capacity end
    if litres > room then
        return nil, string.format("the first round round the field is %.0f l, the wagons there hold %.0f l, and nobody gets off the field before it is closed",
                litres, room)
    end
    return out
end

return Headland
