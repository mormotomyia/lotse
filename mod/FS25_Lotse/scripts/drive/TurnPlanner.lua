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

Headland corners (turnStart and turnEnd at the corner point, TurnPlanner.planCorner):
  * threePoint  a sharp corner (heading change at least cornerMinReverseAngle): forwards straight on past the
                corner until the header has cut the whole corner of the swath, then reverse (straight, then an
                arc at the turning radius) onto the next side's line, facing along it. The manoeuvre ends there,
                radius * tan(angle / 2) before the corner; the vehicle then drives forwards into the next side.
                The heading only turns by the corner angle, there is no loop.
  * follow      a gentle bend: no manoeuvre, the path simply goes on along the next side (pure pursuit rounds
                the bend).
Turn points carry `forward` (false on the reverse leg); yaw is the vehicle's heading (on the reverse leg it
points against the driving direction), curvature the steered curvature (1/m, + = steering left).

Poses are world poses {x, z, yaw}, yaw = atan2(dirX, dirZ) (GIANTS: facing +z has its left at +x,
yaw grows when turning left). Dubins works in a frame with X = z, Y = x, t = yaw, where "L" is left.
Pure logic, no engine calls. Tests: tests/test_drive_turn_planner.lua.
]]

TurnPlanner = {}

TurnPlanner.DEFAULTS = {
    step = 0.5,         -- m between turn points
    exitStraight = 0,   -- m driven straight on the next row's line before turnEnd, to settle the steering
    cornerMinReverseAngle = math.rad(45),   -- corners with at least this heading change get a 3-point turn
    cornerOvershoot = 0.5,  -- m driven further past the corner than the header needs (it stops a bit short)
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

--- unit vector to the left of heading yaw (GIANTS: facing +z has its left at +x)
local function leftOf(yaw)
    return math.cos(yaw), -math.sin(yaw)
end

--- Manoeuvre for a headland corner: turnStart and turnEnd at the corner point, only the heading changes.
---@param startPose table {x, z, yaw} the corner, heading of the side it arrives on (turnStart)
---@param endPose table {x, z, yaw} the corner, heading of the next side (turnEnd); its position is not used
---@param radius number turning radius in m
---@param params table|nil step, workingWidth (m, 0 if nil), minReverseAngle (rad), overshoot (m)
---@return table|nil {type ("threePoint" | "follow"), reverses, direction, length, depth (m driven past the
---        corner), cuspIndex (last forward point, threePoint only), endPose {x, z, yaw} (where the manoeuvre
---        ends), points = {{x, z, yaw, curvature, forward}}}
function TurnPlanner.planCorner(startPose, endPose, radius, params)
    params = params or {}
    local d = TurnPlanner.DEFAULTS
    local step = params.step or d.step
    local halfWidth = (params.workingWidth or 0) / 2
    local minReverseAngle = params.minReverseAngle or d.cornerMinReverseAngle
    local overshoot = params.overshoot or d.cornerOvershoot
    if radius == nil or radius <= 0 then
        return nil
    end
    local yawIn, yawOut = startPose.yaw, endPose.yaw
    local angle = normalizeAngle(yawOut - yawIn)
    local sign = angle >= 0 and 1 or -1
    local vx, vz = startPose.x, startPose.z
    local turn = { direction = sign > 0 and "left" or "right", points = {} }
    if math.abs(angle) < minReverseAngle then
        turn.type, turn.reverses, turn.length, turn.depth = "follow", false, 0, 0
        turn.points[1] = { x = vx, z = vz, yaw = normalizeAngle(yawIn), curvature = 0, forward = true }
        turn.endPose = { x = vx, z = vz, yaw = yawOut }
        return turn
    end
    local pts = turn.points
    local half = math.tan(math.abs(angle) / 2)
    -- the corner of the swath (outer edges of both sides) is halfWidth * half past the corner; the reverse arc
    -- needs radius * half to end on the next side's line
    local forwardLength = math.max(radius, halfWidth) * half + overshoot
    local straightBack = forwardLength - radius * half
    local dx, dz = math.sin(yawIn), math.cos(yawIn)
    local n = math.max(1, math.ceil(forwardLength / step - 1e-9))
    for i = 0, n do
        local s = forwardLength * i / n
        table.insert(pts, { x = vx + dx * s, z = vz + dz * s, yaw = normalizeAngle(yawIn), curvature = 0,
                            forward = true })
    end
    turn.cuspIndex = #pts
    -- reverse: straight back, then the arc. Its centre is on the side away from the turn.
    local ax, az = vx + dx * (forwardLength - straightBack), vz + dz * (forwardLength - straightBack)
    local m = math.ceil(straightBack / step - 1e-9)
    for i = 1, m do
        local s = forwardLength - straightBack * i / m
        table.insert(pts, { x = vx + dx * s, z = vz + dz * s, yaw = normalizeAngle(yawIn), curvature = 0,
                            forward = false })
    end
    local lx, lz = leftOf(yawIn)
    local cx, cz = ax - sign * radius * lx, az - sign * radius * lz
    local k = math.max(1, math.ceil(radius * math.abs(angle) / step - 1e-9))
    for i = 1, k do
        local yaw = yawIn + angle * i / k
        local ox, oz = leftOf(yaw)
        -- reversing while the heading turns toward the next side means steering the other way
        table.insert(pts, { x = cx + sign * radius * ox, z = cz + sign * radius * oz, yaw = normalizeAngle(yaw),
                            curvature = -sign / radius, forward = false })
    end
    local last = pts[#pts]
    turn.type, turn.reverses = "threePoint", true
    turn.depth = forwardLength
    turn.length = forwardLength + straightBack + radius * math.abs(angle)
    turn.endPose = { x = last.x, z = last.z, yaw = yawOut }
    return turn
end
