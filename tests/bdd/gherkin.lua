--[[
Minimal Gherkin runner for Lua 5.1 / LuaJIT (test infrastructure, not part of the mod).

Supports: Feature/Funktionalität, Background/Grundlage, Scenario/Szenario/Beispiel,
Scenario Outline/Szenariogrundriss + Examples/Beispiele, Given/When/Then/And/But and the German
Angenommen/Gegeben sei/Wenn/Dann/Und/Aber, tags (@pending = not run yet; the old German @offen is still
accepted), data tables, # comments. The features in features/ are written in English.
Step definitions are Lua patterns; captures and an optional data table are passed to the step function.
]]

Gherkin = {}

-- the runner's own output; steps may replace the global print (tests/mocks/engine.lua captures it)
local runnerPrint = print

local BLOCKS = {
    { kind = "feature", words = { "Feature", "Funktionalität", "Funktion" } },
    { kind = "background", words = { "Background", "Grundlage", "Hintergrund", "Voraussetzungen" } },
    { kind = "outline", words = { "Scenario Outline", "Scenario Template", "Szenariogrundriss", "Szenarien" } },
    { kind = "examples", words = { "Examples", "Scenarios", "Beispiele" } },
    { kind = "scenario", words = { "Scenario", "Example", "Szenario", "Beispiel" } },
}
local STEP_WORDS = { "Given", "When", "Then", "And", "But", "Angenommen", "Gegeben seien", "Gegeben sei",
                     "Wenn", "Dann", "Und", "Aber" }

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function startsWithWord(line, word)
    return line:sub(1, #word) == word
end

local function matchBlock(line)
    for _, b in ipairs(BLOCKS) do
        for _, w in ipairs(b.words) do
            if startsWithWord(line, w .. ":") then
                return b.kind, trim(line:sub(#w + 2))
            end
        end
    end
end

local function matchStep(line)
    for _, w in ipairs(STEP_WORDS) do
        if startsWithWord(line, w .. " ") then
            return w, trim(line:sub(#w + 2))
        end
    end
end

local function splitRow(line)
    local cells = {}
    local inner = line:match("^|(.*)|$")
    for cell in (inner .. "|"):gmatch("([^|]*)|") do
        table.insert(cells, trim(cell))
    end
    return cells
end

local function expandOutline(outline)
    local res = {}
    local ex = outline.examples
    if ex == nil or #ex < 2 then
        return res
    end
    local header = ex[1]
    for r = 2, #ex do
        local row = ex[r]
        local function substitute(text)
            for i, name in ipairs(header) do
                text = text:gsub("<" .. name:gsub("%p", "%%%0") .. ">", (row[i]:gsub("%%", "%%%%")))
            end
            return text
        end
        local labels = {}
        for i, name in ipairs(header) do
            table.insert(labels, name .. "=" .. row[i])
        end
        local steps = {}
        for _, s in ipairs(outline.steps) do
            table.insert(steps, { keyword = s.keyword, text = substitute(s.text), table = s.table, line = s.line })
        end
        table.insert(res, { name = outline.name .. " (" .. table.concat(labels, ", ") .. ")", tags = outline.tags,
                            steps = steps, line = outline.line })
    end
    return res
end

--- parse feature text into { name, source, background = {steps}, scenarios = { {name, tags, steps, line} } }
function Gherkin.parse(text, source)
    local feature = { name = "", source = source or "?", background = {}, scenarios = {} }
    local current = nil          -- step list being filled
    local outline = nil
    local pendingTags = {}
    local lastStep = nil
    local inExamples = false

    local function closeOutline()
        if outline then
            for _, s in ipairs(expandOutline(outline)) do
                table.insert(feature.scenarios, s)
            end
            outline = nil
        end
    end

    local lineNo = 0
    for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
        lineNo = lineNo + 1
        local line = trim(raw:gsub("\r$", ""))
        if line == "" or line:sub(1, 1) == "#" then
            -- empty line or comment (including "# language: de")
        elseif line:sub(1, 1) == "@" then
            for tag in line:gmatch("@[^%s]+") do
                table.insert(pendingTags, tag)
            end
        elseif line:sub(1, 1) == "|" then
            local row = splitRow(line)
            if inExamples then
                table.insert(outline.examples, row)
            elseif lastStep then
                lastStep.table = lastStep.table or {}
                table.insert(lastStep.table, row)
            else
                error(string.format("%s line %d: table without a step", feature.source, lineNo))
            end
        else
            local kind, title = matchBlock(line)
            if kind == "feature" then
                feature.name = title
                pendingTags = {}
            elseif kind == "background" then
                current, lastStep, inExamples = feature.background, nil, false
            elseif kind == "scenario" or kind == "outline" then
                closeOutline()
                local sc = { name = title, tags = pendingTags, steps = {}, line = lineNo }
                pendingTags = {}
                if kind == "scenario" then
                    table.insert(feature.scenarios, sc)
                else
                    sc.examples = {}
                    outline = sc
                end
                current, lastStep, inExamples = sc.steps, nil, false
            elseif kind == "examples" then
                if not outline then
                    error(string.format("%s line %d: examples outside an outline", feature.source, lineNo))
                end
                inExamples, lastStep = true, nil
            else
                local keyword, stepText = matchStep(line)
                if keyword then
                    if current == nil then
                        error(string.format("%s line %d: step outside a scenario", feature.source, lineNo))
                    end
                    lastStep = { keyword = keyword, text = stepText, line = lineNo }
                    table.insert(current, lastStep)
                elseif current == nil then
                    -- free description text below the feature title
                else
                    error(string.format("%s line %d: cannot parse '%s'", feature.source, lineNo, line))
                end
            end
        end
    end
    closeOutline()
    return feature
end

---------------------------------------------------------------------------
-- step registry and execution
---------------------------------------------------------------------------
local Registry = {}
Registry.__index = Registry

function Gherkin.newRegistry()
    return setmetatable({ defs = {} }, Registry)
end

function Registry:define(pattern, fn)
    table.insert(self.defs, { pattern = pattern, fn = fn })
end

function Registry:find(text)
    local found, captures = nil, nil
    for _, d in ipairs(self.defs) do
        local caps = { text:match(d.pattern) }
        if #caps > 0 then
            if found then
                return nil, nil, "ambiguous step: '" .. text .. "' matches '" .. found.pattern .. "' and '" .. d.pattern .. "'"
            end
            found, captures = d, caps
        end
    end
    return found, captures
end

local function hasTag(scenario, tag)
    for _, t in ipairs(scenario.tags or {}) do
        if t == tag then
            return true
        end
    end
    return false
end

local function runScenario(feature, scenario, registry)
    local result = { name = scenario.name, line = scenario.line }
    if hasTag(scenario, "@pending") or hasTag(scenario, "@offen") then
        result.status = "pending"
        return result
    end
    local world = {}
    local steps = {}
    for _, s in ipairs(feature.background) do
        table.insert(steps, s)
    end
    for _, s in ipairs(scenario.steps) do
        table.insert(steps, s)
    end
    for _, step in ipairs(steps) do
        local label = step.keyword .. " " .. step.text
        local def, caps, problem = registry:find(step.text)
        if problem then
            result.status, result.failedStep, result.message = "failed", label, problem
            return result
        end
        if not def then
            result.status, result.failedStep, result.message = "undefined", label, "no step definition matches"
            return result
        end
        -- a pattern with no captures still returns the whole match as one capture: drop it
        if #caps == 1 and caps[1] == step.text and not def.pattern:find("%(") then
            caps = {}
        end
        if step.table then
            table.insert(caps, step.table)
        end
        local ok, err = pcall(def.fn, world, unpack(caps))
        if not ok then
            result.status, result.failedStep, result.message = "failed", label, tostring(err)
            return result
        end
    end
    result.status = "passed"
    return result
end

function Gherkin.runFeature(feature, registry)
    local results = { name = feature.name, source = feature.source, scenarios = {} }
    for _, sc in ipairs(feature.scenarios) do
        table.insert(results.scenarios, runScenario(feature, sc, registry))
    end
    return results
end

local LABEL = { passed = "[OK]     ", failed = "[FAILED] ", undefined = "[MISSING]", pending = "[PENDING]" }

--- print results; returns { passed, failed, pending }
function Gherkin.report(featureResults, out)
    out = out or runnerPrint
    local summary = { passed = 0, failed = 0, pending = 0 }
    for _, fr in ipairs(featureResults) do
        out("")
        out(fr.name .. "  (" .. fr.source .. ")")
        for _, s in ipairs(fr.scenarios) do
            out("  " .. LABEL[s.status] .. " " .. s.name)
            if s.status == "passed" then
                summary.passed = summary.passed + 1
            elseif s.status == "pending" then
                summary.pending = summary.pending + 1
            else
                summary.failed = summary.failed + 1
                out("            Step: " .. s.failedStep)
                out("            " .. s.message)
            end
        end
    end
    out("")
    out(string.format("Scenarios: %d passed, %d failed, %d pending",
            summary.passed, summary.failed, summary.pending))
    return summary
end
