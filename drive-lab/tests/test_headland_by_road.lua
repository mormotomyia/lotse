--[[
Whole fields with nothing cut by the user's roads, where a crew stood for good until 2026-12-20 ("nobody gets on"): an empty
wagon in the lane of the first round, a full one with no way off (features/headland.feature). Through work.Crews, seen as the
game sees it (fixture_parts.lua), the rigs where they stood then.
]]
local lu = require("luaunit")
local AD = require("network.ADNetwork")
local Parts = dofile(LAB .. "/tests/fixture_parts.lua")

TestHeadlandByRoad = {}

local network
--- the field harvested: points and starts as { x, z }, all rigs facing `yaw`; parts: so many
local function harvested(points, starts, yaw, parts)
    if not network then
        local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
        network = AD.parse(f:read("*a"))
        f:close()
    end
    local n = network.byId[AD.markerByName(network, "Silage-1").id]
    local outline, poses = {}, {}
    for i, p in ipairs(points) do outline[i] = { x = p[1], z = p[2] } end
    for i, p in ipairs(starts) do poses[i] = { x = p[1], z = p[2], yaw = yaw } end
    local w = Parts.new({ points = outline, network = network, starts = poses,
                          silo = { id = "s", name = "Silage", x = n.x, z = n.z, kind = "trigger" } })
    w:run(9000, function() return w.work.phase == "done" or w.work.stood > 150 end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    lu.assertEquals(#w.works, parts)
    lu.assertNil(w.touched)
    lu.assertEquals(w.lost, 0)
    lu.assertTrue(w.crop:share() > 0.99, w.crop:share())
    return w
end

-- Scenario: Too late to follow the crew round, it waits before the gate
function TestHeadlandByRoad:testItWaitsBeforeTheGate()
    harvested({ { 920, -1464.5 }, { 1060, -1464.5 }, { 1060, -1334.5 }, { 920, -1334.5 } },
              { { 990, -1316.5 }, { 986, -1294.5 }, { 940, -1289.5 } }, math.pi, 1)
end

-- Scenario: Back to a chopper that stands shortly after a corner
function TestHeadlandByRoad:testBackToAChopperAfterACorner()
    harvested({ { 930, -1484.5 }, { 1080, -1484.5 }, { 1080, -1334.5 }, { 930, -1334.5 } },
              { { 1005, -1316.5 }, { 1001, -1294.5 }, { 955, -1289.5 } }, math.pi, 1)
end

-- Scenario: Back to a chopper alone in the first row
function TestHeadlandByRoad:testBackToAChopperInTheFirstRow()
    harvested({ { 800, -1594.5 }, { 940, -1594.5 }, { 940, -1464.5 }, { 1060, -1464.5 }, { 1060, -1334.5 }, { 800, -1334.5 } },
              { { 782, -1464.5 }, { 760, -1468.5 }, { 755, -1514.5 } }, math.pi / 2, 2)
end

-- Scenario: Out over the edge to the gate's own track
function TestHeadlandByRoad:testOutToTheGatesOwnTrack()
    harvested({ { 780, -1634.5 }, { 930, -1634.5 }, { 930, -1484.5 }, { 1080, -1484.5 }, { 1080, -1334.5 }, { 780, -1334.5 } },
              { { 762, -1484.5 }, { 740, -1488.5 }, { 735, -1534.5 } }, math.pi / 2, 2)
end
