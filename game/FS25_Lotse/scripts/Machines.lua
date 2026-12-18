--[[
FS25_Lotse - Machines
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What the crew wants of the machines (work.FieldWork: rig.wants), done with the game's own functions, and what it has to know of
them (rig.reads). Looked at every frame: whatever is not as wanted yet is asked for again, so nothing hangs on one event.
drive-lab/tests/test_game_machines.lua.

  Lotse.Machines.chopper(vehicle) -> machine, or nil, why
     machine:getReady() -> is it unfolded with its pipe out                (before the crew looks at it: a header folds)
     machine:work(wants { work, header }) ; machine:read(reads)            each frame; reads.headerDown, reads.loads
     machine:rest()                                                        header up, turned off
     machine.header, machine.speed (m/s it may harvest at)
  Lotse.Machines.mower(vehicle) -> machine, or nil, why                  its mowers: what hangs on it, or itself (features/mowing.feature)
     machine:work(wants { work, lower, fold }) ; machine:read(reads)      each frame; reads.down (all of them down and turned on),
                                                                           reads.folded
     machine:rest()                                                        up, turned off
     machine.tools ({ object, joint }), machine.speed (m/s it may mow at)
  Lotse.Machines.wagon(vehicle, fillType) -> machine, or nil, why
     machine:work(wants { unload, looks }) ; machine:read(reads)           reads.fill, reads.can, reads.open; machine.capacity
     machine:rest()

How the game does it (names as in its scripts):
  unfold        Foldable: setFoldDirection(turnOnFoldDirection)
  pipe          Pipe: setPipeState, to the state in which it aims by itself at the nearest wagon in its trigger (autoAimingStates)
  turn on       TurnOnVehicle: setIsTurnedOn on the chopper, which turns its header on (Combine:startThreshing)
  lower         AttacherJoints: setJointMoveDown; a header that is lifted by folding it half: Foldable:setFoldMiddleState
  loads         Dischargeable: getDischargeTargetObject, the wagon its ray hits, if it takes the crop and has room. Nothing hits while the
                chopper is empty, unless it is told what it will blow: setForcedFillTypeIndex (as AIDriveStrategyCombine does)
  unload        Dischargeable: setDischargeState(DISCHARGE_STATE_OBJECT) once getCanDischargeToObject; the game stops by itself when empty.
                A tipper tips to several sides: the next one is tried every SIDE ms, as AutoDrive does (TrailerUtil.lua
                findAndSetBestTipPoint)
]]

local Machines = {}
Lotse.Machines = Machines

local SIDE = 700                -- ms a tipper looks to one side
local EMPTY = 1                 -- l: less is nothing

---------------------------------------------------------------------------------------------------------------------
-- the chopper
---------------------------------------------------------------------------------------------------------------------

local Chopper = {}
Chopper.__index = Chopper

--- the state the pipe aims in by itself, or the last one
local function pipeState(spec)
    for state in pairs(spec.autoAimingStates) do return state end
    return spec.numStates
end

function Machines.chopper(vehicle)
    if vehicle.spec_combine == nil then return nil, "it is no harvester" end
    if vehicle.spec_pipe == nil or vehicle.spec_dischargeable == nil then return nil, "it has no pipe" end
    local node = vehicle:getDischargeNodeByIndex(vehicle:getPipeDischargeNodeIndex())
    if node == nil then return nil, "it has no pipe" end
    if vehicle:getFillUnitCapacity(node.fillUnitIndex) ~= math.huge then return nil, "it has a tank: only forage harvesters so far" end
    local header, joint
    for _, implement in ipairs(vehicle:getAttachedImplements()) do
        if implement.object ~= nil and implement.object.spec_cutter ~= nil then header, joint = implement.object, implement.jointDescIndex end
    end
    if header == nil then return nil, "it has no header" end
    local self = setmetatable({}, Chopper)
    self.vehicle, self.header, self.joint, self.node = vehicle, header, joint, node
    self.speed = math.min(vehicle:getRawSpeedLimit(), header:getRawSpeedLimit()) / 3.6
    return self
end

local function unfold(object)
    if object.spec_foldable == nil or object:getIsUnfolded() then return true end
    local direction = object.spec_foldable.turnOnFoldDirection
    if object.spec_foldable.foldMoveDirection ~= direction and object:getIsFoldAllowed(direction, false) then object:setFoldDirection(direction) end
    return false
end

