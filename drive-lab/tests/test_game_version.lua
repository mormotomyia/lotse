--[[
A version of the mod is a git tag on main (features/versions.feature): game/build.lua takes the number from the tag of
what it builds. git is answered here as it would answer.
]]
local lu = require("luaunit")

local ROOT = LAB .. "/.."
local Build = dofile(ROOT .. "/game/build.lua")

TestGameVersion = {}

--- git as it answers: `tag` on HEAD (nil: none), `changed` the lines of git status --porcelain; what it was asked is in .asked
local function git(tag, changed)
    local asked = {}
    local answer = setmetatable({ asked = asked }, { __call = function(_, args)
        asked[#asked + 1] = args
        if args:match("^describe") then
            if tag == nil then return "", false end
            return tag .. "\n", true
        end
        if args:match("^status") then return table.concat(changed or {}, "\n"), true end
        error("git was asked " .. args)
    end })
    return answer
end

local MOD_DESC = '<?xml version="1.0" encoding="utf-8" standalone="no" ?>\n<modDesc descVersion="97">\n    <version>0.0.0.0</version>\n    <title>x</title>\n</modDesc>\n'

function TestGameVersion:testTheNumberIsTheTags()
    lu.assertEquals(Build.version(ROOT, git("lotse-v0.1.1.0")), "0.1.1.0")
    lu.assertEquals(Build.version(ROOT, git("lotse-v1.20.3.4")), "1.20.3.4")
end

function TestGameVersion:testTheModDescGetsIt()
    local stamped = Build.stamped(MOD_DESC, "0.1.1.0")
    lu.assertEquals(stamped, (MOD_DESC:gsub("0%.0%.0%.0", "0.1.1.0")))
    -- (only the mod's version, not the XML's own)
    lu.assertStrContains(stamped, '<?xml version="1.0"')
    lu.assertStrContains(Build.files(ROOT, "0.1.1.0")["modDesc.xml"], "<version>0.1.1.0</version>")
end

function TestGameVersion:testNoTagNoVersion()
    local version, why = Build.version(ROOT, git(nil))
    lu.assertNil(version)
    lu.assertStrContains(why, "no tag lotse-v")
end

function TestGameVersion:testTheBuildRefusesWithoutATag()
    local out = ROOT .. "/build/test-version"
    local n, why = Build.main(ROOT, out, { git = git(nil) })
    lu.assertNil(n)
    lu.assertStrContains(why, "tag it on main")
    local version
    n, version = Build.main(ROOT, out, { git = git(nil), untagged = true })
    lu.assertTrue(n > 50, n)
    lu.assertEquals(version, "0.0.0.0")
    lu.assertStrContains(Build.read(out .. "/modDesc.xml"), "<version>0.0.0.0</version>")
    n, version = Build.main(ROOT, out, { git = git("lotse-v0.1.1.0") })
    lu.assertEquals(version, "0.1.1.0")
    lu.assertStrContains(Build.read(out .. "/modDesc.xml"), "<version>0.1.1.0</version>")
end

function TestGameVersion:testChangedSourcesAreNotTheTag()
    local version, why = Build.version(ROOT, git("lotse-v0.1.1.0", { " M game/FS25_Lotse/scripts/Main.lua", "?? drive-lab/lua/work/New.lua" }))
    lu.assertNil(version)
    lu.assertStrContains(why, "game/FS25_Lotse/scripts/Main.lua")
    lu.assertStrContains(why, "drive-lab/lua/work/New.lua")
    -- (git is only asked about what the mod is built from)
    local g = git("lotse-v0.1.1.0", {})
    lu.assertEquals(Build.version(ROOT, g), "0.1.1.0")
    local status = g.asked[2]
    for _, path in ipairs({ "game/FS25_Lotse", "drive-lab/lua", "game/build.lua", "game/convert" }) do
        lu.assertStrContains(status, path)
    end
    lu.assertNotStrContains(status, "probe")
end

function TestGameVersion:testOnlyLotseTags()
    local g = git("lotse-v0.1.1.0")
    Build.version(ROOT, g)
    lu.assertStrContains(g.asked[1], "--exact-match")
    lu.assertStrContains(g.asked[1], '--match "lotse-v*"')
    local version, why = Build.version(ROOT, git("lotse-v1.2"))
    lu.assertNil(version)
    lu.assertStrContains(why, "lotse-v1.2")
end

function TestGameVersion:testTheSourceHasNoNumber()
    lu.assertStrContains(Build.read(ROOT .. "/game/FS25_Lotse/modDesc.xml"), "<version>0.0.0.0</version>")
    lu.assertStrContains(Build.files(ROOT)["modDesc.xml"], "<version>0.0.0.0</version>")
end
