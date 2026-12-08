--[[
drive-lab - ADRoundabout
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The roundabout of lesson 2 (challenges/l2-7-kreisverkehr.json, tools/make_roundabout.lua) as an AutoDrive network:
a waypoint graph in AutoDrive's own terms (ADNetwork), every connection one-way.

  - the ring: RING_R m round (0, 0), counter-clockwise on the map (x east = right, z south = down): at its east point
    the way goes north (-z). Waypoints every <= CURVE_STEP m, the entries' and exits' nodes on it.
  - 4 arms E, N, W, S, ARM_END m from the centre (120 m from the ring's middle line): an inbound one-way lane LANE m
    right of the arm's centre line (right-hand traffic) and an outbound one-way lane LANE m on the other side,
    straight, waypoints every <= STRAIGHT_STEP m (AutoDrive records straights up to 12 m apart).
  - entry and exit curves of CURVE_R m, tangent to the lane and to the ring, waypoints every <= CURVE_STEP m.
  - at each arm's end a U-turn (radius LANE) from the outbound lane into the inbound one, so every arm can be left
    and reached; the map marker ("Nord", "Ost", "Süd", "West") on the outbound lane's end.
]]

local ADRoundabout = {}

local RING_R = 20
local LANE = 3.5
local CURVE_R = 15
local ARM_END = 140
local CURVE_STEP = 2.5
local STRAIGHT_STEP = 10

local sqrt, cos, sin, atan2, ceil, pi = math.sqrt, math.cos, math.sin, math.atan2, math.ceil, math.pi

-- the east arm's entry curve: its centre (CX, CZ), where it meets the ring (ring angle THETA_IN, curve angle ALPHA_IN)
local CX = sqrt((RING_R + CURVE_R) ^ 2 - (LANE + CURVE_R) ^ 2)
local CZ = -(LANE + CURVE_R)
local THETA_IN = atan2(CZ, CX)
local ALPHA_IN = atan2(-CZ, -CX)

local ARMS = {
    { key = "E", phi = 0, marker = "Ost" },
    { key = "N", phi = -pi / 2, marker = "Nord" },
    { key = "W", phi = -pi, marker = "West" },
    { key = "S", phi = -3 * pi / 2, marker = "Süd" },
}
local MARKER_ORDER = { "Nord", "Ost", "Süd", "West" }

local function r3(v)
    local r = math.floor(v * 1000 + 0.5) / 1000
    return r == 0 and 0 or r
end

--- (x, z) of the east arm's frame turned to the arm at angle phi
local function turn(x, z, phi)
    local c, s = cos(phi), sin(phi)
    return x * c - z * s, x * s + z * c
end

--- points of an arc (centre, radius, angle a0 to a1) every <= step m, without its first point, with its last one
local function arcPoints(cx, cz, r, a0, a1, step, out)
    local n = math.max(1, ceil(math.abs(a1 - a0) * r / step - 1e-9))
    for k = 1, n do
        local a = a0 + (a1 - a0) * k / n
        out[#out + 1] = { cx + r * cos(a), cz + r * sin(a) }
    end
end

--- points of a straight from (x0, z0) to (x1, z1) every <= step m, without its first point, with its last one
local function linePoints(x0, z0, x1, z1, step, out)
    local l = sqrt((x1 - x0) ^ 2 + (z1 - z0) ^ 2)
    local n = math.max(1, ceil(l / step - 1e-9))
    for k = 1, n do
        out[#out + 1] = { x0 + (x1 - x0) * k / n, z0 + (z1 - z0) * k / n }
    end
end

--- the graph (ADNetwork's form): nodes, byId, markers, mapName, version
function ADRoundabout.build()
    local nodes, byId = {}, {}
    local function add(x, z)
        local n = { id = #nodes + 1, x = r3(x), y = 0, z = r3(z), out = {}, incoming = {}, flags = 0 }
        nodes[#nodes + 1] = n
        byId[n.id] = n
        return n
    end
    local function link(a, b)
        table.insert(a.out, b.id)
        table.insert(b.incoming, a.id)
    end

    -- the ring, theta falling from the east exit round once; the entries' and exits' angles are nodes
    local stops = {}
    for _, arm in ipairs(ARMS) do
        table.insert(stops, { theta = -THETA_IN + arm.phi, arm = arm, kind = "exit" })
        table.insert(stops, { theta = THETA_IN + arm.phi, arm = arm, kind = "entry" })
    end
    local ring = {}
    for i, s in ipairs(stops) do
        local n = add(RING_R * cos(s.theta), RING_R * sin(s.theta))
        s.arm[s.kind] = n
        ring[#ring + 1] = n
        local nextTheta = stops[i + 1] and stops[i + 1].theta or (stops[1].theta - 2 * pi)
        local pts = {}
        arcPoints(0, 0, RING_R, s.theta, nextTheta, CURVE_STEP, pts)
        for k = 1, #pts - 1 do
            ring[#ring + 1] = add(pts[k][1], pts[k][2])
        end
    end
    for i = 1, #ring do
        link(ring[i], ring[i % #ring + 1])
    end

    -- each arm: from its exit node out, the U-turn, back in to its entry node
    local markerNode = {}
    for _, arm in ipairs(ARMS) do
        local phi = arm.phi
        local pts = {}
        -- the exit curve (the entry mirrored), from the ring to the outbound lane
        local ex, ez = turn(CX, -CZ, phi)
        arcPoints(ex, ez, CURVE_R, -ALPHA_IN + phi, -pi / 2 + phi, CURVE_STEP, pts)
        -- the outbound lane
        local x0, z0 = turn(CX, LANE, phi)
        local x1, z1 = turn(ARM_END, LANE, phi)
        linePoints(x0, z0, x1, z1, STRAIGHT_STEP, pts)
        local markerAt = #pts
        -- the U-turn round the arm's end, turning left
        local ux, uz = turn(ARM_END, 0, phi)
        arcPoints(ux, uz, LANE, pi / 2 + phi, -pi / 2 + phi, CURVE_STEP, pts)
        -- the inbound lane
        local x2, z2 = turn(ARM_END, -LANE, phi)
        local x3, z3 = turn(CX, -LANE, phi)
        linePoints(x2, z2, x3, z3, STRAIGHT_STEP, pts)
        -- the entry curve, from the lane to the ring (without the ring's node)
        local cx, cz = turn(CX, CZ, phi)
        arcPoints(cx, cz, CURVE_R, pi / 2 + phi, ALPHA_IN + phi, CURVE_STEP, pts)
        pts[#pts] = nil

        local prev = arm.exit
        for k, p in ipairs(pts) do
            local n = add(p[1], p[2])
            link(prev, n)
            prev = n
            if k == markerAt then markerNode[arm.marker] = n end
        end
        link(prev, arm.entry)
    end

    local markers = {}
    for _, name in ipairs(MARKER_ORDER) do
        markers[#markers + 1] = { id = markerNode[name].id, name = name, group = "All" }
    end
    return { nodes = nodes, byId = byId, markers = markers, mapName = "DriveLab_Roundabout", version = "3.0.1.4" }
end

return ADRoundabout
