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
- By a road of the network (gate.road, team.Trips): where no way goes off inside, a full one leaves over the edge at the
  nearest place where a track joins the road (FieldAccess.exits: both ends of each side, 6 m from the corners), by road to
  the silo from there (Trips:exitWay), back by the gate.

## Measured: the sweep (notes/headland-tools/sweep.lua, 90 runs, on 601b0a5 = the code of 0fbefd0)
5 fields (120x130, 120x200, 160x220, 200x300, 230x180) x gate in the long side, the near and the far short side x
{ 2 unloaders with Fendt 1050 + Cargos 750, Fendt 930 + Cargos 760, Axion 960 + Cargos 750, Axion 960 + Cargos 760;
1 and 3 unloaders with Fendt 1050 + Cargos 750 }, open ground 20 m, yard 80 m off, 20 s to unload.
- 90 of 90 clean (39e94ed: 79): all in the wagons, no maize driven down, nobody touched, no breach of rule A, nobody off
  the field but by the gate or over its edge onto the open ground.
- Whole field, gate in the long side, Fendt 1050 + Cargos 750, unloaders 1 / 2 / 3: 120x130 1717 / 1338 / 1338 s,
  120x200 2502 / 1798 / 1770 s, 160x220 3846 / 2673 / 2607 s, 200x300 6759 / 4420 / 4133 s, 230x180 4508 / 2976 / 2983 s.

## By road (notes/headland-tools/road.lua, networks/savegame3-snapshot.xml, Fendt 1050 + Cargos 750, 60 s to unload, open ground 20 m round the field: OPEN=0 none)
Decided by the user: the field is open outward by roads too. The road of the network runs along one side only there.
- Clean (0fbefd0): 120x200 with 1 (3509 s), with 2 (1972 s), 160x220 with 2 (2962 s), 230x180 with 2 (3391 s), all at
  (1056.25, -1512); 200x300 with 2 at (1116.25, -1572) (4669 s); 120x130 with 2 at (1056.25, -1464.5) (1317 s).
- Red: 120x200 with 3: rule A twice at t = 820 s, down to 4.38 m of 5 m (round 2: the third one, come in by the gate on
  the far side on its way to a place beside row 10, stands on the outer lane 3.5 m beside the lane of the one at the pipe,
  ahead of the crew). Without open ground (OPEN=0) that run is clean (1710 s).
- At (1056.25, -1512) 200x300 lies over 67 nodes of the network (a road through the field): the lab refuses that now.

## Merged (2026-12-15, night)
Into `plan-in-slices` (merge 359906a), wired into the game side (work.FieldShape, work.FieldWork): see status.md.
There, 120x200 by road with three unloaders is clean (03898e4: the one that comes in waits before the gate while the
chopper backs up in the corner by it); the sweep 90 of 90, by road 7 of 7.

## What is red
Nothing in the sweep or the suite (705 tests on 0fbefd0, all green). By road: 120x200 with three unloaders.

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
- f65944a By road: out over the edge where a track joins the road (above).
- 5c3bd4d, replaced by d736407: nearly full in a corner through the maize (160x220, Axion 960 + Cargos 760, 98 %: front
  level with the header, gap -0.08 m). Changing before the corner (5c3bd4d) halted the chopper before many corners and
  turned 10 sweep runs red; instead, while the chopper backs up nothing flows, so the pipe aims further forward into the
  wagon and it stands with its front 1 m behind the header (Rows:standsAt, clearOfHeader).
- 12687f2 Open ground round a field by a road too (field.openAround): a full one goes over the edge and along the open
  ground to the nearest place where a track joins the road (Rows:outward with an exit; Rows:isOpen).
- 601b0a5 A way back that comes onto the lane ahead of the crew does not turn round on that lane 12 to 72 m beyond its
  place (Rows:wayBack; 230x180 by road broke rule A). Keeping it off the whole lane ahead cost 11 sweep runs their way.
- 0fbefd0 The lab refuses a field over the road network (the 200x300 run by road had a road through it).

## Fixed on the way (2026-12-15, first helper)
- Rows:uncut took the whole last row of the first round as standing, also what was cut of it already.
- Behind the chopper on its lane the one at the pipe is measured along the row, not along its way out onto the grass.
- One that comes back waits before the gate while the crew drives by it on the first rounds (rule A was broken there).
- Full at the end of the first round close behind the chopper: counts as loading behind it until the chopper got away.
- A full one falling back into its bend is full now all the same; a way that came along the same lane before no longer gives
  a place past the end of the row (the crew stood for ever).
- The lab: a way planned anew shorter than before no longer crashes the measuring (Course.project with a hint past its end).

## Next steps
1. By road with open ground: 120x200 with three unloaders (the third one waits too close to the crew's lane on round 2).
2. test_game_loader-level checks of the new code (Trips is not in the game yet).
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
