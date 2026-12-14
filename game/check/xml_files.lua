--[[
XmlFiles - the engine's functions for XML files outside the game, on files in memory: those that read (loadXMLFile,
hasXMLProperty, getXMLString ..., also the "*(n)" the game's GUI asks for) and those that write (createXMLFile,
setXMLString, saveXMLFile). Names are found whatever their capitals, as the engine does (the game's own guiProfiles.xml
says GUIProfiles, its script looks for GuiProfiles).

  XmlFiles.install(G, files, read) -> nothing      files: { [path] = text }, what is saved goes there; read(path): for
                                                   others, nil: there is none
]]

local GiantsXml = require("giants_xml")

local XmlFiles = {}

local function child(node, step)
    local name, index = step:match("^(.-)%((%d+)%)$")
    name, index = (name or step):lower(), tonumber(index or 0)
    for _, c in ipairs(node.children) do
        if name == "*" or c.name:lower() == name then
            if index == 0 then return c end
            index = index - 1
        end
    end
    return nil
end

--- "a.b(2).c#attribute" -> its node, the attribute's name
local function find(document, path)
    local steps, attribute = path:match("^([^#]*)#?(.*)$")
    local node = document
    for step in steps:gmatch("[^%.]+") do
        node = child(node, step)
        if node == nil then return nil, attribute end
    end
    return node, attribute
end

local function make(document, path)
    local steps, attribute = path:match("^([^#]*)#?(.*)$")
    local node = document
    for step in steps:gmatch("[^%.]+") do
        local c = child(node, step)
        if c == nil then
            c = { name = step:match("^[^%(]+"), attrs = {}, children = {}, text = "" }
            table.insert(node.children, c)
        end
        node = c
    end
    return node, attribute
end

local function escape(text)
    return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function write(node, indent, out)
    local names = {}
    for name in pairs(node.attrs) do names[#names + 1] = name end
    table.sort(names)
    local line = indent .. "<" .. node.name
    for _, name in ipairs(names) do line = line .. string.format(' %s="%s"', name, escape(node.attrs[name])) end
    if #node.children == 0 and node.text == "" then
        out[#out + 1] = line .. "/>"
        return
    end
    out[#out + 1] = line .. ">" .. escape(node.text)
    for _, c in ipairs(node.children) do write(c, indent .. "    ", out) end
    out[#out + 1] = indent .. "</" .. node.name .. ">"
end

function XmlFiles.install(G, files, read)
    local open, nextHandle = {}, 100001
    local function handleOf(document, path)
        local handle = nextHandle
        nextHandle = nextHandle + 1
        open[handle] = { document = document, path = path }
        return handle
    end
    local function value(handle, path)
        assert(open[handle], "no XML file is open under " .. tostring(handle))
        local node, attribute = find(open[handle].document, path)
        if node == nil then return nil end
        if attribute ~= "" then return node.attrs[attribute] end
        return node.text ~= "" and node.text or nil
    end
    function G.fileExists(path) return files[path] ~= nil or (read and read(path) ~= nil) or false end
    function G.loadXMLFile(_, path)
        local text = files[path] or (read and read(path))
        if text == nil then return 0 end
        return handleOf(GiantsXml.parse((text:gsub("^\239\187\191", ""))), path)
    end
    function G.createXMLFile(_, path, root)
        return handleOf({ name = "#document", attrs = {}, text = "",
                          children = { { name = root, attrs = {}, children = {}, text = "" } } }, path)
    end
    function G.saveXMLFile(handle)
        local out = { '<?xml version="1.0" encoding="utf-8" standalone="no"?>' }
        write(open[handle].document.children[1], "", out)
        files[open[handle].path] = table.concat(out, "\n") .. "\n"
        return true
    end
    function G.getXMLFilename(handle) return open[handle].path end
    function G.hasXMLProperty(handle, path)
        local node, attribute = find(open[handle].document, path)
        return node ~= nil and (attribute == "" or node.attrs[attribute] ~= nil)
    end
    function G.getXMLNumOfChildren(handle, path)
        local node = find(open[handle].document, path)
        return node and #node.children or 0
    end
    function G.getXMLElementName(handle, path)
        local node = find(open[handle].document, path)
        return node and node.name
    end
    G.getXMLString = value
    function G.getXMLInt(handle, path)
        local v = tonumber(value(handle, path))
        return v and math.floor(v) or nil
    end
    function G.getXMLFloat(handle, path) return tonumber(value(handle, path)) end
    function G.getXMLBool(handle, path)
        local v = value(handle, path)
        if v == nil then return nil end
        return v:lower() == "true"
    end
    function G.setXMLString(handle, path, text)
        assert(type(text) == "string", "setXMLString takes a string")
        local node, attribute = make(open[handle].document, path)
        if attribute ~= "" then node.attrs[attribute] = text else node.text = text end
    end
    --- is it an XML file; then it is closed (delete is for all that the engine made)
    return function(handle)
        if open[handle] == nil then return false end
        open[handle] = nil
        return true
    end
end

return XmlFiles
