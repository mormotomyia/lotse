--[[
Which silo the crews drive to, and how they unload there (features/crew_in_game.feature): work.Silos. The kind of silo is
decided in one place only.
]]
local lu = require("luaunit")
local Silos = require("work.Silos")

TestSilos = {}

local function network()
    local byId = {
        [1] = { id = 1, x = 0, z = 0 }, [2] = { id = 2, x = 100, z = 0 }, [3] = { id = 3, x = 400, z = 0 },
    }
    return { nodes = { byId[1], byId[2], byId[3] }, byId = byId,
             markers = { { id = 1, name = "Yard" }, { id = 2, name = "Silage-1" }, { id = 3, name = "Far" } } }
end

function TestSilos:testTheMarkerNearestTheSilo()
    local at = Silos.place(network(), { id = "s1", name = "Biogas", x = 110, z = 20 })
    lu.assertEquals(at, { node = 2, kind = "trigger", marker = "Silage-1" })
end

function TestSilos:testNoMarkerNearIt()
    local at, why = Silos.place(network(), { id = "s1", name = "Biogas", x = 250, z = 0 })
    lu.assertNil(at)
    lu.assertEquals(why, "AutoDrive has no marker near Biogas: set one where the crop is unloaded")
end

-- Scenario: No silo
function TestSilos:testAFieldTargetIsNoSilo()
    local g = network()
    table.insert(g.markers, { id = 4, name = "Feld 13a", group = "Felder", ofField = true })
    g.byId[4] = { id = 4, x = 111, z = 20 }
    lu.assertEquals(Silos.place(g, { id = "s1", name = "Biogas", x = 110, z = 20 }).marker, "Silage-1")
end

function TestSilos:testNoNetwork()
    local at, why = Silos.place(nil, { id = "s1", name = "Biogas", x = 110, z = 0 })
    lu.assertNil(at)
    lu.assertEquals(why, "no AutoDrive network")
end

--- a bunker silo open at both ends (the user, 2026-12-15): driven through, tipping while driving (team.Trips with team.Bunker).
--- What the crews need of it comes with the silo (the game part: Lotse.BunkerSilos): its inner area, the rays of team.SiloEnds
local AREA = { sx = 105.75, sz = 20, wx = 94.25, wz = 20, hx = 105.75, hz = 65 }
local function bunker(closed)
    return { id = "b", name = "Fahrsilo", x = 100, z = 42.5, kind = "bunker",
             bunker = { area = AREA, hitsItself = function(ray) return closed ~= nil and ray.closes == closed end } }
end

function TestSilos:testABunkerSiloOpenAtBothEnds()
    lu.assertEquals(Silos.kind({ placeable = { spec_bunkerSilo = {} } }), "bunker")
    lu.assertEquals(Silos.kind({ placeable = { spec_multiBunkerSilo = {} } }), "bunker")
    lu.assertEquals(Silos.kind({ placeable = { spec_silo = {} } }), "trigger")
    lu.assertEquals(Silos.kind({ kind = "bunker" }), "bunker")
    local silo = bunker()
    local at = Silos.place(network(), silo)
    lu.assertEquals(at, { node = 2, kind = "bunker", marker = "Silage-1", bunker = silo.bunker })
    -- (the trigger's has none)
    lu.assertNil(Silos.place(network(), { id = "s1", name = "Biogas", x = 110, z = 20 }).bunker)
end

function TestSilos:testABunkerSiloClosedAtOneEndIsRefused()
    local at, why = Silos.place(network(), bunker("back"))
    lu.assertNil(at)
    lu.assertEquals(why, "the bunker silo is closed at one end: the Lotse only drives through bunker silos open at both ends")
    -- (nor without its area: the game part did not find it)
    local silo = bunker()
    silo.bunker = nil
    at, why = Silos.place(network(), silo)
    lu.assertNil(at)
    lu.assertEquals(why, "Fahrsilo: where its walls stand is not known")
end
