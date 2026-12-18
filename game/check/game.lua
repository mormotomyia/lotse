--[[
Game - the game's own scripts (sdk/debugger/gameSource.zip of the installed game, unpacked) running outside the game,
as far as the mod touches them. Everything the mod calls is the game's code where the zip has it; what the engine does
itself and what the zip leaves out is rebuilt here (Game.REBUILT says what, from what the remaining code expects).

  Game.source()          -> folder of the unpacked scripts (it holds dataS/), or nil: LOTSE_GAMESOURCE, or
                            build/gamesource of the repository (tools/build-lotse.ps1 unpacks it)
  Game.folder()          -> the installed game's folder (its data/), or nil: LOTSE_GAME or Steam's usual place
  Game.new(source)       -> game
  game.G                 the game's globals (never this Lua's own); a game class loads when it is first named
  game.loadMod(name, files) -> the globals of a mod, loaded as its modDesc.xml says
  game.knows(name)       does the game's source define or use a global of this name
  game.vehicleHas(name)  do the game's vehicle scripts define such a function or field
  Game.OF_OTHER_MODS     the globals of other mods the mod looks for (each mod's are in a table of its name): nil here, as
                         in a game without that mod
  game.calls(receiver, method)   do they call receiver:method( anywhere ("g_currentMission.aiSystem", "startJob")
  game.defines(class, fn)        do they have a function class:fn or class.fn

Started from tools/gamecheck of fs25-root-crop-store.
]]

local Compat = require("compat")
local GiantsXml = require("giants_xml")
local Luau = require("luau")
local Scene = require("scene")

local Game = {}
Game.OF_OTHER_MODS = { FS25_AutoDrive = "AutoDrive" }

local HERE = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]") or "."):gsub("\\", "/")
local ROOT = HERE .. "/../.."

local function readable(path)
    local f = path and io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

