# drive-lab: learning to drive first

Decided by the user on 2026-12-08: start anew, with driving only.

The plan is:
1. Drive forwards, backwards with a trailer, and around objects.
2. Follow a course the user draws, precisely.
3. Only then drive next to or behind another vehicle, then routing, then everything else.

Every challenge the user gives must be solved, within that challenge's own limits.

## Parts

| Path | What |
|---|---|
| `lua/sim/Vehicles.lua` | Physics only. The tractor with a one-axle trailer (articulation, jackknifing) and the chopper (rear-wheel steering, header). |
| `lua/drive/Course.lua` | The drawn course. Sections, driven forwards or backwards, meet at cusps. It is resampled, with heading and curvature, and corners can be rounded. |
| `lua/drive/Driver.lua` | Drives a course. Forwards, the reference point follows the course: the tractor's rear axle, or the chopper's front axle. Backwards with a trailer, the trailer's axle follows it, steered by the articulation. |
| `lua/plan/Planner.lua` | Finds a drivable way from a start to a goal around obstacles, in one go (`Planner.plan`) or a small slice of work per frame (`Planner.start`, `job:step`). |
| `lua/order/Order.lua`, `Names.lua` | What the player puts together: an order (a field, the work, the rigs in it and their roles, who is paused), a name for each rig. |
| `lua/team/Beside.lua` | The unloader beside its chopper: its way beside the chopper's course, and how fast each of the two may drive so the pipe stays over the wagon. |
| `lua/team/Pattern.lua` | In which order a chopper cuts a field: a spiral, a bed; the field split into beds. |
| `lua/team/Rows.lua`, `RowTeam.lua`, `TurnOrder.lua` | Row by row over a field with one unloader or more: the ways with the turns, all speeds, who goes first where in a turn, and where an empty one waits for the crew. |
| `lua/team/Headland.lua`, `Corner.lua` | A field with nothing cut (`features/headland.feature`): how many rounds of headland the rigs need to turn, and the chopper's corner through the maize there. |
| `lua/team/Crews.lua`, `Ends.lua`, `Behind.lua` | Several choppers, a bed each: one pool of unloaders, who may go where at the ends of the field, and the unloader behind its chopper at the first cut between two beds. |
| `lua/team/Thinking.lua` | What takes long to work out (a row with its turn, a way back to the crew), a little each frame: one queue for all crews. |
| `lua/team/Changes.lua`, `Round.lua` | Where the next unloader takes over from the full one; the ways off the field to the yard and back, clear of whoever else is on its way. |
| `lua/network/FieldAccess.lua` | Where a field and the road network meet: the gate, the track to the road and in from it. |
| `lua/team/Trips.lua` | The full ones by road to a silo of the network and back, where the empty ones rest (`features/silo_by_road.feature`). |
| `lua/work/FieldWork.lua`, `FieldShape.lua`, `Approach.lua`, `Ahead.lua`, `Unloading.lua` | One chopper and its unloaders on a field of the map, from where they stand to its end, fed each frame as `Lab.runMany` does; pause, go on, replace, stop, one more unloader (`features/crew_in_game.feature`). |
| `lua/work/Crews.lua`, `Silos.lua` | The table of calls the order window has for whoever drives (`Lotse.crews`); where and how the crews unload at the order's silo: the only place that knows the kind of silo. |
| `lua/team/Bunker.lua` | A bunker silo the full ones tip into while they drive: its lanes and places, the ways in and out, one in it at a time (`features/bunker_silo.feature`, `notes/bunker-silo.md`). |
| `lua/world/CropField.lua` | The standing maize (simulation). |
| `notes/headland-tools/` | One run of a field with nothing cut (`yard.lua`, `road.lua`) and the sweep of 90 of them (`sweep.lua`). |
| `tools/sweep_several.lua` | How often several choppers on one field get stuck or break a rule: 60 different fields, and six big ones (`big`); `one <n or name> why` explains a standstill. |
| `tools/make_viewer.lua` | One HTML file with finished runs, to watch without the server. |
| `lua/Lab.lua` | One run of a challenge. It records the run, measures it against the limits, and adds the swept path of the steering held, forwards and backwards. |
| `run.lua` | Command line: `luajit drive-lab/run.lua challenge.json` prints the run as JSON. |
| `tools/serve.ps1` | Local web server (Windows PowerShell, nothing to install). It serves `web/`, runs challenges and saves them. |
| `web/index.html` | Draw a course, drive it, play it back, and see the swept path. |
| `challenges/` | The user's saved challenges. `tests/test_challenges.lua` requires every one of them to pass. |

In the game these files run as they are, in the mod `game/FS25_Lotse` (`features/game_link.feature`, main README). So a
module under `drive`, `network`, `plan`, `team`, `traffic` (and what it requires) uses only what the game's Lua has:
`tests/test_game_loader.lua` fails otherwise.

Conventions:
- yaw = atan2(dirX, dirZ); facing +z, the left is +x; yaw grows turning left.
- A command is `{ curvature (1/m, > 0 left), speed (m/s, < 0 reverse) }`.

## Run

Tests:
```powershell
luajit drive-lab/tests/run.lua
```
Red means broken: the suite asserts no timings, so a busy machine cannot turn it red.
On all cores at once, together with the tests of the repository: `powershell -ExecutionPolicy Bypass -File
tools/test-all.ps1` (README of the repository); `-Only headland` runs only the files whose name matches.

Benchmarks (the time budgets, run on their own; plain `run.lua` does not run them):
```powershell
luajit drive-lab/tests/bench.lua            # or: luajit drive-lab/tests/run.lua --bench
luajit drive-lab/tests/bench.lua roundabout # only the benchmarks whose name or file contains "roundabout"
```
Each benchmark in `tests/bench_*.lua` warms up, measures several runs (`BENCH_RUNS=<n>` overrides how many), and
prints a table of each measured value (its best and median) against its budget. It fails when the best value is over
the budget. Run it on an idle machine for meaningful numbers.
The user's budgets: in the game 5 ms per frame for the whole mod at most (target 3 ms); in the lab level 0 for 50
vehicles <= 0.5 ms, level 1's work <= 0.5 ms, total <= 2 ms.

Web page:
```powershell
powershell -ExecutionPolicy Bypass -File drive-lab/tools/serve.ps1
```
Then open http://localhost:8770/. In the Claude app the preview is called `drive-lab`.
