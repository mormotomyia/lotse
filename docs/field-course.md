# Field course for 1 to 4 harvesters

Creates the courses for combines or forage harvesters on a field, in the format of [course-format.md](course-format.md).
Pure Lua without engine calls, code in `mod/FS25_Lotse/scripts/course/`, tests in `tests/test_course_*.lua`.

| File | What |
|---|---|
| `CourseGeometry.lua` | Polygon helpers: area, inside/outside, inward offset, row coordinates, intersections |
| `HeadlandPlan.lua` | Taken from Courseplay: number of rounds rounded to a multiple of the number of harvesters, rounds distributed in turn, length of the transition to the next round |
| `CourseCoverage.lua` | Grid over the field: when each cell is first harvested, and by how many passes |
| `ConflictChecker.lua` | Drives all courses at the same time and reports the smallest distance and oncoming traffic |
| `FieldCourse.lua` | The generator: `FieldCourse.generate(p)` |

Load order in `modDesc.xml`: CourseGeometry, HeadlandPlan, CourseCoverage, ConflictChecker, FieldCourse.

## Call

```lua
local courses, err = FieldCourse.generate({
    boundary = { { x =, z = }, ... },   -- field boundary
    workingWidth = 9.0,                 -- m
    headerWidth = 10.5,                 -- m, >= workingWidth (header overhangs)
    nVehicles = 2,                      -- 1..4
    nHeadlands = 2,                     -- headland rounds, >= 0
    turningRadius = 6.0,                -- m
    rowAngle = nil,                     -- rad, default: along the longest field edge
})
-- courses[v] = { vehicleIndex, nVehicles, workingWidth, headerWidth, strategy = "lands", startDelay, waypoints }
```

On invalid input or an unsupported field: `nil` and an error message.

**Additions to the course format** (please add them to `course-format.md`):
- `course.headerWidth` (m).
- `course.startDelay`: the vehicle waits this many metres (at equal speed) at the first waypoint before it sets off.
  The first waypoint is outside the field (`startOutside`, 3 m beyond the edge): it waits there with its header folded.
- A headland corner that the vehicle cannot drive with its turning radius: two waypoints **at the same place**,
  the first with `turnStart`, the second with `turnEnd`. There, the driver turns from the old direction to the new one.

## Strategy "lands" and why

**What Courseplay does** (`FieldworkCourseMultiVehicle.lua`): The harvesters drive as a convoy. The centre part is generated with
the sum of the working widths, and each vehicle drives offset sideways. At the end of the row, the leading one turns
into the next group row and comes back while the ones behind are still driving out in the old row. The new row
of one lies directly next to the old row of the other: **oncoming traffic on neighbouring rows** with overlapping
headers. In addition, the turn paths cross. This is exactly the complaint about existing mods.
The tests show that the checker detects this (`testNaiveSplitIsDetected`, `testReversingOneLandIsANaiveSplitAndIsDetected`).

**What we do:**
1. **Headland first**, all in the same direction of rotation. Number of rounds and distribution as in Courseplay (round up to
   a multiple of the number of harvesters, rounds in turn). Each one starts its rounds so that it stops exactly behind the first row
   of its land. As a result, the outer harvester always drives ahead of the inner one.
2. **Nobody starts in the middle of the field**: every harvester starts `startOutside` (3 m) outside the field edge and
   drives in (section `entry`): onto its first headland round at 45 degrees from behind its round start, cutting through
   the outer rounds; without a headland straight into its first row.
3. **`startDelay`**: every land starts as soon as its harvester is there, but not before the land of the harvester on
   the next outer ring. Whoever would be early waits outside the field before it drives in. Nobody turns on a headland
   that is still being harvested.
