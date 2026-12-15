# The headland the chopper cuts itself: where it stands (2026-12-15 evening, work in progress)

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

## Measured: the sweep (notes/headland-tools/sweep.lua, 90 runs, on f900b31)
5 fields (120x130, 120x200, 160x220, 200x300, 230x180) x gate in the long side, the near and the far short side x
{ 2 unloaders with Fendt 1050 + Cargos 750, Fendt 930 + Cargos 760, Axion 960 + Cargos 750, Axion 960 + Cargos 760;
1 and 3 unloaders with Fendt 1050 + Cargos 750 }, open ground 20 m, yard 80 m off, 20 s to unload.
- 88 of 90 clean (on 39e94ed: 79): all in the wagons, no maize driven down, nobody touched, no breach of rule A, nobody off
  the field but by the gate or over its edge onto the open ground. Nobody stuck, every run harvests all of it.
- Whole field, gate in the long side, Fendt 1050 + Cargos 750, unloaders 1 / 2 / 3: 120x130 1716 / 1338 / 1338 s,
  120x200 2501 / 1798 / 1770 s, 160x220 3846 / 2672 / 2607 s, 200x300 6759 / 4420 / 4131 s, 230x180 4508 / 2976 / 2980 s.

## What is red
1. 160x220 near/far with Axion 960 + Cargos 760 (sweep only): one breach of rule A at t = 877 s, gap -0.08 m. In a corner
   through the maize of round 3 the one at the pipe falls back to where it stands while the chopper backs up
   (Rows:standsAt). 98 % full, the pipe aims at the rear of its wagon, so its tractor stands level with the header, 0.75 m
   beside it, and its way round the outside bends towards the chopper right there. Its place is held by the pipe's reach
   (least -1.84, most 1.64 m): it cannot stand further back. Tried: standing where the pipe would aim at a wagon 60 % full
   (nothing flows while the chopper backs up) made the run clean; at 30 % other runs broke. Not committed; needs a place
   checked against rule A to the chopper, or a change before such a corner when that nearly full.
2. The seven runs by road: not done. `road.lua 120 200 2 60 1056.25 -1512 0` stands still in round 2: "no way off the field"
   (by a road there is no open ground round the field yet). To build (step 4 of the task): where no way goes off inside, a
   full one leaves over the edge to a nearby point of the network: FieldAccess.find with gate = nil already looks along
   the edge; that access joined to the network (FieldAccess.join), and team.Trips planning the trip from its node.
3. Suite on f900b31: 701 tests, all green (TestHeadland.testThreeUnloadersOnBiggerFields too).

## Fixed on 2026-12-15, second helper (TDD, one commit each)
- 25bf366 The wagon at the pipe is not full just before the end of a row: it counted as lasting below 99.9 % reckoned,
  but stops at 99.8 % (team.Beside). The extra maize was not there: per row the lab cut exactly what was reckoned.
- 4bfdb6c Three unloaders: one at a time also where the way over the edge joins the gate's road (Rows:outwardGate); the
  one following the crew round on the first round works out its way round the corner as soon as they turn, and if it is
  too late it keeps its way and looks for another (Rows:comesRound left a cut-back way behind before).
- 5eb6839 On the first rounds one that comes back waits outside the gate while the chopper still comes towards it, 70 m
  (RowTeam.DEFAULTS.crewComes): it stood on their lanes in front of the one at the pipe (230x180, Axion + Cargos 750).
- f900b31 Where a row has no room to change in and the wagon would be 95..99.5 % full at its end, the next one takes over
  at the end (team.Changes); before, nothing was planned and the full one turned with 99 % (230x180, Axion + Cargos 760).

## Fixed on the way (2026-12-15, first helper)
- Rows:uncut took the whole last row of the first round as standing, also what was cut of it already.
- Behind the chopper on its lane the one at the pipe is measured along the row, not along its way out onto the grass.
- One that comes back waits before the gate while the crew drives by it on the first rounds (rule A was broken there).
- Full at the end of the first round close behind the chopper: counts as loading behind it until the chopper got away.
- A full one falling back into its bend is full now all the same; a way that came along the same lane before no longer gives
  a place past the end of the row (the crew stood for ever).
- The lab: a way planned anew shorter than before no longer crashes the measuring (Course.project with a hint past its end).

## Next steps
1. Red 1 (the corner stand of a nearly full Cargos 760).
2. Out over the edge by a road of the network (red 2), then the seven runs by road; test_game_loader-level checks.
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
