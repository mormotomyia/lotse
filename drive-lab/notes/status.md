# Where the Lotse stands (2026-12-15, evening)

Current state: branch `plan-in-slices` (worktree `fs25-ai-perf-lanes`). Everything is local, nothing pushed, nothing installed.
`main` is still the state of 2026-12-13 (710fa56). Merged into it today: `crews-in-game`, `order-window`, `bunker-silo`, and
wired together. Not merged: `headland` (still worked on elsewhere).
Suite at 15c02f5: 864 luaunit and 34 Pester tests green (luajit drive-lab/tests/run.lua); the touched ones (driver, field work, crews, bunker silo, order, silo trips, silo by road: 149) also with the modules as converted for the game (game/check/lab_in_game_lua.lua). The mod builds (`tools/build-lotse.ps1`, dist/FS25_Lotse.zip, not installed) and the mod as
built passes all 84 `test_game_*` tests with the game's own scripts.

The first version in the game, agreed with the user: `features/orders.feature`. Status notes of the merged branches (kept for
their details): `crews-in-game-status.md`, `order-window-status.md`, `bunker-silo-status.md`.

## What is in (lab and the checked game environment)
- The order window and the list of rigs (Left Alt + L) in the game's own GUI; ending an order is asked once; rigs can be put into
  a running order (not a harvester); the chopper has no pause button but a line why; an unloader is paused, replaced at once or
  after 30 s, or let go on.
- Behind the window the real crews: `Lotse.crews` is `work.Crews` (the stand-in `Link.lua` is gone). The desk uses what they
  answer: a refused start, put in, pause, go on or replace leaves the rig as it was (paused rigs keep their place) and the window
  says why; `crews.why(order, id)` (the rig's trouble, else its crew's) is shown in that rig's window; when nobody gets to any
  silo that takes the crop (no AutoDrive, no marker near) the window says that. A rig's id is the vehicle's unique id on both
  sides (`Crew.vehicleOf` is `Rigs.vehicle`).
- One chopper with any number of unloaders (`work.FieldWork`): to their places, harvest, by the AutoDrive network to the silo and
  back, pause / go on / replace / add / stop, the end of an order (unloaders park by the silo, the chopper folds at the field edge).
- The silo: `work.Silos` is the one place that knows its kind. An unloading trigger: unload standing at the marker. A bunker silo
  open at both ends (`Lotse.BunkerSilos` finds them, `team.SiloEnds` by the game's rays, the order window offers only those): the
  full ones drive through it on a free lane, tip while they drive (`team.Trips`, `team.Bunker`), out of the other end and back by
  road; at the end of an order they tip and park on the way back. One closed at an end is refused with the reason. In the game
  `Crew.apply` tips and stops through `Lotse.BunkerSilos` as the player's key does. The player compacts himself.
- The end of an order with an unloader that is empty and still on the field (fixed 2026-12-15, `TestCrewsCalls.
  testAnEmptyOneOnTheFieldAtTheEnd`, trigger and bunker silo): it drove in circles there because `Driver:finish` kept where it
  was on its old section, and its way off the field was then looked for from that place on the new one (trapped on a part that
  comes back beside it). Now it drives to the silo and rests there (through a bunker silo, empty: the way back starts beyond it);
  one that has just unloaded rests by the silo too, even when the empty one comes after it. `testAnOrderWithABunkerSilo` starts
  like a normal order again.
- What whoever drives says is in the player's language: `order.Reasons` turns every reason of the crews (lab modules and the game
  part's Crew, CrewJob, Network, FieldReader, Machines, BunkerSilos) into a text of modDesc.xml (English and German), a rig's id
  as its name, a reason inside a reason as its own text; unknown words are shown as they are. `TestReasons` scans the sources
  for a reason without words; `TestGameWindowsFit.testEveryReasonFitsItsPlace` shows each in the chopper's window in both
  languages.
- The crew sees every other vehicle within 150 m by its outline (`Crew.others`): rule A towards them, and a lane of the bunker
  silo is only taken when it is free of the player's compactor.

## Only assumed about the game (the zip of its scripts does not have it, or it never ran)
- Nothing has run in the real game. `FieldReader` and `Machines` never ran on the game's code (fields, density maps, header,
  pipe, wagon are replaced in `test_game_crew.lua`); the crew was driven in the check only up to the first row, not by road.
- Checked against sources on 2026-12-15, see `notes/game-assumptions.md`. Confirmed: `raycastAll` calls back before it
  returns, true goes on; tipping to the ground from a script while driving (AutoDrive does it so); others' outline from
  `vehicle.size`; YesNoDialog (the game's own callers); AutoDrive's network from `FS25_AutoDrive.ADGraphManager`.
  Fixed: the silo rays now carry a collision mask (walls are BUILDING; without a mask it is undocumented), and tipping
  asks `getCanToggleDischargeToGround` and uses `setManualDischargeState`, as the key does.
- Still only assumed: TextInputDialog (as Courseplay calls it; not in any game source readable); the values of
  `DISCHARGE_STATE_*` (only named, so they do not matter); the `getCanDischargeTo*` checks are recorded in the check, not
  run; the tip animation's start (0.5 to 2 s) and the discharge effect's fade (0.5 s) are not in the lab.
- Textures and key names of the GUI guessed.

## Left before a first build the user can try
- Merge `headland`: the chopper cuts the headland itself. Without it the field's headland has to be cut already.
- The marker of a bunker silo has to lie before one of its ends, outside it; ending the way by road before a marker inside is
  not built.
- Frames: single frames of 7 to 14 ms in Luau were measured on a busy machine (`game/check/luau_times.lua`): to be measured
  again when it is idle (ceiling 5 ms for the whole mod, 3 wanted).
- Rigs that stand elsewhere at the start (also after loading a savegame): only from the headland. Combines are not driven.
- Then: build, install only after the user's go, restart FS25 (the game keeps mods read at start).

## Still open from before
- `headland` (0250ee7 when last seen here): red "no way off the field" in round 2 with an Axion 960 or a Fendt 930, gap breaches
  with Fendt 930 and Cargos 760, `tests/test_headland.lua` not written. To ask the user: nobody can turn round in the first round,
  so if it holds more than all the wagons there, the mod does not start and says so; is that all right?
- Gap breaches between other rigs at three junctions of the network (lesson 4, `features/silo_by_road.feature`).

## Noted by the user (2026-12-15), for later
In the bunker-silo viewer the second unloader drives along behind the crew the whole time. The user finds that okay for
now, but asks whether it is always needed: it could stand (e.g. at the field edge) while not needed and set off only in
time for its change. It matters most with big wagons (large volume): then it drives along for a long time for nothing.
To check later: when following pays off and when waiting and setting off in time is better, by wagon volume and field size.
(Earlier decision 2026-12-12: both unloaders stay with the chopper and turn with it, so the change needs no stop.)
