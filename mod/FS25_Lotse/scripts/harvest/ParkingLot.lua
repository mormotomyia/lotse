--[[
FS25_Lotse - ParkingLot
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Where unloaders that are not needed wait (decided by the user): bays side by side at 45 degrees, like lorries on a
big car park. Every bay is driven into forwards from the line side and left forwards on the other side, so nobody
stands in another's way and nobody has to back up. Every unloader has its own bay (claim) until it is called away
(release). Pure logic, no engine calls. tests/test_parking_lot.lua describes the behaviour.

A lot lies along a line (the field edge, or the side of the road to the silo):
  origin  a point of the line
  along   unit vector: the direction the bays follow each other
  inward  unit vector: from the line into the lot
The bays face along * cos(angle) + inward * sin(angle); bay i (from 1) lies (i - 1) * bayWidth / sin(angle) along
the line, its near corner setBack behind it.
]]

ParkingLot = {}
ParkingLot.__index = ParkingLot

ParkingLot.DEFAULTS = {
    bayWidth = 4.5,             -- m, an unloader is 3 m wide
    bayLength = 18,             -- m, an unloader is 16 m long
    angle = math.pi / 4,        -- the bays to the line
    setBack = 2,                -- m from the line to the nearest corner of a bay
}

---@param params table origin {x, z}, along {x, z}, inward {x, z}, bays (number), plus DEFAULTS
function ParkingLot.new(params)
    local self = setmetatable({}, ParkingLot)
    for k, v in pairs(ParkingLot.DEFAULTS) do self[k] = v end
    for k, v in pairs(params) do
        if k ~= "bays" then
            self[k] = v
        end
    end
    self.count = params.bays
    self.claims = {}            -- unloader id -> bay
    self.list = {}
    local a, n, th = self.along, self.inward, self.angle
    local dx, dz = a.x * math.cos(th) + n.x * math.sin(th), a.z * math.cos(th) + n.z * math.sin(th)
    local px, pz = dz, -dx      -- across the bay
    local L, W = self.bayLength, self.bayWidth
    local pitch = W / math.sin(th)
    local alongFirst = L / 2 * math.cos(th) + W / 2 * math.sin(th)
    local inwardAll = self.setBack + L / 2 * math.sin(th) + W / 2 * math.cos(th)
    for i = 1, self.count do
        local s = alongFirst + (i - 1) * pitch
        local cx = self.origin.x + a.x * s + n.x * inwardAll
        local cz = self.origin.z + a.z * s + n.z * inwardAll
        local corners = {}
        for _, f in ipairs({ { 1, 1 }, { 1, -1 }, { -1, -1 }, { -1, 1 } }) do
            table.insert(corners, { x = cx + dx * L / 2 * f[1] + px * W / 2 * f[2],
                                    z = cz + dz * L / 2 * f[1] + pz * W / 2 * f[2] })
        end
        self.list[i] = { i = i, x = cx, z = cz, yaw = math.atan2(dx, dz), corners = corners }
    end
    return self
end

function ParkingLot:bays()
    return self.list
end

--- m from the line to the far end of the bays
function ParkingLot:depth()
    return self.setBack + self.bayLength * math.sin(self.angle) + self.bayWidth * math.cos(self.angle)
end

--- m along the line from the origin to the far corner of the last bay, for `n` bays (params: DEFAULTS overridden)
function ParkingLot.lengthFor(n, params)
    local p = params or {}
    local th = p.angle or ParkingLot.DEFAULTS.angle
    local L, W = p.bayLength or ParkingLot.DEFAULTS.bayLength, p.bayWidth or ParkingLot.DEFAULTS.bayWidth
    return L * math.cos(th) + W * math.sin(th) + (n - 1) * W / math.sin(th)
end

function ParkingLot:length()
    return ParkingLot.lengthFor(self.count, self)
end

--- the way out of `bay` (decided by the user): from `from` (where it stands in the bay) forwards out of the bay,
--- along the aisle behind all the bays, at the end of the lot round back to the line and `beyond` m over it (onto the
--- road); always turning the same way, no tighter than `turningRadius`. Points every 0.5 m: {x, z, yaw}.
function ParkingLot:exitPath(bay, from, turningRadius, beyond)
    beyond = beyond or 1
    local A, N, o = self.along, self.inward, self.origin
    local dx, dz = from.x - o.x, from.z - o.z
    local a, n = dx * A.x + dz * A.z, dx * N.x + dz * N.z
    local th, step, R = self.angle, 0.5, turningRadius
    local path = {}
    local function add()
        local hx, hz = A.x * math.cos(th) + N.x * math.sin(th), A.z * math.cos(th) + N.z * math.sin(th)
        table.insert(path, { x = o.x + A.x * a + N.x * n, z = o.z + A.z * a + N.z * n, yaw = math.atan2(hx, hz) })
    end
    local function move(turn)
        th = th - turn
        a, n = a + math.cos(th) * step, n + math.sin(th) * step
        add()
    end
    add()
    while n < self:depth() + 1 do move(0) end                                    -- out of the bay
    while th > 1e-9 do move(math.min(step / R, th)) end                          -- into the aisle
    while a < self:length() do move(0) end                                       -- past all the bays
    while th > -math.pi / 2 + 1e-9 do move(math.min(step / R, th + math.pi / 2)) end  -- round to the line
    while n > -beyond do move(0) end                                             -- over it
    return path
end

--- the bay of unloader `id`: the one it has, else the first free one (nil if the lot is full)
function ParkingLot:claim(id)
    if self.claims[id] then
        return self.claims[id]
    end
    local taken = {}
    for _, b in pairs(self.claims) do
        taken[b.i] = true
    end
    for _, b in ipairs(self.list) do
        if not taken[b.i] then
            self.claims[id] = b
            return b
        end
    end
    return nil
end

function ParkingLot:release(id)
    self.claims[id] = nil
end

function ParkingLot:bayOf(id)
    return self.claims[id]
end

--- can every bay be driven (e.g. the headland there is harvested)? Checks the corners, the middles of the sides and
--- the centre of every bay
function ParkingLot:isUsable(isDrivable)
    for _, b in ipairs(self.list) do
        local pts = { { x = b.x, z = b.z } }
        for k, c in ipairs(b.corners) do
            local d = b.corners[k % 4 + 1]
            table.insert(pts, c)
            table.insert(pts, { x = (c.x + d.x) / 2, z = (c.z + d.z) / 2 })
        end
        for _, p in ipairs(pts) do
            if not isDrivable(p.x, p.z) then
                return false
            end
        end
    end
    return true
end
