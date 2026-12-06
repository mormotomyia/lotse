-- Step definitions for unloader_turn.feature
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ChopperEscort.lua")

Steps:define("^the chopper harvests a row and the unloader drives beside it$", function(world)
    local P = ChopperEscort.DEFAULTS
    world.h = { x = 0, z = 0, dirX = 0, dirZ = 1, speed = 10 / 3.6, turnRate = 0, pipeSide = "right",
                distanceToHeadland = 200, isTurning = false }
    world.u = { x = -P.pipeLateral, z = P.alongOffset }
end)

Steps:define("^the unloader's target has a position and a heading$", function(world)
    local r = ChopperEscort.compute(world.h, world.u)
    lu.assertEquals(type(r.targetX), "number")
    lu.assertEquals(type(r.targetZ), "number")
    lu.assertAlmostEquals(math.sqrt(r.targetDirX ^ 2 + r.targetDirZ ^ 2), 1, 1e-9)
    lu.assertAlmostEquals(r.targetDirX * world.h.dirX + r.targetDirZ * world.h.dirZ, 1, 1e-9)
end)

---------------------------------------------------------------------------
-- Turning within a land: closed loop (tests/sim/LandSim.lua, all decisions by HarvestTeam)
---------------------------------------------------------------------------
dofile(ROOT .. "/tests/sim/LandSim.lua")

local landRecord
local function land(world)
    landRecord = landRecord or LandSim.run()
    world.land = landRecord
    return landRecord
end

