--[[
order.Desk: what the player sees in the two windows and what he can press (features/orders.feature). The same with the
game's own windows: test_game_windows.lua.
]]
local lu = require("luaunit")
local Desk, Troubles, Reasons = require("order.Desk"), require("order.Troubles"), require("order.Reasons")

local ROOT = LAB .. "/.."

--- the words of the game part, as the player gets them: modDesc.xml
local WORDS
local function words()
    if WORDS then return WORDS end
    WORDS = { en = {}, de = {} }
    local f = assert(io.open(ROOT .. "/game/FS25_Lotse/modDesc.xml", "rb"))
    local source = f:read("*a")
    f:close()
    for key, body in source:gmatch('<text name="lotse_(%w+)">(.-)</text>') do
        for language in pairs(WORDS) do WORDS[language][key] = body:match("<" .. language .. ">(.-)</" .. language .. ">") end
    end
    return WORDS
end

local seen = {}         -- the keys any test here has come across

local function say(text, language)
    return Desk.say(function(key)
        seen[key] = true
        return assert(words()[language or "de"][key], "no text " .. key)
    end, text)
end

local KINDS = { chopper = "Häcksler", combine = "Drescher", loaderWagon = "Abfahrer", tipper = "Abfahrer", hopper = "Abfahrer",
                augerWagon = "Überladewagen", mower = "Mähwerk", rake = "Schwader" }
local MAIZE = { name = "MAIZE", title = "Mais", chopped = "CHAFF", threshed = "MAIZE" }
local GRASS = { name = "GRASS", title = "Gras", chopped = "GRASS_WINDROW", mown = "GRASS_WINDROW" }
local WHEAT = { name = "WHEAT", title = "Weizen", chopped = "CHAFF", threshed = "WHEAT" }

local function field(id, x, crop)
    return { id = id, name = tostring(id), x = x, z = 0, crop = crop, area = 1, points = { { x = x - 50, z = -50 }, { x = x + 50, z = -50 },
             { x = x + 50, z = 50 }, { x = x - 50, z = 50 } } }
end

local function silo(id, x, ...)
    local fills = {}
    for _, f in ipairs({ ... }) do fills[f] = true end
    return { id = id, name = id, x = x, z = 0, takes = function(fill) return fills[fill] == true end }
end

