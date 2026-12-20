--[[
Vehicle - vehicles of the game outside the game: built from a real vehicle's own files (.xml, .i3d), their functions
the game's scripts' own; and their motion.

  Vehicle.load(game, { xml, i3d, wheels = 1 (which wheelConfiguration with wheels of its own), kind specs... }) -> vehicle
     wheels and steering through WheelPhysics / WheelSteering:loadFromXML and Wheels:loadAckermannSteeringFromXML;
     joints, size, forced steering of the axles and pipe target read from the xml under the game's names
     Reading a field or calling a function no script of the game's vehicles has is an error.
  Vehicle.attach(game, vehicle, tool, jointType)
  Vehicle.place(vehicle, pose, articulation)
  Vehicle.Motion.new(game, vehicle) -> motion; motion:step(dt ms)
     moves it by what the mod and the game's code told the engine: the wheels' angles the game's WheelPhysics makes
     of rotatedTime, accelerator and brake (controlVehicle, wheel:setBrakePedal). Bicycle and trailer as in
     sim.Vehicles (Rig:step), with that trailer's numbers given by the caller: not the ones the mod read.
]]

local GiantsXml = require("giants_xml")
local Scene = require("scene")
local Game = require("game")

local Vehicle = {}

---------------------------------------------------------------------------------------------------------------------
-- the vehicle's xml: values by the type the game registers for a path
---------------------------------------------------------------------------------------------------------------------

local function child(node, step)
    local name, index = step:match("^(.-)%((%d+)%)$")
    name, index = name or step, tonumber(index or 0)
    for _, c in ipairs(node.children) do
        if c.name == name then
            if index == 0 then return c end
            index = index - 1
        end
    end
    return nil
end

--- the node of a path and its attribute's text (or its own)
local function lookup(node, path)
    local steps, attribute = path:match("^([^#]*)#?(.*)$")
    for step in steps:gmatch("[^%.]+") do
        node = child(node, step)
        if node == nil then return nil end
    end
    return node, attribute ~= "" and node.attrs[attribute] or attribute == "" and node.text or nil
end

local Xml = {}
Xml.__index = Xml

function Xml:register(kind, path) self.types[path] = kind end

function Xml:hasProperty(path) return (lookup(self.doc, path)) ~= nil end

