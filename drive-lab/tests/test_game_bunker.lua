--[[
The game side of a bunker silo (features/bunker_silo.feature, scenario "In the game"): game/FS25_Lotse/scripts/
BunkerSilos.lua with the game's own scripts (game/check), the mod loaded as its modDesc.xml says.
  - the map's bunker silos: placeables of the game's placeable system with spec_bunkerSilo (one silo) or
    spec_multiBunkerSilo (several), their inner areas, and which are open at both ends (team.SiloEnds; the rays cast
    with the engine's raycastAll, rebuilt here: level rays that hit the end walls given, the nearest first)
  - the wagon's discharge: the user's Claas Cargos 750 from its own files (game/check/vehicle.lua reads its discharge
    node by the paths and names of Dischargeable:loadDischargeNode): l/s, the line's width, where it leaves
  - tipping on and off as the player's key does (Dischargeable.actionEventToggleDischargeToGround): the game's checks
    first, then setDischargeState. What these do inside the game (the raycast of the discharge node, the density map,
    the tip animation) is the engine's and is recorded here, not run.
Skipped where there is no game (tools/build-lotse.ps1 unpacks its scripts and the Cargos into build/).
]]
local lu = require("luaunit")
local bit = require("bit")

local ROOT = LAB .. "/.."
package.path = ROOT .. "/game/check/?.lua;" .. package.path
local Build = dofile(ROOT .. "/game/build.lua")
local Game = require("game")
local Vehicle = require("vehicle")
local Gui, Farm = require("gui"), require("farm")

local SOURCE, FOLDER = Game.source(), Game.folder()
local CARGOS = ROOT .. "/build/vehicles/cargos750"

local function readable(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

local function needs(...)
    if not SOURCE then lu.skip("the game's scripts are not in build/gamesource (tools/build-lotse.ps1)") end
    for _, what in ipairs({ ... }) do
        if what == "vehicles" and not FOLDER then lu.skip("no installed game") end
        if what == "cargos" and not readable(CARGOS .. ".xml") then lu.skip("no Claas Cargos 750 in build/vehicles") end
    end
end

--- the mod's files: { [path in the mod] = text } (LOTSE_MOD: the mod as built there)
local files
local function modFiles()
    if files then return files end
    local dir = os.getenv("LOTSE_MOD")
    if not dir then
        files = Build.files(ROOT)
        return files
    end
    files = {}
    local pipe = io.popen('dir /s /b /a-d "' .. dir:gsub("/", "\\") .. '"')
    for line in pipe:lines() do
        local path = line:gsub("%s+$", ""):gsub("\\", "/")
        files[path:sub(#dir + 2)] = Game.read(path)
    end
    pipe:close()
    return files
end

--- the game with the mod in it, a map loaded, its bunker silos: { { x, z (its start corner's end, its middle), width,
--- length (along +z), closed ("back", "front"), several (more silos of the same placeable, side by side) } ... }
local function play(silos)
    if not FOLDER then lu.skip("no installed game (its font, for the mod's windows)") end
    local game = Game.new(SOURCE)
    -- (with its GUI and the farm: the mod's windows load with the map)
    Gui.install(game, { folder = FOLDER, files = modFiles() })
    Farm.install(game, FOLDER)
    local env = game.loadMod("FS25_Lotse", modFiles())
    for _, listener in ipairs(game.listeners) do listener:loadMap("map") end
    local G, mission = game.G, game.G.g_currentMission
    local placeables, walls, owner, rays = {}, {}, {}, {}
    local function area(x, z, w, l) return { sx = x + w / 2, sz = z, wx = x - w / 2, wz = z, hx = x + w / 2, hz = z + l } end
    for i, s in ipairs(silos or {}) do
        local p = { rootNode = G.createTransformGroup("silo " .. i) }
        local w, l = s.width or 11.5, s.length or 58
        if s.several then
            p.spec_multiBunkerSilo = { bunkerSilos = {} }
            for j = 0, s.several - 1 do
                table.insert(p.spec_multiBunkerSilo.bunkerSilos, { bunkerSiloArea = { inner = area(s.x + j * (w + 1), s.z, w, l) } })
            end
        else
            p.spec_bunkerSilo = { bunkerSilo = { bunkerSiloArea = { inner = area(s.x, s.z, w, l) } } }
        end
        if s.closed then
            -- (its collision group as the walls of the game's bunker silos and of the user's FS25_BunkerSiloModularSet
            -- have it: wallBackCollision collisionFilterGroup="0x1024", BUILDING + AI_BLOCKING + CAMERA_BLOCKING, no
            -- STATIC_OBJECT; data/placeables/planET/bgaBunkerSilo/bgaBunkerSilo.i3d)
            local wall = { node = G.createTransformGroup("wall " .. i), x0 = s.x - w, x1 = s.x + w * (s.several or 1) + w,
                           z = s.closed == "back" and s.z + l + 0.25 or s.z - 0.25, group = 0x1024 }
            owner[wall.node] = p
            walls[#walls + 1] = wall
        end
        placeables[#placeables + 1] = p
    end
    mission.placeableSystem = { getBunkerSilos = function() return placeables end }
    mission.getNodeObject = function(_, node) return owner[node] end
    G.getTerrainHeightAtWorldPos = function() return 0 end
    -- (the engine: synchronous, the callbacks before it returns; for each hit, the nearest first, the callback; true
    -- goes on to the next one: sdk/debugger/scriptBinding.xml "raycastAll", "-> boolean continueReporting", as
    -- PushHandTool:playerRaycastCallback and Rideable:groundRaycastCallback use it. A shape is hit when the ray's
    -- collision mask has a bit of the shape's group (sdk/collisionMasks.txt: for queries the mask selects one way).
    -- What a ray without a mask hits is not documented: asked so, it fails here)
    G.raycastAll = function(x, y, z, dx, dy, dz, distance, callback, target, mask)
        assert(type(mask) == "number", "raycastAll without a collision mask: what it hits then is not documented")
        rays[#rays + 1] = { x = x, y = y, z = z, dx = dx, dy = dy, dz = dz, distance = distance, mask = mask }
        local hits = {}
        for _, wall in ipairs(walls) do
            local t = math.abs(dz) > 1e-9 and (wall.z - z) / dz or -1
            local hx = x + dx * t
            if t >= 0 and t <= distance and hx >= wall.x0 and hx <= wall.x1 and bit.band(mask, wall.group) ~= 0 then
                hits[#hits + 1] = { t = t, node = wall.node }
            end
        end
        table.sort(hits, function(a, b) return a.t < b.t end)
        for i, h in ipairs(hits) do
            if not target[callback](target, h.node, x + dx * h.t, y, z + dz * h.t, h.t, 0, 0, -1, 0, h.node, i == #hits) then break end
        end
    end
    return game, env, rays
end

TestGameBunker = {}

-- Scenario: In the game
function TestGameBunker:testTheMapsBunkerSilos()
    needs()
    local _, env, rays = play({ { x = 100, z = 0 }, { x = 300, z = 0, closed = "back" }, { x = 500, z = 0, width = 7.5, length = 39, several = 2 } })
    local silos = env.Lotse.BunkerSilos.all()
    lu.assertEquals(#silos, 4, "one, one, and two of one placeable")
    -- its inner area as the game has it
    lu.assertEquals(silos[1].area, { sx = 105.75, sz = 0, wx = 94.25, wz = 0, hx = 105.75, hz = 58 })
    lu.assertTrue(silos[1].usable)
    lu.assertFalse(silos[2].usable)
    lu.assertStrContains(silos[2].why, "closed at one end")
    lu.assertTrue(silos[3].usable and silos[4].usable)
    lu.assertIs(silos[3].placeable, silos[4].placeable)
    lu.assertNotIs(silos[3].area, silos[4].area)
    -- two rays each, along the middle, 2 m above the ground, level
    lu.assertEquals(#rays, 8)
    for _, ray in ipairs(rays) do
        lu.assertAlmostEquals(ray.y, 2, 1e-9)
        lu.assertAlmostEquals(ray.dy, 0, 1e-9)
        -- (they ask for buildings, which the silos' walls are: shared/collisionMaskFlags.xml, bit 12)
        lu.assertEquals(bit.band(ray.mask, 2 ^ 12), 2 ^ 12)
    end
    lu.assertAlmostEquals(rays[1].x, 100, 1e-9)
    lu.assertAlmostEquals(rays[1].z, 2, 1e-9)
    -- the one by a marker
    lu.assertEquals(env.Lotse.BunkerSilos.near(100, -30).area, silos[1].area)
    lu.assertEquals(env.Lotse.BunkerSilos.near(510, 70).area, silos[4].area)
    lu.assertNil(env.Lotse.BunkerSilos.near(100, -300), "none within 100 m")
end

-- Scenario: In the game
function TestGameBunker:testAVehicleInTheSiloDoesNotHideItsEndWall()
    needs()
    local game, env = play({ { x = 100, z = 0, closed = "back" } })
    -- something else first along the ray (a vehicle in the silo), then the silo's back wall
    local engine = game.G.raycastAll
    local other = game.G.createTransformGroup("a vehicle")
    game.G.raycastAll = function(x, y, z, dx, dy, dz, distance, callback, target, mask)
        if target[callback](target, other, x, y, z + 10, 10, 0, 0, -1, 0, other, false) then
            engine(x, y, z, dx, dy, dz, distance, callback, target, mask)
        end
    end
    lu.assertFalse(env.Lotse.BunkerSilos.all()[1].usable)
end

--- the user's Fendt 1050 with his Cargos 750
local function rig()
    local game, env = play()
    local tractor = Vehicle.load(game, { xml = FOLDER .. "/data/vehicles/fendt/vario1000/vario1000.xml",
                                         i3d = FOLDER .. "/data/vehicles/fendt/vario1000/vario1000.i3d" })
    local wagon = Vehicle.load(game, { xml = CARGOS .. ".xml", i3d = CARGOS .. ".i3d" })
    Vehicle.attach(game, tractor, wagon, "trailerLow")
    return game, env, tractor, wagon
end

-- Scenario: In the game
function TestGameBunker:testTheWagonsDischarge()
    needs("vehicles", "cargos")
    local _, env, tractor, wagon = rig()
    local d = assert(env.Lotse.BunkerSilos.discharge(wagon))
    -- (cargos750.xml: emptySpeed="3178", info width="2.5"; its node at the very rear, z -6.05)
    lu.assertAlmostEquals(d.rate, 3178, 1e-6)
    lu.assertAlmostEquals(d.width, 2.5, 1e-9)
    lu.assertAlmostEquals(d.behind, 6.05, 0.3)
    -- what the decisions get of it: the lab's numbers of the Cargos 750
    local model = assert(env.Lotse.VehicleReader.new(tractor)).model
    lu.assertAlmostEquals(model.trailerSpec.drop.rate, 3178, 1e-6)
    lu.assertAlmostEquals(model.trailerSpec.drop.width, 2.5, 1e-9)
    -- a tractor alone discharges nothing
    local none, why = env.Lotse.BunkerSilos.discharge(tractor)
    lu.assertNil(none)
    lu.assertStrContains(why, "discharge")
end

-- Scenario: In the game
function TestGameBunker:testTippingOnAndOff()
    needs("vehicles", "cargos")
    local game, env, _, wagon = rig()
    local D, B = game.G.Dischargeable, env.Lotse.BunkerSilos
    -- the Cargos may tip to the ground by the player's key: the game's own check, on its discharge node as loaded
    -- (Dischargeable.lua:739, 743, 1342-1346: canDischargeToGround, not canStartGroundDischargeAutomatically)
    lu.assertTrue(wagon:getCanToggleDischargeToGround())
    local calls, allowed = {}, { toggle = true, ground = true, land = true, position = true }
    -- (what the game works out while it drives: the discharge node's raycast, the farmland, the density map)
    rawset(wagon, "getCanToggleDischargeToGround", function() calls[#calls + 1] = "toggle"; return allowed.toggle end)
    rawset(wagon, "getCanDischargeToGround", function(_, node) calls[#calls + 1] = "ground"; lu.assertNotNil(node); return allowed.ground end)
    rawset(wagon, "getCanDischargeToLand", function() calls[#calls + 1] = "land"; return allowed.land end)
    rawset(wagon, "getCanDischargeAtPosition", function() calls[#calls + 1] = "position"; return allowed.position end)
    -- (the key sets the state by setManualDischargeState, Dischargeable.actionEventToggleDischargeToGround; a Trailer
    -- overwrites it, Trailer.lua:1184)
    rawset(wagon, "setManualDischargeState", function(self, state) calls[#calls + 1] = state; self.spec_dischargeable.currentDischargeState = state end)
    lu.assertFalse(B.isTipping(wagon))
    lu.assertTrue(B.tip(wagon))
    lu.assertEquals(calls, { "toggle", "ground", "land", "position", D.DISCHARGE_STATE_GROUND })
    lu.assertTrue(B.isTipping(wagon))
    calls = {}
    lu.assertTrue(B.tip(wagon), "tipping already")
    lu.assertEquals(calls, {})
    B.stop(wagon)
    lu.assertEquals(calls, { D.DISCHARGE_STATE_OFF })
    lu.assertFalse(B.isTipping(wagon))
    calls = {}
    B.stop(wagon)
    lu.assertEquals(calls, {}, "stopped already")
    -- where the game does not let it tip, it does not, and says why
    for what, words in pairs({ toggle = "never tips to the ground", ground = "ground", land = "land", position = "room" }) do
        allowed[what] = false
        local ok, why = B.tip(wagon)
        lu.assertFalse(ok, what)
        lu.assertStrContains(why, words)
        lu.assertFalse(B.isTipping(wagon))
        allowed[what] = true
    end
end

--- the crew at a bunker silo (scripts/Crew.lua): what the decisions want (rig.wants.tip, team.Trips) is done with
--- Lotse.BunkerSilos on the wagon; where the game does not let it tip, the rig says why
function TestGameBunker:testTheCrewTipsAsTheDecisionsWant()
    needs("vehicles", "cargos")
    local game, env, _, wagon = rig()
    local D = game.G.Dischargeable
    local allowed = true
    rawset(wagon, "getCanDischargeToGround", function() return allowed end)
    rawset(wagon, "getCanDischargeToLand", function() return true end)
    rawset(wagon, "getCanDischargeAtPosition", function() return true end)
    rawset(wagon, "setManualDischargeState", function(self, state) self.spec_dischargeable.currentDischargeState = state end)
    local worked = 0
    local r = { wants = { tip = true }, game = { reader = { model = { kind = "rig" } },
                                                machine = { object = wagon, work = function() worked = worked + 1 end } } }
    local crewGame = env.Lotse.Crew.new()
    crewGame.apply(r, 0.016)
    lu.assertEquals(wagon:getDischargeState(), D.DISCHARGE_STATE_GROUND)
    lu.assertNil(r.trouble)
    r.wants.tip = false
    crewGame.apply(r, 0.016)
    lu.assertEquals(wagon:getDischargeState(), D.DISCHARGE_STATE_OFF)
    -- the game does not let it: why, and once it can again, no more
    allowed, r.wants.tip = false, true
    crewGame.apply(r, 0.016)
    lu.assertStrContains(r.trouble, "ground")
    allowed = true
    crewGame.apply(r, 0.016)
    lu.assertNil(r.trouble)
    lu.assertEquals(wagon:getDischargeState(), D.DISCHARGE_STATE_GROUND)
    -- (an unloading trigger: wants.tip is not there, the machines do the rest)
    r.wants = { unload = true }
    crewGame.apply(r, 0.016)
    lu.assertEquals(worked, 1)
end
