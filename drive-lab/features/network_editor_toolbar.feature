Feature: The network editor has a bar of tools, a save button and versions
  Asked for by the user 2026-12-18, after the first version of the editor alone: "die Entfernen-Taste ist Bruch", "eine Leiste
  oben, die mir erklärt, was ich alles machen kann", "ein sinnvoller Speichern-Button", the versions shown; the column on the
  left with parts to fold open and shut is gone ("komplett Kacke"). The layout was agreed on a drawing the same day:
  - a bar on top: the savegame, the tools (Auswählen, Punkte setzen, Verbinden, Straße zeichnen, Löschen), the direction of
    new links (Einbahn / beide), undo and redo, and the save button;
  - a line under it saying what the chosen tool does, with its buttons (Kette beenden, Straße übernehmen, verwerfen);
  - the map; a column on the right: what is chosen, the road's settings, the versions, the problems in one flat list.
  Every action is a button or a click on the map; no key is needed. The editor alone always edits the savegame it shows.
  The page was checked by hand in the browser on 2026-12-18 with a copy of savegame3 (every tool, saving, looking at a
  version, getting one back); the tests below are those of what the page sends and the server does.

  Rule: Putting points and linking them

    Scenario: A chain of points  [TestEditPlacing.testAChainLinkedFromTheOneBefore, TestEditPlacing.testPrevIsTheNodeTheOperationBeforeMade]
      Given the tool "Punkte setzen"
      When the player clicks on empty ground three times
      Then there are three new points, each linked from the one before, in the direction the bar says
      And a click on a point that is there links the chain to it, and the chain goes on from it
      And a right click, Esc or "Kette beenden" ends the chain

    Scenario: A point on its own  [TestEditPlacing.testANodeOnItsOwn]
      Given the tool "Punkte setzen" and no chain running
      When the player clicks on empty ground
      Then there is a new point, linked to nothing yet

    Scenario: A chain from a point that is gone changes nothing  [TestEditPlacing.testFromANodeThatIsNotThereChangesNothing, TestEditPlacing.testPrevWithNothingMadeBeforeChangesNothing]
      Given a change that would link from a point that is not there
      Then it changes nothing and the page says it was not possible

  Rule: Saving and versions

    Scenario: The save button says whether FS25 runs  [Pester: Get-SavegameRoute, Pester: Test-GameRunning]
      Given changes not saved yet
      Then the save button says how many there are
      And while FS25 runs it says so instead, and saving writes nothing

    Scenario: Looking at a version  [Pester: Resolve-BackupFile]
      Given the versions of a savegame (each saving keeps the one before)
      When the player clicks "ansehen"
      Then that version opens in a tab of its own, only to look at
      And only versions the list has can be opened
