--[[
drive-lab - team.SiloEnds (the mod side: a decision)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Is a bunker silo (Fahrsilo) open at both ends? Only such silos are used: the unloaders drive through them while they tip
(decided by the user on 2026-12-15; one closed at one end is not wanted at all). features/bunker_silo_ends.feature.
This file is the same, byte for byte, in the branches bunker-silo and order-window: the merge makes it one.

What the game gives: a bunker silo's area by three corners (BunkerSilo.lua:88-113, bunkerSiloArea.inner: sx, sz the start
corner, wx, wz the one across its width, hx, hz the one along its length) and its two side walls (wallLeft, wallRight,
BunkerSilo.lua:152-166). An end wall has no node of its own: whether an end is closed is in the placeable's shape only.
So, as Courseplay finds it (scripts/silo/BunkerSiloWrapper.lua, CpBunkerSilo:initialize and isTheSameSilo): a ray along
the silo's middle, 2 m above the ground, from 2 m inside one end towards the other end, its length + 2 m long; it hits
the silo's own placeable only where an end wall stands across the middle, at the far end. The game part casts the two
rays (raycastAll) and says whether each hit the silo's own placeable; here is what that means.

  SiloEnds.rays(area) -> { { closes = "back", x, z, dx, dz, length, height }, { closes = "front", ... } }
                         the two rays: from (x, z), height m above the ground there, along (dx, dz), length m; closes: the
                         end that is closed if the ray hits the silo itself (front: the end of the start corner)
  SiloEnds.open(area, hitsItself) -> { front = true / false, back = true / false }
                         hitsItself(ray) -> does that ray hit the silo's own placeable
  SiloEnds.usable(area, hitsItself) -> true; or false, why (in plain words): open at both ends
]]
local SiloEnds = {}

SiloEnds.INSIDE = 2         -- m inside the end a ray starts (as Courseplay)
SiloEnds.BEYOND = 2         -- m it is longer than the silo (as Courseplay)
SiloEnds.HEIGHT = 2         -- m above the ground (as Courseplay)

local sqrt = math.sqrt

function SiloEnds.rays(area)
    local lx, lz = area.hx - area.sx, area.hz - area.sz
    local length = sqrt(lx * lx + lz * lz)
    local dx, dz = lx / length, lz / length
    local hw, hz = (area.wx - area.sx) / 2, (area.wz - area.sz) / 2
    local front = { closes = "back", x = area.sx + hw + dx * SiloEnds.INSIDE, z = area.sz + hz + dz * SiloEnds.INSIDE,
                    dx = dx, dz = dz, length = length + SiloEnds.BEYOND, height = SiloEnds.HEIGHT }
    local back = { closes = "front", x = area.hx + hw - dx * SiloEnds.INSIDE, z = area.hz + hz - dz * SiloEnds.INSIDE,
                   dx = -dx, dz = -dz, length = length + SiloEnds.BEYOND, height = SiloEnds.HEIGHT }
    return { front, back }
end

function SiloEnds.open(area, hitsItself)
    local open = { front = true, back = true }
    for _, ray in ipairs(SiloEnds.rays(area)) do
        if hitsItself(ray) then open[ray.closes] = false end
    end
    return open
end

function SiloEnds.usable(area, hitsItself)
    local open = SiloEnds.open(area, hitsItself)
    if open.front and open.back then return true end
    if not open.front and not open.back then
        return false, "the bunker silo is closed at both ends: the Lotse only drives through bunker silos open at both ends"
    end
    return false, "the bunker silo is closed at one end: the Lotse only drives through bunker silos open at both ends"
end

return SiloEnds
