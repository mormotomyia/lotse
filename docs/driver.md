# Driver for harvesters (combine, forage harvester)

The driver makes a harvester drive a field course ([course-format.md](course-format.md)), turns by itself on the
headland and gives the unloader (`ChopperEscort`) the state of the harvester. It is pure Lua without
engine calls. The connection to GIANTS comes later (see below).

| File (`mod/FS25_Lotse/scripts/drive/`) | What |
|---|---|
| `HarvesterDriver.lua` | Driver: progress, steering, speed, state for the unloader, waiting for unloading |
| `DrivePath.lua` | Course plus inserted turn manoeuvres, search for the own position, point at distance s |
| `TurnPlanner.lua` | Creates the turn manoeuvre from the turning radius (row changes, headland corners) |
| `PathFollower.lua` | Pure pursuit over a planned path with forward and reverse legs (the corner's 3-point turn) |
| `Dubins.lua` | Dubins curves, taken from Courseplay (the MIT notice by Andrew Walker stays) |

## How it works

1. **Build the path** (on creation): Between `turnStart` and the next `turnEnd` a turn manoeuvre is
   inserted. Points in between are ignored. Planning uses `turningRadius * turnRadiusMargin`
   (default 1.2), so that there is a reserve when steering.
2. **Progress**: On each update, the nearest path point *ahead of* the last known one is searched
   (at most 20 m ahead). Segments that point more than 90° against the direction of travel do not count. This way
   neither a waypoint that was driven past nor the neighbouring row in the opposite direction interferes. If the vehicle is more than
   5 m off the path, the whole remaining path is searched.
3. **Steering**: Pure pursuit. The target lies `speed * 1.2 s` (3 to 8 m) further along the path.
4. **Speed**: Working speed on rows, turn speed in turns. Before turns, curves (lateral acceleration) and
   the end of the course, it brakes ahead of time at 0.5 m/s². At the end of the course it stops (`finished`).
5. **Waiting for unloading**: `setWaitForUnload(true)` stops immediately on the spot,
   `setWaitForUnload(false)` drives on.

## Turn manoeuvres

Row changes and other turns drive forwards only and end exactly on the line of the next row. The last 4 m
(`turnExitStraight`) are straight, so that the vehicle is straight at `turnEnd`.

| Type | When | Shape |
|---|---|---|
| `uTurn` | next row at least 2 × radius away | arc, straight, arc |
| `bulb` (light bulb, omega) | next row closer | first briefly away from the next row, large loop, back |
| `dubins` | anything else that is not a headland corner | shortest Dubins curve |
| `threePoint` | headland corner turning by at least `cornerMinReverseAngle` (45°) | forwards past the corner, reverse onto the next side's line |
| `follow` | gentler headland corner | no manoeuvre, pure pursuit rounds the bend |

Space needed into the headland (`turn.depth`): for the U-turn radius + 4 m, for the bulb up to about
2.3 × radius + 4 m (radius 6 m, row spacing 2 m: just over 17 m).

### Headland corners (3-point turn)

A headland corner is a `turnStart` and `turnEnd` at the same point (`DrivePath.turnKind` = `"corner"`).
For a corner turning by θ (radius r, working width w):

1. **Forwards** straight on past the corner by `max(r, w/2) · tan(θ/2) + cornerOvershoot` (0.5 m). The header
   keeps cutting until it has harvested the corner of the swath (`w/2 · tan(θ/2)` past the corner; for 90° and
   7.5 m: 3.75 m, i.e. up to the field edge on the outermost headland). The driver brakes so that it stops at
   this cusp.
2. **Reverse** (at most `turnSpeed`): straight back if needed, then an arc of radius r through θ, steering
   away from the turn. It ends on the line of the next side, `r · tan(θ/2)` before the corner, facing along
   that side (`nextTurn.endPose`). The driver brakes to a stop there.
3. **Forwards** into the next side: normal driving again (not part of the manoeuvre, harvesting).

The heading only turns by θ, there is no loop. For 90° and r = 3.5 m, the reference point stays within the
field on the outermost headland (the reverse arc lies inside the corner square). Once the vehicle is past the
corner, the driver hands the manoeuvre to a `PathFollower` and takes over again at its end.

## Interface

```lua
local driver = HarvesterDriver.new(course, { turningRadius = 6, workingSpeed = 3, turnSpeed = 10 / 3.6 })
local cmd = driver:update(dt, { x =, z =, dirX =, dirZ =, speed = })   -- speed in m/s
-- cmd.localX, cmd.localZ, cmd.moveForwards, cmd.allowedToDrive, cmd.maxSpeedKmh, cmd.speed, cmd.finished
local state = driver:getState()   -- directly for ChopperEscort.compute(state, unloader)
```

`getState()` returns `x, z, dirX, dirZ, speed, turnRate` (rad/s, positive = left, steered curvature ×
speed), `pipeSide` (`harvestedSide` of the current waypoint; in a turn, that of the row just finished;
`false` during the opening cut), `section` (`section` of the current waypoint, e.g. `"headland"`; the
FieldCoordinator uses it to know who is still on the headland), `distanceToHeadland` (m along the path to the next `turnStart`,
`nil` if none follows) and `isTurning` (for a 3-point corner: from the corner to the end of the reverse leg).
In addition:

- `isReversing`: driving backwards (reverse leg of a 3-point corner); `cmd.moveForwards` is then `false`. The
  same value is also in `reversing`, the field `ChopperEscort.compute` reads.
- `isWorking`: the header is cutting. True on rows and headland passes and on the forward leg of a 3-point
  corner up to the cusp; false in row changes and other turns, on the reverse leg, while waiting for the
  unloader and after the course end.
- `turnDistance`: how far it has already driven in the current turn, 0 outside a turn.
- `nextTurn`: the current turn, or otherwise the next one, `nil` if none follows. It contains:
  - `kind`: `"rowChange"` (row change), `"corner"` (corner on the headland) or `"other"`;
  - `reverses`: `true` if the manoeuvre has a reverse leg (a 3-point corner);
  - `startS`, `endS`, `length` and `distanceToStart`, which is negative during the turn;
  - `startPose` and `endPose` as `{x, z, yaw}`: where the manoeuvre starts (`turnStart`) and ends. For a
    3-point corner `endPose` is the end of the reverse leg on the next side's line, before the corner, facing
    along the next side;
  - `points`: the planned turn path as `{x, z, forward}`, `forward = false` on the reverse leg, read only;
  - `nextHarvestedSide`: the harvested side of the row after the turn.

  The classification is done by `DrivePath.turnKind`.

Default turn speed: 10 km/h, also the highest reverse speed.

Parameters for corners: `cornerMinReverseAngle` (45°), `cornerOvershoot` (0.5 m), `cornerEndTolerance`
(0.5 m: how close to the end of the reverse leg the manoeuvre counts as done). The working width comes from
the course (`course.workingWidth`).

## What the engine connection must do

- Call `driver:update` every frame and pass the command to
  `AIVehicleUtil.driveToPoint(vehicle, dt, acc, cmd.allowedToDrive, cmd.moveForwards, cmd.localX, cmd.localZ, cmd.maxSpeedKmh)`.
- Pass the centre of the **non-steered axle** as the pose (like the AI direction node). Combines and
  forage harvesters steer at the rear, so there it is the front axle. Speed in m/s (`getLastSpeed()` is km/h).
- Get `turningRadius` from the vehicle (e.g. `maxTurningRadius`, possibly larger with an attached header).
- Raise or lower the header or pick-up following `state.isWorking`, operate the unloading/pipe.
- Set `setWaitForUnload` when the tank is full and no unloader is there.

## Limits

- Row changes are forwards only, no K-turn (reversing turn). So for a narrow headland there is no solution.
  Only headland corners reverse.
- Corners gentler than `cornerMinReverseAngle` are only rounded by pure pursuit: it cuts the corner a little
  on the inside, a small wedge at the outer corner may stay standing.
- The 3-point turn is the same on every headland ring (an inner ring could use the harvested outer ring).
- If the driver is (re)started in the middle of a 3-point turn, it first drives the forward leg to the cusp.
- Whether the headland is deep enough is not checked (field boundary, obstacles, crop).
- Dubins curves have curvature jumps. Only the radius reserve absorbs this.
- Corners in the course without `turnStart` are simply followed. They must be drivable with the turning radius.
- Trailers, slopes and slip are not taken into account. Testing is only done in the simulator
  (`tests/sim/Vehicle.lua`, kinematic bicycle model). Its steering is an approximation of
  `driveToPoint`; the deviation is described in the file.

## Tests

`tests/test_drive_*.lua`, simulator and test courses in `tests/sim/`. Among other things, the tests check: straight line with
< 0.3 m deviation, gentle curves, U-turn and bulb to the left and right (end < 0.5 m and < 5° off the
next row, never more steering angle than possible, slower in the turn), headland corners as 3-point turns
(left, right, 120°: forwards – reverse – forwards, at most 10 km/h backwards, on the next side's line
afterwards) and gentle bends without reversing, state for the unloader, stopping at the end of the course
and when waiting. `features/chopper_corner.feature` checks the corner on a whole field course.
