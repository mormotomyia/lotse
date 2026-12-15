--[[
A field of the map as the crews need it (features/field_in_game.feature): work.FieldShape.
]]
local lu = require("luaunit")
local FieldShape = require("work.FieldShape")
local Thinking = require("team.Thinking")

TestFieldShape = {}

--- a polygon given round (0, 0), across to the left and along, put on the map at (x, z), turned by yaw
local function onMap(list, x, z, yaw)
    local out, s, c = {}, math.sin(yaw), math.cos(yaw)
    for i, p in ipairs(list) do out[i] = { x = x + p[1] * c + p[2] * s, z = z - p[1] * s + p[2] * c } end
    return out
end

local function sameDirection(a, b) return math.abs(math.sin(a - b)) < 1e-3 end

function TestFieldShape:testARectangleAnywhere()
    for _, yaw in ipairs({ 0, 0.4, 1.3, 2.5, -3 }) do
        local r = assert(FieldShape.rectangle(onMap({ { -60, -100 }, { 60, -100 }, { 60, 100 }, { -60, 100 } }, 500, -300, yaw)))
        lu.assertAlmostEquals(r.x, 500, 1e-6)
        lu.assertAlmostEquals(r.z, -300, 1e-6)
        lu.assertAlmostEquals(r.across, 120, 1e-6)
        lu.assertAlmostEquals(r.length, 200, 1e-6)
        lu.assertTrue(sameDirection(r.yaw, yaw), yaw .. " " .. r.yaw)
    end
end

function TestFieldShape:testACrookedOneIsTakenSmaller()
    -- one long side comes in by 3 m in the middle
    local r = assert(FieldShape.rectangle(onMap({ { -60, -100 }, { 60, -100 }, { 57, 0 }, { 60, 100 }, { -60, 100 } }, 10, 20, 0.7)))
    lu.assertTrue(r.across < 117.2 and r.across > 116.9, r.across)
    lu.assertAlmostEquals(r.length, 200, 0.1)
end

