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
- **Out of the pipe's reach to the side while the harvester waits** (`closeIn`, `ChopperEscort`): level with its place,
  but further out than the pipe reaches (12.5 m) or, alongside the harvester, closer than 4 m. The harvester never
  harvests without an unloader within reach, so it waits (it stands, at most 0.3 m/s); the unloader closes in at
  `closeInSpeed` (7 km/h): forwards on one arc it can drive (not tighter than 1.25 x its full lock, turning at most 90
  degrees) to a point 1.5 m inside the reach and at most 4 m ahead of its place; with no room for that arc it first
  backs up straight along the harvester (at most to 10 m behind its place). It starts at most 3 m behind its place
  (further back the usual approach brings it in) and then goes on with what it does (`HarvestTeam` remembers it as
  `closingIn`), so it does not go back and forth. `HarvestTeam` lets it close in only over drivable ground and not
  within 25 m of another team's chopper (whose unloader may pass there); else it swings in forwards at once, or keeps
  the usual approach. Its `lag` counts the miss to the side too. Measured before: on a 300 x 150 m field the
  unloader stood level with its place but 16 m out, the chopper waited for it, and both stood until the end.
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

With 2 harvesters on 4 rings (rings 1 and 3, rings 2 and 4) the first one starts ring 3 while the second is still on
ring 2: ring 3 starts beside the start of ring 2, which the second harvester cut first, so that is allowed (measured,
300 x 150 m: gap 637 m along ring 2 when it entered ring 3). The second one then waits at the end of ring 2 until the
first is `minGap` into ring 3. If the first one stands at the start of ring 3 (it waits for its unloader), the second
one waits as well; that is the rule, not a deadlock of the coordinator.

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

