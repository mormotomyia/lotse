# New mod: blueprint

Working name: **FS25_Lotse**. The name can be changed later.

## Goal

In everyday play, one mod replaces AutoDrive and Courseplay for these tasks:

1. **Drive to**: A vehicle drives over the road network to a destination.
2. **Transport**: Pick up or load at A, drive to B and unload there, repeat if wanted.
3. **Unloading** for combine **and** forage harvester. The harvester is driven by Courseplay or by the player.
4. **Coordination between vehicles**:
   - The right unloader is called, and unloaders hand over to the next one.
   - With oncoming traffic, vehicles give way to the right.
   - Vehicles do not block each other.

Constraints:
- **Single player only.** There is no network synchronisation.
- **The AutoDrive road network is reused**, so you do not have to create the routes again. AutoDrive stays installed for this. Courseplay keeps driving the harvester's own field course.
- **License: GPL-3.0-or-later** (decided on 2026-12-04, text in `LICENSE`). Others may use and share the mod.
  - **Courseplay** (GPL-3.0-or-later): We take good parts directly, e.g. field course generation, Hybrid A* and Dubins/Reeds-Shepp. The file's copyright header stays, plus a note on what we changed.
  - **AutoDrive** (MIT, LICENSE in the GitHub repo Stephan-S/FS25_AutoDrive): May also be taken over. The MIT notice "Copyright (c) 2024 Stephan Schlosser" must be kept with code we take over.
  - **Code we take over gets tests** before we change it. First, tests lock in the existing behaviour, then it is rebuilt.
- **Multiplayer:** single player only for now. Whether and how multiplayer works, we will clarify later.
- **Test-driven:** No code without tests (see README).

## Lessons from AutoDrive and Courseplay

What we do differently (details in [findings.md](findings.md)):

| Problem today | Solution in the new mod |
|---|---|
| The vehicle stands still while it calculates the path. | It sets off with a provisional path that is improved continuously. |
| Courseplay: up to 20 ms computing time per vehicle and frame. | One **shared computing budget** for all vehicles, e.g. 3 ms per frame. The most urgent work is computed first. |
| AutoDrive: only one vehicle may compute at a time, in turn, every 3 s. | All vehicles share the budget. There is no queue with fixed pauses. |
| Planning targets the *old* position of the harvester. | We **predict** where the harvester will be. If Courseplay drives it, we read its course; otherwise we extrapolate from direction and speed. |
| No replanning on the way. | Replan continuously while the target moves. |
| AutoDrive drives through the crop in an emergency. | Crop has a high cost but is never simply switched off. If there is no path, the vehicle waits instead of driving through the crop. |
| The trailer is hardly checked. | The whole tractor-trailer combination is checked as an area against crop and obstacles. |
| Courseplay calls an unloader from the other end of the map. | The unloader is chosen by **real arrival time**, i.e. path length plus fill level, not by straight-line distance. |
| There is no handover between unloaders. | The next unloader sets off before the current one is full. |
| Vehicles drive head-on towards each other. | On two-way sections every vehicle drives **offset to the right**. Narrow passages and junctions are reserved. |

## Layered structure

```
Jobs           Drive to | Transport | Unloading (combine, forage harvester)
Coordination   Unloader selection + handover | Traffic (keep right, reservations)
Planning       Road route (A* in the AD network) | Field path (Hybrid A*) | Computing budget
Driving        Follow path (steering, speed, rig)
Foundation     Read AD network | Take over vehicle | Crop map | Measurement
```

- **Read AD network**: Take the waypoints and destinations from the running AutoDrive and put them into a compact structure of our own. If the network changes in the AD editor, it is read again.
- **Road route**: A* in the network. Results are cached, because many vehicles drive the same routes. Occupied sections cost more.
- **Field path**: Hybrid A* modelled on Courseplay, but within the shared budget. The crop is cached per field as a cost grid, instead of querying the game at every step.
- **Driving**: Follow the path with look-ahead steering. The speed depends on curves and on the distance to the vehicle ahead.
- **Harvest coordination**: One coordinator per harvester. It knows the predicted position, the fill level and the arrival time of all unloaders. For the forage harvester it keeps the unloader next to the pipe and controls the distance longitudinally and laterally.

## Order

All three functions will come. **Unloading at the forage harvester and the combine comes first**, because it works worst
today. Until transport is ready, AutoDrive can drive the full load away.

