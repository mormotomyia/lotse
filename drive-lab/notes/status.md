# Where the Lotse stands (2026-12-15, night)

Current state: branch `plan-in-slices` (worktree `fs25-ai-perf-lanes`). Everything is local, nothing pushed, nothing installed.
`main` is still the state of 2026-12-13 (710fa56). Merged into it today: `crews-in-game`, `order-window`, `bunker-silo`, and
wired together; then `headland` (897e389, merge 359906a) and wired into the game side.
Suite at c11d68c: 890 luaunit and 34 Pester tests green (luajit drive-lab/tests/run.lua; the test_game_* ones there
skipped without build/gamesource, run by the build). With the modules as converted for the game (game/check/lab_in_game_lua.lua),
the touched ones (field work, field shape, headland, crews, silo trips, silo by road): 100 of 101; red there:
TestFieldWork.testNothingTakesLong with nothing cut, one frame of 439000 steps (limit 400000) when the unloader that stood
off the field comes onto the road (FieldWork:fetch, Trips:comesFrom: Traffic works out its whole way in that frame).
The mod builds (`tools/build-lotse.ps1`, dist/FS25_Lotse.zip, not installed) and the mod as built passes all 84 `test_game_*`
tests with the game's own scripts.
Measured after the merge: the headland sweep (`notes/headland-tools/sweep.lua`) 90 of 90 clean; by road (`road.lua`) 7 of 7
clean (120x200 with three: 2003 s, was red); `tools/sweep_several.lua` 60 of 60 clean (field 51 broke rule A after the merge: fixed, c11d68c).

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

