-- drive-lab command line: luajit drive-lab/plan.lua <task.json>
-- Prints the planned way (plan.Planner) as JSON: { sections, length, expansions } or { reason }; on an error
-- { "error": "..." }. The local web server (tools/serve.ps1) calls it.
local script = (arg and arg[0] or "drive-lab/plan.lua"):gsub("\\", "/")
local labDir = script:match("^(.*)/[^/]*$") or "."
package.path = labDir .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local Planner = require("plan.Planner")

local function readInput()
    if arg[1] then
        local f = assert(io.open(arg[1], "rb"))
        local s = f:read("*a")
        f:close()
        return s
    end
    return io.read("*a")
end

local ok, result = pcall(function()
    local t0 = os.clock()
    local r = Planner.plan(Json.decode(readInput()))
    r.seconds = os.clock() - t0
    return r
end)
io.write(Json.encode(ok and result or { error = tostring(result) }))
