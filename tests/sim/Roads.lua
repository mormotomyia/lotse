--[[
FS25_Lotse - SimRoads (test simulator)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The simulated road layout around a field, built as a RoadNetwork (mod/FS25_Lotse/scripts/road/RoadNetwork.lua must
be loaded first). tests/test_sim_roads.lua describes it.

SimRoads.ring(width, height, opts) -> roads

Coordinates (world x, z; GIANTS: facing +z the left side is +x, facing (dirX, dirZ) the right side is
(-dirZ, dirX)):
  - The field is the rectangle (0, 0) - (width, height).
  - Around it a strip of `strip` m (5), then a two-lane road, lanes `laneWidth` m (3.5) wide. Lane centres are
    nearLaneOffset = strip + laneWidth / 2 (6.75 m) and farLaneOffset = strip + 1.5 * laneWidth (10.25 m) outside
    the field edge. Right-hand traffic: the near lane (next to the field) runs so that the field is on the
    driver's right: along the bottom side (z < 0) towards +x, then +z on the side x > width, -x along the top and
    -z on the side x < 0. The far lane runs the other way round.
  - Rounded corners: the arcs of a corner have a common centre `cornerInset` = cornerRadius - nearLaneOffset m
    inside the field corner, so the near lane has the radius cornerRadius (9 m) and the far lane cornerRadius +
    laneWidth (12.5 m). At the corner the road comes about 0.9 m closer to the field than on the straights.
  - Node spacing about `nodeSpacing` m (2).
  - The silo road leaves the ring on the bottom side (z < 0) at x = siloX (150, deliberately not centred), straight
    towards -z. Lane to the silo at x = siloX + laneWidth / 2 (on the right facing -z), lane back at
    x = siloX - laneWidth / 2. The junction allows all turns: right turns with radius turnRadius (8 m), left turns
    with turnRadius + laneWidth (11.5 m), which cross the oncoming lane. All turns meet the silo road at
    z = -(farLaneOffset + turnRadius) (-18.25 m).
  - The silo road ends at z = siloZ = -(strip + 2 * laneWidth) - siloDistance (-2012 m for 2000 m), so it is
    siloDistance m long from the outer road edge. There it fans out into 2 parallel drive-through bays, centres
    bayGap (8 m) apart around the lane to the silo; the unloading point of each bay (siloBays) is 40 m beyond
    siloZ. Behind the bays they merge again, a turn-around loop of radius turnaroundRadius (12 m) turns left and
    leads back, beside the bays, onto the lane back to the field. Speed limit in the silo area: siloSpeed.
  - Shoulders (decided by the user, 2026-12-07): `shoulder` m (4) of grass beside the road where an unloader may
    stand briefly and manoeuvre or reverse with its trailer, then go on on the road. Outside the ring road (beyond
    its outer edge, strip + 2 * laneWidth = 12 m outside the field edge, following the rounded corners) and on both
    sides of the silo road (beyond x = siloX +- laneWidth) from the ring to siloZ; not in the silo area. Inside the
    ring the strip is the grass beside the road. A shoulder is not road: no lane, no turn at the junction.

roads = {
  network,                     -- RoadNetwork
  field = {x0, z0, x1, z1}, strip, laneWidth, nearLaneOffset, farLaneOffset, cornerRadius, siloX, siloZ,
  lanes = {ringNear, ringFar, siloOut, siloIn, bays = {lane1, lane2}, turnaround,
           turns = {nearToSilo, farToSilo, siloToNear, siloToFar}},   -- node ids in driving order
  siloBays = {node1, node2},   -- unloading points (route targets)
  ringNodes,                   -- all nodes of both ring lanes: where an unloader can get on/off from the strip
  isNearLane, isRingNode,      -- sets by node id
  shoulder,                    -- m, the shoulders' width
  isShoulder(x, z),            -- is (x, z) on a shoulder? (a function, not a method)
}
]]

SimRoads = {}

SimRoads.DEFAULTS = {
    strip = 5,                  -- m between field edge and road
    laneWidth = 3.5,            -- m
    cornerRadius = 9,           -- m, near lane; >= 8
    nodeSpacing = 2,            -- m
    siloX = 150,                -- m, where the silo road leaves the bottom side
    siloDistance = 2000,        -- m from the outer road edge to the end of the silo road
    shoulder = 4,               -- m of grass beside the road, outside the ring and along the silo road
    turnRadius = 8,             -- m, right turns at the junction (left turns: + laneWidth)
    bayGap = 8,                 -- m between the centres of the two bays
    turnaroundRadius = 12,      -- m
    speedLimit = 40 / 3.6,      -- m/s
    siloSpeed = 15 / 3.6,       -- m/s in the silo area
}

