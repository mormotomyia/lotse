--[[
FS25_Lotse - SimBodies (test simulator)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The outlines of the simulated vehicles, so that they cannot drive through each other (physics; decided by the user:
"we must build in collisions"). Boxes {x, z, yaw, front, rear, width} as SimLoss.overlap takes them.
  unloader  its tractor at its pose, its wagon on its own track behind it (straight back while that is short)
  chopper   its body and its header
A vehicle whose move would make its outline overlap another vehicle stays where it was (blocks); moving out of an
overlap it is already in is allowed. tests/test_sim_bodies.lua describes it. Needs tests/sim/Loss.lua.
]]

SimBodies = {}

SimBodies.TRACTOR = { front = 4, rear = 2, width = 3 }
SimBodies.WAGON = { front = 5, rear = 5, width = 3 }
SimBodies.WAGON_BACK = 7           -- m behind the tractor's pose, on its own track: the middle of the wagon
SimBodies.BODY = { front = 5, rear = 4, width = 3.3 }
SimBodies.HEADER = { front = 6.2, rear = -5, width = 7.5 }

local function box(x, z, yaw, size)
    return { x = x, z = z, yaw = yaw, front = size.front, rear = size.rear, width = size.width }
end

--- the point `back` m behind the newest point of a track (and the heading there), nil if the track is too short
local function trackBack(track, back)
    local s = 0
    for i = #track, 2, -1 do
        local a, b = track[i], track[i - 1]
        local l = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
        if l > 0 and s + l >= back then
            local f = (back - s) / l
            return a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f, math.atan2(a.x - b.x, a.z - b.z)
        end
        s = s + l
    end
    return nil
end

--- pose {x, z, yaw, speed}; track: its own way so far, oldest first (nil: straight back)
function SimBodies.unloader(pose, track)
    local boxes = { box(pose.x, pose.z, pose.yaw, SimBodies.TRACTOR) }
    local wx, wz, wyaw
    if track and (pose.speed or 0) >= -0.1 then
        wx, wz, wyaw = trackBack(track, SimBodies.WAGON_BACK)
    end
    if wx == nil then
        local b = SimBodies.WAGON_BACK
        wx, wz, wyaw = pose.x - math.sin(pose.yaw) * b, pose.z - math.cos(pose.yaw) * b, pose.yaw
    end
    table.insert(boxes, box(wx, wz, wyaw, SimBodies.WAGON))
    return boxes
end

--- tractor at its pose, the wagon round the trailer's axle (SimTrailer:getPose()): physics of the trailer
SimBodies.TRAILER_WAGON = { front = 4.5, rear = 5.5, width = 3 }
function SimBodies.rig(pose, trailerPose)
    return { box(pose.x, pose.z, pose.yaw, SimBodies.TRACTOR),
             box(trailerPose.x, trailerPose.z, trailerPose.yaw, SimBodies.TRAILER_WAGON) }
end

function SimBodies.chopper(pose)
    return { box(pose.x, pose.z, pose.yaw, SimBodies.BODY), box(pose.x, pose.z, pose.yaw, SimBodies.HEADER) }
end

function SimBodies.overlapAny(a, b)
    for _, p in ipairs(a) do
        for _, q in ipairs(b) do
            if SimLoss.overlap(p, q) then
                return true
            end
        end
    end
    return false
end

--- does a move from the outline `before` to `after` drive into `other` (overlapping it after, not before)?
function SimBodies.blocks(before, after, other)
    return SimBodies.overlapAny(after, other) and not SimBodies.overlapAny(before, other)
end
