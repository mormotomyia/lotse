--[[
A vehicle of the game as the lab's modules need it (features/game_link.feature): the mod's VehicleReader and Controls
with vehicles made by hand, their fields named as in the game's scripts. That those names are the game's, and the same
with the files of real vehicles: test_game_code.lua.
]]
local lu = require("luaunit")

local GAME = LAB .. "/../game"
package.path = GAME .. "/check/?.lua;" .. package.path
local Build = dofile(GAME .. "/build.lua")
local Scene = require("scene")

--- the mod's scripts with the engine's node functions, the lab's own modules, and a record of what the engine is told
local function mod()
    local env = setmetatable({}, { __index = _G })
    Scene.install(env)
    env.Drivable = { CRUISECONTROL_STATE_OFF = 0, CRUISECONTROL_STATE_ACTIVE = 1 }
    env.told = {}
    env.WheelsUtil = { updateWheelsPhysics = function(_, _, speed, pedal, handbrake, stopAndGo)
        env.told = { speed = speed, pedal = pedal, handbrake = handbrake, stopAndGo = stopAndGo }
    end }
    for _, name in ipairs({ "Loader", "BunkerSilos", "VehicleReader", "Controls" }) do
        local fn = assert(loadstring(Build.read(GAME .. "/FS25_Lotse/scripts/" .. name .. ".lua"), "@" .. name))
        setfenv(fn, env)()
    end
    env.Lotse.require = require
    return env
end

local function node(env, parent, x, z, turned)
    local id = env.createTransformGroup("")
    env.setTranslation(id, x, 0, z)
    env.setRotation(id, 0, turned or 0, 0)
    if parent then env.link(parent, id) end
    return id
end

local function wheel(env, body, x, z, more)
    local w = { node = body, repr = node(env, body, x, z), steering = { steeringAxleScale = 0, steeringAxleRotMax = 0 },
                physics = { positionX = x, positionY = 0, positionZ = z, radius = 0.7, width = 0.6, rotSpeed = 0 } }
    for k, v in pairs(more or {}) do
        if k == "scale" then w.steering.steeringAxleScale = v
        elseif k == "axleMax" then w.steering.steeringAxleRotMax = v
        else w.physics[k] = v end
    end
    return w
end

-- what turns its front wheels: both alike, at full lock (0.8 s) as on a circle of 6 m
local LOCK = math.atan(3 / 6)
local FRONT = { rotSpeed = LOCK / 0.8, rotSpeedNeg = LOCK / 0.8, rotMax = LOCK, rotMin = -LOCK }

--- a tractor: rear axle 1 m behind the root node, front axle 2 m ahead of it, hitch 1.8 m behind the root node
local function tractor(env, x, z, yaw)
    local root = node(env, nil, x or 0, z or 0, yaw)
    local centre = node(env, root, 0, -1)
    local v = {
        rootNode = root, components = { { node = root } }, size = { width = 2.5, length = 5, lengthOffset = 0.5 },
        spec_wheels = { steeringCenterNode = centre }, spec_drivable = {}, spec_motorized = {},
        spec_aiDrivable = { agentInfo = { maxBrakeAcceleration = 5 } },
        maxTurningRadius = 6, maxRotTime = 0.8, minRotTime = -0.8, rotatedTime = 0, lastSpeedReal = 0, movingDirection = 0,
        finishedFirstUpdate = true, implements = {},
        joints = { { jointTransform = node(env, root, 0, -1.8), lowerRotLimit = { 0.4, math.rad(50), 0.8 } },
                   { jointTransform = node(env, root, 0, 2.6), lowerRotLimit = { 0, 0, 0 } } },
    }
    local wheels = { wheel(env, root, 0.8, 2, FRONT), wheel(env, root, -0.8, 2, FRONT),
                     wheel(env, root, 0.9, -1), wheel(env, root, -0.9, -1) }
    function v:getWheels() return wheels end
    function v:getReverserDirection() return 1 end
    function v:getAttachedImplements() return self.implements end
    function v:getAttacherJointByJointDescIndex(i) return self.joints[i] end
    function v:getAISteeringSpeed() return 0.001 end
    function v:getSpeedLimit() return math.huge, false end
    function v:getCruiseControlState() return self.cruise or 0 end
    function v:setCruiseControlState(state) self.cruise = state end
    function v:brake(pedal) self.braked = pedal end
    local motor = { getMaximumForwardSpeed = function() return 14 end, getMaximumBackwardSpeed = function() return 9 end,
                    getAccelerationLimit = function() return 2 end,
                    setSpeedLimit = function(m, limit) m.limit = limit end }
    v.motor = motor
    function v:getMotor() return motor end
    return v
