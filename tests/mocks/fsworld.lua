--- A small fake FS25 game world for the frame-breakdown tests.
---
--- It has what PerfProbe hooks into and what it counts:
---   * the mission, whose update/draw run once per frame (like the game's main loop), with its own Lua work,
---     the updateables (vehicles, placeables) and the mod event listeners (g_modEventListeners);
---   * vehicles and placeables whose specializations are dispatched by SpecializationUtil.raiseEvent,
---     written like the game's own function (dataS/scripts/specialization/SpecializationUtil.lua);
---   * mod environments (_G[modName]) holding the mods' globals: listeners and specialization classes;
---   * vehicles, AI jobs, bales, logs, animals, camera and Lua memory for the stutter context.
--- Work is simulated by advancing Engine time; nothing else happens.
local Engine = require("engine")

local World = {}

--- like the game's Class(): instances find their methods through the metatable and know isa()
local function newClass(parent)
    local cls = {}
    if parent ~= nil then
        setmetatable(cls, { __index = parent })
    end
    local mt = { __index = cls }
    function cls:isa(other)
        local mtSelf = getmetatable(self)
        local c = mtSelf and mtSelf.__index
        while c ~= nil do
            if c == other then
                return true
            end
            local m = getmetatable(c)
            c = m and m.__index
        end
        return false
    end
    return cls, mt
end
World.newClass = newClass

local function work(ms)
    if ms ~= nil and ms > 0 and not World.idle then
        Engine.advance(ms)
    end
end

function World.reset()
    Engine.reset()
    World.mods = {}
    World.nodes = {}
    World.sleeping = {}
    World.nextNode = 100
    World.terrainHeight = 0
    World.idle = false
    Engine.luaMemKB = 300 * 1024   -- fixed, so memory deltas are deterministic

    -- the game's dispatcher, same control flow as SpecializationUtil.raiseEvent in FS25
    _G.SpecializationUtil = {}
    function SpecializationUtil.raiseEvent(object, eventName, ...)
        if object.eventListeners[eventName] == nil then
            printError(string.format("Error: Event %q is not registered for type %q!", eventName, "<unknown>"))
            printCallstack()
            return
        end
        for _, spec in ipairs(object.eventListeners[eventName]) do
            spec[eventName](object, ...)
        end
    end

    local Object = newClass()
    _G.Object = Object
    local Vehicle, vehicleMt = newClass(Object)
    _G.Vehicle = Vehicle
    World.vehicleMt = vehicleMt
    function Vehicle:update(dt)
        work(self.gameMs and self.gameMs.update)
        SpecializationUtil.raiseEvent(self, "onPreUpdate", dt)
        SpecializationUtil.raiseEvent(self, "onUpdate", dt)
        SpecializationUtil.raiseEvent(self, "onPostUpdate", dt)
        return "vehicle-updated", dt
    end
    function Vehicle:updateTick(dt)
        work(self.gameMs and self.gameMs.updateTick)
        SpecializationUtil.raiseEvent(self, "onUpdateTick", dt)
    end
    function Vehicle:updateEnd(dt)
        SpecializationUtil.raiseEvent(self, "onUpdateEnd", dt)
    end
    function Vehicle:draw()
        SpecializationUtil.raiseEvent(self, "onDraw")
    end
    function Vehicle:getName()
        return self.name
    end

    local Placeable, placeableMt = newClass(Object)
    _G.Placeable = Placeable
    World.placeableMt = placeableMt
    function Placeable:update(dt)
        work(self.gameMs and self.gameMs.update)
        SpecializationUtil.raiseEvent(self, "onUpdate", dt)
    end
    function Placeable:updateTick(dt)
        SpecializationUtil.raiseEvent(self, "onUpdateTick", dt)
    end
    function Placeable:draw()
        SpecializationUtil.raiseEvent(self, "onDraw")
    end

    _G.Bale = newClass(Object)
    _G.ForestryLog = newClass(Object)

    -- a game system with its own per-frame update
    _G.WeatherSystem = newClass()
    function WeatherSystem:update(dt)
        work(self.ms)
    end

    local Mission = {}
    function Mission:update(dt)
        work(self.gameMs)
        if self.weather ~= nil then
            self.weather:update(dt)
        end
        for _, u in ipairs(self.updateables) do
            u:update(dt)
            u:updateTick(dt)
            if u.updateEnd ~= nil then
                u:updateEnd(dt)
            end
        end
        for _, l in ipairs(g_modEventListeners) do
            if l.update ~= nil then
                l:update(dt)
            end
        end
        return "mission-updated"
    end
    function Mission:draw()
        for _, u in ipairs(self.updateables) do
            u:draw()
        end
        for _, l in ipairs(g_modEventListeners) do
            if l.draw ~= nil then
                l:draw()
            end
        end
    end
    World.Mission = Mission

    local camera = World.newNode(0, 2, 0)
    World.camera = camera
    _G.g_cameraManager = {
        getActiveCamera = function()
            return World.camera
        end,
    }
    _G.getWorldTranslation = function(node)
        local p = World.nodes[node]
        return p[1], p[2], p[3]
    end
    _G.getTerrainHeightAtWorldPos = function(terrain, x, y, z)
        return World.terrainHeight
    end
    _G.getIsSleeping = function(node)
        return World.sleeping[node] == true
    end

    _G.g_currentMission = setmetatable({
        paused = false,
        gameMs = 0,
        updateables = {},
        terrainRootNode = 1,
        vehicleSystem = { vehicles = {} },
        aiSystem = { activeJobs = {} },
        itemSystem = { items = {}, itemsToSave = {} },
        placeableSystem = { placeables = {} },
        environment = { dayTime = 14.5 * 3600000 },
    }, { __index = Mission })
    World.mission = g_currentMission
end

function World.newNode(x, y, z)
    World.nextNode = World.nextNode + 1
    World.nodes[World.nextNode] = { x, y, z }
    return World.nextNode
end

--- a mod environment like the game gives every mod: _G[modName]
function World.addMod(modName)
    local env = _G[modName] or {}
    _G[modName] = env
    World.mods[modName] = env
    return env
end

--- a mod event listener: update(dt) works `ms` (or fails when .fail is set)
function World.addModListener(modName, globalName, ms)
    local env = World.addMod(modName)
    local l = { ms = ms or 0, drawMs = 0 }
    function l:update(dt)
        work(self.ms)
        if self.fail then
            error("mod failure in " .. globalName)
        end
        return "listener-updated", dt
    end
    function l:draw()
        work(self.drawMs)
    end
    env[globalName] = l
    addModEventListener(l)
    return l
end

--- a specialization class. modName nil: game code. events: { onUpdate = ms, ... }
--- With prefixClassName the class is not stored in the mod environment but named "<mod>.<name>".
function World.newSpec(modName, name, events, prefixClassName)
    local spec = { className = name }
    for eventName, ms in pairs(events) do
        spec[eventName] = function(object, ...)
            work(ms)
            spec.lastArgs = { ... }
        end
    end
    if modName ~= nil then
        if prefixClassName then
            spec.className = modName .. "." .. name
            World.addMod(modName)
        else
            World.addMod(modName)[name] = spec
        end
    end
    return spec
end

local FRAME_EVENTS = { "onPreUpdate", "onUpdate", "onPostUpdate", "onUpdateTick", "onUpdateEnd", "onDraw" }

--- a vehicle: specs is a list of spec classes (in dispatch order); every spec listens to the events it has
function World.addVehicle(o)
    local root = World.newNode(o.x or 0, 0, o.z or 0)
    local v = setmetatable({ name = o.name, customEnvironment = o.mod, typeName = o.typeName or "vehicle",
                             rootNode = root, gameMs = o.gameMs or {}, eventListeners = {} }, World.vehicleMt)
    for _, e in ipairs(FRAME_EVENTS) do
        v.eventListeners[e] = {}
    end
    for _, spec in ipairs(o.specs or {}) do
        for _, e in ipairs(FRAME_EVENTS) do
            if spec[e] ~= nil then
                table.insert(v.eventListeners[e], spec)
            end
        end
    end
    World.sleeping[root] = o.sleeping == true
    table.insert(g_currentMission.vehicleSystem.vehicles, v)
    if not o.notUpdated then
        table.insert(g_currentMission.updateables, v)
    end
    return v
end

function World.addPlaceable(o)
    local p = setmetatable({ customEnvironment = o.mod, gameMs = o.gameMs or {}, eventListeners = { onUpdate = {},
                                                                                                  onUpdateTick = {}, onDraw = {} } },
            World.placeableMt)
    for _, spec in ipairs(o.specs or {}) do
        for e, _ in pairs(p.eventListeners) do
            if spec[e] ~= nil then
                table.insert(p.eventListeners[e], spec)
            end
        end
    end
    if o.animals ~= nil then
        local n = o.animals
        function p:getNumOfAnimals()
            return n
        end
    end
    table.insert(g_currentMission.placeableSystem.placeables, p)
    if o.updated then
        table.insert(g_currentMission.updateables, p)
    end
    return p
end

--- items as the game keeps them; every item is listed twice (two lists) to check de-duplication
function World.addItems(class, n)
    for _ = 1, n do
        local item = setmetatable({}, { __index = class })
        g_currentMission.itemSystem.items[item] = item
        g_currentMission.itemSystem.itemsToSave[item] = { item = item }
    end
end

function World.setLuaMemMB(mb)
    Engine.luaMemKB = mb * 1024
end

--- one frame of `ms`: the mission's update and draw run (they may advance the clock), the engine takes the rest.
--- Lua errors are caught like the game does (printed, next frame runs). Returns ok, err of update.
function World.frame(ms, during)
    local start = Engine.now
    local mission = g_currentMission
    local ok, err = pcall(mission.update, mission, ms)
    if during ~= nil then
        during()   -- inside the frame, after the mission's update
    end
    pcall(mission.draw, mission)
    assert(Engine.now - start <= ms + 1e-9, string.format("work (%.2f ms) took longer than the frame (%.2f ms)",
            Engine.now - start, ms))
    Engine.now = start + ms
    return ok, err
end

return World