function Chopper:getReady()
    local vehicle = self.vehicle
    local unfolded = unfold(vehicle)
    unfolded = unfold(self.header) and unfolded
    local pipe = vehicle.spec_pipe
    local state = pipeState(pipe)
    if pipe.targetState ~= state and vehicle:getIsPipeStateChangeAllowed(state) then vehicle:setPipeState(state) end
    return unfolded and pipe.currentState == state
end

--- is it down, really (not on its way)
function Chopper:isDown()
    if not self.header:getIsLowered(true) then return false end
    local joint = self.vehicle:getAttacherJointByJointDescIndex(self.joint)
    return not joint.isMoving
end

function Chopper:lower(down)
    local vehicle, header = self.vehicle, self.header
    local joint = vehicle:getAttacherJointByJointDescIndex(self.joint)
    if joint.allowsLowering and joint.moveDown ~= down and header:getAllowsLowering() then vehicle:setJointMoveDown(self.joint, down, false) end
    if header.spec_foldable ~= nil and header:getIsUnfolded() and header:getIsFoldMiddleAllowed() and self.middle ~= down then
        self.middle = down
        header:setFoldMiddleState(down)
    end
end

--- fillType: what it will blow
function Chopper:work(wants, fillType)
    local vehicle = self.vehicle
    if not wants.work then
        self:rest()
        return
    end
    if not self:getReady() then return end
    if not vehicle:getIsTurnedOn() and vehicle:getCanBeTurnedOn() then vehicle:setIsTurnedOn(true) end
    self:lower(wants.header == "down")
    -- (as long as nothing is in it; then what is in it counts)
    local forced = vehicle:getDischargeFillType(self.node) == FillType.UNKNOWN and fillType or nil
    if vehicle.spec_dischargeable.forcedFillTypeIndex ~= forced then vehicle:setForcedFillTypeIndex(forced) end
end

function Chopper:read(reads)
    local vehicle = self.vehicle
    reads.headerDown = self:isDown() and vehicle:getIsTurnedOn()
    reads.loads = vehicle:getDischargeTargetObject(self.node) ~= nil
end

function Chopper:rest()
    local vehicle = self.vehicle
    self:lower(false)
    if vehicle:getIsTurnedOn() then vehicle:setIsTurnedOn(false) end
    if vehicle.spec_dischargeable.forcedFillTypeIndex ~= nil then vehicle:setForcedFillTypeIndex(nil) end
end

---------------------------------------------------------------------------------------------------------------------
-- the mower: front and rear on a tractor, or a self-propelled one (features/mowing.feature)
---------------------------------------------------------------------------------------------------------------------

local Mower = {}
Mower.__index = Mower

