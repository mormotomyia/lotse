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
