--[[
FS25_Lotse - HarvesterTrail
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The track the harvester actually drove, as breadcrumbs. The unloader follows it in turns and behind the
harvester, so it stays on ground the harvester has already driven over and never cuts across a turn.
tests/test_harvester_trail.lua describes the behaviour.

Distances "back" are measured along the track, from the harvester's current position.
A loop (the harvester crosses its own track, e.g. a 270 degree corner) is cut at the crossing: the unloader
does not drive the loop after it.
]]

HarvesterTrail = {}
HarvesterTrail.__index = HarvesterTrail

HarvesterTrail.DEFAULTS = {
    spacing = 0.5,      -- m, a new breadcrumb after this distance
    maxLength = 700,    -- m, older parts of the track are forgotten (a whole row and the turn: an unloader still in
                        -- the row the chopper has finished follows it through its turn)
    maxLoopLength = 60, -- m, the track crossing itself within this distance is a loop and gets cut
    maxExtension = 30,  -- m, behind the oldest point the track counts as extended straight back this far
    nearLength = 200,   -- m of track distanceBack looks at unless asked for more (the unloader at the pipe: an old
                        -- pass close by must not count)
}

function HarvesterTrail.new(params)
    local self = setmetatable({}, HarvesterTrail)
    self.spacing = (params and params.spacing) or HarvesterTrail.DEFAULTS.spacing
    self.maxLength = (params and params.maxLength) or HarvesterTrail.DEFAULTS.maxLength
    self.maxLoopLength = (params and params.maxLoopLength) or HarvesterTrail.DEFAULTS.maxLoopLength
    self.maxExtension = (params and params.maxExtension) or HarvesterTrail.DEFAULTS.maxExtension
    self.nearLength = (params and params.nearLength) or HarvesterTrail.DEFAULTS.nearLength
    self.xs, self.zs, self.ss = {}, {}, {}   -- breadcrumbs, ss = distance driven up to the breadcrumb
    self.first, self.last = 1, 0
    return self
end

--- the harvester's current position; stored as a breadcrumb once it moved `spacing` from the last one
function HarvesterTrail:add(x, z)
    self.headX, self.headZ = x, z
    if self.last < self.first then
        self.last = self.first
        self.xs[self.last], self.zs[self.last], self.ss[self.last] = x, z, 0
        return
    end
    local lx, lz = self.xs[self.last], self.zs[self.last]
    local d = math.sqrt((x - lx) ^ 2 + (z - lz) ^ 2)
    if d < self.spacing then
        return
    end
    local s = self.ss[self.last] + d
    self.last = self.last + 1
    self.xs[self.last], self.zs[self.last], self.ss[self.last] = x, z, s
    s = self:_cutLoop()
    while self.first < self.last - 1 and s - self.ss[self.first] > self.maxLength do
        self.xs[self.first], self.zs[self.first], self.ss[self.first] = nil, nil, nil
        self.first = self.first + 1
    end
end

--- crossing of segments a-b and c-d, nil if they do not cross
local function crossing(ax, az, bx, bz, cx, cz, dx, dz)
    local rx, rz, sx, sz = bx - ax, bz - az, dx - cx, dz - cz
    local den = rx * sz - rz * sx
    if math.abs(den) < 1e-12 then
        return nil
    end
    local t = ((cx - ax) * sz - (cz - az) * sx) / den
    local u = ((cx - ax) * rz - (cz - az) * rx) / den
    if t >= 0 and t <= 1 and u >= 0 and u <= 1 then
        return ax + rx * t, az + rz * t
    end
    return nil
end

