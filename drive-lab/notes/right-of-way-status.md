# Right of way on the road network (lesson 3): status 2026-12-08 night

## Done

- Read and analysed the specs (`features/right_of_way.feature`, `following.feature`, `roundabout.feature`) and the
  code they touch: `lua/network/ADNetwork.lua`, `ADRoundabout.lua`, `lua/traffic/Traffic.lua`, `Grid.lua`,
  `lua/Lab.lua`, `lua/drive/Driver.lua`, `tools/make_following.lua`, `tools/make_roundabout.lua`, `network.lua`.
- Baseline: the full suite is green, **176 tests, 37.7 s** (nothing in it was changed tonight).
- New file `lua/network/ADBuild.lua`: builds small AutoDrive networks the way the maps have them:
  - `ADBuild.crossing({ arms })` gives a 4-way crossing, or a T-junction with `arms = { "S", "W", "E" }`. Two-way
    roads are pairs of one-way lanes 4 m apart. Each inbound lane splits 12 m from the centre into right / straight /
    left. The branches merge into the outbound lanes. Lanes that only cross share no node. Markers "Süd", "West",
    "Nord", "Ost" sit at the outbound ends, "von Süd" etc. at the inbound starts. Flag 2 by default.
  - `ADBuild.yard()` is a one-way flag-2 road plus a recorded flag-0 yard path that merges into it.
  - Checked by hand, not yet by tests:
    - 4-way: 188 nodes, 4 merges, 4 splits. Today's `AD.stopLines` puts **12** stop lines there, all inside the
      crossing.
    - T-junction: 124 nodes, 3 merges, 3 splits, 6 stop lines.
    - Yard: 1 merge.
  - No test uses it yet, so it changes nothing in the suite.

## In progress: nothing half-edited

No existing file was changed.

## Next, in order (the design is worked out, see below)

1. **Network side**, in `ADNetwork.lua`, test first in `tests/test_network.lua`:
   - `ADNetwork.rings(g)`: one-way cycles that are the shortest cycle through a merge, turn the same way all round,
     have no turn above 45 deg at a node, and a mean radius of at most 60 m.
   - `ADNetwork.crossings(g)`: pairs of segments that intersect without a shared node, found through the segment
     grid.
   - `ADNetwork.junctionAreas(g, { mode = "area" | "merge" })`:
     - Merges, splits and crossings are clustered by union-find when they are connected along lanes within 30 m.
     - The BFS never walks along ring edges, so ring splits are no elements and each ring entry merge is its own area.
     - Area lanes are the segments within 30 m of an element.
     - Each area has `approaches`: the lane from outside up to its first element, with its rank (ring 3, flag 2 → 2,
       else 1), its direction and whether it has priority (no stop line).
     - Each area also has `exits`, `bounds` and a `polygon`.
   - `ADNetwork.areaStopLines(g, opts)`:
     - Measured back from the approach's first element along its chain.
     - The footprint (front, tractor, trailer swing) must be clear of all area lanes. Excluded: its own chain, the
       lanes that branch off its own lane up to the next merge, and lanes running the opposite way (oncoming lanes).
     - The front must also be 5 m along its way before the first point that others' corridors reach (rule A at a
       standstill).
     - No stop line on a lane that has priority over every other lane of its area (the ring; a road over a yard path).
   - `network.lua`: add `junctionAreas = [{ id, kind, nodes, bounds, polygon }]` and the area stop lines, and keep the
     existing fields.
   - Tests:
     - T-junction and 4-way fixtures from `ADBuild`: every stop line lies before its approach's first split or
       crossing, and a vehicle waiting there is clear of all other lanes.
     - The roundabout: 4 areas, and no stop line on the ring.
     - The user's network: count and positions of the stop lines, old vs new. It must still load in under 1 s.
