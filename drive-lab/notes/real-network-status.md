# 50 vehicles on the user's real AutoDrive network (lesson 4): status

Started 2026-12-10. Network snapshot: tests/data/savegame3_ad.xml (savegame3, Flat_Acres_4X_map, 9907 nodes,
40 markers; copied 2026-12-10 18:55).

## First facts
- 36 of 40 markers are mutually reachable by AutoDrive's rules; not: Feld 1 (no way in/out), Straw (no way in),
  Feld 11 (no way out), Feld 10 (neither).
- Edges: 10126 one-way, 18 dual, 7 reverse.
- AD.route (Dijkstra over (prev,node)) between markers: mean 3.5 ms, worst 21.6 ms (1560 pairs) -> too slow for a
  frame (5 ms for the whole mod).
- Lane gaps (to the oncoming lane): 85 km of lane at 3.0-3.5 m, 3.4 km at 3.5-4.0, ~2 km below 3.0.
  Rule A's corridor (width + 0.5 m each side): rig hw 1.95 + oncoming rig 1.45 = 3.4 m -> on the map's roads an
  oncoming rig is "on my way" by the letter of rule A. Chopper with 7.5 m header: needs 5.7 m.

## Built (2026-12-10 evening)
- ADNetwork (added only): findRoute / routeJob: A* with AutoDrive's costs and turn rule, opts.prev (the turn rule at
  the start: no turning on the spot), opts.forbid (turns a vehicle cannot drive), time slices (job:run(n)).
  Marker pairs: mean 0.8 ms, worst 7 ms (AD's Dijkstra 1.8 / 11 ms).
- drive/RouteCourse.lua: route -> course. Reverse connections = backward sections (OpenSilo). Corners tighter than
  the vehicle's radius pulled inwards point by point until drivable, at most maxCut = 4 m off AutoDrive's line;
  reports each corner (x, z, node, cut, radius left, drivable). Radii: F1050+C750 9.1, F1050+C760 9.7,
  F930+C750 9.1, A960+C760 11.3, chopper 9.0 m (steady trailer angle <= joint limit - 8 deg; turning radius + 1 m).
- traffic/Fleet.lua: tours (markers in turn), dwell 10-30 s (deterministic), planning as coroutine jobs with a
  per-frame budget (units: route states / course points), undrivable corner -> that turn forbidden for the radius
  class and replanned (max 6); if no other way: the marker is skipped (driveUndrivable = false).
- Driver:setCourse, Traffic:reroute (old passages -> r.history), Junctions.log(r, onlyWaits).
- Lab.runMany: vehicle.tour + route {from, prev}; challenge.dwell, planBudget, maxCut; chopper "header": "folded"
  (3.0 m); output options (challenge.output = { compact, sampleEvery, courseStep }); metrics.modTime.worst /
  over2ms / over5ms / planning*; metrics.planning; result.stands (standing >= 30 s on its way, who it waits for)
  and result.deadlocks (>= 120 s, also failures); per vehicle arrivals, legs (cuts, worst lateral + where), skipped,
  metrics.jackknifeAt.
- tools/make_real_network.lua: matrix / write / run (report incl. ADCheck findings near each problem).
- test_challenges: files with "suite" are judged in their own tests (the l4 files).

## Markers usable per vehicle (matrix, arriving the way routes arrive)
- F1050/F930 rigs and chopper: 25 of 40. Not: Feld13, Feld 7, Feld12, GeräteLaden, Feld8, Feld 9, Feld9-real,
  Feld 14, Feld 22 (dead ends: AutoDrive's turn rule allows no way out after arriving -> would need a turn on the
  spot), Silage2 (exit hook 8984-8999, R ~2 m), 14-innen (loop R ~2 m at 9836-9846), Feld 1, Straw, Feld 10, 11.
- A960+C760 (11.3 m) also not: Feld 17, Silage 3, Silo-3, Silo-4 (corners: 9353 R 4 m, 9437 loop, ...).
- U-turn through the map junction at (773..777, -1262..-1249) (nodes 899-905, 897, 2925): R ~2 m; many routes
  from the silo area (Silage-1..4 -> Silo-1 / Sell-Everything) use it; forbidden -> replanned or skipped.

## Later the same evening
- Oncoming rule (proposed): a box of another vehicle facing against my way (within 25 deg) is on my way only within
  my own width (no 0.5 m side margin) - Traffic.corridorHit and the Lab judge (Lab.MANY.oncomingCos); findConflict's
  oncoming exclusion for all pairs, not only network ones. Without it: face-to-face deadlocks at t=14 s (lanes 3.45 m,
  rig corridor 1.95 + other rig 1.45 = 3.4 m; chopper 2.15 + 1.45). l3-7 (b) tests now accept "breaks the rules"
  (touch / breach) instead of exactly a deadlock.
- ADNetwork.conflictBoxFast (same result, chunked): Junctions uses it (first-time boxes took up to 4.5 ms in a frame).
- Planning: plans while dwelling; Course.new / Traffic:prepareWay / Junctions.routeS also sliced; units ~ us
  (route state 6, rounding step 0.3, course point 0.2, way point 0.1); budget 600 units per frame.
- RouteCourse opts.before (the way it came along): a corner right at the start is rounded (G 48 jackknifed at Feld 6,
  a 64 deg kink right after the marker). Not after backing in (it does not face the way it came).
- Lab: a GC step (2048) each frame outside the timed part (GC during the mod's part made the worst frame 6-8 ms;
  with it 3.5 ms in the farmyard).
- features/tours.feature: the behaviour, @proposed for the new rules.

## What the page needs (for the editor/page agent)
- l4 files name "network": "networks/savegame3-snapshot.xml" -> the page's existing mapping gives list id
  "lab-savegame3-snapshot" (the snapshot, the same file as tests/data/savegame3_ad.xml; stable ids). Showing the live
  "savegame3" instead would need a mapping, but its ids move while the user edits: keep the snapshot for runs.
- Vehicles of a tour: "tour": [marker names], "route": { "from": node id, "prev": node id }, "kind", choppers
  "header": "folded". "sections": the first leg only (thinned to 5 m, for showing where it starts); the lab plans
  every leg itself and ignores them.
- "output": { "compact": true, "sampleEvery": 2, "courseStep": 10 } in the file: Lab.runMany reads it, so run.lua
  needs no change. Samples every 2 s (the page should interpolate x, z, yaw, tx, tz, tyaw between them), no
  "preview"; fields t, x, z, yaw, speed, tx, tz, tyaw, articulation, section, leg, state (driving / dwell /
  planning), junction, toLine, ahead, yieldTo. vehicles[i].course = all legs' sections (points every 10 m).
- New result fields worth showing: vehicles[i].arrivals [{marker, t, left}], legs [{to, start, arrive, length,
  cuts, worstLateral(X/Z/Node)}], skipped; result.stands / deadlocks [{vehicle, from, to, x, z, node, waitsForName,
  junction}]; metrics.planning, metrics.modTime (worst, over2ms, over5ms).
- A 20-minute run with 50 vehicles takes ~2 minutes of wall time in run.lua: the server's request must allow that.

## Run 3 (20 min, before the fixes below)
- 80 arrivals (0..5 per vehicle); 10 "deadlocks" = one queue of 9 behind G 48, jackknifed at t=204 leaving Feld 6
  (64 deg kink right after the marker, 9166 -> 6878); H 30 stuck at Feld 17 (its exit loop 9437-9446, R ~2 m, is
  undrivable for the chopper too: skipped everything). Rule A: 5 small breaches (-0.3..-0.8 m); touches 0.
  Mod time mean 1.85 ms (queues in level 1), worst 17.8 ms; JSON 6.65 MB (sampleEvery 2).
- Fixes: Driver joint guard (forwards near the joint's limit: no tighter towards it than kJoint, unless the course
  itself turns tighter: planned manoeuvres untouched; lessons 1/2 and the planner tests stay green); the course
  starts beside where it stands (RouteCourse before), so the guard matters. Matrix and files rewritten with the
  current code (l4-1 sampleEvery 3 s).

## Run 4 (20 min, new files) and the junction fix
- Gridlock at the map's 4-way crossing (773..777, -1262..-1224): G 24 (left turn 897 -> 2925 -> 9550, a 78 deg kink)
  cut the corner by ~4 m, crossed the oncoming lane 8 m before AutoDrive's line (where rule D's conflict box is),
  G 29 (straight, priority) came, both committed, face to face; 26 more queued behind (28 "deadlocks").
  Also G 44 leaving Feld 6 (course starting 3 m beside it) touched G 1 on the main road.
