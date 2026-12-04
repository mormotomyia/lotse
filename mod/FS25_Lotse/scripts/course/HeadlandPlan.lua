--[[
This file is part of Courseplay (https://github.com/Courseplay/Courseplay_FS25)
Copyright (C) 2018-2022 Peter Va9ko

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.

Modified for FS25_Lotse:
  * Courseplay's scripts/courseGenerator files carry no own header, the header above is Courseplay's
    (scripts/Course.lua), which covers them.
  * getTransitionLength: from courseGenerator/HeadlandConnector.lua, unchanged apart from the module name
    and the constant cMaxHeadlandConnectorAngle (from courseGenerator/CourseGenerator.lua) moved here.
  * adjustHeadlandCount and headlandsForVehicle: the headland rules from
    courseGenerator/FieldworkCourseMultiVehicle.lua (init and _setupHeadlandsForVehicles), turned into
    plain functions on numbers instead of context and headland objects.
  tests/test_course_headland_plan.lua pins the Courseplay behaviour.
]]

HeadlandPlan = {}

HeadlandPlan.cMaxHeadlandConnectorAngle = math.rad(35)

--- determine the theoretical minimum length of the transition from one headland to another
---(depending on the width and turning radius)
---@param workingWidth number sideways distance between the two headland passes
---@param turningRadius number
---@return number, number length of the transition, radius used
function HeadlandPlan.getTransitionLength(workingWidth, turningRadius)
    -- the angle between the row and the transition path, with turn radius of the vehicle
    local alpha = math.acos(math.min(1, math.abs(((turningRadius - workingWidth / 2) / turningRadius))))
    -- length of the transition calculated from the vehicle's turning radius only, with large widths and
    -- small radii the connector can reach 90 degrees, making two quarter circles
    local transitionLengthFromTurningRadius = 2 * turningRadius * math.sin(alpha)
    -- the maximum radius belonging the the maximum angle
    local radius = (workingWidth / 2) / math.sin(HeadlandPlan.cMaxHeadlandConnectorAngle / 2) /
            math.sin(HeadlandPlan.cMaxHeadlandConnectorAngle) / 2
    -- and the transition length calculated with that angle
    local transitionLengthFromMaxAngle = 2 * radius * math.sin(HeadlandPlan.cMaxHeadlandConnectorAngle)
    if transitionLengthFromMaxAngle > transitionLengthFromTurningRadius then
        -- max angle limits the minimum transition length, use the radius for that angle
        return transitionLengthFromMaxAngle, radius
    else
        -- vehicle's turning radius limits the minimum transition length
        return transitionLengthFromTurningRadius, turningRadius
    end
end

--- nHeadlands: must be the total number of headlands (each of working width) around the field. So with nVehicles == 2,
--- nHeadlands == 4, each vehicle will work on 2 headlands. We'll round it up to the multiple of nVehicles.
---@return number adjusted number of headlands
function HeadlandPlan.adjustHeadlandCount(nHeadlands, nVehicles)
    if nHeadlands % nVehicles ~= 0 then
        if nHeadlands < nVehicles then
            return nVehicles
        else
            return math.ceil(nHeadlands / nVehicles) * nVehicles
        end
    end
    return nHeadlands
end

--- Pick the headlands each vehicle will need to work on.
---@return number[] headland indices (1 = outermost) for vehicle v
function HeadlandPlan.headlandsForVehicle(v, nVehicles, nHeadlands)
    local headlands = {}
    for i = v, nHeadlands, nVehicles do
        table.insert(headlands, i)
    end
    return headlands
end
