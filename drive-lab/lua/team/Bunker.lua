--[[
drive-lab - team.Bunker (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A bunker silo (Fahrsilo) the full unloaders tip into while they drive (features/bunker_silo.feature; what the game does:
drive-lab/notes/bunker-silo.md). The rig drives forwards into the silo on one of its lanes and tips while it drives, so
the load lies along the lane; with one open end it backs out straight along the same lane (the Cargos' steered axles go
straight backwards), with two it drives through. One unloader in the silo at a time; the player's compactor is a moving
obstacle (traffic.Traffic: a vehicle whose way nobody knows).

The silo's own frame: `along` from the middle of its front (the end of the game's start corner) into it, `across` from its
middle towards the game's width corner. A lane is an `offset` across; a place to tip is a piece of a lane, `from` .. `to`
m along from the open end the rig comes in at (where the wagon's rear is while it tips).

Bunker.fromArea(area, open, at) -> silo     area: the game's inner area, its three corners { sx, sz, wx, wz, hx, hz }
                                            (bunkerSiloArea.inner); open = { front, back }: which ends are open; at: the
                                            field's frame (as network.FieldAccess.inFrame), nil: the map's
  silo = { length, width, open, ends = { front, back = { x, z, yaw (into the silo) } } }
Bunker.place(silo, x, z) -> along, across   Bunker.at(silo, entry, e, offset) -> x, z (e: along from that open end)
Bunker.entry(silo, x, z) -> "front" / "back": the open end the point (the silo's marker) lies before; or nil, why
Bunker.lanes(silo, rig) -> offsets, from one side to the other
Bunker.reach(silo, rig, entry) -> m along the wagon's rear gets, driving forwards in
Bunker.speed(place, litres, rate) -> m/s that spreads the load over the place (at most tipSpeed)
Bunker.tips(place, rear, speed, v, fill, reach) -> does it tip now (rear: m along of the wagon's rear; v: its tipping speed)
Bunker.walls(silo) -> polygons: its side walls and its closed ends (obstacles for the ways in and out)
Bunker.footprint(rig, pose) -> the polygon of a rig standing there (the one that waits at the marker)
Bunker.course(silo, rig, entry, offset, from, to) -> { sections = { { reverse, points } }, lane, back (or nil), out } (indices
                                            of the lane, the section backwards out of it, the first one onto the road), or nil,
                                            why; from: where it sets off (the marker), to: where it joins the road again.
                                            Planned (plan.Planner) a little each frame: inside a team.Thinking job it waits
Bunker.new(silo, rig, entry) -> bunker, or nil, why: the places in the order of a round, how often each was tipped on
  bunker:next(isFree(place)) -> the index of the place to tip next: of the lowest layer, the first one of the round whose
                                lane is free; nil: none is
  bunker:tipped(i)          one more load there
  bunker:laneFree(offset, bodies) -> is nobody (polygons) in that lane, from before the silo to its far end
  bunker:mayEnter(k), bunker:enter(k), bunker:left(k): one in the silo at a time
]]
local Planner = require("plan.Planner")
local Thinking = require("team.Thinking")

local Bunker = {}
Bunker.__index = Bunker
Bunker.DEFAULTS = {
    wallGap = 0.5,              -- m the rig keeps to each wall (as Courseplay)
    backGap = 1,                -- m the tractor's front keeps to a back wall
    clear = 2,                  -- m its front is clear of the open end before it drives in, and when it has backed out
    tipSpeed = 8 / 3.6,         -- m/s at most while it tips (a driving detail)
    half = 0.5,                 -- it tips at that share of its tipping speed or faster (slower it would pile up)
    reach = 60,                 -- m before an open end the marker may lie, at most ...
    aside = 40,                 -- ... and so far aside of its middle
    wall = 0.5,                 -- m thick, the walls as obstacles
    sideMargin = 1,             -- m each side of its lane that has to be free before it goes in (the compactor's way is unknown)
    shortest = 1,               -- m of lane the wagon's rear has to reach at least
    atTheEnd = 1,               -- m the rear may be beyond the end of its reach (it stops at the end of its lane) and still tips
}
local D = Bunker.DEFAULTS

local sin, cos, sqrt, atan2, min, max, abs, ceil, huge = math.sin, math.cos, math.sqrt, math.atan2, math.min, math.max,
        math.abs, math.ceil, math.huge

local function backOf(rig) return rig.hitchOffset + rig.trailerSpec.pivot + rig.trailerRear end
local function widthOf(rig) return max(rig.tractorWidth or 0, rig.trailerSpec.width or 0) end

function Bunker.fromArea(area, open, at)
    local function seen(x, z)
        if not at then return x, z end
        local s, c = sin(at.yaw or 0), cos(at.yaw or 0)
        local dx, dz = x - at.x, z - at.z
        return dx * c - dz * s, dx * s + dz * c
    end
    local sx, sz = seen(area.sx, area.sz)
    local wx, wz = seen(area.wx, area.wz)
    local hx, hz = seen(area.hx, area.hz)
    local length, width = sqrt((hx - sx) ^ 2 + (hz - sz) ^ 2), sqrt((wx - sx) ^ 2 + (wz - sz) ^ 2)
    local ux, uz, vx, vz = (hx - sx) / length, (hz - sz) / length, (wx - sx) / width, (wz - sz) / width
    local ox, oz = (sx + wx) / 2, (sz + wz) / 2
    return { length = length, width = width, open = { front = open.front and true or false, back = open.back and true or false },
             ox = ox, oz = oz, ux = ux, uz = uz, vx = vx, vz = vz,
             ends = { front = { x = ox, z = oz, yaw = atan2(ux, uz) },
                      back = { x = ox + ux * length, z = oz + uz * length, yaw = atan2(-ux, -uz) } } }
end

function Bunker.place(silo, x, z)
    local dx, dz = x - silo.ox, z - silo.oz
    return dx * silo.ux + dz * silo.uz, dx * silo.vx + dz * silo.vz
end

--- a point e m along from an open end into the silo (negative: before it), offset across
function Bunker.at(silo, entry, e, offset)
    local along = entry == "back" and silo.length - e or e
    return silo.ox + silo.ux * along + silo.vx * offset, silo.oz + silo.uz * along + silo.vz * offset
end

local function other(entry) return entry == "back" and "front" or "back" end

function Bunker.entry(silo, x, z)
    local along, across = Bunker.place(silo, x, z)
    if along >= 0 and along <= silo.length and abs(across) <= silo.width / 2 + D.wall then
        return nil, "the silo's marker lies inside the bunker silo: it has to lie before an open end of it"
    end
    local best, bestD
    for _, entry in ipairs({ "front", "back" }) do
        local d = entry == "front" and -along or along - silo.length
        if silo.open[entry] and d > 0 and d <= D.reach and abs(across) <= D.aside and (not bestD or d < bestD) then
            best, bestD = entry, d
        end
    end
    if not best then return nil, "the silo's marker lies before no open end of the bunker silo" end
    return best
end

function Bunker.lanes(silo, rig)
    local half = silo.width / 2 - D.wallGap - widthOf(rig) / 2
    local n = ceil((silo.width - 2 * D.wallGap) / rig.trailerSpec.drop.width - 1e-9)
    if half <= 1e-9 or n <= 1 then return { 0 } end
    local out = {}
    for i = 1, n do out[i] = -half + 2 * half * (i - 1) / (n - 1) end
    return out
end

function Bunker.reach(silo, rig, entry)
    if silo.open[other(entry)] then return silo.length end
    return silo.length - D.backGap - rig.tractorFront - backOf(rig)
end

function Bunker.speed(place, litres, rate)
    if litres <= 0 then return D.tipSpeed end
    return min(D.tipSpeed, (place.to - place.from) * rate / litres)
end

function Bunker.tips(place, rear, speed, v, fill, reach)
    if fill <= 0 or rear < place.from or rear > (reach or huge) + D.atTheEnd then return false end
    -- (beyond its piece: what is left, standing at the end of its lane if need be)
    return rear > place.to or rear >= (reach or huge) - D.atTheEnd or speed >= D.half * v - 1e-9
end

--- a rectangle in the silo's frame (along a0 .. a1, across c0 .. c1) as a polygon on the map
local function rect(silo, a0, a1, c0, c1)
    local function p(a, c) return { x = silo.ox + silo.ux * a + silo.vx * c, z = silo.oz + silo.uz * a + silo.vz * c } end
    return { p(a0, c0), p(a1, c0), p(a1, c1), p(a0, c1) }
end

function Bunker.walls(silo)
    local L, W = silo.length, silo.width / 2
    local out = { rect(silo, 0, L, -W - D.wall, -W), rect(silo, 0, L, W, W + D.wall) }
    if not silo.open.back then out[#out + 1] = rect(silo, L, L + D.wall, -W - D.wall, W + D.wall) end
    if not silo.open.front then out[#out + 1] = rect(silo, -D.wall, 0, -W - D.wall, W + D.wall) end
    return out
end

function Bunker.footprint(rig, pose)
    local fx, fz, lx, lz = sin(pose.yaw), cos(pose.yaw), cos(pose.yaw), -sin(pose.yaw)
    local w, out = widthOf(rig) / 2, {}
    for _, c in ipairs({ { rig.tractorFront, w }, { rig.tractorFront, -w }, { -backOf(rig), -w }, { -backOf(rig), w } }) do
        out[#out + 1] = { x = pose.x + fx * c[1] + lx * c[2], z = pose.z + fz * c[1] + lz * c[2] }
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- the ways in and out

--- a planned way, a little each frame inside a team.Thinking job -> its sections, or nil, why
local function planned(rig, start, goal, obstacles)
    local job = Planner.start({ vehicle = "rig", tractor = rig.tractor, trailer = rig.trailer, start = start, goal = goal,
                                obstacles = obstacles, gap = D.wallGap })
    repeat
        local done = job:step(Thinking.share())
        Thinking.spend(job.lastUnits)
    until done
    local p = job.result
    if not p.sections then return nil, p.reason end
    return p.sections
end

local function copied(sections, into)
    for _, sec in ipairs(sections) do
        local pts = {}
        for i, q in ipairs(sec.points) do pts[i] = { x = q.x, z = q.z } end
        into[#into + 1] = { reverse = sec.reverse and true or false, points = pts }
    end
end

function Bunker.course(silo, rig, entry, offset, from, to)
    local yaw = silo.ends[entry].yaw
    local walls = Bunker.walls(silo)
    local onLane = -(rig.tractorFront + D.clear)
    local through = silo.open[other(entry)]
    local last = through and silo.length + backOf(rig) + D.clear or silo.length - D.backGap - rig.tractorFront
    local sx, sz = Bunker.at(silo, entry, onLane, offset)
    local fx, fz = Bunker.at(silo, entry, last, offset)
    local out = { sections = {} }
    local into, why = planned(rig, from, { x = sx, z = sz, yaw = yaw }, walls)
    if not into then return nil, "no way into the bunker silo: " .. tostring(why) end
    copied(into, out.sections)
    local secs = out.sections
    secs[#secs + 1] = { reverse = false, points = { { x = sx, z = sz }, { x = fx, z = fz } } }
    out.lane = #secs
    local start = { x = fx, z = fz, yaw = yaw }
    if not through then
        -- straight back out along the lane (backwards a section is the wagon's axle's way)
        local toAxle = rig.hitchOffset + rig.trailerSpec.pivot
        local ax, az = Bunker.at(silo, entry, last - toAxle, offset)
        local bx, bz = Bunker.at(silo, entry, onLane - toAxle, offset)
        secs[#secs + 1] = { reverse = true, points = { { x = ax, z = az }, { x = bx, z = bz } } }
        out.back = #secs
        start = { x = sx, z = sz, yaw = yaw }
    end
    local around = {}
    for i, w in ipairs(walls) do around[i] = w end
    around[#around + 1] = Bunker.footprint(rig, from)
    local onto
    onto, why = planned(rig, start, to, around)
    if not onto then return nil, "no way out of the bunker silo onto the road: " .. tostring(why) end
    out.out = #secs + 1
    copied(onto, secs)
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- the places, and who is in it

function Bunker.new(silo, rig, entry)
    local reach = Bunker.reach(silo, rig, entry)
    if reach < D.shortest then
        return nil, string.format("the bunker silo is too short: driving forwards in, the wagon's rear gets only %.1f m into it", reach)
    end
    local most = D.tipSpeed * rig.trailerSpec.load.capacity / rig.trailerSpec.drop.rate
    local n = ceil(reach / most - 1e-9)
    local piece, lanes = reach / n, Bunker.lanes(silo, rig)
    local self = setmetatable({ silo = silo, entry = entry, reach = reach, lanes = lanes, places = {}, count = {}, rig = rig }, Bunker)
    for j = 1, n do
        for i, offset in ipairs(lanes) do
            self.places[#self.places + 1] = { lane = i, offset = offset, from = reach - j * piece, to = reach - (j - 1) * piece }
            self.count[#self.places] = 0
        end
    end
    return self
end

function Bunker:next(isFree)
    local lo = huge
    for _, c in ipairs(self.count) do lo = min(lo, c) end
    for i, p in ipairs(self.places) do
        if self.count[i] == lo and isFree(p) then return i end
    end
    return nil
end

function Bunker:tipped(i) self.count[i] = self.count[i] + 1 end

--- is a point inside the lane: from where the rig waits straight before the silo to its far end (beyond it, driving through)
function Bunker:inLane(offset, x, z)
    local along, across = Bunker.place(self.silo, x, z)
    local e = self.entry == "back" and self.silo.length - along or along
    local w = widthOf(self.rig) / 2 + D.sideMargin
    local long = self.rig.tractorFront + D.clear + backOf(self.rig)
    local far = self.silo.open[other(self.entry)] and self.silo.length + long or self.silo.length
    return e >= -long and e <= far and abs(across - offset) <= w
end

function Bunker:laneFree(offset, bodies)
    for _, poly in ipairs(bodies) do
        for i, a in ipairs(poly) do
            local b = poly[i % #poly + 1]
            local n = max(1, ceil(sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2) / 0.5))
            for s = 0, n - 1 do
                if self:inLane(offset, a.x + (b.x - a.x) * s / n, a.z + (b.z - a.z) * s / n) then return false end
            end
        end
    end
    return true
end

function Bunker:mayEnter(k) return self.inside == nil or self.inside == k end
function Bunker:enter(k) self.inside = k end
function Bunker:left(k) if self.inside == k then self.inside = nil end end

return Bunker
