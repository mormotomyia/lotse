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
    self.orderName:setText(say(shown.order))
    self.orderWith:setText(table.concat(shown.with, ", "))
    self.withLabel:setVisible(#shown.with > 0)

    local silo = shown.silo
    self.siloLabel:setVisible(silo ~= nil)
    self.siloOption:setVisible(silo ~= nil)
    if silo ~= nil then
        local names = {}
        for n, name in ipairs(silo.names) do names[n] = say(name) end
        self.siloOption:setTexts(names)
        self.siloOption:setState(silo.chosen)
        self.siloOption:setDisabled(silo.fixed)
    end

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

function LotseOrderWindow:press(button)
    Lotse.Office.look()
    local what, id = Lotse.Office.desk:press(button)
    if what == "rename" then
        Lotse.Office.rename(id, self.refresh, self)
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

function LotseOrderWindow:onClickSilo(state)
    Lotse.Office.desk:chooseSilo(state)
    self:refresh()
end
