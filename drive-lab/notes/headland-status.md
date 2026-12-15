# The headland the chopper cuts itself: where it stands (2026-12-15, work in progress)

The plan: notes/headland-plan.md. The behaviour: features/headland.feature, tests/test_headland.lua (TestHeadland).
Branch `headland` (from `plan-in-slices`). A field with `roundsCut = 0` begins with nothing cut; `across` x `length` is then
ALL of its maize, headland included.

## Decided by the user on 2026-12-15 (replaces "the mod does not start and says so")
A field is open to the outside nearly everywhere: roads and tracks round it, one drives onto it and off it at many places, not
only through one gate. So a full unloader that cannot turn round inside (the first round; any round where no way off goes round
the corner inside) leaves the field outward over its edge, to the way round it, and takes the load away.
- In the lab: `field.openAround` = m of open ground beyond the grass strip (tests and tools: 20 m), with a field road on it that
  leads to the gate's road (world.CropField counts it as ground that may be driven on).
- In the mod: Rows:outward (the same request to team.Round, but its edge that of the open ground and the gate moved out onto it;
  its yard stays where it was), used by Rows:leave where there is no way off inside. On the first round of an open field the
  full one goes outward at once (Rows:followsRound): with a next one once that one is by; alone from behind the standing
  chopper (it keeps 1.2 m further back once it will not last past the next corner: team.Behind `extra`).
- Headland.field no longer refuses a field whose first round holds more than the wagons.
- Later case (not built, @wanted in the feature): a side closed by a building, a fence, no ground outside. Without open ground
  the full one on the first round still follows the others round to the gate, as before.
- Not built either: by a road of the network (gate.road, team.Trips) there is no way outward yet.

## Measured: the sweep (notes/headland-tools/sweep.lua, 90 runs, on the code just before 92a6baa)
5 fields (120x130, 120x200, 160x220, 200x300, 230x180) x gate in the long side, the near and the far short side x
{ 2 unloaders with Fendt 1050 + Cargos 750, Fendt 930 + Cargos 760, Axion 960 + Cargos 750, Axion 960 + Cargos 760;
1 and 3 unloaders with Fendt 1050 + Cargos 750 }, open ground 20 m, yard 80 m off, 20 s to unload.
- 79 of 90 clean: all in the wagons, no maize driven down, nobody touched, no breach of rule A, nobody off the field but by the
  gate or over its edge onto the open ground. Before today: 12 of the 15 with one unloader could not even start (refused), and
  "no way off the field" in round 2 stood the crew still.
- No "no way off the field" left. 12 breaches in 6 runs, 9 runs stuck, 1 run crashed the lab (fixed since: 92a6baa).
- With one unloader every field comes through now (15 of 15), the chopper waits while it unloads.
- Whole field, gate in the long side, Fendt 1050 + Cargos 750, unloaders 1 / 2 / 3: 120x130 1716 / 1338 / 1338 s,
  120x200 2501 / 1798 / red, 160x220 3846 / 2727 / 2607 s, 200x300 6759 / 4420 / red, 230x180 4508 / 2969 / 2990 s.

## What is red
1. TestHeadland.testOutOverTheEdgeOnTheSecondRound (160x220, Fendt 930 + Cargos 760, gate far): the second round now works (the
   full one goes out over the edge), but in round 6 (the field inside) the one at the pipe is full a few m before the end of a
   row whose change was planned at its end (more maize than reckoned), the next one takes over in the bend, then it and the
   chopper wait for each other in the turn. The same in the sweep: 160x220 near/far with Fendt 930 or Axion 960 + Cargos 760,
   230x180 near/far and 200x300 left with Axion 960 + Cargos 760 (stuck in the field inside, 0.57 to 0.70 harvested). Cause of
   the extra maize not found (the bends through the maize of the headland leave pieces?).
2. 230x180 near/far with Axion 960 + Cargos 750: 3 breaches (A, t = 724 s, down to 4.12 m of 5 m).
3. 120x200 left with 3 unloaders: stuck at 767 s with 2 breaches; 200x300 left with 3: C drives through standing maize at
   t = 476 s and breaks rule A at 471 s (the third one on its way to the crew on the second round).
4. The whole suite (697 tests): 695 green, 2 red: the one in 1. and testBehindThenBeside (that one was a measuring fault in
   the test, corrected afterwards). TestHeadland alone after that: 11 of 12 green, red only the one in 1.

## Fixed on the way (2026-12-15)
- Rows:uncut took the whole last row of the first round as standing, also what was cut of it already.
- Behind the chopper on its lane the one at the pipe is measured along the row, not along its way out onto the grass: at a
  corner of the first round the pipe no longer loses an empty wagon before the end of the row (120x200 near/far stood still).
- One that comes back waits before the gate while the crew drives by it on the first rounds (rule A was broken there).
- Full at the end of the first round close behind the chopper: counts as loading behind it until the chopper got away.
- A full one falling back into its bend is full now all the same; a way that came along the same lane before no longer gives
  a place past the end of the row (the crew stood for ever).
- The lab: a way planned anew shorter than before no longer crashes the measuring (Course.project with a hint past its end).

## Next steps
1. Red 1: where the extra maize at the end of a row in the field inside comes from; then the change in the bend.
2. Reds 2 and 3; then the seven runs by road (road.lua, not run today) and test_game_loader-level checks of the new code.
3. The challenge in tools/make_beside.lua and the viewer of one whole field (tools/make_viewer.lua): not made.
4. Squash the "wip" commits before merging.

To look at one run (from drive-lab): `luajit notes/headland-tools/yard.lua 120 200 left 2 "" spiral axion960 cargos760`
(across, length, side of the gate, unloaders, passes, pattern, tractor, trailer; OPEN=0: no open ground round it); the sweep:
`luajit notes/headland-tools/sweep.lua <part> <parts>`; by road `road.lua 120 200 2 60 1056.25 -1512 0` (with ROAD=1).
DBG=<from s> DBGTO= DBGS=: who is where (and planned, change, fill); WHY=1: why a row has no plan; OFF=1 (OFFP=1): the ways out
over the edge (and what is in their way); THR=1: the corners; ALONE=1, WB=1: who comes back; EXTRA=<file>: more hooks.

## Decided on the way (earlier)
- Corner of the headland: cut to the end, straight back about 9 m, a bend of 8.2 m through the maize.
- First round: the unloader behind the chopper, 1.9 m aside; before a corner it comes out onto the grass and stands there while the
  chopper backs up. It changes 48 m before a corner if the wagon would not last past it.
- The last piece of the first round ends at the gate; the chopper drives on over cut ground to the next corner.
- While one or two rounds are cut everybody drives round the same way, with the chopper (Round: q.oneWay).
- By road there is room for the chopper and one unloader at the gate; the others begin at the silo.
- The gate has to be about 60 m before the next corner, driving with the field on the right. One chopper only.
