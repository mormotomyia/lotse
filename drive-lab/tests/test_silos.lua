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

function TestSilos:testNoNetwork()
    local at, why = Silos.place(nil, { id = "s1", name = "Biogas", x = 110, z = 0 })
    lu.assertNil(at)
    lu.assertEquals(why, "no AutoDrive network")
end

--- bunker silos are needed (the user, 2026-12-15), but how they are driven is not built yet
function TestSilos:testABunkerSiloIsKnownButNotDrivenYet()
    lu.assertEquals(Silos.kind({ placeable = { spec_bunkerSilo = {} } }), "bunker")
    lu.assertEquals(Silos.kind({ placeable = { spec_multiBunkerSilo = {} } }), "bunker")
    lu.assertEquals(Silos.kind({ placeable = { spec_silo = {} } }), "trigger")
    lu.assertEquals(Silos.kind({ kind = "bunker" }), "bunker")
    local at, why = Silos.place(network(), { id = "b", name = "Fahrsilo", x = 100, z = 0, kind = "bunker" })
    lu.assertNil(at)
    lu.assertEquals(why, "bunker silos are not driven yet")
end
