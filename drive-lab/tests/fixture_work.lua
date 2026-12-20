--[[
work.FieldWork with simulated vehicles, for the tests of features/crew_in_game.feature: what the game does in the mod is done
here in a simple way: the header takes 2 s down and up, the pipe loads the wagon sim.Vehicles says it reaches, a wagon
unloads in q.unload s where the marker is.

local w = Work.new(q)     q = { across, length (m of crop), headland (22.5), strip (4), litres (per m^2, 10), unloaders (2),
                          starts = { poses: chopper, unloaders }, fills, network, silo, place = at, expected (litres reckoned with),
                          map (what FieldShape.of takes: then the field is worked out), roundsCut (0: nothing is cut,
                          across x length all stands), openAround (m of open ground round it: world.CropField), bunker (FieldWork's: the silo is a
                          bunker silo; a wagon that wants to tip tips at its rear at its file's rate, also while it drives),
                          tractor, trailer (the unloaders': sim.Vehicles' names; a Fendt 1050 with a Cargos 750) }
                          aside: so many of the unloaders (the last ones) are not in the work at first (work:add)
                          later: no work.FieldWork is made: whoever makes one sets w.work, and w.tick(dt) instead of its update
w:step()                  one frame of w.dt s; w.t; w.work; w.vehicles; w.crop; w.byId (the rigs)
w:run(seconds, done(w))   until done or the work is
w.lost (l), w.touched (text), w.drivenDown (m^2), w.outside (m beyond the strip), w.tipped ({ k, t, speed, x, z (its wagon's rear) }
                          each frame an unloader tipped)
]]
local CropField = require("world.CropField")
local FieldWork = require("work.FieldWork")
local Vehicles = require("sim.Vehicles")

local Work = {}
Work.__index = Work

local function overlap(a, b)
    local function corners(q)
        local s, c, h, out = math.sin(q.yaw), math.cos(q.yaw), q.width / 2, {}
        for i, p in ipairs({ { q.front, h }, { q.front, -h }, { -q.rear, -h }, { -q.rear, h } }) do
            out[i] = { q.x + s * p[1] + c * p[2], q.z + c * p[1] - s * p[2] }
        end
        return out
    end
    local ca, cb = corners(a), corners(b)
    for _, yaw in ipairs({ a.yaw, a.yaw + math.pi / 2, b.yaw, b.yaw + math.pi / 2 }) do
        local s, c = math.sin(yaw), math.cos(yaw)
        local function span(list)
            local lo, hi = math.huge, -math.huge
            for _, p in ipairs(list) do local d = p[1] * s + p[2] * c; lo, hi = math.min(lo, d), math.max(hi, d) end
            return lo, hi
        end
        local a0, a1 = span(ca)
        local b0, b1 = span(cb)
        if a1 <= b0 or b1 <= a0 then return false end
    end
    return true
end

function Work.new(q)
    local self = setmetatable({ q = q, t = 0, dt = q.dt or 0.05, lost = 0, drivenDown = 0, outside = 0, header = 0, takes = {}, log = {},
                                tipped = {} }, Work)
    local n = q.unloaders or 2
    self.field = { pattern = "spiral", across = q.across or 60, length = q.length or 90, width = 7.5, headland = q.headland or 22.5, strip = q.strip or 4,
                   litresPerSquareMetre = q.expected or q.litres or 10, at = q.place or { x = 0, z = 0, yaw = 0 },
                   roundsCut = q.roundsCut, openAround = q.openAround }
    -- (nothing cut: all of it stands, the chopper cuts the headland itself: team.Headland)
    if q.roundsCut == 0 then self.field.headland = 0 end
    self.crop = CropField.new(self.field)
    local function rig(id, make, start)
        local v = make(start)
        local r = { id = id, name = id, make = make, vehicle = v, state = { pose = v:pose(), trailer = v.trailerPose and v:trailerPose() }, reads = {}, wants = {} }
        return r
    end
    local starts = q.starts or { { x = 10, z = -14, yaw = 0 }, { x = 19, z = -18, yaw = 0 }, { x = 28, z = -16, yaw = 0 } }
    local chopper = rig("H", function(p) return Vehicles.chopper(p, { headerWidth = 7.5 }) end, starts[1])
    local unloaders = {}
    for k = 1, n do
        unloaders[k] = rig(string.char(64 + k), function(p) return Vehicles.rig(p, { tractor = q.tractor or "fendt1050", trailer = q.trailer or "cargos750" }) end, starts[1 + k])
        unloaders[k].reads.fill = q.fills and q.fills[k] or 0
    end
    self.chopper, self.unloaders = chopper, unloaders
    self.seenAt = nil
    if not q.later then
        local inIt = {}
        for k = 1, n - (q.aside or 0) do inIt[k] = unloaders[k] end
        self.work = FieldWork.new({ field = not q.map and self.field or nil, map = q.map, chopper = chopper, unloaders = inIt,
                                    seenFrom = function(at) self.seenAt = at end, network = q.network, silo = q.silo, bunker = q.bunker,
                                    opts = q.opts })
    end
    self.vehicles = { chopper, unpack(unloaders) }
    self.byId = {}
    for _, r in ipairs(self.vehicles) do self.byId[r.id] = r end
    return self
end

--- who the pipe loads: the nearest wagon it reaches that is not full
local function atPipe(self)
    local c, best, nearest = self.chopper.vehicle, nil, nil
    if not self.chopper.wants.work then return nil end
    for _, u in ipairs(self.unloaders) do
        if u.reads.fill < 1 and c:loads(u.vehicle, u.reads.fill) then
            local x, z = u.vehicle:loadPoint(u.reads.fill)
            local d = (x - c.x) ^ 2 + (z - c.z) ^ 2
            if not nearest or d < nearest then best, nearest = u, d end
        end
    end
    return best
end

function Work:step()
    local work, dt = self.work, self.dt
    for _, r in ipairs(self.vehicles) do
        r.state.pose, r.state.trailer = r.vehicle:pose(), r.vehicle.trailerPose and r.vehicle:trailerPose() or nil
    end
    if not work then
        -- (nothing drives yet)
        if self.tick then self.tick(dt) end
        for _, r in ipairs(self.vehicles) do r.vehicle:step(dt, r.command or { curvature = 0, speed = 0 }) end
        self.t = self.t + dt
        return
    end
    local at = atPipe(self)
    self.chopper.reads.headerDown, self.chopper.reads.loads = self.header >= 2, at ~= nil and not self.pipeBroken
    for n, u in ipairs(self.unloaders) do
        -- (its number in the work: on the next part of a field another one may be the first)
        local k = u.number or n
        local t = work.trips and work.trips.trip[k]
        u.reads.can = self.q.can == nil and t ~= nil and work.trips.ways[k].out ~= nil and not t.sets
                and (u.driver:isFinished() or not self.q.onlyAtTheMarker and work.trips:place(k) == work.trips.ways[k].out
                     and select(2, work.trips:place(k)) > work.trips.ways[k].out.course.length - 8) or false
    end
    if self.tick then self.tick(dt) else work:update(dt) end
    -- the machines
    local w = self.chopper.wants
    self.header = math.max(0, math.min(2, self.header + (w.header == "down" and dt or -dt)))
    local v = self.chopper.vehicle
    if w.work and self.header > 1.5 then
        local litres = self.crop:harvest(v:outline()[2]) * (self.q.litres or 10)
        if litres > 0 then
            if at then at.reads.fill = math.min(1, at.reads.fill + litres / at.vehicle.trailerSpec.load.capacity)
                self.took = (self.took or 0) + litres
            else self.lost = self.lost + litres end
        end
    end
    for k, u in ipairs(self.unloaders) do
        if u.wants.unload and u.reads.can then u.reads.fill = math.max(0, u.reads.fill - dt / (self.q.unload or 30)) end
        -- (a bunker silo: it tips at its rear at the rate of its file, also while it drives)
        if u.wants.tip and u.reads.fill > 0 then
            local spec, v = u.vehicle.trailerSpec, u.vehicle
            u.reads.fill = math.max(0, u.reads.fill - dt * spec.drop.rate / spec.load.capacity)
            self.tipped[#self.tipped + 1] = { k = k, t = self.t, speed = v.speed, x = v.tx - math.sin(v.trailerYaw) * v.trailerRear,
                                              z = v.tz - math.cos(v.trailerYaw) * v.trailerRear }
        end
    end
    -- the motion
    for _, r in ipairs(self.vehicles) do r.vehicle:step(dt, r.command or (r.player and r.player(r, self)) or { curvature = 0, speed = 0 }) end
    self.t = self.t + dt
    self:judge()
end

function Work:judge()
    local boxes = {}
    for i, r in ipairs(self.vehicles) do boxes[i] = r.vehicle:outline() end
    for i = 1, #boxes do
        for j = i + 1, #boxes do
            for _, a in ipairs(boxes[i]) do
                for _, b in ipairs(boxes[j]) do
                    if not self.touched and (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 < 200 and overlap(a, b) then
                        self.touched = string.format("%s touched %s at %.0f s", self.vehicles[i].id, self.vehicles[j].id, self.t)
                    end
                end
            end
        end
        for n, b in ipairs(boxes[i]) do
            -- (the header may be over the crop: lifted, or it cuts)
            if not (i == 1 and n == 2) then                 local m2 = self.crop:standing(b)
                if m2 > self.drivenDown then self.drivenDown = m2; self.log[#self.log + 1] = string.format("%.1f m^2 under %s at %.1f s", m2, self.vehicles[i].id, self.t) end
            end
        end
        if not self.work.trips then
            local v = self.vehicles[i].vehicle
            self.outside = math.max(self.outside, self.crop:outside(v.x, v.z))
        end
    end
end

function Work:run(seconds, done)
    local to = self.t + seconds
    while self.t < to and not (self.work and (self.work.phase == "done" or self.work.phase == "failed" or self.work.phase == "stopped")) do
        self:step()
        if done and done(self) then return true end
    end
    return done == nil and self.work.phase == "done"
end

--- for a failed test: where everybody is
function Work:explain()
    local out = { string.format("t %.0f %s %s cut %.2f", self.t, self.work.phase, tostring(self.work.why), self.crop:share()) }
    for _, r in ipairs(self.vehicles) do
        out[#out + 1] = string.format("%s %s x %.1f z %.1f yaw %.0f v %.1f cap %s fill %s", r.id, tostring(self.work:does(r.id)), r.vehicle.x, r.vehicle.z, math.deg(r.vehicle.yaw),
                r.vehicle.speed, tostring(r.cap), tostring(r.reads.fill)) .. " " .. tostring(r.trouble)
    end
    return table.concat(out, "\n")
end

return Work
