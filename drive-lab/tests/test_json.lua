--[[
Json: the web page and the Lua driving logic talk JSON (the course goes in, the run comes out).
]]
local lu = require("luaunit")
local Json = require("Json")

TestJson = {}

function TestJson:testDecodesWhatThePageSends()
    local v = Json.decode('{"vehicle":"rig","course":[{"x":1.5,"z":-2,"reverse":true},{"x":3e1,"z":0}],'
            .. '"name":"S \\"curve\\"","nothing":null,"ok":false}')
    lu.assertEquals(v.vehicle, "rig")
    lu.assertEquals(#v.course, 2)
    lu.assertEquals(v.course[1].x, 1.5)
    lu.assertEquals(v.course[1].z, -2)
    lu.assertTrue(v.course[1].reverse)
    lu.assertEquals(v.course[2].x, 30)
    lu.assertEquals(v.name, 'S "curve"')
    lu.assertNil(v.nothing)
    lu.assertFalse(v.ok)
end

function TestJson:testEncodesWhatThePageReads()
    local s = Json.encode({ samples = { { t = 0.5, x = 1, ok = true } }, name = "a\nb", empty = {} })
    local back = Json.decode(s)
    lu.assertEquals(back.samples[1].t, 0.5)
    lu.assertTrue(back.samples[1].ok)
    lu.assertEquals(back.name, "a\nb")
end

function TestJson:testNumbersKeepEnoughDigitsButNoMore()
    lu.assertEquals(Json.encode({ 1 / 3 }), "[0.3333]")
    lu.assertEquals(Json.encode({ 2 }), "[2]")
end

function TestJson:testBrokenInputSaysWhere()
    local ok, err = pcall(Json.decode, '{"a": [1, 2}')
    lu.assertFalse(ok)
    lu.assertStrContains(err, "position")
end