local function appendStraight(pts, x1, z1, spacing)
    local p = pts[#pts]
    local len = math.sqrt((x1 - p.x) ^ 2 + (z1 - p.z) ^ 2)
    local n = math.max(1, math.ceil(len / spacing - 1e-9))
    local x0, z0 = p.x, p.z
    for i = 1, n do
        table.insert(pts, { x = x0 + (x1 - x0) * i / n, z = z0 + (z1 - z0) * i / n })
    end
end

--- arc around (cx, cz) with radius r from angle a0 to a1 (angles in the x-z plane: (cos, sin) = (x, z));
--- the start point is expected to be the last point already in pts
local function appendArc(pts, cx, cz, r, a0, a1, spacing)
    local n = math.max(1, math.ceil(r * math.abs(a1 - a0) / spacing - 1e-9))
    for i = 1, n do
        local a = a0 + (a1 - a0) * i / n
        table.insert(pts, { x = cx + r * math.cos(a), z = cz + r * math.sin(a) })
    end
end

--- from the last point `length` m along (dirX, dirZ) and at the same time `shift` m sideways along (latX, latZ),
--- with a smooth (cosine) lateral profile
local function appendShift(pts, dirX, dirZ, length, latX, latZ, shift, spacing)
    local p = pts[#pts]
    local x0, z0 = p.x, p.z
    local n = math.max(1, math.ceil(length / spacing - 1e-9))
    for i = 1, n do
        local u = i / n
        local side = shift * (1 - math.cos(math.pi * u)) / 2
        table.insert(pts, { x = x0 + dirX * length * u + latX * side, z = z0 + dirZ * length * u + latZ * side })
    end
end

--- the near-lane-direction (counterclockwise in x-z) loop at offset d outside the field; the bottom side is split
--- at the x values in `breaks` so nodes exist there
local function ringLoop(width, height, d, inset, breaks, spacing)
    local r = d + inset
    local a = inset
    local pts = { { x = a, z = -d } }
    for _, x in ipairs(breaks) do
        appendStraight(pts, x, -d, spacing)
    end
    appendStraight(pts, width - a, -d, spacing)
    appendArc(pts, width - a, a, r, -math.pi / 2, 0, spacing)
    appendStraight(pts, width + d, height - a, spacing)
    appendArc(pts, width - a, height - a, r, 0, math.pi / 2, spacing)
    appendStraight(pts, a, height + d, spacing)
    appendArc(pts, a, height - a, r, math.pi / 2, math.pi, spacing)
    appendStraight(pts, -d, a, spacing)
    appendArc(pts, a, a, r, math.pi, 3 * math.pi / 2, spacing)
    table.remove(pts)               -- back at the start: the lane is closed
    return pts
end

local function findAt(net, ids, x, z)
    for _, id in ipairs(ids) do
        local n = net:getNode(id)
        if math.abs(n.x - x) < 1e-6 and math.abs(n.z - z) < 1e-6 then
            return id
        end
    end
    error(string.format("no node at (%.2f, %.2f)", x, z))
end

local function reversed(list)
    local res = {}
    for i = #list, 1, -1 do
        table.insert(res, list[i])
    end
    return res
end

function SimRoads.ring(width, height, opts)
    local o = {}
    for k, v in pairs(SimRoads.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    local net = RoadNetwork.new({ speedLimit = o.speedLimit })
    local sp, lw, hw = o.nodeSpacing, o.laneWidth, o.laneWidth / 2
    local dn, df = o.strip + hw, o.strip + lw + hw
    local inset = o.cornerRadius - dn
    assert(inset >= 0, "cornerRadius must be at least the near lane offset")
    local sx = o.siloX
    local rr, rl = o.turnRadius, o.turnRadius + lw
    local zj = -(df + rr)                               -- where all turns meet the silo road
    local xWest, xEast = sx - hw - rr, sx + hw + rr     -- turn ends/starts on the ring
    local breaks = { xWest, xEast }

    -- ring: near lane counterclockwise, far lane the other way round
    local ringNear = net:addLane(ringLoop(width, height, dn, inset, breaks, sp), { closed = true })
    local ringFar = net:addLane(reversed(ringLoop(width, height, df, inset, breaks, sp)), { closed = true })

    -- silo road
    local siloZ = -(o.strip + 2 * lw) - o.siloDistance
    local outPts = { { x = sx + hw, z = zj } }
    appendStraight(outPts, sx + hw, siloZ, sp)
    local siloOut = net:addLane(outPts)
    local inPts = { { x = sx - hw, z = siloZ + 20 } }
    appendStraight(inPts, sx - hw, zj, sp)
    local siloIn = net:addLane(inPts)

    -- junction: all four turns
    local turns = {}
    local pts = { net:getNode(findAt(net, ringNear, xWest, -dn)) }
    appendArc(pts, sx + hw - rl, -dn - rl, rl, math.pi / 2, 0, sp)
    pts[1], pts[#pts] = findAt(net, ringNear, xWest, -dn), siloOut[1]
    turns.nearToSilo = net:addLane(pts)
    pts = { net:getNode(findAt(net, ringFar, xEast, -df)) }
    appendArc(pts, sx + hw + rr, -df - rr, rr, math.pi / 2, math.pi, sp)
    pts[1], pts[#pts] = findAt(net, ringFar, xEast, -df), siloOut[1]
    turns.farToSilo = net:addLane(pts)
    pts = { net:getNode(siloIn[#siloIn]) }
    appendArc(pts, sx - hw + rl, zj, rl, math.pi, math.pi / 2, sp)
    pts[1], pts[#pts] = siloIn[#siloIn], findAt(net, ringNear, xEast, -dn)
    turns.siloToNear = net:addLane(pts)
    pts = { net:getNode(siloIn[#siloIn]) }
    appendArc(pts, sx - hw - rr, zj, rr, 0, math.pi / 2, sp)
    pts[1], pts[#pts] = siloIn[#siloIn], findAt(net, ringFar, xWest, -df)
    turns.siloToFar = net:addLane(pts)

    -- silo: fan out into two bays, merge behind them, turn around and back onto the lane to the field
    local entry = siloOut[#siloOut]
    local mergeZ = siloZ - 80
    local bays, siloBays, merge = {}, {}, nil
    for k, side in ipairs({ -1, 1 }) do
        local bx = sx + hw + side * o.bayGap / 2
        pts = { net:getNode(entry) }
        appendShift(pts, 0, -1, 20, 1, 0, bx - (sx + hw), sp)
        appendStraight(pts, bx, siloZ - 60, sp)
        appendShift(pts, 0, -1, 20, 1, 0, (sx + hw) - bx, sp)
        pts[1] = entry
        if merge then pts[#pts] = merge end
        bays[k] = net:addLane(pts, { speedLimit = o.siloSpeed })
        merge = bays[k][#bays[k]]
        siloBays[k] = findAt(net, bays[k], bx, siloZ - 40)
    end
    local rt = o.turnaroundRadius
    pts = { net:getNode(merge) }
    appendArc(pts, sx + hw - rt, mergeZ, rt, 0, -math.pi, sp)
    local backX = sx + hw - 2 * rt
    appendStraight(pts, backX, siloZ - 20, sp)
    appendShift(pts, 0, 1, 40, 1, 0, (sx - hw) - backX, sp)
    pts[1], pts[#pts] = merge, siloIn[1]
    local turnaround = net:addLane(pts, { speedLimit = o.siloSpeed })

    -- the shoulders: grass beside the road edge, outside the ring road (the rounded road's outer edge plus up to
    -- `shoulder` m) and on both sides of the silo road, from the ring to siloZ; never on a lane or a turn
    local roadOuter, sh = o.strip + 2 * lw, o.shoulder
    local arcs = {      -- the turns at the junction: centre, radius, angle range
        { cx = sx + hw - rl, cz = -dn - rl, r = rl, a0 = 0, a1 = math.pi / 2 },             -- nearToSilo
        { cx = sx + hw + rr, cz = -df - rr, r = rr, a0 = math.pi / 2, a1 = math.pi },       -- farToSilo
        { cx = sx - hw + rl, cz = zj, r = rl, a0 = math.pi / 2, a1 = math.pi },             -- siloToNear
        { cx = sx - hw - rr, cz = zj, r = rr, a0 = 0, a1 = math.pi / 2 },                   -- siloToFar
    }
    local function onTurn(x, z)
        for _, a in ipairs(arcs) do
            local dx, dz = x - a.cx, z - a.cz
            local ang = math.atan2(dz, dx)
            if math.abs(math.sqrt(dx * dx + dz * dz) - a.r) <= hw and ang >= a.a0 - 1e-9 and ang <= a.a1 + 1e-9 then
                return true
            end
        end
        return false
    end
    local function isShoulder(x, z)
        if sh <= 0 then
            return false
        end
        -- distance outside the field, measured to the rounded road (the corners' centres are `inset` inside)
        local dx = math.max(inset - x, 0, x - (width - inset))
        local dz = math.max(inset - z, 0, z - (height - inset))
        local ringOut = math.sqrt(dx * dx + dz * dz) - inset
        local alongSilo = z >= siloZ and z <= -roadOuter
        local side = math.abs(x - sx)
        if alongSilo and side <= lw then
            return false                                -- the silo road, up to the ring
        end
        local besideRing = ringOut > roadOuter and ringOut <= roadOuter + sh
        local besideSilo = alongSilo and side <= lw + sh
        return (besideRing or besideSilo) and not onTurn(x, z)
    end

    local ringNodes, isNearLane, isRingNode = {}, {}, {}
    for _, id in ipairs(ringNear) do
        table.insert(ringNodes, id)
        isNearLane[id], isRingNode[id] = true, true
    end
    for _, id in ipairs(ringFar) do
        table.insert(ringNodes, id)
        isRingNode[id] = true
    end

    return {
        network = net,
        field = { x0 = 0, z0 = 0, x1 = width, z1 = height },
        strip = o.strip,
        laneWidth = lw,
        nearLaneOffset = dn,
        farLaneOffset = df,
        cornerRadius = o.cornerRadius,
        siloX = sx,
        siloZ = siloZ,
        lanes = { ringNear = ringNear, ringFar = ringFar, siloOut = siloOut, siloIn = siloIn, bays = bays,
                  turnaround = turnaround, turns = turns },
        siloBays = siloBays,
        ringNodes = ringNodes,
        isNearLane = isNearLane,
        isRingNode = isRingNode,
        shoulder = sh,
        isShoulder = isShoulder,
    }
end
