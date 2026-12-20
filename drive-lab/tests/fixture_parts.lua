--[[
A field of any outline on the map, its maize, and an order for it through work.Crews, for the tests of
features/field_in_parts.feature: fixture_work.lua's world, but the crop stands on the map, and the vehicles are seen from
wherever the crew sees them (each part of a field has a frame of its own), as Lotse.VehicleReader does it in the game.

local w, order, crews, game = Parts.new(q)
  q = { points (the outline, on the map), starts (poses on the map: chopper, unloaders), fills, network, silo (order.Places'),
        isFree (nil: nothing stands anywhere), cut(x, z) (is it harvested already) }
w.works    the works so far: one for each part             w.shareOf(points)   how much of what stood there is harvested
The order is started. w:run(seconds, done) as in fixture_work.lua
]]
local Work = dofile(LAB .. "/tests/fixture_work.lua")
local CropField = require("world.CropField")
local Crews = require("work.Crews")
local FieldShape = require("work.FieldShape")
local Order = require("order.Order")
local Places = require("order.Places")

local Parts = {}

local function inside(points, x, z) return Places.distance({ points = points }, x, z) == 0 end

--- from the frame `a` to the frame `b`: a place and a heading
local function moved(a, b, x, z, yaw)
    local mx, mz = FieldShape.onMap(a, x, z)
    x, z = FieldShape.seenFrom(b, mx, mz)
    yaw = yaw + a.yaw - b.yaw
    return x, z, math.atan2(math.sin(yaw), math.cos(yaw))
end

function Parts.new(q)
    local x0, x1, z0, z1 = math.huge, -math.huge, math.huge, -math.huge
    for _, p in ipairs(q.points) do x0, x1, z0, z1 = math.min(x0, p.x), math.max(x1, p.x), math.min(z0, p.z), math.max(z1, p.z) end
    -- (the crop's frame: the map's directions, its first row at the edge at x1)
    local home = { x = x1 - 3.75, z = z0, yaw = 0 }
    local starts = {}
    for i, p in ipairs(q.starts) do
        local x, z = FieldShape.seenFrom(home, p.x, p.z)
        starts[i] = { x = x, z = z, yaw = p.yaw }
    end
    local n = #q.starts - 1
    local w = Work.new({ across = x1 - x0, length = z1 - z0, unloaders = n, later = true, place = home, starts = starts, fills = q.fills,
                         tractor = q.tractor, trailer = q.trailer })
    w.frame, w.works = home, {}

    local crop, C = w.crop, CropField.CELL
    local out = {}
    local stood = 0
    for i = 0, crop.nx - 1 do
        for j = 0, crop.nz - 1 do
            local x, z = FieldShape.onMap(home, crop.left - (i + 0.5) * C, (j + 0.5) * C)
            if not inside(q.points, x, z) or q.cut and q.cut(x, z) then out[i * crop.nz + j], crop.cut[i * crop.nz + j] = true, true
            else stood = stood + 1 end
        end
    end
    crop.nRows = stood
    local function boxAt(b)
        local x, z, yaw = moved(w.frame, home, b.x, b.z, b.yaw)
        return { x = x, z = z, yaw = yaw, front = b.front, rear = b.rear, width = b.width }
    end
    w.crop = {
        harvest = function(_, b) return crop:harvest(boxAt(b)) end,
        standing = function(_, b) return crop:standing(boxAt(b)) end,
        share = function() return crop:share() end,
        outside = function() return 0 end,
    }
    w.stood = stood * C * C
    function w.stands(x, z)
        x, z = FieldShape.seenFrom(home, x, z)
        local i, j = math.floor((crop.left - x) / C), math.floor(z / C)
        return i >= 0 and i < crop.nx and j >= 0 and j < crop.nz and not crop.cut[i * crop.nz + j]
    end
    function w.shareOf(points)
        local all, cut = 0, 0
        for i = 0, crop.nx - 1 do
            for j = 0, crop.nz - 1 do
                local k = i * crop.nz + j
                if not out[k] then
                    local x, z = FieldShape.onMap(home, crop.left - (i + 0.5) * C, (j + 0.5) * C)
                    if inside(points, x, z) then all, cut = all + 1, cut + (crop.cut[k] and 1 or 0) end
                end
            end
        end
        return cut / math.max(1, all)
    end

    local game = { let = {}, hired = {} }
    function game.hire(r) game.hired[#game.hired + 1] = r.id return true end
    function game.rig(id) return w.byId[id] end
    function game.letGo(id) game.let[#game.let + 1] = id end
    function game.network() return q.network end
    function game.field(_, chopper)
        local x, z = FieldShape.onMap(w.frame, chopper.vehicle.x, chopper.vehicle.z)
        return { points = q.points, width = 7.5, litres = 10, from = { x = x, z = z }, isFree = q.isFree or function() return true end, stands = w.stands }
    end
    function game.seenFrom(_, at)
        for _, r in ipairs(w.vehicles) do
            local v = r.vehicle
            local x, z, yaw = moved(w.frame, at, v.x, v.z, v.yaw)
            if v.tx then v.tx, v.tz, v.trailerYaw = moved(w.frame, at, v.tx, v.tz, v.trailerYaw) end
            v.x, v.z, v.yaw = x, z, yaw
            r.state.pose, r.state.trailer = v:pose(), v.trailerPose and v:trailerPose() or nil
        end
        w.frame = at
    end
    local crews = Crews.new(game)
    local order = Order.new({ field = { id = "7", name = "7" }, work = "chop" })
    order:add({ id = "H", kind = "chopper", capacity = 0 })
    for k = 1, n do order:add({ id = string.char(64 + k), kind = "loaderWagon", capacity = 44500 }) end
    order.silo = q.silo
    assert(order:start())
    assert(crews.start(order))
    w.work = crews.workOf(order)
    w.works[1] = w.work
    function w.tick(dt)
        crews.update(dt)
        local now = crews.workOf(order)
        if now ~= w.work then w.work, w.works[#w.works + 1] = now, now end
    end
    return w, order, crews, game
end

return Parts
