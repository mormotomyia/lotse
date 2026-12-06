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
3. **`startDelay`**: everybody reaches the first row of its land at the same moment, the second of a pair `pairGap` later.
   Whoever would be early waits outside the field before it drives in. Nobody turns on a headland that is still being
   harvested.
4. **Lands in pairs** (`planLands`, `planCandidates`): the rows (evenly distributed, at most one working width apart) are
   split into nVehicles contiguous lands. Lands 1+2 (and 3+4) are opened together at their common border, the second
   harvester `pairGap` behind the first in the neighbouring row, and worked away from each other; with an odd number the
   last land starts at the field edge. Where two lands meet, their last rows are driven one behind the other (same way,
   at least `pairGap` apart) or one after the other, never towards each other on neighbouring rows. Every split is
   tried; the one with the earliest end of the whole field wins (then the least waiting), as long as the
   ConflictChecker finds no conflict; otherwise there is an error ("use fewer harvesters").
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
- First row without a headland, and the first row of each further land: `nil` (opening cut, the unloader follows behind).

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
  all harvesters have finished the headland (instead of only waiting out `startDelay`), and (b) check before the last row
  whether the neighbour has left its first row. Proposal: waypoint flag `waitForGroup` or boundary-row info in the course.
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
