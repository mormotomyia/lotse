--[[
The fields as they lie on the ground (features/field_ground.feature): work.FieldGround.
]]
local lu = require("luaunit")
local FieldGround = require("work.FieldGround")
local Places = require("order.Places")
local Thinking = require("team.Thinking")

TestFieldGround = {}

local function box(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end

--- field ground where one of `yes` is and none of `no` (polygons)
local function ground(yes, no)
    local function on(list, x, z)
        for _, p in ipairs(list or {}) do if Places.distance({ points = p }, x, z) == 0 then return true end end
        return false
    end
    return function(x, z) return on(yes, x, z) and not on(no, x, z) end
end

local function survey(yes, no, map)
    local mapFields = {}
    for id, points in pairs(map or {}) do mapFields[#mapFields + 1] = { id = id, points = points } end
    table.sort(mapFields, function(a, b) return a.id < b.id end)
    return FieldGround.survey({ size = 1024, isGround = ground(yes, no), mapFields = mapFields })
end

local function names(fields)
    local out = {}
    for i, f in ipairs(fields) do out[i] = f.name end
    return out
end

--- each corner of `points` is one of the field's outline, within `most` metres, and it has no point far from that outline
local function sameOutline(field, points, most)
    for _, p in ipairs(points) do
        local near = math.huge
        for _, q in ipairs(field.points) do near = math.min(near, math.sqrt((p.x - q.x) ^ 2 + (p.z - q.z) ^ 2)) end
        lu.assertTrue(near <= most, string.format("%.0f %.0f: %.2f m", p.x, p.z, near))
    end
    for _, q in ipairs(field.points) do
        local edge = math.huge
        for i, a in ipairs(points) do
            local b = points[i % #points + 1]
            local dx, dz = b.x - a.x, b.z - a.z
            local t = math.max(0, math.min(1, ((q.x - a.x) * dx + (q.z - a.z) * dz) / (dx * dx + dz * dz)))
            edge = math.min(edge, math.sqrt((a.x + t * dx - q.x) ^ 2 + (a.z + t * dz - q.z) ^ 2))
        end
        lu.assertTrue(edge <= most, string.format("%.1f %.1f: %.2f m off the edge", q.x, q.z, edge))
    end
end

-- Scenario: A field nobody has changed
function TestFieldGround:testAsTheMapHasIt()
    local points = box(-100, 140, -60, 80)
    local fields = survey({ points }, nil, { [12] = points })
    lu.assertEquals(names(fields), { "12" })
    local f = fields[1]
    lu.assertEquals({ f.id, f.of }, { "12", { 12 } })
    lu.assertNil(f.part)
    lu.assertAlmostEquals(f.area, 3.36, 0.01)
    lu.assertTrue(#f.points <= 8, #f.points)
    sameOutline(f, points, 1)
    lu.assertAlmostEquals(f.x, 20, 1)
    lu.assertAlmostEquals(f.z, 10, 1)
end

function TestFieldGround:testAnyShape()
    -- turned, an L, a triangle
    for _, points in ipairs({
        { { x = -100, z = 0 }, { x = 20, z = -90 }, { x = 110, z = 30 }, { x = -10, z = 120 } },
        { { x = -100, z = -100 }, { x = 20, z = -100 }, { x = 20, z = 0 }, { x = 120, z = 0 }, { x = 120, z = 130 }, { x = -100, z = 130 } },
        { { x = 0, z = -100 }, { x = 110, z = 90 }, { x = -110, z = 90 } },
    }) do
        local fields = survey({ points }, nil, { [3] = points })
        lu.assertEquals(names(fields), { "3" })
        sameOutline(fields[1], points, 2)
        lu.assertEquals(Places.distance(fields[1], fields[1].x, fields[1].z), 0)
        lu.assertIs(FieldGround.at(fields, fields[1].x, fields[1].z), fields[1])
        lu.assertNil(FieldGround.at(fields, 400, 400))
    end
end

-- Scenario: A field parted into several
function TestFieldGround:testParted()
    local whole = box(-200, 200, -300, 300)
    local fields = survey({ whole }, { box(-200, 200, 40, 50), box(90, 98, -300, 45) }, { [13] = whole })
    lu.assertEquals(names(fields), { "13a", "13b", "13c" })
    for _, f in ipairs(fields) do lu.assertTrue(f.part) end
    sameOutline(fields[1], box(-200, 90, -300, 40), 1)
    sameOutline(fields[2], box(98, 200, -300, 40), 1)
    sameOutline(fields[3], box(-200, 200, 50, 300), 1)
    lu.assertAlmostEquals(fields[3].area, 10, 0.02)
end

function TestFieldGround:testANarrowGap()
    local whole = box(-200, 200, -100, 100)
    lu.assertEquals(names(survey({ whole }, { box(10, 10.5, -100, 100) }, { [7] = whole })), { "7a", "7b" })
end

-- Scenario: Fields put together
function TestFieldGround:testPutTogether()
    local map = { box(-200, -5, -100, -5), box(5, 200, -100, -5), box(-200, -5, 5, 100), box(5, 200, 5, 100) }
    lu.assertEquals(names(survey(map, nil, map)), { "1", "2", "3", "4" })
    local fields = survey({ box(-200, 200, -100, 100) }, nil, map)
    lu.assertEquals(names(fields), { "1+2+3+4" })
    lu.assertEquals(fields[1].of, { 1, 2, 3, 4 })
    lu.assertAlmostEquals(fields[1].area, 8, 0.02)
end

-- Scenario: One part of a field goes to its neighbour
function TestFieldGround:testAPartGoesToTheNeighbour()
    local map = { [5] = box(-300, 0, -100, 100), [6] = box(10, 200, -100, 100) }
    lu.assertEquals(names(survey({ box(-300, 200, -100, 100) }, { box(-110, -100, -100, 100) }, map)), { "5", "5+6" })
end

-- Scenario: A field where the map has none
function TestFieldGround:testANewField()
    local fields = survey({ box(-300, -100, 0, 100), box(100, 250, 0, 100) }, nil, { [4] = box(-300, -100, 0, 100) })
    lu.assertEquals(names(fields), { "4", "N1" })
    lu.assertEquals(fields[2].of, {})
end

-- Scenario: What is no field
function TestFieldGround:testSpecks()
    lu.assertEquals(survey({ box(100, 125, 100, 125), box(-200, -198, -200, 200) }), {})
end

function TestFieldGround:testOthersLand()
    -- (one field on the ground; his land ends at x = 50)
    local whole = box(-200, 200, -100, 100)
    local on = ground({ whole })
    local fields = FieldGround.survey({ size = 1024, isGround = function(x, z) return x < 50 and on(x, z) end,
                                        mapFields = { { id = 1, points = box(-200, 50, -100, 100) } } })
    lu.assertEquals(names(fields), { "1" })
    sameOutline(fields[1], box(-200, 50, -100, 100), 1)
end

-- Scenario: A hut or a pole in a field
function TestFieldGround:testAHole()
    local whole = box(-200, 200, -100, 100)
    local isGround = ground({ whole }, { box(-20, 20, -20, 20), box(-150, -148, -90, 90) })
    local fields = FieldGround.survey({ size = 1024, isGround = isGround, mapFields = { { id = 9, points = whole } } })
    lu.assertEquals(names(fields), { "9" })
    sameOutline(fields[1], whole, 1)
    lu.assertTrue(isGround(fields[1].x, fields[1].z))
    -- from anywhere on it the same
    local _, _, key = FieldGround.outline(isGround, 190, 0, 512)
    local _, _, other = FieldGround.outline(isGround, -199, 99, 512)
    lu.assertEquals(key, other)
    lu.assertNil(FieldGround.outline(isGround, 0, 0, 512))
end

-- Scenario: Looking at the whole map takes many frames
function TestFieldGround:testALittleEachFrame()
    local whole, asked, most = box(-400, 400, -400, 400), 0, 0
    local on = ground({ whole }, { box(-400, 400, -5, 5) })
    local thinking = Thinking.new({ perSecond = 1e9, most = 400 })
    local job = FieldGround.start(thinking, { size = 1024, mapFields = { { id = 2, points = whole } }, isGround = function(x, z)
        asked = asked + 1
        return on(x, z)
    end })
    local frames = 0
    while not job.done do
        asked = 0
        thinking:run(0.016)
        most, frames = math.max(most, asked), frames + 1
    end
    lu.assertEquals(names(job.result[1]), { "2a", "2b" })
    lu.assertTrue(most <= 900, most)
    lu.assertTrue(frames > 10, frames)
end
