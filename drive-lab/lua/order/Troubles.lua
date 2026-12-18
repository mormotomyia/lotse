--[[
drive-lab - order.Troubles (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Why a vehicle cannot be driven: what the vehicle reader says (game/FS25_Lotse/scripts/VehicleReader.lua) as a text for
the player (order.Desk). drive-lab/tests/test_order_desk.lua looks through the reader for one that has no text here.

Troubles.of(why) -> a text
]]
local Troubles = {}

local KEYS = {
    ["it does not drive itself"] = "troubleNoMotor",
    ["it steers by bending in the middle"] = "troubleBends",
    ["its seat is turned round"] = "troubleSeat",
    ["it has no steered wheels"] = "troubleNoSteering",
    ["it pulls more than one trailer"] = "troubleTrailers",
    ["its trailer hangs in front"] = "troubleInFront",
    ["its trailer has a front axle that turns with the drawbar"] = "troubleTurntable",
    ["its trailer has no axle behind the hitch"] = "troubleNoAxle",
    ["a harvester with a trailer"] = "troubleHarvesterTrailer",
    ["a mower with a trailer"] = "troubleMowerTrailer",
}
Troubles.KEYS = KEYS

function Troubles.of(why) return { KEYS[why] or "troubleOther" } end

return Troubles
