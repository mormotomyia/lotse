--[[ order.Kinds and order.Places: what a rig is, which field, which silo (features/orders.feature) ]]
local lu = require("luaunit")
local Kinds, Places = require("order.Kinds"), require("order.Places")

TestKinds = {}

local function kind(facts)
    local k, why = Kinds.of(facts)
    return k and k.kind or why
end

-- Scenario: What a rig is comes from what it can do
function TestKinds:testByWhatItCanDo()
    lu.assertEquals(kind({ harvests = "chop" }), "chopper")
    lu.assertEquals(kind({ harvests = "thresh", capacity = 18000 }), "combine")
    lu.assertEquals(kind({ wagons = { { chaff = true, capacity = 44500 } } }), "loaderWagon")
    lu.assertEquals(kind({ wagons = { { chaff = true, grain = true, capacity = 30000 } } }), "tipper")
    lu.assertEquals(kind({ wagons = { { grain = true, capacity = 20000 } } }), "hopper")
    lu.assertEquals(kind({ wagons = { { grain = true, pipe = true, capacity = 33000 } } }), "augerWagon")
end

function TestKinds:testWhatIsOfNoUse()
    lu.assertEquals(kind({}), "noUse")
    lu.assertEquals(kind({ wagons = { { capacity = 12000 } } }), "noUse", "one for grapes only")
end

function TestKinds:testHowMuchItCarries()
    lu.assertEquals(Kinds.of({ harvests = "thresh", capacity = 18000 }).capacity, 18000)
    lu.assertEquals(Kinds.of({ harvests = "chop" }).capacity, 0)
    -- a lorry with a trailer carries both; what cannot carry the crop does not count
    lu.assertEquals(Kinds.of({ wagons = { { capacity = 500 }, { chaff = true, grain = true, capacity = 20000 },
                                          { chaff = true, grain = true, capacity = 30000 } } }).capacity, 50000)
end

-- Scenario: A mower and a rake get their roles by what they are
function TestKinds:testMowersAndRakes()
    lu.assertEquals(kind({ mows = true }), "mower")
    lu.assertEquals(kind({ rakes = true }), "rake")
    lu.assertEquals(Kinds.of({ mows = true }).capacity, 0)
    -- (what it harvests decides first, then what it mows: a front mower on a tractor with a rake behind mows)
    lu.assertEquals(kind({ harvests = "chop", mows = true }), "chopper")
    lu.assertEquals(kind({ mows = true, rakes = true }), "mower")
    lu.assertEquals(kind({ rakes = true, wagons = { { chaff = true, capacity = 40000 } } }), "rake")
end

TestPlaces = {}

local MAIZE = { name = "MAIZE", chopped = "CHAFF", threshed = "MAIZE" }
local WHEAT = { name = "WHEAT", chopped = "CHAFF", threshed = "WHEAT" }
local GRASS = { name = "GRASS", chopped = "GRASS_WINDROW", mown = "GRASS_WINDROW" }
local SOY = { name = "SOYBEAN", threshed = "SOYBEAN" }

local function square(id, x, z, crop)
    return { id = id, name = tostring(id), x = x, z = z, crop = crop,
             points = { { x = x - 50, z = z - 50 }, { x = x + 50, z = z - 50 }, { x = x + 50, z = z + 50 }, { x = x - 50, z = z + 50 } } }
end

function TestPlaces:testTheWorkFollowsFromTheRigAndTheCrop()
    lu.assertEquals(Places.work("chopper", MAIZE), "chop")
    lu.assertEquals(Places.work("loaderWagon", WHEAT), "chop")
    lu.assertEquals(Places.work("combine", MAIZE), "thresh")
    lu.assertEquals(Places.work("augerWagon", nil), "thresh")
    -- a tipper carries both: what is usually done with this crop
    lu.assertEquals(Places.work("tipper", MAIZE), "chop")
    lu.assertEquals(Places.work("tipper", WHEAT), "thresh")
    lu.assertEquals(Places.work("tipper", GRASS), "chop")
    lu.assertEquals(Places.work("tipper", SOY), "thresh")
end

function TestPlaces:testWhatThereIsToHaul()
    lu.assertEquals(Places.yield("chop", MAIZE), "CHAFF")
    lu.assertEquals(Places.yield("thresh", WHEAT), "WHEAT")
    lu.assertNil(Places.yield("chop", SOY))
    lu.assertNil(Places.yield("chop", nil))
    lu.assertFalse(Places.fits("thresh", GRASS))
end

-- Scenario: The work follows from the rig
function TestPlaces:testMowing()
    lu.assertEquals(Places.work("mower", MAIZE), "mow")
    lu.assertEquals(Places.work("rake", nil), "mow")
    lu.assertTrue(Places.fits("mow", GRASS))
    lu.assertFalse(Places.fits("mow", MAIZE), "maize is not mown")
    lu.assertFalse(Places.fits("mow", nil))
    lu.assertTrue(Places.fits("mow", nil, "GRASS_WINDROW"), "mown grass lies there: the rakes have work")
    lu.assertFalse(Places.fits("chop", nil, "GRASS_WINDROW"))
    lu.assertNil(Places.yield("mow", GRASS), "nothing is hauled")
end

function TestPlaces:testHowFarAFieldIs()
    local field = square(1, 0, 0)
    lu.assertEquals(Places.distance(field, 0, 0), 0)
    lu.assertAlmostEquals(Places.distance(field, 80, 0), 30, 1e-9, "to its border, not to its middle")
    lu.assertAlmostEquals(Places.distance(field, 53, 54), 5, 1e-9)
    lu.assertAlmostEquals(Places.distance({ x = 3, z = 4 }, 0, 0), 5, 1e-9, "without a border")
end

-- Scenario: The silo
function TestPlaces:testTheNearestSiloThatTakesIt()
    local function silo(id, x, ...)
        local fills = {}
        for _, f in ipairs({ ... }) do fills[f] = true end
        return { id = id, x = x, z = 0, takes = function(fill) return fills[fill] == true end }
    end
    local silos = { silo("far", 900, "CHAFF"), silo("grain", 100, "WHEAT"), silo("near", -300, "CHAFF", "WHEAT"), silo("nowhere", 200, "CHAFF") }
    local field = square(1, 0, 0, MAIZE)
    local function ids(list)
        local out = {}
        for n, s in ipairs(list) do out[n] = s.id end
        return out
    end
    lu.assertEquals(ids(Places.silos(silos, field, "CHAFF")), { "nowhere", "near", "far" })
    lu.assertEquals(ids(Places.silos(silos, field, "CHAFF", function(s) return s.id ~= "nowhere" end)), { "near", "far" })
    -- (it does not know whether one gets there: it stays in)
    lu.assertEquals(ids(Places.silos(silos, field, "WHEAT", function() return nil end)), { "grain", "near" })
    lu.assertEquals(Places.silos(silos, field, nil), {})
    -- nobody gets to any that takes it: why, for the nearest one
    local none, why = Places.silos(silos, field, "CHAFF", function(s) return false, "no way to " .. s.id end)
    lu.assertEquals(none, {})
    lu.assertEquals(why, "no way to nowhere")
    lu.assertNil(select(2, Places.silos(silos, field, "CHAFF", function(s) return s.id == "far" or false, "no" end)), "one is left")
end