4. **Lands outside-in** (decided by the user on 2026-12-06; `planLands`, `planCandidates`): the rows (evenly
   distributed, at most one working width apart) are split into nVehicles contiguous lands. The two outer lands start
   at the long edge next to the harvested headland and are worked toward the middle of the field, toward the
   neighbouring land. So every row a harvester drives has a free side for its unloader: the headland or its own row
   before; two one-lane cuts side by side never happen.
   A land in the middle (3 or 4 harvesters) borders no harvested edge. It needs at least 3 rows, opens with **one cut in
   its own middle** and is then worked **bed-wise** around that cut: each next row on the other side of the cut, next to
   the rows harvested before (e.g. 13, 14, 12, 15, 11, ...). After the opening cut every row has a free side, and the
   unloader stays on the same side of the harvester the whole land (the side toward the cut). The turns get one row
   wider each time, on the headland, and every turn crosses the unloader's lane (it turns by itself). The bed goes
   round toward `preferredSide` (the pipe side, default left), so the unloader rides on that side (FieldSim: the
   other way round, the unloader on 600 m x 200 m with 3 choppers got stuck in its first turn).
   Rows alternate direction; the first row of every land is driven the same way.
   Where two lands meet, the two neighbouring rows are driven one behind the other (the same way, at least `pairGap`
   apart) or one after the other (at least `afterGap` apart), never towards each other on neighbouring rows, and the
   opening cut of a middle land never runs beside a row another harvester drives at the same time. Every split is
   tried; the one with the earliest end of the whole field wins (then the least waiting), as long as the
   ConflictChecker finds no conflict. The plan only estimates the timing (in FieldSim one harvester got to its land
   48 s earlier than planned): on the field `FieldCoordinator` makes sure, a harvester whose next row lies beside a
   row another harvester drives the other way waits at the end of its row.
   Which edge is land 1: the innermost harvester gets the land it reaches first after its rounds, so that its way to
   its land does not pass head-on beside the first row of a land that has already started: without the cross lane the
   land next to the corner where the rounds start, with the cross lane the land at the edge where the lane ends. If no
   plan is free of conflicts, the lands are counted from the other edge; then without the cross lane; otherwise there
   is an error ("use fewer harvesters").
5. **Parking**: when done, every harvester drives straight on out of its last row (section `park`, header folded) and
   stops `parkInset` (5 m) inside the field edge, its front at the edge.
6. **Minimum distance**: Harvesters in different lands are at least two rows apart. Therefore
   2 × row spacing ≥ headerWidth + 1 m must hold, otherwise there is an error.

Why not a convoy with an offset: At equal speed the inner harvester catches up in every curve (about
2 working widths per 90° corner), so the offset is gone after a few rounds. When turning, the problem above remains.
Lands need no coordination during work; each harvester has its own unloader area.

## harvestedSide

Calculated from the planned timeline (`CourseCoverage`): A side counts as harvested if the spot one
working width next to it was harvested earlier by a *different* pass (row or headland round, also one of another harvester)
and lies within the field. If both sides are clear, `preferredSide` applies (default `left`, the pipe of the combine).
- Outermost headland round: `nil` (outside is the field edge).
- First row without a headland, and the opening cut of a middle land: `nil` (the unloader follows behind).
- Open (for the user to decide): with the cross lane the innermost harvester leaves the rest of its round (half of one
  long side) for the very end. The first row of the land at that edge runs beside it: up to the lane its outer side is
  standing crop. A way out: the innermost harvester drives back through its lane and cuts that rest before its own
  land (as long as its way along the round now, no rest at the end); its land would then be the one at that edge.

## Supported

- Rectangles, rotated rectangles, convex polygons, round fields with a dense boundary, L-shape (both directions,
  rows lengthwise and crosswise).
- 1 to 4 harvesters, 0 to n headland rounds, any row angle.
- Dense field boundaries as in the game (points that deviate less than 5 cm from the straight line are removed).
- With a headland, the rows reach as far as their cut strip extends into the interior. This way, slanted ends and
  narrow steps are not left standing; in exchange, the row partly runs over the already harvested headland.

Checked in the tests: no oncoming traffic, distance always ≥ headerWidth + 1 m, coverage ≥ 98 %, no gap larger
than one working width², harvested twice ≤ 5 %. A random check over 500 fields found no unsafe course.

## Check model (ConflictChecker)

- All vehicles drive at the same speed; time is measured in metres driven. Before the start and after the end, the vehicle stands at the
  first or last waypoint and counts as an obstacle.
- **Turn manoeuvres are approximated as a straight connection at the same speed.** Real turns take longer.
- Oncoming traffic: directions of travel more than 135° apart, moving towards each other, closer than 50 m, and laterally less than
  headerWidth + margin apart.

## Limits and next steps

- **Equal speed is only the model.** In the game, the driver should (a) wait at the start of its land until
  all harvesters have finished the headland (instead of only waiting out `startDelay`). (b) Before the row at a land
  border the harvester waits until the neighbour has left its row there, if it comes the other way (`FieldCoordinator`).
- Fields that a row crosses more than once (U-shape, concave across the row direction): error. Later, split them into blocks
  like Courseplay does (`Block.lua`, `Center.lua`).
- Islands in the field: not supported.
- Without a headland, small gaps remain at slanted edges and steps (the row centre stays inside the field).
- With a headland and slanted edges, up to about 10 % is harvested twice (row ends over the headland).
- Headland corners are sharp (turned by the driver), not rounded with the turning radius. The transition to the next
  round is a straight diagonal with Courseplay's transition length, not a Dubins path.
- Inward offset with a simple mitre: very jagged boundaries or many rounds on small fields give
  the error "field too small".
- Rows of unequal length (round fields, L-shapes) can result in "no safe split" with 4 harvesters.
