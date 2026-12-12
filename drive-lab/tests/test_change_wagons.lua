--[[
Lesson 5, the fifth part: the wagon at the pipe is full, the next one takes over (features/change_wagons.feature).
team.Changes says where (tests/test_changes.lua), team.Rows works out the ways, the full one's off the field too,
team.RowTeam who may go how fast; the lab judges what lands in which wagon and who drives where.
]]
local lu = require("luaunit")
local Lab = require("Lab")

local CHOPPER = 10 / 3.6

--- the gate in the middle of a side of the field, at the outer edge of the strip, facing out
local function gateAt(field, side)
    local x1, out = field.width / 2, field.headland + field.strip
    local x0 = x1 - field.across
    local mx, mz = (x0 + x1) / 2, field.length / 2
    if side == "near" then return { x = mx, z = -out, yaw = math.pi } end
    if side == "far" then return { x = mx, z = field.length + out, yaw = 0 } end
    if side == "left" then return { x = x1 + out, z = mz, yaw = math.pi / 2 } end
    return { x = x0 - out, z = mz, yaw = -math.pi / 2 }
end

local runs = {}
local function drive(pattern, across, length, side, more)
    local key = table.concat({ pattern, across, length, side, more and more.expected or "" }, " ")
    if runs[key] then return runs[key] end
    local field = { pattern = pattern, across = across, length = length, width = 7.5, headland = 22.5, strip = 4,
                    litresPerSquareMetre = 10 }
    for k, v in pairs(more or {}) do field[k] = v end
    field.gate = gateAt(field, side)
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = CHOPPER } }
    for i = 1, 2 do
        vehicles[1 + i] = { name = string.sub("AB", i, i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                            beside = { of = "H" } }
    end
    runs[key] = Lab.runMany({ field = field, vehicles = vehicles, maxTime = 1500 })
    return runs[key]
end
local function longBed() return drive("bed", 45, 200, "near", { rows = 5 }) end
local function wholeBed() return drive("bed", 45, 170, "near") end
local function spiral() return drive("spiral", 80, 90, "near") end

--- nothing lost, nobody where he must not be (the lab's failures); all of it in the two wagons
local function assertAllInTheWagons(r)
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
    lu.assertTrue(r.field.harvested >= 0.995, "harvested " .. r.field.harvested)
    lu.assertEquals(r.field.drivenDown, 0)
    lu.assertEquals(#r.metrics.breaches, 0)
    local m2 = 0
    for _, p in ipairs(r.field.passes) do m2 = m2 + p.length * p.width end
    local litres = 0
    for i = 2, 3 do
        lu.assertEquals(r.vehicles[i].metrics.beside.lost, 0)
        litres = litres + r.vehicles[i].metrics.beside.fill * 44500
    end
    lu.assertAlmostEquals(litres, m2 * 10 * r.field.harvested, 100)
end

--- the first moment B gets maize: the sample's index
local function takesOver(r)
    for i, s in ipairs(r.vehicles[3].samples) do if s.pipe.fill > 0 then return i end end
end

TestChangeWagons = {}

function TestChangeWagons:testInALongRowTheChopperHarvestsOn()
    local r = longBed()
    assertAllInTheWagons(r)
    local at = takesOver(r)
    lu.assertNotNil(at, "the second one never got any")
    local h = r.vehicles[1].samples
    lu.assertNotNil(h[at].row)
    lu.assertTrue(r.vehicles[2].metrics.beside.fill >= 0.9, "A left " .. r.vehicles[2].metrics.beside.fill .. " full")
    -- half a minute before and a quarter after: in the same row and at full speed
    for i = at - 150, at + 75 do
        if h[i].row == h[at].row and h[i].cutTo > 10 then
            lu.assertTrue(h[i].speed > 0.97 * CHOPPER, string.format("%.2f m/s at %.1f s", h[i].speed, h[i].t))
        end
    end
    lu.assertEquals(h[at - 20].row, h[at + 20].row)
end

function TestChangeWagons:testTheWholeBedIsInTheWagons()
    assertAllInTheWagons(wholeBed())
end

function TestChangeWagons:testWhereTheSidesAreShortTheyChangeAtACorner()
    local r = spiral()
    assertAllInTheWagons(r)
    local at = takesOver(r)
    lu.assertNotNil(at)
    -- the chopper came round the corner just before
    lu.assertTrue(r.vehicles[1].samples[at].cutTo < 2, "cut to " .. tostring(r.vehicles[1].samples[at].cutTo))
    lu.assertTrue(r.vehicles[2].metrics.beside.fill >= 0.8)
end

function TestChangeWagons:testTheFullOneDrivesOutOfTheGate()
    for _, side in ipairs({ "near", "far", "left", "right" }) do
        for _, r in ipairs({ drive("bed", 45, 200, side, { rows = 5 }), drive("spiral", 80, 90, side) }) do
            lu.assertEquals(side .. ": " .. table.concat(r.failures, "; "), side .. ": ")
            local s, G = r.vehicles[2].samples, r.field.gate
            local e = s[#s]
            -- the whole rig beyond the gate, on the road
            lu.assertTrue((e.tx - G.x) * math.sin(G.yaw) + (e.tz - G.z) * math.cos(G.yaw) > 5, side)
            lu.assertTrue(math.abs((e.x - G.x) * math.cos(G.yaw) - (e.z - G.z) * math.sin(G.yaw)) < 1, side)
        end
    end
end

function TestChangeWagons:testMoreMaizeThanExpected()
    local r = drive("bed", 45, 250, "near", { rows = 4, expected = 10 / 1.12 })
    assertAllInTheWagons(r)
    lu.assertTrue(r.vehicles[2].metrics.beside.fill > 0.99)
end
