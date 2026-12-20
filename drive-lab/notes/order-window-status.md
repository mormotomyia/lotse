# The order window: where it stands (2026-12-15, branch order-window)

## What works (and how it was checked)
- The decisions, `drive-lab/lua/order`: Kinds (what a rig is by what it can do), Places (field, work, silo), Desk (what both
  windows show, what can be pressed, saving), Troubles (why a rig cannot be driven), texts in English and German in
  modDesc.xml. Tests: `TEST_ONLY=test_order` (48) and `test_features`; bound in orders.feature.
- The two windows in the game's own GUI scripts and profiles, outside the game (`game/check/gui.lua`, `font.lua`: the game's
  own font, `farm.lua`: fields, silos, bunker silos, vehicles, `xml_files.lua`), with a real Jaguar 990 and Fendt 1000 Vario
  + Cargos 750 read from their files: `drive-lab/tests/test_game_windows.lua` (12): the key in a rig and on foot, each
  button by mouse and by its key, choosing the silo (bunker silo or a place that takes the crop), renaming in the game's
  dialog, getting in from the list, saved and loaded with the savegame, a rig put into a running order, ending a running order asked once, no text cut off and
  no row of buttons wider than its window in English and German, no name of the windows that the game's dialogs use.
- `test_game_code.lua` (17) green again: its game has the GUI and a farm. New: every function the mod calls on one of the
  game's managers is one the game's scripts call or have (`game.calls`, `game.defines`).
- Pictures (German, example data, one pixel for one of the game's): `drive-lab/notes/order-window/*.png` (8), made by
  `luajit game/check/pictures.lua <folder>` (.bmp, then turned into .png with PowerShell's System.Drawing). Texts, places,
  sizes, colours come from the game's scripts; the shapes of its textures (the dialog's body, keys, arrows) and the names of
  the keys are guessed.

## Decided by the user on 2026-12-15 (built)
- The window as shown in the pictures is approved ("Ja, passt").
- Ending a running order ("Beenden", Space) is asked once in the game's own yes/no dialog: "Auftrag wirklich beenden?" /
  "Really end the order?" (Space lies next to the keys for pause and putting a rig in). No leaves it at work.
- The harvester of a running order has no button; a line says why: "Eine Erntemaschine kann noch nicht angehalten werden."
- Kept: the order is gone when its last rig is taken out; a chopper without anybody to haul cannot start.
- The key stays Left Alt + L. A running order can be ended with a button. Its silo is fixed while it runs.
- Rigs are put into a running order (Desk: button "Put it in" while it runs; the crews are told with `crews.add(order, id)`;
  refused: the rig stays out and the window says why). Not a harvester (one harvester in the first version). Taken out of a
  running order a rig is not; an unloader is paused instead.
- Bunker silos are in the first version: the silo choice lists bunker silos open for filling and the places that take the
  crop, each with its distance from the field ("Fahrsilo Hof - 420 m", as the crow flies, in tens of metres). The player
  compacts himself; the tipping is the driving part's (branch bunker-silo).
- Later the same day: only bunker silos open at both ends (the unloaders drive through); one closed at one end is not
  wanted at all ("das ist dumm"). Built: the silo choice leaves such a silo out, however near it is.

## Asked for by the user on 2026-12-20 (built)
- On foot he did not see which order there is, nor that it was not started, and could not start it. The list now shows the order
  above the rigs (field and work, who is in it, silo, not started yet / running, what is missing or why somebody stands) and has
  its start and end button (Space). Field, work, silo and rigs are still chosen in the window of a rig.
- A rig of an order not started yet no longer reads "hauls the crop away" as if it worked: "not started yet".
- Pictures: `order-window/3`, `6`, `6b`, `6c`, `6d`; the others there are from 2026-12-15.

## A bunker silo closed at one end (2026-12-15, built)
- The rule is `drive-lab/lua/team/SiloEnds.lua`, a shared module: the same file, byte for byte, with its test
  (`tests/test_silo_ends.lua`) and feature (`features/bunker_silo_ends.feature`), is in the branch bunker-silo, so the
  merge makes it one without a conflict. As Courseplay: a ray along the silo's middle from 2 m inside each end towards the
  other, 2 m above the ground, `length + 2` m; a hit on the silo's own placeable closes the far end.
- The game part casts the rays: a few lines in `game/FS25_Lotse/scripts/Places.lua` (raycastAll, getNodeObject,
  getTerrainHeightAtWorldPos). The branch bunker-silo has the same lines in its `scripts/BunkerSilos.lua`: on merging,
  Places should ask `Lotse.BunkerSilos` instead (a copy, noted in both files).
- Checked outside the game: `game/check/farm.lua` has one bunker silo open at both ends ("Fahrsilo Hof", 400 m) and one
  closed at its back ("Fahrsilo Alt", 380 m, nearer); the engine's raycastAll is rebuilt there (level rays, end walls of
  bunker silos only, synchronous, the callback's true goes on to the next hit as in the game's PushHandTool). Tests:
  `TestGameWindows.testWhatItReadsOfTheGame` (not among the silos; the four rays, one hit the back wall),
  `TestGameWindows.testChoosingTheSilo` (two choices as before). The pictures do not change (they use example silos).
