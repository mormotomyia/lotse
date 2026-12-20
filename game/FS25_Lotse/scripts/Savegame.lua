--[[
FS25_Lotse - Savegame
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The order and the names (order.Desk: desk:saved()), and the destinations made for the fields (saved.targets: Lotse.FieldTargets),
in a file of their own in the savegame's folder, FS25_Lotse.xml.
drive-lab/tests/test_game_windows.lua.

  Savegame.save(folder, saved)        Savegame.load(folder) -> saved, or nil: there is none
]]

local Savegame = {}
Lotse.Savegame = Savegame

local FILE, ROOT = "/FS25_Lotse.xml", "lotse"
local VERSION = 1

function Savegame.save(folder, saved)
    local xml = createXMLFile("LotseSavegame", folder .. FILE, ROOT)
    if xml == nil or xml == 0 then return end
    local function set(key, value)
        if value ~= nil then setXMLString(xml, ROOT .. key, tostring(value)) end
    end
    set("#version", VERSION)
    for i, n in ipairs(saved.names) do
        local key = string.format(".names.rig(%d)", i - 1)
        set(key .. "#id", n.id)
        set(key .. "#name", n.name)
    end
    for i, t in ipairs(saved.targets or {}) do
        local key = string.format(".targets.target(%d)", i - 1)
        set(key .. "#id", t.name)
        set(key .. "#x", t.x)
        set(key .. "#z", t.z)
        set(key .. "#joins", t.joins)
        local points = {}
        for k, p in ipairs(t.points) do points[k] = string.format("%.3f %.3f", p.x, p.z) end
        set(key .. "#way", table.concat(points, ";"))
    end
    local order = saved.order
    if order ~= nil then
        set(".order#field", order.field)
        -- (a place on it: its name may be another one by then, features/field_ground.feature)
        set(".order#x", order.x)
        set(".order#z", order.z)
        set(".order#work", order.work)
        set(".order#silo", order.silo)
        set(".order#running", order.running)
        if order.crop ~= nil then
            for _, name in ipairs({ "name", "title", "chopped", "threshed", "mown" }) do set(".order.crop#" .. name, order.crop[name]) end
        end
        local paused = {}
        for _, id in ipairs(order.paused) do paused[id] = true end
        for i, id in ipairs(order.rigs) do
            local key = string.format(".order.rig(%d)", i - 1)
            set(key .. "#id", id)
            if paused[id] then set(key .. "#paused", true) end
        end
    end
    saveXMLFile(xml)
    delete(xml)
end

function Savegame.load(folder)
    if not fileExists(folder .. FILE) then return nil end
    local xml = loadXMLFile("LotseSavegame", folder .. FILE)
    if xml == nil or xml == 0 then return nil end
    local function get(key) return getXMLString(xml, ROOT .. key) end
    --- what stands under key(0), key(1) ...
    local function each(key, take)
        local i = 0
        while true do
            local one = string.format("%s(%d)", key, i)
            local id = get(one .. "#id")
            if id == nil then return end
            take(one, id)
            i = i + 1
        end
    end
    local saved = { names = {}, targets = {} }
    each(".names.rig", function(key, id)
        saved.names[#saved.names + 1] = { id = id, name = get(key .. "#name") }
    end)
    each(".targets.target", function(key, name)
        local x, z = tonumber(get(key .. "#x") or ""), tonumber(get(key .. "#z") or "")
        local points = {}
        for px, pz in (get(key .. "#way") or ""):gmatch("([^ ;]+) ([^ ;]+)") do points[#points + 1] = { x = tonumber(px), z = tonumber(pz) } end
        if x ~= nil and z ~= nil then
            saved.targets[#saved.targets + 1] = { name = name, x = x, z = z, points = points, joins = tonumber(get(key .. "#joins") or "") or 0 }
        end
    end)
    local field, work = get(".order#field"), get(".order#work")
    if field ~= nil and (work == "chop" or work == "thresh") then
        local order = { field = field, x = tonumber(get(".order#x") or ""), z = tonumber(get(".order#z") or ""), work = work, silo = get(".order#silo"), running = get(".order#running") == "true", rigs = {}, paused = {} }
        if get(".order.crop#name") ~= nil then
            order.crop = {}
            for _, name in ipairs({ "name", "title", "chopped", "threshed", "mown" }) do order.crop[name] = get(".order.crop#" .. name) end
        end
        each(".order.rig", function(key, id)
            order.rigs[#order.rigs + 1] = id
            if get(key .. "#paused") == "true" then order.paused[#order.paused + 1] = id end
        end)
        saved.order = order
    end
    delete(xml)
    return saved
end
