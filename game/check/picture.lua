--[[
Picture - what the game's windows tell the engine to draw (gui.lua: gui:draw()) as a picture, one pixel for one of the
game's. The texts are in the game's own font, where, how large and in which colour the game's scripts put them. The game's
textures are in an archive that is not read: what is known of each is its name, its place, size and colour; its shape is
drawn here as it should look (SHAPES). Colours are blended as light (linear) and then turned into sRGB; the edges of texts
as the eye sees them (sRGB).

  Picture.new(width, height, font) -> picture        (a dark green field under a grey sky)
  picture:draw(list)                                 gui:draw()'s
  picture:save(path, { x, y, w, h })                 a .bmp of this part (from the upper left corner; without it: of all)
]]
local ffi = require("ffi")

local Picture = {}
Picture.__index = Picture

local DARK = { 0.0116, 0.0116, 0.0103 }            -- the body of a dialog, the strip with its buttons: from memory of the game
local STRIP = { 0.0033, 0.0033, 0.0030 }

function Picture.new(width, height, font)
    local self = setmetatable({ width = width, height = height, font = font, data = ffi.new("float[?]", width * height * 3) }, Picture)
    for y = 0, height - 1 do
        local t = y / height
        local r, g, b = 0.25, 0.32, 0.38
        if t > 0.42 then r, g, b = 0.045 + 0.03 * (1 - t), 0.075 + 0.04 * (1 - t), 0.02 end
        for x = 0, width - 1 do
            local i = (y * width + x) * 3
            self.data[i], self.data[i + 1], self.data[i + 2] = r, g, b
        end
    end
    return self
end

--- one pixel (from the upper left corner), a colour over it
function Picture:dot(x, y, color, alpha)
    if x < 0 or y < 0 or x >= self.width or y >= self.height or alpha <= 0 then return end
    local i = (y * self.width + x) * 3
    for c = 0, 2 do self.data[i + c] = self.data[i + c] * (1 - alpha) + color[c + 1] * alpha end
end

local function toSRGB(v) return v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055 end
local function toLinear(v) return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end

--- one pixel of a text: its edges are blended as the eye sees them (sRGB), as the game's texts look; blended as light,
--- a dark text on a light ground would be a faint one
function Picture:textDot(x, y, color, alpha)
    if x < 0 or y < 0 or x >= self.width or y >= self.height or alpha <= 0 then return end
    local i = (y * self.width + x) * 3
    for c = 0, 2 do
        local under = toSRGB(math.max(0, math.min(1, self.data[i + c])))
        self.data[i + c] = toLinear(under * (1 - alpha) + toSRGB(color[c + 1]) * alpha)
    end
end

--- every pixel of a rectangle (x, y: its lower left corner from the lower left one), alpha(u, v): 0 .. 1 from its left,
--- from its bottom, in pixels
function Picture:each(x, y, w, h, color, alpha)
    for py = math.floor(self.height - y - h), math.ceil(self.height - y) - 1 do
        for px = math.floor(x), math.ceil(x + w) - 1 do
            local u, v = px + 0.5 - x, self.height - py - 0.5 - y
            -- (how much of the pixel it covers)
            local cover = math.max(0, math.min(1, u + 0.5, w - u + 0.5)) * math.max(0, math.min(1, v + 0.5, h - v + 0.5))
            self:dot(px, py, color, cover * color[4] * (alpha and alpha(u, v) or 1))
        end
    end
end

--- how far inside a rectangle with round corners
local function inside(u, v, w, h, r)
    local dx, dy = math.max(r - u, u - (w - r), 0), math.max(r - v, v - (h - r), 0)
    if dx > 0 and dy > 0 then return r - math.sqrt(dx * dx + dy * dy) end
    return math.min(u, v, w - u, h - v)
end

local function clamp(v) return math.max(0, math.min(1, v)) end

function Picture:round(x, y, w, h, color, radius)
    self:each(x, y, w, h, color, function(u, v) return clamp(inside(u, v, w, h, radius) + 0.5) end)
end

function Picture:outline(x, y, w, h, color, radius, thick)
    self:each(x, y, w, h, color, function(u, v)
        local d = inside(u, v, w, h, radius)
        return clamp(d + 0.5) * clamp(thick - d + 0.5)
    end)
end

function Picture:text(t)
    local font, s = self.font, t.size / self.font.UNITS
    local width = font:width(t.text, t.size, t.bold)
    local x0 = t.align == "center" and t.x - width / 2 or t.align == "right" and t.x - width or t.x
    local soft = 0.13 / s                          -- how much the glyph's picture changes from one pixel to the next
    for at, g in font:glyphs(t.text, t.bold) do
        local left, top = x0 + at * t.size + g.left * s, t.y + g.top * s
        for py = math.floor(self.height - top), math.ceil(self.height - top + g.h * s) do
            for px = math.floor(left), math.ceil(left + g.w * s) do
                local sum = 0
                for sy = 1, 3 do
                    for sx = 1, 3 do
                        local u, v = (px + (sx - 0.5) / 3 - left) / s, (top - (self.height - py - (sy - 0.5) / 3)) / s
                        if u > 0 and v > 0 and u < g.w and v < g.h then
                            sum = sum + clamp((font:at(g.x + u, g.y + v) - 0.5) / soft * 1.5 + 0.5)
                        end
                    end
                end
                local c = t.clip
                local cx, cy = px + 0.5, self.height - py - 0.5
                if sum > 0 and (not c or cx >= c[1] and cx <= c[3] and cy >= c[2] and cy <= c[4]) then
                    self:textDot(px, py, t.color, sum / 9 * t.color[4])
                end
            end
        end
    end
