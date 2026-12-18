-- Runs all features/*.feature with the step definitions in features/steps/*.lua.
-- usage: luajit tests/bdd/run_features.lua        exit code 1 if a scenario fails or a step is missing
-- SCENARIO_ONLY=<text>: only the scenarios whose name contains <text>
-- FEATURE_ONLY=<file name>: only that feature file, e.g. demo_run.feature (tools/test-all.ps1 runs each on its own)
local script = (arg and arg[0] or "tests/bdd/run_features.lua"):gsub("\\", "/")
local bddDir = script:match("^(.*)/[^/]*$") or "."
ROOT = bddDir:gsub("/?tests/bdd$", "")
if ROOT == "" then
    ROOT = "."
end
package.path = table.concat({ ROOT .. "/tests/lib/?.lua", ROOT .. "/tests/mocks/?.lua", package.path }, ";")

dofile(ROOT .. "/tests/bdd/gherkin.lua")

local function list(dir, suffix)
    local isWindows = package.config:sub(1, 1) == "\\"
    local cmd = isWindows and ('dir /b "' .. dir:gsub("/", "\\") .. '" 2>nul') or ('ls "' .. dir .. '" 2>/dev/null')
    local names = {}
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        line = line:gsub("%s+$", "")
        if line:sub(-#suffix) == suffix then
            table.insert(names, line)
        end
    end
    pipe:close()
    table.sort(names)
    return names
end

local function readFile(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

Steps = Gherkin.newRegistry()
for _, name in ipairs(list(ROOT .. "/features/steps", ".lua")) do
    dofile(ROOT .. "/features/steps/" .. name)
end

local results = {}
local onlyFile = os.getenv("FEATURE_ONLY")
for _, name in ipairs(list(ROOT .. "/features", ".feature")) do
    if onlyFile == nil or onlyFile == "" or name == onlyFile then
        local feature = Gherkin.parse(readFile(ROOT .. "/features/" .. name), "features/" .. name)
        local only = os.getenv("SCENARIO_ONLY")
        if only then
            local kept = {}
            for _, sc in ipairs(feature.scenarios) do
                if sc.name:find(only, 1, true) then
                    table.insert(kept, sc)
                end
            end
            feature.scenarios = kept
        end
        if #feature.scenarios > 0 then
            table.insert(results, Gherkin.runFeature(feature, Steps))
        end
    end
end

local summary = Gherkin.report(results)
os.exit(summary.failed == 0 and 0 or 1)
