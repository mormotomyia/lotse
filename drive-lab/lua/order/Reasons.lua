--[[
drive-lab - order.Reasons (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Why whoever drives (work.Crews) refuses or stands, as a text for the player (order.Desk). The crews say it in English words,
as the lab does (work.FieldWork, team.*, the game part's Crew, Machines, FieldReader ...); here each reason they can give
becomes a key of game/FS25_Lotse/modDesc.xml, with what changes in it (names, metres, a reason inside a reason) as its
{1}, {2}. drive-lab/tests/test_order_reasons.lua looks through the sources for a reason that has no text here.

Reasons.of(why, nameOf) -> a text { key, argument ... } (order.Desk.say), or the words as they are if they are not known
   nameOf(id) -> the rig's name, or nil: a rig's id in a reason is shown as its name
Reasons.KEYS             every key a reason can become
Reasons.WORDS            the reasons that are always the same words -> key
Reasons.EXAMPLES         one reason for each kind of reason, with the longest arguments that occur (the windows must hold them)
]]
local Troubles = require("order.Troubles")

local Reasons = {}

--- the reasons that are always the same words -> key
local WORDS = {
    -- work.Crews
    ["only forage harvesters are driven so far"] = "whyOnlyChoppers",
    ["only one mower is driven so far"] = "whyOneMower",
    ["rakes are not driven yet"] = "whyNoRakesYet",
    -- work.Mowing, team.Mow
    ["a mower cannot be paused or replaced yet"] = "whyMowerNoPause",
    tooSmall = "whyTooSmallToMow",
    ["only unloaders can join a crew at work so far"] = "whyOnlyUnloadersJoin",
    notRunning = "whyNotRunning",
    -- work.FieldWork, work.Unloading
    ["a chopper needs an unloader"] = "whyNeedsUnloader",
    stopped = "whyStopped",
    ["the wagon is full, and there is no silo it could drive to"] = "whyFullNoSilo",
    ["nobody gets on"] = "whyNobodyGetsOn",
    ["it does not belong to this work"] = "whyNotInIt",
    ["nothing is under way"] = "whyNothingUnderWay",
    ["the chopper cannot be paused yet"] = "whyChopperNoPause",
    ["it is not paused"] = "whyNotPaused",
    ["there is no other chopper"] = "whyNoOtherChopper",
    ["nobody can take over here"] = "whyNobodyTakesOver",
    ["a crew at work takes one more only if there is a silo"] = "whyAddNeedsSilo",
    ["it stands too far from the roads between the field and the silo: drive it nearer"] = "whyFarFromRoad",
    ["nothing takes the crop where it stands"] = "whyNothingTakes",
    -- work.FieldShape
    ["the field has no area"] = "whyNoArea",
    ["nothing stands on the field any more"] = "whyNothingStands",
    -- work.Silos, team.SiloEnds, team.Bunker
    ["no AutoDrive network"] = "whyNoNetwork",
    ["the bunker silo is closed at both ends: the Lotse only drives through bunker silos open at both ends"] = "whyClosedBoth",
    ["the bunker silo is closed at one end: the Lotse only drives through bunker silos open at both ends"] = "whyClosedOne",
    ["the silo's marker lies inside the bunker silo: it has to lie before one of its ends"] = "whyMarkerInside",
    ["the silo's marker lies before no end of the bunker silo"] = "whyMarkerNoEnd",
    -- team.Trips
    ["there is none"] = "whyNoRoute",
    ["some of it has to be driven backwards"] = "whyBackwards",
    ["the way back from the bunker silo never leaves it"] = "whyBunkerNoExit",
    -- team.RowTeam, team.Rows, team.Alone
    ["the chopper does not get round"] = "whyChopperNoTurn",
    ["too close to the maize or the edge"] = "whyTooClose",
    ["the full one does not get off"] = "whyFullNotOff",
    ["no order in which all get through"] = "whyNoSequence",
    ["the field has no gate"] = "whyNoGate",
    ["no way off the field"] = "whyNoWayOff",
    ["no way round the chopper for two"] = "whyNoRoomForTwo",
    ["the rows are too close together to stay outside"] = "whyRowsClose",
    ["not enough room for the bend"] = "whyNoRoomBend",
    ["no bend"] = "whyNoBend",
    ["the row is too short for the bend"] = "whyRowShort",
    ["no way back to the chopper"] = "whyNoWayBackToChopper",
    ["the pipe does not reach that far while the chopper backs up"] = "whyPipeNotThatFar",
    ["no room on the outside of the bend"] = "whyNoRoomOutside",
    ["too near the corner for the full one"] = "whyNearCorner",
    ["the strip round the field is too narrow"] = "whyStripNarrow",
    ["the row is too short to come out onto the grass"] = "whyRowShortForGrass",
    -- team.Headland (work.FieldWork: "the headland: ...")
    ["the rigs do not get round a corner of the field, however wide the headland"] = "whyNoHeadlandTurn",
    ["either all of the headland is cut already, or nothing"] = "whyHeadlandAllOrNothing",
    ["the field is too small for that headland"] = "whyTooSmallForHeadland",
    -- network.FieldAccess
    ["no gate with a track to the road this rig can drive"] = "whyNoGateTrack",
    ["no way by road between the field and the silo"] = "whyNoRoadBetween",
    -- plan.Planner (work.Approach)
    ["no way found"] = "whyNoWayFound",
    ["the start touches an obstacle"] = "whyStartBlocked",
    ["the way found does not hold when driven again"] = "whyWayNotHeld",
    -- work.Around
    ["no way round the field over the open ground"] = "whyNoWayRound",
    -- the game part: Crew, CrewJob, Network, FieldReader, Machines, BunkerSilos
    ["it is not there any more"] = "whyGone",
    ["the game lets no helper drive it now"] = "whyNoHelperNow",
    ["the game does not start it"] = "whyGameNoStart",
    ["as many helpers as the game allows are at work"] = "whyHelperLimit",
    ["the vehicle is gone"] = "whyGone",
    ["no permission to hire helpers"] = "whyNoPermission",
    ["somebody else uses the vehicle"] = "whyInUse",
    ["AutoDrive is not running"] = "whyNoAutoDrive",
    ["AutoDrive has no road network on this map"] = "whyNoNetworkOnMap",
    ["there is no such field"] = "whyNoSuchField",
    ["the map has no outline for this field"] = "whyNoOutline",
    ["nothing grows on the field"] = "whyNothingGrows",
    ["the header does not harvest what grows there"] = "whyWrongHeader",
    ["the crop is not ripe"] = "whyNotRipe",
    ["the mower does not mow what grows there"] = "whyMowerWrongCrop",
    ["the grass is not ready to mow"] = "whyGrassNotReady",
    ["it has no mower"] = "whyNoMower",
    ["it is no harvester"] = "whyNoHarvester",
    ["it has no pipe"] = "whyNoPipe",
    ["it has a tank: only forage harvesters so far"] = "whyHasTank",
    ["it has no header"] = "whyNoHeader",
    ["there is something else in its wagon"] = "whyOtherInWagon",
    ["it has no wagon that takes the crop"] = "whyNoWagon",
    ["it has no discharge"] = "whyNoDischarge",
    ["it has no discharge node"] = "whyNoDischarge",
    ["the wagon cannot tip to the ground now"] = "whyCannotTip",
    ["the wagon never tips to the ground"] = "whyNeverTips",
    ["the farm may not tip on this land"] = "whyNotOnThisLand",
    ["there is no room on the ground here"] = "whyNoRoomOnGround",
}

--- the reasons with something in them that changes: { Lua pattern, key, what each capture is }, the first that fits counts.
--- reason: a reason itself (Reasons.of); name: a name, or a rig's id; number: as it is; metres: rounded to 0.1 m.
--- No key: only the reason inside counts (it says enough)
local PATTERNS = {
    { "^the field is too small: (%d+) m wide, a crew needs (%d+) m$", "whyTooSmall", { "number", "number" } },
    { "^the field is not a rectangle: (.+)$", "whyNotRectangle", { "reason" } },
    { "^its edge comes in by (%d+) m from a straight line, (%d+) m are allowed$", "whyEdgeIn", { "number", "number" } },
    { "^a corner is missing by (%d+) m, (%d+) m are allowed$", "whyCornerMissing", { "number", "number" } },
    { "^the headland has to be cut first: (%d+) m round the field, (%d+) m are$", "whyHeadland", { "number", "number" } },
    { "^the field and the road: (.+)$", "whyFieldAndRoad", { "reason" } },
    { "^no way round at the end of row (%d+): (.+)$", "whyNoTurn", { "number", "reason" } },
    { "^it is (%d+) m from where it was: drive it nearer than (%d+) m first$", "whyFarFromPlace", { "number", "number" } },
    { "^it finds no way onto the road: (.+)$", "whyNoWayOntoRoad", { "reason" } },
    { "^it finds no way by road to the field: (.+)$", "whyNoRoadToField", { "reason" } },
    { "^it finds no way back to where it was: (.+)$", "whyNoWayBack", { "reason" } },
    { "^no way by road (.+)$", "whyNoRoad", { "reason" } },
    { "^to the silo: (.+)$", "whyToSilo", { "reason" } },
    { "^back from the silo: (.+)$", "whyBackFromSilo", { "reason" } },
    { "^back from the bunker silo: (.+)$", "whyBackFromBunker", { "reason" } },
    { "^lane (%d+) of the bunker silo: (.+)$", "whyBunkerLane", { "number", "reason" } },
    { "^no way into the bunker silo: (.+)$", "whyNoWayIntoBunker", { "reason" } },
    { "^no way out of the bunker silo onto the road: (.+)$", "whyNoWayOutOfBunker", { "reason" } },
    { "^a corner too tight at node (%d+) %(radius ([%d%.]+) m%)$", "whyTightCorner", { "number", "metres" } },
    { "^the pipe's lane: ([%d%.]+)$", "whyPipeLane", { "metres" } },
    { "^no road within (%d+) m of the field$", "whyNoRoadNear", { "number" } },
    { "^no way found within (%d+) steps of the search$", "whyNoWayInSteps", { "number" } },
    { "^to the goal: (.+)$", nil, { "reason" } },
    { "^the headland: (.+)$", nil, { "reason" } },
    { "^to waypoint %d+: (.+)$", nil, { "reason" } },
    { "^AutoDrive has no marker near (.+): set one where the crop is unloaded$", "whyNoMarker", { "name" } },
    { "^(.+): where its walls stand is not known$", "whyWallsUnknown", { "name" } },
    { "^(.+) finds no way to the side of the field by the road: drive it there$", "whyChopperToRoad", { "name" } },
    { "^(.+) finds no way to where it begins: (.+)$", "whyNoWayToStart", { "name", "reason" } },
    -- (a rig's name or id before what it says: work.Crews; the last, as many of the others have a colon too)
    { "^(.-): (.+)$", "rigTrouble", { "name", "reason" } },
}

Reasons.WORDS = WORDS

local KEYS = {}
for _, key in pairs(WORDS) do KEYS[key] = true end
for _, p in ipairs(PATTERNS) do if p[2] then KEYS[p[2]] = true end end
Reasons.KEYS = KEYS

--- one of each, with the longest arguments that occur (or are likely: a rig's name as the game has it)
Reasons.EXAMPLES = {
    "the field is too small: 1234 m wide, a crew needs 1234 m",
    "the field is not a rectangle: its edge comes in by 1234 m from a straight line, 1234 m are allowed",
    "the field is not a rectangle: a corner is missing by 1234 m, 1234 m are allowed",
    "the headland has to be cut first: 1234 m round the field, 1234 m are",
    "the headland: the rigs do not get round a corner of the field, however wide the headland",
    "the headland: either all of the headland is cut already, or nothing",
    "the field and the road: the silo's marker lies inside the bunker silo: it has to lie before one of its ends",
    "the field and the road: no gate with a track to the road this rig can drive",
    "no way round at the end of row 123: the rows are too close together to stay outside",
    "it is 1234 m from where it was: drive it nearer than 60 m first",
    "it finds no way onto the road: to the goal: the way found does not hold when driven again",
    "it finds no way by road to the field: a corner too tight at node 12345 (radius 12.5 m)",
    "it finds no way back to where it was: to the goal: no way found within 12345 steps of the search",
    "no way by road to the silo: a corner too tight at node 12345 (radius 12.5 m)",
    "no way by road back from the silo: some of it has to be driven backwards",
    "no way by road back from the bunker silo: no way out of the bunker silo onto the road: no way found within 12345 steps of the search",
    "no way by road lane 12 of the bunker silo: no way into the bunker silo: the start touches an obstacle",
    "no way round at the end of row 123: the pipe's lane: 12.345678",
    "no road within 150 m of the field",
    "AutoDrive has no marker near Fahrsilo Hof am Waldrand: set one where the crop is unloaded",
    "Fahrsilo Hof am Waldrand: where its walls stand is not known",
    "Fendt 1050 Vario Abfahrer 12 finds no way to where it begins: to the goal: no way found within 12345 steps of the search",
    "CLAAS JAGUAR 990 Häcksler 12 finds no way to the side of the field by the road: drive it there",
    "Fendt 1050 Vario Abfahrer 12 finds no way to where it begins: no way round the field over the open ground",
    "Fendt 1050 Vario Abfahrer 12: as many helpers as the game allows are at work",
    "Fendt 1050 Vario Abfahrer 12: it has a tank: only forage harvesters so far",
}

--- a reason's capture as the text has it
local function argument(kind, value, nameOf)
    if kind == "reason" then return Reasons.of(value, nameOf) end
    if kind == "name" then return nameOf and nameOf(value) or value end
    if kind == "metres" then
        local n = tonumber(value)
        return n and (n == math.floor(n) and string.format("%d", n) or string.format("%.1f", n)) or value
    end
    return value
end

function Reasons.of(why, nameOf)
    if type(why) ~= "string" then return why end
    local key = WORDS[why] or Troubles.KEYS[why]
    if key then return { key } end
    for _, p in ipairs(PATTERNS) do
        local captures = { why:match(p[1]) }
        if captures[1] ~= nil then
            if not p[2] then return argument(p[3][1], captures[1], nameOf) end
            local out = { p[2] }
            for i, kind in ipairs(p[3]) do out[#out + 1] = argument(kind, captures[i], nameOf) end
            -- (a rig's name before words nobody knows: not a reason of the crews)
            if p[2] == "rigTrouble" and type(out[3]) ~= "table" then return why end
            return out
        end
    end
    return why
end

return Reasons
