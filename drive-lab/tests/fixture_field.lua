--[[
A chopper and its unloaders over a whole field with a gate, for the tests of lesson 5 (change_wagons.feature,
silo_trips.feature). Each run is driven once and kept.
field(pattern, across, length, side of the gate, more (field's values; unloaders: how many, 2), maxTime) -> Lab's result
]]
local lu = require("luaunit")
local Lab = require("Lab")

local F = { CHOPPER = 10 / 3.6 }

--- the gate in the middle of a side of the field, at the outer edge of the strip, facing out
function F.gateAt(field, side)
    local x1, out = field.width / 2, field.headland + field.strip
    local x0 = x1 - field.across
    local mx, mz = (x0 + x1) / 2, field.length / 2
    if side == "near" then return { x = mx, z = -out, yaw = math.pi } end
    if side == "far" then return { x = mx, z = field.length + out, yaw = 0 } end
    if side == "left" then return { x = x1 + out, z = mz, yaw = math.pi / 2 } end
    return { x = x0 - out, z = mz, yaw = -math.pi / 2 }
end

local runs = {}
function F.drive(pattern, across, length, side, more, maxTime)
    local key = { pattern, across, length, side }
    for _, k in ipairs({ "expected", "rows", "unload", "unloaders" }) do key[#key + 1] = k .. tostring(more and more[k]) end
    key = table.concat(key, " ")
    if runs[key] then return runs[key] end
    local field = { pattern = pattern, across = across, length = length, width = 7.5, headland = 22.5, strip = 4,
                    litresPerSquareMetre = 10 }
    for k, v in pairs(more or {}) do field[k] = v end
    field.gate = F.gateAt(field, side)
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = F.CHOPPER } }
    for i = 1, field.unloaders or 2 do
        vehicles[1 + i] = { name = string.sub("ABC", i, i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                            beside = { of = "H" } }
    end
    runs[key] = Lab.runMany({ field = field, vehicles = vehicles, maxTime = maxTime or 1500 })
    return runs[key]
end

--- one chopper in the second of two beds 60 m wide: its first cut runs up along the first one, that stands all the time
--- more: field's values (rows: how many passes), fills: how full each unloader is at the start
function F.beds(length, side, fills, more, maxTime)
    local key = { "beds", length, side, table.concat(fills or {}, " ") }
    for _, k in ipairs({ "expected", "rows", "unload" }) do key[#key + 1] = k .. tostring(more and more[k]) end
    key = table.concat(key, " ")
    if runs[key] then return runs[key] end
    local field = { beds = 2, across = 120, length = length, width = 7.5, headland = 22.5, strip = 4,
                    litresPerSquareMetre = 10, unload = 20 }
    for k, v in pairs(more or {}) do field[k] = v end
    field.gate = F.gateAt(field, side)
    local vehicles = { { name = "H", vehicle = "chopper", headerWidth = 7.5, speed = F.CHOPPER, bed = 2 } }
    for i = 1, 2 do
        vehicles[1 + i] = { name = string.sub("AB", i, i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                            beside = { of = "H", fill = fills and fills[i] or 0 } }
    end
    runs[key] = Lab.runMany({ field = field, vehicles = vehicles, maxTime = maxTime or 1500 })
    return runs[key]
end

--- n choppers, a bed each, and one pool of unloaders (the first two of each chopper set off with it)
function F.severalChoppers(n, across, length, side, unloaders, more, maxTime)
    local key = { "several", n, across, length, side, unloaders }
    for _, k in ipairs({ "expected", "rows", "unload" }) do key[#key + 1] = k .. tostring(more and more[k]) end
    key = table.concat(key, " ")
    if runs[key] then return runs[key] end
    local field = { beds = n, across = across, length = length, width = 7.5, headland = 22.5, strip = 4,
                    litresPerSquareMetre = 10, unload = 20 }
    for k, v in pairs(more or {}) do field[k] = v end
    field.gate = F.gateAt(field, side)
    local vehicles = {}
    for c = 1, n do
        vehicles[c] = { name = "H" .. c, vehicle = "chopper", headerWidth = 7.5, speed = F.CHOPPER, bed = c }
    end
    for i = 1, unloaders do
        vehicles[n + i] = { name = string.char(64 + i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                            beside = { of = "H" .. ((i - 1) % n + 1) } }
    end
    runs[key] = Lab.runMany({ field = field, vehicles = vehicles, maxTime = maxTime or 6000 })
    return runs[key]
end

--- nothing lost, nobody where he must not be (the lab's failures); all of it into the wagons
function F.assertAllInTheWagons(r, name)
    name = (name or "") .. ": "
    lu.assertEquals(name .. table.concat(r.failures, "; "), name)
    lu.assertTrue(r.finished, name)
    lu.assertTrue(r.field.harvested >= 0.995, name .. "harvested " .. r.field.harvested)
    lu.assertEquals(r.field.drivenDown, 0)
    lu.assertEquals(#r.metrics.breaches, 0)
    local m2 = 0
    for _, p in ipairs(r.field.passes) do m2 = m2 + p.length * p.width end
    local litres = 0
    for _, v in ipairs(r.vehicles) do
        if v.metrics.beside then
            lu.assertEquals(v.metrics.beside.lost, 0)
            litres = litres + v.metrics.beside.loaded
        end
    end
    lu.assertAlmostEquals(litres, m2 * 10 * r.field.harvested, 100)
end

return F