2. **Traffic side**, in a new `lua/traffic/Junctions.lua`, called from `Traffic:check`:
   - Setup when a vehicle is added:
     - Each network vehicle gets its route nodes from `AD.route(route.from, route.to)`. Markers or node ids are
       resolved by `Lab.runMany` from `challenge.network`, relative to drive-lab.
     - Each route node gets its s, found by projecting it onto the run.
     - The vehicle is registered in every area its route passes, and deregistered when its rear has cleared.
   - Rule D at its stop line, checked every frame within 2 × rule A's gap + 10 m of the line:
     - Each pair's conflict box is worked out once and cached. It is the geometric box of the two area paths (points
       within the two half widths + 1 m; oncoming directions ignored). The box is "shared" when both ways go on
       together.
     - Priority:
       1. rank;
       2. right before left;
       3. for opposite approaches, a left-turner yields to oncoming traffic (StVO §9, my addition: confirm);
       4. else first come.
     - Who counts:
       - a vehicle already committed (past its line, or with no line) always counts, whatever its priority;
       - a vehicle waiting at its own line never counts (the held-up rule);
       - one still approaching counts only if it has priority.
     - Since the checks run in vehicle order within a frame, a circle of right-before-left breaks: the first one goes
       and the others see it committed.
     - The time check:
       - Me: I accelerate from my speed to the driver's speed.
       - The other: it accelerates to its driver's speed.
       - It fails if, at any moment before I am through, the other's front plus rule A's gap plus 1 m comes past my
         obstacle position on its way.
       - My obstacle position is the conflict start. In the shared case, once my rear is past the conflict start, it
         is my rear.
       - I am through when my rear is past the conflict end. In the shared case it is enough that my rear is past
         the start and I am as fast as the other one.
     - Room at the safe point:
       - The safe point is beyond the area's exit on my route. If the route goes on on ring lanes, it is beyond the
         ring exit.
       - No standing vehicle may be within my length + 5 m there.
     - Commit: once the vehicle can no longer stop comfortably before its line.
     - While waiting, the limit is the stop line + 5 m, so the front stops at the line. `yieldTo` is the reason.
   - Network pairs skip the old first-come merge logic (`findConflict`) when the conflict point lies in an area both
     routes share. The old merge logic stays for everything else, unchanged for lessons 1–2.
   - `Lab.runMany` also returns, per vehicle, its junction log: node, stop line position, wait from/to, went at, merge
     at. The tests measure the Then-lines with it.
3. **Scenarios**, written by `tools/make_network_scenarios.lua`. The courses are Hermite anchors through the route's
   nodes, sampled as the page samples them.
   - l3-1:
     - The front vehicle of each arm goes straight on, the rear one turns left. Each arm's outbound lane then gets
       two vehicles: the straight one arrives first and ends at the marker; the left-turner arrives later and ends at
       an earlier node, about 100 m out.
   - l3-2 … l3-6 as briefed. l3-6 uses the `ADBuild` 4-way crossing (`networks/kreuzung.xml`). The yard path goes in
     `networks/hofweg.xml`.
   - l3-7-kreuzung-1..4: the placement comparison, with each placement run as (a) and as (b).
4. **The comparison** (a) before the area vs (b) inside, before the merge nodes. Four scenarios with real rigs:
   1. opposing left-turners;
   2. the same plus straight traffic from both other directions;
   3. traffic from all four directions, each with left, straight and right;
   4. a queue of left-turners with opposing straight traffic.

   Measures: deadlock, rule A breaches, touching, total time, longest wait. These become tests, and the decision
   follows the numbers.
5. Timings: the per-frame mod time in l3-1, and the 50-vehicle load tests.

## Results so far

- No comparison numbers yet; nothing has been simulated.
- One geometric fact found by hand, for the 4-way fixture (S = 12 m, lanes 4 m apart): two opposing left turns
  (arcs of 14 m radius) pass each other with 5.9 m between their middle lines, and two rigs' corridors need 4.9 m.
  So with the user's idea (b), opposing left-turners can physically turn past each other. But each one waits on its
  arc, right in the lane of the straight traffic from its left and right. The simulation still has to show whether
  that deadlocks.

## Open questions for the user

1. **Opposite approaches** have no right/left relation. Proposal: left-turners yield to oncoming traffic (StVO §9);
   if both turn left, the first to come goes. OK?
2. **The scenario page** drops unknown top-level fields. For the l3-7 comparison files, the page must pass a
   top-level `"junctionMode": "area" | "merge"` through (the coordinator's file).
3. **Junction areas at a roundabout**: proposal is one area per ring entry (the ring's splits are no elements), with
   the safe point extended to beyond the ring exit. OK?

## Files changed

- New: `drive-lab/lua/network/ADBuild.lua`, `drive-lab/notes/right-of-way-status.md`.
- No existing file was changed. No commit.