- Assumed, not checked: that raycastAll without a collision mask hits a placeable's walls and calls back before it
  returns (Courseplay relies on both); the engine is not in the zip of the game's scripts.

## Fixed today
- The row of buttons of a paused rig was 70 px wider than the window (with the guessed long names of keys): the window is
  1120 px wide now (was 1020).
- The selected row of the list: its text is nearly black, as the game's profile says; the pictures blended the edges of
  texts as light, which made dark text on the green a faint olive (game/check/picture.lua, not the mod).
- A click in the check holds the button down for a frame: the arrows of the game's options go on only then.

## Open
- Nothing known red. Whole suite 2026-12-15 (before the two additions above): 743 luaunit and 34 Pester tests green.
  After them: test_order, test_features, all 70 `test_game_*` green; `tools/build-lotse.ps1` builds, the mod as built passes
  the 70 `test_game_*` tests, dist/FS25_Lotse.zip (not installed). The whole suite was not run again.
- The game's YesNoDialog is not in the zip of its scripts (only its inputEvent): how Courseplay calls it is assumed
  (Gui.NOT_IN_THE_ZIP); there is no picture of the question.

## The key
Left Alt + L (action LOTSE_OPEN). Not used by the base game, AutoDrive, Courseplay or any of the mods installed, nor in the
user's inputBinding.xml. In a rig it opens the window, on foot the list. In the windows: Enter, Space, Backspace, X, C, Esc.

## The table of calls (Lotse.crews, stand-in: game/FS25_Lotse/scripts/Link.lua, described in drive-lab/lua/order/Desk.lua)
    start(order) -> true | false, why      also after loading a savegame with a running order
    stop(order)
    pause(order, id) -> true | false, why
    replace(order, id)                     pressed or after 30 s, once for each pause
    goOn(order, id, how)                   how: "asBefore", "next"
    add(order, id) -> true | false, why    a rig put into the order while it runs (not a harvester)
    stateOf(order, id) -> "toField", "waits", "works", "toSilo", "unloads", "comesBack" or nil
    reaches(field, silo) -> false: no way; true or nil: not known
    isDone(order) -> is the field done
order has rigs[n].id (Lotse.Rigs.vehicle(id)), roleOf, field, crop, fill, silo.placeable (a bunker silo: its placeable with
spec_bunkerSilo). The desk calls order:update. The driving part sets its own table Lotse.crews in a file that modDesc.xml
names after Link.lua.

## Only assumed about the game
What the zip of its scripts leaves out: Gui.REBUILT and Gui.NOT_IN_THE_ZIP (TextInputDialog, as Courseplay calls it) in
game/check/gui.lua, the header of game/check/farm.lua. Further: FieldState:update, supportedFillTypes of an unloading
station.

## For the user to decide
- Renaming while an order runs only in the list. A harvester sitting in it while an order runs that it is not in: no
  button and no line (it cannot be added while it runs).