- The headland (merged 2026-12-15, `headland-status.md`): a field with nothing cut; the chopper cuts the headland itself,
  as wide as the rigs need to turn; a full one that cannot turn round leaves over the field's edge onto open ground or,
  by a road, where a track joins it. In the game: `work.FieldShape` takes crop up to the edge (or the player's "no round
  cut") as nothing cut, open ground where nothing stands 20 m beyond the strip (`game-assumptions.md` 6); a part of the
  headland cut is refused. `work.FieldWork` makes the field with `team.Headland`; only the chopper and the one at its
  pipe (by road) drive to their places, the others come by road (one that stands off the field is fetched onto the road);
  the header is down round the corners through the maize; at the end the last full one leaves round the chopper.
  `TestFieldWork.testNothingCutByRoad`. Fixed on the way: Corner.follow took up to 25 ms in one frame (now in the row's
  job), one that comes in waited before the gate only while the chopper drove forwards (the red run by road), field 51 of
  the sweep of several choppers (a full one left 4.7 m before the chopper's header at the end of its bed, since f900b31).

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
- Where the gate is (decided by the user 2026-12-16, built): a field has no gate of its own, the chopper always begins by the
  road; with nothing cut the gate is the place by the road nearest to it (FieldAccess.find q.near), with the headland cut
  the best by road. From another side it drives round over the open ground (work.Around, branch round-to-road); without
  open ground it refuses at once: drive it there. Places along the road side: notes/headland-tools/gates.lua.
- Preparing a field with nothing cut took about 60 s of game time at 1 ms a frame, 54 s of it the junctions of the roads
  near the field (ADNetwork.junctionAreas), not team.Headland (4.8 to 6.6 s). Since branch prepare-fast (2026-12-16): the
  junctions look only at what is near (the same to the last digit) and are worked out while the rigs drive to their
  places; the rounds are kept for the rest of the game. The chopper sets off after 9.6 s (Fendt 1050 + Cargos 750) or
  11.4 s (Axion 960 + Cargos 760), a second order with the same rigs after 5.0 s (`testTheCrewSetsOffSoon`). What is left
  of the first order: the corner in thought for each number of rounds (20000 of the 24000 units of a corner that is got
  round are TurnOrder.solve's, which charges a unit for 200 to 255 steps of Lua's machine, the rest of the preparing one
  for 400 to 630; team.Thinking means about 1000), the way by road (FieldAccess.find 1.6 s). Not changed: the units are
  what keeps the frames short in the game.
- Frames on a field with nothing cut (branch `frames`, 2026-12-16): every frame of the whole field by road (120 x 130,
  `TestFieldWork.testNothingTakesLongTheWholeField`) is within the crew's 2 ms now, in the lab and in the game's Lua: the
  worst 381000 and 383000 steps (limit 400000; were 727500 in the lab, 7 frames over, and 873000 in the game's Lua, 15 over).
  The heaviest were new ways made in the frame they were taken in (home off the field, round the corner after the crew on the
  first round): now worked out in a job beforehand (`RowTeam:readyWay`). The others were jobs that did long stretches
  without handing on (`Traffic` runs, `TurnOrder`, `Corner.room`, the bends of `Rows:bend`, speed profiles and nearest
  points driven in thought). Closest to the limit still: preparing (the network's junctions, the gate) and the order of a
  turn (`TurnOrder`, the pairs it looks at: about 1600 steps a unit in the game's Lua).
- Fixed 2026-12-16 (branch `corner-line`): the chopper came out of every corner through the maize 0.2 m beyond its line (its
  header 0.3 m), at 60 frames a second one square of the lab's maize stood at each of the 12 corners and a full wagon drove
  over one. Two causes in `drive.Driver`: it steered by the heading of the piece of its course between two points, which jumps
  at every point; in a bend hardly wider than its tightest (8.2 m, it turns 8 m) that clipped its steering every other moment,
  it turned too little and drifted out, the more the higher the frame rate (at 20 frames a second it just missed the squares).
  Now by the course's heading where it is (`Course.project`'s heading). And it steered for the curvature 0.5 s ahead, so it
  straightened up early and came out under-turned; the bend's section out of a row now has `lead = 0` (`team.Rows`; not the
  bend in by the gate, whose end further out is measured for steering ahead; backing a trailer still steers by the piece's
  heading, `work.Around`'s ways are measured with it). Now 3 cm inside its
  line at 20, 30, 60 and 144 frames a second, every square cut (`TestFieldWork.testNothingCutAtAnyFrameRate`).

## Where the corner-line fix stopped (2026-12-16)
- Cause found and fixed (commit e1a0c67, branch `corner-line`): the two causes above. Not in by the gate: with `lead = 0`
  there too 5 headland tests drove over a square at the far end of the header (that bend's `Corner.strip` is measured for
  steering ahead), so the gate's bend keeps steering ahead.
- Done: whole suite 914 of 915 green; the red one, `TestFieldWork.testTheCrewSetsOffSoon` (axion960 + cargos760 sets off after
  12.2 s, 12 allowed), is red at 9e65f2b too, before this branch: not caused here, not looked into. The game's Lua
  (`TEST_ONLY=field_work luajit game/check/lab_in_game_lua.lua`): 41 of 42, the same one red; `testNothingTakesLongTheWholeField`
  green there (no frame over 400000 steps).
- Next: the 90-field headland sweep (`notes/headland-tools/sweep.lua 1 1`) was stopped after 14 fields, all CLEAN: run it
  whole. Then decide about `testTheCrewSetsOffSoon` (on plan-in-slices, not this branch).
- The marker of a bunker silo has to lie before one of its ends, outside it; ending the way by road before a marker inside is
  not built.
- Frames: single frames of 7 to 14 ms in Luau were measured on a busy machine (`game/check/luau_times.lua`): to be measured
  again when it is idle (ceiling 5 ms for the whole mod, 3 wanted).
- Rigs that stand elsewhere at the start (also after loading a savegame): on a cut headland, or near the gate. Combines are not driven.
- Then: build, install only after the user's go, restart FS25 (the game keeps mods read at start).

## Still open from before
- The headland's own list (`headland-status.md`, next steps): a side closed by a building or fence (@wanted), several
  choppers on one headland, some of the headland cut already, the challenge and the viewer of a whole field.
- Gap breaches between other rigs at three junctions of the network (lesson 4, `features/silo_by_road.feature`).

## Noted by the user (2026-12-15), for later
In the bunker-silo viewer the second unloader drives along behind the crew the whole time. The user finds that okay for
now, but asks whether it is always needed: it could stand (e.g. at the field edge) while not needed and set off only in
time for its change. It matters most with big wagons (large volume): then it drives along for a long time for nothing.
To check later: when following pays off and when waiting and setting off in time is better, by wagon volume and field size.
(Earlier decision 2026-12-12: both unloaders stay with the chopper and turn with it, so the change needs no stop.)

## Where the last fix stopped (2026-12-15)
Stopped by the user before any code was changed: nothing done, nothing new is red (the suite as at a204c69).
- Still red in the game's Lua (done since, 9d889da): `TestFieldWork.testNothingTakesLong` with nothing cut, 439000 steps in
  one frame (limit 400000). Traced so far: `FieldWork:fetched` -> `Trips:comesFrom` -> `Trips:goesOn` -> `Trips:add` -> `team:newWay(k, { road })`
  -> `Traffic:wayGrew`, which (not growing: off the road) falls back to `Traffic:reroute` -> `place` -> `buildRun` +
  `Junctions.setup` for the whole way in that frame. Next step: in `FieldWork:fetch`'s thinking job, prepare the way there
  too (`Traffic:prepareWay` / `prepareRoad` with yields, as the trips' other ways do) and hand it to `wayGrew` as
  `opts.prepared` / `road.wide`, so the frame that switches only swaps it in.
- Not begun: the chopper starting from anywhere on or by the field (drive to its start of the headland round the outside, over
  open ground or by road); Gherkin scenario + test first.
