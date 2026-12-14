--[[
drive-lab - make_beside
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Writes the ready-to-watch challenges of lesson 5, the unloader beside its chopper (challenges/l5-*.json,
features/beside.feature), in the page's multi-vehicle format: the chopper H with a drawn course (Bezier anchors and the
points sampled from them as the page does), the unloader with beside = { of, side, ... } (team.Beside works out its way).

  cd drive-lab && luajit tools/make_beside.lua            writes the challenges
]]
local script = (arg and arg[0] or "tools/make_beside.lua"):gsub("\\", "/")
local LAB = (script:match("^(.*)/[^/]*$") or "."):gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path
local Json = require("Json")

local function r4(v) return math.floor(v * 10000 + 0.5) / 10000 end

--- the anchors of a course of straights { length } and arcs { radius, degrees (> 0 left) } from (0, 0) along +z
local function anchorsOf(parts)
    local x, z, yaw = 0, 0, 0
    local out = { { x = 0, z = 0, ix = 0, iz = 0 } }
    --- a cubic piece from the last anchor, handles `h` m long along the way at both ends
    local function piece(nx, nz, nyaw, h)
        local a = out[#out]
        a.ox, a.oz = r4(x + math.sin(yaw) * h), r4(z + math.cos(yaw) * h)
        x, z, yaw = nx, nz, nyaw
        out[#out + 1] = { x = r4(x), z = r4(z), ix = r4(x - math.sin(yaw) * h), iz = r4(z - math.cos(yaw) * h) }
    end
    for _, p in ipairs(parts) do
        if p.radius then
            local n = math.ceil(math.abs(p.degrees) / 40)
            local t = math.rad(p.degrees) / n
            for _ = 1, n do
                local chord = 2 * p.radius * math.sin(math.abs(t) / 2)
                piece(x + math.sin(yaw + t / 2) * chord, z + math.cos(yaw + t / 2) * chord, yaw + t,
                      4 / 3 * math.tan(math.abs(t) / 4) * p.radius)
            end
        else
            piece(x + math.sin(yaw) * p[1], z + math.cos(yaw) * p[1], yaw, p[1] / 3)
        end
    end
    local e = out[#out]
    e.ox, e.oz = e.x, e.z
    return out
end

--- the page's function sample (web/index.html)
local function sample(a)
    local out = { { x = a[1].x, z = a[1].z } }
    for i = 2, #a do
        local p0, p3 = a[i - 1], a[i]
        local n = math.max(8, math.ceil(math.sqrt((p3.x - p0.x) ^ 2 + (p3.z - p0.z) ^ 2) / 0.5))
        for k = 1, n do
            local t, u = k / n, 1 - k / n
            out[#out + 1] = { x = r4(u * u * u * p0.x + 3 * u * u * t * p0.ox + 3 * u * t * t * p3.ix + t * t * t * p3.x),
                              z = r4(u * u * u * p0.z + 3 * u * u * t * p0.oz + 3 * u * t * t * p3.iz + t * t * t * p3.z) }
        end
    end
    return out
end

local KMH = 1 / 3.6
local function chopper(parts, kmh, maxTime, extra)
    local anchors = anchorsOf(parts)
    local section = { reverse = false, anchors = anchors, points = sample(anchors) }
    local v = { name = "H", color = "#2e7d32", vehicle = "chopper", drawn = { section }, sections = { section },
                speed = r4(kmh * KMH), reverseSpeed = 1.5, startDelay = 0, waypoints = {},
                limits = { lateral = 0.3, maxTime = maxTime } }
    for k, val in pairs(extra or {}) do v[k] = val end
    return v
end
local function unloader(tractor, trailer, beside, maxTime, extra)
    beside.of = "H"
    local v = { name = "A", color = "#1f6fd1", vehicle = "rig", tractor = tractor, trailer = trailer, beside = beside,
                drawn = {}, sections = {}, speed = 3, reverseSpeed = 1.5, startDelay = 0, waypoints = {},
                limits = { lateral = 0.3, maxTime = maxTime } }
    for k, val in pairs(extra or {}) do v[k] = val end
    return v
end

local S_BEND = { { 50 }, { radius = 25, degrees = -80 }, { 25 }, { radius = 25, degrees = 80 }, { 50 } }
local CHECKED = " Geprüft: Das Rohr trifft den Wagen an jedem Meter, den der Häcksler erntet; Regel A; keine Berührung."

local CHALLENGES = {
    ["l5-1-nebeneinander"] = { maxTime = 110, text = "Gerade, 250 m mit 10 km/h. Der Abfahrer (Fendt 1050 + Cargos 750) "
            .. "fährt links neben dem Häcksler. Das Spiel zielt mit dem Rohr erst vorn in den Wagen und mit dem Füllen "
            .. "nach hinten, deshalb schiebt sich der Abfahrer beim Laden langsam nach vorn.",
        function(T) return chopper({ { 250 } }, 10, T),
            unloader("fendt1050", "cargos750", { side = "left", litresPerMetre = 165 }, T) end },
    ["l5-2-kurven"] = { maxTime = 85, text = "Rechts- und Linkskurve mit 25 m Radius. In der ersten Kurve ist der "
            .. "Abfahrer außen und fährt schneller als der Häcksler, in der zweiten innen und langsamer.",
        function(T) return chopper(S_BEND, 10, T),
            unloader("fendt1050", "cargos750", { side = "left", litresPerMetre = 100 }, T) end },
    ["l5-3-einholen"] = { maxTime = 90, text = "Der Abfahrer startet 60 m hinter seinem Platz. Der Häcksler wartet und "
            .. "erntet erst, wenn das Rohr den Wagen trifft. Der Abfahrer holt zügig auf (höchstens 40 km/h) und bremst "
            .. "rechtzeitig auf das Tempo des Häckslers ab.",
        function(T) return chopper({ { 180 } }, 10, T),
            unloader("fendt930", "cargos750", { side = "left", behind = 60, litresPerMetre = 100 }, T) end },
    ["l5-4-anhalten"] = { maxTime = 125, text = "Erst hält der Häcksler 10 s an (bei 20 s): Der Abfahrer bleibt neben ihm "
            .. "stehen. Dann wird der Abfahrer 15 s aufgehalten (bei 45 s): Der Häcksler hält an, bevor der Wagen aus der "
            .. "Reichweite des Rohrs ist, und fährt weiter, wenn der Abfahrer wieder kommt.",
        function(T) return chopper({ { 220 } }, 10, T, { hold = { from = 20, to = 30 } }),
            unloader("fendt1050", "cargos750", { side = "right", litresPerMetre = 100 }, T,
                     { hold = { from = 45, to = 60 } }) end },
    ["l5-5-schnell"] = { maxTime = 70, text = "Der Häcksler erntet mit 20 km/h, auch durch die Kurven. Der Abfahrer hält "
            .. "mit, der Häcksler muss seinetwegen nie langsamer werden.",
        function(T) return chopper({ { 100 }, { radius = 45, degrees = 60 }, { 60 }, { radius = 45, degrees = -60 }, { 80 } }, 20, T),
            unloader("axion960", "cargos760", { side = "right", litresPerMetre = 100 }, T) end },
    ["l5-6-breites-Gebiss"] = { maxTime = 90, text = "Häcksler mit 10,5 m breitem Gebiss (wie dein ORBIS 10500): Der "
            .. "Abfahrer (Axion 960 + Cargos 760) fährt weiter außen, zwischen Gebiss und Wagen bleibt über 1 m Luft.",
        function(T) return chopper(S_BEND, 10, T, { headerWidth = 10.5 }),
            unloader("axion960", "cargos760", { side = "left", litresPerMetre = 140 }, T) end },
}

--- a field of maize in a spiral or a bed (features/field_pattern.feature), more than two wagons full of it: the second
--- unloader takes over where the first one's wagon is full (features/change_wagons.feature), the full one unloads and
--- comes back (features/silo_trips.feature)
local FIELDS = {
    ["l5-7-spirale-abladen"] = { pattern = "spiral", across = 120, length = 130, text = "Ein ganzes Feld, 120 x 130 m Mais, "
            .. "3,5 Wagen voll. Der volle Wagen fährt zum Hof, lädt ab und kommt leer zurück. Er fährt nicht hinterher, "
            .. "sondern dahin, wo der Häcksler gleich vorbeikommt, wartet neben der Spur und reiht sich hinter dem anderen ein." },
    ["l5-8-beet-abladen"] = { pattern = "bed", across = 45, length = 260, text = "Ein Beet, 45 x 260 m, 2,6 Wagen voll. Der "
            .. "Wechsel mitten in der Reihe, der volle fährt zum Hof, lädt ab und kommt leer zurück." },
    ["l5-9-drei-abfahrer"] = { pattern = "spiral", across = 200, length = 220, unloaders = 3, unload = 120, maxTime = 5000,
            text = "Ein großes Feld, 200 x 220 m, mit drei Abfahrern. Abladen dauert 2 Minuten. Oft fährt einer voll hinaus, "
            .. "während ein anderer leer hereinkommt: Jeder kennt den Weg des anderen, sie kommen sich nicht in die Quere." },
    -- (by a road of the savegame3 snapshot, 45 m off it: features/silo_by_road.feature)
    ["l5-12-silo-strasse"] = { pattern = "spiral", across = 120, length = 130, unload = 170, maxTime = 2500, silo = "Silage-1",
            network = "networks/savegame3-snapshot.xml", at = { x = 1056.25, z = -1464.5, yaw = 0 }, text = "Ein Feld an einer "
            .. "Straße im echten Netz (savegame3). Der volle fährt aus dem Tor auf die Straße, zum Silo-Marker Silage-1, lädt "
            .. "dort ab (knapp 3 Minuten) und kommt auf der Straße zurück. Auf der Straße gilt die Vorfahrt des Netzes, im Feld "
            .. "sagt der Trupp, wo es langgeht; seinen Platz dort bekommt der leere schon unterwegs." },
}
for name, f in pairs(FIELDS) do
    local vehicles = { { name = "H", color = "#2e7d32", vehicle = "chopper", headerWidth = 7.5, speed = r4(10 * KMH), sections = {} } }
    for i = 1, f.unloaders or 2 do
        vehicles[1 + i] = { name = ("ABC"):sub(i, i), color = ({ "#1f6fd1", "#d1651f", "#7b3fb5" })[i], vehicle = "rig",
                            tractor = "fendt1050", trailer = "cargos750", beside = { of = "H" }, sections = {} }
    end
    local file = assert(io.open(LAB .. "/challenges/" .. name .. ".json", "wb"))
    file:write(Json.encode({
        field = { pattern = f.pattern, across = f.across, length = f.length, width = 7.5, headland = 22.5, strip = 4,
                  litresPerSquareMetre = 10, unload = f.unload or 20, silo = f.silo, at = f.at,
                  gate = not f.silo and { x = 3.75 - f.across / 2, z = -26.5, yaw = r4(math.pi) } or nil },
        vehicles = vehicles, network = f.network,
        maxTime = f.maxTime or 1500, obstacles = {}, gap = 1,
        description = f.text .. " Geprüft: aller Mais landet im Wagen, niemand fährt durch stehenden Mais, niemand berührt "
                .. "einen anderen, Abstand nach Regel A, niemand verlässt den Grasstreifen." }), "\n")
    file:close()
    print("wrote " .. name)
end

--- several choppers, a bed each, the unloaders one pool (features/several_choppers.feature)
local SEVERAL = {
    ["l5-10-zwei-haecksler"] = { choppers = 2, unloaders = 5, across = 120, length = 200, text = "Zwei Häcksler, jeder in seinem "
            .. "Beet, 120 x 200 m, fünf Abfahrer in einem Pool. Beim ersten Schnitt zwischen den Beeten fahren die Abfahrer "
            .. "hinter dem Häcksler. Ein leerer fährt zu dem Häcksler, dessen Wagen als Nächstes voll ist." },
    ["l5-11-drei-haecksler"] = { choppers = 3, unloaders = 9, across = 200, length = 600, text = "Drei Häcksler auf 600 x 200 m, "
            .. "neun Abfahrer in einem Pool. Ist ein Wagen mitten in der Gasse zwischen zwei Beeten voll, hält der Häcksler kurz, "
            .. "der leere fährt am vollen vorbei, der volle fährt hinterher bis ans Ende und dort vom Feld." },
}
for name, f in pairs(SEVERAL) do
    local vehicles = {}
    for c = 1, f.choppers do
        vehicles[c] = { name = "H" .. c, vehicle = "chopper", headerWidth = 7.5, speed = r4(10 * KMH), bed = c, sections = {} }
    end
    for i = 1, f.unloaders do
        vehicles[#vehicles + 1] = { name = string.char(64 + i), vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
                                    beside = { of = "H" .. ((i - 1) % f.choppers + 1) }, sections = {} }
    end
    local file = assert(io.open(LAB .. "/challenges/" .. name .. ".json", "wb"))
    file:write(Json.encode({
        field = { beds = f.choppers, across = f.across, length = f.length, width = 7.5, headland = 22.5, strip = 4,
                  litresPerSquareMetre = 10, unload = 30, gate = { x = 3.75 - f.across / 2, z = -26.5, yaw = r4(math.pi) } },
        vehicles = vehicles, maxTime = 6000, obstacles = {}, gap = 1,
        description = f.text .. " Geprüft: aller Mais landet im Wagen, niemand fährt durch stehenden Mais, niemand berührt "
                .. "einen anderen, Abstand nach Regel A (nur beim Laden hinter dem Häcksler sind es 3,5 m), niemand verlässt "
                .. "den Grasstreifen." }), "\n")
    file:close()
    print("wrote " .. name)
end

for name, c in pairs(CHALLENGES) do
    local h, a = c[1](c.maxTime)
    local f = assert(io.open(LAB .. "/challenges/" .. name .. ".json", "wb"))
    f:write(Json.encode({ vehicles = { h, a }, obstacles = {}, gap = 1, description = c.text .. CHECKED }), "\n")
    f:close()
    print("wrote " .. name)
end
