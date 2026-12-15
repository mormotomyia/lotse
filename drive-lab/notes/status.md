# Where the Lotse stands (2026-12-14, late evening)

Current state: branch `plan-in-slices` (worktree `fs25-ai-perf-lanes`). Everything is local, nothing pushed. `main` is still
the state of 2026-12-13 (710fa56). All 697 tests pass, also with the modules as the mod has them.

Works in the lab: one to four choppers, a pool of unloaders, 60 of 60 fields and the 6 big ones without a breach or a
standstill; a full one drives over the real AutoDrive network to a silo and back; planning a little each frame.
Works for the game (checked with its scripts, never run in it): the mod builds (`tools/build-lotse.ps1`), a helper drives one
vehicle along a course, what waits is converted as the game has no coroutines.

The first version in the game, agreed with the user: `features/orders.feature`.

Begun, each on its own branch with a status note in `drive-lab/notes`:
- `headland`: the chopper cuts the headland itself, then goes round
- `order-window`: the window in the rig and the list of rigs; the user wants to see pictures before anything goes in
- `crews-in-game`: the crews drive real vehicles

Then: merge the three, unload at the real silo, a first build the user can look at.
Open: single frames of 7 to 14 ms in Luau, measured on a busy machine (`game/check/luau_times.lua`, again when it is idle);
gap breaches between other rigs at three junctions of the network (lesson 4, see `features/silo_by_road.feature`).

## The begun branches when the computer went off (2026-12-14)
- `headland` (0250ee7): whole fields beginning with nothing cut come through with a Fendt 1050 and a Cargos 750. Red: "no way
  off the field" in round 2 with an Axion 960 or a Fendt 930 (4 of the last 9 runs), 3 gap breaches with Fendt 930 and Cargos 760,
  tests/test_headland.lua not written. Ask the user: nobody can turn round in the first round, so if it holds more than all the
  wagons there, the mod does not start and says so; is that all right?
- `order-window` (3ff04b3): both windows draw in the game's own GUI scripts, pictures in drive-lab/notes/order-window (two of them
  shown to the user, no verdict yet). Red: test_game_code.lua (its setup has no GUI or farm yet). Ask the user: the key
  (Left Alt + L), a button that ends a running order, rigs and silo fixed while it runs.
- `crews-in-game` (0c7217f): drive-lab/lua/work turns a map polygon into the crew's field and drives one chopper with one or two
  unloaders, by road to the silo too, with simulated vehicles. No crew drives real vehicles yet. Red: 2 of 16 in
  test_game_code.lua; the three new game scripts have never run; pause, go on, replace and stop untested; run the full suite first
  (ADNetwork, FieldAccess and Junctions changed). Its table of calls and the one of `order-window` (Lotse.crews, Desk.lua)
  have to be made one. Ask the user: are silos with an unloading trigger enough at first, without bunker silos?

## Noted by the user (2026-12-15), for later
In the bunker-silo viewer the second unloader drives along behind the crew the whole time. The user finds that okay for
now, but asks whether it is always needed: it could stand (e.g. at the field edge) while not needed and set off only in
time for its change. It matters most with big wagons (large volume): then it drives along for a long time for nothing.
To check later: when following pays off and when waiting and setting off in time is better, by wagon volume and field size.
(Earlier decision 2026-12-12: both unloaders stay with the chopper and turn with it, so the change needs no stop.)
