Feature: A version of the mod is a git tag on main
  Decided by the user (2026-12-18): versions exist only on main, and a version is a git tag there (lotse-v<number>, the
  repository holds other mods too). Nobody counts the number up in modDesc.xml by hand: the build (game/build.lua,
  tools/build-lotse.ps1) takes it from the tag of what it builds, so the same number is never two different mods.

  Scenario: The number comes from the tag  [TestGameVersion.testTheNumberIsTheTags, TestGameVersion.testTheModDescGetsIt]
    Given main's commit is tagged lotse-v0.1.1.0
    When the mod is built from it
    Then its modDesc.xml says version 0.1.1.0

  Scenario: Nothing to install without a tag  [TestGameVersion.testNoTagNoVersion, TestGameVersion.testTheBuildRefusesWithoutATag]
    Given the commit it is built from has no tag lotse-v...
    Then the build stops and says so: tag it on main first
    And only a build asked for as untagged goes on, with version 0.0.0.0, never to be installed

  Scenario: Changed sources are not the tag  [TestGameVersion.testChangedSourcesAreNotTheTag]
    Given the commit is tagged, but a file the mod is built from is changed and not committed
    Then the build stops and says which, since the zip would not be what the tag says
    And changes elsewhere in the repository (another mod, notes) do not count

  Scenario: Only the mod's own tags, only real numbers  [TestGameVersion.testOnlyLotseTags]
    Then a tag of something else (logistics-v79) is no version of the mod
    And a tag whose number is not four numbers, as the game has them (lotse-v1.2), stops the build

  Scenario: The sources carry no number  [TestGameVersion.testTheSourceHasNoNumber]
    Then game/FS25_Lotse/modDesc.xml says 0.0.0.0, and the build writes the number only into what it builds
