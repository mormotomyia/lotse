--[[
drive-lab - team.Changes (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Where the next unloader takes over from the one at the pipe (features/change_wagons.feature): the last place before the
wagon would be full. How much stands on each pass is known, so the places are known before they set off.
  within a pass   the chopper harvests on meanwhile; it has to be long enough: `fromStart` m until the next one is at the
                  pipe (the one at the pipe pulls out, the next one drives up), `toEnd` m on before the turn begins
  at its end      the full one drives on, only the next one turns with the chopper; after any pass but the last

Changes.plan(passes (team.Pattern), { litresPerSquareMetre, capacity (l, by unloader), fill (by unloader, 0..1),
  first, cut (the pass the chopper is in and how many m of it are cut: from there on; nil: the whole field),
  ready (the next one comes up behind the one at the pipe that many m into the first pass; nil: it is there),
  atEndOnly = { [pass] = true } (no room there to change within the pass), never (the same: nor at its end), refused = { [Changes.key] = true } (places that turned out to have no way off the field) })
  -> { [pass] = { from, to (unloaders), at (m of it cut when the pipe turns over to the next one; nil: at its end) } }
They take over in their order, each once.
]]
local Changes = {}
Changes.DEFAULTS = {
    full = 0.95,            -- the wagon is so full then (the rest: it is never quite as reckoned)
    enough = 0.995,         -- ... without a next change it may become so full
    fromStart = 80, toEnd = 35,
    roundFirst = 35,        -- m more from the start of a pass that begins in a bend through the maize (team.Corner)
}

function Changes.key(from, pass, atEnd) return from .. " " .. pass .. (atEnd and " end" or "") end

function Changes.plan(passes, opts)
    local D, out = Changes.DEFAULTS, {}
    local perMetre, capacity, refused = {}, opts.capacity, opts.refused or {}
    local starts, total = {}, 0             -- l, up to the beginning of each pass
    local before = 0                        -- l, what is cut already
    for i, p in ipairs(passes) do
        if i == (opts.first or 1) then before = total + (opts.cut or 0) * p.width * (opts.litresPerSquareMetre or 10) end
        perMetre[i] = p.width * (opts.litresPerSquareMetre or 10)
        starts[i] = total
        total = total + (p.maize or p.length) * perMetre[i]
    end
    local function fill(k) return opts.fill and opts.fill[k] or 0 end
    local taken = before                         -- l harvested when the one at the pipe took over
    for k = 1, #capacity - 1 do
        if total - taken <= (D.enough - fill(k)) * capacity[k] then break end
        local upTo = taken + (D.full - fill(k)) * capacity[k]
        local change, pass
        for i = #passes, 1, -1 do
            if change or starts[i] + (passes[i].maize or passes[i].length) * perMetre[i] <= taken then break end
            local L, never = passes[i].maize or passes[i].length, opts.never and opts.never[i]
            if never then
                -- (on to the one before)
            elseif i < #passes and starts[i + 1] <= upTo and not refused[Changes.key(k, i, true)] then
                change, pass = { from = k, to = k + 1 }, i
                taken = starts[i + 1]
            else
                local at = math.min(L - D.toEnd, (upTo - starts[i]) / perMetre[i])
                local fromStart = D.fromStart + (passes[i].through and D.roundFirst or 0)
                local first = math.max(fromStart, (taken - starts[i]) / perMetre[i] + D.fromStart)
                if i == (opts.first or 1) then first = math.max(first, (opts.ready or 0) + D.fromStart) end
                if at >= first and not refused[Changes.key(k, i)] and not (opts.atEndOnly and opts.atEndOnly[i]) then
                    change, pass = { from = k, to = k + 1, at = at }, i
                    taken = starts[i] + at * perMetre[i]
                end
            end
        end
        if not change then
            -- (no room for that anywhere: at the end of the last pass it does not overfill, rather than not at all)
            local most = taken + (D.enough - fill(k)) * capacity[k]
            for i = #passes - 1, 1, -1 do
                if starts[i] + (passes[i].maize or passes[i].length) * perMetre[i] <= taken then break end
                if starts[i + 1] <= most and not (opts.never and opts.never[i]) and not refused[Changes.key(k, i, true)] then
                    change, pass = { from = k, to = k + 1 }, i
                    taken = starts[i + 1]
                    break
                end
            end
        end
        if not change then break end
        out[pass] = change
    end
    return out
end

return Changes