--- crews that do what they are told and write it down
local function crews(answers)
    local c = { said = {} }
    for _, name in ipairs({ "start", "stop", "pause", "replace", "goOn", "add" }) do
        c[name] = function(_, ...)
            c.said[#c.said + 1] = table.concat({ name, ... }, " ")
            local a = answers and answers[name]
            if a then return a[1], a[2] end
            return true
        end
    end
    function c.stateOf(_, id) return c.states and c.states[id] end
    function c.why(_, id) return c.whys and c.whys[id] end
    return c
end

local function world()
    return {
        rigs = {
            { id = "j", machine = "JAGUAR 990", kind = "chopper", capacity = 0, x = 0, z = 0 },
            { id = "f1", machine = "1050 Vario + CARGOS 750", kind = "loaderWagon", capacity = 44500, x = 70, z = 0 },
            { id = "f2", machine = "1050 Vario + CARGOS 750", kind = "loaderWagon", capacity = 44500, x = 80, z = 0 },
            { id = "l", machine = "LEXION 8900", kind = "combine", capacity = 18000, x = 290, z = 0 },
            { id = "loader", machine = "TORION 1914", x = 70, z = 0 },
            { id = "two", machine = "Axion 960 + HW80 + HW80", kind = "tipper", capacity = 30000, x = 70, z = 0,
              trouble = Troubles.of("it pulls more than one trailer") },
        },
        fields = { field(12, 0, MAIZE), field(13, 300, WHEAT) },
        silos = { silo("Fahrsilo Hof", 400, "CHAFF"), silo("Biogasanlage", -900, "CHAFF"), silo("Getreidesilo", 500, "WHEAT", "MAIZE") },
    }
end

--- field 12 (maize) chosen on the map, unless q.field says another one, or false: none
local function desk(q)
    q = q or {}
    local d = Desk.new({ words = KINDS, crews = q.crews or crews(), saved = q.saved })
    d:look(q.world or world())
    if q.field ~= false then d:chooseField(q.field or 12) end
    return d
end

local function sit(d, id)
    d.world.sitsIn = id
    d:look(d.world)
    return d:window()
end

local function notes(w)
    local out = {}
    for n, text in ipairs(w.notes) do out[n] = say(text) end
    return out
end

--- the buttons that can be pressed, and what is on them
local function pressable(w)
    local out = {}
    for name, b in pairs(w.buttons) do if b.on then out[name] = say(b.text) end end
    return out
end

--- an order for field 12 with the chopper and the first wagon, the player in that wagon
local function made(q)
    local d = desk(q)
    sit(d, "j")
    d:press("first")
    sit(d, "f1")
    d:press("first")
    return d
end

TestDesk = {}

-- Scenario: The rig the player sits in
function TestDesk:testTheRigHeSitsIn()
    local d = desk()
    sit(d, "j")
    d:press("first")
    local w = sit(d, "f1")
    lu.assertEquals({ w.rig.name, w.rig.machine }, { "Abfahrer 1", "1050 Vario + CARGOS 750" })
    lu.assertEquals(say(w.order), "Feld 12 · Mais häckseln")
    lu.assertEquals(say(w.rig.doing), "Dieses Gespann würde abfahren")
    lu.assertEquals(pressable(w).first, "In den Auftrag")
    -- one press
    d:press("first")
    w = d:window()
    lu.assertEquals(say(w.rig.doing), "Im Auftrag, noch nicht gestartet: abfahren")
    lu.assertEquals(w.with, { "Häcksler 1", "Abfahrer 1" })
    lu.assertEquals(pressable(w).first, "Herausnehmen")
    d:press("first")
    lu.assertEquals(d:window().with, { "Häcksler 1" })
end

-- Scenario: The player chooses the field on the map
function TestDesk:testNoFieldUntilHeChoosesOne()
    local d = desk({ field = false })
    local w = sit(d, "j")
    lu.assertNil(w.field, "none is suggested, not even the one the chopper stands on")
    lu.assertNil(w.work)
    lu.assertEquals(say(w.order), "Noch kein Auftrag")
    lu.assertEquals(notes(w), { "Wähle das Feld auf der Karte." })
    lu.assertEquals(pressable(w), { field = "Feld wählen", rename = "Umbenennen", rigs = "Gespanne" })
    lu.assertEquals({ d:press("field") }, { "chooseField", "j" }, "the game part opens the map")
    lu.assertNil(sit(d, "l").field, "nor the one the combine stands on")
end

function TestDesk:testANewOrderForTheFieldHeChose()
    local d = desk({ field = false })
    sit(d, "j")
    lu.assertTrue(d:chooseField(13))
    local w = d:window()
    lu.assertEquals(say(w.field), "Feld 13 · Weizen, reif · 1,0 ha")
    lu.assertEquals(say(w.order), "Feld 13 · Weizen häckseln", "the chopper decides the work")
    lu.assertEquals(say(w.rig.doing), "Dieses Gespann würde häckseln")
    lu.assertEquals(notes(w), {})
    lu.assertEquals(pressable(w), { first = "Auftrag anlegen", field = "Feld wählen", rename = "Umbenennen", rigs = "Gespanne" })
    d:press("first")
    w = d:window()
    lu.assertEquals(w.with, { "Häcksler 1" }, "the rig is in it at once")
    lu.assertEquals(say(w.order), "Feld 13 · Weizen häckseln")
    -- the last one out: no order any more, the field stays chosen
    d:press("first")
    lu.assertNil(d.order)
    w = d:window()
    lu.assertEquals(say(w.field), "Feld 13 · Weizen, reif · 1,0 ha")
    lu.assertEquals(pressable(w).first, "Auftrag anlegen")
end

function TestDesk:testWhatStandsOnTheField()
    local d = desk()
    lu.assertEquals(say(sit(d, "j").field), "Feld 12 · Mais, reif · 1,0 ha")
    lu.assertEquals(say(d:window().field, "en"), "Field 12 · Mais, ripe · 1.0 ha")
    d.world.fields[1].crop, d.world.fields[1].growing, d.world.fields[1].area = nil, "Mais", 8.46
    d:look(d.world)
    lu.assertEquals(say(d:window().field), "Feld 12 · Mais, noch nicht reif · 8,5 ha")
    d.world.fields[1].growing = nil
    d:look(d.world)
    lu.assertEquals(say(d:window().field), "Feld 12 · nichts zu ernten · 8,5 ha")
end

-- Scenario: A place on the map that is no field for him
function TestDesk:testNoFieldThere()
    local d = desk({ field = false })
    sit(d, "j")
    local ok, why = d:chooseField(nil)
    lu.assertFalse(ok)
    lu.assertEquals(say(why), "Hier ist kein Feld.")
    lu.assertNil(d:window().field)
end

function TestDesk:testAFieldHeMayNotWorkOn()
    local d = desk()
    sit(d, "j")
    local ok, why = d:chooseField(99)
    lu.assertFalse(ok)
    lu.assertEquals(say(why), "Auf Feld 99 darfst du nicht arbeiten.")
    lu.assertEquals(say(d:window().field), "Feld 12 · Mais, reif · 1,0 ha", "the one chosen before stays")
end

-- what the map says of the place under the mouse, before he clicks
function TestDesk:testWhatTheMapSaysOfAField()
    local d = desk({ field = false })
    lu.assertEquals(say(d:fieldText(13)), "Feld 13 · Weizen, reif · 1,0 ha")
    lu.assertEquals(say(d:fieldText(99)), "Auf Feld 99 darfst du nicht arbeiten.")
    lu.assertEquals(say(d:fieldText(nil)), "Hier ist kein Feld.")
end

function TestDesk:testNoFieldWhereHeMayWork()
    local there = world()
    there.fields = {}
    local w = sit(desk({ world = there }), "j")
    lu.assertEquals(say(w.order), "Noch kein Auftrag")
    lu.assertEquals(notes(w), { "Kein Feld, auf dem du arbeiten darfst." })
    lu.assertNil(pressable(w).first)
end

-- Scenario: He can change the work
--- the works of the window, as the player reads them
local function works(w)
    local out = { chosen = w.work.chosen, fixed = w.work.fixed, names = {} }
    for n, text in ipairs(w.work.names) do out.names[n] = say(text) end
    return out
end

local function tipper(d)
    d.world.rigs[#d.world.rigs + 1] = { id = "t", machine = "Tipper", kind = "tipper", capacity = 30000, x = 10, z = 0 }
    d:look(d.world)
end

function TestDesk:testTheWorkFollowsFromTheHarvester()
    local d = desk({ field = 13 })
    lu.assertEquals(say(sit(d, "l").order), "Feld 13 · Weizen dreschen")
    lu.assertEquals(works(d:window()), { names = { "Dreschen" }, chosen = 1, fixed = true })
    -- an order made with a tipper, for maize: to be chopped, until a combine comes into it
    d:chooseField(12)
    tipper(d)
    sit(d, "t")
    d:press("first")
    lu.assertEquals(say(d:window().order), "Feld 12 · Mais häckseln")
    lu.assertEquals(say(sit(d, "l").rig.doing), "Dieses Gespann würde dreschen")
    d:press("first")
    lu.assertEquals(say(d:window().order), "Feld 12 · Mais dreschen")
    lu.assertEquals(works(d:window()), { names = { "Dreschen" }, chosen = 1, fixed = true })
    -- now it has one: a chopper is of no use there
    local w = sit(d, "j")
    lu.assertEquals(notes(w)[1], "Dieses Gespann ist für diese Arbeit nicht zu gebrauchen.")
    lu.assertNil(pressable(w).first)
end

function TestDesk:testHeChangesTheWork()
    local d = desk({ field = 13 })
    tipper(d)
    local w = sit(d, "t")
    lu.assertEquals(works(w), { names = { "Häckseln", "Dreschen" }, chosen = 2, fixed = false })
    d:chooseWork(1)
    lu.assertEquals(say(d:window().order), "Feld 13 · Weizen häckseln")
    d:press("first")
    lu.assertEquals(say(d:window().order), "Feld 13 · Weizen häckseln", "the order is made with his choice")
    d:chooseWork(2)
    lu.assertEquals(say(d:window().order), "Feld 13 · Weizen dreschen", "no harvester in it decides yet")
    -- a chopper comes into it: it decides
    sit(d, "j")
    d:press("first")
    lu.assertEquals(works(sit(d, "t")), { names = { "Häckseln" }, chosen = 1, fixed = true })
    lu.assertEquals(say(d:window().order), "Feld 13 · Weizen häckseln")
    -- a crop that can only be chopped offers only that
    d = desk()
    tipper(d)
    d.world.fields[1].crop = { name = "GRASS", title = "Gras", chopped = "GRASS_WINDROW" }
    d:look(d.world)
    lu.assertEquals(works(sit(d, "t")), { names = { "Häckseln" }, chosen = 1, fixed = true })
end

-- Scenario: Another field before the order is at work
function TestDesk:testAnotherFieldForTheOrder()
    local d = made()
    lu.assertTrue(d:chooseField(13))
    local w = d:window()
    lu.assertEquals(say(w.order), "Feld 13 · Weizen häckseln")
    lu.assertEquals(w.with, { "Häcksler 1", "Abfahrer 1" }, "the rigs stay in it")
    d:press("start")
    lu.assertEquals(d.order.state, "running")
    lu.assertNil(pressable(d:window()).field)
    lu.assertFalse((d:chooseField(12)))
    lu.assertEquals(d.order.field.id, 13)
end

-- Scenario: A rig that cannot be used says why
function TestDesk:testARigThatCannotBeUsed()
    local d = made()
    local w = sit(d, "two")
    lu.assertEquals(notes(w), { "Es zieht mehr als einen Anhänger." })
    lu.assertNil(pressable(w).first)
    w = sit(d, "loader")
    lu.assertEquals({ w.rig.name, w.rig.machine }, { "TORION 1914", "" }, "no name for what is no rig")
    lu.assertEquals(notes(w), { "Damit kann der Lotse nichts anfangen: Es erntet nicht und fährt keine Ernte." })
    lu.assertEquals(pressable(w), { field = "Feld wählen", start = "Start", rigs = "Gespanne" })
    w = sit(d, nil)
    lu.assertEquals(notes(w), { "Du sitzt in keinem Fahrzeug." })
    lu.assertNil(w.rig.name)
end

-- Scenario: It says why an order cannot start
function TestDesk:testWhyItCannotStart()
    local d = desk()
    sit(d, "f1")
    d:press("first")
    local w = d:window()
    lu.assertEquals(notes(w), { "Es fehlt ein Häcksler." })
    lu.assertFalse(w.buttons.start.on)
    d:press("start")
    lu.assertEquals(d.crews.said, {}, "not by pressing it either")
    sit(d, "j")
    d:press("first")
    lu.assertEquals(notes(d:window()), {})
    sit(d, "f1")
    d:press("first")                                    -- (out again)
    lu.assertEquals(notes(d:window()), { "Es fehlt ein Abfahrer." })
    d:press("first")
    -- a second trailer has been hitched to it meanwhile
    d.world.rigs[2].trouble = Troubles.of("it pulls more than one trailer")
    d:look(d.world)
    lu.assertEquals(notes(sit(d, "j")), { "Abfahrer 1: Es zieht mehr als einen Anhänger." })
    d.world.rigs[2].trouble, d.world.rigs[2].kind = nil, nil
    d:look(d.world)
    lu.assertEquals(notes(d:window()), { "Abfahrer 1 ist für diese Arbeit nicht zu gebrauchen.", "Es fehlt ein Abfahrer." })
end

function TestDesk:testNothingToHarvestNoSiloNotHisField()
    local d = made()
    d.world.fields[1].crop = nil
    d:look(d.world)
    lu.assertEquals(say(d:window().order), "Feld 12 · häckseln")
    lu.assertEquals(notes(d:window()), { "Auf Feld 12 steht nichts Reifes." })
    d.world.fields[1].crop = MAIZE
    local silos = d.world.silos
    d.world.silos = { silos[3] }
    d:look(d.world)
    lu.assertEquals(notes(d:window()), { "Kein Silo nimmt das an." })
    lu.assertNil(d:window().silo)
    d.world.silos = silos
    table.remove(d.world.fields, 1)
    d:look(d.world)
    lu.assertEquals(notes(d:window()), { "Auf Feld 12 darfst du nicht arbeiten." })
    -- (and for a combine)
    d = desk({ field = 13 })
    d.world.rigs[4].kind = "augerWagon"
    sit(d, "l")
    d:press("first")
    lu.assertEquals(notes(d:window()), { "Es fehlt ein Drescher." })
    d.world.fields[2].crop = nil
    d:look(d.world)
    lu.assertEquals(say(d:window().order), "Feld 13 · dreschen")
end

-- Scenario: The silo
--- the silos of the window, as the player reads them
local function silos(w)
    local out = { chosen = w.silo.chosen, fixed = w.silo.fixed, names = {} }
    for n, text in ipairs(w.silo.names) do out.names[n] = say(text) end
    return out
end

function TestDesk:testTheSilo()
    local d = made()
    -- how far each is from the middle of the field, as the crow flies, in tens of metres
    lu.assertEquals(silos(d:window()), { names = { "Fahrsilo Hof - 400 m", "Biogasanlage - 900 m" }, chosen = 1, fixed = false })
    lu.assertEquals(d.order.silo.id, "Fahrsilo Hof")
    d:chooseSilo(2)
    lu.assertEquals(d:window().silo.chosen, 2)
    lu.assertEquals(d.order.silo.id, "Biogasanlage")
    d:look(d.world)
    lu.assertEquals(d.order.silo.id, "Biogasanlage", "it stays chosen")
    d:press("start")
    lu.assertEquals(silos(d:window()), { names = { "Biogasanlage - 900 m" }, chosen = 1, fixed = true })
    d:chooseSilo(1)
    lu.assertEquals(d.order.silo.id, "Biogasanlage", "not while it runs")
    -- one nobody gets to is not offered
    local c = crews()
    function c.reaches(f, s) return f.id == 12 and s.id ~= "Fahrsilo Hof" end
    lu.assertEquals(silos(made({ crews = c }):window()).names, { "Biogasanlage - 900 m" })
    -- nobody gets to any of them: the window says why, what whoever drives says in the player's language
    c = crews()
    function c.reaches() return false, "AutoDrive is not running" end
    local w = made({ crews = c }):window()
    lu.assertNil(w.silo)
    lu.assertEquals(notes(w), { "AutoDrive läuft nicht." })
end

-- Scenario: All rigs in a list, each with a name
function TestDesk:testTheList()
    local d = made()
    local function shown()
        local out = {}
        for n, r in ipairs(d:list().rows) do
            out[n] = table.concat({ r.name, r.machine, r.order and say(r.order) or "-", say(r.doing) }, " | ") .. (r.here and " *" or "")
        end
        return out
    end
    lu.assertEquals(shown(), {
        "Abfahrer 1 | 1050 Vario + CARGOS 750 | Feld 12 · Mais häckseln | noch nicht gestartet *",
        "Häcksler 1 | JAGUAR 990 | Feld 12 · Mais häckseln | noch nicht gestartet",
        "Abfahrer 2 | 1050 Vario + CARGOS 750 | - | frei",
        "Drescher 1 | LEXION 8900 | - | frei",
    })
    lu.assertTrue(d:rename("f2", "Max"))
    lu.assertFalse(d:rename("f2", "  "))
    lu.assertFalse(d:rename("gone", "Max"))
    lu.assertEquals(shown()[4], "Max | 1050 Vario + CARGOS 750 | - | frei")
    -- one that can no longer be used stays in as long as it belongs to the order
    d.world.rigs[2].trouble = Troubles.of("its seat is turned round")
    d.world.rigs[3].trouble = Troubles.of("its seat is turned round")
    d:look(d.world)
    lu.assertEquals(#shown(), 3)
    lu.assertEquals(d:press("rigs"), "rigs")
    lu.assertEquals({ d:press("rename") }, { "rename", "f1" })
end

--- the order as the list shows it
local function listed(d)
    local o = d:list().order
    return { title = say(o.title), state = o.state and say(o.state), with = table.concat(o.with, ", "), silo = o.silo and say(o.silo),
             notes = notes(o), pressable = pressable(o) }
end

-- Scenario: The order seen and started from outside
function TestDesk:testTheOrderInTheList()
    local d = desk()
    sit(d, "f1")
    d:press("first")
    sit(d, nil)
    -- something is missing
    lu.assertEquals(listed(d), { title = "Feld 12 · Mais häckseln", state = "noch nicht gestartet", with = "Abfahrer 1",
                                 silo = "Fahrsilo Hof - 400 m", notes = { "Es fehlt ein Häcksler." }, pressable = {} })
    lu.assertFalse(d:list().order.buttons.start.on)
    d:press("start")
    lu.assertEquals(d.order.state, "ready")
    sit(d, "j")
    d:press("first")
    sit(d, nil)
    lu.assertEquals(listed(d), { title = "Feld 12 · Mais häckseln", state = "noch nicht gestartet", with = "Abfahrer 1, Häcksler 1",
                                 silo = "Fahrsilo Hof - 400 m", notes = {}, pressable = { start = "Start" } })
    -- started on foot
    d:press("start")
    lu.assertEquals(d.crews.said, { "start" })
    lu.assertEquals(listed(d).state, "läuft")
    lu.assertEquals(listed(d).pressable, { start = "Beenden" })
    -- why one stands, by its name; the whole crew: once
    d.crews.whys = { f1 = "Nothing takes the crop where it stands." }
    lu.assertEquals(listed(d).notes, { "Abfahrer 1: Nothing takes the crop where it stands." })
    d.crews.whys = { f1 = "Nobody gets on.", j = "Nobody gets on." }
    lu.assertEquals(listed(d).notes, { "Nobody gets on." })
    d.crews.whys = {}
    -- ended: asked before
    lu.assertEquals(d:press("start"), "askStop")
    d:stop()
    lu.assertEquals(listed(d).state, "noch nicht gestartet")

    -- whoever drives cannot start it: it says why
    d = made({ crews = crews({ start = { false, "Der Weg ist versperrt." } }) })
    sit(d, nil)
    d:press("start")
    lu.assertEquals(listed(d).state, "noch nicht gestartet")
    lu.assertEquals(listed(d).notes, { "Der Weg ist versperrt." })
end

-- Scenario: The order seen and started from outside
function TestDesk:testNoOrderInTheList()
    local d = desk()
    sit(d, nil)
    lu.assertEquals(listed(d), { title = "Noch kein Auftrag", with = "", pressable = {},
                                 notes = { "Steig in ein Gespann und leg dort einen Auftrag an." } })
    lu.assertNil(d:list().order.buttons.start)
end

-- Scenario: A rig of an order that is not started does not look as if it worked
function TestDesk:testNotStartedYet()
    local d = made()
    lu.assertEquals(say(d:window().rig.doing), "Im Auftrag, noch nicht gestartet: abfahren")
    lu.assertEquals(say(sit(d, "j").rig.doing, "en"), "In the order, not started yet: chop")
    lu.assertEquals(say(d:list().rows[1].doing), "noch nicht gestartet")
    d:press("start")
    lu.assertEquals(say(d:window().rig.doing), "häckselt")
    lu.assertEquals(say(d:list().rows[1].doing), "fährt ab")
end

function TestDesk:testInTheOrderOfTheirNumbers()
    local there = world()
    there.rigs = {}
    for n = 1, 11 do there.rigs[n] = { id = n, machine = "x", kind = "tipper", x = 0, z = 0 } end
    local rows = desk({ world = there }):list().rows
    lu.assertEquals({ rows[2].name, rows[10].name, rows[11].name }, { "Abfahrer 2", "Abfahrer 10", "Abfahrer 11" })
end

function TestDesk:testANameFromAutoDrive()
    local there = world()
    there.rigs[2].known, there.rigs[3].known = "Max", "1050 Vario"
    there.rigs[3].machine, there.rigs[3].plain = "1050 Vario + CARGOS 750", "1050 Vario"
    local d = desk({ world = there })
    lu.assertEquals(sit(d, "f1").rig.name, "Max")
    lu.assertEquals(sit(d, "f2").rig.name, "Abfahrer 1", "the machine's own name is none")
end

-- Scenario: Pause, replace, go on in the window
function TestDesk:testPauseReplaceGoOn()
    local d = made()
    d:press("start")
    local w = d:window()
    lu.assertEquals(pressable(w), { first = "Pause", start = "Beenden", rigs = "Gespanne" })
    lu.assertEquals(say(w.rig.doing), "fährt ab")
    d.crews.states = { f1 = "toSilo" }
    lu.assertEquals(say(d:window().rig.doing), "fährt zum Silo")
    d:press("first")
    w = d:window()
    lu.assertEquals(pressable(w), { first = "Weiter", replace = "Sofort ersetzen", start = "Beenden", rigs = "Gespanne" })
    lu.assertEquals(say(w.rig.doing), "Pause, wird in 30 s ersetzt")
    d:update(10.5)
    lu.assertEquals(say(d:window().rig.doing), "Pause, wird in 20 s ersetzt")
    d:press("first")
    d:press("first")
    d:press("replace")
    lu.assertEquals(say(d:window().rig.doing), "Pause, ist ersetzt")
    lu.assertNil(d:window().buttons.replace)
    d:press("first")
    lu.assertEquals(d.crews.said, { "start", "pause f1", "goOn f1 asBefore", "pause f1", "replace f1", "goOn f1 next" })
    -- nothing to pause for the chopper so far, and for one that is not in it (it can be put in: below)
    lu.assertNil(sit(d, "j").buttons.first)
    lu.assertEquals(say(sit(d, "f2").buttons.first.text), "In den Auftrag")
end

--- whoever drives refuses to let it go on, or to replace it: the window says why, it stays paused and keeps its place
function TestDesk:testGoOnOrReplaceRefused()
    local d = made({ crews = crews({ goOn = { false, "Er findet nicht zurück." }, replace = { false, "Ohne Silo kann keiner übernehmen." } }) })
    d:press("start")
    d:press("first")
    d:update(10)
    d:press("first")
    lu.assertTrue(d.order:isPaused("f1"))
    local w = d:window()
    lu.assertEquals(notes(w), { "Er findet nicht zurück." })
    lu.assertEquals(say(w.rig.doing), "Pause, wird in 20 s ersetzt", "its time goes on")
    lu.assertEquals(pressable(w), { first = "Weiter", replace = "Sofort ersetzen", start = "Beenden", rigs = "Gespanne" })
    -- replaced at once: refused
    d:press("replace")
    w = d:window()
    lu.assertEquals(notes(w), { "Ohne Silo kann keiner übernehmen." })
    lu.assertEquals(say(w.rig.doing), "Pause")
    lu.assertEquals(pressable(w), { first = "Weiter", replace = "Sofort ersetzen", start = "Beenden", rigs = "Gespanne" })
    -- after 30 s: refused too, and not asked again and again
    d = made({ crews = crews({ replace = { false, "Ohne Silo kann keiner übernehmen." } }) })
    d:press("start")
    d:press("first")
    for _ = 1, 40 do d:update(1) end
    lu.assertEquals(d.crews.said, { "start", "pause f1", "replace f1" })
    lu.assertEquals(notes(d:window()), { "Ohne Silo kann keiner übernehmen." })
    lu.assertEquals(say(d:window().rig.doing), "Pause")
    lu.assertEquals(say({ "paused" }, "en"), "paused")
end

-- Scenario: Why a crew or a rig stands
function TestDesk:testWhyARigStands()
    local d = made()
    d.crews.whys = { f1 = "Nothing takes the crop where it stands.", j = "Nobody gets on." }
    lu.assertEquals(notes(d:window()), {}, "not before it runs")
    d:press("start")
    lu.assertEquals(notes(d:window()), { "Nothing takes the crop where it stands." })
    lu.assertEquals(notes(sit(d, "j")), { "Eine Erntemaschine kann noch nicht angehalten werden.", "Nobody gets on." })
    -- one that is not in the order: nothing
    lu.assertEquals(notes(sit(d, "f2")), {})
    d.crews.whys = {}
    lu.assertEquals(notes(sit(d, "f1")), {})
end

-- Scenario: Rigs are added to a running order
function TestDesk:testAddedToARunningOrder()
    local d = made()
    d:press("start")
    local w = sit(d, "f2")
    lu.assertEquals(say(w.rig.doing), "Dieses Gespann würde abfahren")
    lu.assertEquals(pressable(w), { first = "In den Auftrag", start = "Beenden", rigs = "Gespanne" })
    d:press("first")
    lu.assertEquals(d.crews.said, { "start", "add f2" })
    lu.assertEquals(d.order:roleOf("f2"), "haul")
    lu.assertEquals(d.order.state, "running")
    w = d:window()
    lu.assertEquals(w.with, { "Häcksler 1", "Abfahrer 1", "Abfahrer 2" })
    lu.assertEquals(say(w.rig.doing), "fährt ab")
    -- in it, it is paused, not taken out
    lu.assertEquals(pressable(w), { first = "Pause", start = "Beenden", rigs = "Gespanne" })
    lu.assertEquals(say(d:list().rows[3].order), "Feld 12 · Mais häckseln")

    -- whoever drives cannot take it on: it says why, and the rig stays out
    d = made({ crews = crews({ add = { false, "Der Weg ist versperrt." } }) })
    d:press("start")
    sit(d, "f2")
    d:press("first")
    w = d:window()
    lu.assertNil(d.order:roleOf("f2"))
    lu.assertEquals(#w.with, 2)
    lu.assertEquals(notes(w), { "Der Weg ist versperrt." })
    lu.assertEquals(say(w.rig.doing), "Dieses Gespann würde abfahren")

    -- a harvester is not added while it runs (one harvester in the first version), nor a rig that cannot be driven
    -- or has nothing to do in it
    d = made()
    d:press("start")
    d.world.rigs[#d.world.rigs + 1] = { id = "j2", machine = "JAGUAR 990", kind = "chopper", capacity = 0, x = 0, z = 0 }
    lu.assertNil(sit(d, "j2").buttons.first)
    lu.assertFalse(sit(d, "two").buttons.first.on)
    w = sit(d, "l")
    lu.assertFalse(w.buttons.first.on)
    lu.assertEquals(notes(w), { "Dieses Gespann ist für diese Arbeit nicht zu gebrauchen." })
end

function TestDesk:testAfterAWhileItIsReplaced()
    local d = made()
    d:press("start")
    d:press("first")
    for _ = 1, 40 do d:update(1) end
    lu.assertEquals(d.crews.said, { "start", "pause f1", "replace f1" })
end

-- Scenario: Started, stopped, done
function TestDesk:testStopAndDone()
    local d = made()
    d:press("start")
    lu.assertEquals(d.order.state, "running")
    -- asked once before (the game part asks): nothing has ended yet
    lu.assertEquals({ d:press("start") }, { "askStop", "f1" })
    lu.assertEquals(d.order.state, "running")
    lu.assertEquals(say({ "askStop" }), "Auftrag wirklich beenden?")
    lu.assertEquals(say({ "askStop" }, "en"), "Really end the order?")
    d:stop()
    lu.assertEquals(d.order.state, "ready")
    lu.assertEquals(d.crews.said, { "start", "stop" })
    d:stop()
    lu.assertEquals(d.crews.said, { "start", "stop" }, "not ended twice")
    lu.assertEquals(#d:window().with, 2, "the order is still there")
    d:press("start")
    function d.crews.isDone() return true end
    local messages = d:update(0.1)
    lu.assertEquals(say(messages[1]), "Feld 12 ist fertig.")
    lu.assertEquals(say(d:window().rig.doing), "Dieses Gespann würde abfahren", "free for another one")
    lu.assertEquals(d:update(0.1), {})
end

-- Scenario: A harvester at work says why there is nothing to press for it
function TestDesk:testAHarvesterAtWorkSaysWhy()
    local d = made()
    d:press("start")
    local w = sit(d, "j")
    lu.assertNil(w.buttons.first)
    lu.assertEquals(notes(w), { "Eine Erntemaschine kann noch nicht angehalten werden." })
    lu.assertEquals(say(w.notes[1], "en"), "A harvester cannot be paused yet.")
    -- not before it runs
    d:stop()
    lu.assertEquals(notes(sit(d, "j")), {})
end

function TestDesk:testTheCrewsRefuse()
    local d = made({ crews = crews({ start = { false, "notLinked" } }) })
    d:press("start")
    lu.assertEquals(d.order.state, "ready")
    lu.assertEquals(notes(d:window()), { "Losfahren kann der Lotse noch nicht." })
    sit(d, "j")
    d:press("rigs")
    lu.assertEquals(notes(d:window()), {}, "gone with the next press")
    -- in words of their own
    d = made({ crews = crews({ start = { false, "Der Weg ist versperrt." }, pause = { false } }) })
    d:press("start")
    lu.assertEquals(notes(d:window()), { "Der Weg ist versperrt." })
    d.crews.start = function() return true end
    d:press("start")
    d:press("first")
    lu.assertFalse(d.order:isPaused("f1"))
    lu.assertEquals(notes(d:window()), { "Losfahren kann der Lotse noch nicht." })
end

-- Scenario: Whoever drives says why in the player's language
function TestDesk:testTheCrewsReasonsInThePlayersLanguage()
    -- refused: start, pause, go on, replace, put in
    local d = made({ crews = crews({ start = { false, "f1: as many helpers as the game allows are at work" },
                                     pause = { false, "the chopper cannot be paused yet" } }) })
    d:press("start")
    lu.assertEquals(notes(d:window()), { "Abfahrer 1: Es arbeiten schon so viele Helfer, wie das Spiel erlaubt." }, "the rig by its name")
    d.crews.start = function() return true end
    d:press("start")
    sit(d, "f1")
    d:press("first")
    lu.assertEquals(notes(d:window()), { "Ein Häcksler kann noch nicht angehalten werden." })
    d = made({ crews = crews({ goOn = { false, "it is 75 m from where it was: drive it nearer than 60 m first" },
                               replace = { false, "nobody can take over here" } }) })
    d:press("start")
    d:press("first")
    d:press("first")
    lu.assertEquals(notes(d:window()), { "Es ist 75 m von seinem Platz weg: Fahr es erst näher als 60 m heran." })
    d:press("replace")
    lu.assertEquals(notes(d:window()), { "Hier kann keiner seinen Platz übernehmen." })
    d = made({ crews = crews({ add = { false, "a crew at work takes one more only if there is a silo" } }) })
    d:press("start")
    sit(d, "f2")
    d:press("first")
    lu.assertEquals(notes(d:window()), { "Ein laufender Auftrag nimmt nur mit Silo noch einen dazu." })
    -- why it stands
    d = made()
    d:press("start")
    d.crews.whys = { f1 = "no way by road to the silo: there is none" }
    lu.assertEquals(notes(sit(d, "f1")), { "Kein Weg über die Straße: Zum Silo: Das AutoDrive-Netz hat keine Route dorthin." })
    -- why no silo is reached
    local c = crews()
    function c.reaches() return false, "AutoDrive has no marker near Biogasanlage: set one where the crop is unloaded" end
    lu.assertEquals(notes(made({ crews = c }):window()), { "AutoDrive hat kein Ziel bei Biogasanlage: Setz eins, wo abgeladen wird." })
end

-- Scenario: Order and names are kept with the savegame
function TestDesk:testKeptWithTheSavegame()
    local d = made()
    d:rename("f1", "Max")
    d:chooseSilo(2)
    d:press("start")
    d:press("first")
    local saved = d:saved()
    local c = crews()
    local again = desk({ saved = saved, crews = c })
    -- the middle of the field is cut by now: it is still maize
    again.world.fields[1].crop = nil
    lu.assertEquals(again:saved().order.field, 12)
    again:resume()
    local w = sit(again, "f1")
    lu.assertEquals(c.said, { "start", "pause f1" })
    lu.assertEquals({ w.rig.name, say(w.order), say(w.rig.doing), say(w.silo.names[w.silo.chosen]) },
            { "Max", "Feld 12 · Mais häckseln", "Pause, wird in 30 s ersetzt", "Biogasanlage - 900 m" })
    lu.assertEquals(w.with, { "Häcksler 1", "Max" })
    again:resume()
    lu.assertEquals(#c.said, 2, "once")
end

function TestDesk:testOfASavegameOnlyWhatIsStillThere()
    local d = made()
    local saved = d:saved()
    local there = world()
    table.remove(there.rigs, 2)                     -- (sold)
    local again = desk({ saved = saved, world = there })
    lu.assertEquals(again:window().with, { "Häcksler 1" })
    again:resume()
    lu.assertEquals(again.crews.said, {}, "it was not at work")
    there.fields = {}
    lu.assertNil(desk({ saved = saved, world = there }).order)
    -- saved before anybody has looked: as it was loaded
    local unseen = Desk.new({ words = KINDS, crews = crews(), saved = saved })
    lu.assertEquals(unseen:saved().order, saved.order)
    lu.assertEquals(Desk.new({ words = KINDS, crews = crews() }):saved(), { names = {} })
end

--- field 12 parted into 12a and 12b (from x = -10 on; its middle, where the order is, is on that one)
local function parted()
    local there = world()
    local a, b = field("12a", 0, MAIZE), field("12b", 0, MAIZE)
    a.x, a.points[2].x, a.points[3].x, a.area = -32, -14, -14, 0.4
    b.x, b.points[1].x, b.points[4].x, b.area = 20, -10, -10, 0.6
    table.remove(there.fields, 1)
    table.insert(there.fields, 1, b)
    table.insert(there.fields, 1, a)
    return there
end

-- Scenario: A field parted while he plays
function TestDesk:testAFieldParted()
    -- chosen, not in an order yet
    local d = desk()
    d:look(parted())
    lu.assertEquals(say(sit(d, "j").field), "Feld 12b · Mais, reif · 0,6 ha")
    -- in an order that is not at work yet
    d = made()
    local saved, there = d:saved(), parted()
    there.sitsIn = "f1"
    d:look(there)
    local w = d:window()
    lu.assertEquals(say(w.order), "Feld 12b · Mais häckseln")
    lu.assertEquals(w.with, { "Häcksler 1", "Abfahrer 1" })
    lu.assertEquals(notes(w), {})
    -- put together again
    d:look(world())
    lu.assertEquals(say(d:window().order), "Feld 12 · Mais häckseln")
    -- an order of the savegame: the field where its place is, whatever it is called now
    lu.assertEquals(say(desk({ saved = saved, world = parted(), field = false }):window().order), "Feld 12b · Mais häckseln")
    -- one at work keeps its field
    d = made()
    d:press("start")
    d:look(parted())
    lu.assertEquals(d.order.field.id, 12)
end

-- Scenario: The fields are still being read
function TestDesk:testWhileTheFieldsAreRead()
    local saved = made():saved()
    local there = world()
    there.fields, there.fieldsUnknown = {}, true
    local d = desk({ saved = saved, world = there, field = false })
    lu.assertNil(d.order)
    lu.assertEquals(d:saved().order, saved.order, "it is not lost")
    lu.assertEquals(notes(sit(d, "j")), { "Die Felder werden noch gelesen." })
    lu.assertEquals(say(d:fieldText(nil)), "Die Felder werden noch gelesen.")
    local ok, why = d:chooseField(nil)
    lu.assertFalse(ok)
    lu.assertEquals(say(why), "Die Felder werden noch gelesen.")
    d:look(world())
    lu.assertEquals(d.order.field.id, 12)
end

--- the world with a mower and a rake by field 14, where grass stands (features/mowing.feature)
local function meadow()
    local there = world()
    there.rigs[#there.rigs + 1] = { id = "m", machine = "1000 Vario + GMD 8730", kind = "mower", capacity = 0, x = 600, z = 0 }
    there.rigs[#there.rigs + 1] = { id = "r", machine = "1000 Vario + TOP 1403", kind = "rake", capacity = 0, x = 610, z = 0 }
    there.fields[#there.fields + 1] = field(14, 600, GRASS)
    return desk({ world = there, field = 14 })
end

-- Scenario: The work follows from the rig
function TestDesk:testAMowingOrder()
    local d = meadow()
    local w = sit(d, "m")
    lu.assertEquals(say(w.order), "Feld 14 · Gras mähen", "the mower decides the work")
    lu.assertEquals(say(w.rig.doing), "Dieses Gespann würde mähen")
    lu.assertEquals(#w.work.names, 1)
    d:press("first")
    lu.assertEquals(say(sit(d, "r").rig.doing), "Dieses Gespann würde das Gras zu Schwaden legen")
    d:press("first")
    w = d:window()
    lu.assertEquals(say(w.order), "Feld 14 · Gras mähen")
    lu.assertEquals(say(w.rig.doing), "Im Auftrag, noch nicht gestartet: das Gras zu Schwaden legen")
    lu.assertEquals(w.with, { "Mähwerk 1", "Schwader 1" })
    -- nothing is hauled: no silo, nobody missing
    lu.assertNil(w.silo)
    lu.assertEquals(notes(w), {})
    lu.assertTrue(w.buttons.start.on)
    d:press("start")
    lu.assertEquals(d.crews.said, { "start" })
end

-- Scenario: The work follows from the rig
function TestDesk:testMowingIsAWorkToChooseWhereGrassStands()
    local d = meadow()
    local w = sit(d, "f1")
    local names = {}
    for i, text in ipairs(w.work.names) do names[i] = say(text) end
    lu.assertEquals(names, { "Häckseln", "Mähen" }, "grass: chopped standing, or mown")
end

-- Scenario: What does not fit has no role
function TestDesk:testAMowerInAHarvestOrderAndAChopperInAMowingOrder()
    local d = meadow()
    sit(d, "j")
    d:press("first")
    local w = sit(d, "m")
    lu.assertEquals(notes(w)[1], "Dieses Gespann ist für diese Arbeit nicht zu gebrauchen.")
    lu.assertNil(pressable(w).first)
    lu.assertEquals(notes(sit(d, "r"))[1], "Dieses Gespann ist für diese Arbeit nicht zu gebrauchen.")
    d = meadow()
    sit(d, "m")
    d:press("first")
    for _, id in ipairs({ "j", "f1", "l" }) do
        w = sit(d, id)
        lu.assertEquals(notes(w)[1], "Dieses Gespann ist für diese Arbeit nicht zu gebrauchen.", id)
        lu.assertNil(pressable(w).first, id)
    end
end

-- Scenario: No mower, no start
function TestDesk:testWhyMowingCannotStart()
    local d = meadow()
    sit(d, "r")
    d:press("first")
    lu.assertEquals(say(d:window().order), "Feld 14 · Gras mähen", "a rake makes an order to mow, too")
    lu.assertEquals(notes(d:window()), { "Es fehlt ein Mähwerk." })
    lu.assertFalse(d:window().buttons.start.on)
    -- the grass lies mown already: the rake alone will do
    local meadow14 = d.world.fields[#d.world.fields]
    meadow14.crop, meadow14.lying = nil, "GRASS_WINDROW"
    d:look(d.world)
    lu.assertEquals(say(d:window().order), "Feld 14 · mähen")
    lu.assertEquals(notes(d:window()), {})
    lu.assertTrue(d:window().buttons.start.on)
    -- a mower alone has nothing to do there
    sit(d, "r")
    d:press("first")
    sit(d, "m")
    d:press("first")
    lu.assertEquals(notes(d:window()), { "Es fehlt ein Schwader." })
    -- neither standing nor lying
    meadow14.lying = nil
    d:look(d.world)
    lu.assertEquals(notes(d:window()), { "Auf Feld 14 steht kein Gras zum Mähen, und gemähtes liegt auch keins." })
end

TestDeskTexts = {}

local function placeholders(text)
    local out = {}
    for n in text:gmatch("{(%d)}") do out[#out + 1] = n end
    table.sort(out)
    return table.concat(out)
end

function TestDeskTexts:testEveryTextInBothLanguages()
    local keys = {}
    for _, key in ipairs(Desk.TEXTS) do keys[key] = true end
    for _, key in pairs(Troubles.KEYS) do keys[key] = true end
    for key in pairs(Reasons.KEYS) do keys[key] = true end
    keys.troubleOther = true
    for _, key in ipairs(Desk.STATES) do lu.assertTrue(keys[key], key) end
    for key in pairs(keys) do
        lu.assertNotNil(words().en[key], "en " .. key)
        lu.assertNotNil(words().de[key], "de " .. key)
        lu.assertEquals(placeholders(words().en[key]), placeholders(words().de[key]), key)
    end
    for key in pairs(seen) do lu.assertTrue(keys[key], "not in Desk.TEXTS: " .. key) end
end

function TestDeskTexts:testNestedAndPlain()
    local function get(key) return ({ a = "{1} and {2}", b = "<{1}>" })[key] end
    lu.assertEquals(Desk.say(get, { "a", "x", { "b", 7 } }), "x and <7>")
    lu.assertEquals(Desk.say(get, { "a", "100 %" }), "100 % and ")
    lu.assertEquals(Desk.say(get, "as it is"), "as it is")
end

-- everything the reader of the vehicles can say has words for the player
function TestDeskTexts:testEveryReasonOfTheReader()
    local f = assert(io.open(ROOT .. "/game/FS25_Lotse/scripts/VehicleReader.lua", "rb"))
    local source = f:read("*a")
    f:close()
    local n = 0
    for why in source:gmatch('return ?n?i?l?,? "([^"]+)"') do
        n = n + 1
        lu.assertNotNil(Troubles.KEYS[why], why)
    end
    lu.assertTrue(n >= 8, n)
    lu.assertEquals(Troubles.of("something new"), { "troubleOther" })
end

---------------------------------------------------------------------------------------------------------------------
-- how much a rig carries and its power (features/rig_loads.feature)
---------------------------------------------------------------------------------------------------------------------

TestDeskLoads = {}

local PER_LITER = { CHAFF = 0.00030, WHEAT = 0.00078, MAIZE = 0.00072 }

--- the world, with what the game part reads of loads and power: the first Fendt has 32400 l of chaff in its 50000 l
local function loaded()
    local w = world()
    w.perLiter = PER_LITER
    local by = {}
    for _, rig in ipairs(w.rigs) do by[rig.id] = rig end
    by.j.emptyMass, by.j.kw = 19.6, 680 / 1.35962
    for _, id in ipairs({ "f1", "f2" }) do
        by[id].capacity, by[id].filled, by[id].emptyMass, by[id].kw = 50000, 0, 25, 380
    end
    by.f1.filled, by.f1.fill = 32400, "CHAFF"
    by.l.emptyMass, by.l.kw, by.l.filled = 20, 581, 0
    return w
end

-- Scenario: The rig the player sits in shows its load
-- Scenario: The power of a rig, in hp per tonne of the full rig
-- Scenario: A rig that carries nothing
function TestDeskLoads:testTheWindowShowsLoadAndPower()
    local d = desk({ world = loaded() })
    local w = sit(d, "f1")
    lu.assertEquals(say(w.rig.load.text), "32.400 von 50.000 l (65 %, etwa 10 t)")
    lu.assertAlmostEquals(w.rig.load.share, 0.648, 1e-9)
    -- (in no order, full of what is in it: chaff, 25 t + 15 t)
    lu.assertEquals(say(w.rig.power.text), "13 PS pro Tonne")
    lu.assertEquals(w.rig.power.level, "good")
    lu.assertTrue(w.rig.power.share > 0 and w.rig.power.share < 1)
    -- empty
    w = sit(d, "f2")
    lu.assertEquals(say(w.rig.load.text), "leer, fasst 50.000 l")
    lu.assertEquals(w.rig.load.share, 0)
    -- the chopper
    w = sit(d, "j")
    lu.assertEquals(say(w.rig.load.text), "kein Bunker")
    lu.assertNil(w.rig.load.share)
    lu.assertEquals(say(w.rig.power.text), "35 PS pro Tonne")
    lu.assertEquals(w.rig.power.level, "good")
    -- in an order that threshes wheat, a tipper is weighed full of wheat, whatever was in it
    local world2 = loaded()
    world2.rigs[2].kind = "tipper"
    d = desk({ world = world2 })
    sit(d, "l")
    d:press("first")
    lu.assertEquals(say(sit(d, "f1").rig.power.text), "13 PS pro Tonne", "not in it yet: full of what is in it")
    d:press("first")
    w = sit(d, "f1")
    lu.assertEquals(say(w.rig.power.text), "8 PS pro Tonne", "25 t + 39 t of wheat")
    lu.assertEquals(w.rig.power.level, "tight")
    -- a tractor alone shows neither, one whose power is not known says so
    lu.assertNil(sit(d, "loader").rig.load)
    lu.assertNil(sit(d, "loader").rig.power)
    local world3 = loaded()
    world3.rigs[2].kw = nil
    w = sit(desk({ world = world3 }), "f1")
    lu.assertEquals(say(w.rig.power.text), "PS pro Tonne nicht bekannt")
    lu.assertNil(w.rig.power.level)
end

-- Scenario: Every rig in the list
function TestDeskLoads:testTheListShowsLoadAndPower()
    local d = desk({ world = loaded() })
    local out = {}
    for _, r in ipairs(d:list().rows) do
        out[#out + 1] = table.concat({ r.name, say(r.load), say(r.power.text), tostring(r.power.level) }, " | ")
    end
    lu.assertEquals(out, {
        "Abfahrer 1 | 32.400 / 50.000 l | 13 PS/t | good",
        "Abfahrer 2 | 0 / 50.000 l | 13 PS/t | good",
        "Drescher 1 | 0 / 18.000 l | 23 PS/t | good",
        "Häcksler 1 | kein Bunker | 35 PS/t | good",
    })
end

-- Scenario: What the unloaders of the order take together
function TestDeskLoads:testTheSumOfTheOrder()
    local d = desk({ world = loaded() })
    lu.assertNil(d:list().sum, "no order")
    sit(d, "j")
    d:press("first")
    sit(d, "f1")
    d:press("first")
    lu.assertEquals(say(d:list().sum), "Feld 12: 1 Abfahrer, 50.000 l")
    sit(d, "f2")
    d:press("first")
    lu.assertEquals(say(d:list().sum), "Feld 12: 2 Abfahrer, zusammen 100.000 l")
    lu.assertEquals(say(d:list().sum, "en"), "Field 12: 2 unloaders, together 100,000 l")
    -- only those that take the crop away count
    d:takeOut("f1")
    d:takeOut("f2")
    lu.assertEquals(say(d:list().sum), "Feld 12: kein Abfahrer")
end

-- Scenario: Numbers as the player writes them
function TestDeskLoads:testNumbersInThePlayersLanguage()
    local function get(key) return ({ n = "{1} l", thousands = "." })[key] end
    lu.assertEquals(Desk.say(get, { "n", 50000 }), "50.000 l")
    lu.assertEquals(Desk.say(get, { "n", 1234567 }), "1.234.567 l")
    lu.assertEquals(Desk.say(get, { "n", 999 }), "999 l")
    lu.assertEquals(Desk.say(get, { "n", 0 }), "0 l")
    lu.assertEquals(Desk.say(get, { "n", "50000" }), "50000 l", "a text stays as it is")
    lu.assertEquals(say({ "loadShort", 32400, 50000 }, "en"), "32,400 / 50,000 l")
end
