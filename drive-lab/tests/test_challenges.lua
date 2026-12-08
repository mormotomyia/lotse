--[[
Every challenge the user saved (drive-lab/challenges/*.json, from the web page) must be passed: within its own limits
(decided by the user 2026-12-08: "I want to give you challenges, and you have to solve all of them").
]]
local lu = require("luaunit")
local Json = require("Json")
local Lab = require("Lab")

TestChallenges = {}

local function challengeFiles()
    local dir = LAB .. "/challenges"
    local isWindows = package.config:sub(1, 1) == "\\"
    local cmd = isWindows and ('dir /b "' .. dir:gsub("/", "\\") .. '\\*.json" 2>nul') or ('ls "' .. dir .. '" 2>/dev/null')
    local names = {}
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        local name = line:match("^([%w_%-]+)%.json%s*$")
        if name then table.insert(names, name) end
    end
    pipe:close()
    table.sort(names)
    return names, dir
end

local names, dir = challengeFiles()
for _, name in ipairs(names) do
    TestChallenges["test_" .. name:gsub("%-", "_")] = function()
        local f = assert(io.open(dir .. "/" .. name .. ".json", "rb"))
        local challenge = Json.decode(f:read("*a"))
        f:close()
        local r = Lab.run(challenge)
        lu.assertTrue(r.passed, name .. ": " .. table.concat(r.failures, "; "))
    end
end
