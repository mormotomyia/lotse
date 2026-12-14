--[[
Waits - which functions may be under way when the work waits for the next frame (coroutine.yield), over all modules at
once. Waits.find(chunks) marks them: fn.converted, and of their calls those that may wait: call.waits.

How: which functions may be in which variable, field or result. Functions only: a field is known by its name, and by its
table where that is certain: the module's own tables (local X = {}), require("x"), self in a function of such a
table, and what X.new(...) and setmetatable(..., X) give. x.name and x:name of anything else is every function stored
under that name anywhere.
A function waits if it calls one that may wait. One that only waits through a parameter (a `tick` handed on) counts as
waiting only where something that waits is given for it: fn.through. So does a call of something
unknown that a function is handed to by its own name.
Only what the body of a coroutine calls can be under way then: the rest (RowTeam:update, which may plan at once) stays
as it is.

Not certain, and it need not be: a call that waits though it is not marked here is noticed when it happens
(Loader.lua: "was not converted"), it never goes on wrongly.
]]

local Waits = {}

--- the field for t[anything]: one for each module (what a module puts into a list it takes out itself)
local function listed(fn) return "[] " .. fn.name end

--- chunks: { [module name] = chunk (Parse.source) }
function Waits.find(chunks)
    local queue = {}        -- nodes with functions that have just come into them
    local function node() return { values = {}, new = {}, to = {}, on = {} } end

    local function put(n, value)
        if n.values[value] then return end
        n.values[value] = true
        if #n.new == 0 then queue[#queue + 1] = n end
        n.new[#n.new + 1] = value
    end
    local function flow(from, to)
        if from == nil or to == nil or from == to or from.to[to] then return end
        from.to[to] = true
        for v in pairs(from.values) do put(to, v) end
    end
    --- act(value) for every value that is or comes into n
    local function each(n, act)
        n.on[#n.on + 1] = act
        local now = {}
        for v in pairs(n.values) do now[#now + 1] = v end
        for _, v in ipairs(now) do act(v) end
    end

    -- fields: of a table that is known, of any other, and of all together
    local tables, unknown, all = {}, {}, {}
    local function any(name)
        if not all[name] then
            all[name] = node()
            unknown[name] = node()
            flow(unknown[name], all[name])
            for _, t in ipairs(tables) do flow(t.fields[name], all[name]) end
        end
        return all[name]
    end
    local function newTable(module)
        local t = { fields = {}, seen = {}, written = {}, module = module }
        tables[#tables + 1] = t
        return t
    end
    local function store(from, t, name)
        any(name)
        if t == nil then return flow(from, unknown[name]) end
        if not t.fields[name] then
            t.fields[name] = node()
            flow(t.fields[name], all[name])
        end
        flow(from, t.fields[name])
    end
    --- reads of a known table are settled when everything stored in it is known: later
    local reads = {}
    local function load(t, name)
        if t == nil then return any(name) end
        if not t.seen[name] then
            any(name)
            t.seen[name] = node()
            reads[#reads + 1] = { t, name, t.seen[name] }
        end
        return t.seen[name]
    end

    local YIELD = { kind = "yield" }
    local library = newTable()                  -- coroutine
    do
        local n = node()
        put(n, YIELD)
        store(n, library, "yield")
    end
    local globals = {}
    local function global(name)
        globals[name] = globals[name] or node()
        return globals[name]
    end

    --- the table a module's variable stands for, if it is one of the module's own, made there
    local function made(e)
        if e == nil then return false end
        if e.kind == "Table" then return true end
        return e.kind == "Call" and e.fn.kind == "Name" and not e.fn.var and e.fn.global == "setmetatable" and made(e.args[1])
    end
    local function required(fn, e)
        if e.kind ~= "Call" or e.fn.kind ~= "Name" or e.fn.var or e.fn.global ~= "require" then return nil end
        local a = e.args[1]
        return a and a.kind == "Constant" and chunks[fn.tokens[a.i].text:sub(2, -2)] or nil
    end
    local names = {}
    for name in pairs(chunks) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local chunk = chunks[name]
        for _, s in ipairs(chunk.block) do
            if s.kind == "Local" then
                for n, v in ipairs(s.vars) do
                    if v.assigned == 0 and made(s.values[n]) then v.table = newTable(name) end
                end
            elseif s.kind == "Return" and s.values[1] then
                local e = s.values[1]
                if e.kind == "Name" and e.var then chunk.table = e.var.table elseif made(e) then chunk.table = newTable(name) e.table = chunk.table end
            end
        end
    end
    --- variables that stand for another module: local X = require("x"), wherever
    local function requires(fn, block)
        for _, s in ipairs(block) do
            if s.kind == "Local" then
                for n, v in ipairs(s.vars) do
                    local m = s.values[n] and v.assigned == 0 and required(fn, s.values[n])
                    if m then v.table = m.table end
                end
            end
            if s.block then requires(fn, s.block) end
            for _, c in ipairs(s.clauses or {}) do requires(fn, c.block) end
            if s.other then requires(fn, s.other) end
        end
        if block == fn.block then for _, f in ipairs(fn.inner) do requires(f, f.block) end end
    end
    for _, name in ipairs(names) do requires(chunks[name], chunks[name].block) end

    --- the table an expression is, if that is known
    local function tableOf(fn, e)
        if e.kind == "Paren" then return tableOf(fn, e.inner) end
        if e.kind == "Name" then
            if e.var then return e.var.table end
            return e.global == "coroutine" and library or nil
        end
        local m = required(fn, e)
        return m and m.table or nil
    end

    -- names of fields whose own fields are read or that are counted with: no function comes into them by way of a
    -- variable (only where one is written down: name = function ...)
    local dataFields = {}
    for _, name in ipairs(names) do
        for _, d in ipairs(chunks[name].data) do
            if not tableOf(d[2], d[1].object) then dataFields[d[1].field] = true end
        end
    end
    --- a function by its own name: function ..., a local function, X.f of a known table
    local function isFunction(fn, e)
        if e.kind == "Name" then return e.var ~= nil and e.var.isFunction == true end
        if e.kind == "Index" then
            local t = e.field and tableOf(fn, e.object)
            return t ~= nil and t.written[e.field] == true
        end
        return e.kind == "Function"
    end
    --- what is stored; into a list only functions by their own name (nearly all of what goes through lists is data)
    local function keep(fn, e, from, t, name)
        local isList = name == listed(fn)
        if (isList or t == nil and dataFields[name]) and not isFunction(fn, e) then return end
        store(from, t, name)
    end

    --- the table whose functions an object has: setmetatable(..., X) and X.new(...)
    local function classOf(fn, e)
        if e == nil or e.kind ~= "Call" then return nil end
        if e.fn.kind == "Name" and not e.fn.var and e.fn.global == "setmetatable" then
            return e.args[2] and tableOf(fn, e.args[2])
        end
        return e.fn.kind == "Index" and e.fn.field == "new" and tableOf(fn, e.fn.object) or nil
    end

    local expression, statements
    local bodies = {}

    --- (a variable whose fields are read or that is counted with holds no function: nothing flows into it)
    local function variable(var)
        if var.data then return nil end
        var.node = var.node or node()
        return var.node
    end

    local function functionOf(fn)
        if fn.object then return fn.object end
        fn.object = { kind = "function", fn = fn }
        fn.results, fn.more = node(), node()
        statements(fn, fn.block)
        return fn.object
    end

    --- can e be a call of f: x:name(...) of a function with a self, x.name(...) of one without
    local function fits(fn, e, f)
        local first = f.kind == "function" and f.fn.params[1]
        local method = first and first.name == "self" or false
        if e.kind == "Method" then return method end
        if method and e.kind == "Call" and e.fn.kind == "Index" and not tableOf(fn, e.fn.object) then
            return e.args[1] ~= nil and e.args[1].kind == "Name"
        end
        return true
    end

    --- the results of calling whatever is in `callee`; given: the nodes of the arguments (the last may be several)
    local function call(fn, e, from, given)
        local results, callee = node(), node()
        e.callee, e.given = callee, given
        each(from, function(f)
            if not fits(fn, e, f) then return end
            put(callee, f)
            if f.kind ~= "function" then return end
            for n, g in ipairs(given) do
                local p = f.fn.params[n]
                if p then flow(g, variable(p)) else flow(g, f.fn.more) end
            end
            if given.several then
                for n = #given + 1, #f.fn.params do flow(given[#given], variable(f.fn.params[n])) end
                flow(given[#given], f.fn.more)
            end
            flow(f.fn.results, results)
        end)
        return results
    end

    local NOTHING = node()                      -- (a number, a text, a table: never given anything)
    local function nodesOf(fn, list)
        local out = {}
        for n, e in ipairs(list) do out[n] = expression(fn, e) or NOTHING end
        local last = list[#list]
        out.several = last and (last.kind == "Call" or last.kind == "Method" or last.kind == "Vararg")
        return out
    end

    --- functions of the library through which functions pass
    local LIBRARY = {}
    function LIBRARY.setmetatable(_, g) return g[1] end
    function LIBRARY.assert(_, g) return g[1] end
    function LIBRARY.pcall(e, g, fn)
        local rest = { unpack(g, 2) }
        rest.several = g.several
        e.hidden = "pcall"
        return g[1] and call(fn, e, g[1], rest)
    end
    function LIBRARY.xpcall(e, g, fn)
        e.hidden = "xpcall"
        return g[1] and call(fn, e, g[1], {})
    end
    function LIBRARY.unpack(_, _, fn) return any(listed(fn)) end
    LIBRARY.next, LIBRARY.rawget, LIBRARY["table.remove"] = LIBRARY.unpack, LIBRARY.unpack, LIBRARY.unpack
    LIBRARY["table.insert"] = function(e, g, fn)
        if #g >= 2 then keep(fn, e.args[#g], g[#g], nil, listed(fn)) end
    end
    LIBRARY["table.sort"] = function(e, g, fn)
        e.hidden = "table.sort"
        return g[2] and call(fn, e, g[2], { any(listed(fn)), any(listed(fn)) })
    end
    LIBRARY["coroutine.create"] = function(_, g, fn)
        -- (a stack of its own: what it calls is not waited for here)
        bodies[#bodies + 1] = g[1]
        call(fn, {}, g[1], {})
    end

    local function libraryName(e)
        if e.kind == "Name" and not e.var then return e.global end
        if e.kind == "Index" and e.field and e.object.kind == "Name" and not e.object.var then
            return e.object.global .. "." .. e.field
        end
        return nil
    end

    function expression(fn, e)
        local k = e.kind
        if k == "Name" then
            return e.var and variable(e.var) or global(e.global)
        elseif k == "Function" then
            local n = node()
            put(n, functionOf(e))
            return n
        elseif k == "Table" then
            for _, item in ipairs(e.items) do
                if item.key then expression(fn, item.key) end
                keep(fn, item.value, expression(fn, item.value), e.table, item.field or listed(fn))
            end
            return nil
        elseif k == "Index" then
            expression(fn, e.object)
            if e.key then expression(fn, e.key) end
            return load(tableOf(fn, e.object), e.field or listed(fn))
        elseif k == "Paren" then
            return expression(fn, e.inner)
        elseif k == "Binary" then
            local l, r = expression(fn, e.left), expression(fn, e.right)
            if e.op ~= "and" and e.op ~= "or" then return nil end
            local n = node()
            if e.op == "or" then flow(l, n) end
            flow(r, n)
            return n
        elseif k == "Unary" then
            expression(fn, e.right)
            return nil
        elseif k == "Vararg" then
            return fn.more
        elseif k == "Call" then
            local given = nodesOf(fn, e.args)
            local name = libraryName(e.fn)
            if name == "require" then return nil end
            if LIBRARY[name] then return LIBRARY[name](e, given, fn) end
            return call(fn, e, expression(fn, e.fn) or node(), given)
        elseif k == "Method" then
            expression(fn, e.object)
            local given = nodesOf(fn, e.args)
            local several = given.several
            table.insert(given, 1, NOTHING)
            given.several = several
            return call(fn, e, load(tableOf(fn, e.object), e.name), given)
        end
        return nil
    end

    local function assign(fn, targets, values)
        local nodes = nodesOf(fn, values)
        for n, t in ipairs(targets) do
            local from = nodes[n] or nodes.several and nodes[#nodes] or nil
            if t.kind == "Name" then
                flow(from, t.var and variable(t.var) or global(t.global))
            elseif t.kind == "Index" then
                expression(fn, t.object)
                if t.key then expression(fn, t.key) end
                keep(fn, values[n] or t, from, tableOf(fn, t.object), t.field or listed(fn))
            else
                flow(from, variable(t))             -- (the variable of a local)
            end
        end
    end

    function statements(fn, block)
        for _, s in ipairs(block) do
            local k = s.kind
            if k == "Local" then
                for n, v in ipairs(s.vars) do if s.values[n] and s.values[n].kind == "Table" then s.values[n].table = v.table end end
                for n, v in ipairs(s.vars) do
                    if not v.table and v.assigned == 0 then v.table = classOf(fn, s.values[n]) end
                end
                assign(fn, s.vars, s.values)
            elseif k == "LocalFunction" then
                if s.var.data then functionOf(s.fn) else put(variable(s.var), functionOf(s.fn)) end
            elseif k == "Function" then
                local n, t = node(), s.target
                local of = t.kind == "Index" and tableOf(fn, t.object)
                if of then of.written[t.field] = true end
                -- (self in a function of a table is that table, or made from it)
                local self = s.fn.params[1]
                if of and self and self.name == "self" and self.assigned == 0 then self.table = of end
                put(n, functionOf(s.fn))
                if t.kind == "Name" then
                    flow(n, t.var and variable(t.var) or global(t.global))
                else
                    expression(fn, t.object)
                    store(n, of or nil, t.field)

                end
            elseif k == "Assign" then
                assign(fn, s.targets, s.values)
            elseif k == "Call" then
                expression(fn, s.call)
            elseif k == "Do" then
                statements(fn, s.block)
            elseif k == "While" or k == "Repeat" then
                expression(fn, s.cond)
                statements(fn, s.block)
            elseif k == "If" then
                for _, c in ipairs(s.clauses) do
                    expression(fn, c.cond)
                    statements(fn, c.block)
                end
                if s.other then statements(fn, s.other) end
            elseif k == "For" then
                expression(fn, s.from)
                expression(fn, s.to)
                if s.step then expression(fn, s.step) end
                statements(fn, s.block)
            elseif k == "ForIn" then
                local nodes = nodesOf(fn, s.values)
                local first = s.values[1]
                local name = first.kind == "Call" and libraryName(first.fn)
                if name == "ipairs" or name == "pairs" then
                    for _, v in ipairs(s.vars) do flow(any(listed(fn)), variable(v)) end
                elseif nodes[1] ~= NOTHING then
                    -- (the loop calls its iterator itself)
                    local e = { kind = "ForIn", parts = {}, args = {}, i = s.i, hidden = "a for loop as its iterator" }
                    fn.calls[#fn.calls + 1] = e
                    local results = call(fn, e, nodes[1], {})
                    for _, v in ipairs(s.vars) do flow(results, variable(v)) end
                end
                statements(fn, s.block)
            elseif k == "Return" then
                for _, n in ipairs(nodesOf(fn, s.values)) do flow(n, fn.results) end
            end
        end
    end

    for _, name in ipairs(names) do functionOf(chunks[name]) end
    -- a field of a known table: the function written down for it (function X.name), or what was stored there and under that
    -- name in anything unknown; if it has none itself (it may come from its metatable), whatever has that name
    for _, r in ipairs(reads) do
        local t, name, to = r[1], r[2], r[3]
        if t.fields[name] then
            -- (or of another table of the module with that field: one of them may be made from the other)
            for _, o in ipairs(tables) do if o.module == t.module then flow(o.fields[name], to) end end
            if not t.written[name] then flow(unknown[name], to) end
        else
            flow(all[name], to)
        end
    end
    while #queue > 0 do
        local n = table.remove(queue)
        local new = n.new
        n.new = {}
        for _, v in ipairs(new) do
            for to in pairs(n.to) do put(to, v) end
            for i = 1, #n.on do n.on[i](v) end
        end
    end

    -- who waits
    local every = {}
    local function collect(fn)
        every[#every + 1] = fn
        fn.through = {}
        for _, p in ipairs(fn.params) do p.owner = fn end
        for _, f in ipairs(fn.inner) do collect(f) end
    end
    for _, name in ipairs(names) do collect(chunks[name]) end

    --- may what is in n wait: "yes", or the parameters of fn through which it may
    local function waiting(value)
        return value.kind == "yield" or value.kind == "function" and value.fn.waits == "always"
    end
    local function anyWaits(n)
        if n then for v in pairs(n.values) do if waiting(v) then return true end end end
        return false
    end
    --- a parameter of fn that only ever holds what it was given
    local function given(fn, e)
        while e and e.kind == "Paren" do e = e.inner end
        local p = e and e.kind == "Name" and e.var
        if p and p.param and p.fn == fn and p.assigned == 0 then return p end
        return nil
    end
    local function look(fn, e)
        local always, through = false, {}
        local p = e.kind == "Call" and given(fn, e.fn)
        if p then
            through[p] = true
        elseif e.callee then
            if next(e.callee.values) == nil then
                -- (somebody outside of the modules: it may call back what it is given)
                for n, a in ipairs(e.args) do
                    if isFunction(fn, a) and anyWaits(e.given[n + #e.given - #e.args]) then always = true end
                end
            end
            for v in pairs(e.callee.values) do
                if waiting(v) then always = true end
                if v.kind == "function" then
                    for q in pairs(v.fn.through) do
                        for n, own in ipairs(v.fn.params) do
                            if own == q then
                                local first = e.kind == "Method" and 1 or 0
                                local arg = e.args[n - first]
                                local passed = given(fn, arg)
                                if passed then
                                    through[passed] = true
                                elseif arg and anyWaits(e.given[n]) or not arg and e.given.several and anyWaits(e.given[#e.given]) then
                                    always = true
                                elseif n == 1 and first == 1 and anyWaits(e.given[1]) then
                                    always = true
                                end
                            end
                        end
                    end
                end
            end
        end
        return always, through
    end
    local changed = true
    while changed do
        changed = false
        for _, fn in ipairs(every) do
            for _, e in ipairs(fn.calls) do
                if e.callee then
                    local always, through = look(fn, e)
                    if always and fn.waits ~= "always" then fn.waits, changed = "always", true end
                    for p in pairs(through) do
                        if not fn.through[p] then fn.through[p], changed = true, true end
                    end
                end
            end
        end
    end
    -- (a function is converted if it waits at all, or if somebody gives it something that waits)
    for _, fn in ipairs(every) do
        for p in pairs(fn.through) do if anyWaits(p.node) then fn.given = true end end
    end
    -- and only what a coroutine's body calls can ever be under way then
    local function reach(fn)
        if fn.inside then return end
        fn.inside = true
        for _, e in ipairs(fn.calls) do
            if e.callee then
                for v in pairs(e.callee.values) do if v.kind == "function" then reach(v.fn) end end
            end
        end
    end
    for _, b in ipairs(bodies) do
        for v in pairs(b.values) do if v.kind == "function" then reach(v.fn) end end
    end
    for _, fn in ipairs(every) do
        if fn.inside and (fn.waits == "always" or fn.given) then
            fn.converted = true
            for _, e in ipairs(fn.calls) do
                if e.callee then
                    local always, through = look(fn, e)
                    for p in pairs(through) do if anyWaits(p.node) then always = true end end
                    if always then
                        e.waits = true
                        if e.hidden then
                            error(string.format("%s:%d: something that waits is given to %s: it cannot wait there",
                                                fn.name, fn.tokens[e.i].line, e.hidden), 0)
                        end
                    end
                end
            end
        end
    end
    return every
end

return Waits