Steps:define("^the chopper has harvested the first row of a land$", function(world)
    land(world)
end)
Steps:define("^the unloader has followed it in the lane behind it$", function(world)
    lu.assertTrue(#world.land.row1X > 10, "the unloader did not drive up the first row")
    for _, x in ipairs(world.land.row1X) do
        lu.assertTrue(math.abs(x) <= LandSim.LANE, string.format("left the lane: x = %.2f", x))
    end
end)
Steps:define("^the chopper turns at the headland into the neighbouring row$", function(world)
    lu.assertEquals(world.land.turn.kind, "rowChange")
end)
Steps:define("^the chopper has finished its turn before the unloader$", function(world)
    lu.assertTrue(world.land.ownTurn, "the unloader did not turn by itself")
end)
Steps:define("^the unloader's target is beside the chopper on the harvested side, at the start of the next row$", function(world)
    local goal, e = world.land.plan[#world.land.plan], world.land.turn.endPose
    -- the harvested side of row 2 (facing -z) is row 1, at smaller x
    local side = (goal.x - e.x) * math.cos(e.yaw) - (goal.z - e.z) * math.sin(e.yaw)   -- + = left of the chopper
    lu.assertEquals(world.land.turn.nextHarvestedSide, "left")
    lu.assertAlmostEquals(side, ChopperEscort.DEFAULTS.pipeLateral, 0.1)
    local along = (goal.x - e.x) * math.sin(e.yaw) + (goal.z - e.z) * math.cos(e.yaw)
    lu.assertTrue(math.abs(along) <= 3, string.format("%.1f m from the start of the row", along))
end)
Steps:define("^the target points in the driving direction of the next row$", function(world)
    local goal, e = world.land.plan[#world.land.plan], world.land.turn.endPose
    lu.assertTrue(math.cos(goal.yaw - e.yaw) > 0.999)
end)
Steps:define("^the unloader turns on the harvested headland with the turning circle of its rig$", function(world)
    lu.assertTrue(world.land.ownTurn)
    for _, q in ipairs(world.land.plan) do
        lu.assertTrue(LandSim.allowed(q.x, q.z), string.format("planned over standing crop at (%.1f, %.1f)", q.x, q.z))
        lu.assertTrue(math.abs(q.curvature or 0) <= 1 / 6 + 1e-9, "tighter than its turning circle")
    end
end)
Steps:define("^afterwards it drives back at most ([%d%.]+) m beside the track it came on$", function(world, m)
    local rec, mean = world.land, 0
    lu.assertTrue(#rec.row2X > 10, "did not drive back")
    for _, x in ipairs(rec.row1X) do mean = mean + x / #rec.row1X end
    for _, x in ipairs(rec.row2X) do
        lu.assertTrue(math.abs(x - mean) <= tonumber(m), string.format("%.2f m beside its track", x - mean))
    end
end)
Steps:define("^the unloader never comes closer than ([%d%.]+) m to the chopper$", function(world, m)
    lu.assertTrue(world.land.minDistance >= tonumber(m), string.format("came within %.1f m", world.land.minDistance))
end)
Steps:define("^it only drives on harvested ground$", function(world)
    lu.assertEquals(world.land.outside, 0)
end)
Steps:define("^the chopper harvests at most ([%d%.]+) m without the unloader at its pipe$", function(world, m)
    lu.assertTrue(world.land.harvestedWithoutUnloader <= tonumber(m),
            string.format("%.1f m without unloader", world.land.harvestedWithoutUnloader))
end)
Steps:define("^the unloader's own turn keeps ([%d%.]+) m away from where the chopper waits$", function(world, m)
    local e = world.land.turn.endPose
    for _, q in ipairs(world.land.plan) do
        lu.assertTrue(math.sqrt((q.x - e.x) ^ 2 + (q.z - e.z) ^ 2) >= tonumber(m) - 1e-9)
    end
end)
Steps:define("^afterwards the unloader drives beside the chopper, at no more than ([%d%.]+) km/h$", function(world, kmh)
    lu.assertTrue(world.land.besideAfterOwnTurn, "never beside the chopper after its own turn")
    lu.assertTrue(world.land.maxSpeedAfterOwnTurn * 3.6 <= tonumber(kmh) + 1e-6)
end)

---------------------------------------------------------------------------
-- Sharp corner on the headland: closed loop (tests/sim/CornerSim.lua, all decisions by HarvestTeam)
---------------------------------------------------------------------------
dofile(ROOT .. "/tests/sim/CornerSim.lua")

local cornerRecord
Steps:define("^the chopper is harvesting the outermost headland$", function(world)
    cornerRecord = cornerRecord or CornerSim.run()
    world.corner = cornerRecord
    lu.assertNotNil(world.corner.turn, "the unloader never made room at a corner")
end)
Steps:define("^the next corner is still ([%d%.]+) m away$", function(world, m)
    lu.assertEquals(tonumber(m), 40)        -- CornerSim records the escort mode 35..45 m before the corner
end)
Steps:define("^the chopper drives its 3%-point turn at the corner$", function(world)
    lu.assertTrue(world.corner.turn.reverses)
end)
Steps:define("^the chopper has driven its 3%-point turn at the corner$", function(world)
    lu.assertNotNil(world.corner.modeAfter, "the chopper did not get 30 m along the next side")
end)
Steps:define("^the unloader has pulled out at least ([%d%.]+) m to the outer side$", function(world, m)
    lu.assertTrue((world.corner.outerOffsetAtReverse or -1) >= tonumber(m),
            string.format("%.1f m to the outer side", world.corner.outerOffsetAtReverse or -1))
end)
Steps:define("^it never comes closer than ([%d%.]+) m to the chopper$", function(world, m)
    lu.assertTrue(world.corner.minDistance >= tonumber(m), string.format("came within %.1f m", world.corner.minDistance))
end)
Steps:define("^from where it waits it drives forwards only to the chopper's pipe on the next side$", function(world)
    lu.assertNotNil(world.corner.inPath)
    lu.assertEquals(world.corner.inPath.reverseLength, 0)
end)
Steps:define("^the chopper harvests at most ([%d%.]+) m of the next side without the unloader at its pipe$", function(world, m)
    lu.assertTrue(world.corner.harvestedWithoutUnloader <= tonumber(m),
            string.format("%.1f m without unloader", world.corner.harvestedWithoutUnloader))
end)
Steps:define("^the unloader did not reverse$", function(world)
    lu.assertFalse(world.corner.unloaderReversed)
end)
Steps:define("^([%d%.]+) m along the next side the unloader follows behind the chopper again$", function(world, m)
    lu.assertEquals(tonumber(m), 30)
    lu.assertEquals(world.corner.modeAfter, "behind")
    lu.assertTrue(world.corner.distanceAfter <= 20, string.format("%.1f m from the chopper", world.corner.distanceAfter))
end)
Steps:define("^the unloader was never more than ([%d%.]+) m outside the field$", function(world, m)
    lu.assertTrue(world.corner.maxOutside <= tonumber(m), string.format("%.1f m outside", world.corner.maxOutside))
end)
local leavingRecord
Steps:define("^its unloader leaves full as the chopper starts its 3%-point turn at the corner$", function(world)
    leavingRecord = leavingRecord or CornerSim.run({ unloaderLeaves = true })
    world.corner = leavingRecord
end)
Steps:define("^the chopper has had ([%d%.]+) seconds for its turn$", function(world, s)
    world.turnSeconds = tonumber(s)
end)
Steps:define("^the chopper has finished its 3%-point turn$", function(world)
    local t = world.corner.turnFinished
    lu.assertTrue(t ~= nil and t <= world.turnSeconds,
            t and string.format("only after %.0f s", t) or "it never finished its turn")
end)
Steps:define("^after its turn the chopper's track starts anew, so the next unloader does not follow it through the turn$",
        function(world)
            lu.assertTrue((world.corner.trailAfterTurn or math.huge) <= 2,
                    string.format("%.1f m of track through the turn", world.corner.trailAfterTurn or -1))
        end)
Steps:define("^after its turn it harvested at most ([%d%.]+) m without an unloader at its pipe$", function(world, m)
    lu.assertTrue((world.corner.harvestedAfterTurn or 0) <= tonumber(m),
            string.format("%.1f m", world.corner.harvestedAfterTurn or 0))
end)
