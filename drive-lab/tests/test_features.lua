--[[
The behaviour (features/*.feature) bound to the tests that show it.

Every "Scenario:" line ends with the tests that show it, in brackets: luaunit names, a test method or a whole class
  Scenario: A faster vehicle catches up and stays behind  [TestFollowing.testAFasterVehicleCatchesUpAndStaysBehind]
  Scenario: ...  [TestRightOfWayComparison, TestRightOfWayNetwork.testAreaStopLinesLieBeforeTheSplitClearOfEveryOtherLane]
A scenario tagged @wanted (asked for, not built yet) ends with [wanted] instead.

The features are not executed themselves; this test keeps them and the tests from drifting apart. It fails when
  - a scenario (not @wanted) names no test, or a @wanted one names tests;
  - a named test does not exist (renamed, removed, or a class without tests);
  - a test file's "-- Scenario: <name>" comment names a scenario that no feature has (the scenario was renamed);
  - a feature mentions a test file or a test that does not exist;
  - two test files define the same test class (the one loaded later replaces the other's tests unseen).
The tests are looked up in the loaded test classes (the globals luaunit runs, generated tests included); a test file
not loaded yet (TEST_ONLY) is loaded here.
]]
local lu = require("luaunit")

local FEATURES = LAB .. "/features"
local TESTS = LAB .. "/tests"
local SELF = "test_features.lua"

local function read(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

--- the file names in dir matching the Lua pattern, sorted
local function list(dir, pattern)
    local isWindows = package.config:sub(1, 1) == "\\"
    local cmd = isWindows and ('dir /b "' .. dir:gsub("/", "\\") .. '" 2>nul') or ('ls "' .. dir .. '" 2>/dev/null')
    local names = {}
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        line = line:gsub("%s+$", "")
        if line:match(pattern) then names[#names + 1] = line end
    end
    pipe:close()
    table.sort(names)
    return names
end

local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

---------------------------------------------------------------------------------------------------------------------
-- the features

--- the scenarios of a feature file: { file, line, name, tags = { [tag] = true }, tests = { names } or nil }, and the
--- lines that are not scenario lines (the description and the steps: what the feature mentions)
local function parseFeature(text, file)
    local scenarios, other = {}, {}
    local tags = {}
    local n = 0
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        n = n + 1
        line = line:gsub("\r$", "")
        local body = line:match("^%s*(.-)%s*$")
        local title = body:match("^Scenario:%s*(.*)$") or body:match("^Scenario Outline:%s*(.*)$")
        if title then
            local name, bracket = title:match("^(.-)%s*%[([^%]]*)%]$")
            local sc = { file = file, line = n, name = name or title, tags = tags }
            if bracket then
                sc.tests = {}
                for item in bracket:gmatch("[^,]+") do
                    sc.tests[#sc.tests + 1] = item:match("^%s*(.-)%s*$")
                end
            end
            scenarios[#scenarios + 1] = sc
            tags = {}
        elseif body:sub(1, 1) == "@" then
            for tag in body:gmatch("@[%w%-_]+") do tags[tag] = true end
        else
            if body ~= "" and body:sub(1, 1) ~= "#" then tags = {} end
            other[#other + 1] = { line = n, text = line }
        end
    end
    return scenarios, other
end

local function features()
    local out = {}
    for _, name in ipairs(list(FEATURES, "%.feature$")) do
        local scenarios, other = parseFeature(read(FEATURES .. "/" .. name), "features/" .. name)
        out[#out + 1] = { file = "features/" .. name, scenarios = scenarios, other = other }
    end
    return out
end

local function where(sc)
    return string.format("%s:%d \"%s\"", sc.file, sc.line, sc.name)
end

---------------------------------------------------------------------------------------------------------------------
-- the tests

--- the test classes each test file defines (from its source: "TestX = {}"), -> { [file] = { classes } }
local function testFiles()
    local out = {}
    for _, name in ipairs(list(TESTS, "^test_[%w_]+%.lua$")) do
        local classes = {}
        for cls in ("\n" .. read(TESTS .. "/" .. name)):gmatch("\n(Test[%w_]*)%s*=%s*{") do
            classes[#classes + 1] = cls
        end
        out[name] = classes
    end
    return out
end

--- every test file loaded (as run.lua loads them): a file whose classes are not there yet is loaded now
local function loadAll()
    for name, classes in pairs(testFiles()) do
        if name ~= SELF then
            local missing = false
            for _, cls in ipairs(classes) do
                if type(_G[cls]) ~= "table" then missing = true end
            end
            if missing then dofile(TESTS .. "/" .. name) end
        end
    end
end

local function isTest(name)
    return type(name) == "string" and lu.LuaUnit.isMethodTestName(name)
end

--- the Pester tests of tools/*.Tests.ps1: { ["<Describe>"] = { ["<It>"] = true } } (names in single quotes)
local pesterCache
local function pesterTests()
    if pesterCache then return pesterCache end
    pesterCache = {}
    for _, name in ipairs(list(LAB .. "/tools", "%.Tests%.ps1$")) do
        local current
        for line in (read(LAB .. "/tools/" .. name) .. "\n"):gmatch("([^\n]*)\n") do
            local d = line:match("^%s*Describe%s+'([^']*)'")
            local it = line:match("^%s*It%s+'([^']*)'")
            if d then
                current = d
                pesterCache[d] = pesterCache[d] or {}
            elseif it and current then
                pesterCache[current][it] = true
            end
        end
    end
    return pesterCache
end

--- does the test (TestClass.testMethod) or the class (TestClass, with at least one test) exist; or a Pester test:
--- "Pester: <Describe>" (with at least one It) or "Pester: <Describe> / <It>"
local function testExists(name)
    local pester = name:match("^Pester:%s*(.-)%s*$")
    if pester then
        local d, it = pester:match("^(.-)%s+/%s+(.+)$")
        local all = pesterTests()
        if d then return all[d] ~= nil and all[d][it] == true end
        return all[pester] ~= nil and next(all[pester]) ~= nil
    end
    local cls, method = name:match("^(Test[%w_]*)%.([%w_]+)$")
    if cls then
        return type(_G[cls]) == "table" and isTest(method) and type(_G[cls][method]) == "function"
    end
    if name:match("^Test[%w_]*$") and type(_G[name]) == "table" then
        for k, v in pairs(_G[name]) do
            if isTest(k) and type(v) == "function" then return true end
        end
    end
    return false
end

---------------------------------------------------------------------------------------------------------------------

TestFeatures = {}

function TestFeatures:testTheFeaturesAreThere()
    local all = features()
    lu.assertTrue(#all >= 6, "feature files: " .. #all)
    for _, f in ipairs(all) do
        lu.assertTrue(#f.scenarios >= 1, f.file .. " has no scenario")
    end
end

function TestFeatures:testEveryScenarioNamesItsTests()
    local unbound = {}
    for _, f in ipairs(features()) do
        for _, sc in ipairs(f.scenarios) do
            local wanted = sc.tags["@wanted"]
            local saysWanted = sc.tests and #sc.tests == 1 and sc.tests[1] == "wanted"
            if wanted and not saysWanted then
                unbound[#unbound + 1] = where(sc) .. ": @wanted, so [wanted]"
            elseif not wanted and (sc.tests == nil or #sc.tests == 0 or sc.tests[1] == "") then
                unbound[#unbound + 1] = where(sc) .. ": names no test"
            elseif not wanted and saysWanted then
                unbound[#unbound + 1] = where(sc) .. ": [wanted] without the tag @wanted"
            end
        end
    end
    lu.assertEquals(#unbound, 0, "\n  " .. table.concat(unbound, "\n  "))
end

function TestFeatures:testEveryNamedTestExists()
    loadAll()
    local missing = {}
    for _, f in ipairs(features()) do
        for _, sc in ipairs(f.scenarios) do
            if not sc.tags["@wanted"] then
                for _, name in ipairs(sc.tests or {}) do
                    if not testExists(name) then
                        missing[#missing + 1] = where(sc) .. ": no test " .. name
                    end
                end
            end
        end
    end
    lu.assertEquals(#missing, 0, "\n  " .. table.concat(missing, "\n  "))
end

--- "-- Scenario: <name> ..." (or "--- Scenario: ...") in a test file: a feature has a scenario of that name
function TestFeatures:testTheScenariosTheTestsNameExist()
    local names = {}
    for _, f in ipairs(features()) do
        for _, sc in ipairs(f.scenarios) do names[#names + 1] = sc.name end
    end
    local function known(text)
        for _, name in ipairs(names) do
            if text:sub(1, #name) == name then return true end
        end
        return false
    end
    local unknown = {}
    for name in pairs(testFiles()) do
        local n = 0
        for line in (read(TESTS .. "/" .. name) .. "\n"):gmatch("([^\n]*)\n") do
            n = n + 1
            local text = line:match("^%s*%-%-+%s*Scenario:%s*(.-)%s*$")
            if text and not known(text) then
                unknown[#unknown + 1] = string.format("tests/%s:%d: no scenario \"%s\"", name, n, text)
            end
        end
    end
    table.sort(unknown)
    lu.assertEquals(#unknown, 0, "\n  " .. table.concat(unknown, "\n  "))
end

--- the test files (tests/....lua) and tests (TestX, TestX.testY) a feature mentions outside its scenario lines
function TestFeatures:testWhatTheFeaturesMentionExists()
    loadAll()
    local missing = {}
    for _, f in ipairs(features()) do
        for _, l in ipairs(f.other) do
            for path in l.text:gmatch("tests/[%w_/]+%.lua") do
                if not exists(LAB .. "/" .. path) then
                    missing[#missing + 1] = string.format("%s:%d: no file %s", f.file, l.line, path)
                end
            end
            for name in l.text:gmatch("%f[%w_]Test%u[%w_]*%.?[%w_]*") do
                if not testExists(name) then
                    missing[#missing + 1] = string.format("%s:%d: no test %s", f.file, l.line, name)
                end
            end
        end
    end
    lu.assertEquals(#missing, 0, "\n  " .. table.concat(missing, "\n  "))
end

function TestFeatures:testEachTestClassIsDefinedInOneFileOnly()
    local seen, twice = {}, {}
    local files = testFiles()
    local names = {}
    for name in pairs(files) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        for _, cls in ipairs(files[name]) do
            if seen[cls] and seen[cls] ~= name then
                twice[#twice + 1] = string.format("%s in %s and %s", cls, seen[cls], name)
            end
            seen[cls] = seen[cls] or name
        end
    end
    lu.assertEquals(#twice, 0, "\n  " .. table.concat(twice, "\n  "))
end

--- a scenario may name the Pester tests of the web server's tools (tools/*.Tests.ps1, run by run.lua with the
--- suite): "Pester: <Describe>" (a Describe block with at least one It) or "Pester: <Describe> / <It>"
function TestFeatures:testPesterTestsCanBeNamed()
    lu.assertTrue(testExists("Pester: Save-IntoSavegame"))
    lu.assertTrue(testExists("Pester: Save-IntoSavegame / writes nothing while FS25 runs"))
    lu.assertFalse(testExists("Pester: Save-IntoSavegame / does something nobody tests"))
    lu.assertFalse(testExists("Pester: No-SuchDescribe"))
end
