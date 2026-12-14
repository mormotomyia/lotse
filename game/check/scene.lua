--[[
Scene - the engine's scene graph outside the game: nodes with an integer id, a translation and a rotation, made by
hand (createTransformGroup, link) or from an .i3d file (it is XML). Installs the engine's node functions the game's
scripts and the mod call into a table of globals.

Rotations are Euler angles turned about x first, then y, then z, in the parent's frame (as GIANTS Editor takes them
from Maya); for nodes turned about one axis only, which is what is looked at here, the order does not matter.
Started from tools/gamecheck/scene.lua of fs25-root-crop-store.
]]

local GiantsXml = require("giants_xml")

local Scene = {}

local nodes, nextId = {}, 1

local function newNode(name)
    local id = nextId
    nextId = nextId + 1
    nodes[id] = { name = name or "", children = {}, t = { 0, 0, 0 }, r = { 0, 0, 0 } }
    return id
end

local function need(id, fn)
    local n = nodes[id]
    if n == nil then error(fn .. ": no node " .. tostring(id), 3) end
    return n
end

local function numbers(s, scale)
    local out = {}
    for v in (s or ""):gmatch("%S+") do out[#out + 1] = tonumber(v) * (scale or 1) end
    return #out == 3 and out or { 0, 0, 0 }
end

function Scene.link(parent, child)
    nodes[child].parent = parent
    table.insert(need(parent, "link").children, child)
end

--- the top nodes of an i3d under one new node, as the game's components: -> its components { { node } ... }
function Scene.loadI3D(source)
    local scene
    for _, c in ipairs(GiantsXml.parse(source).children[1].children) do
        if c.name == "Scene" then scene = c end
    end
    local function build(x, parent)
        local id = newNode(x.attrs.name)
        nodes[id].t = numbers(x.attrs.translation)
        nodes[id].r = numbers(x.attrs.rotation, math.pi / 180)
        if parent then Scene.link(parent, id) end
        for _, c in ipairs(x.children) do
            if c.name == "TransformGroup" or c.name == "Shape" or c.name == "Light" or c.name == "Camera" then build(c, id) end
        end
        return id
    end
    local components = {}
    for _, c in ipairs(scene.children) do components[#components + 1] = { node = build(c, nil) } end
    return components
end

--- "0>7|0|2" or the id of an i3dMapping -> node
function Scene.indexToObject(components, index, mappings)
    if index == nil then return nil end
    index = mappings and mappings[index] or index
    local component, rest = tostring(index):match("^(%d+)>(.*)$")
    local node = component and components[tonumber(component) + 1] and components[tonumber(component) + 1].node
    for i in (rest or ""):gmatch("%d+") do
        node = node and nodes[node].children[tonumber(i) + 1]
    end
    return node
end

--- a node's rotation (rows of the matrix) and translation in the world
local function matrix(r)
    local ca, sa, cb, sb, cc, sc = math.cos(r[1]), math.sin(r[1]), math.cos(r[2]), math.sin(r[2]), math.cos(r[3]), math.sin(r[3])
    return { cc * cb, cc * sb * sa - sc * ca, cc * sb * ca + sc * sa,
             sc * cb, sc * sb * sa + cc * ca, sc * sb * ca - cc * sa,
             -sb, cb * sa, cb * ca }
end

local function turn(m, x, y, z)
    return m[1] * x + m[2] * y + m[3] * z, m[4] * x + m[5] * y + m[6] * z, m[7] * x + m[8] * y + m[9] * z
end

local function back(m, x, y, z)
    return m[1] * x + m[4] * y + m[7] * z, m[2] * x + m[5] * y + m[8] * z, m[3] * x + m[6] * y + m[9] * z
end

local function toWorld(id, x, y, z, direction)
    while id do
        local n = nodes[id]
        x, y, z = turn(matrix(n.r), x, y, z)
        if not direction then x, y, z = x + n.t[1], y + n.t[2], z + n.t[3] end
        id = n.parent
    end
    return x, y, z
end

local function toLocal(id, x, y, z, direction)
    local n = nodes[id]
    if n.parent then x, y, z = toLocal(n.parent, x, y, z, direction) end
    if not direction then x, y, z = x - n.t[1], y - n.t[2], z - n.t[3] end
    return back(matrix(n.r), x, y, z)
end

--- puts a top node (a vehicle's component) somewhere; the others given keep where they were loaded, seen from it
function Scene.place(id, x, z, yaw, others)
    nodes[id].t, nodes[id].r = { x, 0, z }, { 0, yaw, 0 }
    local s, c = math.sin(yaw), math.cos(yaw)
    for _, o in ipairs(others or {}) do
        local n = nodes[o.node]
        if o.node ~= id then
            n.loaded = n.loaded or n.t
            n.t = { x + c * n.loaded[1] + s * n.loaded[3], n.loaded[2], z - s * n.loaded[1] + c * n.loaded[3] }
            n.r = { 0, yaw, 0 }
        end
    end
end

function Scene.install(G)
    function G.createTransformGroup(name) return newNode(name) end
    function G.link(parent, child) Scene.link(parent, child) end
    function G.getName(id) return need(id, "getName").name end
    function G.getParent(id) return need(id, "getParent").parent or 0 end
    function G.getTranslation(id) return unpack(need(id, "getTranslation").t) end
    function G.setTranslation(id, x, y, z) need(id, "setTranslation").t = { x, y, z } end
    function G.getRotation(id) return unpack(need(id, "getRotation").r) end
    function G.setRotation(id, x, y, z) need(id, "setRotation").r = { x, y, z } end
    function G.localToWorld(id, x, y, z) need(id, "localToWorld"); return toWorld(id, x, y, z) end
    function G.worldToLocal(id, x, y, z) need(id, "worldToLocal"); return toLocal(id, x, y, z) end
    function G.localDirectionToWorld(id, x, y, z) need(id, "localDirectionToWorld"); return toWorld(id, x, y, z, true) end
    function G.worldDirectionToLocal(id, x, y, z) need(id, "worldDirectionToLocal"); return toLocal(id, x, y, z, true) end
    function G.getWorldTranslation(id) need(id, "getWorldTranslation"); return toWorld(id, 0, 0, 0) end
    function G.localToLocal(from, to, x, y, z)
        need(from, "localToLocal"); need(to, "localToLocal")
        return toLocal(to, toWorld(from, x, y, z))
    end
    function G.localDirectionToLocal(from, to, x, y, z)
        need(from, "localDirectionToLocal"); need(to, "localDirectionToLocal")
        local dx, dy, dz = toWorld(from, x, y, z, true)
        return toLocal(to, dx, dy, dz, true)
    end
end

return Scene
