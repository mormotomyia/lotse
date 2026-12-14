--[[
Parse - the syntax tree of a Lua 5.1 source, for the converter (convert.lua).

  Parse.source(text, name) -> chunk (a function node), or an error "name:line: ..."
Every node has kind, i and j: its first and last token. chunk.tokens = { { text, kind, line } ... }; a name that is a
variable has token.var: { name, fn (the function it belongs to), i (the token that declares it), captured (a function
inside uses it), assigned (how often after its declaration), param, loop, data (it is indexed or counted with) };
chunk.data = { { node, the function it is in } ... }: the x.name of which the same is true. A global: token.global.

Statements: Local{vars, values} LocalFunction{var, fn} Function{target, method, fn} Assign{targets, values} Call{call}
  Do{block} While{cond, block} Repeat{block, cond} If{clauses = {{cond, block}...}, other (block)}
  For{var, from, to, step, block} ForIn{vars, values, block} Return{values} Break
Expressions: Constant Vararg Name{var or global} Index{object, key or field} Call{fn, args} Method{object, name, args}
  Binary{op, left, right} Unary{op, right} Paren{inner} Table{items = {{key, field, value}...}} Function{params, vararg, block}
Every expression lists its parts in the order they are worked out: node.parts.
]]

local Parse = {}

local KEYWORDS = {}
for w in ([[and break do else elseif end false for function if in local nil not or repeat return then true until
            while]]):gmatch("%S+") do KEYWORDS[w] = true end

