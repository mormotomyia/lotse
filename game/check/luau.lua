--[[
Luau - the Lua of Farming Simulator 25, as far as LuaJIT can stand in for it.

The game runs Luau without a compiler to machine code. What its library has was read from the program file
(x64/FarmingSimulator2025Game.exe, build of 2026-11-23: the names its library registers, and the messages of its
functions) and from what the game's own scripts call (sdk/debugger/gameSource.zip). Not there, and looked for:
"coroutine" (the word is nowhere in the file, nor any message of that library), io, os, require, package, jit, bit,
buffer, utf8.

  Luau.environment()           -> a table of globals with only what the game's Lua has; reading any other global, or a
                                  function a library does not have, is an error
  Luau.problems(source, name)  -> what the game's Lua would not take, or takes another way: { "file:line: ..." }
  Luau.globals(source, name)   -> { [global read or written] = line }

Not checked, as it cannot be without Luau itself: the order of pairs(), the length of a list with holes, the order
of equals after table.sort.
]]

local Luau = {}

local function set(names)
    local out = {}
    for name in names:gmatch("%S+") do out[name] = true end
    return out
end

Luau.BASE = set([[assert error getmetatable ipairs next pairs pcall print rawequal rawget rawset select setmetatable
    tonumber tostring type typeof unpack xpcall]])
Luau.LIBRARY = {
    math = set([[abs acos asin atan atan2 ceil clamp cos cosh deg exp floor fmod frexp huge ldexp log log10 map max min
        modf pi pow rad random randomseed round sign sin sinh sqrt tan tanh]]),
    string = set([[byte char contains endsWith find findLast format getRadians getVector gmatch gsub
        isNilOrWhitespace len lower ltrim match namedFormat rep reverse rtrim split startsWith sub trim upper]]),
    table = set([[addElement clear clone concat concatKeys copyIndex create equalLists equalSets filter find foreach
        foreachi freeze getListUnion getRandomElement getSetIntersection getSetSubtraction getSetUnion getn
        hasElement hasSetIntersection ifilter insert isList isProperSubset isSubset isfrozen maxn move pack remove
        removeElement size sort toList toSet unpack]]),
    bit32 = set("arshift band bnot bor btest bxor countlz countrz extract lrotate lshift replace rrotate rshift"),
    debug = set("info traceback"),
}

