--[[
FS25_Lotse - NarrowPassages
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A passage only one unloader wide (the cross lane, a cut between standing crop) is like a single-lane bridge (decided
by the user): in it everybody drives the same way; one coming the other way waits before it until it is free. Of two
that want in, the one with the higher priority goes first, unless the other is already in it.
A cut that ends at the chopper (decided by the user, 2026-12-06): the full unloader in it backs out, the next one
waits before it; one following the chopper's track (no planned way) asks oncoming() before it drives on.
One per field (HarvestOperation); the unloaders ask before they drive into a narrow stretch of their way
(UnloaderDriver), the stretches come from UnloaderNavigator:narrowStretches. Pure logic, no engine calls:
tests/test_narrow_passages.lua.

A stretch: { cells = { [NarrowPassages.key(x, z)] = { dx, dz } } }, the grid cells (cellSize) it covers and the
direction it is driven there. Two stretches meet head-on where they share a cell driven in opposite directions.
]]

NarrowPassages = {}
NarrowPassages.__index = NarrowPassages

NarrowPassages.cellSize = 4         -- m

function NarrowPassages.key(x, z)
    local c = NarrowPassages.cellSize
    return (math.floor(x / c) + 50000) * 100000 + math.floor(z / c) + 50000
end

function NarrowPassages.new()
    local self = setmetatable({}, NarrowPassages)
    self.holders = {}               -- id -> { stretch, priority, entered }
    return self
end

local function headOn(a, b)
    for key, d in pairs(a.cells) do
        local e = b.cells[key]
        if e and d.dx * e.dx + d.dz * e.dz < 0 then
            return true
        end
    end
    return false
end

--- may unloader `id` drive into `stretch`? Granted (and held until release) if nobody comes the other way in it, or
--- only ones that are not in it yet and have a lower priority (they lose it and wait). `inside`: it is in the
--- passage already (it cannot wait outside): granted anyway, and the ones coming the other way that are not in it
--- yet lose it (decided by the user: the full unloader backs out of a cut, the next one waits before it).
---@return boolean
function NarrowPassages:request(id, stretch, priority, inside)
    local mine = self.holders[id]
    if mine and mine.stretch == stretch then
        return true
    end
    local losers = {}
    for other, h in pairs(self.holders) do
        if other ~= id and headOn(stretch, h.stretch) then
            if inside then
                if not h.entered then
                    table.insert(losers, other)
                end
            elseif h.entered or h.priority >= priority then
                return false
            else
                table.insert(losers, other)
            end
        end
    end
    for _, other in ipairs(losers) do
        self.holders[other] = nil
    end
    self.holders[id] = { stretch = stretch, priority = priority, entered = inside or false }
    return true
end

--- it drove into its stretch: from now on it keeps it until release
function NarrowPassages:enter(id)
    if self.holders[id] then
        self.holders[id].entered = true
    end
end

function NarrowPassages:release(id)
    self.holders[id] = nil
end

--- is (x, z) in the passage `id` holds?
function NarrowPassages:isIn(id, x, z)
    local h = self.holders[id]
    return h ~= nil and h.stretch.cells[NarrowPassages.key(x, z)] ~= nil
end

--- who else holds a passage at (x, z) driven there against (dx, dz)? (one driving along the chopper's track, without a
--- planned way, asks this before it drives on)
---@return any|nil the id of the one coming the other way
function NarrowPassages:oncoming(id, x, z, dx, dz)
    local key = NarrowPassages.key(x, z)
    for other, h in pairs(self.holders) do
        local d = other ~= id and h.stretch.cells[key]
        if d and d.dx * dx + d.dz * dz < 0 then
            return other
        end
    end
    return nil
end

--- does `id` hold a passage (`stretch`, if given)?
function NarrowPassages:holds(id, stretch)
    local h = self.holders[id]
    return h ~= nil and (stretch == nil or h.stretch == stretch)
end
