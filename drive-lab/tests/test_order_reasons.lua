--[[
order.Reasons: why whoever drives refuses or stands, in the player's language (features/orders.feature, "Whoever drives says
why in the player's language"). That each fits its place in the window: TestGameWindowsFit.testEveryReasonFitsItsPlace.
]]
local lu = require("luaunit")
local Desk, Reasons = require("order.Desk"), require("order.Reasons")

local ROOT = LAB .. "/.."

TestReasons = {}

--- the words of the game part: modDesc.xml -> { en = { key = words }, de = ... }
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

local function say(text, language)
    return Desk.say(function(key) return assert(words()[language][key], language .. ": no text " .. key) end, text)
end

--- where the reasons the crews give come from: work.Crews and what it asks (the lab's modules, the game part's)
local SOURCES = {
    "drive-lab/lua/work/Crews.lua", "drive-lab/lua/work/FieldWork.lua", "drive-lab/lua/work/Silos.lua", "drive-lab/lua/work/Unloading.lua",
    "drive-lab/lua/work/FieldShape.lua", "drive-lab/lua/work/Approach.lua", "drive-lab/lua/work/Around.lua", "drive-lab/lua/team/SiloEnds.lua", "drive-lab/lua/team/Bunker.lua",
    "drive-lab/lua/team/Trips.lua", "drive-lab/lua/team/RowTeam.lua", "drive-lab/lua/team/Rows.lua", "drive-lab/lua/team/Alone.lua",
    "drive-lab/lua/network/FieldAccess.lua", "drive-lab/lua/plan/Planner.lua", "drive-lab/lua/team/Headland.lua",
    "game/FS25_Lotse/scripts/Crew.lua", "game/FS25_Lotse/scripts/CrewJob.lua", "game/FS25_Lotse/scripts/Network.lua",
    "game/FS25_Lotse/scripts/FieldReader.lua", "game/FS25_Lotse/scripts/Machines.lua", "game/FS25_Lotse/scripts/BunkerSilos.lua",
    "game/FS25_Lotse/scripts/VehicleReader.lua",
}
--- what is said there but is no reason for the player: a way that is not taken, one that is there already, the crews' own keys
--- (plan.Planner: "to waypoint " .. i .. ": " or "to the goal: ", before its reason: TestReasons.testWhatIsInIt)
local NOT_REASONS = { bend = true, ["already there"] = true, ["to waypoint "] = true }
--- a reason inside a reason, where the source has one: one that is known
local INSIDE = "no way found"

--- a reason as it is said: a format's %s, %d, %.0f, ... filled in (its last %s is a reason, one before it a name or a number);
--- what is joined on with `..` is a reason
local function sample(format, joined)
    local _, last = format:gsub("%%s", "")
    local n = 0
    local text = format:gsub("%%[%-%d]*(%.?%d*)([sdf])", function(p, c)
        if c == "s" then n = n + 1 return n == last and INSIDE or "12" end
        return (c == "d" or p == ".0") and "12" or "12.5"
    end)
    -- (a radius joined on is metres)
    if joined then text = text .. (joined:match("radius") and "12.5" or INSIDE) end
    return text
end