--- the source with comments and strings blanked out (the lines stay where they are); strings become ""
local function bare(source)
    local out, i, n = {}, 1, #source
    local function blank(s) return (s:gsub("[^\n]", " ")) end
    while i <= n do
        local c, two = source:sub(i, i), source:sub(i, i + 1)
        local eq = source:match("^%[(=*)%[", i) or (two == "--" and source:match("^%-%-%[(=*)%[", i))
        if eq then
            local _, e = source:find("]" .. eq .. "]", i, true)
            e = e or n
            local text = blank(source:sub(i, e))
            out[#out + 1] = two == "--" and text or ('""' .. text:sub(3))
            i = e + 1
        elseif two == "--" then
            local e = (source:find("\n", i, true) or n + 1) - 1
            out[#out + 1] = blank(source:sub(i, e))
            i = e + 1
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n and source:sub(j, j) ~= c do
                j = j + (source:sub(j, j) == "\\" and 2 or 1)
            end
            out[#out + 1] = '"' .. blank(source:sub(i + 1, j - 1)) .. '"'
            i = j + 1
        else
            local e = (source:find("[%-%[\"']", i + 1) or n + 1) - 1
            out[#out + 1] = source:sub(i, e)
            i = e + 1
        end
    end
    return table.concat(out)
end
Luau.bare = bare

local function lineAt(text, at)
    local _, n = text:sub(1, at - 1):gsub("\n", "")
    return n + 1
end

function Luau.problems(source, name)
    local out = {}
    local function note(line, what) out[#out + 1] = string.format("%s:%d: %s", name, line, what) end
    local fn, err = loadstring(source, "=" .. name)
    if not fn then return { err } end
    local text = " " .. bare(source)
    local function each(pattern, what)
        for at in text:gmatch("()" .. pattern) do note(lineAt(text, at), what) end
    end
    each("%f[%w_]goto%f[^%w_]%s+[%a_]", "goto: not in Luau")
    each("::", "a label: not in Luau")
    each("%f[%w_.]%d[%w]*[uU]?[lL][lL]%f[^%w_]", "a 64 bit number: not in Luau")
    -- a call whose "(" starts a line: Luau refuses it as ambiguous
    for at in text:gmatch("[%w_%)%]\"][ \t]*()\n%s*%(") do
        local word = text:sub(1, at - 1):match("([%a_][%w_]*)[ \t]*$")
        local keyword = word and set([[and break do else elseif end false for function if in local nil not or repeat
            return then true until while]])[word]
        if not keyword or word == "end" or word == "nil" or word == "true" or word == "false" then
            note(lineAt(text, at) + 1, "a line that starts with \"(\" after a value: ambiguous in Luau")
        end
    end
    for lib, names in pairs(Luau.LIBRARY) do
        for at, field in text:gmatch("()%f[%w_.]" .. lib .. "%s*%.%s*([%a_][%w_]*)") do
            if not names[field] then note(lineAt(text, at), lib .. "." .. field .. ": not in the game's Lua") end
        end
    end
    table.sort(out)
    return out
end

function Luau.globals(source, name)
    local fn = assert(loadstring(source, "=" .. (name or "?")))
    local found = {}
    local line
    local out = { write = function(_, ...)
        for i = 1, select("#", ...) do
            local s = tostring((select(i, ...)))
            local from = s:match("^%-%- BYTECODE %-%- .-:(%d+)%-")
            if from then line = tonumber(from) end
            local global = s:match("%sG[GS]ET%s.-; \"(.-)\"")
            if global then found[global] = found[global] or line or 0 end
        end
    end, flush = function() end, close = function() end }
    require("jit.bc").dump(fn, out, true)
    return found
end

--- table t, any field it does not have is an error
local function strict(t, what)
    return setmetatable(t, { __index = function(_, k)
        error("the game's Lua has no " .. what .. tostring(k), 2)
    end })
end

local function only(names, from, more)
    local t = {}
    for name in pairs(names) do
        t[name] = more and more[name] or from[name]
    end
    return t
end

local tableNew = require("table.new")

--- what the game has and LuaJIT has not, or takes another way
local EXTRA = {
    table = {
        create = function(n, value)
            local t = tableNew(n, 0)
            if value ~= nil then for i = 1, n do t[i] = value end end
            return t
        end,
        clear = function(t) for k in pairs(t) do t[k] = nil end end,
        find = function(t, v) for i, x in ipairs(t) do if x == v then return i end end end,
        pack = function(...) return { n = select("#", ...), ... } end,
        unpack = unpack,
        addElement = function(t, v)
            for _, x in ipairs(t) do if x == v then return false end end
            t[#t + 1] = v
            return true
        end,
        removeElement = function(t, v)
            for i, x in ipairs(t) do if x == v then table.remove(t, i) return true end end
            return false
        end,
        hasElement = function(t, v) for _, x in pairs(t) do if x == v then return true end end return false end,
    },
    math = {
        clamp = function(v, lo, hi)
            if lo > hi then error("max must be greater than or equal to min", 2) end
            return math.min(math.max(v, lo), hi)
        end,
        sign = function(v) return v > 0 and 1 or v < 0 and -1 or 0 end,
        round = function(v) return v < 0 and math.ceil(v - 0.5) or math.floor(v + 0.5) end,
    },
    string = {
        -- Luau's %s takes a string or a number, nothing else (LuaJIT: anything)
        format = function(fmt, ...)
            local i = 0
            for spec in fmt:gsub("%%%%", ""):gmatch("%%[%-%+ #0]*%d*%.?%d*(%a)") do
                i = i + 1
                local v = select(i, ...)
                if spec == "s" and type(v) ~= "string" and type(v) ~= "number" then
                    error("invalid argument #" .. (i + 1) .. " to 'format' (string expected, got " .. type(v) .. ")", 2)
                end
            end
            return string.format(fmt, ...)
        end,
    },
}

--- the methods of strings ("..."):format() go to the one string library there is: during fn they are the game's
function Luau.within(fn, ...)
    local meta = getmetatable("")
    local before = meta.__index
    meta.__index = only(Luau.LIBRARY.string, string, EXTRA.string)
    local result = { pcall(fn, ...) }
    meta.__index = before
    if not result[1] then error(result[2], 0) end
    return unpack(result, 2)
end

function Luau.environment()
    local env = only(Luau.BASE, _G, { typeof = type })
    for lib, names in pairs(Luau.LIBRARY) do
        if lib ~= "debug" and lib ~= "bit32" then env[lib] = strict(only(names, _G[lib], EXTRA[lib]), lib .. ".") end
    end
    env.debug = strict({ traceback = debug.traceback }, "debug.")
    env._G = env
    return env
end

--- runs a source in the environment (the mod's globals are set there), as the game runs a mod's file
function Luau.run(source, name, env)
    local fn = assert(loadstring(source, "=" .. name))
    return setfenv(fn, env)()
end

return Luau
