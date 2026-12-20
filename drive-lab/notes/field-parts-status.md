# Fields from the ground, and fields with corners missing: where it stands (2026-12-20)

Behaviour: `features/field_ground.feature`, `features/field_in_parts.feature`, "A field parted while he plays" in `orders.feature`.

## What was decided
- The fields come from the ground, not from the map (the user, 2026-12-20). Checked against his savegame3 (Flat Acres 4X): 38 fields
  of his (the map has 25), the same names and sizes as on the picture he confirmed.
- A field with corners missing (L, two corners) is worked in parts (the user, 2026-12-15 and 2026-12-20): 11a, 14a, 19b and 22 of that
  savegame each become two rectangles, and each part has a road within reach (AutoDrive snapshot, marker "Silage-1").
- Not built yet, also decided on 2026-12-15: circle and triangle in rounds from the outside in. They are still refused.

## Simulated by road (networks/savegame3-snapshot.xml, Fendt 1050 + Cargos 750, 2 unloaders, open ground 20 m, silo "Silage-1")
On 57a8ad9, `isFree` true everywhere (no buildings), all maize. Whole fields, both parts, everybody parked at the end, nobody touched:

| Field of the user | Parts | Game time | Beside the wagons |
|---|---|---|---|
| 11a | 108 x 164, 271 x 534 m | 21246 s | 17.5 l |
| 14a | 366 x 479, 242 x 286 m | 21412 s | 0 |
| 19b | 217 x 342, 436 x 261 m | 26500 s | 0 |
| 22 | 620 x 737, 99 x 421 m | 81417 s (the silo is 2.5 km off) | 0 |

On the way each stands now and then for a moment with "no order in which all get through" or "not enough room for the bend", and goes
on by itself. Up to 25.5 m2 of maize are driven down once, in a corner of the first round. The same small fields as tests:
TestHeadlandByRoad, TestFieldParts.testAWholeLByRoad. Whole suite on 57a8ad9: 1058 Lua tests green.

## The crew on the headland by road: what made it stand (all there on main before, fixed 2026-12-20; features/headland.feature)
- Too late to follow round the first corner, an empty one drove in and parked in the only lane: it may wait in the track before
  the gate now (`Alone`, waitsBefore; before: 30 m from the gate, the track is 19 to 30 m long).
- Sent round behind the crew with nearly a whole round to go, it was overtaken by it (14a): `Alone.roundIn`.
- One that waited outside the circle round the gate stood on the way of the one coming in: `RowTeam:metresToWayOf`.
- No way to a chopper 40 m after a corner: places nearer to it (`Alone`, nearer). To one alone in the first row: the side of the lane.
- A full one left over the edge where its rig has no way by road to the silo, and stood there: closed exits (`Trips:plan`). No such
  place at all: the gate's own track (`Rows:exitsFrom`).
- Out over the edge beside the gate there was no rule who goes first: `RowTeam:keepClearOfExits`. The track out may cross the place where
  one waits in the track in (19b): another way out then (`Rows:isTrackTaken`).
- On a road behind the field it thought it was on the field and stopped (`Alone.from`).

## Destinations in AutoDrive (features/field_targets.feature, asked for by the user 2026-12-20)
- Each part of a parted field ("13a"; not whole, joined or new fields) has one, in the folder "Felder". The first version put them on
  points of the road; the user wants them on the field, reached from both sides and left to both, drawn properly.
- The way: off the lane, a quarter circle (13 m) onto the field, 20 m straight along the edge with the destination at its end, a quarter
  circle out, onto the lane. About 51 new points each, with AutoDrive's flag for side roads (its search avoids them, unless one
  wants to go there). A field the Lotse has made one for and that is none any more: destination and way are deleted again.
- The crews do not see these ways (Lotse.Network.graph): a chopper's gate must not be planned onto them.
- Planned on copies of savegame3's ground and network (2026-12-20): 23 made, each from two directions and to two, 16 to 19 m from
  the edge, with a route from and to "Silage-1"; 1177 new points. About 190000 units of team.Thinking (8 s at 400 a frame).
- Trees and buildings were not in that run; the game part asks for them (Lotse.FieldReader.isFree). Not looked at: ditches, slopes.
- Not run in the real game yet. Not with several players: AutoDrive's functions are called directly, not by its events.

## Open
- A part of a field without a road within 90 m of it: the crew harvests the others, then says so ("no road within 90 m"). None of the
  user's fields has one.
- Crops are taken as 10 l/m2 everywhere; things beside a field (buildings in the missing corners) are not in these runs.
