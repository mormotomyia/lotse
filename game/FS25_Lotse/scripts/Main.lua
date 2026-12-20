--[[
FS25_Lotse - Main
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

  Lotse.drive(vehicle, sections, options) -> true, or false and why not
     a helper of the game takes the vehicle over and drives it along the sections: { { reverse, points = { {x, z} ... }
     } ... } as drive.Course takes them (world coordinates; where two sections meet it stops and changes direction).
     options: what drive.Driver takes (speed (m/s), ...) and roundCorners (m, drive.Course). Single player or host.
  Lotse.crews   the table of calls of the order window (work.Crews): an order's chopper and unloaders driven by helpers of the
     game (LotseCrewJob), each frame in Main:update.
The order and its windows: Office.lua. The way of the rig the player sits in, in the terrain and on the map: WayShow.lua. For trying a drive out the developer console (game.xml: <development><controls>) has
  lotseShow     what VehicleReader reads of the vehicle one sits in
  lotseDrive    drives that vehicle along an example: straight on, a bend to each side, then straight backwards
drive-lab/tests/test_game_code.lua.
]]

for _, file in ipairs(Lotse.moduleFiles) do
    source(Utils.getFilename(file, g_currentModDirectory))
end

local START_WITHIN = 5      -- m: the course has to begin where the vehicle stands

local WHY = {}
WHY[LotseCourseJob.START_ERROR_LIMIT_REACHED] = "as many helpers as the game allows are at work"
WHY[LotseCourseJob.START_ERROR_VEHICLE_DELETED] = "the vehicle is gone"
WHY[LotseCourseJob.START_ERROR_NO_PERMISSION] = "no permission to hire helpers"
WHY[LotseCourseJob.START_ERROR_VEHICLE_IN_USE] = "somebody else uses the vehicle"

function Lotse.drive(vehicle, sections, options)
    if g_server == nil then return false, "only whoever hosts the game can start a drive" end
    local reader, why = Lotse.VehicleReader.new(vehicle)
    if reader == nil then return false, why end
    if not vehicle:getCanStartAIVehicle() then return false, "the game lets no helper drive it now" end

    options = options or {}
    local course = Lotse.require("drive.Course").new(sections, { roundCorners = options.roundCorners })
    local first = course.sections[1]
    if first == nil or first.length <= 0 then return false, "the course is empty" end
    local from = first.reverse and reader.state.trailer or reader.state.pose
    local dx, dz = first.points[1].x - from.x, first.points[1].z - from.z
    if math.sqrt(dx * dx + dz * dz) > START_WITHIN then return false, "the course begins somewhere else" end

    local manager = g_currentMission.aiJobTypeManager
    local job = manager:createJob(manager:getJobTypeIndexByName(LotseCourseJob.NAME))
    job:setCourse(vehicle, course, options)
    local startable, state = job:getIsStartable(Lotse.Rigs.asker(vehicle))
    if not startable then return false, WHY[state] or "the game does not start it" end
    g_currentMission.aiSystem:startJob(job, vehicle:getOwnerFarmId())
    return true
end

--- an example from where it stands: 15 m straight on, a bend to each side, straight until the trailer follows
--- straight, 10 m back
function Lotse.example(reader)
    local pose, model = reader.state.pose, reader.model
    local behind = reader.hasTrailer and model.hitchOffset + model.drawbarLength or 0
    local radius = math.max(12, 1.5 * model.minTurningRadius, 1.5 * behind)
    local x, z, yaw = pose.x, pose.z, pose.yaw
    local points = { { x = x, z = z } }
    local function on(length, curvature)
        for _ = 1, math.ceil(length) do
            yaw = yaw + curvature
            x, z = x + math.sin(yaw - curvature / 2), z + math.cos(yaw - curvature / 2)
            points[#points + 1] = { x = x, z = z }
        end
    end
    on(15, 0)
    on(radius * math.pi / 3, 1 / radius)
    on(radius * math.pi / 3, -1 / radius)
    on(10 + 2 * behind, 0)
    local forwards = { reverse = false, points = points }
    local backwards = { reverse = true, points = {} }
    for m = 0, 10 do
        backwards.points[m + 1] = { x = x - math.sin(yaw) * (behind + m), z = z - math.cos(yaw) * (behind + m) }
    end
    return { forwards, backwards }
end

local Main = {}
local folder = g_currentModDirectory

function Main:loadMap()
    g_currentMission.aiJobTypeManager:registerJobType(LotseCourseJob.NAME, g_i18n:getText("lotse_jobTitle"), LotseCourseJob)
    g_currentMission.aiJobTypeManager:registerJobType(LotseCrewJob.NAME, g_i18n:getText("lotse_crewTitle"), LotseCrewJob)
    -- the crews (work.Crews), with what only the game can do for them (Crew)
    Lotse.crewGame = Lotse.Crew.new()
    Lotse.crews = Lotse.require("work.Crews").new(Lotse.crewGame)
    addConsoleCommand("lotseShow", "What FS25_Lotse reads of the vehicle you sit in", "show", self)
    addConsoleCommand("lotseDrive", "A helper drives the vehicle you sit in along an example course", "driveExample", self)
    Lotse.Office.load(folder)
    Lotse.WayShow.load()
end

--- each frame: the order windows; on the server the crews decide, their helpers (LotseCrewTask) drive
function Main:update(dt)
    Lotse.Office.update(dt)
    if g_server ~= nil and Lotse.crews ~= nil then Lotse.crews.update(dt / 1000) end
    Lotse.WayShow.update(dt)
end

--- each frame: the way of the rig the player sits in, in the terrain (WayShow)
function Main:draw()
    Lotse.WayShow.draw()
end

function Main:deleteMap()
    Lotse.Office.delete()
    Lotse.WayShow.delete()
    removeConsoleCommand("lotseShow")
    removeConsoleCommand("lotseDrive")
end

function Main:show()
    local vehicle = g_localPlayer ~= nil and g_localPlayer:getCurrentVehicle() or nil
    if vehicle == nil then return "Sit in a vehicle first" end
    local reader, why = Lotse.VehicleReader.new(vehicle)
    if reader == nil then return "Cannot drive it: " .. why end
    local function write(t, indent)
        local keys = {}
        for k in pairs(t) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do
            local v = t[k]
            if type(v) == "table" then
                print(indent .. tostring(k) .. ":")
                write(v, indent .. "  ")
            elseif type(v) == "number" then
                print(string.format("%s%s = %.3f", indent, tostring(k), v))
            else
                print(indent .. tostring(k) .. " = " .. tostring(v))
            end
        end
    end
    print("FS25_Lotse: " .. vehicle:getName())
    write(reader.model, "  ")
    return "Written to log.txt"
end

function Main:driveExample()
    local vehicle = g_localPlayer ~= nil and g_localPlayer:getCurrentVehicle() or nil
    if vehicle == nil then return "Sit in a vehicle first" end
    local reader, why = Lotse.VehicleReader.new(vehicle)
    if reader == nil then return "Cannot drive it: " .. why end
    local started
    started, why = Lotse.drive(vehicle, Lotse.example(reader))
    return started and "It drives" or "Not started: " .. why
end

Lotse.main = Main
addModEventListener(Main)
