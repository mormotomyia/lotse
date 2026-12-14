--[[
FS25_Lotse - Controls
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Turns what drive.Driver wants ({ curvature (1/m, > 0 left), speed (m/s, < 0 backwards) }) into steering wheel and
pedals of a vehicle of the game, as the game's own field work helper does it (AIVehicleUtil.driveToPoint), only that
the curvature is given and need not be worked out from a point to drive to:
  Controls.apply(reader, dt (ms), command)        reader: the vehicle's VehicleReader
  steering   vehicle.rotatedTime (s of turning the wheels from straight ahead; > 0 left), towards the one for the
             curvature at the helper's steering speed
  speed      the motor's speed limit with cruise control on; the game brakes when the vehicle is faster than that;
             speed 0: no accelerator and the hand brake
AIVehicleUtil.driveAlongCurvature is not used: it turns the wheels at once, takes > 0 as right and cannot reverse.
drive-lab/tests/test_game_controls.lua, with the game's own steering: test_game_code.lua.
]]

local Controls = {}
Lotse.Controls = Controls

local STANDS = 0.01                 -- m/s: slower than this it shall stand

function Controls.apply(reader, dt, command)
    local vehicle = reader.vehicle
    if not vehicle.finishedFirstUpdate then return end

    local wanted = reader:steeringFor(command.curvature)
    local change = dt * vehicle:getAISteeringSpeed()
    local now = vehicle.rotatedTime
    vehicle.rotatedTime = now + math.max(-change, math.min(change, wanted - now))

    local speed = math.abs(command.speed)
    local drives = speed > STANDS
    local limit = math.min(speed * 3.6, (vehicle:getSpeedLimit(true)))      -- (a tool at work may allow less; km/h)
    vehicle:getMotor():setSpeedLimit(limit)
    if vehicle:getCruiseControlState() ~= Drivable.CRUISECONTROL_STATE_ACTIVE then
        vehicle:setCruiseControlState(Drivable.CRUISECONTROL_STATE_ACTIVE)
    end
    local pedal = not drives and 0 or command.speed > 0 and 1 or -1
    WheelsUtil.updateWheelsPhysics(vehicle, dt, vehicle.lastSpeedReal * vehicle.movingDirection, pedal, not drives, true)
end

--- lets go of it: it stands with its brake on, as when a player gets out (Drivable:onLeaveVehicle)
function Controls.release(vehicle)
    vehicle:setCruiseControlState(Drivable.CRUISECONTROL_STATE_OFF, true)
    vehicle:brake(1)
end
