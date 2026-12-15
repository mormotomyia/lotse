--[[
drive-lab - work.Ahead (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Whoever is on a vehicle's way and is not one of the crew: the player's vehicles, the game's traffic, AutoDrive's
(features/crew_in_game.feature). traffic.Traffic knows only who drives by a course of the lab; of these others it is known
where they are and how big, not where they want to go. So: rule A is kept to their outline where it lies in the corridor along
the vehicle's own way, as if they stood. Nobody gives way to them at a junction, and one that comes from the side is only seen
once it is in the corridor.

Ahead.gap(driver, place { x, z } (its point that is on the course), front, halfWidth, others, reach) -> m from its front to the
   nearest of them along its way, which one; nil: none within reach
   others: boxes { x, z, yaw, front, rear, width } (as vehicle:outline() gives them, more fields are kept)
Constant work: the way ahead up to reach, 1 m apart, and only those near it.
]]
local Ahead = {}
local STEP = 2                  -- points of a course (0.5 m apart)

local sin, cos, sqrt, abs, max, min = math.sin, math.cos, math.sqrt, math.abs, math.max, math.min

--- does the cross piece at (x, z), square to the heading (fx, fz), half m to each side, come into the box (grown by `by`)
local function meets(b, x, z, fx, fz, half, by)
    local s, c = sin(b.yaw), cos(b.yaw)
    local dx, dz = x - b.x, z - b.z
    local along, aside = dx * s + dz * c, dx * c - dz * s
    -- (the cross piece as seen from the box)
    local ux, uz = fz * s - fx * c, fz * c + fx * s
    local lo, hi = -half, half
    for _, q in ipairs({ { along, ux, -b.rear - by, b.front + by }, { aside, uz, -b.width / 2 - by, b.width / 2 + by } }) do
        if abs(q[2]) < 1e-9 then
            if q[1] < q[3] or q[1] > q[4] then return false end
        else
            local a, e = (q[3] - q[1]) / q[2], (q[4] - q[1]) / q[2]
            lo, hi = max(lo, min(a, e)), min(hi, max(a, e))
        end
    end
    return lo <= hi
end

function Ahead.gap(driver, place, front, halfWidth, others, reach)
    local near
    for _, b in ipairs(others) do
        local r = reach + front + max(b.front, b.rear) + b.width
        if (b.x - place.x) ^ 2 + (b.z - place.z) ^ 2 < r * r then
            near = near or {}
            near[#near + 1] = b
        end
    end
    if not near then return nil end
    local i, sec = driver:sectionIndex(), driver.course.sections[driver:sectionIndex()]
    if not sec then return nil end
    local m, reverse = driver.projected and driver.hint or 1, sec.reverse
    local done, s0, px, pz, fx, fz = 0, sec.points[m].s, place.x, place.z, nil, nil
    local function look(x, z, at)
        for _, b in ipairs(near) do
            if meets(b, x, z, fx, fz, halfWidth, STEP * 0.25) then return max(0, at - front), b end
        end
    end
    while sec and sec.reverse == reverse do
        local pts = sec.points
        while m <= #pts do
            local p = pts[m]
            local at = done + p.s - s0
            fx, fz, px, pz = sin(p.yaw), cos(p.yaw), p.x, p.z
            -- (what is beside it already, before its front, is not ahead of it)
            if at >= front then
                local gap, who = look(px, pz, at)
                if gap then return gap, who end
            end
            if at > reach + front then return nil end
            m = m + STEP
        end
        done = done + pts[#pts].s - s0
        i, m, s0 = i + 1, 1, 0
        sec = driver.course.sections[i]
    end
    -- straight on past its end: there its front goes
    if fx then
        for on = 0, front + 2 do
            if done + on >= front then
                local gap, who = look(px + fx * on, pz + fz * on, done + on)
                if gap then return gap, who end
            end
        end
    end
    return nil
end

return Ahead
