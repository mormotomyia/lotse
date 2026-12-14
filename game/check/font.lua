--[[
Font - the game's own font (shared/font/defaultFont.font and .dds of the installed game): how wide a text is, and what it
looks like. The format was read off the files (2026-12-14):
  .font   two floats (35 and 19.7: their meaning is not known); a number n; n times 28 bytes: the character's code
          (32 bits), then normal and bold: x, y in the picture (16 bits each), width, height, offset to the right, height
          of the top over the baseline (8 bits each, the last two with a sign), how far the next one is (a float)
  .dds    one channel (BC4), 4096 x 4096: how far inside the glyph a point is, 0.5 at its edge
A text of size s is drawn s / UNITS pixels for one of these points: measured on screenshots of the game ("DAS SPIEL IST
PAUSIERT." of size 26 is 304.5 pixels wide, two more texts agree within 1 %).

  Font.load(folder of the game) -> font, or nil: there is none
  font:width(text, size, bold)         in the unit of size
  font:glyphs(text, bold)              iterates: x (in units of size 1), glyph = { x, y, w, h, left, top, advance }
  font:at(x, y) -> 0 .. 1              the picture, between its points too
]]
local ffi = require("ffi")

local Font = {}
Font.__index = Font
Font.UNITS = 36.6

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

function Font.load(folder)
    local data = folder and read(folder .. "/shared/font/defaultFont.font")
    if not data then return nil end
    local p = ffi.cast("const uint8_t*", data)
    local function float(at) return ffi.cast("const float*", p + at)[0] end
    local function word(at) return p[at] + p[at + 1] * 256 end
    local function signed(at) return p[at] >= 128 and p[at] - 256 or p[at] end
    local self = setmetatable({ size = Font.UNITS, chars = {}, folder = folder }, Font)
    for i = 0, ffi.cast("const int32_t*", p + 8)[0] - 1 do
        local at = 12 + i * 28
        local code = ffi.cast("const int32_t*", p + at)[0]
        local styles = {}
        for k = 0, 1 do
            local g = at + 4 + k * 12
            styles[k + 1] = { x = word(g), y = word(g + 2), w = p[g + 4], h = p[g + 5], left = signed(g + 6), top = signed(g + 7),
                              advance = float(g + 8) }
        end
        self.chars[code] = styles
    end
    return self
end

--- the characters of a UTF-8 text
local function codes(text)
    local at = 1
    return function()
        if at > #text then return nil end
        local c = text:byte(at)
        local n = c < 0x80 and 0 or c < 0xE0 and 1 or c < 0xF0 and 2 or 3
        local code = n == 0 and c or c % 2 ^ (6 - n)
        for k = 1, n do code = code * 64 + (text:byte(at + k) or 0x80) % 64 end
        at = at + n + 1
        return code
    end
end
Font.codes = codes

function Font:glyphs(text, bold)
    local next, x = codes(text), 0
    return function()
        local code = next()
        if not code then return nil end
        local styles = self.chars[code] or self.chars[63]
        local glyph, at = styles[bold and 2 or 1], x
        x = x + glyph.advance / self.size
        return at, glyph
    end
end

function Font:width(text, size, bold)
    local width = 0
    for x, glyph in self:glyphs(text, bold) do width = x + glyph.advance / self.size end
    return width * size
end

--- the picture unpacked: one byte a point (BC4: blocks of 4 x 4, two values and 16 times three bits between them)
function Font:picture()
    if self.points then return self.points end
    local data = assert(read(self.folder .. "/shared/font/defaultFont.dds"))
    local p = ffi.cast("const uint8_t*", data)
    local height, width = ffi.cast("const int32_t*", p + 12)[0], ffi.cast("const int32_t*", p + 16)[0]
    assert(data:sub(85, 88) == "DX10" and ffi.cast("const int32_t*", p + 128)[0] == 80, "another kind of picture")
    local points = ffi.new("uint8_t[?]", width * height)
    local at, values = 148, ffi.new("int[8]")
    for by = 0, height / 4 - 1 do
        for bx = 0, width / 4 - 1 do
            local a, b = p[at], p[at + 1]
            values[0], values[1] = a, b
            if a > b then
                for i = 1, 6 do values[i + 1] = ((7 - i) * a + i * b) / 7 end
            else
                for i = 1, 4 do values[i + 1] = ((5 - i) * a + i * b) / 5 end
                values[6], values[7] = 0, 255
            end
            for half = 0, 1 do
                local bits = p[at + 2 + half * 3] + p[at + 3 + half * 3] * 256 + p[at + 4 + half * 3] * 65536
                for i = 0, 7 do
                    local x, y = bx * 4 + i % 4, by * 4 + half * 2 + math.floor(i / 4)
                    points[y * width + x] = values[bits % 8]
                    bits = math.floor(bits / 8)
                end
            end
            at = at + 8
        end
    end
    self.points, self.width_, self.height_ = points, width, height
    return points
end

function Font:at(x, y)
    local points, w = self:picture(), self.width_
    x, y = math.max(0, x - 0.5), math.max(0, y - 0.5)
    local x0, y0 = math.floor(x), math.floor(y)
    local fx, fy = x - x0, y - y0
    local i = y0 * w + x0
    return ((points[i] * (1 - fx) + points[i + 1] * fx) * (1 - fy) + (points[i + w] * (1 - fx) + points[i + w + 1] * fx) * fy) / 255
end

return Font
