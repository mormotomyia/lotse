--[[
GiantsXml - stand-in for the game's handle-based XML functions (loadXMLFile, hasXMLProperty, getXMLString,
getXMLFloat, getXMLInt, delete), so that other mods' own code can be run against our files outside the game.

Paths look like "placeable.AutoDrive.waypoints.x" or "a.b(2).c" (index counted from 0, as in the game).
Each step takes the first child with that name. `caseSensitive = false` copies what log.txt showed:
"AutoDrive.waypoints.x" was looked up in the empty <wayPoints/> that came first.
]]

local GiantsXml = {}

local function decode(s)
    return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&"))
end

--- parses an XML string into { name, attrs, children, text }
function GiantsXml.parse(src)
    src = src:gsub("<%?.-%?>", ""):gsub("<!%-%-.-%-%->", "")
    local root = { name = "#document", attrs = {}, children = {}, text = "" }
    local stack = { root }
    local pos = 1
    while true do
        local a, nameEnd, close, name = src:find("<(/?)([%w_:%.%-]+)", pos)
        local b, attrs, selfClose
        if a then
            -- the tag ends at the first ">" outside quotes (attribute values may hold ">", e.g. node="0>1|0")
            local i, quoted = nameEnd + 1, false
            while true do
                local ch = src:sub(i, i)
                assert(ch ~= "", "XML: tag <" .. name .. "> not closed")
                if ch == '"' then
                    quoted = not quoted
                elseif ch == ">" and not quoted then
                    break
                end
                i = i + 1
            end
            b = i
            attrs = src:sub(nameEnd + 1, b - 1)
            selfClose = attrs:match("/%s*$") and "/" or ""
        end
        local top = stack[#stack]
        local between = src:sub(pos, (a or #src + 1) - 1)
        top.text = top.text .. between
        if not a then
            break
        end
        if close == "/" then
            assert(top.name == name, "XML: </" .. name .. "> closes <" .. top.name .. ">")
            top.text = decode(top.text):match("^%s*(.-)%s*$")
            stack[#stack] = nil
        else
            local node = { name = name, attrs = {}, children = {}, text = "" }
            for k, v in attrs:gmatch('([%w_:%.%-]+)%s*=%s*"([^"]*)"') do
                node.attrs[k] = decode(v)
            end
            table.insert(top.children, node)
            if selfClose ~= "/" then
                table.insert(stack, node)
            end
        end
        pos = b + 1
    end
    assert(#stack == 1, "XML: <" .. stack[#stack].name .. "> is not closed")
    return root
end

local function find(node, path, caseSensitive)
    local attr
    path, attr = path:match("^([^#]*)#?(.*)$")
    for step in path:gmatch("[^%.]+") do
        local name, index = step:match("^(.-)%((%d+)%)$")
        name = name or step
        index = tonumber(index or 0)
        local found
        for _, child in ipairs(node.children) do
            local same = caseSensitive and child.name == name or (not caseSensitive and child.name:lower() == name:lower())
            if same then
                if index == 0 then
                    found = child
                    break
                end
                index = index - 1
            end
        end
        if not found then
            return nil
        end
        node = found
    end
    if attr ~= "" then
        return node, node.attrs[attr]
    end
    return node, node.text
end

--- installs the global functions; returns a table with the open documents
function GiantsXml.install(caseSensitive)
    local docs, nextHandle = {}, 1
    function loadXMLFile(_, filename)
        if GiantsXml.resolve then filename = GiantsXml.resolve(filename) end
        local h = io.open(filename, "rb")
        if not h then
            return nil
        end
        local src = h:read("*a")
        h:close()
        local handle = nextHandle
        nextHandle = nextHandle + 1
        docs[handle] = GiantsXml.parse(src)
        return handle
    end
    function hasXMLProperty(handle, path)
        local node, value = find(docs[handle], path, caseSensitive)
        if node == nil then return false end
        if path:find("#", 1, true) then return value ~= nil end
        return true
    end
    function getXMLString(handle, path)
        local node, value = find(docs[handle], path, caseSensitive)
        if node == nil or value == nil or (value == "" and #node.children > 0) then
            return nil
        end
        return value
    end
    function getXMLRootName(handle)
        local doc = docs[handle]
        return doc and doc.children[1] and doc.children[1].name
    end
    function getXMLBool(handle, path)
        local v = getXMLString(handle, path)
        if v == nil then return nil end
        return v == "true"
    end
    function getXMLFloat(handle, path)
        return tonumber(getXMLString(handle, path))
    end
    function getXMLInt(handle, path)
        local v = tonumber(getXMLString(handle, path))
        return v and math.floor(v) or nil
    end
    return docs
end

return GiantsXml