function TestFieldShape:testARoundedCorner()
    local list = { { -60, -100 }, { 60, -100 }, { -60, 100 } }
    for a = 0, 90, 10 do
        table.insert(list, #list, { 35 + 25 * math.cos(math.rad(a)), 75 + 25 * math.sin(math.rad(a)) })
    end
    local r = assert(FieldShape.rectangle(onMap(list, 0, 0, 1)))
    lu.assertTrue(r.across > 119 and r.length > 199, r.across .. " " .. r.length)
end

function TestFieldShape:testWhatIsNoRectangle()
    local function why(list, pattern, code)
        local r, text, what = FieldShape.rectangle(onMap(list, 5, 5, 0.3))
        lu.assertNil(r)
        lu.assertStrContains(text, pattern)
        lu.assertEquals(what, code)
    end
    why({ { -60, -100 }, { 60, -100 }, { 60, 0 }, { 0, 0 }, { 0, 100 }, { -60, 100 } }, "not a rectangle: its edge comes in by", "notRectangular")
    why({ { -100, -100 }, { 100, -100 }, { 0, 100 } }, "not a rectangle", "notRectangular")
    why({ { -100, -100 }, { 100, -100 }, { 100, 80 }, { 80, 100 }, { -100, 100 } }, "a corner is missing by 14 m", "notRectangular")
    why({ { -20, -100 }, { 20, -100 }, { 20, 100 }, { -20, 100 } }, "too small: 40 m wide", "tooSmall")
end

--- crop on a 120 m x 200 m field in its own frame, as a function of the map; cut(u, v): is it cut there
local rect = { x = 300, z = 100, yaw = 0.6, across = 120, length = 200 }
local function crop(cut)
    local s, c = math.sin(rect.yaw), math.cos(rect.yaw)
    return function(x, z)
        local dx, dz = x - rect.x, z - rect.z
        local u, v = dx * c - dz * s, dx * s + dz * c
        return math.abs(u) < 60 and math.abs(v) < 100 and not cut(u, v)
    end
end
local function block(u0, u1, v0, v1) return function(u, v) return u < u0 or u > u1 or v < v0 or v > v1 end end

local function assertBlock(s, u0, u1, v0, v1)
    lu.assertTrue(math.abs(s.u0 - u0) <= 0.5 and math.abs(s.u1 - u1) <= 0.5 and math.abs(s.v0 - v0) <= 0.5 and math.abs(s.v1 - v1) <= 0.5,
                  string.format("%.1f %.1f %.1f %.1f", s.u0, s.u1, s.v0, s.v1))
end

function TestFieldShape:testWhatStands()
    local s = FieldShape.look(rect, crop(block(-37.5, 37.5, -77.5, 77.5)))
    assertBlock(s, -37.5, 37.5, -77.5, 77.5)
    lu.assertTrue(s.looks < 2000, s.looks)
    -- and more of it on one side
    assertBlock(FieldShape.look(rect, crop(block(-37.5, 22.5, -77.5, 62.5))), -37.5, 22.5, -77.5, 62.5)
end

function TestFieldShape:testHalfARowIsCut()
    -- the row on the left is cut as far as the middle: it still stands as a whole
    local whole = block(-37.5, 37.5, -77.5, 77.5)
    local s = FieldShape.look(rect, crop(function(u, v) return whole(u, v) or u > 30 and v < 40 end))
    assertBlock(s, -37.5, 37.5, -77.5, 77.5)
end

function TestFieldShape:testAStripLeftByItself()
    local whole = block(-37.5, 37.5, -77.5, 77.5)
    local s = FieldShape.look(rect, crop(function(u, v) return whole(u, v) and not (u > 45 and u < 46) end))
    assertBlock(s, -37.5, 37.5, -77.5, 77.5)
end

function TestFieldShape:testTheRestInTheMiddle()
    assertBlock(FieldShape.look(rect, crop(block(-4, 7, -20, 20))), -4, 7, -20, 20)
end

function TestFieldShape:testNothingStands()
    local s = FieldShape.look(rect, crop(function() return true end))
    lu.assertNil(s)
    local _, why, code = FieldShape.headland(rect, s, 4)
    lu.assertEquals({ why, code }, { "nothing stands on the field any more", "nothingStands" })
end

function TestFieldShape:testTheHeadlandStillStands()
    -- nothing cut: the chopper cuts the headland itself
    local s = FieldShape.look(rect, crop(function() return false end))
    lu.assertEquals(FieldShape.headland(rect, s, 0), 0)
    -- a part of it cut
    s = FieldShape.look(rect, crop(block(-50, 50, -90, 90)))
    local cut, why, code = FieldShape.headland(rect, s, 0)
    lu.assertNil(cut)
    lu.assertEquals({ why, code }, { "the headland has to be cut first: 22 m round the field, 10 m are", "headlandStands" })
    s = FieldShape.look(rect, crop(block(-37.5, 37.5, -77.5, 70)))
    lu.assertTrue(FieldShape.headland(rect, s, 0) >= 22)
    -- beside a way it may drive on a narrower one is enough
    s = FieldShape.look(rect, crop(block(-41, 41, -81, 81)))
    lu.assertNil((FieldShape.headland(rect, s, 0)))
    lu.assertAlmostEquals(FieldShape.headland(rect, s, 4), 19, 0.5)
end

function TestFieldShape:testWhatMayBeDrivenOnBeyondTheEdge()
    local asked = 0
    local function strip(tree)
        return FieldShape.strip(rect, function(x, z, yaw, long, deep)
            asked = asked + 1
            local u, v = FieldShape.seenFrom({ x = rect.x, z = rect.z, yaw = rect.yaw }, x, z)
            local outside = math.max(math.abs(u) - 60, math.abs(v) - 100)
            lu.assertTrue(outside > 0 and outside < 4)
            if not tree then return true end
            local du, dv = FieldShape.seenFrom({ x = x, z = z, yaw = yaw }, tree.x, tree.z)
            return math.abs(dv) > long / 2 or math.abs(du) > deep / 2
        end)
    end
    lu.assertEquals(strip(), 4)
    lu.assertTrue(asked < 600, asked)
    -- a tree beyond a long side, one beyond a short one
    local x, z = FieldShape.onMap({ x = rect.x, z = rect.z, yaw = rect.yaw }, 62.5, 30)
    lu.assertEquals(strip({ x = x, z = z }), 2)
    x, z = FieldShape.onMap({ x = rect.x, z = rect.z, yaw = rect.yaw }, -20, -100.5)
    lu.assertEquals(strip({ x = x, z = z }), 0)
end

function TestFieldShape:testAllOfItTogether()
    local points = onMap({ { -60, -100 }, { 60, -100 }, { 60, 100 }, { -60, 100 } }, rect.x, rect.z, rect.yaw)
    local map = { points = points, stands = crop(block(-37.5, 37.5, -77.5, 77.5)), isFree = function() return true end, width = 7.5, litres = 12,
                  from = points[1] }
    local f = assert(FieldShape.of(map))
    lu.assertAlmostEquals(f.headland, 22.5, 0.5)
    lu.assertEquals({ f.strip, f.width, f.litresPerSquareMetre }, { 4, 7.5, 12 })
    lu.assertAlmostEquals(math.min(f.across, f.length), 75, 1)
    -- told that more rounds are cut
    map.roundsCut = 4
    lu.assertAlmostEquals(assert(FieldShape.of(map)).headland, 30, 1e-6)
    -- nothing cut: all of it, the chopper cuts the headland itself (team.Headland), open ground round it
    map.roundsCut, map.stands = nil, crop(function() return false end)
    f = assert(FieldShape.of(map))
    lu.assertEquals({ f.roundsCut, f.headland, f.strip, f.openAround }, { 0, 0, 4, 20 })
    lu.assertAlmostEquals(math.min(f.across, f.length), 120, 0.5)
    lu.assertAlmostEquals(math.max(f.across, f.length), 200, 0.5)
    -- and when the player says so
    map.roundsCut, map.stands = 0, crop(block(-37.5, 37.5, -77.5, 77.5))
    f = assert(FieldShape.of(map))
    lu.assertEquals(f.roundsCut, 0)
    -- a part of the headland cut
    map.roundsCut, map.stands = nil, crop(block(-50, 50, -90, 90))
    local _, why, code = FieldShape.of(map)
    lu.assertEquals({ why, code }, { "the headland has to be cut first: 18 m round the field, 10 m are", "headlandStands" })
end

--- 20 m beyond the strip all round nothing in the way: open ground (features/headland.feature); a tree there: none
function TestFieldShape:testOpenGroundRoundIt()
    lu.assertEquals(FieldShape.open(rect, function() return true end, 4), 20)
    local asked = 0
    local function tree(x, z, yaw, long, deep)
        asked = asked + 1
        local u, v = FieldShape.seenFrom({ x = rect.x, z = rect.z, yaw = rect.yaw }, x, z)
        local outside = math.max(math.abs(u) - 60, math.abs(v) - 100)
        lu.assertTrue(outside > 4 and outside < 24)
        local tu, tv = 60 + 4 + 12, 30
        local tx, tz = FieldShape.onMap({ x = rect.x, z = rect.z, yaw = rect.yaw }, tu, tv)
        local du, dv = FieldShape.seenFrom({ x = x, z = z, yaw = yaw }, tx, tz)
        return math.abs(dv) > long / 2 or math.abs(du) > deep / 2
    end
    lu.assertNil(FieldShape.open(rect, tree, 4))
    lu.assertTrue(asked < 120, asked)
end

function TestFieldShape:testALittleEachFrame()
    local thinking, asked, most, frames = Thinking.new(), 0, 0, 0
    local stands = crop(block(-37.5, 37.5, -77.5, 77.5))
    local job = thinking:start(function() return FieldShape.look(rect, function(x, z) asked = asked + 1; return stands(x, z) end) end)
    while not job.done do
        local before = asked
        thinking:run(1 / 20)
        most, frames = math.max(most, asked - before), frames + 1
    end
    lu.assertTrue(most <= 150, most)
    lu.assertTrue(frames > 3 and frames < 40, frames)
    assertBlock(job.result[1], -37.5, 37.5, -77.5, 77.5)
end

function TestFieldShape:testItBeginsAtTheNearestCorner()
    local standing = { u0 = -37.5, u1 = 37.5, v0 = -77.5, v1 = 77.5 }
    local at = { x = rect.x, z = rect.z, yaw = rect.yaw }
    for _, corner in ipairs({ { 45, -85, 75, 155, 0 }, { 45, 85, 155, 75, -math.pi / 2 }, { -45, 85, 75, 155, math.pi }, { -45, -85, 155, 75, math.pi / 2 } }) do
        local x, z = FieldShape.onMap(at, corner[1], corner[2])
        local f = FieldShape.field(rect, standing, { width = 7.5, headland = 22.5, strip = 4, litres = 10, from = { x = x, z = z } })
        lu.assertAlmostEquals(f.across, corner[3], 1e-9)
        lu.assertAlmostEquals(f.length, corner[4], 1e-9)
        lu.assertAlmostEquals(math.cos(f.at.yaw - rect.yaw - corner[5]), 1, 1e-9)
        -- the first row's middle: half a header within the crop, where it begins
        local u, v = FieldShape.seenFrom(at, f.at.x, f.at.z)
        lu.assertAlmostEquals(math.min(37.5 - math.abs(u), 77.5 - math.abs(v)), 0, 1e-9)
        lu.assertAlmostEquals(math.max(37.5 - math.abs(u), 77.5 - math.abs(v)), 3.75, 1e-9)
        lu.assertTrue((u - corner[1]) ^ 2 + (v - corner[2]) ^ 2 < 15 ^ 2)
        -- the rest of the crop is on its right (the field's frame: towards -x), ahead of it
        local mx, mz = FieldShape.seenFrom(f.at, rect.x, rect.z)
        lu.assertAlmostEquals(mx, 3.75 - f.across / 2, 1e-9)
        lu.assertAlmostEquals(mz, f.length / 2, 1e-9)
        lu.assertEquals({ f.pattern, f.width, f.headland, f.strip, f.litresPerSquareMetre }, { "spiral", 7.5, 22.5, 4, 10 })
    end
end