end

--- pictures made of several parts side by side or above each other: drawn as one
local PARTS = { { "^gui%.dialogue_box", "dialog" }, { "^gui%.button_", "key" }, { "^gui%.3dShop_button_outline", "outline" },
                { "^gui%.sliderBar", "bar" } }

local function groupOf(slice)
    for _, p in ipairs(PARTS) do if slice:match(p[1]) then return p[2] end end
end

local SHAPES = {}

function SHAPES.dialog(self, x, y, w, h)
    -- (the texture has its shadow in it: 4 pixels to the left and above, 17 to the right, some 20 below)
    x, y, w, h = x + 4, y + 20, w - 21, h - 24
    self:round(x, y, w, h, { DARK[1], DARK[2], DARK[3], 0.97 }, 10)
    self:each(x, y, w, 56, { STRIP[1], STRIP[2], STRIP[3], 0.97 }, function(u, v) return clamp(inside(u, v, w, h, 10) + 0.5) end)
    self:each(x, y + h - 80, w, 80, { 0.05, 0.055, 0.045, 1 }, function(u, v) return v / 80 * 0.5 * clamp(inside(u, v + h - 80, w, h, 10) + 0.5) end)
end

function SHAPES.key(self, x, y, w, h, color) self:round(x, y, w, h, color, 5) end
function SHAPES.outline(self, x, y, w, h, color) self:outline(x, y, w, h, color, 6, 1.6) end
function SHAPES.bar(self, x, y, w, h, color) self:round(x, y, w, h, color, 3) end

--- an arrow to the left or to the right
local function arrow(self, d)
    local w, h = d.w, d.h
    self:each(d.x, d.y, w, h, d.color, function(u, v)
        local along = d.turned and w - u or u
        local half = h / 2 * (1 - along / w)
        return clamp(half - math.abs(v - h / 2) + 0.5)
    end)
end

function Picture:draw(list)
    local i, fades = 1, 0
    while i <= #list do
        local d = list[i]
        if d.kind == "text" then
            self:text(d)
        elseif d.color[4] > 0 and d.slice ~= "noSlice" then
            local group = groupOf(d.slice)
            if group then
                local x1, y1, x2, y2 = d.x, d.y, d.x + d.w, d.y + d.h
                -- (the parts of one element; the same part as its first one again begins the next element)
                while list[i + 1] and list[i + 1].kind == "image" and groupOf(list[i + 1].slice) == group
                        and list[i + 1].slice ~= d.slice do
                    i = i + 1
                    local e = list[i]
                    x1, y1, x2, y2 = math.min(x1, e.x), math.min(y1, e.y), math.max(x2, e.x + e.w), math.max(y2, e.y + e.h)
                end
                SHAPES[group](self, x1, y1, x2 - x1, y2 - y1, d.color)
            elseif d.slice == "gui.list_divider" then
                -- the ends of a line fade out, the left one is drawn first
                fades = fades + 1
                local first = fades % 2 == 1
                self:each(d.x, d.y, d.w, d.h, d.color, function(u) return first and u / d.w or 1 - u / d.w end)
            elseif d.slice == "gui.3dShop_arrow" then
                arrow(self, d)
            else
                self:each(d.x, d.y, d.w, d.h, d.color)
            end
        end
        i = i + 1
    end
end

function Picture:save(path, part)
    local p = part or { x = 0, y = 0, w = self.width, h = self.height }
    local row = math.floor((p.w * 3 + 3) / 4) * 4
    local out = ffi.new("uint8_t[?]", row * p.h)
    for y = 0, p.h - 1 do
        for x = 0, p.w - 1 do
            local i = ((p.y + p.h - 1 - y) * self.width + p.x + x) * 3
            for c = 0, 2 do
                local v = clamp(self.data[i + c])
                v = v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055
                out[y * row + x * 3 + 2 - c] = math.floor(v * 255 + 0.5)
            end
        end
    end
    local function int(v) return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256) end
    local f = assert(io.open(path, "wb"))
    f:write("BM", int(54 + row * p.h), int(0), int(54), int(40), int(p.w), int(p.h), string.char(1, 0, 24, 0), int(0), int(row * p.h),
            int(2835), int(2835), int(0), int(0), ffi.string(out, row * p.h))
    f:close()
end

return Picture
