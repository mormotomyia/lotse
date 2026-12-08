--[[
The command line entry the local web server calls: luajit drive-lab/run.lua <challenge.json> prints the run as JSON.
]]
local lu = require("luaunit")
local Json = require("Json")

TestCli = {}

local function luajit()
    local candidates = { (os.getenv("LOCALAPPDATA") or "") .. "/Programs/LuaJIT/bin/luajit.exe", "luajit" }
    for _, c in ipairs(candidates) do
        local f = io.open(c, "rb")
        if f then f:close(); return c end
    end
    return "luajit"
end

local function runCli(challenge)
    local path = os.tmpname()
    if package.config:sub(1, 1) == "\\" and path:sub(1, 1) == "\\" then
        path = (os.getenv("TEMP") or ".") .. path
    end
    local f = assert(io.open(path, "wb"))
    f:write(challenge)
    f:close()
    local cmd = '"' .. luajit() .. '" "' .. LAB .. '/run.lua" "' .. path .. '"'
    if package.config:sub(1, 1) == "\\" then
        cmd = '"' .. cmd .. '"'             -- cmd.exe strips the outer quotes
    end
    local pipe = io.popen(cmd)
    local out = pipe:read("*a")
    pipe:close()
    os.remove(path)
    return out
end

function TestCli:testARunComesBackAsJson()
    local out = runCli('{"vehicle":"rig","sections":[{"points":[{"x":0,"z":0},{"x":0,"z":20}]}]}')
    local r = Json.decode(out)
    lu.assertTrue(r.finished)
    lu.assertTrue(#r.samples > 5)
    lu.assertEquals(#r.course.sections, 1)
    lu.assertTrue(#r.course.sections[1].points > 10, "the course as driven, to draw it")
    lu.assertNotNil(r.dims.trailerFront, "the vehicle's size, to draw it")
end

function TestCli:testBrokenInputComesBackAsAnError()
    local r = Json.decode(runCli('{"vehicle": '))
    lu.assertNotNil(r.error)
end
