-- drive-lab command line: luajit drive-lab/check.lua [AutoDrive_config.xml]   (or the XML on stdin)
-- The network check (network.ADCheck) of an AutoDrive road network as JSON for the web page:
-- { mapName, findings = [ {kind, severity, x, z, nodes, text, value} ], summary = { [kind] = {count, errors, warns,
--   infos} }, seconds }; on an error { "error": "..." }.
local script = (arg and arg[0] or "drive-lab/check.lua"):gsub("\\", "/")
local labDir = script:match("^(.*)/[^/]*$") or "."
package.path = labDir .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local AD = require("network.ADNetwork")
local ADCheck = require("network.ADCheck")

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
    local xml = readInput()
    local g = AD.load(xml)
    local r = ADCheck.check(g, { xml = xml })
    -- an empty summary must stay an object for the page: Json writes {} as []; the page takes both
    return { mapName = g.mapName or "", findings = r.findings, summary = r.summary, seconds = os.clock() - t0 }
end)
io.write(Json.encode(ok and result or { error = tostring(result) }))
