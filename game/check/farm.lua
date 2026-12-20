--[[
Farm - what is on a map, outside the game: the game's fill types and fruits (its own data/maps files in its own managers),
fields with a crop, silos, and the player's vehicles with the abilities their types give them (sdk/xmlDoku/vehicleTypes.xml).

  Farm.install(game, folder of the installed game)
      game.farm:field(id, { x, z, size, fruit, growth, owner, contract, lying })  a square one; growth: a state, "ripe" (default);
                                              lying: the fill type of mown grass that lies all over it
      game.farm:noField(x0, x1, z0, z1)       no field ground there any more: what parts a field, or is missing of one
      game.farm:silo(id, name, { x, z, fills = "CHAFF WHEAT", owner })           one to unload at
      game.farm:bunker(id, name, { x, z, owner, full, closed, width, length })   a bunker silo (inner area width x length,
                                              11.5 x 58 m, its start corner's end across (x, z), along +z); full: it
                                              ferments; closed = "back" / "front": a wall across that end
      game.farm.rays                          what raycastAll was asked: { x, y, z, dx, dz, distance, hit (id of the bunker
                                              silo whose wall it hit first) } ...
      game.farm:vehicle(id, vehicle, owner)                                      the player's; vehicle: Vehicle.load's
      game.farm:abilities(vehicle, xml)       spec_combine, spec_trailer, spec_pipe, spec_mower, spec_windrower by its type, as the
                                              game sets them
      game.farm.entered                       the vehicle the player asked to get into

Rebuilt, as the zip leaves it out: Field, FieldState:update, how far a fruit has grown (the foliage files are not read:
ripe is state 7, ready for chopping 6, cut 9), UnloadingStation, AccessHandler (a farm gets to its own things and to
those of nobody), the shop (g_storeManager:getItemByXMLFilename, StoreItemUtil.loadSpecsFromXML: the working width only). Of the engine: a flat terrain (getTerrainHeightAtWorldPos: 0), what lies on the ground
(DensityMapHeightUtil.getFillLevelAtArea, by the area's start corner: a field's lying), raycastAll (synchronous, level rays: it
hits the end walls of bunker silos only, the nearest first, where the ray's collision mask has a bit of the wall's group;
the callback returns true to go on to the next hit, as the game's PushHandTool:playerRaycastCallback has it; a ray
without a mask fails, as what the engine hits then is not documented), g_currentMission:getNodeObject (the placeable of a
wall).
]]

local bit = require("bit")
local GiantsXml = require("giants_xml")
local Scene = require("scene")

local Farm = {}
Farm.__index = Farm

Farm.GROWTH = { forage = 6, ripe = 7, growing = 4, cut = 9 }

local function parse(path)
    local f = assert(io.open(path, "rb"), path)
    local text = f:read("*a"):gsub("^\239\187\191", "")
    f:close()
    return GiantsXml.parse(text).children[1]
end

local function each(node, name, out)
    out = out or {}
    for _, c in ipairs(node.children) do
        if c.name == name then out[#out + 1] = c end
        each(c, name, out)
    end
    return out
end

local TITLES = { MAIZE = "Mais", WHEAT = "Weizen", GRASS = "Gras", CHAFF = "Häckselgut", BARLEY = "Gerste" }

--- the game's managers with what is in the game's files
local function crops(G, folder)
    local fills, fruits = G.FillTypeManager.new(), G.FruitTypeManager.new()
    fills:initDataStructures()
    fruits:initDataStructures()
    G.g_fillTypeManager, G.g_fruitTypeManager = fills, fruits
    G.FillTypeManager.SEND_NUM_BITS = 9
    local document = parse(folder .. "/data/maps/maps_fillTypes.xml")
    for _, f in ipairs(each(document, "fillType")) do
        if f.attrs.name then
            local name = f.attrs.name:upper()
            -- (FillTypeDesc:loadFromXMLFile: physics#massPerLiter in kg, kept in t; 1 kg without it)
            local physics = each(f, "physics")[1]
            local kg = physics and tonumber(physics.attrs.massPerLiter) or 1
            fills:addFillType({ name = name, title = TITLES[name] or name, massPerLiter = kg * 0.001 })
        end
    end
    for _, c in ipairs(each(document, "fillTypeCategory")) do
        local index = fills:addFillTypeCategory(c.attrs.name, true)
        for name in c.text:gmatch("%S+") do fills:addFillTypeToCategory(fills:getFillTypeIndexByName(name), index) end
    end
    document = parse(folder .. "/data/maps/maps_fruitTypes.xml")
    for _, converter in ipairs(each(document, "fruitTypeConverter")) do
        local made = fruits.fruitTypeConverters[fruits:addFruitTypeConverter(converter.attrs.name, true)]
        for _, c in ipairs(each(converter, "converter")) do
            local name = c.attrs.from
            if fruits.nameToIndex[name] == nil and fills:getFillTypeByName(name) ~= nil then
                local index = #fruits.fruitTypes + 1
                local fruit = { index = index, name = name, fillType = fills:getFillTypeByName(name), minHarvestingGrowthState = 7,
                                maxHarvestingGrowthState = 8, minForageGrowthState = 6, maxForageGrowthState = 8 }
                fruits.fruitTypes[index], fruits.indexToFruitType[index], fruits.nameToIndex[name] = fruit, fruit, index
            end
            if fruits.nameToIndex[name] ~= nil then
                made[fruits.nameToIndex[name]] = { fillTypeIndex = fills:getFillTypeIndexByName(c.attrs.to),
                                                   conversionFactor = tonumber(c.attrs.factor) }
            end
        end
    end
end

function Farm.install(game, folder)
    local G = game.G
    local self = setmetatable({ game = game, G = G, folder = folder, fields = {}, stations = {}, bunkers = {}, vehicles = {} }, Farm)
    game.farm = self
    crops(G, folder)
    local mission = G.g_currentMission

    G.AccessHandler = { NOBODY = 0, EVERYONE = 15 }
    mission.accessHandler = {
        canFarmAccess = function(_, farmId, object) return object.ownerFarmId == farmId or object.ownerFarmId == 0 end,
        canFarmAccessLand = function(_, farmId, x, z) return G.g_farmlandManager:getCanAccessLandAtWorldPosition(farmId, x, z) end,
    }
    mission.missionInfo = { isValid = true }
    mission.missionDynamicInfo = { isMultiplayer = false }
    mission.vehicleSystem = { vehicles = self.vehicles, getVehicleByUniqueId = function(_, id)
        for _, v in ipairs(self.vehicles) do if v:getUniqueId() == id then return v end end
    end }
    mission.storageSystem = { getUnloadingStations = function() return self.stations end }
    mission.placeableSystem = { getBunkerSilos = function() return self.bunkers end }
    self.walls, self.rays, self.nodeObjects = {}, {}, {}
    mission.getNodeObject = function(_, node) return self.nodeObjects[node] end
    G.getTerrainHeightAtWorldPos = function() return 0 end
    G.raycastAll = function(x, y, z, dx, dy, dz, distance, callback, target, mask)
        assert(type(mask) == "number", "raycastAll without a collision mask: what it hits then is not documented")
        local hits = {}
        for _, wall in ipairs(self.walls) do
            -- (a wall across the silo at z = wall.z, from x0 to x1; the ray level)
            if math.abs(dy) < 1e-9 and math.abs(dz) > 1e-9 then
                local t = (wall.z - z) / dz
                local hx = x + dx * t
                if t >= 0 and t <= distance and hx >= wall.x0 and hx <= wall.x1 and bit.band(mask, wall.group) ~= 0 then
                    hits[#hits + 1] = { t = t, wall = wall }
                end
            end
        end
        table.sort(hits, function(a, b) return a.t < b.t end)
        local ray = { x = x, y = y, z = z, dx = dx, dz = dz, distance = distance }
        self.rays[#self.rays + 1] = ray
        for i, h in ipairs(hits) do
            ray.hit = ray.hit or h.wall.id
            if not target[callback](target, h.wall.node, x + dx * h.t, y, z + dz * h.t, h.t, 0, 0, -1, 0, h.wall.node, i == #hits) then
                break
            end
        end
    end
    G.g_localPlayer.requestToEnterVehicle = function(_, vehicle) self.entered = vehicle end
    -- (the shop: an item for each vehicle's file; its specs as Vehicle.loadSpecValueWorkingWidth reads them from it)
    local items = {}
    G.g_storeManager = { getItemByXMLFilename = function(_, name)
        if name == nil then return nil end
        items[name:lower()] = items[name:lower()] or { xmlFilename = name }
        return items[name:lower()]
    end }
    G.StoreItemUtil = { loadSpecsFromXML = function(item)
        if item.specs ~= nil then return end
        local width = each(parse(item.xmlFilename), "workingWidth")[1]
        item.specs = { workingWidth = width and { width = tonumber(width.text), minWidth = tonumber(width.attrs.minWidth or width.text) } or nil }
    end }

    local function fieldAt(x, z)
        for _, f in ipairs(self.fields) do
            if math.abs(x - f.x) <= f.half and math.abs(z - f.z) <= f.half then return f end
        end
    end
    self.without = {}
    --- field ground, as the player has left it
    local function onGround(x, z)
        for _, b in ipairs(self.without) do if x > b[1] and x < b[2] and z > b[3] and z < b[4] then return false end end
        return fieldAt(x, z) ~= nil
    end
    game.complete.FSDensityMapUtil = function(U)
        function U.getFieldDataAtWorldPosition(x, _, z)
            local on = onGround(x, z)
            return on, on and 1 or 0, on and 1 or 0
        end
    end
    G.g_fieldManager = { getFields = function() return self.fields end }
    G.g_farmlandManager = { getCanAccessLandAtWorldPosition = function(_, farmId, x, z)
        local f = fieldAt(x, z)
        return f ~= nil and f.owner == farmId
    end,
    -- (here a farmland is just its field)
    getFarmlandIdAtWorldPosition = function(_, x, z)
        local f = fieldAt(x, z)
        return f ~= nil and f.id or 0
    end,
    getFarmlandAtWorldPosition = function(_, x, z)
        local f = fieldAt(x, z)
        return f ~= nil and { getField = function() return f end } or nil
    end }
    G.g_missionManager = { getIsMissionWorkAllowed = function(_, farmId, x, z)
        local f = fieldAt(x, z)
        return f ~= nil and f.contract == farmId
    end }
    G.FieldGroundType = { NONE = 0 }
    game.complete.FieldState = function(S)
        function S:update(x, z)
            local f = fieldAt(x, z)
            local cut = f and f.cutWithin and math.max(math.abs(x - f.x), math.abs(z - f.z)) < f.cutWithin
            self.isValid = true
            self.fruitTypeIndex = f and f.fruit and G.FruitType[f.fruit] or G.FruitType.UNKNOWN
            self.growthState = f and (cut and Farm.GROWTH.cut or f.growth) or 0
        end
    end
    G.BunkerSilo = { STATE_FILL = 0, STATE_CLOSED = 1, STATE_FERMENTED = 2, STATE_DRAIN = 3 }
    -- (of the engine: what lies on the ground, by the parallelogram's start corner; a field's mown grass lies all over it)
    G.DensityMapHeightUtil = { getFillLevelAtArea = function(fill, sx, sz)
        local f = fieldAt(sx, sz)
        local lying = f and f.lying and G.FillType[f.lying] == fill
        return lying and 1000 or 0, lying and 1 or 0, 1
    end }
    return self
end

function Farm:field(id, q)
    local G, half = self.G, (q.size or 100) / 2
    local f = { id = id, x = q.x, z = q.z, half = half, fruit = q.fruit, growth = Farm.GROWTH[q.growth or "ripe"] or q.growth,
                owner = q.owner or 1, contract = q.contract, cutWithin = q.cutWithin, lying = q.lying, nodes = {} }
    for i, corner in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        f.nodes[i] = G.createTransformGroup("corner")
        G.setTranslation(f.nodes[i], q.x + corner[1] * half, 0, q.z + corner[2] * half)
    end
    function f:getId() return self.id end
    function f:getCenterOfFieldWorldPosition() return self.x, self.z end
    function f:getAreaHa() return (2 * self.half) ^ 2 / 10000 end
    function f:getPolygonPoints() return self.nodes end
    self.fields[#self.fields + 1] = f
    return f
end

function Farm:noField(x0, x1, z0, z1) self.without[#self.without + 1] = { x0, x1, z0, z1 } end

local function placeable(self, id, name, q)
    local node = self.G.createTransformGroup(name)
    self.G.setTranslation(node, q.x, 0, q.z)
    return { rootNode = node, ownerFarmId = q.owner or 1, getUniqueId = function() return id end, getName = function() return name end }
end

function Farm:silo(id, name, q)
    local fills = {}
    for fill in q.fills:gmatch("%S+") do fills[assert(self.G.FillType[fill], fill)] = true end
    local station = { owningPlaceable = placeable(self, id, name, q), ownerFarmId = q.owner or 1, supportedFillTypes = fills }
    self.stations[station] = station
    return station
end

function Farm:bunker(id, name, q)
    local p = placeable(self, id, name, q)
    local fills = self.G.FillType
    local w, l = q.width or 11.5, q.length or 58
    -- (BunkerSilo.lua:88-113: the corners' world positions)
    local inner = { sx = q.x + w / 2, sz = q.z, wx = q.x - w / 2, wz = q.z, hx = q.x + w / 2, hz = q.z + l }
    p.spec_bunkerSilo = { bunkerSilo = { state = q.full and 1 or 0, acceptedFillTypes = { [fills.CHAFF] = true, [fills.GRASS_WINDROW] = true },
                                         bunkerSiloArea = { inner = inner } } }
    if q.closed then
        local wall = { id = id, node = self.G.createTransformGroup(name .. " wall"), x0 = q.x - w / 2 - 0.5, x1 = q.x + w / 2 + 0.5,
                       z = q.closed == "back" and q.z + l + 0.25 or q.z - 0.25,
                       group = 0x1024 }       -- (as the game's bunker silos' walls: BUILDING, AI_BLOCKING, CAMERA_BLOCKING)
        self.nodeObjects[wall.node] = p
        self.walls[#self.walls + 1] = wall
    end
    self.bunkers[#self.bunkers + 1] = p
    return p
end

--- what the type of a vehicle can do: { [specialization] = true }, with that of its parents
function Farm:specializations(name)
    if not self.types then
        self.types = {}
        for _, t in ipairs(each(parse(self.folder .. "/sdk/xmlDoku/vehicleTypes.xml"), "type")) do self.types[t.attrs.name] = t end
    end
    local out = {}
    while name do
        local t = self.types[name]
        if not t then break end
        for _, s in ipairs(each(t, "specialization")) do out[s.attrs.name] = true end
        name = t.attrs.parent
    end
    return out
end

function Farm:abilities(vehicle, path)
    local document = parse(path)
    local can = self:specializations(document.attrs.type)
    local function plain(name, spec) if can[name] then rawset(vehicle, "spec_" .. name, spec or {}) end end
    plain("trailer")
    plain("pipe")
    plain("enterable")
    plain("mower")
    plain("windrower")
    if can.combine then
        local combine = each(document, "combine")[1]
        local index = tonumber(combine and combine.attrs.fillUnitIndex or 1)
        -- (Combine:onPostLoad)
        plain("combine", { fillUnitIndex = index, isBufferCombine = vehicle.spec_fillUnit.fillUnits[index].capacity == math.huge })
    end
    local names = each(document, "name")
    rawset(vehicle, "getName", function() return names[1].text end)
end

function Farm:vehicle(id, vehicle, owner)
    rawset(vehicle, "spec_enterable", rawget(vehicle, "spec_enterable") or {})
    rawset(vehicle, "uniqueId", id)
    rawset(vehicle, "getUniqueId", function() return id end)
    rawset(vehicle, "getOwnerFarmId", function() return owner or 1 end)
    -- (Vehicle.load lists every vehicle it loads already)
    local listed = false
    for _, v in ipairs(self.vehicles) do listed = listed or v == vehicle end
    if not listed then self.vehicles[#self.vehicles + 1] = vehicle end
    return vehicle
end

function Farm:place(vehicle, x, z, yaw) Scene.place(vehicle.rootNode, x, z, yaw or 0, vehicle.components) end

return Farm