--- the newest segment crosses the older track (a loop at a corner): drop the loop, keep the crossing.
--- returns the distance driven up to the newest breadcrumb
function HarvesterTrail:_cutLoop()
    local n = self.last
    local ax, az, bx, bz = self.xs[n - 1], self.zs[n - 1], self.xs[n], self.zs[n]
    if ax == nil or n - 1 < self.first then
        return self.ss[n]
    end
    for k = n - 2, self.first + 1, -1 do
        if self.ss[n] - self.ss[k] > self.maxLoopLength then
            break
        end
        local cx, cz = crossing(ax, az, bx, bz, self.xs[k - 1], self.zs[k - 1], self.xs[k], self.zs[k])
        if cx then
            for i = k + 2, n do
                self.xs[i], self.zs[i], self.ss[i] = nil, nil, nil
            end
            self.xs[k], self.zs[k] = cx, cz
            self.ss[k] = self.ss[k - 1] + math.sqrt((cx - self.xs[k - 1]) ^ 2 + (cz - self.zs[k - 1]) ^ 2)
            self.xs[k + 1], self.zs[k + 1] = bx, bz
            self.ss[k + 1] = self.ss[k] + math.sqrt((bx - cx) ^ 2 + (bz - cz) ^ 2)
            self.last = k + 1
            return self.ss[k + 1]
        end
    end
    return self.ss[n]
end

function HarvesterTrail:pointCount()
    return math.max(0, self.last - self.first + 1)
end

--- distance driven along the remembered track up to the harvester's current position
function HarvesterTrail:length()
    if self.last < self.first then
        return 0
    end
    return self:headS() - self.ss[self.first]
end

--- distance driven up to the harvester's current position
function HarvesterTrail:headS()
    local lx, lz = self.xs[self.last], self.zs[self.last]
    return self.ss[self.last] + math.sqrt((self.headX - lx) ^ 2 + (self.headZ - lz) ^ 2)
end

--- point i of the polyline breadcrumbs .. head; i = last + 1 is the head
function HarvesterTrail:_point(i)
    if i > self.last then
        return self.headX, self.headZ, self:headS()
    end
    return self.xs[i], self.zs[i], self.ss[i]
end

--- the point `distance` m back along the track and the driving direction there; nil without a track
---@return number|nil x, number z, number dirX, number dirZ
function HarvesterTrail:pointBack(distance)
    if self:length() <= 0 then
        return nil
    end
    local s = math.max(self.ss[self.first], self:headS() - math.max(0, distance))
    for i = self.last + 1, self.first + 1, -1 do
        local x1, z1, s1 = self:_point(i)
        local x0, z0, s0 = self:_point(i - 1)
        if s >= s0 and s1 > s0 then
            local f = math.min(1, (s - s0) / (s1 - s0))
            local len = s1 - s0
            return x0 + (x1 - x0) * f, z0 + (z1 - z0) * f, (x1 - x0) / len, (z1 - z0) / len
        end
    end
    return nil
end

--- distance back along the track of the track point closest to (x, z), and how far (x, z) is from it, looking
--- at the last `maxBack` m of the track (default nearLength; math.huge: all that is remembered).
--- Behind the oldest point looked at the track counts as extended straight back, up to maxExtension (an unloader
--- waiting behind the start).
function HarvesterTrail:distanceBack(x, z, maxBack)
    if self:length() <= 0 then
        return nil
    end
    local sMin = self:headS() - (maxBack or self.nearLength)
    local start = self.first + 1
    while start <= self.last and self.ss[start] < sMin do
        start = start + 1
    end
    local bestD2, bestS = math.huge, nil
    for i = start, self.last + 1 do
        local x1, z1, s1 = self:_point(i)
        local x0, z0, s0 = self:_point(i - 1)
        local sx, sz = x1 - x0, z1 - z0
        local len2 = sx * sx + sz * sz
        if len2 > 0 then
            local f = math.min(1, ((x - x0) * sx + (z - z0) * sz) / len2)
            if i > start then
                f = math.max(0, f)
            else
                f = math.max(-self.maxExtension / math.sqrt(len2), f)
            end
            local px, pz = x0 + sx * f, z0 + sz * f
            local d2 = (x - px) ^ 2 + (z - pz) ^ 2
            if d2 < bestD2 then
                bestD2, bestS = d2, s0 + (s1 - s0) * f
            end
        end
    end
    return self:headS() - bestS, math.sqrt(bestD2)
end

--- where an unloader at (x, z) steers to: `lookahead` m ahead of it along the track,
--- but at least `minBack` m behind the harvester
function HarvesterTrail:pursuitPoint(x, z, lookahead, minBack, maxBack)
    local back = self:distanceBack(x, z, maxBack)
    if back == nil then
        return nil
    end
    return self:pointBack(math.max(minBack, back - lookahead))
end
