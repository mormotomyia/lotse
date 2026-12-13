--[[
When the chopper's pipe loads a wagon (features/opening_cut.feature), as the game does it (notes/pipe-reach.md): the
lab's side of it (sim.Vehicles), and the mod's estimate with something in hand (team.Behind).
]]
local lu = require("luaunit")
local Vehicles = require("sim.Vehicles")
local Behind = require("team.Behind")

local function chopper() return Vehicles.chopper({ x = 0, z = 0, yaw = 0 }, {}) end
--- a rig with its wagon's box beginning d m behind where the pipe turns, `aside` m to the left
local function rig(d, aside, yaw)
    local r = Vehicles.rig({ x = 0, z = 0, yaw = yaw or 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    r:place({ x = aside or 0, z = -d + r.hitchOffset + r.trailerSpec.load.box.first, yaw = yaw or 0 })
    return r
end

TestPipeBehind = {}

function TestPipeBehind:testStraightBehindUpToTheTriggersEnd()
    local c = chopper()
    for _, fill in ipairs({ 0, 0.5, 1 }) do
        lu.assertTrue(c:loads(rig(12), fill))
        lu.assertTrue(c:loads(rig(18), fill))
        lu.assertTrue(c:loads(rig(17, 1.9), fill))
        lu.assertFalse(c:loads(rig(20.5), fill))
    end
    -- the mod keeps something in hand, and never says yes where the game says no
    lu.assertTrue(Behind.reaches(c, rig(17.4, 1.9), 0))
    lu.assertFalse(Behind.reaches(c, rig(18.5), 0))
    for d = 10, 24, 0.5 do
        for aside = -12, 12, 1 do
            if Behind.reaches(c, rig(d, aside), 0) then lu.assertTrue(c:loads(rig(d, aside), 0), d .. " " .. aside) end
        end
    end
end

function TestPipeBehind:testBesideAsBefore()
    local c = chopper()
    local r = Vehicles.rig({ x = 13.5, z = 2, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    lu.assertTrue(c:loads(r, 0))
    r:place({ x = 16, z = 2, yaw = 0 })
    lu.assertFalse(c:loads(r, 0))
    -- too far ahead: the pipe does not turn that far
    r:place({ x = 7, z = 14, yaw = 0 })
    lu.assertFalse(c:loads(r, 0))
end
