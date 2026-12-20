--[[
drive-lab - order.Desk (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What the player sees and can press (features/orders.feature): the order he is making or that is at work (one at a time),
the window of the rig he sits in, and the list of all his rigs. It decides everything; the game part
(game/FS25_Lotse/scripts) reads the game into a `world`, shows what stands here and passes on what is pressed.

Desk.new({ words (by kind, for order.Names), crews (whoever drives, below), saved (desk:saved()) })
desk:look(world)           what there is now; before anything else, and again whenever it may have changed
   world = { rigs = { { id, machine (what the game calls it, with what hangs on it), plain (the vehicle alone), known (its name in
                        AutoDrive), kind, capacity (order.Kinds), x, z, trouble (a text: why it cannot be driven) } ... }
                        all of the player's that drive themselves
             sitsIn = id or nil
             fields = { ... }, silos = { ... }          as order.Places takes them; fields: where the player may work
             fieldsUnknown = true: the fields are still being read (then there are none) }
   A field is the one at its place (x, z): its id and name change when the player parts it or puts it together with another
desk:window() -> the window, desk:list() -> the list (both below)
desk:press(button) -> "enter", id / "rename", id / "rigs" / "askStop" / "chooseField" for what only the game part can do, or nil
desk:stop()                ends the running order: after "askStop", once the player has said yes
desk:rename(id, name) -> true, or false: that is no name
desk:chooseSilo(n)         the n-th of window().silo.names
desk:chooseField(id) -> true, or false and why (a text)     the field clicked on the map (its id; nil: no field there),
                           while no order is at work. There is no suggested field (the user, 2026-12-18)
desk:fieldText(id) -> text what the map says of the field under the mouse
desk:chooseWork(n)         the n-th of window().work.names
desk:update(dt) -> messages for the player: { text ... }
desk:saved() -> what is kept with the savegame: plain data; desk:resume() once after loading, after the first look()

A text is { key, argument ... }: a key of Desk.TEXTS and strings, numbers or texts for its {1}, {2} ...; Desk.say(get, text)
puts it together, get(key) gives the words in the player's language.

window() = { rig = { name (nil: he sits in none), machine, doing = text }, order = text, with = the names of those in it,
             field = text (its name, what stands there, its size) or nil: none chosen,
             work = { names (texts), chosen, fixed (only one, or it cannot be changed now) } or nil,
             silo = { names (texts: name and how far), chosen, fixed (it cannot be changed now) } or nil,
             notes = { text ... } (why something is not possible),
             buttons = { [button] = { text, on (can be pressed) } } }        one that is not there has no entry
   field   choose the field on the map (press -> "chooseField": the game part opens it), while no order is at work
   first   what one does with the rig one sits in: make an order with it, put it in (also while it runs, not a
           harvester), take it out (not while it runs), pause it, let it go on
   start   start, stop          replace   the next one takes the place of this paused one at once
   rename (while the order is at work only in the list: the window would have too many buttons), rigs (the list)
list() = { rows = { { id, name, machine, order = text, doing = text, here (he sits in it) } ... },
           order = { title = text, state = text (not started yet, running; nil: there is no order), with = names, silo = text or nil,
                     notes = { text ... } (why it cannot start, why somebody stands), buttons = { start } (as window()'s) } }
                     the order as he sees it without sitting in one of its rigs

CREWS: whoever drives. One table of calls, the only place where this part and the driving meet; `order` is an
order.Order that also knows field (as order.Places has it), crop, fill (what is hauled) and silo:
   crews.start(order) -> true, or false, why        its rigs go to work. Also after a savegame with a running order is loaded.
                                                    why: a key of Desk.TEXTS, or words: order.Reasons says them in
                                                    the player's language (each answer's why below too)
   crews.stop(order)                                all let go: they stand, the player can have them
   crews.pause(order, id) -> true, or false, why    it stops and the player can drive it
   crews.replace(order, id) -> true, or false, why  the next one takes its place: pressed, or after 30 s; once for each pause.
                                                    Refused: it keeps its place, paused (order:keep), the window says why
   crews.goOn(order, id, how) -> true, or false, why    how: "asBefore" (it has kept its place), "next" (the next one in the
                                                    queue). Refused: it stays paused, the window says why
   crews.add(order, id) -> true, or false, why      a rig put into the order while it runs: it goes to work too.
                                                    Not a harvester (one harvester in the first version)
   crews.stateOf(order, id) -> what it does now: a key of Desk.STATES, or nil: just what its role says
   crews.reaches(field, silo) -> false, why: nobody gets from this field to this silo; true, or nil: not known. If it
                                                    reaches none that takes the crop, the window says why
   crews.isDone(order) -> is the field done
   crews.why(order, id) -> words, or nil         why the rig, or its crew, stands: shown in the window of that rig
Whoever drives is work.Crews (the mod: Lotse.crews, made in Main.lua with the game's part, scripts/Crew.lua). A rig's id is the
vehicle's unique id (Vehicle:getUniqueId) on both sides.
]]
local Order, Names, Places, Reasons = require("order.Order"), require("order.Names"), require("order.Places"), require("order.Reasons")
local Loads = require("order.Loads")

local Desk = {}
Desk.__index = Desk

--- what a rig of a running order does, as the crews tell it
Desk.STATES = { "toField", "waits", "works", "toSilo", "unloads", "comesBack" }

--- every text the windows can show (game/FS25_Lotse/modDesc.xml has them in all languages, with "lotse_" before the key)
Desk.TEXTS = {
    -- the order: {1} the field, {2} what stands there
    "orderChop", "orderThresh", "orderMow", "orderChopBare", "orderThreshBare", "orderMowBare", "noOrder", "noField",
    -- the order in the list: whether it runs, how to make one
    "notStarted", "running", "orderFromRig",
    -- the field chosen on the map: {1} its name, {2} what stands there, {3},{4} its size in ha
    "fieldIs", "standsRipe", "standsGrowing", "standsNothing", "chooseFieldOnMap", "noFieldThere", "fieldsAreRead",
    -- the work, as it can be chosen
    "workChop", "workThresh", "workMow",
    -- what a rig would do, what it does
    "would", "inOrder", "free", "pausedFor", "replaced", "paused",
    "doChop", "doThresh", "doHaul", "doTransfer", "doEdge", "doesChop", "doesThresh", "doesHaul", "doesTransfer", "doesEdge",
    "doMow", "doRake", "doesMow", "doesRake",
    "toField", "waits", "works", "toSilo", "unloads", "comesBack",
    -- why not
    "noHarvesterChop", "noHarvesterThresh", "noUnloader", "noSilo", "nothingRipe", "notYours", "rigTrouble", "rigNoUse",
    "noMower", "noRake", "nothingToMow",
    "noRoleHere", "noUse", "notLinked", "sitsInNone", "noPauseHarvester",
    -- a silo: {1} its name, {2} how far it is (m)
    "siloAt",
    -- the buttons
    "chooseField", "makeOrder", "putIn", "takeOut", "pause", "goOn", "replaceNow", "start", "stop", "rename", "rigs",
    -- messages, the question before a running order is ended
    "done", "askStop",
    -- how much a rig carries, its power (features/rig_loads.feature); what all unloaders of the order take together
    "loadOf", "loadEmpty", "loadShort", "noTank", "hpPerTonne", "hpPerTonneShort", "powerUnknown", "powerUnknownShort",
    "orderSum", "orderSumOne", "orderSumNone",
    -- what sets thousands apart in the player's language
    "thousands",
}

--- a whole number with its thousands set apart as in the player's language: 50.000, 50,000
local function grouped(get, n)
    local digits = tostring(n)
    if n ~= math.floor(n) or math.abs(n) < 1000 then return digits end
    local sign, rest = digits:match("^(-?)(%d+)$")
    if not rest then return digits end
    local by, head = get("thousands"), (#rest - 1) % 3 + 1
    local out = rest:sub(1, head)
    for i = head + 1, #rest, 3 do out = out .. by .. rest:sub(i, i + 2) end
    return sign .. out
end

--- the text in the player's language
function Desk.say(get, text)
    if type(text) == "number" then return grouped(get, text) end
    if type(text) ~= "table" then return tostring(text) end
    return (get(text[1]):gsub("{(%d)}", function(n)
        local argument = text[tonumber(n) + 1]
        return argument ~= nil and Desk.say(get, argument) or ""
    end))
end

function Desk.new(q)
    local saved = q.saved or {}
    local given = {}
    for _, n in ipairs(saved.names or {}) do given[n.id] = n.name end
    return setmetatable({ crews = q.crews, names = Names.new(q.words, given), world = { rigs = {}, fields = {}, silos = {} },
                          rigs = {}, waiting = saved.order }, Desk)
end

---------------------------------------------------------------------------------------------------------------------
-- what there is
---------------------------------------------------------------------------------------------------------------------

local function byId(list, id)
    for _, x in ipairs(list) do if x.id == id then return x end end
end

--- the field at the place q = { x, z, id } (x nil: not known), else the one with that id
local function fieldAt(fields, q)
    if q.x ~= nil and q.z ~= nil then
        for _, f in ipairs(fields) do if Places.distance(f, q.x, q.z) == 0 then return f end end
    end
    return byId(fields, q.id)
end

--- the order of the savegame, once the world is known
local function unpacked(saved, world)
    local field = fieldAt(world.fields, { x = saved.x, z = saved.z, id = saved.field })
    if not field then return nil end
    local order = Order.new({ field = field, work = saved.work })
    order.siloId = saved.silo
    for _, id in ipairs(saved.rigs) do
        local rig = byId(world.rigs, id)
        if rig then order:add({ id = id, kind = rig.kind, capacity = rig.capacity }) end
    end
    -- (what stood there when it was made: its middle may be cut by now)
    order.crop = saved.crop and { name = saved.crop.name, title = saved.crop.title, chopped = saved.crop.chopped,
                                  threshed = saved.crop.threshed, mown = saved.crop.mown }
    return order
end

--- the silos that take what this order hauls, and the one chosen: the player's, otherwise the nearest one
function Desk:silosOf(order)
    local reaches = self.crews.reaches and function(silo) return self.crews.reaches(order.field, silo) end
    local silos, why = Places.silos(self.world.silos, order.field, order.fill, reaches)
    for n, silo in ipairs(silos) do if silo.id == order.siloId then return silos, n end end
    return silos, 1, why
end

function Desk:refresh()
    local order, world = self.order, self.world
    if not order then return end
    for n = #order.rigs, 1, -1 do
        local rig = byId(world.rigs, order.rigs[n].id)
        if rig then order.rigs[n].kind, order.rigs[n].capacity = rig.kind, rig.capacity else order:remove(order.rigs[n].id) end
    end
    if order.state == "ready" then
        local field = fieldAt(world.fields, order.field)
        order.mine = field ~= nil
        if field then order.field, order.crop = field, field.crop end
    end
    order.fill = Places.yield(order.work, order.crop)
    local silos, n = self:silosOf(order)
    if order.state == "ready" or order.silo == nil then order.silo = silos[n] end
end

function Desk:look(world)
    self.world = world
    self.rigs = {}
    for _, rig in ipairs(world.rigs) do self.rigs[rig.id] = rig end
    if self.waiting and not world.fieldsUnknown then
        local saved = self.waiting
        self.waiting, self.order = nil, unpacked(saved, world)
        self.wasRunning = self.order ~= nil and saved.running and saved.paused or nil
    end
    self:refresh()
end

--- the order was at work when the game was saved: it goes on. A paused rig stays paused, its time begins anew
function Desk:resume()
    local paused = self.wasRunning
    self.wasRunning = nil
    if not paused or not self.order then return end
    self:start()
    if self.order.state ~= "running" then return end
    for _, id in ipairs(paused) do self:pause(id) end
end

function Desk:saved()
    local out = { names = {} }
    local ids = {}
    for id in pairs(self.names.given) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
    for _, id in ipairs(ids) do out.names[#out.names + 1] = { id = id, name = self.names.given[id] } end
    if self.waiting then
        out.order = self.waiting
    elseif self.order then
        local order = self.order
        local crop = order.crop
        out.order = { field = order.field.id, x = order.field.x, z = order.field.z, work = order.work, silo = order.siloId, running = order.state == "running",
                      rigs = {}, paused = {}, crop = crop and { name = crop.name, title = crop.title, chopped = crop.chopped,
                                                                threshed = crop.threshed, mown = crop.mown } }
        for _, rig in ipairs(order.rigs) do
            out.order.rigs[#out.order.rigs + 1] = rig.id
            if order:isPaused(rig.id) then out.order.paused[#out.order.paused + 1] = rig.id end
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- the texts
---------------------------------------------------------------------------------------------------------------------

local ROLE = { haul = "Haul", transfer = "Transfer", edge = "Edge", mow = "Mow", rake = "Rake" }
local ORDER = { chop = "orderChop", thresh = "orderThresh", mow = "orderMow" }

local function word(work, role)
    if role == "harvest" then return work == "chop" and "Chop" or "Thresh" end
    return ROLE[role]
end

--- the order's title: with what stands there, if it suits the work (mown grass that lies there has no name of its own)
local function titleOf(work, field, crop)
    local key = ORDER[work]
    if not Places.fits(work, crop) then return { key .. "Bare", field.name } end
    return { key, field.name, crop.title or crop.name }
end

function Desk:nameOf(id)
    local rig = self.rigs[id]
    return self.names:of({ id = id, kind = rig.kind or "", known = rig.known, machine = rig.plain or rig.machine })
end

--- what a rig does in the order, or "free"
function Desk:doing(id)
    local order = self.order
    local role = order and order:roleOf(id)
    if not role then return { "free" } end
    if order:isReplaced(id) then return { "replaced" } end
    if order:isKept(id) then return { "paused" } end
    if order:isPaused(id) then
        return { "pausedFor", math.ceil(order.D.replacedAfter - order.pauses[id].time) }
    end
    if order.state ~= "running" then return { "notStarted" } end
    local state = self.crews.stateOf and self.crews.stateOf(order, id)
    if state then return { state } end
    return { "does" .. word(order.work, role) }
end

---------------------------------------------------------------------------------------------------------------------
-- what can be pressed
---------------------------------------------------------------------------------------------------------------------

--- the field the player chose on the map, while he may work on it
function Desk:chosenField()
    return self.chosen ~= nil and fieldAt(self.world.fields, self.chosen) or nil
end

--- what a harvester does; a mower and a rake mow (features/mowing.feature)
local HARVESTS = { chopper = "chop", combine = "thresh", mower = "mow", rake = "mow" }

--- the works that can be chosen, and the one chosen: a harvester in the order decides it, otherwise the one he sits in
--- while there is no order; otherwise whatever the crop gives (features/orders.feature: He can change the work)
function Desk:works(rig)
    local order, crop, lying, current, decided = self.order, nil, nil, nil, nil
    if order then
        crop, lying, current = order.crop, order.field.lying, order.work
        for _, r in ipairs(order.rigs) do
            local role = order:roleOf(r.id)
            if role == "harvest" or role == "mow" then decided = order.work end
        end
    else
        local field = self:chosenField()
        crop, lying, current = field and field.crop, field and field.lying, self.chosen and self.chosen.work
        if rig and HARVESTS[rig.kind] then decided = Places.work(rig.kind, crop) end
    end
    if decided then return { decided }, 1 end
    local list = {}
    if crop and crop.chopped then list[#list + 1] = "chop" end
    if crop and crop.threshed then list[#list + 1] = "thresh" end
    if Places.fits("mow", crop, lying) then list[#list + 1] = "mow" end
    local work = current or Places.work(rig and rig.kind, crop) or "chop"
    if #list == 0 then list = { work } end
    for n, w in ipairs(list) do if w == work then return list, n end end
    return list, 1
end

--- the order that would be made with this rig: { field, work, role }, or nil and why
function Desk:offer(rig)
    local field = self:chosenField()
    if not field then
        if self.world.fieldsUnknown then return nil, { "fieldsAreRead" } end
        return nil, #self.world.fields == 0 and { "noField" } or { "chooseFieldOnMap" }
    end
    local list, n = self:works(rig)
    local work = list[n]
    return { field = field, work = work, role = Order.new({ field = field, work = work }):wouldDo(rig) }
end

--- the field clicked on the map (its id, nil: no field there) -> true, or false and why
function Desk:chooseField(id)
    local order = self.order
    if order and order.state ~= "ready" then return false end
    if id == nil then return false, self:fieldText(nil) end
    local field = byId(self.world.fields, id)
    if not field then return false, { "notYours", tostring(id) } end
    self.chosen = { id = id, x = field.x, z = field.z }
    if order then
        order.field, order.crop = field, field.crop
        local list, n = self:works(nil)
        if not Places.fits(order.work, field.crop, field.lying) then order:setWork(list[n]) end
        self:refresh()
    end
    return true
end

--- the n-th of window().work.names
function Desk:chooseWork(n)
    local order = self.order
    if order and order.state ~= "ready" then return end
    local list = self:works(self.rigs[self.world.sitsIn])
    if #list < 2 or not list[n] then return end
    if order then
        order:setWork(list[n])
        self:refresh()
    elseif self.chosen then
        self.chosen.work = list[n]
    end
end

--- the kinds that decide what is done
local DECIDES = { chopper = true, combine = true, mower = true }

--- a harvester or a mower decides what is done, if there is none in the order that does it: the work it would have then.
--- A rake decides only in an order where nobody has a role (features/mowing.feature)
local function workWith(order, rig)
    local anyRole = false
    for _, r in ipairs(order.rigs) do
        local role = order:roleOf(r.id)
        if role == "harvest" or role == "mow" then return order.work end
        anyRole = anyRole or role ~= nil
    end
    if DECIDES[rig.kind] or (rig.kind == "rake" and not anyRole) then return Places.work(rig.kind, order.crop) end
    return order.work
end

--- what the rig would do in the order, and the work the order would have with it
function Desk:wouldDo(rig)
    local order = self.order
    local work = workWith(order, rig)
    if work == order.work then return order:wouldDo(rig), work end
    return Order.new({ field = order.field, work = work }):wouldDo(rig), work
end

--- why the crews refused, or why a rig stands: a key, their words in the player's language (order.Reasons, a rig's id as its
--- name), or words nobody knows as they are
function Desk:reason(why)
    if why == nil then return { "notLinked" } end
    for _, key in ipairs(Desk.TEXTS) do if key == why then return { why } end end
    return Reasons.of(why, function(id) return self.rigs[id] and self:nameOf(id) or nil end)
end

--- why the order cannot start: texts, none: it can
function Desk:obstacles()
    local order, out = self.order, {}
    local harvesters, unloaders, mowers, rakes = 0, 0, 0, 0
    if not order.mine then out[#out + 1] = { "notYours", order.field.name } end
    for _, r in ipairs(order.rigs) do
        local role, rig = order:roleOf(r.id), self.rigs[r.id]
        if role == "harvest" then harvesters = harvesters + 1 end
        if role == "haul" then unloaders = unloaders + 1 end
        if role == "mow" then mowers = mowers + 1 end
        if role == "rake" then rakes = rakes + 1 end
        if rig.trouble then
            out[#out + 1] = { "rigTrouble", self:nameOf(r.id), rig.trouble }
        elseif not role then
            out[#out + 1] = { "rigNoUse", self:nameOf(r.id) }
        end
    end
    -- mowing (features/mowing.feature): grass that stands needs a mower; grass that lies mown already, a rake; nothing is
    -- hauled, so no silo
    if order.work == "mow" then
        local standing, lying = Places.fits("mow", order.crop), order.field.lying ~= nil
        if standing and mowers == 0 then
            table.insert(out, 1, { "noMower" })
        elseif not standing and lying and rakes == 0 then
            table.insert(out, 1, { "noRake" })
        elseif not standing and not lying then
            if mowers + rakes == 0 then table.insert(out, 1, { "noMower" }) end
            if order.mine then out[#out + 1] = { "nothingToMow", order.field.name } end
        end
        return out
    end
    if harvesters == 0 then table.insert(out, 1, { order.work == "chop" and "noHarvesterChop" or "noHarvesterThresh" }) end
    -- (a chopper has no tank: without anybody to take the crop away it cannot work)
    if order.work == "chop" and unloaders == 0 then out[#out + 1] = { "noUnloader" } end
    if order.mine and not Places.fits(order.work, order.crop) then
        out[#out + 1] = { "nothingRipe", order.field.name }
    elseif not order.silo then
        -- (some take it, but whoever drives gets to none of them: why)
        local _, _, why = self:silosOf(order)
        out[#out + 1] = why and self:reason(why) or { "noSilo" }
    end
    return out
end

function Desk:make(rig)
    local offer = self:offer(rig)
    if not offer or not offer.role then return end
    self.chosen.work = offer.work
    self.order = Order.new({ field = offer.field, work = offer.work })
    self.order:add({ id = rig.id, kind = rig.kind, capacity = rig.capacity })
    self:refresh()
end

--- what the rig would do in the order while it runs: not harvest (one harvester in the first version)
function Desk:joins(rig)
    local role = self.order:wouldDo(rig)
    return role ~= nil and role ~= "harvest" and role or nil
end

function Desk:putIn(rig)
    local order = self.order
    if order.state == "running" then
        if not self:joins(rig) then return end
        order:add({ id = rig.id, kind = rig.kind, capacity = rig.capacity })
        local ok, why = self.crews.add(order, rig.id)
        if not ok then
            order:remove(rig.id)
            self.refused = self:reason(why)
        end
        return
    end
    local role, work = self:wouldDo(rig)
    if not role then return end
    order:setWork(work)
    order:add({ id = rig.id, kind = rig.kind, capacity = rig.capacity })
    self:refresh()
end

--- the last one out: there is no order any more; its field stays chosen
function Desk:takeOut(id)
    local order = self.order
    order:remove(id)
    if #order.rigs == 0 then
        self.order, self.chosen = nil, { id = order.field.id, x = order.field.x, z = order.field.z, work = order.work }
    end
end

function Desk:start()
    local order = self.order
    if #self:obstacles() > 0 or not order:start() then return end
    local ok, why = self.crews.start(order)
    if not ok then
        order:stop()
        self.refused = self:reason(why)
    end
end

--- ends the running order; the game part asks the player before ("askStop")
function Desk:stop()
    if not self.order or self.order.state ~= "running" then return end
    self.crews.stop(self.order)
    self.order:stop()
end

function Desk:pause(id)
    local order = self.order
    if not order:pause(id) then return end
    local ok, why = self.crews.pause(order, id)
    if not ok then
        order:goOn(id)
        self.refused = self:reason(why)
    end
end

--- refused: it stays paused as it was, and the window says why
function Desk:goOn(id)
    local order = self.order
    local was = order.pauses[id]
    local how = order:goOn(id)
    if not how then return end
    local ok, why = self.crews.goOn(order, id, how)
    if not ok then
        order.pauses[id] = was
        self.refused = self:reason(why)
    end
end

function Desk:replaceNow(id)
    self.order:replaceNow(id)
    self:replaceDue(0)
end

--- refused: it keeps its place, paused, and the window says why
function Desk:replaceDue(dt)
    local order = self.order
    for _, id in ipairs(order:update(dt)) do
        local ok, why = self.crews.replace(order, id)
        if not ok then
            order:keep(id)
            self.refused = self:reason(why)
        end
    end
end

--- the buttons and what each does: { [button] = { text, on, act } }
function Desk:buttons()
    local out, order = { rigs = { { "rigs" }, true, "rigs" } }, self.order
    local rig = self.rigs[self.world.sitsIn]
    if order and order.state == "running" then
        out.start = { { "stop" }, true, "askStop" }
        if rig and order:isPaused(rig.id) then
            out.first = { { "goOn" }, true, self.goOn }
            if not order:isReplaced(rig.id) then out.replace = { { "replaceNow" }, true, self.replaceNow } end
        elseif rig and order:roleOf(rig.id) == "haul" then
            out.first = { { "pause" }, true, self.pause }
        elseif rig and rig.kind and not byId(order.rigs, rig.id) and order:wouldDo(rig) ~= "harvest" then
            out.first = { { "putIn" }, rig.trouble == nil and self:joins(rig) ~= nil, function(desk) desk:putIn(rig) end }
        end
        return out
    end
    if rig and rig.kind then out.rename = { { "rename" }, true, "rename" } end
    out.field = { { "chooseField" }, true, "chooseField" }
    local usable = rig ~= nil and rig.kind ~= nil and rig.trouble == nil
    if order then
        out.start = { { "start" }, #self:obstacles() == 0, self.start }
        if rig and byId(order.rigs, rig.id) then
            out.first = { { "takeOut" }, true, self.takeOut }
        elseif rig then
            out.first = { { "putIn" }, usable and self:wouldDo(rig) ~= nil, function(desk) desk:putIn(rig) end }
        end
    elseif rig then
        local offer = usable and self:offer(rig)
        out.first = { { "makeOrder" }, offer and offer.role ~= nil or false, function(desk) desk:make(rig) end }
    end
    return out
end

function Desk:press(button)
    local b = self:buttons()[button]
    if not b or not b[2] then return nil end
    self.refused = nil
    if type(b[3]) == "string" then return b[3], self.world.sitsIn end
    b[3](self, self.world.sitsIn)
    return nil
end

function Desk:rename(id, name)
    local rig = self.rigs[id]
    return rig ~= nil and self.names:set(rig, name)
end

function Desk:chooseSilo(n)
    local order = self.order
    if not order or order.state ~= "ready" then return end
    local silo = self:silosOf(order)[n]
    if silo then order.siloId, order.silo = silo.id, silo end
end

---------------------------------------------------------------------------------------------------------------------
-- what is shown
---------------------------------------------------------------------------------------------------------------------

--- the fill type the rig would haul in the order: nil if it is in none
function Desk:fillOf(id)
    local order = self.order
    return order and byId(order.rigs, id) and order.fill or nil
end

--- how much it carries: the window's long text and its bar, or the list's short one; nil for a rig of no kind
function Desk:loadOf(rig, short)
    if not rig.kind then return nil end
    local load = Loads.load(rig, self.world.perLiter or {})
    if not load then return { text = { "noTank" } } end
    if short then return { text = { "loadShort", load.filled, load.capacity }, share = load.share } end
    if load.filled == 0 then return { text = { "loadEmpty", load.capacity }, share = 0 } end
    return { text = { "loadOf", load.filled, load.capacity, load.percent, load.tonnes or "?" }, share = load.share }
end

--- its hp per tonne of the full rig: { text, share, level }; level nil: not known
function Desk:powerOf(rig, short)
    if not rig.kind then return nil end
    local power = Loads.power(rig, self:fillOf(rig.id), self.world.perLiter or {})
    if not power then return { text = { short and "powerUnknownShort" or "powerUnknown" }, share = 0 } end
    return { text = { short and "hpPerTonneShort" or "hpPerTonne", power.shown }, share = power.share, level = power.level }
end

--- under the list: what all those of the order that take the crop away take together; nil without an order
function Desk:sum()
    local order = self.order
    if not order then return nil end
    local n, litres = 0, 0
    for _, r in ipairs(order.rigs) do
        if order:roleOf(r.id) == "haul" then
            n = n + 1
            local rig = self.rigs[r.id]
            litres = litres + math.floor((rig and rig.capacity or r.capacity or 0) + 0.5)
        end
    end
    if n == 0 then return { "orderSumNone", order.field.name } end
    if n == 1 then return { "orderSumOne", order.field.name, litres } end
    return { "orderSum", order.field.name, n, litres }
end

--- how far a silo is from the middle of the field, as the crow flies, in tens of metres
local function metres(field, silo)
    return math.floor(math.sqrt((silo.x - field.x) ^ 2 + (silo.z - field.z) ^ 2) / 10 + 0.5) * 10
end

--- the field as the window shows it: its name, what stands there, its size
local function fieldLine(field)
    local stands = field.crop and { "standsRipe", field.crop.title or field.crop.name }
        or field.growing and { "standsGrowing", field.growing } or { "standsNothing" }
    local tenths = math.floor((field.area or 0) * 10 + 0.5)
    return { "fieldIs", field.name, stands, math.floor(tenths / 10), tenths % 10 }
end

--- the works to choose from, as the window shows them
function Desk:workChoice(rig)
    local list, n = self:works(rig)
    local out = { names = {}, chosen = n, fixed = #list < 2 or (self.order ~= nil and self.order.state ~= "ready") }
    local names = { chop = "workChop", thresh = "workThresh", mow = "workMow" }
    for i, work in ipairs(list) do out.names[i] = { names[work] } end
    return out
end

--- what the map says of the field there (its id, nil: none), before he clicks
function Desk:fieldText(id)
    if id == nil then return { self.world.fieldsUnknown and "fieldsAreRead" or "noFieldThere" } end
    local field = byId(self.world.fields, id)
    if not field then return { "notYours", tostring(id) } end
    return fieldLine(field)
end

function Desk:window()
    local order, rig = self.order, self.rigs[self.world.sitsIn]
    local out = { rig = {}, notes = {}, buttons = {}, with = {} }
    local function note(text) if text then out.notes[#out.notes + 1] = text end end
    if not rig then
        note({ "sitsInNone" })
    else
        out.rig.machine = rig.machine
        out.rig.name = rig.kind and self:nameOf(rig.id) or rig.machine
        if not rig.kind then out.rig.machine = "" end
        if rig.trouble or not rig.kind then note(rig.trouble or { "noUse" }) end
        out.rig.load, out.rig.power = self:loadOf(rig), self:powerOf(rig)
    end
    local isIn = order and rig and byId(order.rigs, rig.id)
    if isIn then
        local role = order:roleOf(rig.id)
        out.rig.doing = order.state == "ready" and { "inOrder", { role and "do" .. word(order.work, role) or "free" } } or self:doing(rig.id)
        if order.state == "running" and order:roleOf(rig.id) == "harvest" then note({ "noPauseHarvester" }) end
        -- (why it, or its crew, stands: in the words of whoever drives)
        local why = order.state == "running" and self.crews.why and self.crews.why(order, rig.id)
        if why then note(self:reason(why)) end
    elseif rig and rig.kind then
        out.rig.doing = { "free" }
    end
    if order then
        out.order = titleOf(order.work, order.field, order.crop)
        out.field, out.work = fieldLine(order.field), self:workChoice(rig)
        for _, r in ipairs(order.rigs) do out.with[#out.with + 1] = self:nameOf(r.id) end
        if rig and rig.kind and not isIn and not rig.trouble and order.state == "ready" then
            local role, work = self:wouldDo(rig)
            if role then out.rig.doing = { "would", { "do" .. word(work, role) } } else note({ "noRoleHere" }) end
        elseif rig and rig.kind and not isIn and not rig.trouble then
            local role = self:joins(rig)
            if role then out.rig.doing = { "would", { "do" .. word(order.work, role) } }
            elseif not order:wouldDo(rig) then note({ "noRoleHere" }) end
        end
        local silos, chosen = self:silosOf(order)
        if order.state == "running" and order.silo then silos, chosen = { order.silo }, 1 end
        if #silos > 0 then
            out.silo = { names = {}, chosen = chosen, fixed = order.state ~= "ready" or #silos == 1 }
            for n, silo in ipairs(silos) do out.silo.names[n] = { "siloAt", silo.name, metres(order.field, silo) } end
        end
        if order.state == "ready" then for _, text in ipairs(self:obstacles()) do note(text) end end
    else
        out.order = { "noOrder" }
        local field = self:chosenField()
        if field then out.field, out.work = fieldLine(field), self:workChoice(rig) end
        if rig and rig.kind and not rig.trouble then
            local offer, why = self:offer(rig)
            if offer then
                out.order = titleOf(offer.work, offer.field, offer.field.crop)
                if offer.role then out.rig.doing = { "would", { "do" .. word(offer.work, offer.role) } } else note({ "noRoleHere" }) end
            else
                note(why)
            end
        end
    end
    note(self.refused)
    for name, b in pairs(self:buttons()) do out.buttons[name] = { text = b[1], on = b[2] } end
    return out
end

--- why the rigs of the running order stand: what all of them say once, what only some say by their names
function Desk:standing()
    local order, out, whys, same = self.order, {}, {}, true
    if not self.crews.why then return out end
    for n, r in ipairs(order.rigs) do
        whys[n] = self.crews.why(order, r.id) or false
        same = same and whys[n] == whys[1]
    end
    if same then return { whys[1] and self:reason(whys[1]) or nil } end
    for n, r in ipairs(order.rigs) do
        if whys[n] then out[#out + 1] = { "rigTrouble", self:nameOf(r.id), self:reason(whys[n]) } end
    end
    return out
end

--- the order above the list of the rigs
function Desk:orderInList()
    local order = self.order
    if not order then return { title = { "noOrder" }, with = {}, notes = { { "orderFromRig" } }, buttons = {} } end
    local out = { title = titleOf(order.work, order.field, order.crop), with = {}, buttons = {},
                  state = { order.state == "running" and "running" or "notStarted" },
                  silo = order.silo and { "siloAt", order.silo.name, metres(order.field, order.silo) } or nil,
                  notes = order.state == "running" and self:standing() or self:obstacles() }
    for n, r in ipairs(order.rigs) do out.with[n] = self:nameOf(r.id) end
    if self.refused then out.notes[#out.notes + 1] = self.refused end
    local start = self:buttons().start
    out.buttons.start = { text = start[1], on = start[2] }
    return out
end

--- "Unloader 2" before "Unloader 10"
local function sortable(name) return (name:lower():gsub("%d+", function(n) return string.format("%08d", tonumber(n)) end)) end

function Desk:list()
    local order, rows = self.order, {}
    for _, rig in ipairs(self.world.rigs) do
        local isIn = order ~= nil and byId(order.rigs, rig.id) ~= nil
        if isIn or (rig.kind and not rig.trouble) then
            rows[#rows + 1] = { id = rig.id, name = self:nameOf(rig.id), machine = rig.machine, isIn = isIn,
                                order = isIn and titleOf(order.work, order.field, order.crop) or nil,
                                doing = self:doing(rig.id), here = rig.id == self.world.sitsIn,
                                load = rig.kind and self:loadOf(rig, true).text or nil, power = self:powerOf(rig, true) }
        end
    end
    table.sort(rows, function(a, b)
        if a.isIn ~= b.isIn then return a.isIn end
        local x, y = sortable(a.name), sortable(b.name)
        if x ~= y then return x < y end
        return tostring(a.id) < tostring(b.id)
    end)
    return { rows = rows, sum = self:sum(), order = self:orderInList() }
end

--- time goes on: whoever has been paused for long enough is replaced; the field may be done
function Desk:update(dt)
    local order = self.order
    if not order or order.state ~= "running" then return {} end
    self:replaceDue(dt)
    if self.crews.isDone and self.crews.isDone(order) then
        self.order = nil
        return { { "done", order.field.name } }
    end
    return {}
end

return Desk
