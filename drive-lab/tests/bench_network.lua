--[[
The user's AutoDrive network (skipped when the file is not there): loading it, and checking it. Moved from
tests/test_network.lua TestNetworkUserFile.testLoadsTheUsersNetworkFast (now testLoadsTheUsersNetwork) and
tests/test_check.lua TestCheckUserNetwork.testFindsWhatTheUserSees (2026-12-12); what they find stays there.
]]
local Lab = require("Lab")
local AD = require("network.ADNetwork")
local ADCheck = require("network.ADCheck")

local USER_FILE = (os.getenv("USERPROFILE") or "") ..
        "/Documents/My Games/FarmingSimulator2025/savegame3/AutoDrive_config.xml"

local function userNetwork()
    local f = io.open(USER_FILE, "rb")
    if not f then Bench.skip("the user's AutoDrive_config.xml is not there: " .. USER_FILE) end
    local raw = f:read("*a")
    f:close()
    return raw
end

Bench.add {
    name = "the user's network: load with junctions and stop lines",
    from = "test_network.lua TestNetworkUserFile.testLoadsTheUsersNetworkFast",
    warmup = 1,
    runs = 5,
    setup = userNetwork,
    run = function(raw)
        local t0 = Lab.clock()
        AD.load(raw)
        return { seconds = Lab.clock() - t0 }
    end,
    budgets = {
        { what = "load", unit = "s", value = function(s) return s.seconds end, max = 1.0 },
    },
}

Bench.add {
    name = "the user's network: load and check",
    from = "test_check.lua TestCheckUserNetwork.testFindsWhatTheUserSees",
    warmup = 1,
    runs = 3,
    setup = userNetwork,
    run = function(raw)
        local t0 = Lab.clock()
        local g = AD.load(raw)
        ADCheck.check(g, { xml = raw })
        return { seconds = Lab.clock() - t0 }
    end,
    budgets = {
        { what = "load and check", unit = "s", value = function(s) return s.seconds end, max = 5 },
    },
}
