-- drive-lab command line: luajit drive-lab/run.lua <challenge.json>
-- Prints the run (Lab.run; a challenge with "vehicles": Lab.runMany) as JSON; on an error { "error": "..." }. The local web server (tools/serve.ps1) calls it.
local script = (arg and arg[0] or "drive-lab/run.lua"):gsub("\\", "/")
local labDir = script:match("^(.*)/[^/]*$") or "."
package.path = labDir .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local Lab = require("Lab")
local Vehicles = require("sim.Vehicles")

local function readInput()
    if arg[1] then
        local f = assert(io.open(arg[1], "rb"))
        local s = f:read("*a")
        f:close()
        return s
    end
    return io.read("*a")
end

--- the course as driven (resampled), to draw it
local function courseOf(course)
    local sections = {}
    for _, sec in ipairs(course.sections) do
        local pts = {}
        for _, p in ipairs(sec.points) do
            table.insert(pts, { x = p.x, z = p.z })
        end
        table.insert(sections, { reverse = sec.reverse, length = sec.length, points = pts })
    end
    return { sections = sections }
end

local ok, result = pcall(function()
    local challenge = Json.decode(readInput())
    if challenge.vehicles then
        local r = Lab.runMany(challenge)
        for _, v in ipairs(r.vehicles) do
            v.course = courseOf(v.course)
        end
        return r
    end
    local r = Lab.run(challenge)
    local sections = courseOf(r.course).sections
    return { finished = r.finished, passed = r.passed, failures = r.failures, metrics = r.metrics,
             samples = r.samples, course = { sections = sections }, vehicle = r.vehicle,
             dims = r.dims }
end)
if ok then
    io.write(Json.encode(result))
else
    io.write(Json.encode({ error = tostring(result) }))
end