function Parse.tokens(text, name)
    local out, i, line, n = {}, 1, 1, #text
    local function fail(what) error(name .. ":" .. line .. ": " .. what, 0) end
    local function add(kind, j)
        local s = text:sub(i, j)
        out[#out + 1] = { text = s, kind = kind, line = line, from = i }
        local _, more = s:gsub("\n", "")
        line, i = line + more, j + 1
    end
    while true do
        local a, b = text:find("^%s+", i)
        if a then
            local _, more = text:sub(a, b):gsub("\n", "")
            line, i = line + more, b + 1
        end
        if i > n then break end
        local c = text:sub(i, i)
        if text:sub(i, i + 1) == "--" then
            local eq = text:match("^%-%-%[(=*)%[", i)
            local j
            if eq then
                _, j = text:find("]" .. eq .. "]", i, true)
                if not j then fail("a comment without an end") end
            else
                j = (text:find("\n", i, true) or n + 1) - 1
            end
            local _, more = text:sub(i, j):gsub("\n", "")
            line, i = line + more, j + 1
        elseif c:match("[%a_]") then
            local _, j = text:find("^[%w_]+", i)
            add(KEYWORDS[text:sub(i, j)] and "keyword" or "name", j)
        elseif c:match("%d") or text:match("^%.%d", i) then
            local _, j = text:find("^0[xX]%x+", i)
            if not j then
                _, j = text:find("^%d*%.?%d*", i)
                local _, e = text:find("^[eE][%+%-]?%d+", j + 1)
                j = e or j
            end
            if text:match("^[%w_]", j + 1) then fail("a number this converter does not know") end
            add("number", j)
        elseif c == '"' or c == "'" then
            local j = i + 1
            while text:sub(j, j) ~= c do
                if j > n or text:sub(j, j) == "\n" then fail("a string without an end") end
                j = j + (text:sub(j, j) == "\\" and 2 or 1)
            end
            add("string", j)
        elseif text:match("^%[=*%[", i) then
            local eq = text:match("^%[(=*)%[", i)
            local _, j = text:find("]" .. eq .. "]", i, true)
            if not j then fail("a string without an end") end
            add("string", j)
        else
            local three, two = text:sub(i, i + 2), text:sub(i, i + 1)
            if three == "..." then add("op", i + 2)
            elseif two == "==" or two == "~=" or two == "<=" or two == ">=" or two == ".." then add("op", i + 1)
            elseif c:match("[%+%-%*/%%%^#<>=%(%){}%[%];:,%.]") then add("op", i)
            else fail("'" .. c .. "': not Lua 5.1") end
        end
    end
    out[#out + 1] = { text = "<end>", kind = "end", line = line }
    return out
end

--- binary operators: how strongly they bind to their left and to their right
local BINDS = { ["or"] = { 1, 1 }, ["and"] = { 2, 2 }, ["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 }, [">="] = { 3, 3 },
                ["~="] = { 3, 3 }, ["=="] = { 3, 3 }, [".."] = { 5, 4 }, ["+"] = { 6, 6 }, ["-"] = { 6, 6 },
                ["*"] = { 7, 7 }, ["/"] = { 7, 7 }, ["%"] = { 7, 7 }, ["^"] = { 10, 9 } }
local UNARY = 8

function Parse.source(text, name)
    local tokens = Parse.tokens(text, name)
    local at = 1
    local fn, scope                 -- the function and the block we are in
    local block, expr               -- (defined below)
    local data = {}

    local function fail(what, i)
        error(string.format("%s:%d: %s", name, tokens[i or at].line, what), 0)
    end
    local function is(s)
        local t = tokens[at]
        return t.text == s and t.kind ~= "string"
    end
    local function take(s)
        if is(s) then
            at = at + 1
            return true
        end
        return false
    end
    local function need(s)
        if not take(s) then fail("'" .. s .. "' expected near '" .. tokens[at].text .. "'") end
    end
    local function needName()
        if tokens[at].kind ~= "name" then fail("a name expected near '" .. tokens[at].text .. "'") end
        at = at + 1
        return at - 1
    end

    local function declare(i, text_)
        local var = { name = text_ or tokens[i].text, fn = fn, i = i, assigned = 0, refs = {} }
        if i then tokens[i].var = var end
        scope[var.name] = var
        fn.vars[#fn.vars + 1] = var
        return var
    end
    local function find(i)
        local var = scope[tokens[i].text]
        if var then
            tokens[i].var = var
            var.refs[#var.refs + 1] = i
            if var.fn ~= fn then var.captured = true end
        else
            tokens[i].global = true
        end
        return var
    end
    local function within(body)
        local outer = scope
        scope = setmetatable({}, { __index = outer })
        local r = body()
        scope = outer
        return r
    end

    local function func(i, method)
        local outer = fn
        local f = { kind = "Function", i = i, parts = {}, params = {}, vars = {}, calls = {}, inner = {}, outer = outer,
                    tokens = tokens, name = name, line = tokens[i].line }
        fn = f
        within(function()
            if method then
                local self = declare(nil, "self")
                self.param = true
                f.params[1] = self
            end
            need("(")
            if not is(")") then
                repeat
                    if take("...") then
                        f.vararg = true
                        break
                    end
                    local p = declare(needName())
                    p.param = true
                    f.params[#f.params + 1] = p
                until not take(",")
            end
            need(")")
            f.head = at - 1
            f.block = block()
        end)
        need("end")
        f.j = at - 1
        fn = outer
        outer.inner[#outer.inner + 1] = f
        return f
    end

    local function list()
        local out = { expr() }
        while take(",") do out[#out + 1] = expr() end
        return out
    end

    local function tableOf()
        local node = { kind = "Table", i = at, parts = {}, items = {} }
        need("{")
        while not is("}") do
            local item = {}
            if take("[") then
                item.key = expr()
                node.parts[#node.parts + 1] = item.key
                need("]")
                need("=")
            elseif tokens[at].kind == "name" and tokens[at + 1].text == "=" and tokens[at + 1].kind == "op" then
                item.field = tokens[at].text
                at = at + 2
            end
            item.value = expr()
            node.items[#node.items + 1], node.parts[#node.parts + 1] = item, item.value
            if not (take(",") or take(";")) then break end
        end
        need("}")
        node.j = at - 1
        return node
    end

    --- what is indexed or counted with is no function
    local function isData(node)
        if node.var then node.var.data = true end
        if node.field then data[#data + 1] = { node, fn } end
    end

    local function args()
        if tokens[at].kind == "string" then
            at = at + 1
            return { { kind = "Constant", i = at - 1, j = at - 1, parts = {} } }
        elseif is("{") then
            return { tableOf() }
        end
        need("(")
        local out = is(")") and {} or list()
        need(")")
        return out
    end

    local function primary()
        local i, node = at, nil
        if take("(") then
            node = { kind = "Paren", i = i, inner = expr() }
            need(")")
            node.parts = { node.inner }
        else
            needName()
            node = { kind = "Name", i = i, parts = {}, var = find(i), global = tokens[i].text }
        end
        node.j = at - 1
        while true do
            local t = tokens[at]
            local after
            if t.kind == "string" or is("(") or is("{") then
                if is("(") and t.line ~= tokens[at - 1].line then fail("a call whose '(' starts a line") end
                after = { kind = "Call", fn = node, args = args() }
                after.parts = { node, unpack(after.args) }
                fn.calls[#fn.calls + 1] = after
            elseif take(".") then
                local f = needName()
                after = { kind = "Index", object = node, field = tokens[f].text, parts = { node } }
            elseif take("[") then
                local key = expr()
                need("]")
                after = { kind = "Index", object = node, key = key, parts = { node, key } }
            elseif take(":") then
                local m = needName()
                after = { kind = "Method", object = node, name = tokens[m].text, nameAt = m, args = args() }
                after.parts = { node, unpack(after.args) }
                fn.calls[#fn.calls + 1] = after
            else
                return node
            end
            if after.kind ~= "Call" then isData(node) end
            after.i, after.j = i, at - 1
            node = after
        end
    end

    local function simple()
        local t, i = tokens[at], at
        if t.kind == "number" or t.kind == "string" or is("nil") or is("true") or is("false") then
            at = at + 1
            return { kind = "Constant", i = i, j = i, parts = {}, number = t.kind == "number" }
        elseif take("...") then
            if not fn.vararg then fail("'...' outside a vararg function", i) end
            fn.usesVararg = true
            return { kind = "Vararg", i = i, j = i, parts = {} }
        elseif is("{") then
            return tableOf()
        elseif take("function") then
            return func(i)
        end
        return primary()
    end

    function expr(limit)
        limit = limit or 0
        local i, left = at, nil
        if is("not") or is("-") or is("#") then
            local op = tokens[at].text
            at = at + 1
            local right = expr(UNARY)
            left = { kind = "Unary", op = op, right = right, i = i, j = at - 1, parts = { right } }
        else
            left = simple()
        end
        while true do
            local op = tokens[at].kind ~= "string" and tokens[at].text
            local binds = op and BINDS[op]
            if not binds or binds[1] <= limit then return left end
            at = at + 1
            local right = expr(binds[2])
            if op ~= "and" and op ~= "or" and op ~= "==" and op ~= "~=" then
                isData(left)
                isData(right)
            end
            left = { kind = "Binary", op = op, left = left, right = right, i = i, j = at - 1, parts = { left, right } }
        end
    end

    local function statement()
        local i, s = at, nil
        if take("local") then
            if take("function") then
                local var = declare(needName())
                var.isFunction = true
                s = { kind = "LocalFunction", var = var }
                s.fn = func(i + 1)
            else
                local names = { needName() }
                while take(",") do names[#names + 1] = needName() end
                local values = take("=") and list() or {}
                s = { kind = "Local", vars = {}, values = values }
                for n, v in ipairs(names) do s.vars[n] = declare(v) end
            end
        elseif take("function") then
            local n = needName()
            local target = { kind = "Name", i = n, j = n, parts = {}, var = find(n), global = tokens[n].text }
            local method
            while is(".") or is(":") do
                method = take(":")
                if not method then need(".") end
                local f = needName()
                target = { kind = "Index", object = target, field = tokens[f].text, i = n, j = f, parts = { target } }
                if method then break end
            end
            if target.kind == "Name" and target.var then target.var.assigned = target.var.assigned + 1 end
            s = { kind = "Function", target = target, method = method }
            s.fn = func(i, method)
        elseif take("do") then
            s = { kind = "Do", block = within(block) }
            need("end")
        elseif take("while") then
            s = { kind = "While", cond = expr() }
            need("do")
            s.block = within(block)
            need("end")
        elseif take("repeat") then
            s = { kind = "Repeat" }
            within(function()
                s.block = block()
                need("until")
                s.cond = expr()
            end)
        elseif take("if") then
            s = { kind = "If", clauses = {} }
            repeat
                local clause = { cond = expr() }
                need("then")
                clause.block = within(block)
                s.clauses[#s.clauses + 1] = clause
            until not take("elseif")
            if take("else") then s.other = within(block) end
            need("end")
        elseif take("for") then
            local names = { needName() }
            if take("=") then
                s = { kind = "For", from = expr() }
                need(",")
                s.to = expr()
                if take(",") then s.step = expr() end
            else
                while take(",") do names[#names + 1] = needName() end
                need("in")
                s = { kind = "ForIn", values = list() }
            end
            need("do")
            within(function()
                s.vars = {}
                for n, v in ipairs(names) do
                    s.vars[n] = declare(v)
                    s.vars[n].loop = true
                end
                s.block = within(block)
            end)
            need("end")
        elseif take("return") then
            s = { kind = "Return", values = {} }
            if not (is("end") or is("else") or is("elseif") or is("until") or is(";") or tokens[at].kind == "end") then
                s.values = list()
            end
        elseif take("break") then
            s = { kind = "Break" }
        else
            local first = primary()
            if is("=") or is(",") then
                local targets = { first }
                while take(",") do targets[#targets + 1] = primary() end
                need("=")
                for _, t in ipairs(targets) do
                    if t.kind == "Name" then
                        if t.var then t.var.assigned = t.var.assigned + 1 end
                    elseif t.kind ~= "Index" then
                        fail("cannot assign to this", t.i)
                    end
                end
                s = { kind = "Assign", targets = targets, values = list() }
            else
                if first.kind ~= "Call" and first.kind ~= "Method" then fail("a statement expected", i) end
                s = { kind = "Call", call = first }
            end
        end
        s.i, s.j = i, at - 1
        return s
    end

    function block()
        local out = { i = at }
        while not (tokens[at].kind == "end" or is("end") or is("else") or is("elseif") or is("until")) do
            local s = statement()
            out[#out + 1] = s
            local ended = take(";")
            if s.kind == "Return" or s.kind == "Break" then break end
            if ended then s.semicolon = true end
        end
        out.j = at - 1
        return out
    end

    local chunk = { kind = "Function", i = 1, parts = {}, params = {}, vars = {}, calls = {}, inner = {}, vararg = true,
                    tokens = tokens, name = name, line = 1 }
    fn, scope = chunk, {}
    chunk.block = block()
    if tokens[at].kind ~= "end" then fail("'" .. tokens[at].text .. "' does not belong here") end
    chunk.j = at - 1
    chunk.data = data
    return chunk
end

return Parse