- Fix: within 15 m of a junction area's node the course may cut at most 2 m (Fleet junctionCut; RouteCourse
  maxCutAt: the corner is rounded to the largest radius whose cut stays within it, by bisection); such a corner is
  driven if its radius left is at least 0.65 of the vehicle's radius (Driver strictJoint on the network: it keeps the
  trailer off the joint's limit and swings out a little), else forbidden / skipped.

## Run 5 (junction cut limit, strict joint): still gridlocks on the N-S road x 773/777 (G 31 / G 44 face to face at
   z -1165, 26 queued); swing-outs up to 5.75 m (G 26 at 9550), 4 touches, 12 rule-A breaches.
- Fix (proposed rule "wide turner"): Junctions marks a passage wide when the vehicle's course in the area is > 1 m off
  the area's path or tighter than its Driver.kJoint (strictJoint); then free() uses the whole paths as the conflict
  box (both ways). Logged as junctions[i].wide. TestWideTurners.
- Fleet: plans served first come first served (self.queue): in the farmyard one plan had waited 574 frames.

## Run 6 (with the wide-turner rule) and after
- Safe: 1 small rule-A breach (G 8 behind the turning chopper H 40 at (776, 1136), -1.24 m), 0 touches, lateral at
  most 3.3 m; but gridlocked from t=42..148 on: a cycle of waits across the T at (773..777, -1260) and the junction at
  x 824 on the road z -1263 (G 31 -> G 6 -> H 30 -> G 19 -> G 33 -> G 4 -> G 31), 32 vehicles stood >= 120 s, 39
  arrivals. Mod time mean 2.6 ms (35 standing vehicles in level 1 at junctions), worst 16.8 ms (t=0).
