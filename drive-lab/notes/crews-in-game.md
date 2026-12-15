# One chopper and its unloaders in the game: the plan of the first version

Branch `crews-in-game`, 2026-12-14. Line numbers: the game's scripts (`build/gamesource/dataS/scripts`, build of
2026-12-08), AutoDrive 3.0.1.4, Courseplay 8.1.0.3. Nothing here was tried in the running game.

## What Lab.runMany does, and what does it in the game

The feeding itself is the same in both, so it becomes a module of the lab, `work.FieldWork`, tested there with the simulated
vehicles and run by the mod. What is left to the game side is reading, handing on and moving.

| Lab.runMany | in the game | proof |
|---|---|---|
| `challenge.field`: a rectangle in its own frame | `work.FieldShape` from the field's polygon (`g_fieldManager:getFields()`, `field:getDensityMapPolygon():getVerticesList()`) | Field.lua:34,87; AbstractFieldMission.lua:372; Courseplay CpFieldUtil.lua:162 |
| the whole field stands | looked at at some places only: `FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)` gives fruit and growth, `FruitTypeDesc:getIsCut` | FSDensityMapUtil.lua:4547; AutoDrive CombineUtil.lua:306 |
| `headland`, `strip` (may be driven on) | the headland: how far in the crop begins; the strip: `overlapBox` along the edge | AISystem.lua:1295, PlaceablePlacement.lua:398 |
| `litresPerSquareMetre` | `FruitTypeDesc.literPerSqm` and the header's converter to chaff to begin with, then what really came into the wagons | FruitTypeDesc.lua:494; Cutter.lua |
| `Lab.network(file)` | AutoDrive's own data: `ADGraphManager:getWayPoints()`, `:getMapMarkers()` | AutoDrive GraphManager.lua:35,62 |
| `makeVehicle`, `rec.v` | `VehicleReader.model`, in the field's frame | (there already) |
| the vehicles begin at the beginning of their ways | they stand somewhere on the headland: each drives to its place first, one after the other (`plan.Planner`) | |
| `RowTeam.prepare`, `Lab.byRoad`, `AD.junctionAreas`: before the run, as long as it takes | as one job of `team.Thinking`, a little each frame | |
| each step: `traffic:update`, `team:update`, `driver:update` with the smaller cap | the same calls in the same order, once a frame, from the first of the crew's helper tasks the game updates | AISystem.lua:460 |
| `rec.v:step(command)` | `Controls.apply` in each vehicle's own helper task | (there already) |
| `rec.pipe`: fills the wagon, unloads it in the yard after `unload` s | the game does it; read: `getFillUnitFillLevel`, `getFillUnitCapacity` | FillUnit.lua:846,884 |
| the header cuts whenever the chopper is in its row | `raiseAIEvent("onAIFieldWorkerPrepareForWork", "onAIImplementPrepareForWork")` unfolds and turns on, `aiImplementStartLine` / `aiImplementEndLine` and `raiseStateChange(AI_START_LINE / AI_END_LINE)` lower and lift | Foldable.lua:2272, TurnOnVehicle.lua:949, Attachable.lua:1722,2518, AIDriveStrategyFieldCourse.lua:183,351 |
| the pipe reaches the wagon if it is near enough | the game aims it (`setPipeState(2)`, `updateNearestObjectInTriggers`); it reaches it if `getDischargeTargetObject` is one. Empty, the chopper has to be told what it will blow: `setForcedFillTypeIndex` | Pipe.lua:1104; AIDriveStrategyCombine.lua:56-80,125-136 |
| `unload` s in the yard | `setDischargeState(DISCHARGE_STATE_OBJECT)` once `getCanDischargeToObject`; done when the fill unit is empty | Dischargeable.lua:1095,1270; AutoDrive TrailerModule.lua:634,680, UnloadAtDestinationTask.lua |
| only the challenge's vehicles exist | all others are looked for on the ways ahead: `g_currentMission.vehicleSystem.vehicles` | PowerConsumer.lua:479 |
| the judge, samples, metrics | not needed | |

## The order of work

1. `work.FieldShape`, `work.FieldWork` in the lab: a chopper and its unloaders from where they stand, without a network.
2. The game side of it: field, machines, the helper task that takes its commands from the crew; one chopper and one
   unloader harvest a row in the checked environment.
3. The network and the silo.
4. Pause, go on, replace, other vehicles.

Headland: for now it has to be cut already. `work.FieldShape` measures how wide the cut strip is (or is told `roundsCut`) and
says so if it is too narrow for the rigs. Where the branch `headland` comes in: `FieldWork` asks `FieldShape.headland(...)`
and stops there with that reason; cutting it first is one more phase before "approach".
