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

## How we test

- **In the game**: After each milestone you test, and I evaluate the `log.txt`.
- **Without the game**: Escort behaviour, planner, prediction and unloader selection are pure Lua and are written as tests first (LuaJIT, `tools/test.ps1`).
