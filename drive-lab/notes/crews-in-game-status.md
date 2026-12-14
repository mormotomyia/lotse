# One chopper and its unloaders in the game: where this stands

Branch `crews-in-game` (from `plan-in-slices` 82cf60e), stopped on 2026-12-14 in the middle of step 2. The plan, with a table of
what takes the place of each part of `Lab.runMany`: [crews-in-game.md](crews-in-game.md). **Nothing drives a crew in the game
yet, nor in the checked game environment.** What is finished is the part in the lab that will do it.

## Works, with simulated vehicles (tests green, also with the modules converted for the game's Lua)

| Module | What |
|---|---|
| `work/FieldShape.lua` | A field's polygon on the map -> the crews' field, or why not in plain words; what still stands (looked at some 700 places, spread over frames); how much beyond the edge is free; first row at the corner nearest the chopper. `FieldShape.headland` is the place for the cutting of the headland; until then it says "the headland has to be cut first". |
| `work/FieldWork.lua` | Does what `Lab.runMany` does each frame, for whoever has the vehicles: prepare, drive to their places, work, done. Whole fields, with one or two unloaders, also by the user's network to "Silage-1" and back: all in the wagons, nobody touched. Reckons with the litres that really come. |
| `work/Approach.lua` | From where a vehicle stands to where it begins: what a driver would try first, then plan.Planner. |
| `work/Ahead.lua` | Vehicles that are not of the crew: kept clear of where they are in the corridor ahead. |
| `work/Unloading.lua` | At the silo: stands where the trigger takes the load (up to 25 m before the marker, or at it), drives on when empty. |
| `network/ADNetwork`, `FieldAccess`, `traffic/Junctions` | Hand on by team.Thinking; `FieldAccess.near`: only the junctions near the ways to the silo (user's whole map without the compiler: 2.4 s in one go before). |
| game: `VehicleReader` | `seenFrom` (the field's frame), `make`; planners now get the real vehicle's numbers (before: those of the lab's "simple" tractor). |

Features: `field_in_game.feature`, `crew_in_game.feature`, two scenarios more in `game_link.feature`.

## Red or not tested

- `test_game_code.lua`: 2 of 16 red, because of the last commit (work in progress): `FieldReader.lua`, `Network.lua`, `Machines.lua`
  are not in `modDesc.xml` yet, and `game/check` does not know the name `FS25_AutoDrive`. The three files have never run.
- `FieldWork:pause`, `goOn`, `replace` are written and have **no tests** yet. Nor has `stop`.
- The whole suite was stopped early when it ran on the last commit but one: nothing red in the first part, the rest not seen.
  Run first: `luajit drive-lab/tests/run.lua` and `luajit game/check/lab_in_game_lua.lua`.
- Starting makes up to 3 frames of 5.3 ms (wanted: 5): `team.Rows` works out `Planner.limits` in one go. One line after the headland
  branch is merged (left alone because of it): `Planner.limits({...}, function(n) Thinking.spend(n) end)` in `Rows.new`.

## Found out about the game (from its scripts, nothing tried in the running game)

- The AI events (`onAIImplementStartLine` ...) hang on `AIFieldWorker`, whose functions are mostly missing in the scripts' zip. So the
  machines are to be moved directly and looked at each frame: `Foldable:setFoldDirection`, `Pipe:setPipeState` (Pipe.lua:758),
  `TurnOnVehicle:setIsTurnedOn` (turns the header on too: Combine.lua:1199), `AttacherJoints:setJointMoveDown`.
- An empty chopper's pipe hits no wagon until it is told what it will blow: `setForcedFillTypeIndex`; the game's own helper does that
  and stands while `getDischargeTargetObject` is nil (AIDriveStrategyCombine.lua:56-80, 125-136).
- The pipe starts and stops by itself when its ray hits a wagon that takes the crop (Pipe.lua:1280, `automaticDischarge`).
- Unloading: `setDischargeState(DISCHARGE_STATE_OBJECT)` once `getCanDischargeToObject` (Dischargeable.lua:1095, 1270). AutoDrive stops as
  soon as that is so near the marker, not at the marker (TrailerModule.lua:634); tippers: tries one side after the other (TrailerUtil.lua,
  findAndSetBestTipPoint). Bunker silos: it tips on the ground while driving through; not planned for the first version.
- AutoDrive's network lies in memory as `network.ADNetwork` has it: `FS25_AutoDrive.ADGraphManager:getWayPoints()`, `:getMapMarkers()`
  (GraphManager.lua:35, 62). That the mod's globals are there under its name: the user's log of 2026-12-14, PerfProbe hooked AutoDrive so.
- `VehicleActionController`, `Combine`, `Pipe`, `Dischargeable`, `Cutter`, `Foldable`, `FillUnit` are whole in the zip and can run in
  `game/check`; `FSDensityMapUtil`, `Field`'s getters and `FruitTypeDesc:getIsCut` are not: to be rebuilt there, so only assumed.
- `sdk/debugger/scriptBinding.xml` beside the zip lists every engine function with its parameters: the check could compare calls with it.

## Not covered

Vehicles of others: no right of way at junctions, seen only once they are in the corridor; the game's road traffic and people are no
vehicles and not seen at all. Water, ditches, slopes beside the field. Fields enlarged by ploughing. Combines with a tank, more than
two unloaders, rigs that stand outside the field (they have to stand on the headland). Bunker silos.

## Next steps, in this order

1. Run both suites (above). Tests for pause, goOn, replace, stop in the lab.
2. `modDesc.xml`, `game/check` (FS25_AutoDrive; fields, density maps, overlapBox; a chopper's combine, pipe, header with the game's
   own functions; a wagon that fills and unloads); tests for `FieldReader`, `Network`, `Machines`.
   `Machines.wagon` gives `reads.open` (a tipper still closing) and takes `wants.looks`: `work.Unloading` knows neither yet.
3. `CrewJob.lua`, `CrewTask.lua` (like CourseJob, CourseTask: the first task in a frame updates the crew, each applies its rig's command with
   `Controls`; dismissing the helper = pause), `Crew.lua` (gets the vehicles ready, then reads them, then `FieldWork`; others' boxes).
   Goal: chopper and one unloader harvest a row in the checked environment.
4. The silo there; then `Work.lua`, the table of calls; README.
5. The cutting of the headland, once branch `headland` is done.

## The table of calls for the order window (agreed with nobody yet, none of it exists)

| Call | Gives |
|---|---|
| `Lotse.work.fields()` | `{ { id, name, ha, owned } ... }` |
| `Lotse.work.fieldAt(x, z)` | a field's id or nil |
| `Lotse.work.silos()` | `{ { id, name, group } ... }`: AutoDrive's markers |
| `Lotse.work.rigOf(vehicle)` | `{ id, kind, machine, capacity }` as order.Order takes it, or nil, why |
| `Lotse.work.start(order, { silo = marker's name, roundsCut = n or nil })` | true, or false, why. order: an order.Order; its `field` is the field's id |
| `Lotse.work.pause(id)`, `goOn(id)`, `replace(id)` | true, or false, why. id: the rig's; `replace`: only for the one at the pipe |
| `Lotse.work.stop()` | everybody stands, the helpers go |
| `Lotse.work.state()` | `{ phase ("preparing", "approach", "work", "done", "failed"), why, left (0..1) }` or nil |
| `Lotse.work.stateOf(id)` | `{ does, fill (0..1), paused, trouble }`; does: see `FieldWork:does` |
