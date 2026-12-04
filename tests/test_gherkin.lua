local lu = require("luaunit")
dofile(ROOT .. "/tests/bdd/gherkin.lua")

local EN = [[
Feature: Coffee
  Some description that is ignored.

  Background:
    Given a machine

  # a comment
  @fast
  Scenario: Make one
    Given 2 cups
    When I press "start"
    Then I get 2 cups
    And it is hot

  Scenario: Table
    Given these cups:
      | size | count |
      | big  | 1     |
      | small| 3     |
]]

local DE = [[
# language: de
Funktionalität: Kaffee

  Grundlage:
    Angenommen eine Maschine

  @offen
  Szenario: Noch nicht gebaut
    Wenn ich drücke
    Dann passiert was

  Szenariogrundriss: Mehrere Tassen
    Gegeben sei <n> Tassen
    Dann sind es <n> Tassen

    Beispiele:
      | n |
      | 1 |
      | 4 |
]]

TestGherkinParser = {}

function TestGherkinParser:testParsesFeatureScenariosAndSteps()
    local f = Gherkin.parse(EN, "coffee.feature")
    lu.assertEquals(f.name, "Coffee")
    lu.assertEquals(#f.scenarios, 2)
    local s = f.scenarios[1]
    lu.assertEquals(s.name, "Make one")
    lu.assertEquals(s.tags, { "@fast" })
    lu.assertEquals(#s.steps, 4)
    lu.assertEquals(s.steps[2].keyword, "When")
    lu.assertEquals(s.steps[2].text, 'I press "start"')
    lu.assertEquals(s.steps[4].keyword, "And")
end

function TestGherkinParser:testBackgroundIsKeptSeparately()
    local f = Gherkin.parse(EN)
    lu.assertEquals(#f.background, 1)
    lu.assertEquals(f.background[1].text, "a machine")
end

function TestGherkinParser:testDataTableBelongsToPreviousStep()
    local f = Gherkin.parse(EN)
    local step = f.scenarios[2].steps[1]
    lu.assertEquals(step.text, "these cups:")
    lu.assertEquals(step.table, { { "size", "count" }, { "big", "1" }, { "small", "3" } })
end

function TestGherkinParser:testGermanKeywords()
    local f = Gherkin.parse(DE)
    lu.assertEquals(f.name, "Kaffee")
    lu.assertEquals(f.background[1].text, "eine Maschine")
    lu.assertEquals(f.scenarios[1].name, "Noch nicht gebaut")
    lu.assertEquals(f.scenarios[1].tags, { "@offen" })
    lu.assertEquals(f.scenarios[1].steps[1].keyword, "Wenn")
end

function TestGherkinParser:testOutlineIsExpandedPerExampleRow()
    local f = Gherkin.parse(DE)
    lu.assertEquals(#f.scenarios, 3)
    lu.assertEquals(f.scenarios[2].name, "Mehrere Tassen (n=1)")
    lu.assertEquals(f.scenarios[2].steps[1].text, "1 Tassen")
    lu.assertEquals(f.scenarios[3].steps[2].text, "sind es 4 Tassen")
end

function TestGherkinParser:testStepOutsideScenarioIsAnError()
    lu.assertErrorMsgContains("line 2", Gherkin.parse, "Feature: X\nGiven nothing\n")
end

---------------------------------------------------------------------------
TestGherkinRunner = {}

local function registry()
    local r = Gherkin.newRegistry()
    r:define("^a machine$", function(world)
        world.machine = true
        world.cups = 0
    end)
    r:define("^(%d+) cups$", function(world, n)
        world.cups = tonumber(n)
    end)
    r:define('^I press "(%w+)"$', function(world, button)
        world.pressed = button
    end)
    r:define("^I get (%d+) cups$", function(world, n)
        lu.assertEquals(world.cups, tonumber(n))
        lu.assertTrue(world.machine)
    end)
    r:define("^it is hot$", function(world)
        error("too cold")
    end)
    r:define("^these cups:$", function(world, tbl)
        world.rows = #tbl
    end)
    return r
end

local function statusByName(results)
    local res = {}
    for _, s in ipairs(results.scenarios) do
        res[s.name] = s
    end
    return res
end

function TestGherkinRunner:testPassingAndFailingScenarios()
    local res = statusByName(Gherkin.runFeature(Gherkin.parse(EN), registry()))
    lu.assertEquals(res["Make one"].status, "failed")
    lu.assertEquals(res["Make one"].failedStep, "And it is hot")
    lu.assertStrContains(res["Make one"].message, "too cold")
    lu.assertEquals(res["Table"].status, "passed")
end

function TestGherkinRunner:testStepsAfterAFailureAreSkipped()
    local r = registry()
    local reached = false
    r:define("^never$", function()
        reached = true
    end)
    local f = Gherkin.parse("Feature: F\nScenario: S\nGiven 1 cups\nThen I get 2 cups\nAnd never\n")
    local res = Gherkin.runFeature(f, r).scenarios[1]
    lu.assertEquals(res.status, "failed")
    lu.assertFalse(reached)
end

function TestGherkinRunner:testUndefinedStepFails()
    local f = Gherkin.parse("Feature: F\nScenario: S\nGiven something unknown\n")
    local res = Gherkin.runFeature(f, registry()).scenarios[1]
    lu.assertEquals(res.status, "undefined")
    lu.assertEquals(res.failedStep, "Given something unknown")
end

function TestGherkinRunner:testAmbiguousStepFails()
    local r = registry()
    r:define("^(%d+) cups$", function() end)
    local f = Gherkin.parse("Feature: F\nScenario: S\nGiven 3 cups\n")
    local res = Gherkin.runFeature(f, r).scenarios[1]
    lu.assertEquals(res.status, "failed")
    lu.assertStrContains(res.message, "ambiguous")
end

function TestGherkinRunner:testPendingScenarioIsNotRun()
    local f = Gherkin.parse(DE)
    local res = Gherkin.runFeature(f, Gherkin.newRegistry()).scenarios[1]
    lu.assertEquals(res.status, "pending")
end

function TestGherkinRunner:testPendingTagMarksScenarioPending()
    local r = Gherkin.newRegistry()
    local reached = false
    r:define("^run$", function()
        reached = true
    end)
    local f = Gherkin.parse("Feature: F\n@pending\nScenario: S\nGiven run\n")
    local res = Gherkin.runFeature(f, r).scenarios[1]
    lu.assertEquals(res.status, "pending")
    lu.assertFalse(reached)
end

function TestGherkinRunner:testEachScenarioGetsAFreshWorld()
    local r = Gherkin.newRegistry()
    r:define("^mark$", function(world)
        lu.assertNil(world.marked)
        world.marked = true
    end)
    local f = Gherkin.parse("Feature: F\nScenario: A\nGiven mark\nScenario: B\nGiven mark\n")
    local results = Gherkin.runFeature(f, r)
    lu.assertEquals(results.scenarios[1].status, "passed")
    lu.assertEquals(results.scenarios[2].status, "passed")
end

function TestGherkinRunner:testSummaryAndReport()
    local results = { Gherkin.runFeature(Gherkin.parse(EN), registry()) }
    local lines = {}
    local summary = Gherkin.report(results, function(s)
        table.insert(lines, s)
    end)
    lu.assertEquals(summary.passed, 1)
    lu.assertEquals(summary.failed, 1)
    lu.assertEquals(summary.pending, 0)
    local text = table.concat(lines, "\n")
    lu.assertStrContains(text, "Coffee")
    lu.assertStrContains(text, "[OK]      Table")
    lu.assertStrContains(text, "[FAILED]  Make one")
    lu.assertStrContains(text, "Step: And it is hot")
    lu.assertStrContains(text, "too cold")
    lu.assertStrContains(text, "Scenarios: 1 passed, 1 failed, 0 pending")
end
