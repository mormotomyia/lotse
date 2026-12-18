-- Checks FrameBreakdown against the game's own Lua (sdk/debugger/gameSource.zip, unpacked by tools/test.ps1 to
-- build/gamesource; GAME_SOURCE points there). What PerfProbe relies on must be true in the installed game:
--   * the real SpecializationUtil.raiseEvent is replaced, and the replacement calls the specializations exactly
--     like the real one (same order, same arguments; the game's error for an unknown event stays);
--   * every event PerfProbe measures is raised by the game, and every per-frame event of Vehicle and Placeable
--     is measured;
--   * the classes, functions and fields PerfProbe hooks or counts exist.
local lu = require("luaunit")
local Engine = require("engine")
local World = require("fsworld")

local SOURCE = (os.getenv("GAME_SOURCE") or (ROOT .. "/build/gamesource")) .. "/dataS/scripts/"

local function read(rel)
    local f = io.open(SOURCE .. rel, "rb")
    assert(f ~= nil, "game source missing: " .. SOURCE .. rel .. " (run tools/test.ps1, it unpacks gameSource.zip)")
    local t = f:read("*a")
    f:close()
    return t
end

--- the text of `function <name>(` up to the next top-level `end`
local function functionBody(text, name)
    local start = text:find("\nfunction " .. name:gsub("[%.:]", "%%%0") .. "%(")
    assert(start ~= nil, "function not in game source: " .. name)
    local stop = text:find("\nend", start + 1, true)
    return text:sub(start, stop)
end

local function eventsRaised(body)
    local set = {}
    for e in body:gmatch('raiseEvent%(self, "([%w_]+)"') do
        set[e] = true
    end
    return set
end

local function loadBreakdown()
    PerfBreakdown, PerfProbe = nil, nil
    dofile(ROOT .. "/probe/FS25_PerfProbe/FrameBreakdown.lua")
    return PerfBreakdown
end

TestBreakdownGameCode = {}

function TestBreakdownGameCode:setUp()
    World.reset()
end

function TestBreakdownGameCode:tearDown()
    if PerfBreakdown ~= nil and PerfBreakdown.installed then
        PerfBreakdown.uninstall()
    end
    Engine.restore()
end

function TestBreakdownGameCode:testReplacementCallsSpecializationsLikeTheGame()
    -- the game's own SpecializationUtil instead of the fake one
    SpecializationUtil = nil
    local chunk = assert(loadstring(read("specialization/SpecializationUtil.lua")))
    chunk()
    local real = SpecializationUtil.raiseEvent

    local calls = {}
    local function spec(name, owner)
        local s = { className = name }
        s.onUpdate = function(object, ...)
            table.insert(calls, { name, object.id, ... })
        end
        if owner then
            World.addMod(owner)[name] = s
        end
        return s
    end
    local list = { spec("Drivable"), spec("ADSpec", "FS25_AutoDrive"), spec("Motorized"), spec("CPSpec", "FS25_Courseplay") }
    local object = { id = 7, eventListeners = { onUpdate = list } }

    real(object, "onUpdate", 16, true, false, nil)
    local expected = calls
    calls = {}
    local B = loadBreakdown()
    B.install()
    lu.assertNotIs(SpecializationUtil.raiseEvent, real)
    SpecializationUtil.raiseEvent(object, "onUpdate", 16, true, false, nil)
    lu.assertEquals(calls, expected)
    lu.assertEquals(#calls, 4)

    -- an event the object does not know: the game's own error message
    Engine.output = {}
    SpecializationUtil.raiseEvent(object, "onDraw")
    lu.assertStrContains(table.concat(Engine.output, "\n"), 'Event "onDraw" is not registered')

    B.uninstall()
    lu.assertIs(SpecializationUtil.raiseEvent, real)
end

function TestBreakdownGameCode:testTheGamesLoopIsTheOneTheReplacementRepeats()
    local body = functionBody(read("specialization/SpecializationUtil.lua"), "SpecializationUtil.raiseEvent")
    lu.assertStrContains(body, "if object.eventListeners[eventName] == nil then")
    lu.assertStrContains(body, "for _, spec in ipairs(object.eventListeners[eventName]) do")
    lu.assertStrContains(body, "spec[eventName](object, ...)")
end

function TestBreakdownGameCode:testEveryMeasuredEventIsRaisedByTheGame()
    local B = loadBreakdown()
    local all = read("vehicles/Vehicle.lua") .. read("placeables/Placeable.lua")
    for _, e in ipairs(B.FRAME_EVENTS) do
        lu.assertNotNil(all:find('raiseEvent(self, "' .. e .. '"', 1, true), "the game never raises " .. e)
    end
end

function TestBreakdownGameCode:testEveryPerFrameEventOfVehiclesAndPlaceablesIsMeasured()
    local B = loadBreakdown()
    local measured = {}
    for _, e in ipairs(B.FRAME_EVENTS) do
        measured[e] = true
    end
    local vehicle = read("vehicles/Vehicle.lua")
    local placeable = read("placeables/Placeable.lua")
    local sources = {}
    for _, fn in ipairs(B.VEHICLE_FUNCTIONS) do
        table.insert(sources, functionBody(vehicle, "Vehicle:" .. fn))
    end
    for _, fn in ipairs(B.PLACEABLE_FUNCTIONS) do
        table.insert(sources, functionBody(placeable, "Placeable:" .. fn))
    end
    for _, body in ipairs(sources) do
        for e in pairs(eventsRaised(body)) do
            lu.assertTrue(measured[e] == true, "per-frame event not measured: " .. e)
        end
    end
end

function TestBreakdownGameCode:testWhatPerfProbeCountsExistsInTheGame()
    lu.assertStrContains(read("objects/Bale.lua"), "\nBale = {}")
    lu.assertStrContains(read("objects/Bale.lua"), "g_currentMission.itemSystem:addItem(self)")
    lu.assertStrContains(read("objects/ForestryLog.lua"), "g_currentMission.itemSystem:addItem(self)")
    lu.assertStrContains(read("vehicles/Vehicle.lua"), "self.customEnvironment, self.baseDirectory = ")
    lu.assertStrContains(read("vehicles/Vehicle.lua"), "function Vehicle:getName()")
    lu.assertStrContains(read("vehicles/Vehicle.lua"), "getIsSleeping(self.rootNode)")
    lu.assertStrContains(read("vehicles/VehicleSystem.lua"), "self.vehicles = {}")
    lu.assertStrContains(read("ai/AISystem.lua"), "self.activeJobs = {}")
    lu.assertStrContains(read("placeables/PlaceableSystem.lua"), "self.placeables = {}")
    lu.assertStrContains(read("animals/husbandry/placeables/PlaceableHusbandryAnimals.lua"),
            "function PlaceableHusbandryAnimals:getNumOfAnimals()")
    lu.assertStrContains(read("ai/AISystem.lua"), "getWorldTranslation(g_cameraManager:getActiveCamera())")
    lu.assertStrContains(read("missions/AbstractMission.lua"), "environment.dayTime")
end