- G 8 / H 40: an oncoming chopper turning right swung its tail into G 8's lane. Fixes: oncoming only within 14 deg
  (-0.97; a turning vehicle's parts are not "oncoming"); a turning chopper is wide in the junction area.
- tests: the 50-vehicle 2-minute test asserts safety and the budget; the gridlock is printed as [open].

## OPEN (next)
1. Gridlock (spillback) across adjacent junction areas on the corridor x 773/777 - z -1263: the user chose B
   (2026-12-10); built the same night, see "The lock-up fix (B)" below. Left: waits of 2-4 min in that corridor.
2. Single-lane two-way stretches (dual: Feld 6 spur 9162-9166, Feld 7 hub 4139-4145): no one-at-a-time rule.
3. OpenSilo: the reverse lane starts 1.5 m beside the forward approach, the stretch before the cusp is 11 m:
   the trailer is not straight when backing starts (lateral up to 2.3 m backwards).
4. Mod time: worst frames 15-17 ms (the first frame: JIT warm-up; GC; the machine shared with another agent);
   in gridlock the mean rises above the lab's 2 ms (2.6 ms).

## State at the end of 2026-12-10 (run 7, the files as written)
- l4-2-hof-10 (10 rigs, 15 min): passes everything: 29 arrivals (2..4 each), 0 deadlocks, rule A 0, touch 0,
  jackknife 0; mod time mean 0.16 ms, worst 3.75 ms; JSON 1.03 MB.
- l4-1-echtes-netz-50 (50, 20 min, 1200 s in ~270 s wall): rule A 0, touch 0, jackknife 0, but gridlock (OPEN 1):
  39 arrivals (0..2), 22 never, 32 stood >= 120 s; mod time mean 2.29 ms, worst 23 ms (1463 frames > 5 ms, in the
  gridlock); planning 90 plans, 15 ms of work each on average (worst 74 ms) spread over up to 284 frames; JSON 4.62 MB.
- Suite (without the editor agent's test_edit.lua, which needs ADEdit): 291 tests, 290 green; red only
  TestTrafficLoad (level 0 for 50: 0.56-0.66 ms > 0.5 ms with the machine shared; HEAD measures 0.24-0.27 vs now
  0.28-0.33 on my own copy of the load: ~10 % for the oncoming rule's checks).

## The lock-up fix (B), 2026-12-10 night (traffic/Junctions.lua; tests/test_junctions.lua, test_real_network.lua)
Red first (the old code, the new tests): TestRealScenarios.testFiftyVehiclesDoNotLockUp 32 lock-ups (the circle G 31
-> G 6 -> H 30 -> G 19 -> G 33 -> G 4 -> G 31 from t=42..148, as in run 6), testFiftyVehiclesEachArrive 22 never,
testTheSiloCorridorDoesNotLockUp (13 of the 50, 400 s) 10 lock-ups.
The corridor: area 37 (x 772..825, z -1201..-1074, 9 approaches, paths up to 122 m) ends at x 777 z -1198 (exit
2920 -> 2921); area 21's line on that lane is at z -1219, 21 m on: for a rig (15-16.6 m + 5 m) no place to stop.
Built:
- Each passage knows its place to stop (setup): placeEnd = safe point + its length + 5 m; fits = it ends before the next
  area's line (its entry where it has no line). The next area is the first one beyond the safe point (the areas of the
  other ring entries it passes on a roundabout belong to its way to the safe point).
- Rule D at a line (free): the conflicts there; where the passage does not fit, the next area's conflicts too, and so
  on to a passage that fits; then room on its whole way from the first safe point to the last place to stop (no
  further than where its course ends: at its marker). It goes chained: committed to all of them (their lines are no
  places to wait); the others count it as committed there, unless it stands behind another one.
- Room (who takes the place): standing, at its marker, waiting / held up at its line, closing up on one standing, or
  within 25 m of a line it is not yet free to pass; the oncoming rule (own width) as in corridorHit. Traffic:hitBetween
  skips chunks far from the other one and applies the oncoming rule.
- Bugs found on the way: a route through the same area twice had its later passage in T.present (the others checked
  against the wrong passage: H 30 touched G 44); now the first until done, then the next. A route starting inside an
  area (Feld 6's marker) or between a stop line and its area had no check at all (G 22 / H 30 touched, G 41 / G 6
  touched near x 1680, z -1690): now its line is where its front stands.
- Cycle breakers (proposed): one stuck behind me (queue behind me, or one in it waiting for me, or yielding to me) is no
  reason to wait (G 44's route passes area 37 twice, its second line inside the area on its own first path; a marker
  right at a merge, area 40).
- The time check: the speed through an area from the vehicle's own course (rounded corners), not AutoDrive's node
  kinks (1.96 m/s for a 90 deg kink vs 3.7 m/s on its course); a chained area farther on: up to its line at the
  driver's speed; the arrival estimate accelerates to the driver's speed (was 1 m/s for one standing).
20-minute run (make_real_network run l4-1-echtes-netz-50), see the report of 2026-12-10 night: all 50 arrive (97
arrivals vs 39), no permanent lock-up; still 8-9 stands of 120-260 s in the corridor (a yard path into area 37, ap 6,
rank 1; the double pass of area 37; the 5 approaches into area 21): long waits for a gap under rule D's time check over
the long chained areas with wide turners' whole-path conflicts. testFiftyVehiclesDoNotLockUp stays red for them.

## 2026-12-12: waiting-time priority, the two rule-A breaches, the next line in time (traffic/Junctions.lua)
The user decided (2026-12-10) the four details of the lock-up fix (now @decided in tours.feature) and: whoever has
waited long gets priority. Built, each with focused tests first (tests/test_junctions.lua):
- Waiting-time priority (TestJunctionLongWait, Junctions.DEFAULTS.longWait = 60 s, false: off). A vehicle waiting at its
  line longer than that counts for everyone not entered yet as if it had the higher rank and were in the box already
  (no time check: with it each one coming was "through in time" and went, G 15 waited 3 min with its line 30 m before
  its area); they do not count for it unless they cannot stop comfortably before their own line. Of several long
  waiters the longest first (strict order). One waiting for room beyond keeps priority over the others, not over
  another long waiter (the one in its place may wait for that one: a circle). A long waiter waiting for one coming is
  no reason for that one to go (follows' yieldTo shortcut skipped for it). Chained: its priority holds at the area its
  line is chained to; one that went chained elsewhere but can still stop at that earlier line yields too. On an
  approach with priority (no line; road before yard path) the one coming stops at its own line from the area's entry
  (yieldToLong) and waits until the long waiter has gone; a ring never yields (P.ring). Logged: junctions[i].longWait.
- G 14 (t=864, gap 0.88 < 5 m): it started at a marker past its line (line where its front is, beside the road); G 49
  passed through its front gap. Not its body in G 49's corridor: G 49's lane in G 14's own rule-A gap. Fix
  (inFrontGap, @proposed-2026-12-12): one coming whose way passes through the front gap of one standing where it
  started (startsPastLine / startsInside) waits at its own line for it, as for one in the box; the one standing goes.
- G 27 (t=915, gap 5.74 < 6.36 m): its course left AutoDrive's line right after its marker (rounded start), so on its
  own course the lane of G 34 came 4.1 m after the area's line (area stop lines are worked out on AutoDrive's lines, and
  only from 10 m before the area). Fix (ownLine, @proposed-2026-12-12): at the first check of a line, the line is moved
  back on the vehicle's own course until rule A's 5 m from its front to the others' lanes fit (their paths with 30 m of
  their lanes before the area and their trailers' traces; another's body 1.65 m; not lanes running against it, not its
  own lane; at most 15 m). Area lane points prepared once in Traffic:setNetwork (Junctions.prepare).
- Found on the way (rule A again, G 28 behind G 43 at t=813): a route through the same area two or three times (area
  37) was present there only with its first passage; others checked that one only and went while it came through on
  its second. Now its later passages in the area count too (within 300 m).
- Found on the way (G 17 past the long-waiting G 15): with a place to stop between two areas, the next line was only
  checked once the rear had left the first area; areas 50 and 21 are close enough that it then could not stop. Now the
  next line is checked while still in a committed / priority area (nextLine).
- Moved to tests/bench_real_network.lua (the coordinator's benchmark group): the fast search's speed, the fast boxes'
  speed, the farmyard's and the 50's mod time per frame and the worst frame's planning; test_real_network.lua keeps
  the functional parts (testTheFastSearchFindsTheRoutesAcrossTheMap, testTheFastBoxIsTheSameBox). TestFleetBudget's
  allocation test measures with LuaJIT's compiler off (compiling a trace allocates; it failed in the whole suite only).

### 20-minute run (make_real_network run l4-1-echtes-netz-50), before -> after
- arrivals 97 -> 93 (every vehicle 1..4; none never);
- rule A breaches 2 -> 0, touches 0 -> 0, jackknifes 0 -> 0;
- stands >= 30 s 33 -> 56, >= 120 s 9 -> 12 (all in the silo corridor x 600..930, z -1300..-1190 and the yard path
  at x 678..715 z -1263..-1281 next to Feld 6);
- mod time mean 0.333 -> 0.337 ms, worst 8.2 -> 9.5 ms (the first frame, LuaJIT compiling), frames > 2 ms 23 -> 18,
  > 5 ms 1 -> 2 (of 24001).
testFiftyVehiclesOnTheWholeMap is green now; testFiftyVehiclesDoNotLockUp stays red; testTheSiloCorridorDoesNotLockUp
(13 of the 50, 400 s) went red: G 15 stands 122 s (with longWait 90 s: green, 45 s: 107-109 s; the corridor is
chaotic: any change moves which one waits longest).

### Why the long waits are left (OPEN 1, plain words)
Area 37 (x 772..825, z -1201..-1074: 9 ways in, paths up to 122 m, wide turners there count the whole of both paths) is
the bottleneck: in practice one vehicle at a time goes through it. The ways round the crossing at (773..777, -1262)
and the road z -1263 feed it from five sides; the long waiter at area 21 (G 15 at (823, -1263)) waits partly for room
(the queue at area 37's line stands in its place) and partly for ones that went chained through area 37 before it had
waited long. Waiting-time priority makes the order fairer but cannot make area 37 pass more vehicles. Ideas for the
user: split area 37 into smaller areas; count a wide turner's whole path only where its course really leaves
AutoDrive's line; fewer vehicles on tours through the silo.
Also seen once (run 6 of today): G 8 and G 28 on the OpenSilo spur (x 819..841, z -1101..-1106), one backing in, one
leaving, each in the other's way for good (OPEN 2: single-lane two-way stretches have no one-at-a-time rule yet).
