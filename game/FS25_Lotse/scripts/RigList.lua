--[[
FS25_Lotse - RigList
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The list of all rigs, above them the order (gui/rigList.xml): shows what order.Desk's list() says, starts and ends the order,
takes the player into a rig, gives it another name. drive-lab/tests/test_game_windows.lua.
]]

LotseRigList = {}
local LotseRigList_mt = Class(LotseRigList, DialogElement)

LotseRigList.NAME = "LotseRigList"
local REFRESH = 1000            -- ms

function LotseRigList.new(target)
    local self = DialogElement.new(target, LotseRigList_mt)
    self.rows = {}
    self.sinceRefresh = 0
    return self
end

function LotseRigList:onCreate() end

function LotseRigList:onOpen()
    LotseRigList:superClass().onOpen(self)
    Lotse.Office.look()
    self.rigList:setDataSource(self)
    self:refresh()
end

function LotseRigList:update(dt)
    LotseRigList:superClass().update(self, dt)
    self.sinceRefresh = self.sinceRefresh + dt
    if self.sinceRefresh >= REFRESH then self:refresh() end
end

function LotseRigList:refresh()
    self.sinceRefresh = 0
    local list = Lotse.Office.desk:list()
    self.rows = list.rows
    self.emptyText:setVisible(#self.rows == 0)
    -- what all unloaders of the order take together; nothing without an order
    self.sumText:setVisible(list.sum ~= nil)
    self.sumText:setText(list.sum ~= nil and Lotse.Office.say(list.sum) or "")
    self:showOrder(list.order)
    self.rigList:reloadData()
    self:showSelected()
end

--- the order above the rigs, and its button
function LotseRigList:showOrder(order)
    local say = Lotse.Office.say
    self.orderTitle:setText(say(order.title))
    self.orderState:setText(order.state ~= nil and say(order.state) or "")
    self.withLabel:setVisible(#order.with > 0)
    self.orderWith:setText(table.concat(order.with, ", "))
    self.siloLabel:setVisible(order.silo ~= nil)
    self.orderSilo:setText(order.silo ~= nil and say(order.silo) or "")
    local notes = {}
    for i, note in ipairs(order.notes) do notes[i] = say(note) end
    self.notes:setText(table.concat(notes, "\n"))
    local start = order.buttons.start
    self.startButton:setVisible(start ~= nil)
    self.startLine:setVisible(start ~= nil)
    if start ~= nil then
        self.startButton:setText(say(start.text))
        self.startButton:setDisabled(not start.on)
    end
    self.buttonBox:invalidateLayout()
end

--- the buttons below are for the selected row
function LotseRigList:showSelected()
    local row = self:chosenRow()
    self.enterButton:setDisabled(row == nil or row.here)
    self.renameButton:setDisabled(row == nil)
end

function LotseRigList:chosenRow() return self.rows[self.rigList:getSelectedIndexInSection()] end

---------------------------------------------------------------------------------------------------------------------
-- what the game's list asks for
---------------------------------------------------------------------------------------------------------------------

function LotseRigList:getNumberOfItemsInSection(list, section) return #self.rows end

function LotseRigList:populateCellForItemInSection(list, section, index, cell)
    local row, say = self.rows[index], Lotse.Office.say
    cell:getAttribute("name"):setText(row.name)
    cell:getAttribute("machine"):setText(row.machine)
    cell:getAttribute("order"):setText(row.order ~= nil and say(row.order) or "")
    cell:getAttribute("doing"):setText(say(row.doing))
    cell:getAttribute("load"):setText(row.load ~= nil and say(row.load) or "")
    cell:getAttribute("power"):setText(row.power ~= nil and say(row.power.text) or "")
    Lotse.Office.bar(cell:getAttribute("powerBar"), cell:getAttribute("powerBarBack"), row.power ~= nil and row.power.share or nil,
                     row.power ~= nil and row.power.level or nil)
    cell:getAttribute("enter"):setDisabled(row.here)
end

function LotseRigList:onListSelectionChanged(list, section, index) self:showSelected() end

---------------------------------------------------------------------------------------------------------------------
-- what is pressed
---------------------------------------------------------------------------------------------------------------------

function LotseRigList:enter(row)
    if row == nil or row.here then return end
    g_gui:closeDialogByName(LotseRigList.NAME)
    g_gui:closeDialogByName(LotseOrderWindow.NAME)
    Lotse.Rigs.enter(row.id)
end

function LotseRigList:onClickStart()
    Lotse.Office.look()
    if Lotse.Office.desk:press("start") == "askStop" then Lotse.Office.askStop(self) end
    self:refresh()
end

function LotseRigList:onClickEnter() self:enter(self:chosenRow()) end
function LotseRigList:onDoubleClickRig(list, section, index) self:enter(self.rows[index]) end

--- the button of a row: element stands in the row's cell, which knows its number
function LotseRigList:onClickEnterRow(element)
    self:enter(self.rows[element.parent.indexInSection])
end

function LotseRigList:onClickRename()
    local row = self:chosenRow()
    if row ~= nil then Lotse.Office.rename(row.id, self.refresh, self) end
end
