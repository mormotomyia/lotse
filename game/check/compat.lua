--[[
Compat - turns the game's Lua dialect into plain LuaJIT so the game's own scripts can run here.

The game's Lua knows `continue` (and a few files use `+=`-style operators). `continue` becomes
`goto continue_N` with the label `::continue_N::` placed right before the end of the innermost loop.
Compound operators are rewritten only in the simple "name op= expression" line form.
]]

local Compat = {}

-- splits Lua source into tokens {kind, text}; kinds: name, string, comment, space, other
local function tokens(src)
    local out, i, n = {}, 1, #src
    while i <= n do
        local c = src:sub(i, i)
        local a, b
        if c:match("%s") then
            a, b = src:find("^%s+", i)
            table.insert(out, { "space", src:sub(a, b) })
        elseif src:sub(i, i + 1) == "--" then
            local eq = src:match("^%-%-%[(=*)%[", i)
            if eq then
                local _, e = src:find("%]" .. eq .. "%]", i, true)
                b = e or n
            else
                b = (src:find("\n", i, true) or n + 1) - 1
            end
            table.insert(out, { "comment", src:sub(i, b) })
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" then
                    j = j + 2
                elseif d == c then
                    break
                else
                    j = j + 1
                end
            end
            b = j
            table.insert(out, { "string", src:sub(i, b) })
        elseif src:match("^%[=*%[", i) then
            local eq = src:match("^%[(=*)%[", i)
            local _, e = src:find("%]" .. eq .. "%]", i, true)
            b = e or n
            table.insert(out, { "string", src:sub(i, b) })
        elseif c:match("[%a_]") then
            a, b = src:find("^[%w_]+", i)
            table.insert(out, { "name", src:sub(a, b) })
        else
            b = i
            table.insert(out, { "other", c })
        end
        i = b + 1
    end
    return out
end

function Compat.translate(src)
    if not src:find("continue", 1, true) and not src:find("[%+%-%*/]=") then
        return src
    end
    local toks = tokens(src)
    local stack, pendingLoop, labels = {}, false, 0
    local prevSignificant
    for k, t in ipairs(toks) do
        local kind, text = t[1], t[2]
        if kind == "name" then
            -- keyword after "." or ":" is a field name, e.g. self.end is impossible, but x.continue is a field
            local isField = prevSignificant and (prevSignificant[2] == "." or prevSignificant[2] == ":")
            if not isField then
                if text == "function" or text == "if" then
                    table.insert(stack, { kind = text })
                elseif text == "while" or text == "for" then
                    pendingLoop = true
                elseif text == "do" then
                    table.insert(stack, { kind = pendingLoop and "loop" or "do" })
                    pendingLoop = false
                elseif text == "repeat" then
                    table.insert(stack, { kind = "repeat" })
                elseif text == "end" or text == "until" then
                    local top = table.remove(stack)
                    if top and top.label then
                        t[2] = "::" .. top.label .. ":: " .. text
                    end
                elseif text == "continue" then
                    local nextTok
                    for j = k + 1, #toks do
                        if toks[j][1] ~= "space" and toks[j][1] ~= "comment" then
                            nextTok = toks[j]
                            break
                        end
                    end
                    -- a statement `continue`, not a variable named continue
                    if not nextTok or not (nextTok[2] == "=" or nextTok[2] == "." or nextTok[2] == "(" or nextTok[2] == "[") then
                        for s = #stack, 1, -1 do
                            local e = stack[s]
                            if e.kind == "loop" or e.kind == "repeat" then
                                if not e.label then
                                    labels = labels + 1
                                    e.label = "continue_" .. labels
                                end
                                t[2] = "goto " .. e.label
                                break
                            elseif e.kind == "function" then
                                break
                            end
                        end
                    end
                end
            end
        end
        if kind ~= "space" and kind ~= "comment" then
            prevSignificant = t
        end
    end
    local parts = {}
    for _, t in ipairs(toks) do
        parts[#parts + 1] = t[2]
    end
    local out = table.concat(parts)
    -- `a.b += x` on one line -> `a.b = a.b + (x)`
    out = out:gsub("\n([ \t]*)([%w_%.%[%]\"']+)%s*([%+%-%*/])=%s*([^\n]+)", function(indent, lhs, op, rhs)
        return "\n" .. indent .. lhs .. " = " .. lhs .. " " .. op .. " (" .. rhs .. ")"
    end)
    return out
end

return Compat
