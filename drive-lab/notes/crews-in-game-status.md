# One chopper and its unloaders in the game: where this stands

Branch `crews-in-game` (from `plan-in-slices` 82cf60e), 2026-12-15. The plan, with a table of what takes the place of each part
of `Lab.runMany`: [crews-in-game.md](crews-in-game.md). **Nothing drives a crew in the game yet, nor in the checked game
environment.** What is finished is the part in the lab that will do it, and the table of calls the order window uses.

## Works, with simulated vehicles (tests green)

| Module | What |
|---|---|
| `work/FieldShape.lua` | A field's polygon on the map -> the crews' field, or why not in plain words; what still stands (looked at some 700 places, spread over frames); how much beyond the edge is free; first row at the corner nearest the chopper. `FieldShape.headland` is the place for the cutting of the headland; until then it says "the headland has to be cut first". |
| `work/FieldWork.lua` | Does what `Lab.runMany` does each frame, for whoever has the vehicles: prepare, drive to their places, work, done. Whole fields, with one or two unloaders, also by the user's network to "Silage-1" and back. **Pause, go on, replace, stop, add** (below). |
| `work/Crews.lua` | The table of calls of the order window (`order.Desk` on branch `order-window`, CREWS): `Lotse.crews`. What only the game can do is handed in (`game.rig`, `field`, `network`, `seenFrom`, `letGo`, `read`, `apply`). |
| `work/Silos.lua` | The only place that knows the kind of silo: `Silos.place(network, silo)` -> the AutoDrive marker nearest the silo (80 m at most) and the kind. Kinds: `trigger` (driven), `bunker` (known, refused: "bunker silos are not driven yet"). |
| `work/Approach.lua`, `Ahead.lua`, `Unloading.lua` | To where it begins; others' vehicles in the corridor ahead; at the silo's trigger. |
| `team/RowTeam.lua` | new: `release(k)` (a replaced one: the crew goes on without it, nobody waits for it in a turn), `comesAgain(k)` (off the field from where it stands, to the silo, back as the next one), `adds(k, ...)`, `joinsWith`. `Rows:addUnit`, `Rows:standsAt`, `Trips:adds` for one more unloader. |

Features: `crew_in_game.feature` (pause, replace, stop, one more, the table of calls, silos), `field_in_game.feature`,
`game_link.feature` (AutoDrive's network read from the running AutoDrive).

### Pause, go on, replace, stop, add (the user's decisions of 2026-12-14 and -15)

- Pause an unloader: it stands, the player may drive it, the others go on (`testAPausedUnloaderStandsTheOthersGoOn`). Let go on as
  before: it drives back to where it was on its way, from where the crop stands now (`testLetGoOnItComesBackToWhereItWas`); more
  than 60 m away it refuses and says so.
- Replace (pressed, or the order's 30 s): only with a silo. At the pipe the next one takes over as from a full one; the paused one
  is then given away, the crew goes on without it, through the turns too (`testReplacedTheNextOneTakesItsPlace`). Let go on
  ("next"): off the field from where it stands, to the silo (unloads what it has), back as the next one in the queue.
  Where the player leaves it standing in somebody's lane, that one stands before it (it is a vehicle like anybody's).
- The chopper cannot be paused ("the chopper cannot be paused yet"): put off on purpose.
- Stop: phase `stopped`, nobody is driven, the header is lifted, the rigs are let go.
- Add (the user, 2026-12-15): before they have set off everything is worked out again with it; at work, by road only, it comes as
  one that was replaced and let go on (to the silo first, empty, then the next one in the queue). It has to stand on the
  headland: from elsewhere it finds no way off the field (`team.Round.off` wants a place along a side).

## Red or not tested

- Suite of 2026-12-15 (at 5324311 + a5b4768): `luajit drive-lab/tests/run.lua` 757 of 758 green, the same with the modules as
  converted for the game (`game/check/lab_in_game_lua.lua`, Pester 34 of 34); the one red, `TestFieldWork.testStopped`, was the
  test itself (a run ends with the work) and is green since 1b242d6, in both. 3 skipped: no luau.exe. `test_game_code.lua` 16 of 16.
- `FieldReader.lua` and `Machines.lua` load in the checked game but have never been called there (fields, density maps,
  `overlapBox`, a chopper's combine, pipe, header, a wagon that fills and unloads are not rebuilt in `game/check` yet).
  `Network.lua` runs there (`test_game_network.lua`).
- Starting makes up to 3 frames of 5.3 ms (wanted: 5): `team.Rows` works out `Planner.limits` in one go. One line after the headland
  branch is merged: `Planner.limits({...}, function(n) Thinking.spend(n) end)` in `Rows.new`.

## Not built

- **The end of an order** as agreed: the chopper folds and stands at the field edge, in nobody's way; every unloader (the empty ones
  too) to the silo, unloads, and stays beside the way in. Today: the chopper stands where its last row ends, full unloaders unload
  at the silo and stand in its trigger, the others stay where their ways end on the field. `wants.fold` does not exist; `Machines`
  has `rest()` only. The rigs are let go (`game.letGo`), `isDone` is true; the message is the order window's.
- **To the field from anywhere** ("toField" by road): every rig has to stand on the field's headland when the order starts (also
  after loading a savegame); from elsewhere the approach fails with a reason.
- Bunker silos (needed in the first version, the user 2026-12-15): how compaction is done is asked; then behind `Silos.place`.
- Leaving the field over its edge at the nearest good point to the road (the user, 2026-12-15): branch `headland`. Here
  `team.Trips.connect` still finds one gate; `work.Crews` and `work.Silos` assume none.
- The game side: `Crew.lua` (the `game` of `work.Crews`: reads the rigs into `rig.state`, `rig.reads`, applies `rig.command`,
  `rig.wants` with `Controls`, `Machines`), `CrewJob.lua`, `CrewTask.lua` (dismissing the helper = pause), `Lotse.crews` in
  `Main.lua`.
- Others' vehicles: no right of way at junctions, seen only once they are in the corridor; the game's road traffic and people
  not at all. Water, ditches, slopes beside the field. Fields enlarged by ploughing. Combines, more than two unloaders.

## The table of calls (order.Desk's CREWS) and what does not match yet

`work.Crews.new(game)` gives `start, stop, pause, replace, goOn, add, stateOf, reaches, isDone` (each `crews.f(...)`, as the
desk calls them) and `update(dt)`, `workOf(order)`. Mismatches left with the order window:

1. `add(order, id)` is new (the user, 2026-12-15): the desk does not call it yet, and `order.Order` there lets rigs in only
   before the start.
2. `goOn` and `replace` give `true` or `false, why` (too far away to find back; no silo, nobody can take over); the desk ignores
   both. Its "replaced" then shows while the crew still keeps the place; let go on it goes on as before, which is right.
3. Nothing tells the desk why a crew stands (`FieldWork.why`, phase `failed`, `rig.trouble`): `stateOf` has no key for it
   (it says "waits"). Proposed: `crews.why(order, id) -> text or nil`.
4. `reaches(field, silo)`: `false` without AutoDrive, without a marker near the silo, or for a bunker silo; `true` only once a
   crew has found its way there; otherwise `nil`. The way from a field is not worked out for the window (it takes seconds).
5. `start` refuses combines ("only forage harvesters are driven so far") and more than two unloaders; why-texts are keys of
   `Desk.TEXTS` where it has them (`noHarvesterChop`, `noUnloader`), words otherwise.
6. The silo: `order.silo` as `order.Places` has it (with `placeable`); the AutoDrive marker nearest to it is taken. A silo
   whose marker is further than 80 m is refused with a reason.
