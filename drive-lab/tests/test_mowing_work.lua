--[[ work.Mowing: one mower on one field, as the mod runs it, with a simulated mower (features/mowing.feature) ]]
local lu = require("luaunit")
local Mowing, Vehicles, Grass = require("work.Mowing"), require("sim.Vehicles"), require("world.Grass")

local BLOCK = { x0 = -100, x1 = 100, z0 = 0, z1 = 600 }

--- the mower beside the field, the work, and a run of it: each frame read, update, do what it wants
local function run(q)
    q = q or {}
    local v = Vehicles.mower(q.at or { x = 115, z = -15, yaw = 0 })
    local rig = { id = "M", name = "1050 Vario + GMD 8730", vehicle = v, speed = 15 / 3.6, state = {}, reads = {},
                  make = function(pose) return Vehicles.mower(pose) end }
    local work = Mowing.new({ block = BLOCK, mower = rig })
    local grass, seen, t, lowerAt = Grass.new(BLOCK), {}, 0, nil
    local dt = 0.05
    while work.phase ~= "done" and work.phase ~= "failed" and t < 3 * 3600 do
        rig.state.pose = v:pose()
        -- (the tools are down a second after they were asked for: as the game lowers them)
        local wants = rig.wants or {}
        if wants.lower then lowerAt = lowerAt or t else lowerAt = nil end
        rig.reads.down = lowerAt ~= nil and t - lowerAt >= (q.lowers or 1)
        work:update(dt)
        seen[work:does("M") or "none"] = true
        if rig.command then v:step(dt, rig.command) end
        if rig.reads.down then for _, b in ipairs(v:toolBoxes()) do grass:mow(b) end end
        t = t + dt
    end
    return { work = work, rig = rig, grass = grass, seen = seen, time = t }
end

TestMowingWork = {}

-- Scenario: One mower: the headland first, then lanes back and forth
function TestMowingWork:testFromBesideTheFieldUntilNothingStands()
    local r = run()
    lu.assertEquals(r.work.phase, "done", tostring(r.work.why))
    local left = r.grass:uncut()
    lu.assertTrue(#left == 0, #left .. " squares stand, the first at " .. (left[1] and (left[1].x .. " " .. left[1].z) or ""))
    lu.assertEquals(r.seen, { prepares = true, toItsPlace = true, mows = true, turns = true, folds = true, none = true })
    -- at the end it folds its tools and stands
    lu.assertEquals(r.rig.wants, { work = false, lower = false, fold = true })
    lu.assertEquals(r.rig.command.speed, 0)
end

function TestMowingWork:testItWaitsForItsToolsToBeDown()
    -- (they take 3 s to come down: nothing is left standing for that)
    local r = run({ lowers = 3 })
    lu.assertEquals(r.work.phase, "done", tostring(r.work.why))
    lu.assertEquals(#r.grass:uncut(), 0)
end

--- an order to mow started through work.Crews (order.Desk's table), the game part as a stand-in: the field on the map, the
--- mower read in the field's frame as Lotse.VehicleReader does it
-- Scenario: One mower: the headland first, then lanes back and forth
function TestMowingWork:testAnOrderToMowThroughTheCrews()
    local Crews, Order, FieldShape = require("work.Crews"), require("order.Order"), require("work.FieldShape")
    -- 600 m by 200 m of grass on the map, its middle at (1500, -800), the long side along the map's x
    local cx, cz = 1500, -800
    local corners = { { -300, -100 }, { 300, -100 }, { 300, 100 }, { -300, 100 } }
    local points = {}
    for i, c in ipairs(corners) do points[i] = { x = cx + c[1], z = cz + c[2] } end
    local onMap = Vehicles.mower({ x = cx - 320, z = cz - 110, yaw = math.pi / 2 })
    local grass = Grass.new({ x0 = cx - 300, x1 = cx + 300, z0 = cz - 100, z1 = cz + 100 })
    local frame
    local rig = { id = "M", name = "1050 Vario + GMD 8730", speed = 15 / 3.6, state = {}, reads = {},
                  make = function(pose) return Vehicles.mower(pose) end }
    rig.vehicle = Vehicles.mower(onMap:pose())
    local function read()
        local x, z, yaw = onMap.x, onMap.z, onMap.yaw
        if frame then x, z = FieldShape.seenFrom(frame, x, z); yaw = yaw - frame.yaw end
        rig.vehicle:place({ x = x, z = z, yaw = yaw, speed = onMap.speed })
        rig.state.pose = rig.vehicle:pose()
    end
    read()
    local game, lowered = { hired = {} }, nil
    function game.rig(id) return id == "M" and rig or nil, "no such rig" end
    function game.field() return { points = points, stands = function(x, z) return grass:stands(x, z) end } end
    function game.seenFrom(_, at) frame = at; read() end
    function game.hire(r) game.hired[#game.hired + 1] = r.id; return true end
    function game.read(r, dt)
        read()
        if r.wants and r.wants.lower then lowered = (lowered or 0) + dt else lowered = nil end
        r.reads.down = lowered ~= nil and lowered >= 1
    end
    function game.apply(r, dt)
        if r.command then onMap:step(dt, r.command) end
        if r.reads.down then for _, b in ipairs(onMap:toolBoxes()) do grass:mow(b) end end
    end
    local crews = Crews.new(game)
    local order = Order.new({ field = { id = 9, name = "9" }, work = "mow" })
    order:add({ id = "M", kind = "mower" })
    order:add({ id = "R", kind = "rake" })
    lu.assertTrue(order:start())
    lu.assertEquals({ crews.start(order) }, { true })
    lu.assertEquals(game.hired, { "M" }, "the rake is not driven yet")
    local states, t = {}, 0
    while not crews.isDone(order) and t < 3 * 3600 do
        crews.update(0.05)
        states[tostring(crews.stateOf(order, "M"))] = true
        t = t + 0.05
        lu.assertNil(crews.why(order, "M"))
    end
    lu.assertTrue(crews.isDone(order), "after " .. t .. " s")
    local left = grass:uncut()
    lu.assertEquals(#left, 0, left[1] and string.format("the first at %.2f %.2f", left[1].x, left[1].z))
    lu.assertEquals(states, { waits = true, toField = true, works = true, ["nil"] = true })
    lu.assertEquals({ crews.pause(order, "M") }, { false, "notRunning" }, "done: it is let go")
end

function TestMowingWork:testAFieldTooSmall()
    local v = Vehicles.mower({ x = 0, z = -15, yaw = 0 })
    local rig = { id = "M", vehicle = v, state = { pose = v:pose() }, reads = {}, make = function(p) return Vehicles.mower(p) end }
    local work = Mowing.new({ block = { x0 = 0, x1 = 30, z0 = 0, z1 = 40 }, mower = rig })
    for _ = 1, 50 do work:update(0.05) end
    lu.assertEquals({ work.phase, work.why }, { "failed", "tooSmall" })
    lu.assertNil(rig.command)
end