--- every reason the sources give: { { words, where } ... }
local function reasons()
    local out = {}
    for _, path in ipairs(SOURCES) do
        local f = assert(io.open(ROOT .. "/" .. path, "rb"))
        local n = 0
        for line in f:read("*a"):gmatch("[^\n]+") do
            n = n + 1
            local code = line:gsub("^%s+", "")
            local says = not code:match("^%-%-") and (code:match("return n?i?l?f?a?l?s?e?, ") or code:match("why = ") or code:match("trouble = ")
                    or code:match("fail%(") or code:match("reason = ") or code:match("where = ") or path:match("CrewJob") and code:match("%] = \""))
            if says then
                local format = code:match('string%.format%("(.-)"')
                local words, rest = code:match('"(.-)"(.*)$')
                if format then out[#out + 1] = { sample(format), path .. ":" .. n, format }
                elseif words and not NOT_REASONS[words] and not words:match("^%w+$") then
                    out[#out + 1] = { sample(words, rest:match("^%s*%.%.(.*)")), path .. ":" .. n }
                end
            end
        end
        f:close()
    end
    return out
end

-- Scenario: Whoever drives says why in the player's language
function TestReasons:testEveryReasonTheCrewsCanGive()
    local found = reasons()
    lu.assertTrue(#found > 80, #found)
    local unknown = {}
    for _, r in ipairs(found) do
        local text = Reasons.of(r[1])
        -- (a rig's name before a reason: only where the crews put one there)
        if type(text) ~= "table" or text[1] == "rigTrouble" and r[3] ~= "%s: %s" then unknown[#unknown + 1] = r[2] .. ": " .. r[1] end
    end
    lu.assertEquals(unknown, {})
    -- and the crews' own key
    lu.assertEquals(Reasons.of("notRunning"), { "whyNotRunning" })
end

function TestReasons:testInBothLanguages()
    local placeholders = function(text)
        local out = {}
        for n in text:gmatch("{(%d)}") do out[#out + 1] = n end
        table.sort(out)
        return table.concat(out)
    end
    for key in pairs(Reasons.KEYS) do
        lu.assertNotNil(words().en[key], "en " .. key)
        lu.assertNotNil(words().de[key], "de " .. key)
        lu.assertEquals(placeholders(words().en[key]), placeholders(words().de[key]), key)
    end
    -- each kind, with what is in it
    for _, why in ipairs(Reasons.EXAMPLES) do
        local text = Reasons.of(why)
        lu.assertEquals(type(text), "table", why)
        for _, language in ipairs({ "en", "de" }) do
            local said = say(text, language)
            lu.assertNil(said:find("{%d}"), said)
            if language == "de" then lu.assertNil(said:find("no way") or said:find(" the "), said) end
        end
    end
end

function TestReasons:testWhatIsInIt()
    local function nameOf(id) return ({ v7 = "Abfahrer 2", v1 = "JAGUAR 990" })[id] end
    lu.assertEquals(Reasons.of("nobody gets on"), { "whyNobodyGetsOn" })
    -- a rig's id becomes its name, a reason in it a text of its own
    lu.assertEquals(Reasons.of("v7: as many helpers as the game allows are at work", nameOf), { "rigTrouble", "Abfahrer 2", { "whyHelperLimit" } })
    lu.assertEquals(Reasons.of("Fendt 1050: the crop is not ripe", nameOf), { "rigTrouble", "Fendt 1050", { "whyNotRipe" } })
    lu.assertEquals(Reasons.of("no way by road to the silo: a corner too tight at node 412 (radius 7.25 m)"),
            { "whyNoRoad", { "whyToSilo", { "whyTightCorner", "412", "7.3" } } })
    lu.assertEquals(say(Reasons.of("no way by road to the silo: a corner too tight at node 412 (radius 7.25 m)"), "de"),
            "Kein Weg über die Straße: Zum Silo: Eine Kurve bei Wegpunkt 412 ist zu eng (Radius 7.3 m).")
    -- the planner's way there says nothing more
    lu.assertEquals(Reasons.of("it finds no way onto the road: to the goal: no way found"), { "whyNoWayOntoRoad", { "whyNoWayFound" } })
    -- the vehicle reader's words are order.Troubles'
    lu.assertEquals(Reasons.of("it does not drive itself"), { "troubleNoMotor" })
    lu.assertEquals(Reasons.of("v1 finds no way to the side of the field by the road: drive it there", nameOf), { "whyChopperToRoad", "JAGUAR 990" })
    lu.assertEquals(Reasons.of("v7 finds no way to where it begins: no way round the field over the open ground", nameOf),
                    { "whyNoWayToStart", "Abfahrer 2", { "whyNoWayRound" } })
    -- what nobody knows stays as it is, also after a name
    lu.assertEquals(Reasons.of("Der Weg ist versperrt."), "Der Weg ist versperrt.")
    lu.assertEquals(Reasons.of("v7: something new", nameOf), "v7: something new")
    lu.assertEquals(Reasons.of({ "notLinked" }), { "notLinked" })
end
