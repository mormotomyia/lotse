--[[
Convert - functions that wait for the next frame (coroutine.yield somewhere below them) into ones that can do so without
coroutines, which the game's Lua does not have. The lab keeps its sources; game/build.lua converts them.

  Convert.modules({ [module name] = source }) -> { [module name] = source }, report
  An error "module:line: ..." if there is anything it cannot convert. What does not wait stays as it is, letter by letter.

How. A function runs as before. When something it calls waits (S_.w is set when the call comes back), it puts its
variables and the number of that call into a frame (S_.frame) and returns; so does its caller, down to the resume. To go
on, the resume calls the functions again from the outside in (S_.r is set): each takes its frame, jumps over everything
to that call, and instead of calling it anew goes on with the next frame (S_.go). There is no goto, so "jumps over" is:
every stretch between two such calls stands in `if not pc_ then ... end`, and loops and branches are entered by number.

What is kept in mind:
  locals        those used beyond their stretch are declared at the start of their block and saved. One that a closure
                shares and somebody assigns later is kept in a table, so both still see the same one
  return f()    leaves no variables behind: S_.tail notes only which function goes on
  a and f()     is written out as ifs, f() + g() with temporary variables, in the same order
  for k, v in   goes on with the same iterator; the round under way is handed its k and v again (S_.again)
  lines         every token stays on its line, so an error names the line of the lab's source
Which functions: waits.lua. S_ is the third parameter of every module (game/FS25_Lotse/scripts/Loader.lua).
]]

local HERE = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]") or "."):gsub("\\", "/")
local Parse = dofile(HERE .. "/parse.lua")
local Waits = dofile(HERE .. "/waits.lua")

local Convert = { Parse = Parse, Waits = Waits }

local AT_ONCE = 16                  -- variables assigned in one go (registers are few)
local KEEPS = 3                     -- a frame: its function, the number of the call, what was called; then the variables

---------------------------------------------------------------------------------------------------------------------
-- what a function becomes: blocks of items
---------------------------------------------------------------------------------------------------------------------
-- An item is one of
--   { kind = "code", parts }                                  no call that waits in it
--   { kind = "call", k, callee, parts, targets, pack }        one that does
--   { kind = "if", clauses = { { cond, block, last } }, other }, "do", "while", "repeat", "for", "in"
-- and has first and last, the numbers of the calls in it. parts: what to write, in order: { i, j } (those tokens), text,
-- or such a list again. A block also has hoist: the variables declared at its start.

local Maker = {}
Maker.__index = Maker

local function fail(fn, i, what)
    error(string.format("%s:%d: the converter cannot handle %s", fn.name, fn.tokens[i].line, what), 0)
end

--- does a call that waits lie in it (not in a function inside it)
local function waits(e)
    if e.site == nil then
        e.site = e.waits == true
        for _, p in ipairs(e.parts) do if p.kind ~= "Function" and waits(p) then e.site = true end end
    end
    return e.site
end

local function anyOf(list)
    for _, e in ipairs(list) do if e.kind ~= "Function" and waits(e) then return true end end
    return false
end

local function isCall(e) return e.kind == "Call" or e.kind == "Method" end

--- return f(...), f waits, its arguments do not
local function isTail(s)
    if s.kind ~= "Return" or #s.values ~= 1 then return false end
    local e = s.values[1]
    return isCall(e) and e.waits and not anyOf(e.parts)
end

local blockWaits

--- does the statement need a number: a call that waits after which something is left to do
local function numbered(s)
    if s.needs == nil then
        local k, yes = s.kind, false
        if k == "Local" or k == "Assign" then yes = anyOf(s.values) or k == "Assign" and anyOf(s.targets)
        elseif k == "Call" then yes = waits(s.call)
        elseif k == "Do" then yes = blockWaits(s.block)
        elseif k == "While" or k == "Repeat" then yes = waits(s.cond) or blockWaits(s.block)
        elseif k == "If" then
            for _, c in ipairs(s.clauses) do if waits(c.cond) or blockWaits(c.block) then yes = true end end
            if s.other and blockWaits(s.other) then yes = true end
        elseif k == "For" then yes = anyOf({ s.from, s.to, s.step }) or blockWaits(s.block)
        elseif k == "ForIn" then yes = anyOf(s.values) or blockWaits(s.block)
        elseif k == "Return" then yes = anyOf(s.values) and not isTail(s)
        end
        s.needs = yes
    end
    return s.needs
