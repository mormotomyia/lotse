--[[
The full unloaders by road into a bunker silo and back (features/bunker_silo.feature): whole runs. The field of lesson 5
(l5-12) beside a road of the user's network (savegame3), one chopper, two Fendt 1050 with a Cargos 750, the player's
compactor in the silo (Lab.compactorCourse: to and fro, its way known to nobody).
  drive through: lesson 6 (challenges/l6-1-fahrsilo.json), a silo 11.5 m by 45 m inside (as wide as the game's large one), open at both
                 ends, along the network's lane of the marker "Silage-2", its open end 36 m beyond the marker
  one open end:  a large silo of the game (11.5 m by 58 m) with a back wall, its open end 34 m beside the lane of the marker
                 "Silage-1"
The lab judges on its own: the walls are obstacles, where the wagons' rears are while they tip (result.bunker.drops).
]]
local lu = require("luaunit")
local Json = require("Json")
local Lab = require("Lab")
local F = dofile(LAB .. "/tests/fixture_field.lua")

local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local runs = {}
local function through()
    runs.through = runs.through or Lab.runMany(Json.decode(read(LAB .. "/challenges/l6-1-fahrsilo.json")))
    return runs.through
end
local function oneEnd()
    if not runs.one then
        local c = Json.decode(read(LAB .. "/challenges/l6-1-fahrsilo.json"))
        c.field.silo = "Silage-1"
        c.field.bunker = { area = { sx = 874.25, sz = -1100, wx = 885.75, wz = -1100, hx = 874.25, hz = -1042 },
                           open = { front = true, back = false } }
        runs.one = Lab.runMany(c)
    end
    return runs.one
end

local function named(r, name) for _, v in ipairs(r.vehicles) do if v.name == name then return v end end end
local function failures(r) return table.concat(r.failures, "; ") end

--- the silo as the lab has it, to look at the samples: along (from its open front), across (from its middle)
local function siloOf(r)
    local inner = r.bunker.inner
    local sx, sz = (inner[1].x + inner[4].x) / 2, (inner[1].z + inner[4].z) / 2
    local ux, uz = (inner[2].x - inner[1].x) / r.bunker.length, (inner[2].z - inner[1].z) / r.bunker.length
    local vx, vz = (inner[4].x - inner[1].x) / r.bunker.width, (inner[4].z - inner[1].z) / r.bunker.width
    return function(x, z) return (x - sx) * ux + (z - sz) * uz, (x - sx) * vx + (z - sz) * vz end
end

--- the samples of unloader k from t0 to t1
local function between(r, k, t0, t1)
    local out = {}
    for _, s in ipairs(named(r, string.char(64 + k)).samples) do
        if s.t >= t0 and s.t <= t1 then out[#out + 1] = s end
    end
    return out
end

TestBunkerSilo = {}

-- Scenario: Two open ends: drive through
function TestBunkerSilo:testDriveThrough()
    local r = through()
    lu.assertTrue(r.passed, failures(r))
    local at, n = siloOf(r), 0
    for _, t in ipairs(r.trips) do
        if t.there then
            n = n + 1
            local first, last, back = math.huge, -math.huge, false
            for _, s in ipairs(between(r, t.k, t.silo, t.sets + 60)) do
                local along, across = at(s.x, s.z)
                if math.abs(across) < r.bunker.width / 2 then first, last = math.min(first, along), math.max(last, along) end
                if s.speed and s.speed < -0.05 then back = true end
            end
            lu.assertTrue(first < 0 and last > r.bunker.length, string.format("trip %d through it: %.1f .. %.1f", n, first, last))
            lu.assertFalse(back, "it never backs")
        end
    end
    lu.assertTrue(n >= 3, n .. " trips")
end

-- Scenario: One open end: in forwards, straight back out
function TestBunkerSilo:testOneOpenEnd()
    local r = oneEnd()
    lu.assertTrue(r.passed, failures(r))
    local at, n = siloOf(r), 0
    for _, t in ipairs(r.trips) do
        if t.there then
            n = n + 1
            local lane, deepest = nil, -math.huge
            for _, s in ipairs(between(r, t.k, t.silo, t.sets)) do
                local along, across = at(s.x, s.z)
                deepest = math.max(deepest, along)
                if along > 0 then
                    -- (in the silo it is on its lane: forwards and backwards the same)
                    lane = lane or across
                    lu.assertTrue(math.abs(across - lane) < 0.3, string.format("trip %d: %.2f m off its lane", n, across - lane))
                end
            end
            lu.assertTrue(deepest > r.bunker.length - 8, "to the back wall")
        end
    end
    lu.assertTrue(n >= 3, n .. " trips")
end

-- Scenario: As fast as spreads the load
function TestBunkerSilo:testTheLoadSpreadsOverItsPiece()
    for _, r in ipairs({ through(), oneEnd() }) do
        local at = siloOf(r)
        for _, t in ipairs(r.trips) do
            if t.sets then
                local lo, hi, litres = math.huge, -math.huge, 0
                for _, d in ipairs(r.bunker.drops) do
                    if d.k == t.k and d.t >= t.silo and d.t <= t.sets then
                        local along = at(d.x, d.z)
                        lo, hi, litres = math.min(lo, along), math.max(hi, along), litres + d.litres
                    end
                end
                -- (each place is a piece of 20.8 m or 29 m: a load lies over most of it, not in a heap)
                lu.assertTrue(hi - lo > 15, string.format("unloader %d spread its load over %.1f m", t.k, hi - lo))
                lu.assertTrue(litres > 30000, litres .. " l")
            end
        end
    end
end

-- Scenario: The compactor is in the silo, its way unknown
function TestBunkerSilo:testRuleAToTheCompactor()
    for _, r in ipairs({ through(), oneEnd() }) do
        lu.assertTrue(r.passed, failures(r))
        -- the compactor drove about in the silo while the wagons tipped there
        local at, w, together = siloOf(r), named(r, "W"), 0
        local moving = 0
        for _, s in ipairs(w.samples) do
            if math.abs(s.speed or 0) > 0.1 then moving = moving + 1 end
        end
        for _, d in ipairs(r.bunker.drops) do
            for _, s in ipairs(w.samples) do
                if math.abs(s.t - d.t) < 0.05 then
                    local along = at(s.x, s.z)
                    if along > 0 and along < r.bunker.length then together = together + 1 end
                end
            end
        end
        lu.assertTrue(together > 50, together .. " moments")
        lu.assertTrue(moving > #w.samples / 3, "it drives about")
    end
end

-- Scenario: One in the silo at a time
function TestBunkerSilo:testOneInTheSiloAtATime()
    for _, r in ipairs({ through(), oneEnd() }) do
        local at = siloOf(r)
        local inside = {}
        for _, name in ipairs({ "A", "B" }) do
            for _, s in ipairs(named(r, name).samples) do
                local along, across = at(s.x, s.z)
                if along > 0 and along < r.bunker.length and math.abs(across) < r.bunker.width / 2 then
                    local key = math.floor(s.t * 10 + 0.5)
                    lu.assertNil(inside[key], string.format("two in the silo at t=%.1f s", s.t))
                    inside[key] = name
                end
            end
        end
    end
end

-- Scenario: All of it in the silo
function TestBunkerSilo:testAllOfItLandsInTheSilo()
    for _, r in ipairs({ through(), oneEnd() }) do
        lu.assertTrue(r.passed, failures(r))
        F.assertAllInTheWagons(r)
        local at, tipped = siloOf(r), 0
        for _, d in ipairs(r.bunker.drops) do
            -- (the discharge line across the wagon's rear, its two ends)
            for _, side in ipairs({ -1, 1 }) do
                local x = d.x + side * math.cos(d.yaw) * d.width / 2
                local z = d.z - side * math.sin(d.yaw) * d.width / 2
                local along, across = at(x, z)
                lu.assertTrue(along >= 0 and along <= r.bunker.length and math.abs(across) <= r.bunker.width / 2,
                        string.format("at t=%.1f s it tipped beside the silo: %.1f m along, %.1f m across", d.t, along, across))
            end
            tipped = tipped + d.litres
        end
        local loaded, left = 0, 0
        for _, name in ipairs({ "A", "B" }) do
            local m = named(r, name).metrics.beside
            loaded, left = loaded + m.loaded, left + m.fill * 44500
        end
        lu.assertAlmostEquals(tipped, loaded - left, 1, "every litre loaded and not in a wagon at the end lies in the silo")
        for _, t in ipairs(r.trips) do
            if t.there then lu.assertNotNil(t.empty, "it came back empty") end
        end
    end
end
