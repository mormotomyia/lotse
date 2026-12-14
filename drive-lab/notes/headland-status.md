# The headland the chopper cuts itself: where it stands (stopped 2026-12-14, work in progress)

The plan: notes/headland-plan.md. The behaviour: features/headland.feature. Branch `headland` (from `plan-in-slices`).
A field with `roundsCut = 0` begins with nothing cut; `across` x `length` is then ALL of its maize, headland included.

## What works (runs of the lab, yard 80 m off, 20 s to unload, Fendt 1050 + Cargos 750, gate in the middle of a side)
All of it in the wagons, no maize driven down, nobody touched, no breach of rule A, nobody out but through the gate.
"First round" is until the second one begins; the headland is 3 rounds. "Stands" is the chopper's, in all.

| field | unloaders | whole field | stands |
|---|---|---|---|
| 120x130 | 2 | 1271 s (gate in a short side) / 1338 s (long side) | 43 / 80 s |
| 120x130 | 1 | 1680 / 1708 s | 450 / 455 s (it waits for its one wagon) |
| 120x200 | 2 | 1723 / 1798 s | 83 / 119 s |
| 120x200 | 3 | 1724 / 1770 s | 65 / 88 s |
| 200x300 | 2 | 4271 / 4282 s | 365 / 339 s |
| 200x300 | 3 | 4073 / 4163 s | 167 / 227 s |

Headland (all its rounds) done: 120x130 after about 640 s, 200x300 after about 1380 s; 120x200 was not noted down.
These runs are from before the last changes (shorter lane changes, changing 48 m before a corner): 120x200 with 2 and 3 and
200x300 near 2 were run again after most of them and were clean, the rest was not.

- Rounds of headland come from the geometry (team.Headland.rounds): 3 for Fendt 930 / 1050 + Cargos 750, 4 for the Axion 960
  and every Cargos 760. No table.
- Pattern "bed" after the headland came for free (120x200, 200x300 clean, 99.98 % harvested).
- A field by a road (savegame3 network): 120x130, 120x200 and 200x300 with 2, 120x130 with 1 and 3, 200x300 with 3 came
  through, each at some state of the code; not all seven with the same one. Last seen open there: 200x300 with 3 had one breach of
  0.2 m (gap 6.58 m, asked 6.77 m); 120x200 (by the silo) and 120x130 with 3 got stuck because `here` was infinite in
  Rows:comesRound; corrected in team/Alone.lua, not run again since.

## What is red
1. "no way off the field" in round 2, the crew then stands for ever. After the LAST change (Rows:pullsOut keeps the full one off the
   crew's lane for 40 m, `besideThem`, instead of to 14 m before the corner): 200x300 left 3 and near 2 with Axion 960 + Cargos
   750, 160x220 far 2 with Fendt 930 + Cargos 760, 230x180 left 2 with Axion 960 + Cargos 760. Before it only 200x300 left 3 with
   the Axion 960 + Cargos 750 was known to fail (of the long list then). Cause not found yet.
2. 120x130 left 2 with Fendt 930 + Cargos 760: three breaches of rule A (B, t = 419 and 449 s, down to 3.84 m of 5 m).
3. tests/test_features.lua must fail: features/headland.feature names TestHeadland.*, tests/test_headland.lua does not exist yet.
4. Not run since their last changes: the full suite, test_no_stutter, test_several_choppers, test_silo_by_road, test_game_loader.
   Seen green on the way: test_round, test_change(s), test_beside, test_row_end, test_two_unloaders, test_field_pattern,
   test_silo_trips; test_opening_cut and test_crew_or_alone (broken by a change here, corrected, green again).
   Files shared with the harvested headland were changed after that (Alone, RowTeam, Rows, Trips, FieldAccess).

## Next steps
1. Find the missing way off in round 2 (WHY=1, below): what Round.off refuses at the pose printed, with which of the polygons.
2. The breaches of 2.; the seven runs by road; then the long list again with one state of the code.
3. tests/test_headland.lua for features/headland.feature; move the scenarios in orders.feature and field_pattern.feature that are
   built from @wanted to their tests; a test for a gate near a corner.
4. The full suite. A challenge for it in tools/make_beside.lua, then the viewer of one whole field (tools/make_viewer.lua into
   results/): not made. web/index.html draws the standing headland already (field.outer), not looked at.
5. README: Corner, Headland. Squash the "wip" commits.

To look at one run (from drive-lab): `luajit notes/headland-tools/yard.lua 120 200 left 2 "" spiral axion960 cargos760`
(across, length, side of the gate, unloaders, passes, pattern, tractor, trailer); by road `road.lua 120 200 2 60 1056.25 -1512 0`
(with ROAD=1). DBG=<from s> DBGTO= DBGS=: who is where; WHY=1: why a row has no plan; THR=1: the corners; ALONE=1, WB=1: who comes back.

## Decided on the way
- Corner of the headland: cut to the end, straight back about 9 m, a bend of 8.2 m through the maize.
- First round: the unloader behind the chopper, 1.9 m aside; before a corner it comes out onto the grass and stands there while the
  chopper backs up. Full: the chopper stops about 10 s, the next one drives past, the full one follows round to the gate. Not over the
  grass strip: 4 m are too narrow to get a rig round the corner of the field. It changes 48 m before a corner if the wagon
  would not last past it.
- The last piece of the first round ends at the gate; the chopper drives on over cut ground to the next corner (25 s on 120x130).
- While one or two rounds are cut everybody drives round the same way, with the chopper (Round: q.oneWay).
- By road there is room for the chopper and one unloader at the gate; the others begin at the silo.

## Limits
- Nobody can turn round in the first round. If it holds more than all wagons there (one Cargos 750: from about 120x200 on) it says so
  and does not begin. For the user: turn round how, or is that all right?
- The gate has to be about 60 m before the next corner, driving with the field on the right.
- Only nothing cut, or all of the headland; not one round cut by the player. One chopper only.
