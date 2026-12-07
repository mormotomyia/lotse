--[[
SimBodies: the outlines of the simulated vehicles, so that they cannot drive through each other (physics, decided by
the user: "we must build in collisions"). An unloader is its tractor at its pose and its wagon on its own track behind
it; a chopper is its body and its header. A vehicle whose move would make its outline overlap another vehicle stays
where it was (tests/sim/LogisticsSim.lua).
]]
local lu = require("luaunit")
dofile(ROOT .. "/tests/sim/Loss.lua")
dofile(ROOT .. "/tests/sim/Bodies.lua")

TestSimBodies = {}

function TestSimBodies:testAnUnloaderIsItsTractorAndItsWagonOnItsTrack()
    -- facing +z at (0, 0), driven straight up x = 0: the wagon 2..12 m behind it
    local track = {}
    for z = -20, 0, 0.5 do table.insert(track, { x = 0, z = z }) end
    local boxes = SimBodies.unloader({ x = 0, z = 0, yaw = 0, speed = 3 }, track)
    lu.assertEquals(#boxes, 2)
    lu.assertTrue(SimLoss.overlap(boxes[2], { x = 0, z = -10, yaw = 0, front = 0.5, rear = 0.5, width = 1 }),
            "the wagon is behind it")
    lu.assertFalse(SimLoss.overlap(boxes[2], { x = 0, z = -14, yaw = 0, front = 0.5, rear = 0.5, width = 1 }))
    -- after a curve the wagon is on the track, not straight behind
    local bent = {}
    for x = -20, 0, 0.5 do table.insert(bent, { x = x, z = 0 }) end        -- came from -x, now faces +z
    local b = SimBodies.unloader({ x = 0, z = 0, yaw = 0, speed = 3 }, bent)
    lu.assertTrue(SimLoss.overlap(b[2], { x = -7, z = 0, yaw = 0, front = 0.5, rear = 0.5, width = 1 }))
end

function TestSimBodies:testARigIsItsTractorAndItsTrailerWhereTheTrailerIs()
    -- decided by the user (2026-12-07): trailers are simulated; the wagon is where the trailer physics puts it
    local boxes = SimBodies.rig({ x = 0, z = 0, yaw = 0 }, { x = -3, z = -7, yaw = math.rad(30) })
    lu.assertEquals(#boxes, 2)
    lu.assertTrue(SimLoss.overlap(boxes[2], { x = -3, z = -7, yaw = 0, front = 0.5, rear = 0.5, width = 1 }),
            "the wagon round the trailer's axle")
    lu.assertFalse(SimLoss.overlap(boxes[2], { x = 0, z = -7, yaw = 0, front = 0.5, rear = 0.5, width = 1 }),
            "not straight behind the tractor")
end

function TestSimBodies:testAChopperIsItsBodyAndItsHeader()
    local boxes = SimBodies.chopper({ x = 0, z = 0, yaw = 0 })
    -- the header 7.5 m wide in front
    lu.assertTrue(SimBodies.overlapAny(boxes, { { x = 3.5, z = 5.6, yaw = 0, front = 0.2, rear = 0.2, width = 0.2 } }))
    lu.assertFalse(SimBodies.overlapAny(boxes, { { x = 3.5, z = 0, yaw = 0, front = 0.2, rear = 0.2, width = 0.2 } }))
end

function TestSimBodies:testAMoveIntoAnotherVehicleIsBlocked()
    local other = SimBodies.chopper({ x = 0, z = 10, yaw = math.pi })      -- facing -z towards it
    local before = SimBodies.unloader({ x = 0, z = -2, yaw = 0 }, nil)
    local after = SimBodies.unloader({ x = 0, z = 0, yaw = 0 }, nil)
    lu.assertFalse(SimBodies.overlapAny(before, other))
    lu.assertTrue(SimBodies.overlapAny(after, other), "4 m tractor front meets the header")
    lu.assertTrue(SimBodies.blocks(before, after, other))
    -- moving away from an overlap it is already in is allowed (it must get out of it)
    lu.assertFalse(SimBodies.blocks(after, before, other))
end
