--[[
Gui - the game's own windows outside the game: its GUI scripts (dataS/scripts/gui of gameSource.zip) with its own
profiles (sdk/xmlDoku/guiProfiles.xml) load the mod's windows, lay them out, take mouse and keys, and draw. What they tell
the engine to draw is kept, for the tests and for a picture (picture.lua).

  Gui.install(game, { folder (of the installed game), files (the mod's: { [path] = text }), width, height (1920, 1080) })
      game.gui:draw() -> { { kind = "image", slice, x, y, w, h, color } or { kind = "text", text, x, y, size, bold, align,
                        color, clip } ... }            in pixels from the lower left corner
      game.gui:click(element), :move(x, y), :press(action, value), :key(action of the mod)
      game.gui:wait(ms)             time passes: the windows are updated
      game.gui:top()                the window on top, as the mod made it, or nil
      game.gui.saved                what was written to XML files: { [path] = text }
      game.gui.asked                what the game's TextInputDialog was asked for: { { text, prompt, ok(text), no() } }
      game.gui.questions            what the game's YesNoDialog asked: { { text, title, yes(), no() } }

The zip leaves out constants and the functions that have no description. They are rebuilt here, from what the remaining
code expects and from the game's documentation of its GUI: Gui.REBUILT says which. The check relies on them being right;
they are kept as simple as they can be.
]]

local Font = require("font")
local XmlFiles = require("xml_files")

local Gui = {}

--- what is drawn of the game's UI file where no slice of it is chosen: the whole atlas (see g_baseUIFilename below)
Gui.WHOLE_ATLAS = "gui.wholeAtlas"

--- what the game has but its zip leaves out altogether, and how other mods use it: assumed the same way here
Gui.NOT_IN_THE_ZIP = {
    TextInputDialog = "show(callback, target, text, prompt, title, most, confirm, args): callback(target, text, ok, args), "
                      .. "as Courseplay calls it (CustomFieldManager:renameField, CpCourseManagerFrame)",
    YesNoDialog = "show(callback, target, text, title, yesText, noText, type, yesSound, noSound, args): callback(target, yes, args); "
                  .. "its script in the zip has only inputEvent; the game's own callers call it so (PalletFiller.lua:1353, "
                  .. "PlaceableTrainSystem.lua:619), as do Courseplay (CourseEditor:onClickExit) and fs25-root-crop-store",
}

Gui.REBUILT = [[
  GuiUtils           getNormalizedScreenValues, ...XValue, ...YValue, getNormalizedValue ("12px", "1dp", "100%")
  GuiElement         updateAnchorDeltas, setAnchor, setPivot (where an element is, by its anchors, pivot, position, size),
                     setHighlighted, setCallback, setTarget, reloadFocusHandling, findFirstFocusable, verifyConfiguration
  TextElement        getTextPosition
  ButtonElement      loadInputGlyph (the picture of the key), sendAction, setPressed
  ScreenElement      callButtonsWithAction: a key presses the visible, enabled button it is for
  SmoothListElement  setSelectedItem, setHighlightedItem, updateCellPosition, getElementAtScreenPosition, scrollTo,
                     shouldFocusChange (up and down go through the list)
  ListItemElement    getAttribute (by name), setAlternating
  MultiTextOption    inputLeft, inputRight, releaseInput, raiseClickCallback
  SliderElement      onBindUpdate, updateSliderPosition; ButtonOverlay renderBackground; all constants
  the HUD's map       (IngameMap, not in the zip): the whole screen is the map, twice as big as the map itself as the
                     game lays it out (IngameMapElement:getLocalPosition), the world's middle in the screen's middle;
                     drawing it draws nothing. Platform.ingameMap: zoom 1 to 8, as IngameMapElement.new takes it
  the engine's own   texts (with the game's font: font.lua), images, input events]]

---------------------------------------------------------------------------------------------------------------------
-- UTF-8
---------------------------------------------------------------------------------------------------------------------

local function characters(text)
    local out = {}
    for c in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = c end
    return out
end

local UPPER = { ["ä"] = "Ä", ["ö"] = "Ö", ["ü"] = "Ü" }

local function text8(G)
    function G.utf8Strlen(text) return #characters(text) end
    function G.utf8Substr(text, from, length)
        local c = characters(text)
        return table.concat(c, "", from + 1, math.min(#c, length and from + length or #c))
    end
    function G.utf8ToUpper(text)
        local c = characters(text)
        for i, x in ipairs(c) do c[i] = UPPER[x] or x:upper() end
        return table.concat(c)
    end
end

--- what the game's string and table libraries have more (methods of strings go to this Lua's one: it gets them too)
local function libraries(G)
    local S, T = G.string, G.table
    function S.split(text, by)
        local out, at = {}, 1
        while true do
            local i, j = text:find(by, at, true)
            out[#out + 1] = text:sub(at, (i or #text + 1) - 1)
            if not i then return out end
            at = j + 1
        end
    end
    function S.startsWith(text, with) return text:sub(1, #with) == with end
    function S.endsWith(text, with) return with == "" or text:sub(-#with) == with end
    function S.trim(text) return (text:match("^%s*(.-)%s*$")) end
    function S.isNilOrWhitespace(text) return text == nil or text:match("^%s*$") ~= nil end
    function S.getVector(text, n)
        if text == nil then return nil end
        local out = {}
        for v in text:gmatch("%S+") do
            out[#out + 1] = tonumber(v)
            if #out == 0 then return nil end
        end
        if n and #out ~= n then return nil end
        return out
    end
    string.split, string.startsWith, string.endsWith = S.split, S.startsWith, S.endsWith
    function T.clone(t, depth)
        local out = {}
        for k, v in pairs(t) do out[k] = type(v) == "table" and (depth or 1) > 1 and T.clone(v, depth - 1) or v end
        return out
    end
    function T.copyIndex(t)
        local out = {}
        for i, v in ipairs(t) do out[i] = v end
        return out
    end
    function T.size(t)
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        return n
    end
end

---------------------------------------------------------------------------------------------------------------------
-- the engine: texts, images
---------------------------------------------------------------------------------------------------------------------

local function engine(G, font, width, height, drawn)
    local state = { bold = false, wrap = 0, align = "left", color = { 1, 1, 1, 1 }, scale = 1.1, vertical = "base" }
    local images, nextImage = {}, 1
    local layer = 0                 -- in one layer all texts are above all images, whatever was drawn first
    function G.new2DLayer() layer = layer + 1 end

    local function measure(size, text) return font:width(tostring(text), size * height, state.bold) / width end
    --- the lines a text has, broken where it gets too wide
    local function lines(size, text)
        local out = {}
        for line in (text .. "\n"):gmatch("([^\n]*)\n") do
            if state.wrap > 0 then
                local current = ""
                for word in line:gmatch("%S+") do
                    local longer = current == "" and word or current .. " " .. word
                    if current ~= "" and measure(size, longer) > state.wrap then
                        out[#out + 1] = current
                        current = word
                    else
                        current = longer
                    end
                end
                out[#out + 1] = current
            else
                out[#out + 1] = line
            end
        end
        return out
    end

    G.getTextWidth = measure
    function G.getTextHeight(size, text)
        local n = #lines(size, text)
        return size * (1 + (n - 1) * state.scale), n
    end
    function G.getTextLength(size, text, most)
        local out = 0
        for i, line in ipairs(lines(size, text)) do if i <= most then out = out + #line end end
        return out
    end
    function G.setTextBold(bold) state.bold = bold == true end
    function G.setTextWrapWidth(w) state.wrap = w or 0 end
    function G.setTextAlignment(a) state.align = a end
    function G.setTextVerticalAlignment(a) state.vertical = a end
    function G.setTextColor(r, g, b, a) state.color = { r, g, b, a } end
    function G.setTextLineHeightScale(s) state.scale = s end
    function G.setTextClipArea(x1, y1, x2, y2)
        state.clip = (x1 ~= 0 or y1 ~= 0 or x2 ~= 1 or y2 ~= 1) and { x1 * width, y1 * height, x2 * width, y2 * height } or nil
    end
    for _, name in ipairs({ "setTextWidthScale", "setTextLineBounds", "setTextFirstLineIndentation",
                            "setOverlayUVs", "setOverlaySignedDistanceFieldWidth" }) do
        G[name] = function() end
    end
    function G.renderText(x, y, size, text)
        -- ("middle": ButtonOverlay then moves it up by 0.17 of its size; the capitals stand in the middle of the key)
        if state.vertical == "middle" then y = y - size * 0.5 end
        for i, line in ipairs(lines(size, text)) do
            drawn[#drawn + 1] = { kind = "text", layer = layer, text = line, x = x * width, y = (y - (i - 1) * size * state.scale) * height,
                                  size = size * height, bold = state.bold, align = state.align, color = state.color, clip = state.clip }
        end
    end

    function G.createImageOverlay(slice)
        local id = nextImage
        nextImage = nextImage + 1
        images[id] = { slice = slice, color = { 1, 1, 1, 1 } }
        return id
    end
    function G.setOverlayColor(id, r, g, b, a) images[id].color = { r, g, b, a } end
    function G.setOverlayRotation(id, angle) images[id].turned = math.abs(angle) > math.pi / 2 end
    local function rectangle(slice, color, x, y, w, h, turned)
        drawn[#drawn + 1] = { kind = "image", layer = layer, slice = slice, color = color, x = x * width, y = y * height, w = w * width, h = h * height,
                              turned = turned }
    end
    function G.renderOverlay(id, x, y, w, h) rectangle(images[id].slice, images[id].color, x, y, w, h, images[id].turned) end
    function G.drawFilledRect(x, y, w, h, r, g, b, a) rectangle("gui.colorPreset", { r, g, b, a }, x, y, w, h) end
    return function(id)
        if images[id] == nil then return false end
        images[id] = nil
        return true
    end
end

--- the game's pictures are in an archive: only their names are known. Every slice is a file of its own here
local function pictures(G)
    G.g_overlayManager = {
        getSliceInfoById = function(_, id)
            if id == nil then return nil end
            return { uvs = { 0, 0, 0, 1, 1, 0, 1, 1 }, filename = id, sliceId = id }
        end,
        createOverlay = function(_, slice, x, y, w, h)
            local overlay = { x = x, y = y, width = w, height = h, id = G.createImageOverlay(slice) }
            function overlay:setColor(r, g, b, a) G.setOverlayColor(self.id, r, g, b, a) end
            function overlay:render() G.renderOverlay(self.id, self.x, self.y, self.width, self.height) end
            return overlay
        end,
    }
end

---------------------------------------------------------------------------------------------------------------------
-- what the zip leaves out of the GUI's classes
---------------------------------------------------------------------------------------------------------------------

local function rebuilt(G, gui)
    local R = {}

    function R.GuiUtils(U)
        --- "12px" (of a screen of 1920 x 1080), "1dp" (a real pixel), a number (a part of the screen)
        function U.getNormalizedValue(text, isX, default)
            if text == nil then return default end
            if type(text) == "number" then return text end
            local value, unit = text:match("^%s*(%-?[%d%.]+)(%a*)%s*$")
            value = assert(tonumber(value), "no size: " .. tostring(text))
            if unit == "px" then return isX and value * G.g_aspectScaleX / 1920 or value * G.g_aspectScaleY / 1080 end
            if unit == "dp" then return value * (isX and G.g_pixelSizeX or G.g_pixelSizeY) end
            return value
        end
        function U.getNormalizedXValue(text, default) return U.getNormalizedValue(text, true, default) end
        function U.getNormalizedYValue(text, default) return U.getNormalizedValue(text, false, default) end
        function U.getNormalizedScreenValues(text, default)
            if text == nil then return default end
            local out = {}
            for v in text:gmatch("%S+") do out[#out + 1] = U.getNormalizedValue(v, #out % 2 == 0) end
            if default ~= nil then
                local n = #out
                for i = n + 1, #default do out[i] = out[(i - 1) % n + 1] end
            end
            return out
        end
        function U.alignValueToScreenPixels(v, isX)
            local pixel = isX and G.g_pixelSizeX or G.g_pixelSizeY
            return math.floor(v / pixel + 0.5) * pixel
        end
        function U.rotateUVs() end
        function U.invertUVs() end
    end

    function R.GuiOverlay(O)
        O.STATE_NORMAL, O.STATE_DISABLED, O.STATE_FOCUSED, O.STATE_SELECTED, O.STATE_HIGHLIGHTED, O.STATE_PRESSED = 1, 2, 3, 4, 5, 6
        O.OVERLAY_STATE_SUFFIXES = { "", "Disabled", "Focused", "Selected", "Highlighted", "Pressed" }
    end

    function R.Overlay(O) O.DEFAULT_UVS = { 0, 0, 0, 1, 1, 0, 1, 1 } end

    function R.GuiElement(E)
        E.FRAME_LEFT, E.FRAME_TOP, E.FRAME_RIGHT, E.FRAME_BOTTOM = 1, 2, 3, 4
        E.FRAME_DEFAULT_COLOR = { 1, 1, 1, 1 }
        E.SCROLL_SPEED_PIXEL_PER_MS = 1
        --- how far its borders are from its anchors (left, bottom, right, top); the parent's size as it was loaded
        function E:updateAnchorDeltas()
            local w, h = 1, 1
            if self.parent ~= nil then w, h = self.parent.size[1], self.parent.size[2] end
            for axis, length in ipairs({ w, h }) do
                local lo, hi = self.anchors[axis * 2 - 1] * length, self.anchors[axis * 2] * length
                local at = lo + (hi - lo) * self.pivot[axis] + self.position[axis]
                local first = at - self.pivot[axis] * self.size[axis]
                self.anchorDeltas[axis], self.anchorDeltas[axis + 2] = first - lo, first + self.size[axis] - hi
            end
        end
        function E:setAnchor(x, y)
            self.anchors = { x, x, y, y }
            self:updateAnchorDeltas()
        end
        function E:setPivot(x, y)
            self.pivot = { x, y }
            self:updateAnchorDeltas()
        end
        function E:verifyConfiguration() end
        function E:setHighlighted(highlighted, blockDelegate)
            self.highlighted = highlighted
            if self.updateChildrenState and not blockDelegate then
                for _, child in pairs(self.elements) do child:setHighlighted(highlighted) end
            end
        end
        function E:setCallback(name, method) self[name] = self.target[method] end
        function E:setTarget(target, original)
            if self.target == original then self.target = target end
            for _, child in pairs(self.elements) do child:setTarget(target, original) end
        end
        function E:reloadFocusHandling()
            self.focusId = nil
            for _, child in pairs(self.elements) do child:reloadFocusHandling() end
        end
        function E:inputReleaseEvent() end
        function E:findFirstFocusable()
            if self:canReceiveFocus() then return self end
            for _, child in ipairs(self.elements) do
                local found = child:findFirstFocusable()
                if found and found:canReceiveFocus() then return found end
            end
            return self
        end
    end

    --- (its script names its metatable by a name that stands nowhere else in the zip)
    function R.IndexChangeSubjectMixin(M) G.IndexableElementMixin_mt = { __index = M } end

    function R.FrameElement() G.NO_CALLBACK = function() end end

    function R.ScreenElement(C)
        --- the first button this action is for that can be pressed -> was there one
        function C.callButtonsWithAction(elements, action)
            for _, element in ipairs(elements) do
                if element.visible then
                    if element.inputActionName == action and element.isTriggerableByGlobalAction and element:getIsActive() then
                        gui.lastPressed = element
                        element:sendAction()
                        return true
                    end
                    if C.callButtonsWithAction(element.elements, action) then return true end
                end
            end
            return false
        end
    end

    function R.TextElement(T)
        T.VERTICAL_ALIGNMENT = { TOP = "TOP", MIDDLE = "MIDDLE", BOTTOM = "BOTTOM" }
        T.LAYOUT_MODE = { TRUNCATE = 1, RESIZE = 2, OVERFLOW = 3, SCROLLING = 4, FILL = 5 }
        T.FORMAT = { NONE = 1, NUMBER = 2, CURRENCY = 3, ACCOUNTING = 4, TEMPERATURE = 5, PERCENTAGE = 6 }
        T.REGEX_LAST_CHARACTER_ALLOWS_BREAK, T.REGEX_BREAKING_CHARAKTERS_AFTER = "[%s%.,;:!%?%-]$", "[%.,;:!%?%-]$"
        function T:getTextPosition()
            local height, lines = self:getTextHeight()
            local line = lines > 1 and height / (1 + (lines - 1) * self.textLineHeightScale) or height
            return self:getTextPositionX(), self:getTextPositionY(line, height)
        end
    end

    function R.ButtonElement(B)
        --- the key that is bound to its action, drawn as a key
        function B:loadInputGlyph()
            self.keyDisplayText = gui.KEYS[self.inputActionName]
            self.hasLoadedInputGlyph = true
            if self.keyDisplayText ~= nil then
                gui.keyOverlay = gui.keyOverlay or G.ButtonOverlay.new()
                self.keyOverlay = gui.keyOverlay
                self.keyGlyphSize = { self.keyOverlay:getButtonWidth(self.keyDisplayText, self.iconSize[2]), self.iconSize[2] }
                self.isKeyboardMode = true
            end
            self:updateSize()
        end
        function B:setPressed(pressed) self.pressed = pressed end
        function B:sendAction()
            self:playSample(self.clickSoundName)
            return self:raiseCallback("onClickCallback", self)
        end
    end

    function R.ButtonOverlay(B)
        function B:renderBackground(x, y, w, h)
            local side = h * self.buttonLeftWidthToHeightRatio / G.g_screenAspectRatio
            local left, middle, right = self.buttonLeftOverlay, self.buttonScaleOverlay, self.buttonRightOverlay
            left.x, left.y, left.width, left.height = x, y, side, h
            middle.x, middle.y, middle.width, middle.height = x + side, y, w - 2 * side, h
            right.x, right.y, right.width, right.height = x + w - side, y, side, h
            for _, o in ipairs({ left, middle, right }) do o:render() end
        end
    end

    function R.BoxLayoutElement(B)
        B.ALIGN_LEFT, B.ALIGN_CENTER, B.ALIGN_RIGHT, B.ALIGN_BOTTOM, B.ALIGN_MIDDLE, B.ALIGN_TOP = 0, 0.5, 1, 0, 0.5, 1
        B.FLOW_HORIZONTAL, B.FLOW_VERTICAL = "horizontal", "vertical"
        B.FLOW_LATERAL_TABLE = { horizontal = "vertical", vertical = "horizontal" }
        -- (margin: left, top, right, bottom)
        B.FLOW_INDICES = { horizontal = { ELEMENT_SIZE = 1, ELEMENT_MARGIN_LOWER = 1, ELEMENT_MARGIN_UPPER = 3, LAYOUT_FLOW_SIZE = 1 },
                           vertical = { ELEMENT_SIZE = 2, ELEMENT_MARGIN_LOWER = 4, ELEMENT_MARGIN_UPPER = 2, LAYOUT_FLOW_SIZE = 2 } }
        B.FILL_DIRECTION_LEFT_TO_RIGHT, B.FILL_DIRECTION_RIGHT_TO_LEFT = 1, -1
        B.FILL_DIRECTION_TOP_TO_BOTTOM, B.FILL_DIRECTION_BOTTOM_TO_TOP = -1, 1
        B.LAYOUT_TOLERANCE = 0.1
        function B:invalidateLayout(ignoreVisibility)
            self:updateLayoutCells(ignoreVisibility)
            self:applyCellPositions()
            return self.maxFlowSize
        end
    end

    function R.ListItemElement(L)
        function L:getAttribute(name)
            if self.attributes[name] == nil then self.attributes[name] = self:getDescendantByName(name) end
            return self.attributes[name]
        end
        function L:setAlternating(alternating)
            local color = alternating and self.alternateBackgroundColor or self.backgroundColor
            if color ~= nil then self:setImageColor(G.GuiOverlay.STATE_NORMAL, unpack(color)) end
        end
    end

    function R.SmoothListElement(L)
        L.ALIGN_START, L.ALIGN_MIDDLE, L.ALIGN_END = 0, 0.5, 1
        L.CHECK_OFFSET_EPSILON, L.GAMEPAD_PAGE_START_END_TIME = 0.00001, 500
        --- from the top down; how wide a cell is says its profile (stretched: as wide as the list)
        function L:updateCellPosition(cell)
            local section = self.sections[cell.sectionIndex]
            local offset = section.itemOffsets[cell.indexInSection] - self.viewOffset
            cell:setPosition(cell.position[1], -offset)
        end
        function L:updateScrollClippers() end
        function L:raiseSliderUpdateEvent()
            if self.sliderElement ~= nil then self.sliderElement:onBindUpdate(self) end
        end
        function L:getElementAtScreenPosition(x, y)
            for _, cell in ipairs(self.elements) do
                if G.GuiUtils.checkOverlayOverlap(x, y, cell.absPosition[1], cell.absPosition[2], cell.absSize[1], cell.absSize[2]) then
                    return cell
                end
            end
            return nil
        end
        function L:setHighlightedItem(cell)
            for _, c in ipairs(self.elements) do c:setHighlighted(c == cell) end
        end
        function L:scrollTo(offset)
            self.viewOffset = math.max(0, math.min(offset, self.contentSize - self.absSize[2]))
            self.targetViewOffset = self.viewOffset
            self:updateView(true)
        end
        function L:setSelectedItem(section, index, force)
            section = math.max(1, math.min(section, #self.sections))
            index = math.max(1, math.min(index, self.sections[section].numItems))
            local changed = section ~= self.selectedSectionIndex or index ~= self.selectedIndex
            self.selectedSectionIndex, self.selectedIndex = section, index
            if not force then
                local from = self.sections[section].itemOffsets[index]
                local to = from + self:getLengthOfItemFast(section, index)
                if from < self.viewOffset then self:scrollTo(from) end
                if to > self.viewOffset + self.absSize[2] then self:scrollTo(to - self.absSize[2]) end
            end
            self:applyElementSelection()
            if (changed or force) and self.delegate.onListSelectionChanged ~= nil then
                self.delegate:onListSelectionChanged(self, section, index)
            end
        end
        --- up and down go through the list before they leave it
        function L:shouldFocusChange(direction)
            local step = direction == G.FocusManager.TOP and -1 or direction == G.FocusManager.BOTTOM and 1 or 0
            local index = self.selectedIndex + step
            if step == 0 or #self.sections == 0 or index < 1 or index > self.sections[self.selectedSectionIndex].numItems then return true end
            self:setSelectedItem(self.selectedSectionIndex, index)
            return false
        end
        function L:getViewOffsetPercentage() return self.viewOffset / math.max(1e-9, self.contentSize - self.absSize[2]) end
        function L:onSliderValueChanged() end
    end

    function R.SliderElement(S)
        S.DIRECTION_X, S.DIRECTION_Y = 1, 2
        function S:onBindUpdate(list)
            self:setSliderSize(list.absSize[2], list.contentSize)
            self.needsSlider = list.contentSize > list.absSize[2] + 1e-6
        end
        function S:callOnChanged() end
        function S:updateSliderPosition()
            self.sliderPosition = { self.absPosition[1], self.absPosition[2] + self.absSize[2] - self.sliderSize[2] }
            if self.dataElement ~= nil and self.dataElement.contentSize > 0 then
                self.sliderPosition[2] = self.sliderPosition[2]
                    - self.dataElement:getViewOffsetPercentage() * (self.absSize[2] - self.sliderSize[2])
            end
        end
    end

    function R.MultiTextOptionElement(M)
        M.FIRST_INPUT_DELAY, M.INPUT_DELAY, M.FAST_SCROLL_DELAY = 250, 200, 3000
        function M:inputLeft() self:onLeftButtonClicked() end
        function M:inputRight() self:onRightButtonClicked() end
        function M:releaseInput()
            self.wasContinuousTrigger, self.continuousTriggerTime, self.hasWrapped = false, 0, false
        end
        function M:raiseClickCallback(isLeft) self:raiseCallback("onClickCallback", self.state, self, isLeft) end
    end

    function R.DialogElement(D) D.TYPE_LOADING, D.TYPE_WARNING = 1, 2 end

    function R.FocusManager(F)
        F.TOP, F.BOTTOM, F.LEFT, F.RIGHT = "top", "bottom", "left", "right"
        F.DIRECTION_VECTORS = { top = { 0, 1 }, bottom = { 0, -1 }, left = { -1, 0 }, right = { 1, 0 } }
        F.OPPOSING_DIRECTIONS = { top = "bottom", bottom = "top", left = "right", right = "left" }
        F.EPSILON, F.DEBUG, F.SCROLL_DELAY_TIME, F.INITIAL_DELAY_TIME = 0.0001, false, 150, 400
        F.guiFocusData, F.allElements, F.lastInput, F.lockUntil, F.autoIDcount = {}, {}, {}, {}, 0
        F.isFocusLocked, F.focusSystemMadeChanges = false, false
        F.currentFocusData = { idToElementMapping = {} }
    end

    function R.GuiSoundPlayer(P)
        P.SOUND_SAMPLES = setmetatable({}, { __index = function(_, name) return name end })
        function P.new() return setmetatable({}, { __index = P }) end
        function P:playSample() end
    end

    function R.Gui(C)
        C.GUI_PROFILE_BASE, C.GUI_PROFILE_TYPE_NAME = "baseReference", "GUIPROFILES"
        C.INPUT_CONTEXT_MENU, C.INPUT_CONTEXT_DIALOG = "MENU", "DIALOG"
        C.NAV_ACTIONS, C.NAV_AXES = {}, {}
        C.ELEMENT_PROCESSING_FUNCTIONS = {}
        local names = { "GuiElement", "BitmapElement", "TextElement", "ButtonElement", "BoxLayoutElement", "SliderElement",
                        "SmoothListElement", "ListItemElement", "MultiTextOptionElement", "ThreePartBitmapElement",
                        "RoundCornerElement", "TextInputElement", "IngameMapElement" }
        C.CONFIGURATION_CLASS_MAPPING = setmetatable({}, { __index = function(_, name)
            for _, class in ipairs(names) do
                if class:upper() == name or class:upper() == name .. "ELEMENT" then return G[class] end
            end
            return nil
        end })
    end
    return R
end

---------------------------------------------------------------------------------------------------------------------

local Screen = {}
Screen.__index = Screen

--- the rest of the game's functions the GUI asks for, put in when their class is loaded
local function helpers(game)
    local G = game.G
    local math2d, utils = game.complete.MathUtil, game.complete.Utils
    game.complete.MathUtil = function(M)
        math2d(M)
        function M.round(v) return math.floor(v + 0.5) end
        function M.equalEpsilon(a, b, e) return math.abs(a - b) <= (e or 0.0001) end
        function M.vector2LengthSq(x, y) return x * x + y * y end
        function M.dotProduct(ax, ay, az, bx, by, bz) return ax * bx + ay * by + az * bz end
        function M.smoothstep(lo, hi, v)
            local t = math.max(0, math.min(1, (v - lo) / (hi - lo)))
            return t * t * (3 - 2 * t)
        end
        function M.getIsOutOfBounds(v, lo, hi) return v < lo or v > hi end
    end
    game.complete.Utils = function(U)
        utils(U)
        function U.getModNameAndBaseDirectory(path) return path:match("^mods/([^/]+)/"), path:match("^(mods/[^/]+/)") end
        function U.limitTextToWidth(text, size, most, _, dots)
            if G.getTextWidth(size, text) <= most then return text end
            local n = G.utf8Strlen(text)
            while n > 0 and G.getTextWidth(size, G.utf8Substr(text, 0, n) .. dots) > most do n = n - 1 end
            return G.utf8Substr(text, 0, n) .. dots
        end
    end
end

--- who listens to which action, the mouse cursor, the input contexts
local function inputs(G, gui)
    gui.events, gui.context = {}, {}
    G.g_inputBinding = setmetatable({
        nameActions = setmetatable({}, { __index = function() return { getNumActiveBindings = function() return 1 end } end }),
        getShowMouseCursor = function() return gui.cursor == true end,
        setShowMouseCursor = function(_, on) gui.cursor = on end,
        getInputHelpMode = function() return 1 end, getLastInputMode = function() return 1 end,
        setContext = function(_, name) gui.context[#gui.context + 1] = name end,
        revertContext = function() gui.context[#gui.context] = nil end,
        registerActionEvent = function(_, action, target, fn)
            assert(action ~= nil, "no such action")
            gui.events[action] = { target = target, fn = fn }
            return true, action
        end,
        setActionEventTextVisibility = function() end,
        removeActionEventsByTarget = function(_, target)
            for action, event in pairs(gui.events) do if event.target == target then gui.events[action] = nil end end
        end,
    }, { __index = function(_, name) error("InputBinding: " .. name, 2) end })
    G.Input = setmetatable({ isKeyPressed = function() return false end, isMouseButtonPressed = function(b) return gui.wheel == b end },
            { __index = function(_, name) return name end })
    G.InputAction = setmetatable({}, { __index = function(_, name)
        if type(name) ~= "string" then return nil end
        return (name:match("^MENU_") or name:match("^AXIS_") or name:match("^INGAMEMAP_") or gui.game.actions[name]) and name or nil
    end })
end

function Gui.install(game, q)
    local G = game.G
    local width, height = q.width or 1920, q.height or 1080
    local font = assert(Font.load(q.folder), "no font in " .. tostring(q.folder))
    local gui = setmetatable({ game = game, G = G, width = width, height = height, saved = q.saved or {}, asked = {}, questions = {}, font = font, drawn = {},
                               KEYS = { MENU_ACCEPT = "Eingabe", MENU_BACK = "Esc", MENU_CANCEL = "Rücktaste", MENU_ACTIVATE = "Leertaste",
                                        MENU_EXTRA_1 = "X", MENU_EXTRA_2 = "C" } }, Screen)     -- (the names are guessed: long ones)
    game.gui = gui

    libraries(G)
    text8(G)
    local closeImage = engine(G, font, width, height, gui.drawn)
    pictures(G)
    local closeFile = XmlFiles.install(G, gui.saved, function(path)
        if path == "guiProfiles" then
            local f = assert(io.open(q.folder .. "/sdk/xmlDoku/guiProfiles.xml", "rb"))
            local text = f:read("*a")
            f:close()
            return text
        end
        return q.files[path:match("^mods/[^/]+/(.*)$") or path]
    end)
    function G.delete(id) assert(closeFile(id) or closeImage(id), "delete: nothing is open under " .. tostring(id)) end

    G.g_screenWidth, G.g_screenHeight, G.g_unsafeScreenWidth, G.g_unsafeScreenHeight = width, height, width, height
    G.g_pixelSizeX, G.g_pixelSizeY, G.g_screenAspectRatio = 1 / width, 1 / height, width / height
    -- (a screen that is not 16:9: the game keeps the proportions; not looked at here)
    G.g_aspectScaleX, G.g_aspectScaleY = 1, 1
    -- (the game's UI file is an atlas of all its pictures: an image of it without a slice, imageSliceId "noSlice", shows
    -- all of them at once, squeezed into the element, a smear of text on the screen. Its name here says so.)
    G.g_baseUIPostfix, G.g_baseUIFilename, G.g_baseHUDFilename, G.g_iconsUIFilename, G.g_languageSuffix = "", Gui.WHOLE_ATLAS, "hud", "icons", "_de"
    G.g_textWidthScale, G.g_time, G.g_uiDebugEnabled, G.g_uiFocusDebugEnabled = 1, 0, false, false
    G.g_analogStickHTolerance, G.g_analogStickVTolerance = 0.45, 0.45
    G.GS_INPUT_HELP_MODE_KEYBOARD, G.GS_INPUT_HELP_MODE_GAMEPAD, G.GS_INPUT_HELP_MODE_TOUCH = 1, 2, 3
    G.Platform.guiPrefixes, G.Platform.hasTouchInput = {}, false
    G.Platform.ingameMap = { zoomDefault = 1, zoomSpeedFactor = 1, dragStartDistance = 10, canZoom = true, resetZoomOnOpen = false }
    G.g_currentMission.terrainSize = G.g_currentMission.terrainSize or 2048
    local layout = { width = 1, getMapSize = function() return 2, 2 end, getMapPosition = function() return -0.5, -0.5 end,
                     setMapCenter = function() end, setMapZoom = function() end, setMapWidth = function() end }
    local map = { fullScreenLayout = layout, layout = layout, filter = {}, drawMapOnly = function() end,
                  drawHotspotsOnly = function() end, setFullscreen = function(self, on) self.fullscreen = on end }
    gui.map = map
    G.g_currentMission.hud = { getIngameMap = function() return map end }
    G.RenderText = { ALIGN_LEFT = "left", ALIGN_CENTER = "center", ALIGN_RIGHT = "right", DEFAULT_LINE_HEIGHT_SCALE = 1.1,
                     VERTICAL_ALIGN_BASELINE = "base", VERTICAL_ALIGN_MIDDLE = "middle" }
    G.MessageType = setmetatable({}, { __index = function(_, name) return name == "SETTING_CHANGED" and {} or name end })
    G.GameSettings = { SETTING = {} }
    G.AdsSystem = { OCCLUSION_GROUP = { UI = 1 } }
    local function nothing() return setmetatable({}, { __index = function() return function() end end }) end
    G.g_adsSystem, G.g_depthOfFieldManager, G.g_soundManager = nothing(), nothing(), nothing()
    G.g_messageCenter.unsubscribe = function() end
    G.getNormalizedScreenValues = function(x, y) return x / 1920, y / 1080 end
    inputs(G, gui)

    for name, complete in pairs(rebuilt(G, gui)) do
        local before = game.complete[name]
        game.complete[name] = function(class)
            if before then before(class) end
            complete(class)
        end
    end
    helpers(game)
    --- the game's dialog for a name: what it asks, and the answer
    G.TextInputDialog = { show = function(callback, target, default, prompt, _, most, confirm, args)
        assert(type(callback) == "function" and type(most) == "number" and type(confirm) == "string")
        table.insert(gui.asked, { text = default, prompt = prompt, most = most, ok = function(text) callback(target, text, true, args) end,
                                  no = function() callback(target, "", false, args) end })
    end }
    G.YesNoDialog = { show = function(callback, target, text, title, _, _, _, _, _, args)
        assert(type(callback) == "function" and type(text) == "string")
        table.insert(gui.questions, { text = text, title = title, yes = function() callback(target, true, args) end,
                                      no = function() callback(target, false, args) end })
    end }
    G.g_gui = G.Gui.new()
    assert(G.g_gui:loadProfiles("guiProfiles"))
    return gui
end

--- the windows that are open, drawn: what the engine was told, from the back to the front
function Screen:draw()
    for i = #self.drawn, 1, -1 do self.drawn[i] = nil end
    self.G.g_gui:draw()
    local out = {}
    for i, d in ipairs(self.drawn) do
        out[i], d.number = d, i
    end
    table.sort(out, function(a, b)
        if a.layer ~= b.layer then return a.layer < b.layer end
        if a.kind ~= b.kind then return a.kind == "image" end
        return a.number < b.number
    end)
    return out
end

function Screen:wait(ms)
    for _ = 1, math.ceil(ms / 50) do
        self.G.g_time = self.G.g_time + 50
        self.G.g_gui:update(50)
    end
end

function Screen:top()
    local dialogs = self.G.g_gui.dialogs
    return #dialogs > 0 and dialogs[#dialogs].target or nil
end

function Screen:move(x, y) self.G.g_gui:mouseEvent(x, y, false, false, "MOUSE_BUTTON_NONE") end

--- the left button down and up in the middle of an element, a frame or so in between (the arrows of an option go on in
--- that frame)
function Screen:click(element)
    local x, y = element.absPosition[1] + element.absSize[1] / 2, element.absPosition[2] + element.absSize[2] / 2
    self:move(x, y)
    self.G.g_gui:mouseEvent(x, y, true, false, "MOUSE_BUTTON_LEFT")
    self:wait(50)
    self.G.g_gui:mouseEvent(x, y, false, true, "MOUSE_BUTTON_LEFT")
    self:wait(50)
end

--- a key of the menus (MENU_ACCEPT), or an axis: the arrows (MENU_AXIS_UP_DOWN, 1: up)
function Screen:press(action, value)
    self.lastPressed = nil
    self.G.g_gui:onMenuInput(action, value or 1)
    self:wait(50)
    self.G.g_gui:onReleaseMovement(action)
    self:wait(450)
end

--- a key of the mod's own -> is anybody listening to it
function Screen:key(action)
    local event = self.events[action]
    if event then event.fn(event.target, action, 1) end
    return event ~= nil
end

return Gui
