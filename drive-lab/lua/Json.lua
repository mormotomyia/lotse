--[[
drive-lab - Json
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

A small JSON reader and writer: the web page sends a challenge (vehicle, course, obstacles) and gets the run back.
Numbers are written with at most 4 decimals (positions in m: millimetres are enough). Tables with keys 1..n are
arrays, an empty table is an empty array.
]]

local Json = {}

local function fail(s, i, what)
    error(string.format("JSON: %s at position %d near '%s'", what, i, s:sub(i, i + 10)), 0)
end

local function skip(s, i)
    local _, e = s:find("^[ \t\r\n]*", i)
    return e + 1
end

local decodeValue

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function decodeString(s, i)
    local out, j = {}, i + 1
    while true do
        local c = s:sub(j, j)
        if c == "" then
            fail(s, i, "unterminated string")
        elseif c == '"' then
            return table.concat(out), j + 1
        elseif c == "\\" then
            local e = s:sub(j + 1, j + 1)
            if e == "u" then
                local code = tonumber(s:sub(j + 2, j + 5), 16) or fail(s, j, "bad \\u escape")
                if code < 128 then
                    table.insert(out, string.char(code))
                elseif code < 2048 then
                    table.insert(out, string.char(192 + math.floor(code / 64), 128 + code % 64))
                else
                    table.insert(out, string.char(224 + math.floor(code / 4096), 128 + math.floor(code / 64) % 64,
                            128 + code % 64))
                end
                j = j + 6
            else
                table.insert(out, ESCAPES[e] or fail(s, j, "bad escape"))
                j = j + 2
            end
        else
            table.insert(out, c)
            j = j + 1
        end
    end
end

function decodeValue(s, i)
    i = skip(s, i)
    local c = s:sub(i, i)
    if c == "{" then
        local obj = {}
        i = skip(s, i + 1)
        if s:sub(i, i) == "}" then
            return obj, i + 1
        end
        while true do
            if s:sub(i, i) ~= '"' then fail(s, i, "expected a key") end
            local key
            key, i = decodeString(s, i)
            i = skip(s, i)
            if s:sub(i, i) ~= ":" then fail(s, i, "expected ':'") end
            local value
            value, i = decodeValue(s, i + 1)
            obj[key] = value
            i = skip(s, i)
            local d = s:sub(i, i)
            if d == "}" then return obj, i + 1 end
            if d ~= "," then fail(s, i, "expected ',' or '}'") end
            i = skip(s, i + 1)
        end
    elseif c == "[" then
        local arr = {}
        i = skip(s, i + 1)
        if s:sub(i, i) == "]" then
            return arr, i + 1
        end
        while true do
            local value
            value, i = decodeValue(s, i)
            arr[#arr + 1] = value
            i = skip(s, i)
            local d = s:sub(i, i)
            if d == "]" then return arr, i + 1 end
            if d ~= "," then fail(s, i, "expected ',' or ']'") end
            i = i + 1
        end
    elseif c == '"' then
        return decodeString(s, i)
    elseif s:sub(i, i + 3) == "true" then
        return true, i + 4
    elseif s:sub(i, i + 4) == "false" then
        return false, i + 5
    elseif s:sub(i, i + 3) == "null" then
        return nil, i + 4
    else
        local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
        if num == nil or num == "" then
            fail(s, i, "unexpected character")
        end
        return tonumber(num), i + #num
    end
end

function Json.decode(s)
    local value, i = decodeValue(s, 1)
    i = skip(s, i)
    if i <= #s then
        fail(s, i, "text after the value")
    end
    return value
end

local function encodeString(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" elseif c == "\n" then return "\\n" end
        return string.format("\\u%04x", c:byte())
    end) .. '"'
end

local function encodeNumber(n)
    if n ~= n or n == math.huge or n == -math.huge then
        return "null"
    end
    if n == math.floor(n) and math.abs(n) < 1e15 then
        return string.format("%d", n)
    end
    local s = string.format("%.4f", n):gsub("0+$", ""):gsub("%.$", "")
    return s == "-0" and "0" or s
end

local function encode(v, out)
    local t = type(v)
    if t == "nil" then
        table.insert(out, "null")
    elseif t == "boolean" then
        table.insert(out, v and "true" or "false")
    elseif t == "number" then
        table.insert(out, encodeNumber(v))
    elseif t == "string" then
        table.insert(out, encodeString(v))
    elseif t == "table" then
        local n = #v
        local isArray = n > 0 or next(v) == nil
        if isArray then
            table.insert(out, "[")
            for i = 1, n do
                if i > 1 then table.insert(out, ",") end
                encode(v[i], out)
            end
            table.insert(out, "]")
        else
            table.insert(out, "{")
            local keys = {}
            for k in pairs(v) do
                if type(k) == "string" then table.insert(keys, k) end
            end
            table.sort(keys)
            for i, k in ipairs(keys) do
                if i > 1 then table.insert(out, ",") end
                table.insert(out, encodeString(k))
                table.insert(out, ":")
                encode(v[k], out)
            end
            table.insert(out, "}")
        end
    end
end

function Json.encode(v)
    local out = {}
    encode(v, out)
    return table.concat(out)
end

return Json
