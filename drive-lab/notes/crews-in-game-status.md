# One chopper and its unloaders in the game: where this stands

Branch `crews-in-game` (from `plan-in-slices` 82cf60e), 2026-12-15. The plan, with a table of what takes the place of each part
of `Lab.runMany`: [crews-in-game.md](crews-in-game.md). Nothing has run in the real game. In the checked game environment
(`game/check`, the game's own scripts) an order's crew of real vehicles (Claas Jaguar 990, Fendt 1050 + Cargos 750) is driven by
the game's helpers to their places and the chopper harvests (`test_game_crew.lua`); header, pipe, wagon and the field are put in
place there, as the zip has no scripts for them that run.

## Works, with simulated vehicles (tests green)

| Module | What |
|---|---|
| `work/FieldShape.lua` | A field's polygon on the map -> the crews' field, or why not; what still stands; how much beyond the edge is free; first row at the corner nearest the chopper. |
| `work/FieldWork.lua` | `Lab.runMany`'s work each frame for whoever has the vehicles: prepare, drive to their places, work, the end. Any number of unloaders, by the user's network to "Silage-1" and back. Pause, go on, replace, stop, add (below). |
| `work/Crews.lua` | The table of calls of the order window (`order.Desk` on branch `order-window`): `Lotse.crews`. What only the game can do is handed in (`game.rig`, `field`, `network`, `seenFrom`, `hire`, `pauses`, `letGo`, `read`, `apply`). |
| `work/Silos.lua` | The only place that knows the kind of silo: `Silos.place(network, silo)`. Bunker silos are known and refused (they come from branch `bunker-silo`). |
| `team/RowTeam.lua`, `Rows.lua`, `Trips.lua` | new: `release`, `comesAgain`, `adds`, `waitsWhereItStands` (spares), `Trips:legFrom`, `comesFrom` (one fetched from off the field), `parks` (the end). |
| game: `Crew.lua`, `CrewJob.lua`, `CrewTask.lua` | The `game` of `work.Crews`; a helper of the game (`LOTSE_CREW`) for each rig applies `rig.command` every frame; `Main:update` lets the crews decide. A helper the player sends away pauses its rig. |

### What the crew does (the user's decisions of 2026-12-14 and -15)

- **Pause** an unloader: it stands, the helper goes, the player may drive it; the others go on. **Go on** as before: back to
  where it was (60 m at most). **Replace** (pressed or after 30 s, with a silo only): the next one takes its place, the crew goes on
  without it, through the turns too; let go on it leaves the field from where it stands, to the silo, and is the next one in the
  queue. The chopper cannot be paused (put off). **Stop**: nobody is driven, every helper goes.
- **Any number of unloaders**: the first two drive to their places; by road the others leave the field at once, by the silo, and
  wait on the way back until needed (`team.Trips`); without a road they wait where they stand and are called from there.
- **Add** (`crews.add(order, id)`): before they set off everything is worked out again; at work one on the headland comes like
  one that came back empty (by the silo); one off the field beside the roads between field and silo (150 m at most) drives onto
  the road, by road to the field, next in the queue; further off it says so.
- **The end**: every unloader leaves the field, unloads at the silo and drives on to a place to rest nearest the silo (the first
  one furthest; more than there are places: behind the others on the way out of the silo); one empty on its way back stays where
  it rests. Then the chopper folds (`wants.fold`) and drives to the edge of the field, along the nearest side, not before the gate.
  The work is done, the rigs are let go; the message is the order window's.
- **No stutter**: no frame of a crew's start takes more than 2 ms in the lab measure (the user: 5 ms for the whole mod at most,
  3 wanted). The crew works things out 1 ms a frame; on the user's network all are at work after ~160 s of play (130 before).

## Red, or not tested

- Suite of 2026-12-15 at aa8c79f: `luajit drive-lab/tests/run.lua` 767 of 767 green; the same with the modules as converted for
  the game (`game/check/lab_in_game_lua.lua`). 3 skipped: no luau.exe.
- `FieldReader` and `Machines` have never run on the game's code (fields, density maps, `overlapBox`, header, pipe, wagon are not
  in the zip's running scripts); in `test_game_crew.lua` they are replaced. `Machines` does not know `wants.fold` yet (it has
  `rest()`).
- In the check the crew was driven up to the harvest of the first row, not over a whole field, nor by road.
- Between 6966de2 and d7db1f9 the mod did not build (a loop variable assigned in the loop).

## Not built

- "Beside the way in" at the silo is taken as the places to rest nearest the silo on the way back (recorded tracks, clear of
  junctions); what the user means exactly is to be shown to him.
- The way onto the road for one fetched from off the field is a driver's way over ground nobody has looked at (no obstacles).
- Rigs that stand elsewhere at the start (also after loading a savegame): only the headland (to the field by road: for `add` only).
- Bunker silos (branch `bunker-silo`), leaving the field over its edge where the road is nearest (branch `headland`): `Trips` still
  has one gate.
- Others' vehicles: no right of way at junctions; the game's road traffic and people are not seen. Combines are refused.

## The table of calls (order.Desk's CREWS) and what does not match yet (for the merge with `order-window`)

`work.Crews.new(game)` gives `start, stop, pause, replace, goOn, add, stateOf, reaches, isDone` and `update(dt)`, `workOf(order)`.

1. `add(order, id)` is new (the user, 2026-12-15): the desk does not call it yet; `order.Order` there lets rigs in only before the
   start.
2. `goOn` and `replace` give `true` or `false, why`; the desk ignores both.
3. Nothing tells the desk why a crew stands (`FieldWork.why`, phase `failed`, `rig.trouble`). Proposed: `crews.why(order, id)`.
4. `reaches(field, silo)`: `false` without AutoDrive, without a marker within 80 m of the silo, or for a bunker silo; `true` once a
   crew has found its way there; otherwise `nil`.
5. `start` refuses combines; why-texts are keys of `Desk.TEXTS` where it has them (`noHarvesterChop`, `noUnloader`).
6. A rig's id is the vehicle's unique id (`Crew.vehicleOf`); `order.fill` is a fill type's name.