local function convert(kind, text, components, mappings, asTable)
    if kind == "BOOL" then return text == "true" end
    if kind == "NODE_INDEX" then return Scene.indexToObject(components, text, mappings) end
    if kind == "STRING" then return text end
    local scale = (kind == "ANGLE" or kind == "VECTOR_ROT") and math.pi / 180 or 1
    local out = {}
    for v in tostring(text):gmatch("%S+") do out[#out + 1] = tonumber(v) * scale end
    if kind:match("^VECTOR") and not asTable then return unpack(out) end
    return kind:match("^VECTOR") and out or out[1]
end

function Xml:getValue(path, default, a, b)
    local kind = self.types[(path:gsub("%(%d+%)", "(?)"))]
    if kind == nil then error("the game registers no value " .. path, 2) end
    local _, text = lookup(self.doc, path)
    if text == nil then
        -- (defaults of angles are in degrees too: IKUtil gives its limits as -180 and 180)
        return kind == "ANGLE" and type(default) == "number" and math.rad(default) or default
    end
    local asTable = a == true or b == true
    return convert(kind, text, a ~= true and a or nil, b ~= true and b or nil, asTable)
end

--- one wheel of the xml, as WheelXMLObject gives it (without its tyre's own file: radius and width are missing)
local function wheelXml(G, xml, key)
    local types = { types = {} }
    G.WheelPhysics.registerXMLPaths(setmetatable(types, Xml), "")
    G.WheelSteering.registerXMLPaths(types, "")
    types.types[".physics#repr"], types.types[".physics#driveNode"] = "NODE_INDEX", "NODE_INDEX"      -- (Wheel.lua)
    local object = {}
    function object:getValue(path, default, a, b)
        local kind = types.types[path] or types.types[(path:gsub("%(%d+%)", "(?)"))]
        local _, text = lookup(xml.doc, key .. path)
        if text == nil then return default end
        return convert(assert(kind, path), text, a ~= true and a or nil, b ~= true and b or nil, a == true or b == true)
    end
    function object:getXMLFileAndPropertyKey(path)
        return xml:hasProperty(key .. path) and xml or nil
    end
    function object:xmlWarning() end
    return object
end

---------------------------------------------------------------------------------------------------------------------
-- the vehicle
---------------------------------------------------------------------------------------------------------------------

--- the specialization classes whose functions a vehicle with these specs has
local CLASSES = { spec_wheels = "Wheels", spec_attacherJoints = "AttacherJoints", spec_attachable = "Attachable",
                  spec_aiJobVehicle = "AIJobVehicle", spec_aiDrivable = "AIDrivable", spec_drivable = "Drivable",
                  spec_motorized = "Motorized", spec_fillUnit = "FillUnit", spec_aiImplement = "AIImplement",
                  spec_dischargeable = "Dischargeable" }

--- what other mods add to the game's vehicles and this one looks for: not there without them
Vehicle.OF_OTHER_MODS = { ad = "AutoDrive" }

--- a player sits in it and drives it, as the game has it after VehicleEnterRequestEvent: connection is his, here: he is the one
--- at this computer. Whether it is in use is then asked of the game's own code (Enterable, AIJobVehicle)
function Vehicle.seat(game, vehicle, connection, here)
    local G = game.G
    -- (the game tells the driver of the cruise control: Drivable:setCruiseControlState)
    connection.sendEvent = connection.sendEvent or function() end
    rawset(vehicle, "spec_enterable", { isControlled = true, isEntered = here })
    rawset(vehicle, "getOwnerConnection", function() return connection end)
    rawset(vehicle, "getIsEntered", G.Enterable.getIsEntered)
    local function free() return false end
    local function enterable(self, asker) return G.Enterable.getIsInUse(self, free, asker) end
    rawset(vehicle, "getIsInUse", function(self, asker) return G.AIJobVehicle.getIsInUse(self, enterable, asker) end)
    if here then G.g_localPlayer.vehicle = vehicle end
end

local function strictly(game, vehicle, specs)
    local G = game.G
    return setmetatable(vehicle, { __index = function(_, k)
        for _, spec in ipairs(specs) do
            local class = G[CLASSES[spec]]
            if type(class[k]) == "function" then return class[k] end
        end
        if game.vehicleHas(k) or Vehicle.OF_OTHER_MODS[k] then return nil end
        if type(k) == "string" and k:match("^spec_") and G[k:sub(6, 6):upper() .. k:sub(7)] ~= nil then return nil end
        error("no script of the game's vehicles has '" .. tostring(k) .. "'", 2)
    end })
end

--- the .xml's wheels of one configuration (those with wheels of their own count), through the game's loaders
local function loadWheels(game, vehicle, xml, which)
    local G = game.G
    local base, configuration = "vehicle.wheels.wheelConfigurations.wheelConfiguration", nil
    local i, n = 0, 0
    while xml:hasProperty(base .. "(" .. i .. ")") do
        local key = base .. "(" .. i .. ")"
        local first = lookup(xml.doc, key .. ".wheels.wheel(0).physics")
        if first and first.attrs.repr then
            n = n + 1
            if n == which then configuration = key end
        end
        i = i + 1
    end
    -- (a tool on the three-point hitch, a mower or a rake, may have no wheels of its own at all)
    if n == 0 and which == 1 then return end
    assert(configuration, "no such wheelConfiguration")
    G.WheelsUtil.getTireType = function() return 1 end
    local w = 0
    while xml:hasProperty(configuration .. ".wheels.wheel(" .. w .. ")") do
        local object = wheelXml(G, xml, configuration .. ".wheels.wheel(" .. w .. ")")
        local wheel = { vehicle = vehicle, wheelIndex = w + 1, pedal = 0 }
        wheel.isLeft = lookup(xml.doc, configuration .. ".wheels.wheel(" .. w .. ")").attrs.isLeft ~= "false"
        wheel.repr = assert(object:getValue(".physics#repr", nil, vehicle.components, vehicle.i3dMappings))
        wheel.driveNode = object:getValue(".physics#driveNode", nil, vehicle.components, vehicle.i3dMappings) or wheel.repr
        local top = wheel.repr
        while G.getParent(top) ~= 0 do top = G.getParent(top) end
        wheel.node = top
        wheel.physics, wheel.steering = G.WheelPhysics.new(wheel), G.WheelSteering.new(wheel)
        assert(wheel.physics:loadFromXML(object) and wheel.steering:loadFromXML(object))
        function wheel:setSteeringValues(...)
            self.physics:setSteeringValues(...)
            self.steering:setSteeringValues(...)
        end
        function wheel:setBrakePedal(pedal) self.pedal = pedal end
        vehicle.spec_wheels.wheels[w + 1] = wheel
        w = w + 1
    end
end

--- its discharge nodes, as Dischargeable:onLoad and :loadDischargeNode read them (Dischargeable.lua:220-311, 722-765),
--- its first configuration: spec_dischargeable = { dischargeNodes, currentDischargeNode, currentDischargeState,
--- isDischargeAllowed }, each node { node, fillUnitIndex, emptySpeed (l/ms), canDischargeToGround (true unless the file
--- says false), canStartGroundDischargeAutomatically (false unless it says true; Dischargeable.lua:739, 743), info = {
--- node, width, length, zOffset, yOffset } }. Rebuilt, as the zip leaves them out (Dischargeable.lua:14-39 are blank):
--- DISCHARGE_STATE_OFF, _OBJECT, _GROUND (0, 1, 2 assumed: their values are nowhere readable, the mod and the game's
--- scripts only name them; they need only differ, and fit SEND_NUM_BITS_DISCHARGE_STATE); Platform.gameplay.dischargeSpeedFactor (the engine's; 1 assumed). -> is there one
local function loadDischargeable(G, vehicle, xml, components, mappings)
    local base = "vehicle.dischargeable.dischargeableConfigurations.dischargeableConfiguration(0)"
    if not lookup(xml.doc, base) then base = "vehicle.dischargeable" end
    if not lookup(xml.doc, base .. ".dischargeNode(0)") then return false end
    local D = G.Dischargeable
    D.DISCHARGE_STATE_OFF, D.DISCHARGE_STATE_OBJECT, D.DISCHARGE_STATE_GROUND = D.DISCHARGE_STATE_OFF or 0, D.DISCHARGE_STATE_OBJECT or 1, D.DISCHARGE_STATE_GROUND or 2
    G.Platform.gameplay.dischargeSpeedFactor = G.Platform.gameplay.dischargeSpeedFactor or 1
    local spec = { dischargeNodes = {}, currentDischargeState = D.DISCHARGE_STATE_OFF, isDischargeAllowed = true }
    for n = 0, 20 do
        local entry = lookup(xml.doc, base .. ".dischargeNode(" .. n .. ")")
        if not entry then break end
        local a = entry.attrs
        local node = Scene.indexToObject(components, a.node, mappings)
        local info = child(entry, "info")
        local i = info and info.attrs or {}
        local infoNode = i.node and Scene.indexToObject(components, i.node, mappings) or nil
        if infoNode == nil then
            infoNode = G.createTransformGroup("dischargeInfoNode")
            G.link(node, infoNode)
        end
        local unit = lookup(xml.doc, "vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits.fillUnit(" .. (tonumber(a.fillUnitIndex or 1) - 1) .. ")")
        local capacity = unit and unit.attrs.capacity
        table.insert(spec.dischargeNodes, {
            node = node, fillUnitIndex = tonumber(a.fillUnitIndex),
            canDischargeToGround = a.canDischargeToGround ~= "false",
            canStartGroundDischargeAutomatically = a.canStartGroundDischargeAutomatically == "true",
            emptySpeed = tonumber(a.emptySpeed or capacity) / 1000 * G.Platform.gameplay.dischargeSpeedFactor,
            info = { node = infoNode, width = tonumber(i.width or 1) / 2, length = tonumber(i.length or 1) / 2,
                     zOffset = tonumber(i.zOffset or 0), yOffset = tonumber(i.yOffset or 2) } })
    end
    spec.currentDischargeNode = spec.dischargeNodes[1]
    rawset(vehicle, "spec_dischargeable", spec)
    return true
end

function Vehicle.load(game, files)
    local G = game.G
    local source = Game.read(files.xml)
    local xml = setmetatable({ doc = GiantsXml.parse(source), types = {} }, Xml)
    local mappings = {}
    for id, node in source:gmatch('<i3dMapping id="([^"]+)" node="([^"]+)"') do mappings[id] = node end
    local components = Scene.loadI3D(Game.read(files.i3d))
    -- (an i3d may hold more than the components: they are the first ones)
    local size = assert(lookup(xml.doc, "vehicle.base.size")).attrs
    local vehicle = {
        components = components, rootNode = components[1].node, i3dMappings = mappings, xmlFile = xml,
        steeringAxleNode = components[1].node, componentJoints = {}, rootVehicle = nil, isServer = true,
        size = { width = tonumber(size.width), length = tonumber(size.length), lengthOffset = tonumber(size.lengthOffset or 0) },
        configFileName = files.xml, vehicleNodes = {},
        rotatedTime = 0, minRotTime = 0, maxRotTime = 0, lastSpeedReal = 0, movingDirection = 0, lastSpeed = 0,
        finishedFirstUpdate = true, isBroken = false, updateLoopIndex = 0,
        spec_wheels = { wheels = {}, steeringNodes = {} },
        spec_attacherJoints = { attacherJoints = {}, attachedImplements = {} },
        events = {},
    }
    vehicle.childVehicles = { vehicle }
    vehicle.rootVehicle = vehicle
    -- (its components' masses, t: Vehicle:loadComponentFromXML; the game's own getDefaultMass adds them up)
    for i, component in ipairs(components) do
        local c = lookup(xml.doc, "vehicle.base.components.component(" .. (i - 1) .. ")")
        if c and c.attrs.mass then component.defaultMass = tonumber(c.attrs.mass) / 1000 component.mass = component.defaultMass end
    end
    vehicle.getDefaultMass = G.Vehicle.getDefaultMass
    -- (listeners of the events that matter here)
    function vehicle.raised(event, ...)
        vehicle.events[#vehicle.events + 1] = event
        local motorized = rawget(vehicle, "spec_motorized")
        if motorized and (event == "onAIJobStarted" or event == "onAIJobFinished") then G.Motorized[event](vehicle, ...) end
    end
    vehicle.getName = function() return files.name or files.xml:match("([%w_]+)%.xml$") end
    vehicle.getOwnerFarmId = function() return 1 end
    vehicle.getIsSynchronized = function() return true end
    vehicle.getIsInUse = function() return false end
    vehicle.getLastSpeed = function(self) return self.lastSpeedReal * 3600 end
    vehicle.getSpeedLimit = function() return math.huge, false end
    local specs = { "spec_wheels", "spec_attacherJoints", "spec_fillUnit" }

    loadWheels(game, vehicle, xml, files.wheels or 1)

    local input = lookup(xml.doc, "vehicle.attachable.inputAttacherJoints.inputAttacherJoint(0)")
    if input then
        specs[#specs + 1] = "spec_attachable"
        vehicle.spec_attachable = { steeringAxleAngle = 0, steeringAxleTargetAngle = 0, steeringAngleNodes = {},
                                    updateSteeringAxleAngle = true, inputAttacherJoints = {} }
        vehicle.spec_attachable.attacherJoint = { node = Scene.indexToObject(components, input.attrs.node, mappings),
                                                  rootNode = components[1].node, jointType = input.attrs.jointType }
    end
    if lookup(xml.doc, "vehicle.drivable") or lookup(xml.doc, "vehicle.motorized") then
        specs[#specs + 1] = "spec_drivable"
        specs[#specs + 1] = "spec_motorized"
        specs[#specs + 1] = "spec_aiJobVehicle"
        specs[#specs + 1] = "spec_aiDrivable"
        vehicle.spec_drivable = { reverserDirection = 1, steeringDirection = 1, cruiseControl = { state = 0, speed = 30 } }
        vehicle.spec_aiJobVehicle = { aiSteeringSpeed = 0.001, supportsAIJobs = true, isAIStartAllowed = true }
        vehicle.spec_aiDrivable = { agentInfo = { isValid = true, maxBrakeAcceleration = 5 } }
        local motorNode = assert(lookup(xml.doc, "vehicle.motorized.motorConfigurations.motorConfiguration(0).motor"))
        local motor = motorNode.attrs
        vehicle.spec_motorized = { motorizedNode = components[1].node, differentials = { {} }, started = false,
                                   motor = Vehicle.motor(G, vehicle, tonumber(motor.maxForwardSpeed) / 3.6,
                                                         tonumber(motor.maxBackwardSpeed) / 3.6) }
        vehicle.spec_motorized.motor.peakMotorPower = Vehicle.peakPower(G, motorNode)
        vehicle.startMotor = function(self) self.spec_motorized.started = true end
        vehicle.stopMotor = function(self) self.spec_motorized.started = false end
        vehicle.getIsMotorStarted = function(self) return self.spec_motorized.started end
        vehicle.getIsManualDirectionChangeActive = function() return false end
        vehicle.getOwnerConnection = function() return nil end
        vehicle.getIsAIActive = function(self) return self.spec_aiJobVehicle.job ~= nil end
        vehicle.getAIDirectionNode = function() return components[1].node end
        vehicle.prepareForAIDriving = function(self) self.prepared = true end
        vehicle.getIsAIReadyToDrive = function(self) return rawget(self, "ready") ~= false, self end
        vehicle.getIsAIPreparingToDrive = function() return false end
        vehicle.controlVehicle = function(self, pedal, maxSpeed, maxAcceleration, _, _, _, _, maxGearRatio)
            self.engine = { pedal = pedal, maxSpeed = maxSpeed, acceleration = maxAcceleration, gear = maxGearRatio }
        end
    end
    for _, spec in ipairs(files.specs or {}) do vehicle[spec] = {} end

    strictly(game, vehicle, specs)
    if loadDischargeable(G, vehicle, xml, components, mappings) then specs[#specs + 1] = "spec_dischargeable" end

    -- the attacher joints
    local i = 0
    while true do
        local joint = lookup(xml.doc, "vehicle.attacherJoints.attacherJointConfigurations.attacherJointConfiguration(0).attacherJoint(" .. i .. ")")
                or lookup(xml.doc, "vehicle.attacherJoints.attacherJoint(" .. i .. ")")
        if joint == nil then break end
        local kind = joint.attrs.jointType or "implement"
        local limit = convert("VECTOR_ROT", joint.attrs.lowerRotLimit or (kind == "implement" and "20 20 20" or "0 0 0"), nil, nil, true)
        table.insert(vehicle.spec_attacherJoints.attacherJoints, {
            jointTransform = Scene.indexToObject(components, joint.attrs.node, mappings), jointType = kind, lowerRotLimit = limit })
        i = i + 1
    end

    if lookup(xml.doc, "vehicle.wheels.ackermannSteeringConfigurations") then
        G.Wheels.registerAckermannSteeringXMLPaths(xml, "vehicle.wheels.ackermannSteeringConfigurations.ackermannSteering(?)")
        G.ConfigurationUtil.getXMLConfigurationKey = function(_, index, key) return key .. "(" .. (index - 1) .. ")", index end
        vehicle:loadAckermannSteeringFromXML(xml, files.steering or 1)
    end
    if input then
        local schema = setmetatable({}, { __index = function(_, k) return xml[k] end })
        for path, kind in pairs({ startSpeed = "FLOAT", endSpeed = "FLOAT", backwards = "BOOL", speed = "ANGLE",
                                  useSuperAttachable = "BOOL", minRot = "ANGLE", maxRot = "ANGLE", direction = "FLOAT",
                                  forceUsage = "BOOL", speedDependent = "BOOL", distanceDelay = "FLOAT",
                                  referenceComponentIndex = "INT" }) do
            xml:register(kind, "vehicle.attachable.steeringAxleAngleScale#" .. path)
        end
        xml:register("NODE_INDEX", "vehicle.attachable.steeringAxleAngleScale.targetNode#node")
        xml:register("ANGLE", "vehicle.attachable.steeringAxleAngleScale.targetNode#refAngle")
        vehicle:loadSteeringAxleFromXML(vehicle.spec_attachable, schema, "vehicle.attachable.steeringAxleAngleScale")
        vehicle.getIsSteeringAxleAllowed = function() return true end
        vehicle.setMovingToolDirty = function() end
    end
    vehicle.spec_fillUnit = nil
    for n = 0, 20 do
        local unit = lookup(xml.doc, "vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits.fillUnit(" .. n .. ")")
        if not unit then break end
        local aim = child(unit, "autoAimTargetNode")
        local target = {}
        if aim then
            target.node = Scene.indexToObject(components, aim.attrs.node, mappings)
            target.baseTrans = { G.getTranslation(target.node) }
            target.startZ, target.endZ = tonumber(aim.attrs.startZ), tonumber(aim.attrs.endZ)
            target.startPercentage, target.invert = tonumber(aim.attrs.startPercentage or 25) / 100, aim.attrs.invert == "true"
        end
        -- (FillUnit: no capacity, no limit; what it takes: the fill types named and those of the categories named)
        local takes, known = {}, rawget(G, "g_fillTypeManager")
        if known then
            for name in (unit.attrs.fillTypes or ""):gmatch("%S+") do takes[known:getFillTypeIndexByName(name) or 0] = true end
            for name in (unit.attrs.fillTypeCategories or ""):upper():gmatch("%S+") do
                for fill in pairs(known.categoryNameToFillTypes[name] or {}) do takes[fill] = true end
            end
        end
        rawset(vehicle, "spec_fillUnit", rawget(vehicle, "spec_fillUnit") or { fillUnits = {} })
        -- (empty, as FillUnit:loadFillUnitFromXML leaves it: no fill type, none before)
        local unknown = known and G.FillType.UNKNOWN or 0
        table.insert(vehicle.spec_fillUnit.fillUnits, { capacity = tonumber(unit.attrs.capacity or math.huge), autoAimTarget = target,
                                                        supportedFillTypes = takes, fillLevel = 0, fillType = unknown,
                                                        lastValidFillType = unknown })
    end
    local list = G.g_currentMission.vehicleSystem.vehicles
    list[#list + 1] = vehicle
    -- (the game gives it when it is loaded or bought: Vehicle:getUniqueId)
    rawset(vehicle, "uniqueId", "vehicle" .. #list)
    rawset(vehicle, "getUniqueId", function(self) return rawget(self, "uniqueId") end)
    return vehicle
end

--- the motor's peak power (kW), as the game's VehicleMotor.new works it out from the torque curve that Motorized:loadMotor
--- reads (the first motor configuration; its own torque keys, rpm or normRpm * maxRpm, times torqueScale)
function Vehicle.peakPower(G, node)
    local a = node.attrs
    local maxRpm, minRpm, scale = tonumber(a.maxRpm or 1800), tonumber(a.minRpm or 1000), tonumber(a.torqueScale or 1)
    local curve = G.AnimCurve.new(G.linearInterpolator1)
    for _, c in ipairs(node.children) do
        if c.name == "torque" then
            local rpm = c.attrs.normRpm and tonumber(c.attrs.normRpm) * maxRpm or tonumber(c.attrs.rpm)
            curve:addKeyframe({ tonumber(c.attrs.torque) * scale, time = rpm })
        end
    end
    local motor = G.VehicleMotor.new({}, minRpm, maxRpm, tonumber(a.maxForwardSpeed or 50) / 3.6,
                                     tonumber(a.maxBackwardSpeed or 20) / 3.6, curve, tonumber(a.brakeForce or 10), nil, nil,
                                     0.1, 300, 0.1, 300, tonumber(a.ptoMotorRpmRatio or 4), 0)
    return motor.peakMotorPower
end

--- the motor, as far as WheelsUtil asks for it (gears: whichever way the accelerator goes)
function Vehicle.motor(G, vehicle, forwards, backwards)
    local motor = { speedLimit = math.huge, accelerationLimit = 2, maxForwardSpeed = forwards, maxBackwardSpeed = backwards,
                    minSpeed = 0, lowBrakeForceScale = 0.1, lowBrakeForceSpeedLimit = 0.00028, overSpeedTimer = 0,
                    direction = 1, gear = 0, targetGear = 0, vehicle = vehicle }
    for _, name in ipairs({ "setSpeedLimit", "getSpeedLimit", "getAccelerationLimit", "getMaximumForwardSpeed",
                            "getMaximumBackwardSpeed" }) do
        motor[name] = G.VehicleMotor[name]
    end
    function motor:updateGear(pedal, brake)
        if pedal ~= 0 then self.direction = pedal > 0 and 1 or -1 end
        return pedal, brake
    end
    function motor:getMinMaxGearRatio() return self.direction, self.direction end
    function motor:getMotorRotationAccelerationLimit() return 1 end
    function motor:getRequiredMotorRpmRange() return 800, 2000 end
    function motor:getPtoMotorRpmRatio() return 1 end
    function motor:getManualClutchPedal() return 0 end
    function motor:getMaxClutchTorque() return 1 end
    function motor:setExternalTorqueVirtualMultiplicator() end
    function motor:setGearShiftMode(mode) self.gearShiftMode = mode end
    G.PowerConsumer = { getTotalConsumedPtoTorque = function() return 0, 1 end }
    return motor
end

function Vehicle.attach(game, vehicle, tool, jointType)
    for i, joint in ipairs(vehicle.spec_attacherJoints.attacherJoints) do
        if joint.jointType == jointType then
            -- (as AttacherJoints sets it: the rot limits of the tractor's joint, lowered)
            table.insert(vehicle.spec_attacherJoints.attachedImplements,
                         { object = tool, jointDescIndex = i, jointRotLimit = { unpack(joint.lowerRotLimit) } })
            tool.spec_attachable.attacherVehicle = vehicle
            tool.rootVehicle = vehicle
            table.insert(vehicle.childVehicles, tool)
            vehicle.getCanSteerAttachable = function() return true end
            return
        end
    end
    error("no joint " .. jointType)
end

---------------------------------------------------------------------------------------------------------------------
-- its motion
---------------------------------------------------------------------------------------------------------------------

local Motion = {}
Motion.__index = Motion
Vehicle.Motion = Motion

Motion.BRAKE = 5            -- m/s^2 with the brake pedal fully down

--- truth: the rig as sim.Vehicles has it (a tractor's and a trailer's name or data), where it stands: pose
function Motion.new(game, vehicle, truth, pose)
    local self = setmetatable({ game = game, vehicle = vehicle, truth = truth }, Motion)
    local centre = vehicle.spec_wheels.steeringCenterNode
    local x, _, z = game.G.localToLocal(centre, vehicle.rootNode, 0, 0, 0)
    self.centreX, self.centreZ = x, z
    local implement = vehicle.spec_attacherJoints.attachedImplements[1]
    if implement then
        self.trailer = implement.object
        self.joint = vehicle.spec_attacherJoints.attacherJoints[implement.jointDescIndex].jointTransform
    end
    truth:place(pose)
    self:put()
    return self
end

--- the nodes to where the truth is
function Motion:put()
    local G, t = self.game.G, self.truth
    local s, c = math.sin(t.yaw), math.cos(t.yaw)
    Scene.place(self.vehicle.rootNode, t.x - c * self.centreX - s * self.centreZ, t.z + s * self.centreX - c * self.centreZ, t.yaw,
                self.vehicle.components)
    if self.trailer then
        -- (a tool on the three-point hitch, a mower: it turns with the tractor)
        local yaw = t.trailerYaw or t.yaw
        local input = self.trailer.spec_attachable.attacherJoint.node
        Scene.place(self.trailer.rootNode, 0, 0, yaw)
        local hx, _, hz = G.getWorldTranslation(self.joint)
        local ix, _, iz = G.getWorldTranslation(input)
        Scene.place(self.trailer.rootNode, hx - ix, hz - iz, yaw, self.trailer.components)
    end
end

--- the curvature the wheels give, each as WheelPhysics turned it, and how much they disagree
function Motion:curvature()
    local G, centre = self.game.G, self.vehicle.spec_wheels.steeringCenterNode
    local sum, n, lo, hi = 0, 0, math.huge, -math.huge
    for _, wheel in ipairs(self.vehicle.spec_wheels.wheels) do
        wheel.physics:updateSteeringAngle(0)
        local x, _, z = G.localToLocal(wheel.repr, centre, 0, 0, 0)
        if math.abs(z) > 1.5 then
            local tan = math.tan(wheel.physics.steeringAngle)
            local k = tan / (z + x * tan)
            sum, n, lo, hi = sum + k, n + 1, math.min(lo, k), math.max(hi, k)
        end
    end
    return sum / n, hi - lo
end

function Motion:step(dt)
    local G, vehicle, truth = self.game.G, self.vehicle, self.truth
    local seconds = dt / 1000
    local engine = rawget(vehicle, "engine") or { pedal = 0, maxSpeed = 0, acceleration = 0, gear = 1 }
    local speed = truth.speed
    local direction = engine.gear >= 0 and 1 or -1
    if engine.pedal > 0 then
        local most = engine.maxSpeed
        if speed * direction < most then
            speed = direction * math.min(speed * direction + engine.pedal * engine.acceleration * seconds, most)
        end
    end
    local pedal = 0
    for _, wheel in ipairs(vehicle.spec_wheels.wheels) do pedal = math.max(pedal, wheel.pedal) end
    local brake = pedal * Motion.BRAKE * seconds
    speed = speed > 0 and math.max(0, speed - brake) or math.min(0, speed + brake)

    -- (the truth's own steering and pedals are by-passed: its wheels stand as the game turned them)
    local k = self:curvature()
    truth.speed, truth.steering = speed, math.atan(truth.wheelbase * k)
    truth.steeringRate, truth.acceleration, truth.deceleration = 1e9, 1e9, 1e9
    truth.maxSteering, truth.maxSpeed, truth.maxReverseSpeed = math.pi / 2, 100, 100
    truth:step(seconds, { speed = speed, curvature = k })
    self:put()

    vehicle.lastSpeedReal = math.abs(speed) / 1000
    vehicle.movingDirection = speed > 1e-4 and 1 or speed < -1e-4 and -1 or 0
    vehicle.lastSpeed = vehicle.lastSpeedReal
    if self.trailer then
        self.trailer.lastSpeedReal, self.trailer.movingDirection = vehicle.lastSpeedReal, vehicle.movingDirection
    end
end

return Vehicle
