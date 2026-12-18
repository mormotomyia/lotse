--[[
FS25_Lotse - VehicleReader
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A vehicle of the game as the decisions of drive-lab need it: an object of sim.Vehicles (rig or chopper) with the real
vehicle's numbers, moved along with it every frame. drive-lab/tests/test_game_vehicle.lua describes it; with the files
of real vehicles: test_game_code.lua.

  local reader, why = Lotse.VehicleReader.new(vehicle)      nil and why: one the modules cannot drive (yet)
  reader.model                                              what Vehicles.rig / Vehicles.chopper give
  reader.hasTrailer
  reader:update() -> { pose = {x, z, yaw, speed}, trailer = {x, z, yaw} or nil }      (the same tables every frame)
  reader:seenFrom(at)                                       from now on as seen from a place { x, z, yaw } on the map
  reader:make(pose) -> another one like model, there
  reader:isSame() -> is the trailer still the one it was read with
  reader:steeringFor(curvature) -> the rotatedTime that makes it drive that curvature (1/m, > 0 left)
  reader:curvatureAt(rotatedTime)

Where the numbers come from (names as in the game's scripts):
  reference point      spec_wheels.steeringCenterNode: the point the game's own steering turns round, the middle of the
                       axle that does not steer: a tractor's rear axle, a chopper's front axle, as in the lab
  wheelbase            the steered wheels' distance from it
  minTurningRadius     vehicle.maxTurningRadius (the game's name; worked out at the same point)
  steeringRate         full lock (maxRotTime) at getAISteeringSpeed
  sizes                vehicle.size, with everything attached that does not swing (a front weight)
  hitch                the attacher joint's jointTransform; on the trailer its active input attacher joint
  maxArticulation      how far that joint lets it swing (implement.jointRotLimit)
  trailer axles        its wheels; steered ones: wheel.steering, spec_attachable.steeringAxle...; castering ones not
  load                 spec_fillUnit: where the game aims a chopper's pipe
  drop                 its discharge (Lotse.BunkerSilos.discharge): l/s and how wide, where it tips (a bunker silo)
  header               the attached cutter: its working width (getAIMarkers), its size
  tools                a mower's (one that hangs on it, or itself): as wide as the shop says (storeData specs workingWidth),
                       where it is by its AI markers (getAIMarkers), else its size
  roadSpeed            AutoDrive's speed limit for the vehicle, without AutoDrive its top speed
Steering: the game turns every steered wheel in proportion to rotatedTime, so between straight ahead and full lock they
do not agree on one centre. Its own getSteeringRotTimeByCurvature takes the wheel that gets there first; the others lag
behind, and the vehicle turns up to 30 % less than asked for (a Jaguar 990 on tracks). Here the wheels' side slip
balances about the reference point, as a trailer's does in sim.Vehicles: each wheel at x to the left and z ahead, turned
by d, gives k = sum(z tan d) / sum(z^2 + x z tan d).
Not in the game, so the lab's values stay: acceleration and deceleration (at most what the game's own helper plans
with), where the trailer's body begins behind the drawbar, and the chopper's pipe.
]]

local Reader = {}
Reader.__index = Reader
Lotse.VehicleReader = Reader

local SWINGS = math.rad(5)          -- a joint that turns further than this carries a trailer, not a mounted tool
local SAME_AXLE = 0.4               -- m: wheels this near each other along the vehicle are one axle

local abs, atan, atan2, max, min = math.abs, math.atan, math.atan2, math.max, math.min

--- where a node is in another one's frame: to its left, ahead of it
local function at(node, frame, x, y, z)
    local dx, _, dz = localToLocal(node, frame, x or 0, y or 0, z or 0)
    return dx, dz
end

--- how far the vehicle or tool reaches ahead of and behind the frame's origin, by its size
local function reach(object, frame)
    local size = object.size
    local _, front = at(object.rootNode, frame, 0, 0, size.lengthOffset + size.length / 2)
    local _, rear = at(object.rootNode, frame, 0, 0, size.lengthOffset - size.length / 2)
    return max(front, rear), min(front, rear), size.width
end

local function implements(object)
    return object.getAttachedImplements ~= nil and object:getAttachedImplements() or {}
end

--- how far the implement's joint lets it swing to a side (rad)
local function swing(vehicle, implement)
    local joint = vehicle:getAttacherJointByJointDescIndex(implement.jointDescIndex)
    return abs(implement.jointRotLimit and implement.jointRotLimit[2] or joint.lowerRotLimit[2]), joint
end

local function wheelsOf(object)
    return object.getWheels ~= nil and object:getWheels() or {}
end

---------------------------------------------------------------------------------------------------------------------
-- the trailer
---------------------------------------------------------------------------------------------------------------------

--- is it made of two parts that turn against each other, each on its wheels or on the hitch (a turntable)
local function bends(object, input)
    local carries = { [input.rootNode] = true }
    for _, wheel in ipairs(wheelsOf(object)) do carries[wheel.node] = true end
    for _, joint in ipairs(object.componentJoints or {}) do
        local a, b = object.components[joint.componentIndices[1]], object.components[joint.componentIndices[2]]
        if abs(joint.rotLimit[2]) > SWINGS and carries[a.node] and carries[b.node] then return true end
    end
    return false
end

--- its axles, m behind the hitch: { { distance, steerScale, rotMax } ... } and how wide, how big its wheels are
local function axlesOf(object, body, hitchZ)
    local axles = {}
    local left, right, radius, width = -math.huge, math.huge, 0, 0
    -- (does the game steer its axles at all behind this tractor)
    local steers = object.getSteeringAxleBaseVehicle == nil or object:getSteeringAxleBaseVehicle() ~= nil
    for _, wheel in ipairs(wheelsOf(object)) do
        if not wheel.physics.versatileYRot then
            -- (where it stands on the ground: its drive node as it was loaded, not turned by steering)
            local p = wheel.physics
            local x, z = at(wheel.node, body, p.positionX, p.positionY, p.positionZ)
            local distance, axle = hitchZ - z, nil
            for _, a in ipairs(axles) do
                if abs(a.distance - distance) < SAME_AXLE then axle = a end
            end
            if axle == nil then
                axle = { distance = distance, n = 0 }
                axles[#axles + 1] = axle
            end
            axle.n = axle.n + 1
            axle.distance = axle.distance + (distance - axle.distance) / axle.n
            local scale = steers and wheel.steering.steeringAxleScale or 0
            if scale ~= 0 then axle.steerScale, axle.rotMax = scale, abs(wheel.steering.steeringAxleRotMax) end
            left, right = max(left, x), min(right, x)
            radius, width = max(radius, wheel.physics.radius), max(width, wheel.physics.width)
        end
    end
    table.sort(axles, function(a, b) return a.distance < b.distance end)
    for _, a in ipairs(axles) do a.n = nil end
    return axles, left - right, radius, width
end

--- where the game aims a chopper's pipe, m behind the hitch, or nil (nothing to fill from above)
local function loadOf(object, body, hitchZ)
    if object.spec_fillUnit == nil then return nil end
    for _, unit in ipairs(object.spec_fillUnit.fillUnits) do
        local aim = unit.autoAimTarget
        if aim ~= nil and aim.node ~= nil and aim.startZ ~= nil and aim.endZ ~= nil then
            local frame = getParent(aim.node)
            local from, to = aim.startZ, aim.endZ
            if aim.invert then from, to = to, from end
            local _, first = at(frame, body, aim.baseTrans[1], aim.baseTrans[2], from)
            local _, last = at(frame, body, aim.baseTrans[1], aim.baseTrans[2], to)
            return { first = hitchZ - first, last = hitchZ - last, startFill = aim.startPercentage,
                     capacity = unit.capacity }
        end
    end
    return nil
end

--- the trailer as sim.Vehicles takes it, or nil and why not
local function trailerOf(object)
    local input = object:getActiveInputAttacherJoint()
    if bends(object, input) then return nil, "its trailer has a front axle that turns with the drawbar" end
    local body = object.components[1].node
    local _, hitchZ = at(input.node, body)
    local axles, track, radius, width = axlesOf(object, body, hitchZ)
    if #axles == 0 or axles[1].distance <= 0 then return nil, "its trailer has no axle behind the hitch" end
    for _, implement in ipairs(implements(object)) do
        if #wheelsOf(implement.object) > 0 then return nil, "it pulls more than one trailer" end
    end
    local _, rear, wide = reach(object, body)
    local spec = object.spec_attachable
    local steering = { startSpeed = spec.steeringAxleAngleScaleStart, endSpeed = spec.steeringAxleAngleScaleEnd,
                       -- (the game does not steer them backwards behind a helper, whatever the trailer's file says)
                       backwards = false, rate = spec.steeringAxleAngleSpeed * 1000 }
    if not spec.steeringAxleAngleScaleSpeedDependent then steering.endSpeed = steering.startSpeed end
    local drop = Lotse.BunkerSilos.discharge(object)
    return { axles = axles, steering = steering, length = hitchZ - rear, width = wide, track = track,
             tyreRadius = radius, tyreWidth = width, load = loadOf(object, body, hitchZ), hitchZ = hitchZ,
             drop = drop and { rate = drop.rate, width = drop.width } or nil }
end

---------------------------------------------------------------------------------------------------------------------
-- the vehicle
---------------------------------------------------------------------------------------------------------------------

--- what of it the modules cannot drive, or nil
local function refuses(vehicle)
    local wheels = vehicle.spec_wheels
    if vehicle.spec_drivable == nil or wheels == nil or vehicle.spec_motorized == nil then return "it does not drive itself" end
    if vehicle.spec_articulatedAxis ~= nil and vehicle.spec_articulatedAxis.componentJoint ~= nil then
        return "it steers by bending in the middle"
    end
    if vehicle:getReverserDirection() < 0 then return "its seat is turned round" end
    if wheels.steeringCenterNode == nil or vehicle.maxTurningRadius == nil then return "it has no steered wheels" end
    return nil
end

--- the steered wheels furthest from the reference point
local function wheelbaseOf(vehicle, centre)
    local base = 0
    for _, wheel in ipairs(wheelsOf(vehicle)) do
        if wheel.physics.rotSpeed ~= nil and wheel.physics.rotSpeed ~= 0 then
            local _, z = at(wheel.repr, centre)
            base = max(base, abs(z))
        end
    end
    return base
end

local STEPS = 20            -- of rotatedTime from straight ahead to full lock

--- the curvature the wheels give at rotatedTime
local function curvatureOf(wheels, time)
    local above, below = 0, 0
    for _, w in ipairs(wheels) do
        local angle = time * (time > 0 and w.speed or w.speedNeg)
        local t = math.tan(max(w.lo, min(w.hi, angle)))
        above, below = above + w.z * t, below + w.z * w.z + w.x * w.z * t
    end
    return above / below
end

--- rotatedTime and curvature from full lock right to full lock left: { times, curvatures }
local function steeringOf(vehicle, centre)
    local wheels = {}
    for _, wheel in ipairs(wheelsOf(vehicle)) do
        local p = wheel.physics
        if p.rotSpeed ~= nil and p.rotSpeed ~= 0 then
            local x, z = at(wheel.repr, centre)
            wheels[#wheels + 1] = { x = x, z = z, speed = p.rotSpeed, speedNeg = p.rotSpeedNeg or p.rotSpeed,
                                    lo = p.rotMin, hi = p.rotMax }
        end
    end
    local times, curvatures = {}, {}
    for i = -STEPS, STEPS do
        local time = i < 0 and -i / STEPS * vehicle.minRotTime or i / STEPS * vehicle.maxRotTime
        times[#times + 1], curvatures[#curvatures + 1] = time, curvatureOf(wheels, time)
    end
    return { times = times, curvatures = curvatures }
end

--- from a rising list to another one, between its entries
local function across(from, to, value)
    local n = #from
    if value <= from[1] then return to[1] end
    if value >= from[n] then return to[n] end
    local lo, hi = 1, n
    while hi - lo > 1 do
        local mid = math.floor((lo + hi) / 2)
        if from[mid] <= value then lo = mid else hi = mid end
    end
    return to[lo] + (to[hi] - to[lo]) * (value - from[lo]) / (from[hi] - from[lo])
end

--- what is the same for both kinds
local function common(vehicle, centre, base, lab)
    local motor = vehicle:getMotor()
    local radius = vehicle.maxTurningRadius
    local plan = vehicle.spec_aiDrivable and vehicle.spec_aiDrivable.agentInfo.maxBrakeAcceleration or math.huge
    return {
        wheelbase = base, minTurningRadius = radius,
        steeringRate = atan(base / radius) / (vehicle.maxRotTime / (vehicle:getAISteeringSpeed() * 1000)),
        maxSpeed = motor:getMaximumForwardSpeed(),
        maxReverseSpeed = min(lab.maxReverseSpeed, motor:getMaximumBackwardSpeed()),
        acceleration = min(lab.acceleration, motor:getAccelerationLimit()),
        deceleration = min(lab.deceleration, plan),
    }
end

local function rigOf(vehicle, centre, params, hung)
    local front, rear, width = reach(vehicle, centre)
    local trailer, why
    for _, h in ipairs(hung) do
        if h.swings then
            if trailer then return nil, "it pulls more than one trailer" end
            trailer, why = trailerOf(h.object)
            if not trailer then return nil, why end
            local _, hitch = at(h.joint.jointTransform, centre)
            if hitch >= 0 then return nil, "its trailer hangs in front" end
            params.hitchOffset, params.maxArticulation = -hitch, min(h.swing, math.pi / 2)
            params.trailerObject = h.object
        else
            local f, r, w = reach(h.object, centre)
            front, rear, width = max(front, f), min(rear, r), max(width, w)
        end
    end
    params.tractorFront, params.tractorRear, params.tractorWidth = front, -rear, width
    if trailer == nil then
        -- (Vehicles.rig always has a trailer: one without any size, where the tractor stands)
        trailer = { axles = { { distance = 0.1 } }, front = 0, rear = 0, width = 0, drawbar = { length = 0, width = 0 } }
        params.hitchOffset = 0
    end
    params.trailer = trailer
    return params
end

--- the working width the shop gives for it (its storeData, Vehicle.loadSpecValueWorkingWidth; a configuration with a width of its
--- own, loadSpecValueWorkingWidthConfig, the one it was bought with): the same folded or not. nil: not in the shop
local function shopWidth(object)
    if g_storeManager == nil or object.configFileName == nil then return nil end
    local item = g_storeManager:getItemByXMLFilename(object.configFileName)
    if item == nil then return nil end
    StoreItemUtil.loadSpecsFromXML(item)
    local specs = item.specs
    if specs == nil then return nil end
    for name, widths in pairs(specs.workingWidthConfig or {}) do
        local chosen = object.configurations ~= nil and object.configurations[name] or nil
        if chosen ~= nil and widths[chosen] ~= nil and widths[chosen].width ~= nil then return widths[chosen].width end
    end
    return specs.workingWidth ~= nil and specs.workingWidth.width or nil
end

--- a mower as a box of what it cuts (features/mowing.feature): as wide as the shop says (folded for the road, its markers are
--- close together); where it is by its AI markers, as the game's own helper has it (AIImplement:getAIMarkers: left and right at
--- its front edge, back behind); without them by its size
local function toolOf(object, centre)
    local left, right, back
    local wide = shopWidth(object)
    if object.getAIMarkers ~= nil then left, right, back = object:getAIMarkers() end
    if left ~= nil and right ~= nil then
        local lx, lz = at(left, centre)
        local rx, rz = at(right, centre)
        local ahead = max(lz, rz)
        local bz = ahead - 1.5
        if back ~= nil then
            local _, z = at(back, centre)
            bz = z
        end
        -- (to one side only where its markers say so unfolded: folded they may be anywhere)
        local width = abs(lx - rx)
        local aside = (wide == nil or abs(width - wide) < 0.3) and (lx + rx) / 2 or 0
        return { ahead = ahead, depth = max(0.5, ahead - bz), width = wide or width, aside = aside }
    end
    local f, r, w = reach(object, centre)
    return { ahead = f, depth = f - r, width = wide or w, aside = 0 }
end

--- a tractor with mowers front and rear, or a self-propelled mower: its tools apart from its body
local function mowerOf(vehicle, centre, params, hung)
    local front, rear, width = reach(vehicle, centre)
    local tools = {}
    if vehicle.spec_mower ~= nil then tools[#tools + 1] = toolOf(vehicle, centre) end
    for _, h in ipairs(hung) do
        if h.swings then return nil, "a mower with a trailer" end
        if h.object.spec_mower ~= nil then
            tools[#tools + 1] = toolOf(h.object, centre)
        else
            local f, r, w = reach(h.object, centre)
            front, rear, width = max(front, f), min(rear, r), max(width, w)
        end
    end
    params.tractorFront, params.tractorRear, params.tractorWidth = front, -rear, width
    params.tools = tools
    return params
end

--- does it mow: is it a mower, or does one hang on it
local function mows(vehicle, hung)
    if vehicle.spec_mower ~= nil then return true end
    for _, h in ipairs(hung) do if h.object.spec_mower ~= nil then return true end end
    return false
end

local function chopperOf(vehicle, centre, params, hung)
    local front, rear, width = reach(vehicle, centre)
    for _, h in ipairs(hung) do
        if h.swings then return nil, "a harvester with a trailer" end
        local f, r, w = reach(h.object, centre)
        if h.object.spec_cutter ~= nil then
            local leftMarker, rightMarker
            if h.object.getAIMarkers ~= nil then leftMarker, rightMarker = h.object:getAIMarkers() end
            if leftMarker ~= nil and rightMarker ~= nil then w = abs((at(leftMarker, rightMarker))) end
            params.headerAhead, params.headerDepth, params.headerWidth = r, f - r, w
        else
            front, rear, width = max(front, f), min(rear, r), max(width, w)
        end
    end
    if params.headerAhead == nil then params.headerAhead, params.headerDepth, params.headerWidth = front, 0, width end
    params.bodyFront, params.bodyRear, params.bodyWidth = front, -rear, width
    return params
end

--- m/s by road: the limit the player has set in AutoDrive (km/h; its top speed unless he has changed it)
local function roadSpeedOf(vehicle, most)
    local state = vehicle.ad ~= nil and vehicle.ad.stateModule or nil
    if state == nil or state.getSpeedLimit == nil then return most end
    return min(most, state:getSpeedLimit() / 3.6)
end

function Reader.new(vehicle)
    local why = refuses(vehicle)
    if why then return nil, why end
    local Vehicles = Lotse.require("sim.Vehicles")
    local centre = vehicle.spec_wheels.steeringCenterNode
    local base = wheelbaseOf(vehicle, centre)
    if base <= 0 then return nil, "it has no steered wheels" end

    local hung = {}
    for _, implement in ipairs(implements(vehicle)) do
        if implement.object ~= nil then
            local angle, joint = swing(vehicle, implement)
            hung[#hung + 1] = { object = implement.object, joint = joint, swing = angle,
                                swings = angle > SWINGS and #wheelsOf(implement.object) > 0 }
        end
    end

    local chops = vehicle.spec_combine ~= nil
    local params = common(vehicle, centre, base, chops and Vehicles.CHOPPER or Vehicles.RIG)
    local mower = not chops and mows(vehicle, hung)
    params, why = (chops and chopperOf or mower and mowerOf or rigOf)(vehicle, centre, params, hung)
    if not params then return nil, why end

    local self = setmetatable({}, Reader)
    self.vehicle, self.centre, self.body = vehicle, centre, vehicle.components[1].node
    self.trailerObject = params.trailerObject
    self.hasTrailer = self.trailerObject ~= nil
    params.trailerObject = nil
    if self.hasTrailer then
        self.trailerBody = self.trailerObject.components[1].node
        self.hitchZ = params.trailer.hitchZ
        params.trailer.hitchZ = nil
    end
    -- (the planners make vehicles of their own from these: its numbers in place of a tractor's name)
    if not chops then
        params.tractor = {}
        for k, v in pairs(params) do
            if k ~= "trailer" and k ~= "tractor" then params.tractor[k] = v end
        end
    end
    params.roadSpeed = roadSpeedOf(vehicle, params.maxSpeed)
    self.params, self.chops, self.mows = params, chops, mower
    self.model = self:make({ x = 0, z = 0, yaw = 0 })
    self.steers = steeringOf(vehicle, centre)
    self.state = { pose = {}, trailer = self.hasTrailer and {} or nil }
    self:update()
    return self
end

--- one more of it, at a pose: what the modules drive in thought
function Reader:make(pose)
    local Vehicles = Lotse.require("sim.Vehicles")
    if self.chops then return Vehicles.chopper(pose, self.params) end
    if self.mows then
        local m = Vehicles.mower(pose, self.params)
        m.roadSpeed = self.params.roadSpeed
        return m
    end
    local rig = Vehicles.rig(pose, self.params)
    rig.hasTrailer, rig.roadSpeed = self.hasTrailer, self.params.roadSpeed
    return rig
end

--- where it is, is said from now on as seen from `at` = { x, z, yaw }, a place on the map (a field: its own frame); nil: on the map
function Reader:seenFrom(at)
    self.frame = at and { x = at.x, z = at.z, yaw = at.yaw, sin = math.sin(at.yaw), cos = math.cos(at.yaw) } or nil
    self:update()
end

--- is what hangs on it still the same trailer
function Reader:isSame()
    if self.trailerObject == nil then return true end
    return self.trailerObject:getAttacherVehicle() == self.vehicle
end

function Reader:steeringFor(curvature)
    return across(self.steers.curvatures, self.steers.times, curvature)
end

function Reader:curvatureAt(rotatedTime)
    return across(self.steers.times, self.steers.curvatures, rotatedTime)
end

--- a place and heading on the map, seen from a frame (Reader:seenFrom)
local function seen(frame, x, z, yaw)
    if frame == nil then return x, z, yaw end
    local dx, dz = x - frame.x, z - frame.z
    yaw = yaw - frame.yaw
    if yaw > math.pi then yaw = yaw - 2 * math.pi elseif yaw <= -math.pi then yaw = yaw + 2 * math.pi end
    return dx * frame.cos - dz * frame.sin, dx * frame.sin + dz * frame.cos, yaw
end

function Reader:update()
    local vehicle, model, pose = self.vehicle, self.model, self.state.pose
    local x, _, z = getWorldTranslation(self.centre)
    local dirX, _, dirZ = localDirectionToWorld(self.body, 0, 0, 1)
    pose.x, pose.z, pose.yaw = seen(self.frame, x, z, atan2(dirX, dirZ))
    x, z = pose.x, pose.z
    pose.speed = vehicle.lastSpeedReal * vehicle.movingDirection * 1000           -- (the game: m/ms)
    model.x, model.z, model.yaw, model.speed = x, z, pose.yaw, pose.speed
    model.steering = atan(model.wheelbase * self:curvatureAt(vehicle.rotatedTime))
    if self.trailerObject ~= nil then
        local trailer = self.state.trailer
        local tx, _, tz = localToWorld(self.trailerBody, 0, 0, self.hitchZ - model.drawbarLength)
        local tDirX, _, tDirZ = localDirectionToWorld(self.trailerBody, 0, 0, 1)
        trailer.x, trailer.z, trailer.yaw = seen(self.frame, tx, tz, atan2(tDirX, tDirZ))
        model.tx, model.tz, model.trailerYaw = trailer.x, trailer.z, trailer.yaw
        model.axleAngle = self.trailerObject.spec_attachable.steeringAxleAngle
    elseif model.trailerSpec ~= nil then
        model.tx, model.tz, model.trailerYaw = x, z, pose.yaw
    end
    return self.state
end