**Car park** (decided by the user: unloaders that are not needed do not stand about anywhere and get in each
other's way) `ParkingLot.new{ origin, along, inward, bays, bayWidth = 4.5, bayLength = 18, angle = 45°, setBack = 2 }`:
bays side by side at 45 degrees to a line, like lorries on a big car park, driven into forwards from the line side and
left forwards on the other side; `claim(id)` gives an unloader its own bay (the one it has, else the first free one),
`release(id)` frees it, `isUsable(isDrivable)` checks centre, corners and side middles of every bay.
`HarvestOperation` has two lots with one bay per unloader: `junctionLot` beside the road at the junction of the road
to the silo (given with the map: `params.junctionLot = { origin, along, inward }`), and `fieldLot` inside the field on
the long side nearest the junction, where the junction lies along that edge but `headlandWidth + lotCornerClearance`
(10 m) away from the corners. Every unloader that is idle or reserved gets a bay from `waitingSpotFor`: the one it has,
else one in the field lot once all of it lies on harvested ground, else one at the junction. It keeps the bay until it
is called (any other role: `freeBay`), so one parked at the junction stays there. The pose returned
`{ x, z, yaw, bay = true }` puts all of tractor and wagon (`unloaderFront` 4 m, `unloaderRear` 12 m) into the bay; a
parked unloader is an obstacle as overlapping circles of `parkedRadius` (2 m) along its length, so the bays beside it
stay free. A called unloader without a way to its chopper yet, and every unloader when there is no lot or no free
bay, uses the waiting spots below (`parking = false`: only those).

**Traffic process** (agreed with the user, 2026-12-05):
1. Priority: chopper > full unloader to the silo > unloader called to a chopper > unloader going to park.
2. Narrow passages are one-way at a time, like a single-lane bridge: the cross lane, cuts between standing crop.
3. Waiting happens only in the own bay, before a narrow passage, or in the queue at the silo. Never on the road,
   in a narrow passage or in the crop.
4. Of two that block each other, the lower priority gives way. It clears the way completely and plans again.
   Since 2026-12-06 one place decides this for everybody (`FieldTraffic`, see "The room on the field"), with the
   unloader at the pipe between full and called: chopper > full > at the pipe > called > going to park.
5. A called unloader comes. If it hangs, that is a bug to fix, never a reason to call another one. The sim reports
   every such standstill.
6. Road: keep right, never against the lane, 15 m ahead and behind on the same lane, no standing on the road.
7. Silo: queue in the order of arrival and wait as long as needed.

**Narrow passages** (`NarrowPassages`, one per field in `HarvestOperation.passages`).
`UnloaderNavigator:narrowStretches(path)` marks the stretches of a field leg where neither side is drivable
`narrowHalfWidth` (4.5 m) out; obstacles are ignored. Such a stretch is one unloader wide. Every path point registers
the 4 m cells within half a cell, together with the direction it is driven there.
- The driver asks `passageAsk` (40 m) before a stretch. If someone comes the other way, it waits `passageWait`
  (20 m) before the stretch, so the one coming out has room to turn.
- Head-on means two stretches share a cell driven in opposite directions. Several may drive the same way.
- A higher priority takes the passage from one that is not in it yet. Nobody takes it from one that is in it.
- One that plans while already inside is granted anyway (`inside`), and keeps the passage when it plans again in it.
- The passage is released behind the stretch, on a new way outside it, or when the driver stands (waiting,
  unloading).

**Taking over at the pipe**: an active unloader switches to the escort only from behind its chopper: at most
`escortMaxAhead` (5 m) ahead of it and facing its way. Before that, on the track of the row before the chopper's turn,
it follows the track to close behind the chopper (`standbyCommand(pose, nil, pipeApproachBacks[1])`). Measured
before: it took over in front of the chopper, and both waited for each other for 31 minutes.

**Waiting spots** `FieldLogistics.waitingSpot{ boundary, preferred, taken, stripWidth = 5, minSpacing = 15 }`
returns `{ x, z, yaw, distance }` or nil: a pose in the middle of the strip (stripWidth / 2 outside the edge), parallel
to the edge, facing along it towards the preferred point, at least `minSpacing` from every taken spot, as close as
possible to the preferred point. Per edge, the offset line minus the open ranges that come closer than stripWidth / 2
to any other edge (capsule) or closer than minSpacing to a taken spot; the nearest point of the free stretches wins.
Works for any simple polygon in either orientation (inner corners keep stripWidth / 2 to both edges; at outer corners
the spot stays beside one edge). Not yet: holes, obstacles in the strip.

**Waiting on the harvested headland** (decided by the user: once the headland has been harvested, the waiting
unloaders stand on it, arranged so that they do not block each other)
`FieldLogistics.headlandWaitingSpot{ boundary, preferred, isCleared, depth, taken, avoid, inset = 6, minSpacing = 20,
length = 16 }` returns `{ x, z, yaw, distance, onHeadland = true }` or nil: a pose `inset` m inside the edge, parallel
to it, only where the headland beside it is harvested over its whole depth along `length` m, out of the headland
corners (depth + length / 2 from every other edge), at least minSpacing from taken spots and outside the avoid circles.
The strip and the outer 4.5 m of the headland stay a free lane for the others. `HarvestOperation:waitingSpotFor`
uses it (depth = headlandWidth, avoid = working choppers with chopperClearance 15 m) and falls back to the strip.

**The room on the field** (`FieldTraffic`, decided by the user 2026-12-06; behaviour: `features/field_traffic.feature`).
One place hands out the room on the field. It replaces the rules by which each unloader decided alone whether to give
way: patience and back-off, standing for oncoming traffic on the chopper's track, making room at a standing chopper,
StuckWatch, and making way beside the chopper. Measured before (v52): eight such rules with two priority orders that
contradicted each other, 355 collisions, 56 % harvested.
- Every frame `HarvestOperation:passTraffic` puts the command of every chopper and unloader through it, whatever
  produced the command: driver, escort, harvester driver.
- Each command sweeps room until the vehicle could stand: stopping distance at 2 m/s² plus 1 m, along its path or
  along the arc of its command. The outline is tractor plus wagon on its own track, or chopper body plus header.
- The room is handed out in one order (`FieldTraffic.RANK`, `HarvestOperation:trafficRank`): chopper > full to the
  silo > at the pipe > called > going to park. A vehicle gets its room up to the first place where it would come
  closer than 1 m to another vehicle's outline, or to the room of a higher one. A higher one also holds 4 s of its
  way ahead. A vehicle drives only as fast as lets it stop in its room. If it cannot move, it waits for the one in
  its way.
- From one that has stood for 1 s, follow who waits for whom. A chopper that stands for want of its unloader at the
  pipe waits for that unloader.
  - At one that moves: it queues.
  - At one that stands and is lower: that one makes way.
  - At one that is not lower: it plans a way round it (`replanAround`).
  - In a circle: the lowest in it makes way.
- Making way: back along its own track, on along its path, or straight over drivable ground, whichever is shortest.
  It moves until it is 2.5 m clear of the other's way (60 m ahead plus its outline), with the other's priority, and
  waits there until the other has passed. Then its driver plans again (`afterMakingWay`). Without a way out it says
  so, and the other one plans round it.
- On the road the RoadDriver keeps the gap on its lane; pairs that are both on the road are left to it.

Waiting unloaders are obstacles (3.5 m; parked ones see the car park) when planning; the navigator keeps them in an
8 m grid, so a point checks only the circles of its cell. An unloader without a way to its chopper waits at a
waiting spot (not on the road); failed plans are tried again after 2, 4, 8, then every 10 s.

A chopper stops for want of an unloader only when no unloader of its own is within reach of its pipe. What that
unloader's driver is doing does not count (measured, v52: the unloader switched to planning for a moment, and the
chopper stood although the unloader was 8.5 m beside it).

**Frame time** (decided by the user: no all-pairs work per frame): FieldLogistics computes nothing for unloaders
that are not ready; it takes the first candidate (straight-line order) that arrives in time, else the 37 % rule, keeps
the choice and makes at most `etaBudget` (2) real estimates per update. The traffic of an unloader comes from a grid
(vehicles within 30 m). The navigator reuses the flood from where the unloader is for several goals, does not plan to
places the flood does not reach and tries at most 3 ways per trip. Measured (LogisticsSim 900 m x 300 m, 4 choppers,
16 unloaders, 600 s, os.clock around HarvestOperation:update): about 0.7 ms per frame on average, most of it path
planning (about 40 ms per plan, on events).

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
