# Fields from the ground, and fields with corners missing: where it stands (2026-12-20)

Behaviour: `features/field_ground.feature`, `features/field_in_parts.feature`, "A field parted while he plays" in `orders.feature`.

## What was decided
- The fields come from the ground, not from the map (the user, 2026-12-20). Checked against his savegame3 (Flat Acres 4X): 38 fields
  of his (the map has 25), the same names and sizes as on the picture he confirmed.
- A field with corners missing (L, two corners) is worked in parts (the user, 2026-12-15 and 2026-12-20): 11a, 14a, 19b and 22 of that
  savegame each become two rectangles, and each part has a road within reach (AutoDrive snapshot, marker "Silage-1").
- Not built yet, also decided on 2026-12-15: circle and triangle in rounds from the outside in. They are still refused.

## Simulated by road (networks/savegame3-snapshot.xml, Fendt 1050 + Cargos 750, 2 unloaders, open ground 20 m)
- Clean, both parts, all parked: the L of 260 m by 200 m at (800..1060, -1534.5..-1334.5): TestFieldParts.testAWholeLByRoad.
- NOT clean: field 14a (stands at 5 % of the maize), field 22 (1 %), an L with a leg of 130 m by 260 m (second part, 65 %). The same
  rectangles alone stand just so with the code of main before this work (R1 = 140 x 130 at (920..1060, -1464.5..-1334.5) and
  14a's larger part, 366 x 479: the same second, the same places). So it is the crew on the headland by road, not the parts.

## Two faults of the crew on the headland by road, both there before (open)
1. R1: the empty one is called into the first round (`called.row = 1`), misses following the crew round the corner
   (`called.missed`), stands on the lane of the first round and finds neither another place nor a way home (63 tries). The crew
   comes round the whole field and stops before it (`RowTeam:keepClear`: it is in the place they turn at). Nobody moves again.
2. 14a, larger part: the empty one is called into row 6 and waits before the corner until the crew is in that row
   (`Alone.isTooEarly`, the circle in `RowTeam:keepClear`), just where the chopper backs up and turns. Each waits for the other.
Both end with "nobody gets on". The known good fields (headland-status.md) all have the road along one side.
