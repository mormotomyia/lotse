--[[
FS25_Lotse - OrderWindow
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The window of the rig the player sits in (gui/orderWindow.xml): shows what order.Desk's window() says and passes on what
is pressed. drive-lab/tests/test_game_windows.lua.
]]

LotseOrderWindow = {}
local LotseOrderWindow_mt = Class(LotseOrderWindow, DialogElement)

LotseOrderWindow.NAME = "LotseOrderWindow"
local REFRESH = 250             -- ms: how often it is brought up to date while it is open

--- the desk's button -> the window's button and the line after it
local BUTTONS = { first = "first", start = "start", replace = "replace", rename = "rename", rigs = "rigs" }

function LotseOrderWindow.new(target)
    local self = DialogElement.new(target, LotseOrderWindow_mt)
    self.sinceRefresh = 0
    return self
end

function LotseOrderWindow:onCreate() end

function LotseOrderWindow:onOpen()
    LotseOrderWindow:superClass().onOpen(self)
    Lotse.Office.look()
    self:refresh()
end

function LotseOrderWindow:update(dt)
    LotseOrderWindow:superClass().update(self, dt)
    self.sinceRefresh = self.sinceRefresh + dt
    if self.sinceRefresh >= REFRESH then self:refresh() end
end

function LotseOrderWindow:refresh()
    self.sinceRefresh = 0
    local say = Lotse.Office.say
    local shown = Lotse.Office.desk:window()
    self.rigName:setText(shown.rig.name or "")
    self.rigMachine:setText(shown.rig.machine or "")
    self.rigDoing:setText(shown.rig.doing ~= nil and say(shown.rig.doing) or "")
    -- how much it carries, its hp per tonne (features/rig_loads.feature): not for a vehicle of no use
    local load, power = shown.rig.load, shown.rig.power
    for _, element in ipairs({ self.loadLabel, self.rigLoad, self.powerLabel, self.rigPower }) do element:setVisible(load ~= nil) end
    self.rigLoad:setText(load ~= nil and say(load.text) or "")
    self.rigPower:setText(power ~= nil and say(power.text) or "")
    Lotse.Office.bar(self.loadBar, self.loadBarBack, load ~= nil and load.share or nil)
    Lotse.Office.bar(self.powerBar, self.powerBarBack, power ~= nil and power.share or nil, power ~= nil and power.level or nil)
    self.fieldName:setText(shown.field ~= nil and say(shown.field) or "-")
    local field = shown.buttons.field
    self.fieldButton:setVisible(field ~= nil)
    if field ~= nil then
        self.fieldButton:setText(say(field.text))
        self.fieldButton:setDisabled(not field.on)
    end
    self.orderWith:setText(table.concat(shown.with, ", "))
    self.withLabel:setVisible(#shown.with > 0)
    self:choice(self.workLabel, self.workOption, shown.work)
    self:choice(self.siloLabel, self.siloOption, shown.silo)

    local notes = {}
    for i, note in ipairs(shown.notes) do notes[i] = say(note) end
    self.notes:setText(table.concat(notes, "\n"))

    for name, id in pairs(BUTTONS) do
        local button = shown.buttons[name]
        self[id .. "Button"]:setVisible(button ~= nil)
        self[id .. "Line"]:setVisible(button ~= nil)
        if button ~= nil then
            self[id .. "Button"]:setText(say(button.text))
            self[id .. "Button"]:setDisabled(not button.on)
        end
    end
    self.buttonBox:invalidateLayout()
end

--- a choice of the desk's ({ names, chosen, fixed }, nil: none) in an option
function LotseOrderWindow:choice(label, option, shown)
    label:setVisible(shown ~= nil)
    option:setVisible(shown ~= nil)
    if shown == nil then return end
    local names = {}
    for n, name in ipairs(shown.names) do names[n] = Lotse.Office.say(name) end
    option:setTexts(names)
    option:setState(shown.chosen)
    option:setDisabled(shown.fixed)
end

function LotseOrderWindow:press(button)
    Lotse.Office.look()
    local what, id = Lotse.Office.desk:press(button)
    if what == "rename" then
        Lotse.Office.rename(id, self.refresh, self)
    elseif what == "chooseField" then
        -- (the map is square, the screen wider: nothing of this window shall stay beside it)
        g_gui:closeDialogByName(LotseOrderWindow.NAME)
        LotseFieldPicker.open(function() g_gui:showDialog(LotseOrderWindow.NAME) end)
        return
    elseif what == "rigs" then
        g_gui:showDialog(LotseRigList.NAME)
    elseif what == "askStop" then
        -- (the key for it lies next to those for pause and for putting a rig in: asked once)
        local say = Lotse.Office.say
        YesNoDialog.show(function(window, yes)
            if yes then Lotse.Office.desk:stop() end
            window:refresh()
        end, self, say({ "askStop" }), say({ "windowTitle" }))
    end
    self:refresh()
end

function LotseOrderWindow:onClickFirst() self:press("first") end
function LotseOrderWindow:onClickStart() self:press("start") end
function LotseOrderWindow:onClickReplace() self:press("replace") end
function LotseOrderWindow:onClickRename() self:press("rename") end
function LotseOrderWindow:onClickRigs() self:press("rigs") end
function LotseOrderWindow:onClickField() self:press("field") end

function LotseOrderWindow:onClickWork(state)
    Lotse.Office.desk:chooseWork(state)
    self:refresh()
end

function LotseOrderWindow:onClickSilo(state)
    Lotse.Office.desk:chooseSilo(state)
    self:refresh()
end
