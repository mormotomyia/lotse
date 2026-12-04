--[[
FS25_Lotse - LandSim (test helper)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One chopper and its unloader in a land of 3 rows (60 m long, 7.5 m apart, rows at x = 0, 7.5, 15, the first
row the opening cut), closed loop: the chopper cuts row 1 and turns into row 2. Every decision is made by
HarvestTeam (mod code); here only physics (SimVehicle) and the field.

The unloader may drive on the headland (across the field, x up to 60) and in the first row's lane;
x < -3.75 is outside the field.
]]

for _, f in ipairs({ "drive/Dubins", "drive/TurnPlanner", "drive/DrivePath", "drive/HarvesterDriver",
                     "drive/PathFollower", "harvest/HarvesterTrail", "harvest/ChopperEscort",
                     "harvest/UnloaderTurnPlanner", "harvest/HarvestTeam" }) do
    dofile(ROOT .. "/mod/FS25_Lotse/scripts/" .. f .. ".lua")
end
dofile(ROOT .. "/tests/sim/Courses.lua")
dofile(ROOT .. "/tests/sim/Vehicle.lua")

LandSim = {}

LandSim.LANE = 3.75

function LandSim.allowed(x, z)
    if x < -LandSim.LANE or x > 60 then
        return false
    end
    return z > 60 or z < 0 or math.abs(x) <= LandSim.LANE
end

---@return table record: plan, turn (the chopper's turn when the own turn was planned), ownTurn (bool),
---         harvestedWithoutUnloader (m), outside (s on ground it may not drive on), minDistance (m to the
---         chopper), minDistanceWhileTurning, row1X / row2X (unloader x driving up / back, 30 < z < 50 on the
---         way back), modesOnTheWayBack, maxSpeedAfterOwnTurn (m/s), besideAfterOwnTurn (bool)
function LandSim.run()
    local allowed = LandSim.allowed
    local team = HarvestTeam.new(SimCourses.rows(3, 60, 7.5), {
        driver = { turningRadius = 3.5, turnRadiusMargin = 1.0, workingSpeed = 3, turnSpeed = 10 / 3.6,
                   maxLateralAcceleration = 2.5 },
        unloaderTurningRadius = 6, isAllowed = allowed,
    })
    local h = SimVehicle.new({ x = 0, z = 0, yaw = 0, wheelbase = 3.5, maxSteeringAngle = math.atan(1), maxSpeed = 6 })
    local u = SimVehicle.new({ x = 0, z = -12, yaw = 0, wheelbase = 3, maxSteeringAngle = math.atan(3 / 6),
                               maxSpeed = 40 / 3.6, steeringRate = 1.5 })
    local rec = { ownTurn = false, harvestedWithoutUnloader = 0, outside = 0, minDistance = math.huge,
                  minDistanceWhileTurning = math.huge, row1X = {}, row2X = {}, modesOnTheWayBack = {},
                  maxSpeedAfterOwnTurn = 0, besideAfterOwnTurn = false }
    local ownTurnDone = false
    for _ = 1, 20 * 120 do
        local hp = h:getPose()
        local hc, uc = team:update(0.05, hp, u:getPose())
        h:step(0.05, hc)
        u:step(0.05, uc)
        local state, r = team:harvesterState(), team:escortResult()
        local inOwnTurn = team:unloaderMode() == "ownTurn"
        rec.ownTurn = rec.ownTurn or inOwnTurn
        ownTurnDone = ownTurnDone or (rec.ownTurn and not inOwnTurn)
        if team:ownTurnPlan() and not rec.plan then
            rec.plan, rec.turn = team:ownTurnPlan(), state.nextTurn
        end
        if inOwnTurn and not state.isTurning then
            rec.harvestedWithoutUnloader = rec.harvestedWithoutUnloader + hp.speed * 0.05
        end
        if not allowed(u.x, u.z) then
            rec.outside = rec.outside + 0.05
        end
        local d = math.sqrt((u.x - h.x) ^ 2 + (u.z - h.z) ^ 2)
        rec.minDistance = math.min(rec.minDistance, d)
        if state.isTurning then
            rec.minDistanceWhileTurning = math.min(rec.minDistanceWhileTurning, d)
        end
        if ownTurnDone then
            rec.maxSpeedAfterOwnTurn = math.max(rec.maxSpeedAfterOwnTurn, math.abs(u.speed))
            rec.besideAfterOwnTurn = rec.besideAfterOwnTurn or r.mode == "beside"
        end
        if u.z > 10 and u.z < 50 and math.cos(u.yaw) > 0.9 then
            table.insert(rec.row1X, u.x)
        end
        -- on the way back, before the chopper nears the next headland (there it gives more room on purpose)
        if u.z > 30 and u.z < 50 and math.cos(u.yaw) < -0.9 then
            table.insert(rec.row2X, u.x)
            rec.modesOnTheWayBack[r.mode] = true
        end
        if not state.isTurning and h.z < 15 and math.cos(h.yaw) < 0 then
            break
        end
    end
    return rec
end
