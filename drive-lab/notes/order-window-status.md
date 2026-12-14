# The order window: where it stands (2026-12-14, branch order-window, work in progress)

## What works (and how it was checked)
- The decisions, `drive-lab/lua/order`: Kinds (what a rig is by what it can do), Places (field, work, silo), Desk (what both
  windows show, what can be pressed, saving), Troubles (why a rig cannot be driven), texts in English and German in
  modDesc.xml. Tests: `TEST_ONLY=test_order` (46) and `test_features` are green; bound in orders.feature.
- The two windows load, lay themselves out and draw in the game's own GUI scripts and profiles, outside the game
  (`game/check/gui.lua`, `font.lua`: the game's own font, `farm.lua`: fields, silos, vehicles, `xml_files.lua`). Tried by
  hand only with a real Fendt 1000 + Cargos 750 and a Jaguar 990 from their files: kind, name, field, suggestion are right.
- Pictures (German, example data, one pixel for one of the game's): `drive-lab/notes/order-window/*.png`, made by
  `luajit game/check/pictures.lua <folder>` (.bmp, then turned into .png). Texts, places, sizes, colours come from the game's
  scripts; the shapes of its textures (the dialog's body, keys, arrows) and the names of the keys are guessed.

## Red or unfinished
- `test_game_code.lua` is RED (all 16): its `play()` has no GUI, farm and missionInfo; Office.load needs them. So
  `tools/build-lotse.ps1` fails too. Not a fault of the driving part.
- `test_game_luau.lua` and the whole suite have not been run since the game part was added.
- No test yet of the game part: Rigs, Places, Savegame, Office, OrderWindow, RigList, Link, and of the new check files.
- A paused rig: the row of buttons is some 60 pixels wider than the window (with the guessed long names of keys).
- The list: the text of the selected row is olive on green instead of nearly black, reason not looked for yet (alpha or
  the state of the row); the button "Einsteigen" in it is dark because the player sits in that rig.

## Next steps, in this order
1. `test_game_code.lua`: `Gui.install` and `Farm.install` in `play()`, green again.
2. `drive-lab/tests/test_game_windows.lua` (the headers of the scripts name it already): the key on foot and in a rig, each
   button by mouse and by key, choosing the silo, renaming, getting in, saved and loaded, kinds of real vehicles from their
   files, no text wider than its place and no row of buttons wider than the window, in both languages.
3. A test that no method or id of the windows has a name the game's GUI uses (`selected` did: an error in the game).
4. A test that every function called on a manager of the game exists in its scripts.
5. Width of the buttons, colour of the selected row, distance behind the silo's name ("Fahrsilo Hof - 420 m").
6. Luau check, README (the mod part), bind the game tests in orders.feature, whole suite.

## The key
Left Alt + L (action LOTSE_OPEN). Not used by the base game, AutoDrive, Courseplay or any of the mods installed, nor in the
user's inputBinding.xml. In a rig it opens the window, on foot the list. In the windows: Enter, Space, Backspace, X, C, Esc.

## The table of calls (Lotse.crews, stand-in: game/FS25_Lotse/scripts/Link.lua, described in drive-lab/lua/order/Desk.lua)
    start(order) -> true | false, why      also after loading a savegame with a running order
    stop(order)
    pause(order, id) -> true | false, why
    replace(order, id)                     pressed or after 30 s, once for each pause
    goOn(order, id, how)                   how: "asBefore", "next"
    stateOf(order, id) -> "toField", "waits", "works", "toSilo", "unloads", "comesBack" or nil
    reaches(field, silo) -> false: no way; true or nil: not known
    isDone(order) -> is the field done
order has rigs[n].id (Lotse.Rigs.vehicle(id)), roleOf, field, crop, fill, silo.placeable. The desk calls order:update.
The driving part sets its own table Lotse.crews in a file that modDesc.xml names after Link.lua.

## Only assumed about the game
What the zip of its scripts leaves out: Gui.REBUILT in game/check/gui.lua, the header of game/check/farm.lua. Further:
FieldState:update, supportedFillTypes of an unloading station, TextInputDialog.show (as Courseplay calls it).

## For the user to decide
- A running order can be ended with a button (added: there was no way out otherwise).
- Rigs are neither added to a running order nor taken out, and its silo is fixed.
- A chopper without anybody to haul away cannot start; nor an order for a field with nothing ripe.
- The last rig taken out: the order is gone. Renaming while an order runs only in the list.
