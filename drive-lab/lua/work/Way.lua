--[[
drive-lab - work.Way (the mod side: what is shown of a rig's way)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What the player is shown of the way of the rig they sit in (features/way_shown.feature): the line in the terrain and the way on
the map. Nothing is decided here; the mod's scripts/WayShow.lua draws it. tests/test_way.lua.

  Way.driverOf(rig) -> the drive.Driver that steers it now (on its way to a place: that way's), or nil: it is paused, its way
                       is still being worked out, or it has arrived
  Way.ahead(driver, { metres (nil: to its end), step (m, 1) }) -> pieces { { reverse, xs, zs, n } ... }
                       from where it is on its course on, one piece per section (where it stops and changes direction), a
                       point every `step` m and at each end; in the course's frame
  Way.onMap(pieces, at) -> pieces, turned from the field's frame (work.FieldShape: at = { x, z, yaw }) onto the map, in place
]]
local Way = {}

local sin, cos = math.sin, math.cos

function Way.driverOf(rig)
    if rig == nil or rig.paused then return nil end
    local driver = rig.driver
    if rig.way ~= nil then driver = rig.way.driver end
    if driver == nil or driver.course == nil or driver:isFinished() then return nil end
    return driver
end

function Way.ahead(driver, q)
    q = q or {}
    local left, step = q.metres or math.huge, q.step or 1
    local sections, pieces = driver.course.sections, {}
    for i = driver.index, #sections do
        local pts = sections[i].points
        local np = #pts
        local k0 = i == driver.index and math.max(1, math.min(driver.hint or 1, np)) or 1
        local first = pts[k0]
        local s0 = first.s
        local piece = { reverse = sections[i].reverse, xs = { first.x }, zs = { first.z }, n = 1 }
        local lastS, full = s0, false
        for k = k0 + 1, np do
            local p = pts[k]
            full = p.s - s0 >= left
            if full or k == np or p.s - lastS >= step then
                piece.n = piece.n + 1
                piece.xs[piece.n], piece.zs[piece.n] = p.x, p.z
                lastS = p.s
            end
            if full then break end
        end
        if piece.n >= 2 then pieces[#pieces + 1] = piece end
        left = left - (lastS - s0)
        if full or left <= 0 then break end
    end
    return pieces
end

function Way.onMap(pieces, at)
    if at == nil then return pieces end
    local s, c = sin(at.yaw), cos(at.yaw)
    for _, p in ipairs(pieces) do
        local xs, zs = p.xs, p.zs
        for i = 1, p.n do
            local x, z = xs[i], zs[i]
            xs[i], zs[i] = at.x + x * c + z * s, at.z - x * s + z * c
        end
    end
    return pieces
end

return Way