end

--- a trailer: hitch 4 m ahead of its root node, axles 2 m and 4 m behind it
local function trailer(env, axles)
    local root = node(env, nil, 0, 0)
    local t = { rootNode = root, components = { { node = root } }, size = { width = 2.6, length = 9, lengthOffset = -0.5 },
                spec_attachable = { steeringAxleAngleScaleStart = 10, steeringAxleAngleScaleEnd = 30,
                                    steeringAxleAngleScaleSpeedDependent = true, steeringAxleAngleSpeed = math.rad(60) * 0.001,
                                    steeringAxleAngle = 0.1 } }
    local wheels = {}
    for _, a in ipairs(axles or { { -2 }, { -4, { scale = -0.7, axleMax = math.rad(15) } } }) do
        wheels[#wheels + 1] = wheel(env, root, 1, a[1], a[2])
        wheels[#wheels + 1] = wheel(env, root, -1, a[1], a[2])
    end
    t.input = { node = node(env, root, 0, 4), rootNode = root }
    function t:getWheels() return wheels end
    function t:getActiveInputAttacherJoint() return self.input end
    function t:getAttacherVehicle() return self.vehicle end
    function t:getSteeringAxleBaseVehicle() return self.vehicle end
    return t
end

local function attach(vehicle, object, joint)
    object.vehicle = vehicle
    vehicle.implements[#vehicle.implements + 1] = { object = object, jointDescIndex = joint or 1 }
end

TestGameVehicle = {}

-- Scenario: A tractor with its trailer, described from the game
function TestGameVehicle:testATractorWithATrailer()
    local env = mod()
    local v, t = tractor(env), trailer(env)
    attach(v, t)
    local reader = assert(env.Lotse.VehicleReader.new(v))
    local m = reader.model
    lu.assertEquals(m.kind, "rig")
    lu.assertTrue(reader.hasTrailer)
    lu.assertAlmostEquals(m.wheelbase, 3, 1e-9)
    lu.assertAlmostEquals(m.minTurningRadius, 6, 1e-9)
    lu.assertAlmostEquals(m.steeringRate, math.atan(3 / 6) / 0.8, 1e-9)
    lu.assertAlmostEquals(m.hitchOffset, 0.8, 1e-9)
    lu.assertAlmostEquals(m.maxArticulation, math.rad(50), 1e-9)
    lu.assertEquals(m.maxSpeed, 14)
    lu.assertAlmostEquals(m.maxReverseSpeed, 10 / 3.6, 1e-9)
    -- round the rear axle: 5 m long, its middle 0.5 m ahead of the root node, which is 1 m ahead of the axle
    lu.assertAlmostEquals(m.tractorFront, 4, 1e-9)
    lu.assertAlmostEquals(m.tractorRear, 1, 1e-9)
    lu.assertEquals(m.tractorWidth, 2.5)
    -- the trailer: 6 m and 8 m behind the hitch, its rear end 9 m
    lu.assertEquals(#m.trailerSpec.axles, 2)
    lu.assertAlmostEquals(m.trailerSpec.axles[1].distance, 6, 1e-9)
    lu.assertAlmostEquals(m.trailerSpec.axles[2].distance, 8, 1e-9)
    lu.assertEquals(m.trailerSpec.axles[1].steerScale, 0)
    lu.assertEquals(m.trailerSpec.axles[2].steerScale, -0.7)
    lu.assertAlmostEquals(m.trailerSpec.axles[2].rotMax, math.rad(15), 1e-9)
    lu.assertAlmostEquals(m.trailerSpec.steering.rate, math.rad(60), 1e-9)
    lu.assertAlmostEquals(m.drawbarLength, (36 + 64) / 14, 1e-9)
    lu.assertAlmostEquals(m.trailerRear, 9 - 100 / 14, 1e-9)
    lu.assertEquals(m.trailerWidth, 2.6)
end

-- Scenario: Where it is, every frame
function TestGameVehicle:testItsSpeedByRoadIsTheOneSetInAutoDrive()
    local env = mod()
    local v = tractor(env)
    local most = env.Lotse.VehicleReader.new(v).model.maxSpeed
    lu.assertAlmostEquals(env.Lotse.VehicleReader.new(v).model.roadSpeed, most, 1e-9, "without AutoDrive: as fast as it can")
    v.ad = { stateModule = { getSpeedLimit = function() return 18 end } }
    lu.assertAlmostEquals(env.Lotse.VehicleReader.new(v).model.roadSpeed, 5, 1e-9)
    v.ad.stateModule.getSpeedLimit = function() return 255 end
    lu.assertAlmostEquals(env.Lotse.VehicleReader.new(v).model.roadSpeed, most, 1e-9)
end

function TestGameVehicle:testWhereItIs()
    local env = mod()
    local yaw = 0.5
    local v, t = tractor(env, 100, 50, yaw), trailer(env)
    attach(v, t)
    local s, c = math.sin(yaw), math.cos(yaw)
    Scene.place(t.rootNode, 90, 40, 0.2)
    local reader = assert(env.Lotse.VehicleReader.new(v))
    v.lastSpeedReal, v.movingDirection, v.rotatedTime = 0.002, -1, 0.4
    local state = reader:update()
    lu.assertAlmostEquals(state.pose.x, 100 - s, 1e-9)          -- (the rear axle is 1 m behind)
    lu.assertAlmostEquals(state.pose.z, 50 - c, 1e-9)
    lu.assertAlmostEquals(state.pose.yaw, yaw, 1e-9)
    lu.assertAlmostEquals(state.pose.speed, -2, 1e-9)           -- backwards, m/s
    -- the trailer's pivot: 100/14 m behind its hitch, which is 4 m ahead of its root node
    lu.assertAlmostEquals(state.trailer.x, 90 + math.sin(0.2) * (4 - 100 / 14), 1e-9)
    lu.assertAlmostEquals(state.trailer.z, 40 + math.cos(0.2) * (4 - 100 / 14), 1e-9)
    lu.assertAlmostEquals(state.trailer.yaw, 0.2, 1e-9)
    local m = reader.model
    lu.assertAlmostEquals(m:articulation(), 0.3, 1e-9)
    lu.assertAlmostEquals(m:curvature(), math.tan(LOCK / 2) / 3, 1e-3)     -- (half the way to full lock, left)
    lu.assertEquals(m.axleAngle, 0.1)
    lu.assertIs(reader:update(), state)                         -- (no garbage every frame)
end

-- Scenario: As seen from a field
function TestGameVehicle:testAsSeenFromAField()
    local env = mod()
    local v, t = tractor(env, 100, 50, 0.5), trailer(env)
    attach(v, t)
    Scene.place(t.rootNode, 90, 40, 0.2)
    local reader = assert(env.Lotse.VehicleReader.new(v))
    local map = { x = reader.state.pose.x, z = reader.state.pose.z, tx = reader.state.trailer.x, tz = reader.state.trailer.z }
    local at = { x = 30, z = -20, yaw = 2.8 }
    reader:seenFrom(at)
    local state, m = reader.state, reader.model
    -- from the field's own x and z back onto the map
    local function onMap(x, z)
        local s, c = math.sin(at.yaw), math.cos(at.yaw)
        return at.x + x * c + z * s, at.z - x * s + z * c
    end
    local x, z = onMap(state.pose.x, state.pose.z)
    lu.assertAlmostEquals(x, map.x, 1e-9)
    lu.assertAlmostEquals(z, map.z, 1e-9)
    x, z = onMap(m.tx, m.tz)
    lu.assertAlmostEquals(x, map.tx, 1e-9)
    lu.assertAlmostEquals(z, map.tz, 1e-9)
    lu.assertAlmostEquals(state.pose.yaw, 0.5 - 2.8, 1e-9)
    lu.assertAlmostEquals(m.yaw, 0.5 - 2.8, 1e-9)
    lu.assertAlmostEquals(m.trailerYaw, 0.2 - 2.8, 1e-9)
    reader:seenFrom({ x = 0, z = 0, yaw = -3 })
    lu.assertAlmostEquals(reader.state.pose.yaw, 3.5 - 2 * math.pi, 1e-9)
    reader:seenFrom(nil)
    lu.assertAlmostEquals(reader.state.pose.x, map.x, 1e-9)
end

-- Scenario: A planner plans with the real vehicle's numbers
function TestGameVehicle:testAnotherOneLikeIt()
    local env = mod()
    local v, t = tractor(env, 100, 50, 0.5), trailer(env)
    attach(v, t)
    local reader = assert(env.Lotse.VehicleReader.new(v))
    local like = reader:make({ x = 1, z = 2, yaw = 0.3 })
    lu.assertEquals({ like.x, like.z, like.yaw }, { 1, 2, 0.3 })
    local function same(a, b)
        for _, k in ipairs({ "wheelbase", "minTurningRadius", "hitchOffset", "maxArticulation", "tractorFront", "tractorRear",
                             "tractorWidth", "drawbarLength", "trailerRear", "trailerWidth" }) do
            lu.assertAlmostEquals(a[k], b[k], 1e-9, k)
        end
    end
    same(like, reader.model)
    lu.assertNotEquals(reader.model.x, 1)
    -- what a planner makes of it (it is given the tractor and the trailer)
    same(env.Lotse.require("sim.Vehicles").rig({ x = 0, z = 0, yaw = 0 }, { tractor = reader.model.tractor, trailer = reader.model.trailer }),
         reader.model)
end

function TestGameVehicle:testATractorAlone()
    local env = mod()
    local reader = assert(env.Lotse.VehicleReader.new(tractor(env)))
    lu.assertFalse(reader.hasTrailer)
    lu.assertNil(reader:update().trailer)
    -- nothing of a trailer sticks out of the tractor
    local outline = reader.model:outline()
    for i = 2, 3 do
        lu.assertEquals(outline[i].front + outline[i].rear, 0)
        lu.assertEquals(outline[i].width, 0)
    end
end

function TestGameVehicle:testAFrontWeightMakesItLonger()
    local env = mod()
    local v = tractor(env)
    local root = node(env, v.rootNode, 0, 3)
    attach(v, { rootNode = root, components = { { node = root } }, size = { width = 3, length = 1, lengthOffset = 0 } }, 2)
    local m = assert(env.Lotse.VehicleReader.new(v)).model
    lu.assertAlmostEquals(m.tractorFront, 4.5, 1e-9)
    lu.assertEquals(m.tractorWidth, 3)
    lu.assertEquals(m.hitchOffset, 0)
end

-- Scenario: A chopper with its header
function TestGameVehicle:testAChopper()
    local env = mod()
    local v = tractor(env)          -- (what steers behind: its reference point is the axle that does not steer)
    v.spec_combine = {}
    local root = node(env, v.rootNode, 0, 3)
    local header = { rootNode = root, components = { { node = root } }, spec_cutter = {},
                     size = { width = 8, length = 2, lengthOffset = 0 } }
    local left, right = node(env, root, 3.75, 0), node(env, root, -3.75, 0)
    function header:getAIMarkers() return left, right, left end
    attach(v, header, 2)
    local reader = assert(env.Lotse.VehicleReader.new(v))
    local m = reader.model
    lu.assertEquals(m.kind, "chopper")
    lu.assertAlmostEquals(m.headerAhead, 3, 1e-9)
    lu.assertAlmostEquals(m.headerDepth, 2, 1e-9)
    lu.assertAlmostEquals(m.headerWidth, 7.5, 1e-9)         -- what it cuts, not how wide it is
    lu.assertAlmostEquals(m.bodyFront, 4, 1e-9)
    lu.assertEquals(m.bodyWidth, 2.5)
    lu.assertNil(reader:update().trailer)
    lu.assertNotNil(m.pipe)
end

--- a mower on the tractor's joint: its root `z` m ahead of the tractor's root, its AI markers `front` m ahead of that and `depth`
--- deep, `width` m apart (as the game's AIImplement has them); markers = false: it has none
local function mowerOn(env, v, joint, z, front, depth, width, markers)
    local root = node(env, v.rootNode, 0, z)
    local m = { rootNode = root, components = { { node = root } }, spec_mower = {}, size = { width = width + 0.4, length = depth + 1, lengthOffset = front - depth / 2 } }
    if markers ~= false then
        local left, right, back = node(env, root, width / 2, front), node(env, root, -width / 2, front), node(env, root, 0, front - depth)
        function m:getAIMarkers() return left, right, back end
    end
    attach(v, m, joint)
    return m
end

-- Scenario: A mower and a rake get their roles by what they are
function TestGameVehicle:testATractorWithMowersFrontAndRear()
    local env = mod()
    local alone = assert(env.Lotse.VehicleReader.new(tractor(env))).model
    local v = tractor(env)
    -- (the reference point is the rear axle, 1 m behind the root node)
    mowerOn(env, v, 2, 3, 0.9, 1.8, 3.1)
    mowerOn(env, v, 1, -2.3, 0, 1.8, 8.3)
    local reader = assert(env.Lotse.VehicleReader.new(v))
    local m = reader.model
    lu.assertEquals(m.kind, "mower")
    lu.assertFalse(reader.hasTrailer)
    lu.assertEquals(#m.tools, 2)
    lu.assertAlmostEquals(m.tools[1].ahead, 4.9, 1e-9)
    lu.assertAlmostEquals(m.tools[1].depth, 1.8, 1e-9)
    lu.assertAlmostEquals(m.tools[1].width, 3.1, 1e-9)
    lu.assertAlmostEquals(m.tools[2].ahead, -1.3, 1e-9)
    lu.assertAlmostEquals(m.tools[2].width, 8.3, 1e-9)
    lu.assertAlmostEquals(m.workingWidth, 8.3, 1e-9)
    -- the tractor is as long as it is alone: the tools are boxes of their own
    lu.assertAlmostEquals(m.tractorFront, alone.tractorFront, 1e-9)
    lu.assertAlmostEquals(m.tractorRear, alone.tractorRear, 1e-9)
    -- one more like it
    local other = reader:make({ x = 5, z = 5, yaw = 1 })
    lu.assertEquals({ other.kind, #other.tools, other.x }, { "mower", 2, 5 })
end

-- (folded for the road its markers are close together: the width the shop gives is the one it mows)
function TestGameVehicle:testAFoldedMowerByTheWidthTheShopGives()
    local env = mod()
    local items = {
        ["data/vehicles/kuhn/gmd8730/gmd8730.xml"] = { xmlFilename = "gmd8730", specs = nil },
        ["data/vehicles/other/mower.xml"] = { specs = { workingWidth = { width = 9.4, minWidth = 9.4 },
                                                        workingWidthConfig = { folding = { { width = 9.4 }, { width = 10.2 } } } } },
    }
    env.g_storeManager = { getItemByXMLFilename = function(_, name) return items[name] end }
    env.StoreItemUtil = { loadSpecsFromXML = function(item)
        item.specs = item.specs or { workingWidth = { width = 8.3, minWidth = 8.3 } }
    end }
    local v = tractor(env)
    local m = mowerOn(env, v, 1, -2.3, 0, 1.8, 2.9)
    m.configFileName = "data/vehicles/kuhn/gmd8730/gmd8730.xml"
    lu.assertAlmostEquals(assert(env.Lotse.VehicleReader.new(v)).model.tools[1].width, 8.3, 1e-9)
    -- a width of its own for the configuration it was bought with
    m.configFileName, m.configurations = "data/vehicles/other/mower.xml", { folding = 2 }
    lu.assertAlmostEquals(assert(env.Lotse.VehicleReader.new(v)).model.tools[1].width, 10.2, 1e-9)
    -- not in the shop: as its markers have it
    m.configFileName = "mods/unknown.xml"
    lu.assertAlmostEquals(assert(env.Lotse.VehicleReader.new(v)).model.tools[1].width, 2.9, 1e-9)
end

function TestGameVehicle:testAMowerWithoutMarkersBySize()
    local env = mod()
    local v = tractor(env)
    mowerOn(env, v, 1, -2.3, 0, 1.8, 8.3, false)
    local m = assert(env.Lotse.VehicleReader.new(v)).model
    lu.assertEquals(m.kind, "mower")
    lu.assertAlmostEquals(m.tools[1].width, 8.7, 1e-9, "as wide as it is")
end

-- Scenario: A vehicle it cannot drive is left alone, and it says why
function TestGameVehicle:testWhatItCannotDrive()
    local env = mod()
    local function why(change)
        local v, t = tractor(env), trailer(env)
        attach(v, t)
        change(v, t)
        local reader, reason = env.Lotse.VehicleReader.new(v)
        lu.assertNil(reader)
        return reason
    end
    lu.assertStrContains(why(function(v) v.spec_motorized = nil end), "does not drive itself")
    lu.assertStrContains(why(function(v) v.spec_articulatedAxis = { componentJoint = {} } end), "bending in the middle")
    lu.assertStrContains(why(function(v) v.getReverserDirection = function() return -1 end end), "seat is turned round")
    lu.assertStrContains(why(function(v) v.maxTurningRadius = nil end), "no steered wheels")
    lu.assertStrContains(why(function(v) v.spec_combine = {} end), "harvester with a trailer")
    lu.assertStrContains(why(function(v) attach(v, trailer(env)) end), "more than one trailer")
    lu.assertStrContains(why(function(_, t)
        local second = trailer(env)
        function t:getAttachedImplements() return { { object = second } } end
    end), "more than one trailer")
    lu.assertStrContains(why(function(v) env.setTranslation(v.joints[1].jointTransform, 0, 0, 2.5) end), "hangs in front")
    lu.assertStrContains(why(function(_, t)
        local dolly = node(env, nil, 0, 0)
        t.components[2] = { node = dolly }
        t:getWheels()[1].node = dolly
        t.componentJoints = { { componentIndices = { 1, 2 }, rotLimit = { 0, 1, 0 } } }
    end), "turns with the drawbar")
end

function TestGameVehicle:testAPartThatSwingsWithoutWheelsIsNoDrawbar()
    local env = mod()
    local v, t = tractor(env), trailer(env)
    attach(v, t)
    t.components[2] = { node = node(env, nil, 0, 0) }          -- a tailgate
    t.componentJoints = { { componentIndices = { 1, 2 }, rotLimit = { 0, 1, 0 } } }
    lu.assertNotNil(env.Lotse.VehicleReader.new(v))
end

function TestGameVehicle:testACasteringAxleDoesNotHoldTheTrailer()
    local env = mod()
    local v, t = tractor(env), trailer(env, { { -2 }, { -5, { versatileYRot = true } } })
    attach(v, t)
    local m = assert(env.Lotse.VehicleReader.new(v)).model
    lu.assertAlmostEquals(m.drawbarLength, 6, 1e-9)
end

function TestGameVehicle:testAnotherTrailerIsNoticed()
    local env = mod()
    local v, t = tractor(env), trailer(env)
    attach(v, t)
    local reader = assert(env.Lotse.VehicleReader.new(v))
    lu.assertTrue(reader:isSame())
    t.vehicle = nil
    lu.assertFalse(reader:isSame())
end

TestGameControls = {}

-- Scenario: Steering wheel and pedals
function TestGameControls:testItSteersAtTheHelpersSpeed()
    local env = mod()
    local v = tractor(env)
    local r = assert(env.Lotse.VehicleReader.new(v))
    local half = r:steeringFor(1 / 12)
    lu.assertTrue(half > 0.4 and half < 0.5, half)
    env.Lotse.Controls.apply(r, 100, { curvature = 1 / 12, speed = 3 })     -- left; 0.1 s
    lu.assertAlmostEquals(v.rotatedTime, 0.1, 1e-9)
    for _ = 1, 10 do env.Lotse.Controls.apply(r, 100, { curvature = 1 / 12, speed = 3 }) end
    lu.assertAlmostEquals(v.rotatedTime, half, 1e-9)
    for _ = 1, 20 do env.Lotse.Controls.apply(r, 100, { curvature = -1, speed = 3 }) end
    lu.assertAlmostEquals(v.rotatedTime, -0.8, 1e-9)                        -- no further than full lock
end

function TestGameControls:testForwardsBackwardsAndStop()
    local env = mod()
    local v = tractor(env)
    local r = assert(env.Lotse.VehicleReader.new(v))
    v.lastSpeedReal, v.movingDirection = 0.001, 1
    env.Lotse.Controls.apply(r, 16, { curvature = 0, speed = 3 })
    lu.assertAlmostEquals(v.motor.limit, 10.8, 1e-9)                        -- km/h
    lu.assertEquals(env.told, { speed = 0.001, pedal = 1, handbrake = false, stopAndGo = true })
    lu.assertEquals(v.cruise, 1)
    env.Lotse.Controls.apply(r, 16, { curvature = 0, speed = -1.5 })
    lu.assertAlmostEquals(v.motor.limit, 5.4, 1e-9)
    lu.assertEquals(env.told.pedal, -1)
    env.Lotse.Controls.apply(r, 16, { curvature = 0, speed = 0 })
    lu.assertEquals(env.told.pedal, 0)
    lu.assertTrue(env.told.handbrake)
    env.Lotse.Controls.release(v)
    lu.assertEquals(v.cruise, 0)
    lu.assertEquals(v.braked, 1)
end

function TestGameControls:testAToolAtWorkMayAllowLess()
    local env = mod()
    local v = tractor(env)
    function v:getSpeedLimit() return 8, true end
    local r = assert(env.Lotse.VehicleReader.new(v))
    env.Lotse.Controls.apply(r, 16, { curvature = 0, speed = 3 })
    lu.assertEquals(v.motor.limit, 8)
end
