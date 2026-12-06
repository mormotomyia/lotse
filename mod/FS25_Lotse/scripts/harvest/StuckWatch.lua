--[[
FS25_Lotse - StuckWatch
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Finds vehicles that are stuck and says who makes way (decided by the user: stuck vehicles must get unstuck; the
stuck one says "nothing moves here", with the vehicle in its way). A vehicle that wants to drive (its command has
a speed and allows driving) and has not moved moveEps m for stuckTime s is stuck. Its blocker is the nearest other
vehicle within blockReach m in the direction it wants to drive (else the nearest within blockReach). Of the two,
the one with the lower rank makes way (agreed: the lower priority gives way completely; equal rank: the greater
id); between two choppers nobody backs off (it is announced only). It is said again after another stuckTime if
it is still stuck. Pure logic: tests/test_stuck_watch.lua.

  local w = StuckWatch.new(params)
  w:update(dt, vehicles) -> { {stuck, blocker, yielder, why}, ... }
      vehicles: { {key, pose = {x, z, dirX, dirZ}, wants (bool), rank (number), backwards (bool)}, ... }
]]

StuckWatch = {}
StuckWatch.__index = StuckWatch

StuckWatch.CHOPPER = 4          -- rank of a chopper; unloaders: full to the silo 3, called 2, else 1

StuckWatch.DEFAULTS = {
    stuckTime = 3,              -- s wanting to drive without moving
    moveEps = 0.3,              -- m: less than this counts as not moving
    blockReach = 20,            -- m: the vehicle in its way is at most this far away (centre to centre; measured: an
                                -- unloader stood against the wagon of one 15.6 m ahead)
}

function StuckWatch.new(params)
    local self = setmetatable({}, StuckWatch)
    for k, val in pairs(StuckWatch.DEFAULTS) do self[k] = val end
    for k, val in pairs(params or {}) do self[k] = val end
    self.anchors = {}
    return self
end

local function blockerOf(self, me, vehicles)
    local p = me.pose
    local sign = me.backwards and -1 or 1
    local best, bestD, ahead, aheadD = nil, math.huge, nil, math.huge
    for _, o in ipairs(vehicles) do
        if o ~= me then
            local dx, dz = o.pose.x - p.x, o.pose.z - p.z
            local d = math.sqrt(dx * dx + dz * dz)
            if d <= self.blockReach then
                if d < bestD then
                    best, bestD = o, d
                end
                if (dx * (p.dirX or 0) + dz * (p.dirZ or 1)) * sign > 0 and d < aheadD then
                    ahead, aheadD = o, d
                end
            end
        end
    end
    return ahead or best
end

function StuckWatch:update(dt, vehicles)
    local out = {}
    for _, me in ipairs(vehicles) do
        local a = self.anchors[me.key]
        local p = me.pose
        if not me.wants or a == nil or (p.x - a.x) ^ 2 + (p.z - a.z) ^ 2 > self.moveEps ^ 2 then
            self.anchors[me.key] = { x = p.x, z = p.z, time = 0 }
        else
            a.time = a.time + dt
            if a.time >= self.stuckTime - 1e-9 then
                a.time = 0                          -- said again after another stuckTime
                local b = blockerOf(self, me, vehicles)
                local r = { stuck = me.key, blocker = b and b.key }
                if b and not (me.rank >= StuckWatch.CHOPPER and b.rank >= StuckWatch.CHOPPER) then
                    if me.rank ~= b.rank then
                        r.yielder = me.rank < b.rank and me.key or b.key
                    else
                        r.yielder = me.key > b.key and me.key or b.key
                    end
                end
                r.why = string.format("nothing moves here for %s: %s in the way%s", me.key, b and b.key or "nobody",
                        r.yielder and (", " .. r.yielder .. " makes way") or "")
                table.insert(out, r)
            end
        end
    end
    return out
end
