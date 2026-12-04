--[[
FS25_Lotse - TurnPlanner
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Generates the headland turn between the end of one row (turnStart) and the start of the next (turnEnd)
at runtime, from the vehicle's turning radius. Forward only, built from Dubins curves (Dubins.lua):
  * uTurn   next row at least 2 * radius away: arc, straight, arc (Dubins LSL / RSR)
  * bulb    next row closer: swing out away from the next row, big loop, swing back (Dubins RLR / LRL),
            also called omega turn
  The type is decided from the row distance; `word` is the Dubins word actually used.
  * dubins  anything else the shortest Dubins path produced (e.g. a corner, not a row change)
The turn ends exactly on the turnEnd pose, i.e. aligned with the next row.

Poses are world poses {x, z, yaw}, yaw = atan2(dirX, dirZ) (GIANTS: facing +z has its left at +x,
yaw grows when turning left). Dubins works in a frame with X = z, Y = x, t = yaw, where "L" is left.
Pure logic, no engine calls. Tests: tests/test_drive_turn_planner.lua.
]]

TurnPlanner = {}

TurnPlanner.DEFAULTS = {
    step = 0.5,         -- m between turn points
    exitStraight = 0,   -- m driven straight on the next row's line before turnEnd, to settle the steering
}


local function normalizeAngle(a)
    while a > math.pi do
        a = a - 2 * math.pi
    end
    while a <= -math.pi do
        a = a + 2 * math.pi
    end
    return a
end

---@param startPose table {x, z, yaw} last pose on the row (turnStart)
---@param endPose table {x, z, yaw} first pose on the next row (turnEnd)
---@param radius number turning radius in m
---@param params table|nil overrides of TurnPlanner.DEFAULTS
---@return table|nil {type, word, direction, rowDistance, length, depth, points = {{x, z, yaw, curvature}}}
function TurnPlanner.plan(startPose, endPose, radius, params)
    local step = (params and params.step) or TurnPlanner.DEFAULTS.step
    local exitStraight = (params and params.exitStraight) or TurnPlanner.DEFAULTS.exitStraight
    if radius == nil or radius <= 0 then
        return nil
    end
    -- the curved part ends exitStraight before turnEnd, on the line of the next row
    local endDirX, endDirZ = math.sin(endPose.yaw), math.cos(endPose.yaw)
    local goalX, goalZ = endPose.x - endDirX * exitStraight, endPose.z - endDirZ * exitStraight
    local path = Dubins.solve({ x = startPose.z, y = startPose.x, t = startPose.yaw },
                              { x = goalZ, y = goalX, t = endPose.yaw }, radius)
    if path == nil then
        return nil
    end
    local dirX, dirZ = math.sin(startPose.yaw), math.cos(startPose.yaw)
    local leftX, leftZ = dirZ, -dirX
    local points = {}
    local depth = 0
    for _, q in ipairs(Dubins.sampleMany(path, step)) do
        local p = { x = q.y, z = q.x, yaw = normalizeAngle(q.t), curvature = q.curvature }
        table.insert(points, p)
        depth = math.max(depth, (p.x - startPose.x) * dirX + (p.z - startPose.z) * dirZ)
    end
    local nStraight = math.ceil(exitStraight / step - 1e-9)
    for i = 1, nStraight do
        local d = exitStraight * i / nStraight
        table.insert(points, { x = goalX + endDirX * d, z = goalZ + endDirZ * d, yaw = normalizeAngle(endPose.yaw),
                               curvature = 0 })
    end
    local lateral = (endPose.x - startPose.x) * leftX + (endPose.z - startPose.z) * leftZ
    local turnType = "dubins"
    if math.abs(normalizeAngle(endPose.yaw - startPose.yaw)) > 0.75 * math.pi then
        -- a row change: Dubins gives arc-straight-arc when the row is far enough, else the bulb
        turnType = math.abs(lateral) >= 2 * radius - 1e-6 and "uTurn" or "bulb"
    end
    return {
        type = turnType,
        word = path.type,
        direction = lateral >= 0 and "left" or "right",
        rowDistance = math.abs(lateral),
        length = Dubins.length(path) + exitStraight,
        depth = depth,
        points = points,
    }
end