| Milestone | Content | What you can test |
|---|---|---|
| **M0** Skeleton | Mod loads, takes over a vehicle and steers it to a point or along a path | Make one vehicle follow another via the console |
| **M1** Unloading the forage harvester | Escort behaviour (see below), prediction, switching when full | 2 unloaders at a Courseplay or player-driven forage harvester |
| **M2** Unloading the combine | Meeting point, selection by arrival time, handover | 2 unloaders at a Courseplay combine |
| **M3** Field path | Hybrid A* with crop cost, from the field onto the network and back, computing budget | Unloader drives from the field edge to the harvester without driving through the crop |
| **M4** Drive to + transport | Driving in the AD network, loading/unloading, loops A→B→A | Let it drive the load away itself; AutoDrive is no longer needed |
| **M5** Traffic | Keep right, encounters, reservations | Oncoming traffic on narrow roads |
| **M6** Controls | HUD instead of console | - |

### Escort behaviour at the forage harvester (requirement)

As it looks in practice:
- The unloader drives next to the pipe and holds distance and position longitudinally and laterally.
- **If the forage harvester steers towards the unloader's side**, even slightly, the unloader immediately moves further aside.
- **Before the headland** the unloader gives more room.
- **When turning** it falls in behind or diagonally behind the forage harvester, so that the harvester can manoeuvre freely. Afterwards it moves back to the pipe.
- **During the opening cut** (no free side) it drives behind the forage harvester.
- When the unloader is full, the next one takes over without a gap.

### Several harvesters on the headland (FieldCoordinator)

`scripts/harvest/FieldCoordinator.lua` is the operations lead of a field (pure logic, tests: `tests/test_field_coordinator.lua`).
All harvesters drive their headland rings at the same time. The outer harvester's unloader drives behind it in lane k-1,
the inner harvester's unloader beside the inner harvester in the same lane. So the rule is:
**the harvester on ring k stays at least `minGap` (25 m) behind the harvester on ring k-1, measured along the outer course.**
The inner one waits, the outer one never waits. The rule ends when the outer harvester has finished ring k-1 or left its headland.

- Input per update: position and `onHeadland` of every harvester. The coordinator measures the progress itself, by monotonic
  projection onto the headland waypoints of the harvester's own course (the driver's path contains turn manoeuvres).
- Precomputed per ring pair: inner progress -> outer progress of the place next to it, followed monotonically, so there is
  no jump at the start/end of the outer ring. FieldCourse starts every inner round about one land width behind the outer
  start point; the outer harvester passes there only at the end of its round, after the inner team. Such a start (in the
  closing half of the outer round) counts one round earlier, as a negative position, so at time 0 the gap is the land width.
- Output per harvester: `hold`, `maxSpeed = sqrt(2 * deceleration * distance to the allowed point)`, `gap`.
- Contested sides (`blockLeft`, `blockRight`, needs the heading `dirX, dirZ` in the state): a side is blocked for the
  harvester's unloader if another harvester (any team, headland or rows) is on that side within 30 m across and 50 m along
  the heading. Two unloaders beside their harvesters (about 7 m out) stay 15 m apart only if the harvesters are 29 m apart,
  e.g. at a land border where two harvesters pass head-on 13.75 m apart. The unloader then takes the other side if free,
  else drives behind.

Closed loop (12 km/h, startDelay as planned): the rings run together, the inner harvesters finish at most about 1 s late
(300 x 100 m and 600 x 200 m, 3 harvesters). The rule only acts against catching up, e.g. when the outer one loses time.

### One pool of unloaders for several choppers (FieldLogistics)

`scripts/harvest/FieldLogistics.lua` dispatches a pool of unloaders to several choppers on one field and chooses where
idle unloaders wait (pure logic, tests: `tests/test_field_logistics.lua`, behaviour: `features/field_logistics.feature`).

**Dispatcher** `FieldLogistics.new(params)`, `fl:update(choppers, unloaders)`:
- Input per update: `choppers[i] = { id, fillRate (l/s), finished, x, z, dirX, dirZ, speed }`,
  `unloaders[i] = { id, fill (0..1), capacity (l), available, eta, inPosition, prepTime }`. `eta` (s to reach a chopper)
  and `inPosition` may be a value, a table `[chopperId]` or a function `(chopperId)`; a plain `inPosition` refers to the
  chopper the unloader is assigned to. `available` = empty and free (nil: decided by `fill <= emptyFill`); an unloader
  must be empty to be sent, whatever `available` says.