end

function blockWaits(block)
    for _, s in ipairs(block) do if numbered(s) then return true end end
    return false
end

local function newBlock() return { hoist = {} } end

local function code(block, parts)
    block[#block + 1] = { kind = "code", parts = parts }
end

function Maker:temp(block)
    self.temps = self.temps + 1
    local var = { out = "t" .. self.temps .. "_" }
    block.hoist[#block.hoist + 1] = var
    return var.out
end

--- an expression that is still the same after somebody else has run
local function stable(fn, e)
    if e.kind == "Constant" then return true end
    if e.kind == "Paren" then return stable(fn, e.inner) end
    if e.kind == "Name" then
        if not e.var then return true end           -- (a global: the library)
        return e.var.assigned == 0 or e.var.fn == fn and not e.var.captured
    end
    if e.kind == "Index" and e.field then
        local o = e.object
        return o.kind == "Name" and not o.var       -- (math.max)
    end
    return false
end

--- a name, or a.b.c of one: may be worked out twice
local function chain(e)
    return e.kind == "Name" or e.kind == "Index" and e.field ~= nil and chain(e.object)
end

--- a call that waits itself and nothing in it does: what is called (or the object of the method), all of it
local function direct(e)
    local of = e.parts[1]
    local first = { { of.i, of.j } }
    return { first, { of.j + 1, e.j } }, first
end

--- the expression's parts; the calls that wait in it go before it, into block, and so does what has to be worked out
--- before them. several: all of its results are wanted (the last one of a list)
function Maker:expression(e, block, several)
    local fn, k = self.fn, e.kind
    if not waits(e) then return { { e.i, e.j } } end

    if k == "Binary" and (e.op == "and" or e.op == "or") and waits(e.right) then
        local t = self:temp(block)
        code(block, { t, " = ", self:expression(e.left, block) })
        local item, inner = { kind = "if", first = self.calls + 1 }, newBlock()
        code(inner, { t, " = ", self:expression(e.right, inner) })
        item.clauses = { { cond = { e.op == "and" and t or "not " .. t }, block = inner, last = self.calls } }
        item.last = self.calls
        block[#block + 1] = item
        return { t }
    end

    -- the parts in their order: what comes before the last one that waits must not change any more
    local lastOne = 0
    for n, p in ipairs(e.parts) do if p.kind ~= "Function" and waits(p) then lastOne = n end end
    local open = false                          -- may its last part give several values
    if k == "Call" or k == "Method" then open = #e.parts > 1
    elseif k == "Table" then
        local item = e.items[#e.items]
        open = not (item.key or item.field)
    end
    local out, first, at = {}, nil, e.i
    for n, p in ipairs(e.parts) do
        if p.i > at then out[#out + 1] = { at, p.i - 1 } end
        local own
        if p.kind ~= "Function" and waits(p) then
            own = self:expression(p, block, open and n == #e.parts and isCall(p))
            if n < lastOne and type(own[1]) ~= "string" then
                -- (what is left of it comes before the next one that waits)
                local t = self:temp(block)
                code(block, { t, " = ", own })
                own = { t }
            end
        elseif n < lastOne and not stable(fn, p) then
            own = { self:temp(block) }
            code(block, { own[1], " = ", { p.i, p.j } })
        else
            own = { { p.i, p.j } }
        end
        first = first or own
        out[#out + 1] = own
        at = p.j + 1
    end
    if at <= e.j then out[#out + 1] = { at, e.j } end
    if not e.waits then return out end
    local t = self:temp(block)
    self:call(block, e, out, first, { t }, several)
    return { several and "S_.unpack(" .. t .. ")" or t }
end

--- the item of a call that waits. first: the parts of what is called (or of the object whose method it is), one of parts
function Maker:call(block, e, parts, first, targets, pack)
    if not chain(e.parts[1]) and type(first[1]) ~= "string" then
        -- (x[i].f(...): worked out once, and kept)
        local t = self:temp(block)
        code(block, { t, " = ", first })
        for n, p in ipairs(parts) do if p == first then parts[n] = t end end
        first = { t }
    end
    self.calls = self.calls + 1
    block[#block + 1] = { kind = "call", k = self.calls, first = self.calls, last = self.calls, parts = parts,
                          callee = e.kind == "Method" and { first, "." .. e.name } or first, targets = targets, pack = pack }
end

--- the values of a list, each as parts (what waits in them gone before); wanted: how many of them (nil: all there are)
function Maker:values(list, block, wanted)
    local out, last = {}, 0
    for n, e in ipairs(list) do if e.kind ~= "Function" and waits(e) then last = n end end
    for n, e in ipairs(list) do
        local here = e.kind ~= "Function" and waits(e)
        if n < last and (here or not stable(self.fn, e)) then
            local parts = here and self:expression(e, block) or { { e.i, e.j } }
            out[n] = { self:temp(block) }
            code(block, { out[n][1], " = ", parts })
        elseif here and n == #list and isCall(e) and (wanted == nil or wanted > n) then
            if wanted and e.waits and not anyOf(e.parts) then
                local targets = {}
                for _ = n, wanted do targets[#targets + 1] = self:temp(block) end
                local parts, first = direct(e)
                self:call(block, e, parts, first, targets)
                out[n] = { table.concat(targets, ", ") }
            else
                out[n] = self:expression(e, block, true)
            end
        else
            out[n] = here and self:expression(e, block) or { { e.i, e.j } }
        end
    end
    local parts = {}
    for n, p in ipairs(out) do
        if n > 1 then parts[#parts + 1] = ", " end
        parts[#parts + 1] = p
    end
    return parts
end

--- its name, or another one if something else in this function is called the same
function Maker:nameFor(v)
    local fn = self.fn
    for i = fn.i, fn.j do
        local t = fn.tokens[i]
        if t.text == v.name and (t.global or t.var and t.var ~= v) then
            local n = 2
            while self.words[v.name .. "_" .. n] do n = n + 1 end
            self.words[v.name .. "_" .. n] = true
            return v.name .. "_" .. n
        end
    end
    return v.name
end

--- the locals a statement declares in this block go to the block's start, if they are used beyond the stretch (nil: the
--- statement is one of its own)
function Maker:declares(s, block, stretch)
    local vars = s.kind == "Local" and s.vars or s.kind == "LocalFunction" and { s.var } or {}
    local beyond = stretch == nil
    for _, v in ipairs(vars) do
        for _, r in ipairs(v.refs) do if stretch and (r < stretch.i or r > stretch.j) then beyond = true end end
    end
    if not beyond or #vars == 0 then return end
    for _, v in ipairs(vars) do
        block.hoist[#block.hoist + 1] = v
        v.boxed = v.captured and v.assigned > 0
        v.out = self:nameFor(v)
    end
    s.hoisted = true
    self.special[s.i] = s
end

function Maker:statements(list, block)
    local n = 1
    while n <= #list do
        local s = list[n]
        if numbered(s) then
            self:declares(s, block, nil)
            self:statement(s, block)
            n = n + 1
        else
            local m = n
            while list[m + 1] and not numbered(list[m + 1]) do m = m + 1 end
            local stretch = { i = s.i, j = list[m].j }
            for q = n, m do self:declares(list[q], block, stretch) end
            code(block, { { stretch.i, stretch.j } })
            n = m + 1
        end
    end
end

function Maker:inner(list)
    local block = newBlock()
    self:statements(list, block)
    return block
end

--- the variable of a loop
function Maker:loops(v)
    if v.assigned > 0 then fail(self.fn, v.i, "a loop's own variable that is assigned in the loop") end
    v.out = self:nameFor(v)
end

function Maker:statement(s, block)
    local k, fn = s.kind, self.fn
    local item
    if k == "Call" then
        local e = s.call
        if e.waits and not anyOf(e.parts) then
            local parts, first = direct(e)
            self:call(block, e, parts, first, {})
        elseif e.waits then
            self:expression(e, block)
        else
            code(block, self:expression(e, block))
        end
    elseif k == "Local" or k == "Assign" then
        self:assignment(s, block)
    elseif k == "Return" then
        code(block, { "return ", self:values(s.values, block) })
    elseif k == "Do" then
        item = { kind = "do", first = self.calls + 1 }
        item.block = self:inner(s.block)
    elseif k == "While" then
        item = { kind = "while", first = self.calls + 1 }
        if waits(s.cond) then
            item.block = newBlock()
            code(item.block, { "if not (", self:expression(s.cond, item.block), ") then break end" })
            self:statements(s.block, item.block)
        else
            item.cond = { { s.cond.i, s.cond.j } }
            item.block = self:inner(s.block)
        end
    elseif k == "Repeat" then
        item = { kind = "repeat", first = self.calls + 1 }
        item.block = self:inner(s.block)
        item.cond = self:expression(s.cond, item.block)
    elseif k == "If" then
        self:branches(s, 1, block)
    elseif k == "For" or k == "ForIn" then
        for _, v in ipairs(s.vars) do self:loops(v) end
        item = { kind = k == "For" and "for" or "in", vars = s.vars, step = s.step ~= nil }
        item.header = self:values(k == "For" and { s.from, s.to, s.step } or s.values, block, 3)
        item.first = self.calls + 1
        item.block = self:inner(s.block)
        self.temps = self.temps + 1
        item.id = self.temps
    else
        fail(fn, s.i, "this statement")
    end
    if item then
        item.last = self.calls
        block[#block + 1] = item
    end
end

function Maker:branches(s, n, block)
    local c = s.clauses[n]
    local cond = self:expression(c.cond, block)
    local item = { kind = "if", clauses = {}, first = self.calls + 1 }
    while c do
        local inner = self:inner(c.block)
        item.clauses[#item.clauses + 1] = { cond = cond, block = inner, last = self.calls }
        n = n + 1
        c = s.clauses[n]
        if c and waits(c.cond) then
            -- (elseif f() then, f waits: else, and an if of its own)
            item.other = newBlock()
            self:branches(s, n, item.other)
            break
        end
        cond = c and { { c.cond.i, c.cond.j } }
    end
    if not item.other and s.other then item.other = self:inner(s.other) end
    item.last = self.calls
    block[#block + 1] = item
end

function Maker:assignment(s, block)
    local fn = self.fn
    if s.kind == "Assign" and anyOf(s.targets) then fail(fn, s.i, "an assignment to something that has to be waited for") end
    local targets, one = s.kind == "Local" and s.vars or s.targets, s.values[1]
    -- straight from the call into the function's own variables, if nobody else sees them
    local names, plain = {}, 0
    for n, t in ipairs(targets) do
        local var = s.kind == "Local" and t or t.kind == "Name" and t.var
        if var and var.fn == fn and not var.boxed then names[n], plain = var.out or var.name, plain + 1 end
    end
    if #s.values == 1 and one.waits and not anyOf(one.parts) and plain == #targets then
        local parts, first = direct(one)
        self:call(block, one, parts, first, names)
        return
    end
    local values = self:values(s.values, block, #targets)
    local parts = {}
    for n, t in ipairs(targets) do
        if n > 1 then parts[#parts + 1] = ", " end
        parts[#parts + 1] = s.kind == "Local" and t.out or { { t.i, t.j } }
    end
    parts[#parts + 1] = " = "
    parts[#parts + 1] = values
    if s.kind == "Local" then
        for _, v in ipairs(targets) do if v.boxed then parts[#parts + 1] = " " .. v.out .. " = { " .. v.out .. " }" end end
    end
    code(block, parts)
end

---------------------------------------------------------------------------------------------------------------------
-- writing it
---------------------------------------------------------------------------------------------------------------------

local Writer = {}
Writer.__index = Writer

function Writer:text(s)
    self.out[#self.out + 1] = s
end

--- a token, on its line
function Writer:token(i)
    local t = self.tokens[i]
    if self.line < t.line then
        self.out[#self.out + 1] = ("\n"):rep(t.line - self.line)
        self.line = t.line
    end
    local text, v = t.text, t.var
    if v then
        text = v.out or text
        if v.boxed and not self.raw then text = text .. "[1]" end
    end
    self.out[#self.out + 1] = " " .. text
    local _, more = t.text:gsub("\n", "")
    self.line = self.line + more
end

function Writer:tokensOf(i, j)
    while i <= j do
        local s = self.special[i]
        if s and s.j <= j then
            i = self:change(s)
        else
            self:token(i)
            i = i + 1
        end
    end
end

function Writer:parts(parts)
    for _, p in ipairs(parts) do
        if type(p) == "string" then self:text(" " .. p)
        elseif type(p[1]) == "number" then self:tokensOf(p[1], p[2])
        else self:parts(p) end
    end
end

local function quoted(fn) return string.format("%q", fn.id) end

--- what starts at a token and is not written as it stands: a function that waits, a local declared before, the return of
--- a call that waits -> the token after it
function Writer:change(s)
    self.special[s.i] = nil
    if s.kind == "Function" and s.parts then
        self:whole(s)
        return s.j + 1
    elseif s.kind == "Local" then
        self.raw = true
        for n, v in ipairs(s.vars) do
            if n > 1 then self:text(",") end
            self:token(v.i)
        end
        self.raw = false
        self:text(" =")
        if #s.values == 0 then
            self:text(" nil")
        else
            self:tokensOf(s.values[1].i, s.values[#s.values].j)
        end
        for _, v in ipairs(s.vars) do if v.boxed then self:text(" " .. v.out .. " = { " .. v.out .. " }") end end
    elseif s.kind == "LocalFunction" then
        local v = s.var
        if not s.hoisted then self:text(" local " .. v.name) end
        if v.boxed then self:text(" " .. v.out .. " = {}") end
        self:token(v.i)
        self:text(" =")
        if s.fn.converted then
            self:whole(s.fn)
        else
            -- (local function f: the function from its "function" on, without the name)
            self:token(s.fn.i)
            self:tokensOf(s.fn.i + 2, s.fn.j)
        end
    elseif s.kind == "Function" then
        local t = s.target
        self:tokensOf(t.i, s.method and t.j - 2 or t.j)
        if s.method then self:text("." .. t.field) end
        self:text(" =")
        self:whole(s.fn)
    elseif s.kind == "Return" then
        local e = s.values[1]
        self:text(" return S_.tail(" .. quoted(self.fn) .. ",")
        self:tokensOf(e.parts[1].i, e.parts[1].j)
        if e.kind == "Method" then self:text("." .. e.name) end
        self:text(",")
        self:tokensOf(e.i, e.j)
        self:text(")")
    end
    return s.j + (s.semicolon and 2 or 1)
end

local function slot(n) return "fr_[" .. (n + KEEPS) .. "]" end

--- the variables active[from ...] as they were
local function taken(active, from)
    local names, slots = {}, {}
    for n = from, #active do names[#names + 1], slots[#slots + 1] = active[n].out, slot(n) end
    return " " .. table.concat(names, ", ") .. " = " .. table.concat(slots, ", ")
end

--- a block: its variables, then its items; code between two calls that wait is jumped over when it goes on
function Writer:block(block, active)
    local before, lastCall, take = #active, 0, nil
    for _, v in ipairs(block.hoist) do active[#active + 1] = v end
    for n, item in ipairs(block) do if item.last and item.last >= item.first then lastCall = n end end
    if #block.hoist > 0 then
        local names = {}
        for n, v in ipairs(block.hoist) do names[n] = v.out end
        self:text(" local " .. table.concat(names, ", "))
        if lastCall > 0 then take = taken(active, before + 1) end
    end
    local n = 1
    while n <= #block do
        if n > lastCall then
            self:parts(block[n].parts or {})
            if block[n].kind ~= "code" then self:item(block[n], active, true) end
            n = n + 1
        elseif block[n].kind == "code" or block[n].kind == "call" then
            -- a stretch and the call that waits after it, if there is one: told apart once
            self:text(" if not pc_ then")
            while block[n].kind == "code" do
                self:parts(block[n].parts)
                n = n + 1
            end
            local call = block[n].kind == "call" and block[n]
            if call then self:called(call, true) end
            self:text(" else" .. (take or ""))
            if call then
                if n < lastCall then self:text(" if pc_ == " .. call.k .. " then") end
                self:text(" pc_ = nil")
                self:called(call, false)
                if n < lastCall then self:text(" end") end
                n = n + 1
            end
            self:text(" end")
            if call then self:saved(call, active) end
        else
            if take then self:text(" if pc_ then" .. take .. " end") end
            self:item(block[n], active, n >= lastCall)
            n = n + 1
        end
        take = nil
    end
    for m = #active, before + 1, -1 do active[m] = nil end
end

--- a call that waits: for the first time, or on to where it waited
function Writer:called(item, first)
    if #item.targets > 0 then self:text(" " .. table.concat(item.targets, ", ") .. " =") end
    if item.pack then self:text(" S_.pack(") end
    if first then self:parts(item.parts) else self:text(" S_.go(fr_)") end
    if item.pack then self:text(")") end
end

--- after it: did it wait
function Writer:saved(item, active)
    self:text(" if S_.w then " .. (#active > 0 and "local f_ = " or "") .. "S_.frame(" .. quoted(self.fn) .. ", " .. item.k .. ",")
    self:parts(item.callee)
    self:text(")")
    for from = 1, #active, AT_ONCE do
        local names, slots = {}, {}
        for n = from, math.min(#active, from + AT_ONCE - 1) do
            names[#names + 1], slots[#slots + 1] = active[n].out, "f_[" .. (n + KEEPS) .. "]"
        end
        self:text(" " .. table.concat(slots, ", ") .. " = " .. table.concat(names, ", "))
    end
    self:text(" return end")
end

--- final: no call that waits comes after it in its block, so if one is looked for it is in here
function Writer:item(item, active, final)
    local k = item.kind
    local guarded = not final and k ~= "if"
    local before = #active
    if guarded then self:text(" if not pc_ or pc_ <= " .. item.last .. " then") end
    if k == "if" and final and #item.clauses == 1 and not item.other then
        self:text(" if pc_ or (")
        self:parts(item.clauses[1].cond)
        self:text(") then")
        self:block(item.clauses[1].block, active)
        self:text(" end")
    elseif k == "if" then
        local from = item.first
        for n, c in ipairs(item.clauses) do
            self:text((n == 1 and " if " or " elseif ") .. (c.last >= from and "pc_ and pc_ <= " .. c.last .. " or " or "")
                      .. "not pc_ and (")
            self:parts(c.cond)
            self:text(") then")
            self:block(c.block, active)
            from = c.last + 1
        end
        if item.other then
            if final then self:text(" else")
            elseif item.last >= from then self:text(" elseif not pc_ or pc_ <= " .. item.last .. " then")
            else self:text(" elseif not pc_ then") end
            self:block(item.other, active)
        end
        self:text(" end")
    elseif k == "do" then
        self:text(" do")
        self:block(item.block, active)
        self:text(" end")
    elseif k == "while" then
        self:text(item.cond and " while pc_ or (" or " while true do")
        if item.cond then
            self:parts(item.cond)
            self:text(") do")
        end
        self:block(item.block, active)
        self:text(" end")
    elseif k == "repeat" then
        self:text(" repeat")
        self:block(item.block, active)
        self:text(" until")
        self:parts(item.cond)
    elseif k == "for" then
        local names = { "from" .. item.id .. "_", "to" .. item.id .. "_", item.step and "step" .. item.id .. "_" or nil }
        active[before + 1] = item.vars[1]
        for m = 2, #names do active[before + m] = { out = names[m] } end
        local slots = {}
        for m = 1, #names do slots[m] = slot(before + m) end
        local all = table.concat(names, ", ")
        self:text(" do local " .. all .. " if pc_ then " .. all .. " = " .. table.concat(slots, ", ") .. " else " .. all .. " =")
        self:parts(item.header)
        self:text(" end for " .. item.vars[1].out .. " = " .. all .. " do")
        self:block(item.block, active)
        self:text(" end end")
    elseif k == "in" then
        local f, s, c, g = "f" .. item.id .. "_", "s" .. item.id .. "_", "c" .. item.id .. "_", "g" .. item.id .. "_"
        active[before + 1], active[before + 2] = { out = f }, { out = s }
        local names, slots = {}, {}
        for m, v in ipairs(item.vars) do
            active[#active + 1] = v
            names[m], slots[m] = v.out, slot(#active)
        end
        self:text(string.format(" do local %s, %s, %s, %s if pc_ then %s, %s = %s, %s %s = S_.again(%s, %s) else %s, %s, %s =",
                                f, s, c, g, f, s, slot(before + 1), slot(before + 2), g, f, table.concat(slots, ", "), f, s, c))
        self:parts(item.header)
        self:text(string.format(" %s = %s end for %s in %s, %s, %s do", g, f, table.concat(names, ", "), g, s, c))
        self:block(item.block, active)
        self:text(" end end")
    end
    for m = #active, before + 1, -1 do active[m] = nil end
    if guarded then self:text(" end") end
end

--- a converted function, as an expression
function Writer:whole(fn)
    local outer = self.fn
    self.fn = fn
    self:text(" S_.is(" .. quoted(fn) .. ", function(")
    local active, boxes = {}, ""
    for n, p in ipairs(fn.params) do
        self:text((n > 1 and ", " or "") .. p.name)
        active[n] = { out = p.name }
        if p.boxed then boxes = boxes .. " " .. p.name .. " = { " .. p.name .. " }" end
    end
    if fn.vararg then self:text(#fn.params > 0 and ", ..." or "...") end
    self:text(")")
    if fn.made then
        self:text(" local pc_, fr_ if S_.r then fr_ = S_.enter(" .. quoted(fn) .. ") pc_ = fr_[2]"
                  .. (#active > 0 and taken(active, 1) or "") .. (boxes ~= "" and " else" .. boxes or "") .. " end")
        self:block(fn.made, active)
    elseif #fn.block > 0 then
        self:tokensOf(fn.block.i, fn.block.j)
    end
    self:token(fn.j)
    self:text(")")
    self.fn = outer
end

---------------------------------------------------------------------------------------------------------------------

--- the module's text: what is outside of converted functions letter by letter, those written anew
local function write(chunk, source, special, tops)
    local writer = setmetatable({ tokens = chunk.tokens, special = special, out = {}, line = 1, fn = chunk }, Writer)
    local at = 1
    for _, fn in ipairs(tops) do
        -- (its statement may begin before the function: local function f)
        local before = special[fn.i - 1]
        local start = before and before.fn == fn and before or special[fn.i]
        local from, to = chunk.tokens[start.i], chunk.tokens[fn.j]
        writer:text(source:sub(at, from.from - 1))
        writer.line = from.line
        writer:change(start)
        if writer.line ~= to.line then error(chunk.name .. ":" .. to.line .. ": the converter lost count of the lines", 0) end
        at = to.from + #to.text
    end
    writer:text(source:sub(at))
    return table.concat(writer.out)
end

--- which statements and functions are not written as they stand: special[first token]
local function specials(chunk, special)
    local function look(block, fn)
        for _, s in ipairs(block) do
            if s.fn and s.fn.converted and s.kind ~= "Call" then special[s.i] = s end
            if fn.converted and isTail(s) then special[s.i] = s end

            if s.block then look(s.block, fn) end
            for _, c in ipairs(s.clauses or {}) do look(c.block, fn) end
            if s.other then look(s.other, fn) end
        end
    end
    local function every(fn)
        for _, f in ipairs(fn.inner) do
            if f.converted then special[f.i] = f end
            every(f)
        end
        look(fn.block, fn)
    end
    every(chunk)
end

function Convert.modules(sources)
    local chunks, names = {}, {}
    for name, source in pairs(sources) do
        chunks[name] = Parse.source(source, name)
        names[#names + 1] = name
    end
    table.sort(names)
    Waits.find(chunks)
    local out, report = {}, { functions = 0, calls = 0, names = {} }
    for _, name in ipairs(names) do
        local chunk = chunks[name]
        local words, special, ids, converted, tops = {}, {}, {}, {}, {}
        for _, t in ipairs(chunk.tokens) do
            words[t.text] = true
            if t.kind == "name" and (t.text == "S_" or t.text == "pc_" or t.text == "fr_" or t.text == "f_" or t.text:match("^%a+%d+_$")) then
                error(string.format("%s:%d: the name %s is the converter's own", name, t.line, t.text), 0)
            end
        end
        local function walk(fn, inside)
            if fn.converted then
                fn.id = name .. ":" .. fn.line
                while ids[fn.id] do fn.id = fn.id .. "'" end
                ids[fn.id] = true
                converted[#converted + 1] = fn
                if not inside then tops[#tops + 1] = fn end
                report.functions = report.functions + 1
                report.names[#report.names + 1] = fn.id
                for _, e in ipairs(fn.calls) do if e.waits then report.calls = report.calls + 1 end end
            end
            for _, f in ipairs(fn.inner) do walk(f, inside or fn.converted) end
        end
        walk(chunk, false)
        if chunk.converted then error(name .. ":1: the module itself waits while it is loaded", 0) end
        if #converted == 0 then
            out[name] = sources[name]
        else
            specials(chunk, special)
            for _, fn in ipairs(converted) do
                if blockWaits(fn.block) then
                    if fn.usesVararg then fail(fn, fn.i, "'...' in a function that waits") end
                    for _, p in ipairs(fn.params) do p.boxed = p.captured and p.assigned > 0 end
                    local maker = setmetatable({ fn = fn, calls = 0, temps = 0, words = words, special = special }, Maker)
                    fn.made = maker:inner(fn.block)
                end
            end
            table.sort(tops, function(a, b) return a.i < b.i end)
            out[name] = write(chunk, sources[name], special, tops)
        end
    end
    return out, report
end

return Convert