function Game.read(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

function Game.source()
    for _, dir in ipairs({ os.getenv("LOTSE_GAMESOURCE") or "", ROOT .. "/build/gamesource" }) do
        if dir ~= "" and readable(dir .. "/dataS/scripts/ai/AISystem.lua") then return (dir:gsub("\\", "/")) end
    end
    return nil
end

function Game.folder()
    for _, dir in ipairs({ os.getenv("LOTSE_GAME") or "",
                           "C:/Program Files (x86)/Steam/steamapps/common/Farming Simulator 25" }) do
        if dir ~= "" and readable(dir .. "/data/vehicles/fendt/vario1000/vario1000.xml") then return (dir:gsub("\\", "/")) end
    end
    return nil
end

--- bodies the zip leaves out, and why these: what the mod relies on of them is assumed, not checked
Game.REBUILT = {
    ["Wheels.getAckermannSteeringAngles"] = "each wheel square to the circle's centre, at the radius given",
    ["Utils.getYRotationBetweenNodes"] = "the angle from the first node's direction to the second one's, > 0 to the left",
    ["AIJobVehicle.aiJobStarted"] = "keeps job, helper and farm; event onAIJobStarted",
    ["AIJobVehicle.aiJobFinished"] = "lets go of the job; event onAIJobFinished",
    ["AIJobVehicle.getAISteeringSpeed"] = "spec_aiJobVehicle.aiSteeringSpeed",
    ["AIJobVehicle.getJob"] = "spec_aiJobVehicle.job",
    ["VehicleMotor.TRANSMISSION_TYPE"] = "DEFAULT, POWERSHIFT: only named (VehicleMotor.new)",
    ["AnimCurve.new, addKeyframe, getFromKeyframes, getMaximum"] = "keyframes { value, time = t }; the interpolator of two "
        .. "keyframes and the weight of the first; the largest value and its time (VehicleMotor.new asks for them)",
    ["linearInterpolator1"] = "first[1] * alpha + second[1] * (1 - alpha): at alpha 1 the first keyframe (as VehicleMotor.new "
        .. "works out the peak power between two of them)",
}

local function strip(line)
    return line:match("^function ([%w_]+)[%.:]([%w_]+)%(.-%)%s*end%s*$")
end

--- the files of the scripts: { [name without ending] = path }, and what they say
local indexes = {}
local function indexOf(source)
    if indexes[source] then return indexes[source] end
    local index = { files = {}, names = {}, vehicle = {}, enums = {}, calls = {}, defined = {} }
    local pipe = io.popen('dir /s /b "' .. (source .. "/dataS/scripts"):gsub("/", "\\") .. '\\*.lua"')
    for line in pipe:lines() do
        line = line:gsub("%s+$", ""):gsub("\\", "/")
        local name = line:match("([%w_]+)%.lua$")
        index.files[name] = line
        local text = Game.read(line)
        for word in text:gmatch("[%a_][%w_]*") do index.names[word] = true end
        for receiver, method in text:gmatch("%f[%w_]([%a_][%w_%.]*):([%a_][%w_]*)%(") do index.calls[receiver .. ":" .. method] = true end
        for class, fn in text:gmatch("\nfunction ([%a_][%w_]*)[:%.]([%a_][%w_]*)%(") do index.defined[class .. "." .. fn] = true end
        for enum in text:gmatch("%f[%w_]([%u][%w_]*)%.[%u][%u%d_]+%f[^%w_]") do index.enums[enum] = true end
        if line:find("/vehicles/", 1, true) then
            for field in text:gmatch("self%.([%a_][%w_]*)") do index.vehicle[field] = true end
            for object, fn in text:gmatch("%f[%w_](%a+):([%a_][%w_]*)%(") do
                if object == "self" or object == "vehicle" then index.vehicle[fn] = true end
            end
            for fn in text:gmatch('registerFunction%(vehicleType,%s*"([%w_]+)"') do index.vehicle[fn] = true end
            for fn in text:gmatch("\nfunction Vehicle:([%w_]+)") do index.vehicle[fn] = true end
        end
    end
    pipe:close()
    indexes[source] = index
    return index
end

--- a script of the game. Some of their comments run on in a line without "--": such a line is left out
local function compiled(text, name)
    text = Compat.translate(text)
    local fn, why = loadstring(text, name)
    for _ = 1, 20 do
        local at = not fn and tonumber(why:match(":(%d+): "))
        if not at then break end
        local lines, n = {}, 0
        for line in (text:gsub("\r", "") .. "\n"):gmatch("([^\n]*)\n") do n = n + 1 lines[n] = line end
        if not (lines[at - 1] or ""):match("^%-%-") then break end
        lines[at] = "--" .. lines[at]
        text = table.concat(lines, "\n")
        fn, why = loadstring(text, name)
    end
    return fn, why
end

function Game.new(source)
    local index = indexOf(source)
    local game = { source = source, log = {}, events = {}, consoleCommands = {}, listeners = {}, sourced = {},
                   actions = {}, language = "en" }        -- the mod's actions (modDesc.xml); which of its texts
    local G = { _VERSION = _VERSION }
    game.G = G
    for _, name in ipairs({ "assert", "error", "getmetatable", "ipairs", "next", "pairs", "pcall", "rawequal", "rawget",
                            "rawset", "select", "setmetatable", "tonumber", "tostring", "type", "unpack", "xpcall" }) do
        G[name] = _G[name]
    end
    for _, lib in ipairs({ "math", "string", "table", "debug" }) do
        G[lib] = setmetatable({}, { __index = _G[lib] })
    end
    G.bit32 = { band = require("bit").band, bor = require("bit").bor, bnot = require("bit").bnot,
                lshift = require("bit").lshift, rshift = require("bit").rshift }

    local function note(level, fmt, ...)
        local ok, text = pcall(string.format, tostring(fmt), ...)
        game.log[#game.log + 1] = { level = level, text = ok and text or tostring(fmt) }
    end
    G.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        note("print", "%s", table.concat(parts, "\t"))
    end
    G.Logging = {}
    for _, level in ipairs({ "info", "warning", "error", "devInfo", "devWarning", "devError" }) do
        G.Logging[level] = function(...) note(level, ...) end
    end
    for _, level in ipairs({ "xmlInfo", "xmlWarning", "xmlError" }) do
        G.Logging[level] = function(_, ...) note(level:sub(4):lower(), ...) end
    end

    -- small helpers the game's Lua library has
    function G.math.clamp(v, lo, hi) return math.min(math.max(v, lo), hi) end
    function G.math.sign(v) return v > 0 and 1 or (v < 0 and -1 or 0) end
    function G.table.create() return {} end
    function G.table.clear(t) for k in pairs(t) do t[k] = nil end end
    function G.table.addElement(t, v)
        for _, x in ipairs(t) do if x == v then return false end end
        t[#t + 1] = v
        return true
    end
    function G.table.removeElement(t, v)
        for i, x in ipairs(t) do if x == v then table.remove(t, i) return true end end
        return false
    end

    function G.Class(members, base)
        members = members or {}
        if base ~= nil then setmetatable(members, { __index = base }) end
        function members.superClass() return base end
        function members.class() return members end
        function members.isa(_, class)
            local c = members
            while c ~= nil do
                if c == class then return true end
                c = c.superClass and rawget(c, "superClass") and c.superClass() or nil
            end
            return false
        end
        return { __index = members }
    end
    function G.InitStaticObjectClass(class, name) class.className = name end
    function G.InitObjectClass(class, name) class.className = name end
    function G.InitEventClass(class, name) class.className = name end
    G.ClassUtil = {
        getIsValidIndexName = function(name) return type(name) == "string" and name:match("^[%a_][%w_]*$") ~= nil end,
        getClassObjectByObject = function(object) return getmetatable(object).__index end,
    }
    G.Event = { new = function(mt) return setmetatable({}, mt) end }
    G.Platform = { isPC = true, isConsole = false, isMobile = false, gameplay = {} }

    -- enums come from the engine or are left out: every member is a value of its own
    local function enum(name)
        return setmetatable({}, { __index = function(t, member)
            if type(member) ~= "string" or not member:match("^[%u%d_]+$") then return nil end
            local value = name .. "." .. member
            rawset(t, member, value)
            return value
        end })
    end
    G.XMLValueType = setmetatable({}, { __index = function(_, name) return name end })
    G.SMOOTHING_SPEED_SCALE = 0.002       -- (WheelsUtil: how fast the accelerator follows; the value is not in the zip)
    -- (the engine's: each flag its bit of shared/collisionMaskFlags.xml of the installed game, "exported from script";
    -- the game's scripts add them up into masks, PlaceableHusbandryAnimals.lua:1109)
    G.CollisionFlag = {}
    for name, b in pairs({ DEFAULT = 0, STATIC_OBJECT = 1, CAMERA_BLOCKING = 2, GROUND_TIP_BLOCKING = 3, PLACEMENT_BLOCKING = 4,
                           AI_BLOCKING = 5, PRECIPITATION_BLOCKING = 6, TERRAIN = 8, TERRAIN_DELTA = 9,
                           TERRAIN_DISPLACEMENT = 10, TREE = 11, BUILDING = 12, ROAD = 13, AI_DRIVABLE = 14, VEHICLE = 16,
                           VEHICLE_FORK = 17, DYNAMIC_OBJECT = 18, TRAFFIC_VEHICLE = 19, PLAYER = 20, ANIMAL = 21,
                           ANIMAL_POSITIONING = 22, ANIMAL_NAV_MESH_BLOCKING = 23, TRAFFIC_VEHICLE_BLOCKING = 24,
                           INTERACTABLE_TARGET = 28, TRIGGER = 29, FILLABLE = 30, WATER = 31 }) do
        G.CollisionFlag[name] = 2 ^ b
    end
    setmetatable(G.CollisionFlag, { __index = function(_, name) error("no collision flag " .. tostring(name), 2) end })

    --- runs a file of the game (dataS/...) or of a mod, as the engine's source()
    local ofTheGame = {}        -- (its paths are written out in full, whatever `source` is)
    for _, path in pairs(index.files) do ofTheGame[path] = true end
    local function run(path, env)
        local text = Game.read(path)
        local ours = ofTheGame[path] or path:find(source, 1, true) == 1
        local fn = assert((ours and compiled or loadstring)(text, "@" .. path))
        setfenv(fn, env)()
        if ours then
            -- bodies left out ("function X:y() end"): none of them passes silently
            for line in text:gmatch("[^\n]+") do
                local class, name = strip(line)
                if class and type(env[class]) == "table" then
                    env[class][name] = function()
                        error("the game's source has no body for " .. class .. "." .. name .. ": rebuild it (game/check)", 2)
                    end
                end
            end
        end
    end
    game.run = run

    local loading = {}
    setmetatable(G, { __index = function(t, k)
        if type(k) ~= "string" or loading[k] then return nil end
        if index.files[k] then
            loading[k] = true
            run(index.files[k], G)
            game.sourced[k] = true
            if game.complete[k] then game.complete[k](t[k]) end
            if k:match("^AIMessage%u") and rawget(t[k], "getI18NText") == nil then
                -- (some of the messages come without their text)
                t[k].getI18NText = function() return "ai_message" .. k:match("^AIMessage(.*)$") end
            end
            return rawget(t, k)
        end
        if index.enums[k] then
            rawset(t, k, enum(k))
            return rawget(t, k)
        end
        return nil
    end })

    function game.knows(name) return index.names[name] == true end
    function game.vehicleHas(name) return index.vehicle[name] == true end
    function game.calls(receiver, method) return index.calls[receiver .. ":" .. method] == true end
    function game.defines(class, fn) return index.defined[class .. "." .. fn] == true end

    Scene.install(G)

    --- what the zip leaves out of a class, put in when the class is loaded
    local atan = math.atan
    game.complete = {
        Utils = function(Utils)
            function Utils.getNoNil(v, default) if v == nil then return default end return v end
            function Utils.getFilename(name, dir) return (dir or "") .. name, dir ~= nil end
            function Utils.appendedFunction(old, new) return function(...) old(...) new(...) end end
            function Utils.prependedFunction(old, new) return function(...) new(...) old(...) end end
            function Utils.getYRotationBetweenNodes(node1, node2)
                local dx, _, dz = G.localDirectionToLocal(node2, node1, 0, 0, 1)
                return math.atan2(dx, dz)
            end
        end,
        MathUtil = function(MathUtil)
            function MathUtil.lerp(a, b, t) return a + (b - a) * t end
            function MathUtil.vector2Length(x, y) return math.sqrt(x * x + y * y) end
        end,
        Vehicle = function(Vehicle) Vehicle.SPRING_SCALE = 10 end,
        VehicleMotor = function(VehicleMotor) VehicleMotor.TRANSMISSION_TYPE = { DEFAULT = 1, POWERSHIFT = 2 } end,
        AnimCurve = function(AnimCurve)
            local mt = { __index = AnimCurve }
            function AnimCurve.new(interpolator)
                return setmetatable({ keyframes = {}, interpolator = interpolator, maxTime = 0 }, mt)
            end
            function AnimCurve:addKeyframe(keyframe)
                self.keyframes[#self.keyframes + 1] = keyframe
                self.maxTime = math.max(self.maxTime, keyframe.time)
            end
            function AnimCurve:getFromKeyframes(first, second, _, _, alpha) return self.interpolator(first, second, alpha) end
            function AnimCurve:getMaximum()
                local most, at = -math.huge, 0
                for _, k in ipairs(self.keyframes) do if k[1] > most then most, at = k[1], k.time end end
                return most, at
            end
        end,
        WheelPhysics = function(WheelPhysics) WheelPhysics.COLLISION_MASK = 255 end,
        Wheels = function(Wheels)
            function Wheels.getAckermannSteeringAngles(node, centre, radius)
                local x, _, z = G.localToLocal(node, centre, 0, 0, 0)
                local lo, hi = -atan(z / (radius + x)), atan(z / (radius - x))
                local inverted = lo > hi
                if inverted then lo, hi = hi, lo end
                return lo, hi, inverted
            end
        end,
        AIJobVehicle = function(AIJobVehicle)
            function AIJobVehicle:aiJobStarted(job, helperIndex, farmId)
                local spec = self.spec_aiJobVehicle
                spec.job, spec.currentHelper, spec.startedFarmId = job, helperIndex, farmId
                G.g_currentMission.aiSystem:addJobVehicle(self)
                G.SpecializationUtil.raiseEvent(self, "onAIJobStarted", job)
            end
            function AIJobVehicle:aiJobFinished()
                local spec = self.spec_aiJobVehicle
                spec.lastJob, spec.job = spec.job, nil
                G.g_currentMission.aiSystem:removeJobVehicle(self)
                G.SpecializationUtil.raiseEvent(self, "onAIJobFinished", spec.lastJob)
            end
            function AIJobVehicle:getAISteeringSpeed() return self.spec_aiJobVehicle.aiSteeringSpeed end
            function AIJobVehicle:getJob() return self.spec_aiJobVehicle.job end
        end,
    }

    -- the mission: the game's own AI system and job types, the rest as far as they ask for it
    local texts = {}
    game.texts = texts
    G.g_i18n = { getText = function(_, key) return texts[key] or key end, convertText = function(_, t) return t end }
    G.g_messageCenter = { publish = function(_, what) game.events[#game.events + 1] = what end, subscribe = function() end,
                          unsubscribeAll = function() end, subscribeOneshot = function() end }
    G.g_server = { broadcastEvent = function() end }
    G.g_gameSettings = { getValue = function() return 1 end }
    G.MoneyType, G.g_terrainNode = enum("MoneyType"), G.createTransformGroup("terrain")
    G.g_farmManager = { getFarmById = function() return { getBalance = function() return 100000 end } end }
    G.EconomyManager = { getCostMultiplier = function() return 1 end }
    G.NetworkUtil = { getObjectId = function(object) return object end, getObject = function(id) return id end }
    G.SpecializationUtil = { raiseEvent = function(vehicle, event, ...) vehicle.raised(event, ...) end }
    -- (an engine function: the torque curve of a motor, AnimCurve above)
    function G.linearInterpolator1(first, second, alpha) return first[1] * alpha + second[1] * (1 - alpha) end
    function G.addConsoleCommand(name, _, fn, target) game.consoleCommands[name] = { fn = fn, target = target } end
    function G.removeConsoleCommand(name) game.consoleCommands[name] = nil end
    function G.addModEventListener(listener) game.listeners[#game.listeners + 1] = listener end
    G.FSBaseMission = enum("FSBaseMission")
    G.FSCareerMissionInfo = { saveToXMLFile = function() end }
    G.PlayerInputComponent = { registerGlobalPlayerActionEvents = function() end }
    G.g_currentMission = {
        isRunning = true, maxNumHirables = 10, money = 0, notes = {},
        getHasPlayerPermission = function() return true end,
        addMoney = function(self, amount) self.money = self.money + amount end,
        addIngameNotification = function(self, _, text) table.insert(self.notes, text) end,
    }
    G.g_localPlayer = { farmId = 1, getCurrentVehicle = function(self) return self.vehicle end }
    local mission = G.g_currentMission
    G.g_helperManager = G.HelperManager.new()
    G.g_helperManager:initDataStructures()
    G.g_helperManager:addHelper("ANNA", "Anna", nil, nil, "", true)
    G.AISystem.NEXT_JOB_ID = 1
    G.AIJob.START_SUCCESS = 0
    mission.aiSystem = setmetatable({ isServer = true, mission = mission, activeJobs = {}, jobsToRemove = {},
                                      activeJobVehicles = {}, activeAgents = {} }, { __index = G.AISystem })
    mission.aiJobTypeManager = G.AIJobTypeManager.new(true)
    mission.aiJobTypeManager:loadMapData()
    -- (the vehicles of the map: vehicle.lua's Vehicle.load puts each one in)
    mission.vehicleSystem = { vehicles = {} }

    --- loads a mod as the game does: its modDesc.xml, the files it names, in a table of globals of its own that falls
    --- through to the game's; files: { [path in the mod] = text }. Its Lua library is the game's (luau.lua); reading a
    --- global nothing in the game has is an error. -> its globals
    function game.loadMod(name, files)
        local dir = "mods/" .. name .. "/"
        local env = Luau.environment()
        env.print, env._G = G.print, env
        local asksFor = { coroutine = true, addModEventListener = true, g_currentModName = true }
        setmetatable(env, { __index = function(_, k)
            local v = G[k]
            if v == nil and not asksFor[k] and not game.knows(k) and not Game.OF_OTHER_MODS[k] then
                error("nothing in the game is called '" .. tostring(k) .. "'", 2)
            end
            return v
        end })
        env.g_currentModName, env.g_currentModDirectory = name, dir
        function env.source(path)
            local text = path:sub(1, #dir) == dir and files[path:sub(#dir + 1)]
            if not text then error("no file " .. path, 2) end
            Luau.run(text, path:sub(#dir + 1), env)
        end
        local desc = assert(GiantsXml.parse(assert(files["modDesc.xml"], "no modDesc.xml")).children[1])
        game.modDesc = desc
        for _, c in ipairs(desc.children) do
            if c.name == "l10n" then
                for _, t in ipairs(c.children) do
                    for _, words in ipairs(t.children) do
                        if words.name == game.language then texts[t.attrs.name] = words.text end
                    end
                end
            elseif c.name == "actions" then
                for _, a in ipairs(c.children) do game.actions[a.attrs.name] = true end
            end
        end
        for _, c in ipairs(desc.children) do
            if c.name == "extraSourceFiles" then
                for _, f in ipairs(c.children) do env.source(dir .. f.attrs.filename) end
            end
        end
        return env
    end
    return game
end

return Game