- Output: `choppers[id] = { activeId, nextId, speedFactor, mustWait, secondsToReserve, finished }`,
  `unloaders[id] = { role = "active" | "standby" | "approaching" | "leaving" | "idle", chopperId }`.
- Every chopper keeps its own `UnloaderCoordinator` (call by ETA, standby, handover at 98 %, slowing down, stopping).
  Exclusivity: a coordinator only sees the unloaders its chopper has claimed (active, next) plus the free pool.
  Urgency: choppers without an active unloader first, then by the seconds until the active unloader reaches its
  reserve (yield doubled, as in the coordinator), then input order. Two passes per update: (1) in urgency order,
  every chopper without any unloader takes the fastest one of the pool, so nobody gets a second before everybody has a
  first; (2) in urgency order, every coordinator runs normally (handover, replacement, speed). The more urgent chopper
  thus picks first and the others take the next best.
- A full unloader is `leaving` until it is empty and available again, then it is back in the pool for any chopper.
  A finished (or vanished) chopper releases its unloaders: a partly loaded active one is `leaving`, the rest is idle.
- The chopper waits while its active unloader reports `inPosition == false` (e.g. still on its way at the start).
- `fullFill` (0.999) counts as full: slowing down in proportion to the free room (98 % -> 100 %), the fill approaches
  100 % only exponentially (time constant 0.02 * capacity / rate, 2.4 s at 12000 l and 100 l/s); without the
  threshold the chopper crawls for about 90 s and the full unloader never leaves.

**Waiting spots** `FieldLogistics.waitingSpot{ boundary, preferred, taken, stripWidth = 5, minSpacing = 15 }`
returns `{ x, z, yaw, distance }` or nil: a pose in the middle of the strip (stripWidth / 2 outside the edge), parallel
to the edge, facing along it towards the preferred point, at least `minSpacing` from every taken spot, as close as
possible to the preferred point. Per edge, the offset line minus the open ranges that come closer than stripWidth / 2
to any other edge (capsule) or closer than minSpacing to a taken spot; the nearest point of the free stretches wins.
Works for any simple polygon in either orientation (inner corners keep stripWidth / 2 to both edges; at outer corners
the spot stays beside one edge). Not yet: holes, the harvested headland as a waiting area, obstacles in the strip.

**Next caller** `fl:predictCalls(choppers, unloaders, { eta = 30, prepTime })` (and `fl:nextCaller`) returns per working
chopper `{ chopperId, time, meetTime, x, z }`, soonest first: when its coordinator will call (same rule as the
coordinator; with a replacement already on its way: after the handover, from empty) and where the chopper will be
when the unloader arrives (position + heading * speed * meetTime). Limits: straight line, constant speed and yield, no
turns, lands or waiting. Use its point as `preferred` for the waiting spot.

**Event simulation** (in the test, `FIELD_LOGISTICS_REPORT=1` prints it): 3 choppers at 100 l/s, unloader full after
120 s at the pipe, away for 390 s after leaving full, 60 s from the waiting spot to any chopper, 4 h. Share of chopper
time lost: 6 unloaders 58 %, 9 unloaders 38 %, 15 unloaders 0.4 % (only the first 60 s at the start). One unloader
cycle is about 60 + 118 + 390 = 568 s per 118 s of harvesting, so 3 choppers need at least 14.5 unloaders.

### Roads: network, route choice, road driver

`scripts/road/` is the unloaders' way to the silo and back (pure logic, tests: `tests/test_road_network.lua`,
`tests/test_road_driver.lua`, scenarios in `features/field_logistics.feature`).

- **RoadNetwork** is a directed graph like the AutoDrive network: nodes {x, z}, one directed edge per lane
  (`addNode`, `addEdge`, `addLane(polyline)`). Cost of an edge = driving time = length / speed, with speed =
  min(speed limit, sqrt(lateralAcceleration / curvature)); the curvature comes from the lane's polyline.
  Acceleration and braking are not part of the cost.
- `costsTo(target)` / `costsFrom(source)`: Dijkstra over the whole network, once per target (a node or a set of
  nodes such as the two silo bays) and cached. Changing the network drops the cache.
