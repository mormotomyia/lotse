--[[
FS25_Lotse - FieldPicker
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The big map of the game, to choose the order's field on it (gui/fieldPicker.xml; features/orders.feature, "The player
chooses the field on the map"). The user, 2026-12-18: no suggested field, he clicks it on the map, as he sets a helper's
target there. Above the map it says what is on the field under the mouse; a click on a field he may work on chooses it
and closes the map, a click anywhere else says why not. drive-lab/tests/test_game_windows.lua.

  LotseFieldPicker.open(done, target)     done(target) once the map is closed: a field chosen, or he went back

The map is the game's own (IngameMapElement with the map of the HUD), as Courseplay shows it for its course generator
(CpCourseGeneratorFrame). The game zooms it only while no dialog is open (IngameMapElement:update): here it is zoomed the
same way by this window.
]]

LotseFieldPicker = {}
local LotseFieldPicker_mt = Class(LotseFieldPicker, DialogElement)

LotseFieldPicker.NAME = "LotseFieldPicker"
local ZOOM = -0.015             -- as IngameMapElement:update zooms, for each ms

function LotseFieldPicker.new(target)
    return DialogElement.new(target, LotseFieldPicker_mt)
end

function LotseFieldPicker:onCreate() end

function LotseFieldPicker.open(done, target)
    LotseFieldPicker.done = { fn = done, target = target }
    g_gui:showDialog(LotseFieldPicker.NAME)
end

local function hudMap()
    if g_inGameMenu ~= nil and g_inGameMenu.baseIngameMap ~= nil then return g_inGameMenu.baseIngameMap end
    return g_currentMission.hud:getIngameMap()
end

function LotseFieldPicker:onOpen()
    self.map:setIngameMap(hudMap())
    self.map:setTerrainSize(g_currentMission.terrainSize)
    LotseFieldPicker:superClass().onOpen(self)
    self.map:setDisabled(false)
    -- (a click chooses a field, not a vehicle or anything else that has a sign on the map; Courseplay calls the setter for
    -- this, which the zip leaves out: the field itself, as IngameMapElement.new sets it)
    self.map.isHotspotSelectionActive = false
    self.map:registerActionEvents()
    -- (the bar and the button are not the map: a click there chooses nothing)
    self.map:clearCursorDeadzones()
    for _, element in ipairs({ self.bar, self.buttonBox }) do
        self.map:addCursorDeadzone(element.absPosition[1], element.absPosition[2], element.absSize[1], element.absSize[2])
    end
    Lotse.Office.look()
    self.hover = false
    self.info:setText(Lotse.Office.say(Lotse.FieldReader.fields() ~= nil and { "chooseFieldOnMap" } or { "fieldsAreRead" }))
end

--- where the mouse is on the map, in the world
function LotseFieldPicker:worldAt(x, y)
    return self.map:localToWorldPos(self.map:getLocalPosition(x, y))
end

function LotseFieldPicker:mouseEvent(posX, posY, isDown, isUp, button, eventUsed)
    self.mouseX, self.mouseY = posX, posY
    return LotseFieldPicker:superClass().mouseEvent(self, posX, posY, isDown, isUp, button, eventUsed)
end

function LotseFieldPicker:update(dt)
    local zoom = math.max(-1, math.min(1, self.map.accumZoomInput or 0))
    if zoom ~= 0 then self.map:zoom(zoom * ZOOM * dt) end
    LotseFieldPicker:superClass().update(self, dt)
    -- what is under the mouse
    if self.mouseX ~= nil and not self.map:isInputInDeadzones(self.mouseX, self.mouseY) then
        local x, z = self:worldAt(self.mouseX, self.mouseY)
        local id, version = Lotse.FieldReader.at(x, z), Lotse.FieldReader.version
        -- (also when the fields are known anew: it may be another size now)
        if id ~= self.hoverId or version ~= self.hoverVersion or not self.hover then
            self.hover, self.hoverId, self.hoverVersion = true, id, version
            self.info:setText(Lotse.Office.say(Lotse.Office.desk:fieldText(id)))
        end
    end
end

--- the map closes, and whoever opened it goes on
local function finish()
    g_gui:closeDialogByName(LotseFieldPicker.NAME)
    local done = LotseFieldPicker.done
    LotseFieldPicker.done = nil
    if done ~= nil then done.fn(done.target) end
end

function LotseFieldPicker:onClickMap(_, x, z)
    local ok, why = Lotse.Office.desk:chooseField(Lotse.FieldReader.at(x, z))
    if ok then return finish() end
    if why ~= nil then self.info:setText(Lotse.Office.say(why)) end
end

function LotseFieldPicker:onClickBack() finish() end