function Machines.mower(vehicle)
    local tools = {}
    if vehicle.spec_mower ~= nil then tools[#tools + 1] = { object = vehicle } end
    for _, implement in ipairs(vehicle:getAttachedImplements()) do
        local object = implement.object
        if object ~= nil and object.spec_mower ~= nil then tools[#tools + 1] = { object = object, joint = implement.jointDescIndex } end
    end
    if #tools == 0 then return nil, "it has no mower" end
    local self = setmetatable({ vehicle = vehicle, tools = tools }, Mower)
    local speed = vehicle:getRawSpeedLimit()
    for _, t in ipairs(tools) do
        if t.object.getRawSpeedLimit ~= nil then speed = math.min(speed, t.object:getRawSpeedLimit()) end
    end
    self.speed = speed / 3.6
    return self
end

--- a tool down or up: its joint on the tractor, and where it is lifted by folding it half, that (a butterfly mower's headland position)
local function lower(vehicle, t, down)
    local object = t.object
    if t.joint ~= nil then
        local joint = vehicle:getAttacherJointByJointDescIndex(t.joint)
        if joint.allowsLowering and joint.moveDown ~= down and object:getAllowsLowering() then vehicle:setJointMoveDown(t.joint, down, false) end
    end
    if object.spec_foldable ~= nil and object:getIsUnfolded() and object:getIsFoldMiddleAllowed() and t.middle ~= down then
        t.middle = down
        object:setFoldMiddleState(down)
    end
end

--- is it down, really (not on its way)
local function isDown(vehicle, t)
    if t.object.getIsLowered ~= nil and not t.object:getIsLowered(true) then return false end
    if t.joint == nil then return true end
    return not vehicle:getAttacherJointByJointDescIndex(t.joint).isMoving
end

function Mower:work(wants)
    if wants.fold then return self:fold() end
    if not wants.work then return self:rest() end
    local ready = true
    for _, t in ipairs(self.tools) do ready = unfold(t.object) and ready end
    if not ready then return end
    for _, t in ipairs(self.tools) do
        local object = t.object
        if not object:getIsTurnedOn() and object:getCanBeTurnedOn() then object:setIsTurnedOn(true) end
        lower(self.vehicle, t, wants.lower == true)
    end
end

function Mower:read(reads)
    local down = true
    for _, t in ipairs(self.tools) do down = down and isDown(self.vehicle, t) and t.object:getIsTurnedOn() end
    reads.down = down
    -- (folded for the road: none of them is unfolded any more)
    local folded = true
    for _, t in ipairs(self.tools) do
        if t.object.spec_foldable ~= nil and t.object:getIsUnfolded() then folded = false end
    end
    reads.folded = folded
end

function Mower:rest()
    for _, t in ipairs(self.tools) do
        lower(self.vehicle, t, false)
        if t.object:getIsTurnedOn() then t.object:setIsTurnedOn(false) end
    end
end

--- at the end: up, turned off, folded for the road
function Mower:fold()
    self:rest()
    for _, t in ipairs(self.tools) do
        local object, foldable = t.object, t.object.spec_foldable
        if foldable ~= nil then
            local direction = -foldable.turnOnFoldDirection
            if foldable.foldMoveDirection ~= direction and object:getIsFoldAllowed(direction, false) then object:setFoldDirection(direction) end
        end
    end
end

---------------------------------------------------------------------------------------------------------------------
-- the wagon
---------------------------------------------------------------------------------------------------------------------

local Wagon = {}
Wagon.__index = Wagon

function Machines.wagon(vehicle, fillType)
    for _, implement in ipairs(vehicle:getAttachedImplements()) do
        local object = implement.object
        if object ~= nil and object.spec_fillUnit ~= nil and object.spec_dischargeable ~= nil then
            for index, unit in ipairs(object.spec_fillUnit.fillUnits) do
                if unit.capacity > EMPTY and (fillType == nil or object:getFillUnitSupportsFillType(index, fillType)) then
                    if fillType ~= nil and not object:getFillUnitAllowsFillType(index, fillType) then
                        return nil, "there is something else in its wagon"
                    end
                    return setmetatable({ object = object, unit = index, capacity = unit.capacity, looked = 0 }, Wagon)
                end
            end
        end
    end
    return nil, "it has no wagon that takes the crop"
end

--- open on top: the pipe blows in there
function Wagon:open()
    local object = self.object
    if object.spec_cover == nil or not object.spec_cover.hasCovers then return end
    if object.spec_cover.state == 0 and object:getIsNextCoverStateAllowed(1) then object:setCoverState(1) end
end

--- a tipper looks to its next side
function Wagon:turnTipSide(dt)
    local object = self.object
    local trailer = object.spec_trailer
    self.looked = self.looked + dt
    if trailer == nil or trailer.tipSideCount < 2 or self.looked < SIDE or not object:getCanTogglePreferdTipSide() then return end
    self.looked = 0
    object:setPreferedTipSide(trailer.preferedTipSideIndex % trailer.tipSideCount + 1)
end

function Wagon:canUnload()
    return self.object:getCanDischargeToObject(self.object:getCurrentDischargeNode())
end

function Wagon:work(wants, dt)
    local object = self.object
    local unloads = object:getDischargeState() ~= Dischargeable.DISCHARGE_STATE_OFF
    if wants.unload then
        if not unloads and self:canUnload() then object:setDischargeState(Dischargeable.DISCHARGE_STATE_OBJECT) end
    else
        if unloads then object:setDischargeState(Dischargeable.DISCHARGE_STATE_OFF) end
        if wants.looks and not self:canUnload() then self:turnTipSide(dt) end
    end
end

function Wagon:read(reads)
    local object = self.object
    local level = object:getFillUnitFillLevel(self.unit)
    reads.fill = level < EMPTY and 0 or level / self.capacity
    -- (as heavy as the game allows: full, if the player has that switched on)
    if level >= EMPTY and object:getFillUnitFreeCapacity(self.unit) <= 0 then reads.fill = 1 end
    reads.can = self:canUnload()
    reads.open = object.spec_trailer ~= nil and object:getTipState() ~= Trailer.TIPSTATE_CLOSED
end

function Wagon:rest()
    local object = self.object
    if object:getDischargeState() ~= Dischargeable.DISCHARGE_STATE_OFF then object:setDischargeState(Dischargeable.DISCHARGE_STATE_OFF) end
end