- **Route choice over the whole road**, not from the nearest road point: `bestEntry(target, fieldCost)` takes the
  node with the smallest fieldCost(node) + road time to the target, over every node of both lanes;
  `bestExit(source, fieldCost)` the node with the smallest road time + fieldCost(node) for the way back. The caller
  supplies fieldCost (seconds across field and strip, nil = unreachable); getting onto the far lane crosses the near
  lane and simply costs a bit more. With the costs cached a choice is one pass over the nodes: about 0.05 ms for
  the 3800 nodes of the simulated roads (LuaJIT).
- `route(from, to)` returns the points along the lanes with `maxSpeed` (curve limit included).
- **RoadDriver** drives a route with pure pursuit (lookahead grows with the speed) and stops at its end (a silo
  bay). Speed: own limit, curve limits of the points ahead and the route end, all braked in time with a fixed
  deceleration, and gap keeping: never closer than `minGap` (15 m) to the nearest vehicle ahead on the same lane
  (same direction within 30 degrees, laterally within the lane). Oncoming vehicles on the other lane are ignored.
  Junctions are not reserved yet (M5): crossing traffic is not seen.
- **Simulated roads** (`tests/sim/Roads.lua`, `SimRoads.ring`): ring road 5 m outside the field (lane centres 6.75 m
  and 10.25 m out), right-hand traffic, rounded corners (radius 9 m / 12.5 m), nodes every 2 m; a two-lane road to
  the silo leaves the bottom side at x = 150 with all turns, 2000 m long, then two drive-through bays side by side
  and a turn-around back onto the other lane.

### Field path (FieldPathPlanner)

`scripts/drive/FieldPathPlanner.lua` plans the unloader's way across the field over ground it may drive on (harvested
ground, the strip beside the field), never through standing crop (pure logic, tests: `tests/test_field_path_planner.lua`).
World query `isDrivable(x, z)`: fruit density / field edge in the game, cut cells + strip in the simulator.

- `FieldPathPlanner.flood(start, isDrivable, { bounds, speed, cellSize, ... })`: one Dijkstra flood per trip over a
  grid (nodes every 2 m, drivability sampled every 1 m, lazily). A node is clear if the 3 m wide vehicle + 0.25 m margin
  fits there in any heading. `flood:costAt(x, z)` = driving time in s at the field speed (default 15 km/h), O(1), nil
  if unreachable; it is the `fieldCost` for `RoadNetwork.bestEntry` / `bestExit`. `flood:pathTo(x, z)` = grid path.
  With `goal` the flood is an A* that stops at the goal (used by plan).
- `FieldPathPlanner.plan(startPose, goalPose, isDrivable, opts)`: a forward path the tractor (turning radius 6 m) can
  drive, in UnloaderTurnPlanner's point format for PathFollower. The shortest Dubins path if it is drivable; otherwise
  the grid path, shortened by line of sight, then a chain of Dubins paths through its corners (heading at a corner:
  the bisector, so the curve bulges away from the obstacle). If the grid's way starts behind the vehicle (no headings
  in the grid, e.g. facing the wrong end of a lane), once more with walls behind the start and ahead of the goal.
  Every point is checked across the vehicle's width + margin. nil + reason if impossible.
- Cost model: time = distance / speed; the grid overestimates the straight line by up to 8 %. No extra cost for curves
  or for driving close to the crop yet.
- Measured (LuaJIT): flood over 620 m x 220 m (34521 nodes) 6-9 ms, interpreter only (-joff, like plain Lua 5.1)
  19-36 ms; plan on the 600 m x 200 m field 3-6 ms. Closed loop (SimVehicle + PathFollower, 15 km/h) out of a 7.5 m
  lane onto the strip and back in: the vehicle's sides never leave drivable ground, at most 0.34 m off the path.
- Limits: forward only (no reversing, no turn in a closed lane); greedy chain (can miss a way that needs a better
  heading at a corner); the vehicle's length and the trailer are not checked; pass the field + strip as bounds (the
  default is start and goal + 30 m). Not yet: time-sliced flood for the shared frame budget, Hybrid A*.

## How we test

- **In the game**: After each milestone you test, and I evaluate the `log.txt`.
- **Without the game**: Escort behaviour, planner, prediction and unloader selection are pure Lua and are written as tests first (LuaJIT, `tools/test.ps1`).
