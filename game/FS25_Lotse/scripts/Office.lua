--[[
FS25_Lotse - Office
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Brings the game and order.Desk together: reads the world for it, opens the windows with the key, keeps order and names
with the savegame, lets its time pass. drive-lab/tests/test_game_windows.lua.

  Office.desk                the one desk (order.Desk)
  Office.look()              reads the player's rigs, fields and silos for it
  Office.say(text)           a text of the desk in the player's language
  Office.open()              the key: the window of the rig the player sits in, on foot the list
  Office.rename(id, done, target)     asks for a name; then done(target)
  Office.askStop(window)     asks whether the running order shall end, ends it on yes; then window:refresh()
]]

local Office = {}
Lotse.Office = Office

local LONGEST_NAME = 30

local function words(key) return g_i18n:getText("lotse_" .. key) end

function Office.say(text) return Lotse.require("order.Desk").say(words, text) end

local function kinds()
    local unloader = words("kindUnloader")
    return { chopper = words("kindChopper"), combine = words("kindCombine"), loaderWagon = unloader, tipper = unloader,
             hopper = unloader, augerWagon = words("kindAugerWagon"), mower = words("kindMower"), rake = words("kindRake") }
end

--- the vehicle the player drives; nil on foot
local function seat()
    local vehicle = g_localPlayer ~= nil and g_localPlayer:getCurrentVehicle() or nil
    return vehicle ~= nil and vehicle.rootVehicle or nil
end

function Office.look()
    local farmId, vehicle = g_localPlayer.farmId, seat()
    Lotse.FieldReader.look(farmId)
    Office.desk:look({ rigs = Lotse.Rigs.all(farmId), sitsIn = vehicle ~= nil and vehicle:getUniqueId() or nil,
                       fields = Lotse.Places.fields(), fieldsUnknown = Lotse.FieldReader.fields() == nil, silos = Lotse.Places.silos(farmId),
                       perLiter = Lotse.Rigs.perLiter() })
end

--- the colours of a rig's power by its level (the game's presets colorGreen, colorOrange, colorRed)
local LEVELS = { good = { 0.3763, 0.6038, 0.0782, 1 }, tight = { 0.8, 0.4, 0, 1 }, weak = { 0.8069, 0.0097, 0.0097, 1 } }

--- a bar of the windows: as long as share (0..1) of what is behind it, in the colour of level; share nil: none at all
function Office.bar(bar, back, share, level)
    back:setVisible(share ~= nil)
    bar:setVisible(share ~= nil and share > 0)
    if share == nil then return end
    bar:setSize(back.size[1] * math.min(1, math.max(0, share)), nil)
    local colour = LEVELS[level]
    if colour ~= nil then bar:setImageColor(GuiOverlay.STATE_NORMAL, unpack(colour)) end
end

function Office.open()
    if Office.desk == nil or g_gui:getIsGuiVisible() then return end
    g_gui:showDialog(seat() ~= nil and LotseOrderWindow.NAME or LotseRigList.NAME)
end

function Office.rename(id, done, target)
    local name = Office.desk:nameOf(id)
    TextInputDialog.show(function(_, text, ok)
        if ok then Office.desk:rename(id, text) end
        done(target)
    end, Office, name, words("renamePrompt"), words("renamePrompt"), LONGEST_NAME, g_i18n:getText("button_ok"))
end

--- (the key for it lies next to those for pause and for putting a rig in: asked once)
function Office.askStop(window)
    YesNoDialog.show(function(_, yes)
        if yes then Office.desk:stop() end
        window:refresh()
    end, window, Office.say({ "askStop" }), Office.say({ "windowTitle" }))
end

---------------------------------------------------------------------------------------------------------------------
-- with the map
---------------------------------------------------------------------------------------------------------------------

local function windows(folder)
    g_gui:loadProfiles(folder .. "gui/guiProfiles.xml")
    g_gui:loadGui(folder .. "gui/orderWindow.xml", LotseOrderWindow.NAME, LotseOrderWindow.new())
    g_gui:loadGui(folder .. "gui/rigList.xml", LotseRigList.NAME, LotseRigList.new())
    g_gui:loadGui(folder .. "gui/fieldPicker.xml", LotseFieldPicker.NAME, LotseFieldPicker.new())
end

--- folder: the mod's
function Office.load(folder)
    local savegame = g_currentMission.missionInfo.savegameDirectory
    local saved = savegame ~= nil and Lotse.Savegame.load(savegame) or nil
    Office.desk = Lotse.require("order.Desk").new({ words = kinds(), crews = Lotse.crews, saved = saved })
    Lotse.FieldTargets.load(saved ~= nil and saved.targets or nil)
    Office.seen = false
    windows(folder)
end

function Office.delete()
    Office.desk = nil
    Lotse.FieldReader.forget()
end

function Office.save(missionInfo)
    if Office.desk ~= nil and missionInfo.isValid then
        local saved = Office.desk:saved()
        saved.targets = Lotse.FieldTargets.made()
        Lotse.Savegame.save(missionInfo.savegameDirectory, saved)
    end
end

--- every frame. The first time all vehicles and places of the savegame are there, and the fields are known: what was at work goes on
function Office.update(dt)
    if Office.desk == nil or g_localPlayer == nil then return end
    if not Office.seen then Lotse.FieldReader.look(g_localPlayer.farmId) end
    local anew = Lotse.FieldReader.update(dt / 1000)
    if Lotse.FieldReader.fields() == nil then return end
    if anew or not Office.seen then
        Office.look()
        Lotse.FieldTargets.look()
    end
    Lotse.FieldTargets.update(dt / 1000)
    if not Office.seen then
        Office.seen = true
        Office.desk:resume()
    end
    for _, message in ipairs(Office.desk:update(dt / 1000)) do
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK, Office.say(message))
    end
end

--- the key, in a vehicle and on foot: the game registers these anew whenever the player changes between the two
local function registerKey(component)
    local _, id = g_inputBinding:registerActionEvent(InputAction.LOTSE_OPEN, component, function() Office.open() end, false, true, false, true)
    g_inputBinding:setActionEventTextVisibility(id, false)
end

PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.appendedFunction(PlayerInputComponent.registerGlobalPlayerActionEvents, registerKey)
FSCareerMissionInfo.saveToXMLFile = Utils.prependedFunction(FSCareerMissionInfo.saveToXMLFile, Office.save)
