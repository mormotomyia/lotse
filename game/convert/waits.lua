--[[
Waits - which functions may be under way when the work waits for the next frame (coroutine.yield), over all modules at
once. Waits.find(chunks) marks them: fn.waits, and of their calls those that may wait: call.waits.

How: which functions and tables may be in which variable, field or result (a points-to analysis: every table and
every function counts once, wherever it was made; t[anything] is one field). Where nothing is known of an object,
because it comes from outside the modules, x.name and x:name are every function the modules have under that name. A function waits if it calls one that may wait. One that only waits through a
parameter (a `tick` handed on) counts as waiting only where something that waits is given for it: fn.through. Only what
the body of a coroutine calls can be under way then: the rest (RowTeam:update, which may plan at once) stays as it is.

Not certain, and it need not be: a call that waits though it is not marked here is noticed when it happens
(Loader.lua: "was not converted"), it never goes on wrongly.
]]

local Waits = {}

local LISTED, ANY = "[n]", "[?]"    -- the fields for t[a number] and for t[anything]: that may also be a name

--- the field t[key] is
local function fieldOf(key)
    local k = key.kind
    local number = k == "Unary" and key.op ~= "not" or k == "Binary" and not key.op:match("^%a") and key.op ~= ".."
            or k == "Name" and key.var and key.var.number or key.number
    return number and LISTED or ANY
end

