# Right of way on the road network (lesson 3): status 2026-12-10

## STEP 1 – the comparison (done, numbers below)
4-way crossing of networks/kreuzung.xml (ADBuild.crossing: lanes 4 m apart, splits 12 m from the centre), real rigs
(Fendt 1050 + Cargos 750/760, Axion 960 + Cargos 760), 5 m/s, rule D + priority in both. A deadlock = nobody moves
for 60 s (Lab.runMany opts.stuckTime).

| scenario | (a) stop lines before the area | (b) today's, inside (before merges) |
|---|---|---|
| 1 two opposing left-turners | ok, 46.2 s, wait 0 | ok, 46.2 s, wait 0 |
| 2 + straight from W and E (2 each) | ok, 51.3 s, A 0, touch 0, longest wait 10.6 s | DEADLOCK 2/6 arrive, A 2x, wait 85 s |
| 3 all 4 directions, 12 rigs mixed | ok, 108.1 s, A 0, touch 0, longest wait 44.8 s (N2, left from the north) | all arrive 73.0 s, but A 5x (worst -10.3 m), W3 touches N3 at t=38.2 |
| 4 3 left-turners vs 3 oncoming straight | ok, 70.3 s, A 0, touch 0, longest wait 18.6 s | DEADLOCK 0/6, L1 touches G1 at t=12.9 |

Why (b) fails: in (b) a left-turner's stop line is on its arc before the merge, i.e. AFTER it has crossed the lanes
of the cross traffic and the oncoming lane; those crossings have no stop line at all and fall to lesson 2's
first-come merge rule. Waiting there it stands across the W-E lanes (2-b: A at (0,5) blocks C2, C2 blocks A).
Mixed variant: checked by probe: on this crossing there is no spot on the left arc where a waiting rig is clear of the
other approaches' paths (nearest crossing lane 0.03 - 2.3 m everywhere, it needs 3.5 m) -> no mix possible here.
Conclusion: (a).

Cost of (a): the stop lines are 14 m before the split (26 m from the centre), because the others' trailers cut the
corners (E-left's Cargos 760 sweeps 0.5 m into the S lane's corridor right after it turns) and turning tractors swing
out (turnAllowance 1 m, settle 6 m). With 4 m between lanes there is no slack.

## Built so far
- ADNetwork: rings, crossings, junctionAreas (mode area/merge, cached per mode), pathPriority, conflictBox (with
  trailer traces: tractrix of a 7.56 m pivot), area stop lines (clearance incl. trailer traces; front 5 m before the
  first point anyone's outline can reach along its lane and own paths).
- traffic/Junctions.lua: rule D (counts / clearOf / room / commit / held), Traffic integration (setNetwork, add with
  route, hitBetween, oncoming lanes no conflict for network pairs, covered conflicts skip lesson 2's merge rule).
- Lab.runMany: challenge.network / route / junctionMode, per-vehicle `junctions` log, opts.stuckTime.
- tools/make_network_scenarios.lua: networks/kreuzung.xml, einmuendung.xml, hofweg.xml; l3-7-kreuzung-<1..4>-<a|b>
  (failing (b) files carry "open").
- TestNetworkUserFile: no exact counts any more (user's file changes).

## Next
1. tests for the comparison in test_right_of_way.lua; run suite.
2. STEP 2 scenarios l3-1 (roundabout, 8 vehicles), l3-2..l3-6; timings (l3-1 mod time, 50-vehicle load tests alone).

## STEP 2 – rule D + priority, scenarios (done, all green)
| file | result |
|---|---|
| l3-1-kreisverkehr (8 rigs, 2 per arm, at once) | all arrive, 81.5 s, rule A 0, touch 0, longest wait 22.4 s (E2), ring never brakes for an entering one; mod time 0.09 ms/frame |
| l3-2-ring-zuerst | E waits 7.6 s at its line, goes in after R has passed; R does not brake |
| l3-3-beide-zugleich | A and B arrive together, neither waits |
| l3-4-kreisel-voll | A waits at its line (X stands behind the north exit until 40 s), goes after X leaves |
| l3-5-wer-wartet | A (left) waits 31 s for N1, N2; W goes past without waiting for A |
| l3-6-hofweg | H (yard) waits 1.2 s, goes in behind S; S never brakes |
| l3-6b-rechts-vor-links | B (from the right) first, A waits 6.2 s |

Fixes found on the way (all in Junctions/ADNetwork):
- held-up rule also across junctions: a vehicle waiting at an EARLIER junction of its route does not count in a later
  one (l3-1 deadlocked without it: each entering one waited for the one at the previous entry, counted as "ring").
- the safe point on a ring: beyond the ring exit AND until the lane is clear of the ring (2 x corridor + 1 m).
- area stop lines also for single merges in mode "area" (the ring entry: 14 m before the merge; today's 8.1 m gave a
  standing entering rig 0.9 m to the passing ring rig: rule A breach).
- network.lua: junctionAreas + areaStopLines (user's network: 70 areas, 219 area stop lines, 0.53 s with load).

## State at the end of 2026-12-10
- Full suite: 262 tests, all green, 68 s (was 220 / 41.5 s; the l3 tests and challenge files add ~20 s).
- Timings (alone): l3-1 mod time 0.07-0.11 ms/frame (8 rigs); 50-vehicle load test 0.52-0.65 ms/frame (level 0
  0.36-0.42 ms, level 1's work 0.16-0.23 ms), switch storm 0.45 vs steady 0.43 ms: within budget.
- Files: new lua/traffic/Junctions.lua, lua/network/ADBuild.lua (+ anchors/sample), tools/make_network_scenarios.lua,
  tests/test_right_of_way.lua (26 tests), networks/kreuzung.xml, einmuendung.xml, hofweg.xml, challenges/l3-*.json;
  changed ADNetwork.lua (added only), Traffic.lua, Lab.lua, network.lua, tests/test_network.lua. No commit.

## Open / for the user and the coordinator
- The page drops top-level "junctionMode" (l3-7 files); it does not draw network.lua's new junctionAreas /
  areaStopLines; samples now carry `junction` (state) and `toLine` (m before the stop line).
- (a) costs time on this crossing: stop lines 26 m from the centre (4 m lanes, Cargos trailers cut 2+ m); scenario 3:
  108 s (a) vs 73 s (b, but with a touch and 5 rule-A breaches). A left-turner from the "lowest" direction can wait
  long (N2 45 s in 3-a): that is the priority the user decided.
- l2-7-kreisverkehr (lesson 2, drawn, no network) is still "open"; l3-1 is its network version and passes.
- Model limits: one trailer trace for all (7.56 m pivot, Cargos 760); others assumed to accelerate freely (safe side).