--- chunks: { [module name] = chunk (Parse.source) }
function Waits.find(chunks)
    local queue = {}        -- nodes with new values
    local function node(what) return { values = {}, new = {}, to = {}, on = {}, what = what } end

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

    local tables, calls, bodies = {}, {}, {}
    local function table_(at)
        local t = { kind = "table", fields = {}, seen = {}, meta = node("meta"), at = at }
        tables[#tables + 1] = t
        return t
    end
    local function field(object, name)
        local f = object.fields[name]
        if f == nil then
            f = node(name)
            object.fields[name] = f
        end
        return f
    end
    --- what object.name may be: its own, what was put there by t[anything], its metatable's __index
    local function seen(object, name)
        local s = object.seen[name]
        if s then return s end
        s = node(name)
        object.seen[name] = s
        flow(field(object, name), s)
        if name ~= ANY then flow(field(object, ANY), s) else flow(field(object, LISTED), s) end
        each(object.meta, function(m)
            if m.kind == "table" then
                each(field(m, "__index"), function(index)
                    if index.kind == "table" then flow(seen(index, name), s) end
                end)
            end
        end)
        return s
    end
    local function load(from, name, to)
        each(from, function(o) if o.kind == "table" then flow(seen(o, name), to) end end)
    end
    local function store(from, name, to)
        each(to, function(o) if o.kind == "table" then flow(from, field(o, name)) end end)
    end

    local NOTHING = node("nothing")         -- (a number, a text: never given anything)
    local YIELD = { kind = "yield" }
    local modules, globals = {}, {}
    local function global(name)
        globals[name] = globals[name] or node(name)
        return globals[name]
    end
    local library = table_("coroutine")
    put(field(library, "yield"), YIELD)
    put(global("coroutine"), library)

    local expression, statements

    local function variable(var)
        var.node = var.node or node(var.name)
        return var.node
    end

    local function functionOf(fn)
        if fn.object then return fn.object end
        fn.object = { kind = "function", fn = fn }
        fn.results, fn.more = node("results"), node("...")
        statements(fn, fn.block)
        return fn.object
    end

    --- the results of calling whatever is in `callee`; given: the nodes of the arguments (the last may be several)
    local function call(fn, e, callee, given)
        local results = node("results")
        e.callee, e.given = callee, given
        calls[#calls + 1] = e
        each(callee, function(f)
            if f.kind ~= "function" then return end
            for n, g in ipairs(given) do
                local p = f.fn.params[n]
                flow(g, p and variable(p) or f.fn.more)
            end
            if given.several then
                for n = #given + 1, #f.fn.params do flow(given[#given], variable(f.fn.params[n])) end
                flow(given[#given], f.fn.more)
            end
            flow(f.fn.results, results)
        end)
        return results
    end

    local function nodesOf(fn, list)
        local out = {}
        for n, e in ipairs(list) do out[n] = expression(fn, e) or NOTHING end
        local last = list[#list]
        out.several = last and (last.kind == "Call" or last.kind == "Method" or last.kind == "Vararg")
        return out
    end

    --- functions of the game's and LuaJIT's library through which functions or tables pass
    local LIBRARY = {}
    function LIBRARY.setmetatable(_, g)
        if g[1] and g[2] then
            each(g[1], function(o) if o.kind == "table" then flow(g[2], o.meta) end end)
        end
        return g[1]
    end
    function LIBRARY.assert(_, g) return g[1] end
    function LIBRARY.pcall(e, g, fn)
        local rest = { unpack(g, 2) }
        rest.several = g.several
        e.hidden = "pcall"
        return g[1] and call(fn, e, g[1], rest)
    end
    LIBRARY.xpcall = function(e, g, fn)
        e.hidden = "xpcall"
        return g[1] and call(fn, e, g[1], {})
    end
    function LIBRARY.unpack(_, g)
        local r = node("unpack")
        if g[1] then load(g[1], ANY, r) end
        return r
    end
    function LIBRARY.next(_, g)
        local r = node("next")
        if g[1] then each(g[1], function(o)
            if o.kind ~= "table" then return end
            for name in pairs(o.fields) do flow(o.fields[name], r) end
        end) end
        return r
    end
    function LIBRARY.rawget(_, g) return LIBRARY.unpack(_, g) end
    LIBRARY["table.insert"] = function(_, g)
        if #g >= 2 then store(g[#g], LISTED, g[1]) end
    end
    LIBRARY["table.remove"] = LIBRARY.unpack
    LIBRARY["table.sort"] = function(e, g, fn)
        if not g[2] then return nil end
        local item = node("item")
        load(g[1], LISTED, item)
        e.hidden = "table.sort"
        return call(fn, e, g[2], { item, item })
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
            local n = node("function")
            put(n, functionOf(e))
            return n
        elseif k == "Table" then
            local o, n = table_(e), node("table")
            put(n, o)
            for _, item in ipairs(e.items) do
                if item.key then expression(fn, item.key) end
                flow(expression(fn, item.value), field(o, item.field or item.key and fieldOf(item.key) or LISTED))
            end
            return n
        elseif k == "Index" then
            local from, name = expression(fn, e.object), e.field or fieldOf(e.key)
            local to = node(name)
            if e.key then expression(fn, e.key) end
            if from then load(from, name, to) end
            return to
        elseif k == "Paren" then
            return expression(fn, e.inner)
        elseif k == "Binary" then
            local l, r = expression(fn, e.left), expression(fn, e.right)
            if e.op ~= "and" and e.op ~= "or" then return nil end
            local n = node(e.op)
            if e.op == "or" then flow(l, n) end
            flow(r, n)
            return n
        elseif k == "Unary" then
            expression(fn, e.right)
            return nil
        elseif k == "Vararg" then
            return fn.more
        elseif k == "Call" then
            local name = libraryName(e.fn)
            if name == "require" and e.args[1] and e.args[1].kind == "Constant" then
                local of = fn.tokens[e.args[1].i].text:sub(2, -2)
                if modules[of] then return modules[of] end
                return nil
            end
            local given = nodesOf(fn, e.args)
            if LIBRARY[name] then return LIBRARY[name](e, given, fn) end
            return call(fn, e, expression(fn, e.fn) or node("?"), given)
        elseif k == "Method" then
            local object, callee = expression(fn, e.object) or node("?"), node(e.name)
            load(object, e.name, callee)
            local given = nodesOf(fn, e.args)
            local several = given.several
            table.insert(given, 1, object)
            given.several = several
            return call(fn, e, callee, given)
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
                local to = expression(fn, t.object)
                if t.key then expression(fn, t.key) end
                if from and to then store(from, t.field or fieldOf(t.key), to) end
            else
                flow(from, variable(t))             -- (the variable of a local)
            end
        end
    end

    function statements(fn, block)
        for _, s in ipairs(block) do
            local k = s.kind
            if k == "Local" then
                assign(fn, s.vars, s.values)
            elseif k == "LocalFunction" then
                put(variable(s.var), functionOf(s.fn))
            elseif k == "Function" then
                local n = node("function")
                put(n, functionOf(s.fn))
                if s.target.kind == "Name" then
                    flow(n, s.target.var and variable(s.target.var) or global(s.target.global))
                else
                    local to = expression(fn, s.target.object)
                    if to then store(n, s.target.field, to) end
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
                s.vars[1].number = true
                expression(fn, s.from)
                expression(fn, s.to)
                if s.step then expression(fn, s.step) end
                statements(fn, s.block)
            elseif k == "ForIn" then
                local first = s.values[1]
                local name = first.kind == "Call" and libraryName(first.fn)
                if name == "ipairs" or name == "pairs" then
                    local t = expression(fn, first.args[1])
                    if t then
                        for n, v in ipairs(s.vars) do
                            if name == "pairs" then flow(LIBRARY.next(nil, { t }), variable(v))
                            elseif n == 2 then load(t, LISTED, variable(v)) end
                        end
                    end
                else
                    local nodes = nodesOf(fn, s.values)
                    -- (the loop calls its iterator itself)
                    local e = { kind = "ForIn", parts = {}, args = {}, i = s.i, hidden = "a for loop as its iterator" }
                    fn.calls[#fn.calls + 1] = e
                    local results = call(fn, e, nodes[1], {})
                    for _, v in ipairs(s.vars) do flow(results, variable(v)) end
                end
                statements(fn, s.block)
            elseif k == "Return" then
                for _, n in ipairs(nodesOf(fn, s.values)) do flow(n, fn.results) end
                if #s.values == 1 and fn.outer == nil then fn.gives = true end
            end
        end
    end

    local names = {}
    for name in pairs(chunks) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do modules[name] = node(name) end
    for _, name in ipairs(names) do
        functionOf(chunks[name])
        flow(chunks[name].results, modules[name])
    end
    local function settle()
        while #queue > 0 do
            local n = table.remove(queue)
            local new = n.new
            n.new = {}
            for _, v in ipairs(new) do
                for to in pairs(n.to) do put(to, v) end
                for i = 1, #n.on do n.on[i](v) end
            end
        end
    end
    settle()
    --- calls of x.name(...) and x:name(...) with nothing known of x: whatever has that name
    repeat
        local named, more = {}, false
        for _, t in ipairs(tables) do
            for name, f in pairs(t.fields) do
                for v in pairs(f.values) do
                    if v.kind == "function" then
                        named[name] = named[name] or {}
                        named[name][v] = true
                    end
                end
            end
        end
        for _, e in ipairs(calls) do
            local name = e.kind == "Method" and e.name or e.kind == "Call" and e.fn.kind == "Index" and e.fn.field
            if name and named[name] and next(e.callee.values) == nil then
                more = true
                for v in pairs(named[name]) do put(e.callee, v) end
            end
        end
        settle()
    until not more

    -- who waits
    local all = {}
    local function collect(fn)
        all[#all + 1] = fn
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
        for _, fn in ipairs(all) do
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
    for _, fn in ipairs(all) do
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
    for _, fn in ipairs(all) do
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
    return all
end

return Waits
