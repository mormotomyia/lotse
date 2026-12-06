# Tuned constants: field traffic and its neighbours (inventory, 2026-12-06)

Scope: mod/FS25_Lotse/scripts/harvest/ ChopperEscort, HarvestTeam, UnloaderDriver, UnloaderNavigator,
HarvestOperation, FieldLogistics, UnloaderCoordinator, NarrowPassages, StuckWatch, ApproachStrategies, ParkingLot,
FieldCoordinator; drive/FieldPathPlanner, drive/PathFollower. Read-only; nothing in the repo was changed.

## Summary

300 entries: 238 named (DEFAULTS tables, module-level values and locals) and 62 inline magic numbers. A row
holds several lines when the same literal repeats for the same purpose.

### Counts per verdict

| Verdict | Count |
|---|---|
| KEEP-BEHAVIOUR | 181 |
| KEEP-PHYSICAL | 12 |
| MERGE | 38 |
| REMOVE | 52 |
| UNCLEAR | 17 |

Already dead (never read by the mod): HarvestTeam.pipeLagTolerance, HarvestTeam.catchingUpSpeed and
UnloaderDriver.replanDelay (all REMOVE), and HarvestOperation.chopperHalfWidth (only a test reads it; MERGE).

### Counts per mechanism (with verdicts)

| Mechanism | Total | REMOVE | MERGE | KEEP-B | KEEP-P | UNCLEAR |
|---|---|---|---|---|---|---|
| M1 yieldOnField | 24 | 20 | 3 | 1 | | |
| M2 NarrowPassages | 8 | 8 | | | | |
| M3 keepOutOfOncoming | 2 | 2 | | | | |
| M4 makeRoom / roomWanted | 2 | 2 | | | | |
| M5 StuckWatch / clearWayFor | 9 | 5 | 2 | | | 2 |
| M6 makeWaySide | 5 | 5 | | | | |
| M7 FieldCoordinator hold | 10 | 5 | 1 | 1 | | 3 |
| M8 closeInClearance | 1 | 1 | | | | |
| escort geometry | 72 | | 6 | 62 | | 4 |
| dispatch | 31 | | 4 | 27 | | |
| path planning / following | 59 | | 5 | 54 | | |
| parking | 27 | | 2 | 24 | | 1 |
| physical | 34 | | 14 | 7 | 12 | 1 |
| other | 16 | 4 | 1 | 5 | | 6 |

So the 8 mechanisms own 61 entries; 48 of them disappear, 6 merge into the new priority order or a physical value,
2 survive (yieldClearance 5 m as the agreed minimum gap, ringGap 40 m), 5 are UNCLEAR.
Some numbers look the same but are not all the same constant (see the inventory).

### UNCLEAR: what has to be decided

- ChopperEscort lookahead / minYield / yieldGain / maxYield (3, 6-8): the escort moves out sideways for a chopper
  that steers towards it. The new reservation of the chopper's way for the next seconds does the same. Keep both,
  or let the reservation replace them?
- ChopperEscort.maxFieldSpeed 40 km/h (29): 40 km/h is the road value; the field plans at 15 km/h.
- UnloaderNavigator mergeDistance / mergeBehind / mergeAhead and inline 6 / 0.5 / 2.5 (164-166, 181-183): a ninth
  rule for who goes first, where a field leg waits before it gets onto the road. It is not in the list of 8.
- StuckWatch stuckTime / moveEps (253-254): the log entry "nothing moves here" was the user's decision. It can stay
  as a check on the wait-for graph; only the part where one vehicle makes way goes.
- FieldCoordinator contestLateral / contestAlong and HarvestOperation.contestMargin (272-273, 202): another
  chopper blocks a side. Outside-in lands give every row a free side. Does the side rule go, or does it stay to pick
  the side (poseAfterTurn uses it too)?
- FieldLogistics inline `inset + 4` (239): the default headland depth. The comment says 4.5.

### Contradicting pairs

1. UnloaderDriver.backOffDistance 6 m = turning radius 6 m. A back-off of exactly one turning radius never makes
   room to turn. backOffDistance + backOffClearance = 8 m = clearDistance 8 m: two back-off rules with the same length.
2. UnloaderDriver.makeRoomBack 25 m > HarvestTeam.standbyDistance 20 m (= standbyApproachBacks[1] 20). The
   unloader that makes room backs into the next unloader's place. It is also beyond needsRoomBehind 20 m.
3. StuckWatch.stuckTime 3 s = UnloaderDriver.patience 3 s. Two mechanisms act on the same standoff at the same
   moment, with two different priority scales:
   - Driver PRIORITY: toSilo 3, approaching 2, toWaiting 1, and escort / following / makingRoom 0.
   - StuckWatch ranks: chopper 4, toSilo 3, active called 2.5, called 2, else 1.

   NarrowPassages uses the driver scale.
4. HarvestOperation.ringGap 40 m vs FieldCoordinator.minGap 25 m. contestAlong is 50 m by default but 25 m
   (ringGap - contestMargin) when HarvestOperation runs it.
5. contestLateral 19 m = 7 + 5 + 7 holds only for the nominal pipe place. Other values from the tables put the
   unloader further out:
   - pipeBesideLateral goes up to 12.5 m.
   - The headland adds +2.5 m and a yield up to +5 m, for up to 14.5 m in total.

   At those distances two unloaders are no longer 5 m apart.
6. UnloaderDriver.escortLeash 30 m < ChopperEscort.maxDistance 50 m. The agreed "at most 50 m away" rule never
   acts inside the escort. closeInMaxLateral 30 m is the same as the leash.
7. The field speed has 4 values:
   - fieldSpeed / FieldPathPlanner.speed: 15 km/h
   - standbyMaxSpeed: 20 km/h
   - ChopperEscort.maxFieldSpeed: 40 km/h
   - PathFollower.speed default: 10 km/h
8. Unloader length model:
   - ChopperEscort.unloaderFrontOffset 2.5 m (centre to front) and unloaderLoadOffset 5 m.
   - HarvestOperation.unloaderFront 4 + unloaderRear 12 (a 16 m rig).
   - UnloaderDriver.yieldFront 4.
   - UnloaderNavigator.placeFree checks the front at 3 m.
9. Chopper rear: ChopperEscort.harvesterRearOffset 4.5 m vs HarvestOperation.chopperRear 4 m.
10. Waiting spacing: HarvestOperation.waitingSpacing 20 m and FieldLogistics HEADLAND minSpacing 20 m vs
    WAITING minSpacing 15 m.
11. The name yieldDistance means two things: HarvestTeam 6 m (own turn behind a turning chopper) and
    UnloaderDriver 12 m (field traffic). entryTries is the same: UnloaderDriver 3 vs UnloaderNavigator 4.
12. The "no way behind the start" box differs: UnloaderNavigator.forwardDrivable 1 m..2R deep, ±3R wide vs
    FieldPathPlanner.withWalls 1 m..2R deep, ±R wide.
13. mergeBehind 40 m > trafficRadius 30 m: an unloader only sees vehicles within 30 m, so the road-merge check
    misses part of its window.
14. Braking: the escort and standby catch-up assume 2.0 m/s². PathFollower and FieldCoordinator brake at 1.0 m/s².
15. Close but consistent, worth a test: pipe place 7 m beside (pipe reach from 4 m) lies inside
    chopperYieldClearance 8.5 m and chopperPlanRadius 7 m. It works only because the escort command bypasses
    yieldOnField. pipeCreepMin 9 m is just outside 8.5 m.
16. parkedClearance 3.5 m is below the agreed 5 m minimum gap. This is a deliberate, measured exception, and the
    reservation needs to know it.

### KEEP constants proposed for one central params table

Only values that more than one module reads, or agreed behaviour values. Algorithm tuning stays in its module's
DEFAULTS: FieldPathPlanner grid / UNITS / BUCKETS / COARSE / maxChecks, PathFollower tolerances, UnloaderNavigator
penalties and tries, the ParkingLot geometry, and the closeIn fine tuning.

| Suggested name | Value | From (and what merges into it) |
|---|---|---|
| unloader.turningRadius | 6 m | UnloaderNavigator.turningRadius; HarvestTeam.unloaderTurningRadius, ChopperEscort.unloaderTurningRadius, FieldPathPlanner.turningRadius, HarvestOperation fallback 6 |
| unloader.width | 3 m | UnloaderNavigator.width; ChopperEscort.unloaderWidth, FieldPathPlanner.width, unloaderHalfWidth 1.5 and the inline ±1.5 samples |
| unloader.front / unloader.rear | 4 m / 12 m | HarvestOperation; yieldFront, inline 3 (placeFree), HEADLAND.length 16; settle unloaderFrontOffset 2.5 |
| unloader.loadOffset | 5 m | ChopperEscort.unloaderLoadOffset |
| unloader.maxLateralAcceleration | 2.0 m/s² | HarvestTeam |
| unloader.planMargin | 0.25 m | FieldPathPlanner.margin; inline +0.25 in UnloaderNavigator |
| chopper.front / chopper.rear | 6.2 m / 4 m (or 4.5) | HarvestOperation.chopperFront/chopperRear; ChopperEscort.harvesterRearOffset |
| chopper.workingWidth | 7.5 m | ChopperEscort.workingWidth; chopperHalfWidth |
| chopper.planRadius | 7 m | HarvestOperation.chopperPlanRadius |
| field.stripWidth | 5 m | HarvestOperation.stripWidth; WAITING.stripWidth |
| speed.field | 15 km/h | UnloaderNavigator.fieldSpeed; FieldPathPlanner.speed |
| speed.road | 40 km/h | UnloaderNavigator.roadSpeed (agreed) |
| speed.standbyCatchUp | 20 km/h | HarvestTeam.standbyMaxSpeed |
| speed.escortMax | ? (now 40 km/h) | ChopperEscort.maxFieldSpeed: decide |
| speed.slow (own turn, behind chopper, away) | 10 km/h | ownTurnSpeed, behindHarvesterMaxSpeed, awaySpeed |
| speed.park | 8 km/h | UnloaderDriver.parkSpeed |
| speed.reverse | 1.5 m/s | UnloaderNavigator.reverseSpeed; UnloaderDriver.backOffSpeed |
| speed.turnManoeuvre | 1.0 m/s | UnloaderNavigator.turnSpeed |
| speed.standing | 0.1 m/s | ChopperEscort.minSpeed; inline 0.1 in HarvestOperation 494, ApproachStrategies |
| brake.catchUp | 2.0 m/s² | approachDeceleration; standbyDeceleration |
| gain.catchUp | 0.5 1/s | catchUpGain; standbyCatchUpGain |
| headingCos | 0.7 | UnloaderDriver.trackHeadingCos; inline 0.7 (HarvestTeam 835, UnloaderNavigator 187/496/500) |
| gap.unloaderMin | 5 m | UnloaderDriver.yieldClearance (the agreed limit; minimum gap of the reservation) |
| gap.parked | 3.5 m | parkedClearance, only if the reservation keeps the exception |
| gap.chopperRing | 40 m | HarvestOperation.ringGap; FieldCoordinator.minGap |
| gap.nextUnloader | 15 m | HarvestTeam.minUnloaderGap |
| standby.distance / approachBacks | 20 m / {20,30,45,60} | HarvestTeam.standbyDistance, UnloaderDriver.standbyApproachBacks |
| pipe.approachBacks | {12,20,30,45} | UnloaderDriver.pipeApproachBacks (12 = followDistance) |
| standby.maxBack | 700 m | HarvesterTrail.maxLength; HarvestTeam.standbyMaxBack |
| pipe.lateral / pipe.along | 7 m / -2 m | ChopperEscort.pipeLateral / alongOffset (also read by HarvestTeam, ApproachStrategies) |
| pipe.besideAlong / besideLateral | {-9,4} / {4,12.5} m | HarvestTeam; ChopperEscort.pipeReachMin/MaxLateral |
| pipe.behindAlong / behindLateral / reachBehind | {-17,-7} / 3.5 / 10 m | HarvestTeam, ChopperEscort.pipeReach |
| pipe.gapAllowance | 2 m | HarvestTeam (agreed) |
| escort.leash / escort.maxDistance | 30 m / 50 m | UnloaderDriver.escortLeash, ChopperEscort.maxDistance (fix the conflict) |
| escort.followDistance | 12 m | ChopperEscort.followDistance |
| escort.trailLookahead | 6 m | ChopperEscort (read by HarvestTeam too) |
| fill.empty / fill.full / fill.handover / fill.reserve | 0.05 / 0.999 / 0.98 / 0.10 | FieldLogistics, UnloaderCoordinator, UnloaderDriver (3 copies of emptyFill) |
| dispatch.choiceShare | 0.37 | FieldLogistics (agreed 37 % rule) |
| dispatch.openingDistance | 25 m | HarvestTeam |
| waiting.spacing | 20 m | HarvestOperation.waitingSpacing; HEADLAND.minSpacing, WAITING.minSpacing (15) |
| waiting.chopperClearance | 15 m | HarvestOperation.chopperClearance |
| sim.dt | 0.05 s | UnloaderDriver.dt (and replanSteps should become seconds) |
| priority order (new) | chopper > full to silo > at the pipe > called > to park | replaces UnloaderDriver PRIORITY, StuckWatch.CHOPPER and HarvestOperation inline ranks |

## Legend

Mechanism: M1 = UnloaderDriver yieldOnField (patience, back off), M2 = NarrowPassages, M3 = keepOutOfOncoming,
M4 = makeRoom / roomWanted, M5 = StuckWatch / clearWayFor, M6 = makeWaySide, M7 = FieldCoordinator hold,
M8 = closeInClearance; escort = escort geometry, dispatch, planning = path planning / following, parking,
physical = vehicle size, turning radius, speed; other.

Not counted (no tuning in them): epsilons (1e-12 .. 1e-3), hash offsets (50000, 100000, 65536), unit
conversion 3.6, math factors (2 in sqrt(2·a·d), halves, 2π), Lua indices and loop bounds, STOP command literals,
plain copies (`or 0`, `or 1` defaults of missing fields).

## harvest/ChopperEscort.lua (DEFAULTS, 50-105)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 1 | 50 | pipeLateral | 7.0 | m | chopper centre to unloader centre beside it while unloading | escort | KEEP-BEHAVIOUR | basis of contestLateral 19 (7+5+7) |
| 2 | 51 | alongOffset | -2.0 | m | unloader centre along the chopper (negative = behind) | escort | KEEP-BEHAVIOUR | |
| 3 | 52 | lookahead | 3.0 | s | horizon of the predicted sideways drift of a steering chopper | escort | UNCLEAR | "yield to a steering chopper": the reservation of the chopper's way for the next seconds is the same idea |
| 4 | 53 | turnDeadband | 0.005 | rad/s | steering below this is noise | escort | KEEP-BEHAVIOUR | |
| 5 | 54 | minSpeed | 0.1 | m/s | slower chopper cannot sweep sideways | escort | KEEP-BEHAVIOUR | same 0.1 m/s "standing" threshold inline in HarvestOperation 402/494, ApproachStrategies |
| 6 | 55 | minYield | 1.5 | m | extra side room as soon as the chopper steers towards it | escort | UNCLEAR | see #3 |
| 7 | 56 | yieldGain | 1.0 | m/m | extra room per m predicted drift | escort | UNCLEAR | see #3 |
| 8 | 57 | maxYield | 5.0 | m | more than this: fall back behind | escort | UNCLEAR | see #3; 7 + 2.5 + 5 = 14.5 m beside breaks contestLateral |
| 9 | 58 | headlandDistance | 25.0 | m | start giving room this far before the headland | escort | KEEP-BEHAVIOUR | |
| 10 | 59 | headlandExtraLateral | 2.5 | m | extra side distance near the headland | escort | KEEP-BEHAVIOUR | |
| 11 | 60 | headlandDropBack | 4.0 | m | drop back near the headland | escort | KEEP-BEHAVIOUR | |
| 12 | 61 | followDistance | 12.0 | m | centre to centre behind the chopper (turn, fallBack) | escort | KEEP-BEHAVIOUR | = pipeApproachBacks[1] 12 |
| 13 | 62 | diagonalLateral | 4.0 | m | sideways while waiting diagonally behind | escort | KEEP-BEHAVIOUR | |
| 14 | 63 | rejoinLateralShare | 0.8 | share | share of side distance reached before moving forward | escort | KEEP-BEHAVIOUR | |
| 15 | 64 | rejoinBehind | 3.0 | m | rejoin only this far behind its place | escort | KEEP-BEHAVIOUR | |
| 16 | 67 | rejoinSpeed | 2.0 | m/s | min speed moving out toward a waiting chopper | escort | KEEP-BEHAVIOUR | |
| 17 | 69 | behindMinGap | 3.0 | m | chopper rear to unloader front, standing | escort | KEEP-BEHAVIOUR | |
| 18 | 70 | behindGapTime | 0.8 | s | extra gap per m/s chopper speed | escort | KEEP-BEHAVIOUR | |
| 19 | 71 | pipeReach | 10.0 | m | chopper rear to the front of the loading area the pipe reaches | escort | KEEP-BEHAVIOUR | pipe reach behind |
| 20 | 72 | unloaderLoadOffset | 5.0 | m | unloader front to front of its loading area | physical | KEEP-PHYSICAL | |
| 21 | 73 | harvesterRearOffset | 4.5 | m | chopper centre to its rear | physical | KEEP-PHYSICAL | contradicts HarvestOperation.chopperRear 4 |
| 22 | 74 | unloaderFrontOffset | 2.5 | m | unloader centre to its front | physical | KEEP-PHYSICAL | contradicts unloaderFront 4 / rear 12 (16 m rig) |
| 23 | 75 | behindHarvesterMaxSpeed | 10/3.6 | m/s | chopper speed limit with the unloader behind | escort | KEEP-BEHAVIOUR | |
| 24 | 76 | behindLateral | 0.0 | m | wanted side offset behind | escort | KEEP-BEHAVIOUR | |
| 25 | 77 | workingWidth | 7.5 | m | width of the cut lane (header) | physical | KEEP-PHYSICAL | = 2 x HarvestOperation.chopperHalfWidth |
| 26 | 78 | unloaderWidth | 3.0 | m | unloader width | physical | MERGE | -> UnloaderNavigator.width |
| 27 | 80 | catchUpGain | 0.5 | 1/s | speed change per m of along error | escort | KEEP-BEHAVIOUR | HarvestTeam.standbyCatchUpGain merges into it |
| 28 | 81 | approachDeceleration | 2.0 | m/s^2 | catch up only as fast as it can brake | escort | KEEP-BEHAVIOUR | HarvestTeam.standbyDeceleration merges into it; PathFollower/FieldCoordinator use 1.0 |
| 29 | 82 | maxFieldSpeed | 40/3.6 | m/s | top speed of the escort on the field | physical | UNCLEAR | 40 km/h is the road value; field ways plan at 15 km/h |
| 30 | 84 | awaySpeed | 10/3.6 | m/s | max speed while driving away from the chopper | escort | KEEP-BEHAVIOUR | |
| 31 | 85 | awayCos | -0.3 | cos | "driving away" threshold | escort | KEEP-BEHAVIOUR | |
| 32 | 86 | awayMinDistance | 10.0 | m | closer than this direction does not matter | escort | KEEP-BEHAVIOUR | |
| 33 | 87 | maxDistance | 50.0 | m | beyond this any direction away counts | escort | KEEP-BEHAVIOUR | the agreed "max 50 m away"; never reached, escortLeash is 30 |
| 34 | 89 | aimLead | 6.0 | m | steer to a point this far ahead of the target | escort | KEEP-BEHAVIOUR | steering tuning |
| 35 | 90 | trailLookahead | 6.0 | m | pursuit point on the chopper's track | escort | KEEP-BEHAVIOUR | also read by HarvestTeam 772/815 |
| 36 | 92 | pipeReachMinLateral | 4.0 | m | pipe reaches from this far beside | escort | MERGE | -> HarvestTeam.pipeBesideLateral[1] (already passed in) |
| 37 | 93 | pipeReachMaxLateral | 12.5 | m | ... up to this far | escort | MERGE | -> HarvestTeam.pipeBesideLateral[2] |
| 38 | 94 | closeInMargin | 1.5 | m | aim this far inside the pipe's reach | escort | KEEP-BEHAVIOUR | closeIn manoeuvre (not the clearance rule) |
| 39 | 95 | closeInAhead | 4.0 | m | aim at most this far ahead of its place | escort | KEEP-BEHAVIOUR | |
| 40 | 96 | closeInSpeed | 2.0 | m/s | closing in / backing up first | escort | KEEP-BEHAVIOUR | |
| 41 | 97 | closeInBehind | 3.0 | m | starts closing in at most this far behind | escort | KEEP-BEHAVIOUR | |
| 42 | 99 | closeInRange | 12.0 | m | goes on up to this far behind/ahead | escort | KEEP-BEHAVIOUR | |
| 43 | 100 | closeInBackMargin | 2.0 | m | backs up at most this far inside closeInRange | escort | KEEP-BEHAVIOUR | |
| 44 | 101 | closeInMinLateral | 3.0 | m | closer to the chopper's line counts as behind | escort | KEEP-BEHAVIOUR | |
| 45 | 102 | closeInMaxLateral | 30.0 | m | further out it is still coming | escort | KEEP-BEHAVIOUR | = escortLeash 30 |
| 46 | 103 | closeInMaxHarvesterSpeed | 0.3 | m/s | faster chopper takes it in while driving | escort | KEEP-BEHAVIOUR | |
| 47 | 104 | unloaderTurningRadius | 6.0 | m | full lock of the unloader | physical | MERGE | -> UnloaderNavigator.turningRadius |
| 48 | 105 | closeInRadiusFactor | 1.25 | factor | swing-in arc at least this much wider than full lock | escort | KEEP-BEHAVIOUR | |

No further tuned inline numbers in ChopperEscort (only clamps at 0).

## harvest/HarvestTeam.lua (DEFAULTS, 50-88; inline)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 49 | 50 | unloaderTurningRadius | 6 | m | unloader rig full lock | physical | MERGE | -> UnloaderNavigator.turningRadius |
| 50 | 51 | unloaderHalfWidth | 1.5 | m | own turn keeps this far inside the allowed area | physical | MERGE | -> width / 2 |
| 51 | 52 | ownTurnSpeed | 10/3.6 | m/s | unloader's own turn / corner speed | escort | KEEP-BEHAVIOUR | |
| 52 | 53 | unloaderMaxLateralAcceleration | 2.0 | m/s^2 | slows where it steers hard | physical | KEEP-PHYSICAL | |
| 53 | 54 | yieldDistance | 6 | m | own turn stops this close to the turning chopper ahead | other | REMOVE | unloader yields to chopper = reservation (chopper first); name clash with UnloaderDriver.yieldDistance 12; = turning radius |
| 54 | 55 | yieldHold | 1.5 | s | escort keeps the strongest steering of this window | escort | KEEP-BEHAVIOUR | user: no mode change without a reason |
| 55 | 58 | waitingClearance | 5 | m | own turn keeps this far from where the chopper waits | escort | KEEP-BEHAVIOUR | |
| 56 | 59 | waitingStretch | 3 | m | chopper rolls on this far while stopping | escort | KEEP-BEHAVIOUR | |
| 57 | 60 | freeSideCheckAlong | {-5,0,5} | m | where the chopper's sides are checked for harvested | escort | KEEP-BEHAVIOUR | |
| 58 | 61 | cornerClearance | 8 | m | wait pose this far from the chopper's corner path | escort | KEEP-BEHAVIOUR | |
| 59 | 62 | cornerWaitBack | 1 | m | straight before its turn-in | escort | KEEP-BEHAVIOUR | |
| 60 | 63 | cornerPrepareDistance | 15 | m | pull out this far before the corner turn | escort | KEEP-BEHAVIOUR | |
| 61 | 64 | cornerPathClearance | 6 | m | pulling out keeps this far from the chopper's turn | escort | KEEP-BEHAVIOUR | |
| 62 | 66 | pipeBesideAlong | {-9,4} | m | pipe reach beside, along | escort | KEEP-BEHAVIOUR | pipe reach |
| 63 | 67 | pipeBesideLateral | {4,12.5} | m | pipe reach beside, across | escort | KEEP-BEHAVIOUR | pipe reach |
| 64 | 68 | pipeBehindAlong | {-17,-7} | m | pipe reach behind, along | escort | KEEP-BEHAVIOUR | pipe reach |
| 65 | 69 | pipeBehindLateral | 3.5 | m | pipe reach behind, across | escort | KEEP-BEHAVIOUR | pipe reach |
| 66 | 71 | openingDistance | 25 | m | chopper may harvest alone at its start | dispatch | KEEP-BEHAVIOUR | |
| 67 | 72 | creepSpeed | 0.5 | m/s | chopper creeps on for an unloader right behind it | escort | KEEP-BEHAVIOUR | |
| 68 | 73 | pipeGapAllowance | 2 | m | chopper harvests at most this far without unloader in reach | escort | KEEP-BEHAVIOUR | agreed |
| 69 | 74 | besideSlack | 3 | m | place beside may be further on after a corner | escort | KEEP-BEHAVIOUR | inline steps {0,1,2,3} at 223 duplicate it |
| 70 | 75 | needsRoomBehind | 20 | m | unloader this close behind: chopper creeps | escort | KEEP-BEHAVIOUR | |
| 71 | 76 | needsRoomLateral | 10 | m | ... and this close to its line | escort | KEEP-BEHAVIOUR | |
| 72 | 77 | pipeLagTolerance | 5 | m | (dead: never read) | other | REMOVE | dead |
| 73 | 78 | catchingUpSpeed | 0.1 | m/s | (dead: never read) | other | REMOVE | dead |
| 74 | 79 | closeInClearance | 25 | m | closeIn only this far from another team's chopper | M8 | REMOVE | |
| 75 | 80 | standbyDistance | 20 | m | next unloader waits this far back on the track | dispatch | KEEP-BEHAVIOUR | |
| 76 | 81 | minUnloaderGap | 15 | m | next unloader at least this far behind the active one | dispatch | KEEP-BEHAVIOUR | |
| 77 | 82 | standbyTrackTolerance | 2.5 | m | further off the track needs a planned way | dispatch | KEEP-BEHAVIOUR | |
| 78 | 83 | standbyMaxBack | 700 | m | how far back on the track it still follows | dispatch | MERGE | -> HarvesterTrail.maxLength 700 |
| 79 | 86 | standbyMaxSpeed | 20/3.6 | m/s | catching up on the track | physical | KEEP-BEHAVIOUR | field speed 15 km/h elsewhere |
| 80 | 87 | standbyCatchUpGain | 0.5 | 1/s | speed change per m behind | escort | MERGE | -> ChopperEscort.catchUpGain |
| 81 | 88 | standbyDeceleration | 2.0 | m/s^2 | catch up only as fast as it can brake | escort | MERGE | -> ChopperEscort.approachDeceleration |
| 82 | 185 | (inline) start area | 9 (=3^2) | m | planCorner: 3 m round its start always allowed | escort | KEEP-BEHAVIOUR | |
| 83 | 223 | (inline) {0,1,2,3} | 0..3 | m | steps of besideSlack | escort | MERGE | -> besideSlack (hard-coded up to 3) |
| 84 | 266 | (inline) r/2, r | 3, 6 | m | own-turn start extensions | planning | KEEP-BEHAVIOUR | derived from turning radius |
| 85 | 314/318 | (inline) 100 x 0.5 | 50 | m | search back for the corner wait pose | escort | KEEP-BEHAVIOUR | |
| 86 | 491/590 | (inline) 0.9 * R | 0.9 | factor | full-lock aim point when target is behind | escort | KEEP-BEHAVIOUR | twice, same value |
| 87 | 724 | (inline) 0.5 | 0.5 | m | track shorter than this has no direction | escort | KEEP-BEHAVIOUR | |
| 88 | 790 | (inline) s0 + 1 | 1 | m | closest course point may be 1 m ahead of progress | dispatch | KEEP-BEHAVIOUR | |
| 89 | 835 | (inline) cos default | 0.7 | cos | faces along course | escort | MERGE | -> UnloaderDriver.trackHeadingCos |

## harvest/UnloaderDriver.lua (DEFAULTS, 54-99; inline)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 90 | 54 | emptyFill | 0.05 | share | counts as empty | dispatch | MERGE | -> FieldLogistics.emptyFill |
| 91 | 55 | replanDelay | 2.0 | s | (dead: never read; replanSteps is used) | other | REMOVE | dead |
| 92 | 56 | replanSteps | 40 | updates | wait after a failed plan, doubled per failure | planning | KEEP-BEHAVIOUR | counted in updates (2 s only at 20 Hz) |
| 93 | 57 | maxReplanSteps | 200 | updates | cap of the above | planning | KEEP-BEHAVIOUR | |
| 94 | 58 | yieldDistance | 12 | m | stops for a vehicle this close ahead | M1 | REMOVE | reservation horizon replaces it |
| 95 | 59 | yieldHalfWidth | 3.5 | m | box half width for a leg without path | M1 | REMOVE | |
| 96 | 60 | yieldClearance | 5 | m | other vehicle this close to its way | M1 | KEEP-BEHAVIOUR | the agreed 5 m unloader-to-unloader limit: becomes the reservation's minimum gap |
| 97 | 61 | yieldFront | 4 | m | tractor front ahead of the pose | M1 | MERGE | -> HarvestOperation.unloaderFront 4 |
| 98 | 63 | patience | 3 | s | stands this long before giving way | M1 | REMOVE | equals StuckWatch.stuckTime |
| 99 | 64 | movingSpeed | 0.3 | m/s | counts as moving | M1 | REMOVE | |
| 100 | 65 | avoidRadius | 3.5 | m | obstacle circle round the one it gives way to | M1 | REMOVE | = HarvestOperation.obstacleRadius |
| 101 | 67 | avoidTime | 30 | s | keeps avoiding that place | M1 | REMOVE | |
| 102 | 68 | backOffDistance | 6 | m | backs off when no way round | M1 | REMOVE | = turning radius |
| 103 | 69 | backOffSpeed | 1.5 | m/s | backing-off speed | M1 | MERGE | -> UnloaderNavigator.reverseSpeed (the resolve plan backs up at it) |
| 104 | 70 | backOffClearance | 2 | m | rear end that must be drivable too | M1 | REMOVE | |
| 105 | 71 | dt | 0.05 | s | update step when none is given | other | KEEP-BEHAVIOUR | |
| 106 | 72 | trackHeadingCos | 0.7 | cos | on the track only facing along it (45 deg) | escort | KEEP-BEHAVIOUR | canonical for the inline 0.7s |
| 107 | 73 | parkSpeed | 8/3.6 | m/s | on the car park's way out | parking | KEEP-BEHAVIOUR | |
| 108 | 74 | passageAsk | 40 | m | asks for a narrow passage this far before it | M2 | REMOVE | |
| 109 | 75 | passageWait | 20 | m | waits this far before it | M2 | REMOVE | also M3 reach |
| 110 | 77 | escortLeash | 30 | m | escort steers only this close to the chopper | escort | KEEP-BEHAVIOUR | < ChopperEscort.maxDistance 50 |
| 111 | 79 | escortMaxAhead | 5 | m | takes over at the pipe only from behind (beside at most this far ahead) | escort | KEEP-BEHAVIOUR | |
| 112 | 81 | makeRoomBack | 25 | m | backs up this far behind its chopper to make room | M4 | REMOVE | > standbyDistance 20 |
| 113 | 82 | pipeApproachBacks | {12,20,30,45} | m | targets behind the chopper for the pipe unloader | dispatch | KEEP-BEHAVIOUR | |
| 114 | 83 | approach | "behindChopper" | - | approach strategy | dispatch | KEEP-BEHAVIOUR | |
| 115 | 85 | replanCheck | 1 | s | how often a stale target is checked | planning | KEEP-BEHAVIOUR | |
| 116 | 86 | replanStale | 40 | m | target moved this far: stale | planning | KEEP-BEHAVIOUR | |
| 117 | 87 | replanMinLeft | 30 | m | no replan this close to the target | planning | KEEP-BEHAVIOUR | |
| 118 | 88 | replanLock | 8 | s | no replan again within this time | planning | KEEP-BEHAVIOUR | |
| 119 | 89 | entryStep | 10 | m | spacing of track entry points | planning | KEEP-BEHAVIOUR | |
| 120 | 90 | entryTries | 3 | count | entries it plans to | planning | KEEP-BEHAVIOUR | name clash: UnloaderNavigator.entryTries 4 (other meaning) |
| 121 | 91 | entryAhead | 400 | m | course ahead it may get onto | planning | KEEP-BEHAVIOUR | |
| 122 | 92 | entrySpeedShare | 0.5 | share | share of chopper speed for points ahead | planning | KEEP-BEHAVIOUR | |
| 123 | 93 | standbyApproachBacks | {20,30,45,60} | m | targets for the next unloader | dispatch | KEEP-BEHAVIOUR | first = standbyDistance 20 |
| 124 | 94 | clearDistance | 8 | m | moves away from a stuck vehicle | M5 | REMOVE | = backOffDistance + backOffClearance |
| 125 | 95 | clearWait | 5 | s | then stands to let it pass | M5 | REMOVE | |
| 126 | 96 | meetLead | 15 | m | at the meeting point this far before the chopper | dispatch | KEEP-BEHAVIOUR | |
| 127 | 97 | meetTurnMargin | 20 | m | no meeting point this close to the next turn | dispatch | KEEP-BEHAVIOUR | |
| 128 | 98 | pipeCreepSpeed | 1.0 | m/s | creeps along the track to straighten up | escort | KEEP-BEHAVIOUR | |
| 129 | 99 | pipeCreepMin | 9 | m | ... down to this far behind the chopper | escort | KEEP-BEHAVIOUR | |
| 130 | 126 | (inline) PRIORITY | toSilo 3, approaching 2, toWaiting 1 | rank | standoff / passage priority | M1 | MERGE | -> one central priority order; differs from StuckWatch ranks (escort/following = 0 here) |
| 131 | 162 | (inline) {-1.5,0,1.5} | 1.5 | m | width samples for clearWayFor | M5 | REMOVE | |
| 132 | 267 | (inline) <= 9 | 3 | m | avoided vehicle still there | M1 | REMOVE | |
| 133 | 282-283 | (inline) -2.5 / 0.5 | 2.5, 0.5 | m | shrink of avoid circle / min radius | M1 | REMOVE | |
| 134 | 327 | (inline) > 9 | 3 | m | still in its bay for fromBay | parking | KEEP-BEHAVIOUR | |
| 135 | 385 | (inline) step 2 | 2 | m | scan step for oncoming | M3 | REMOVE | |
| 136 | 405 | (inline) localZ -5 | 5 | m | aim while backing out of a cut | M3 | REMOVE | |
| 137 | 423/428 | (inline) - 0.5 | 0.5 | m | slack of the "closer than now" rule | M1 | REMOVE | |
| 138 | 512 | (inline) 2 x patience | 2 | factor | the higher priority waits longer | M1 | REMOVE | |
| 139 | 514 | (inline) patience / 3 | 1/3 | factor | already giving way: on with it | M1 | REMOVE | |
| 140 | 519 | (inline) avoidRadius + 2.5 | 2.5 | m | too close to plan round: back off first | M1 | REMOVE | |
| 141 | 552 | (inline) {-1.5,0,1.5} | 1.5 | m | width samples for back-off | M1 | REMOVE | |
| 142 | 598/600 | (inline) localZ +-5 | 5 | m | aim while backing off / clearing | M1 | REMOVE | |
| 143 | 787 | (inline) 0.95 | 0.95 | share | "full" vs "chopper done" in the log reason | other | MERGE | -> FieldLogistics.fullFill / handoverFill (log text only) |
| 144 | 884 | (inline) 8 | 8 | m | standby counts as in place within this | dispatch | KEEP-BEHAVIOUR | |

## harvest/UnloaderNavigator.lua (DEFAULTS, 44-75; inline)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 145 | 44 | fieldSpeed | 15/3.6 | m/s | across the field | physical | KEEP-BEHAVIOUR | canonical field speed |
| 146 | 45 | roadSpeed | 40/3.6 | m/s | road, for eta | physical | KEEP-BEHAVIOUR | agreed 40 km/h |
| 147 | 46 | turningRadius | 6 | m | unloader full lock | physical | KEEP-PHYSICAL | canonical |
| 148 | 47 | width | 3 | m | unloader width | physical | KEEP-PHYSICAL | canonical |
| 149 | 48 | cellSize | 2 | m | flood grid | planning | MERGE | -> FieldPathPlanner.cellSize |
| 150 | 49 | crossingPenalty | 2 | s | onto the far lane | planning | KEEP-BEHAVIOUR | |
| 151 | 50 | turnRoundPenalty | 10 | s | turning round onto the other lane | planning | KEEP-BEHAVIOUR | |
| 152 | 51 | entryTries | 4 | count | road entries tried per `ahead` | planning | KEEP-BEHAVIOUR | |
| 153 | 52 | entrySpacing | 20 | m | entries at least this far apart | planning | KEEP-BEHAVIOUR | |
| 154 | 53 | onRoadDistance | 3 | m | this close to a lane node: on the road | planning | KEEP-BEHAVIOUR | its comment sits at line 55 |
| 155 | 54 | aheads | {10,20,35,60} | m | onto / off a lane only this far ahead / before | planning | KEEP-BEHAVIOUR | |
| 156 | 56 | etaDetour | 1.3 | factor | straight line times this for eta | planning | KEEP-BEHAVIOUR | |
| 157 | 57 | escapeRadius | 20 | m | may leave standing crop this far | planning | KEEP-BEHAVIOUR | |
| 158 | 58 | reverseSpeed | 1.5 | m/s | backing up (reverseTo, backOut) | physical | KEEP-BEHAVIOUR | canonical reverse speed |
| 159 | 59 | maxTripOptions | 3 | count | ways tried per tripTo | planning | KEEP-BEHAVIOUR | |
| 160 | 61 | turnSpeed | 1.0 | m/s | while turning round | planning | KEEP-BEHAVIOUR | |
| 161 | 62 | turnSlack | 30 | s | slower than this: turn round | planning | KEEP-BEHAVIOUR | |
| 162 | 63 | turnTries | 3 | count | turning manoeuvres planned on from | planning | KEEP-BEHAVIOUR | |
| 163 | 64 | nearRoad | 40 | m | road band only this close to on/off point | planning | KEEP-BEHAVIOUR | |
| 164 | 65 | mergeDistance | 12 | m | waits this far before getting onto the road | other | UNCLEAR | a 9th yield rule (field -> road), not in the list of 8 |
| 165 | 66 | mergeBehind | 40 | m | for vehicles coming up to this far | other | UNCLEAR | > trafficRadius 30: partly never seen |
| 166 | 67 | mergeAhead | 15 | m | or this close beyond the entry on its lane | other | UNCLEAR | (15 m = the road gap?) |
| 167 | 68 | failSkip | 3 | count | identical failed requests skipped | planning | KEEP-BEHAVIOUR | |
| 168 | 69 | turnTime | 40 | s | estimate for a 3-point turn | planning | KEEP-BEHAVIOUR | |
| 169 | 70 | spotSlack | 20 | m | a waiting spot may be missed by | parking | KEEP-BEHAVIOUR | |
| 170 | 71 | detourFactor | 2 | factor | way off the field > this x straight: detour | planning | KEEP-BEHAVIOUR | |
| 171 | 72 | narrowHalfWidth | 4.5 | m | neither side drivable this far: narrow | M2 | REMOVE | with outside-in lands every row has a free side |
| 172 | 74 | backOutBeyond | 12 | m | backs on beyond a narrow stretch | M2 | REMOVE | back-out becomes part of the wait-for plan, if any |
| 173 | 75 | backOutMax | 400 | m | backs out at most this far | M2 | REMOVE | |
| 174 | 81 | (inline) {-1.5,0,1.5} | 1.5 | m | standsFree width samples | physical | MERGE | -> width / 2 |
| 175 | 131 | (inline) cell 8 | 8 | m | obstacle grid cell | other | KEEP-BEHAVIOUR | performance |
| 176 | 187/496/500 | (inline) 0.7 | 0.7 | cos | heading along a lane | planning | MERGE | -> trackHeadingCos (one heading tolerance) |
| 177 | 212 | (inline) memos[5] = nil | 4 | count | flood memo cache size | other | KEEP-BEHAVIOUR | performance |
| 178 | 258 | (inline) box 1 m..2R deep, +-3R wide | 1, 2, 3 | m, factor | no flood behind the start | planning | MERGE | -> FieldPathPlanner withWalls (2R deep, +-R wide): two different boxes |
| 179 | 282/419 | (inline) -0.5 | -0.5 | cos | lane runs the other way | planning | KEEP-BEHAVIOUR | |
| 180 | 387/393 | (inline) 5 | 5 | m | lane-node grid cell | other | KEEP-BEHAVIOUR | performance |
| 181 | 496 | (inline) 6 | 6 | m | both lanes of the entry (road merge) | other | UNCLEAR | road merge |
| 182 | 497 | (inline) 0.5 | 0.5 | m/s | a road vehicle faster than this is coming | other | UNCLEAR | road merge |
| 183 | 499 | (inline) -1 / 2.5 | 1, 2.5 | m | beyond-entry window, lane half width | other | UNCLEAR | road merge |
| 184 | 555 | (inline) 3 | 3 | m | tractor front checked in placeFree | physical | MERGE | -> unloaderFront 4 (3 vs 4) |
| 185 | 566-570 | (inline) turn angles | {90,90},{60,60},{45,90},{90,45},{60,120},{120,60}; {90,135,180} | deg | 3-point turn / backing-round variants | planning | KEEP-BEHAVIOUR | |
| 186 | 574/698 | (inline) width/2 + 0.25 | 0.25 | m | margin beside the vehicle | planning | MERGE | -> FieldPathPlanner.margin |
| 187 | 579 | (inline) step 0.25 | 0.25 | m | manoeuvre sampling | planning | KEEP-BEHAVIOUR | |
| 188 | 699 | (inline) step 0.5 | 0.5 | m | back-out sampling | M2 | REMOVE | |
| 189 | 705 | (inline) 2 | 2 | m | rear must be drivable when backing out | M2 | REMOVE | |
| 190 | 746 | (inline) 60 | 60 | m | silo estimate: onto the road within this | planning | KEEP-BEHAVIOUR | |

## harvest/HarvestOperation.lua (DEFAULTS, 45-74; module, 138-142; inline)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 191 | 45 | stripWidth | 5 | m | strip between field edge and road | physical | KEEP-PHYSICAL | canonical (field fact) |
| 192 | 46 | waitingSpacing | 20 | m | between waiting unloaders | parking | KEEP-BEHAVIOUR | canonical; WAITING_DEFAULTS has 15 |
| 193 | 47 | obstacleRadius | 3.5 | m | waiting unloader kept clear in planning | parking | KEEP-BEHAVIOUR | = avoidRadius 3.5 |
| 194 | 49 | chopperClearance | 15 | m | waiting spot on headland to working chopper | parking | KEEP-BEHAVIOUR | |
| 195 | 50 | chopperFront | 6.2 | m | header ahead of the chopper's pose | physical | KEEP-PHYSICAL | |
| 196 | 51 | chopperRear | 4 | m | body behind the pose | physical | KEEP-PHYSICAL | vs harvesterRearOffset 4.5 |
| 197 | 52 | chopperHalfWidth | 3.75 | m | half header width (dead: only a test reads it) | physical | MERGE | -> workingWidth / 2 |
| 198 | 54 | chopperPlanRadius | 7 | m | standing chopper as planning obstacle | planning | KEEP-BEHAVIOUR | |
| 199 | 56 | chopperYieldClearance | 8.5 | m | unloader stops for a chopper this close to its way | M1 | REMOVE | |
| 200 | 58 | chopperObstacleRadius | 7 | m | avoid circle when giving way to a chopper | M1 | REMOVE | = chopperPlanRadius 7 |
| 201 | 60 | ringGap | 40 | m | gap between choppers on the headland rings | M7 | KEEP-BEHAVIOUR | user: "the one rule"; FieldCoordinator.minGap default 25 |
| 202 | 61 | contestMargin | 15 | m | contestAlong = ringGap - this | M7 | UNCLEAR | side blocking by other choppers |
| 203 | 62 | trafficRadius | 30 | m | unloader learns vehicles this close | M1 | REMOVE | spatial index of the old traffic entries |
| 204 | 63 | lotCornerClearance | 10 | m | field lot to headland at the corners | parking | KEEP-BEHAVIOUR | |
| 205 | 64 | lotCheckEvery | 5 | s | how often the field lot is checked | parking | KEEP-BEHAVIOUR | |
| 206 | 65 | lotExitBefore | 2 | m | bay way out ends this far before the road | parking | KEEP-BEHAVIOUR | |
| 207 | 66 | unloaderFront | 4 | m | tractor+wagon ahead of the pose | physical | KEEP-PHYSICAL | canonical |
| 208 | 67 | unloaderRear | 12 | m | behind the pose | physical | KEEP-PHYSICAL | canonical |
| 209 | 68 | parkedClearance | 3.5 | m | drivers give way to a parked unloader this close | M1 | REMOVE | below the agreed 5 m (deliberate, measured) |
| 210 | 71 | parkedRadius | 2 | m | circles along a parked unloader | parking | KEEP-BEHAVIOUR | |
| 211 | 74 | parking | true | bool | car park on | parking | KEEP-BEHAVIOUR | |
| 212 | 138 | maxEvents | 50000 | count | event log cap | other | KEEP-BEHAVIOUR | |
| 213 | 140 | makeWayBehind | 40 | m | other team's unloader this far behind | M6 | REMOVE | |
| 214 | 141 | makeWayAcross | 4 | m | ... and this close across | M6 | REMOVE | |
| 215 | 142 | makeWayPassed | 10 | m | kept until it is this far ahead | M6 | REMOVE | |
| 216 | 167 | (inline) 0.7 | 0.7 | cos | same way | M6 | REMOVE | |
| 217 | 172 | (inline) speed > 1 | 1 | m/s | the other one is moving | M6 | REMOVE | |
| 218 | 214 | (inline) 0.9 | 0.9 | share | lot edge: at least 0.9 of the longest edge | parking | KEEP-BEHAVIOUR | |
| 219 | 257 | (inline) or 6 | 6 | m | fallback turning radius | physical | MERGE | -> turningRadius |
| 220 | 271 | (inline) 0.5 | 0.5 | m | exit path point counts as inside the field | parking | KEEP-BEHAVIOUR | |
| 221 | 273 | (inline) {-1.5,0,1.5} | 1.5 | m | width samples of the lot exit | physical | MERGE | -> width / 2 |
| 222 | 402 | (inline) < 0.1 | 0.1 | m/s | chopper standing: makeRoom allowed | M4 | REMOVE | |
| 223 | 424 | (inline) > 0.1 | 0.1 | m/s | command "wants to drive" | M5 | REMOVE | |
| 224 | 438 | (inline) ranks | 3 / 2.5 / 2 / 1 | rank | StuckWatch rank: toSilo, active called, called, other | M5 | MERGE | -> one central priority order |
| 225 | 494 | (inline) < 0.1 | 0.1 | m/s | chopper standing: planning obstacle | planning | MERGE | -> standingSpeed (ChopperEscort.minSpeed 0.1) |

## harvest/FieldLogistics.lua (DEFAULTS 34-40, WAITING 378-379, HEADLAND 525-530, PREDICTION 625; inline)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 226 | 34 | emptyFill | 0.05 | share | counts as empty | dispatch | KEEP-BEHAVIOUR | canonical (3 copies) |
| 227 | 35 | waitForActiveInPosition | true | bool | chopper waits while its active unloader is not in position | dispatch | KEEP-BEHAVIOUR | |
| 228 | 36 | fullFill | 0.999 | share | counts as full | dispatch | KEEP-BEHAVIOUR | |
| 229 | 38 | etaBudget | 2 | count/update | eta estimates per update | dispatch | KEEP-BEHAVIOUR | |
| 230 | 39 | choiceShare | 0.37 | share | the 37 % rule | dispatch | KEEP-BEHAVIOUR | agreed |
| 231 | 40 | etaRefreshUpdates | 100 | updates | re-estimate a kept choice | dispatch | KEEP-BEHAVIOUR | |
| 232 | 378 | WAITING.stripWidth | 5 | m | strip width | physical | MERGE | -> HarvestOperation.stripWidth |
| 233 | 379 | WAITING.minSpacing | 15 | m | between waiting unloaders in the strip | parking | MERGE | -> waitingSpacing (15 vs 20) |
| 234 | 525 | HEADLAND.inset | 6 | m | spot this far into the field | parking | KEEP-BEHAVIOUR | |
| 235 | 527 | HEADLAND.minSpacing | 20 | m | between waiting unloaders on the headland | parking | MERGE | -> waitingSpacing |
| 236 | 528 | HEADLAND.length | 16 | m | harvested length round the spot | physical | MERGE | -> unloaderFront + unloaderRear (16) |
| 237 | 529 | HEADLAND.sampleStep | 1 | m | check step along the edge | parking | KEEP-BEHAVIOUR | |
| 238 | 530 | HEADLAND.depthStep | 2 | m | check step across | parking | KEEP-BEHAVIOUR | |
| 239 | 548 | (inline) inset + 4 | 4 | m | default headland depth | parking | UNCLEAR | comment says 4.5 m headland; caller passes headlandWidth |
| 240 | 597 | (inline) 0.5 | 0.5 | m | first depth sample | parking | KEEP-BEHAVIOUR | |
| 241 | 625 | PREDICTION.eta | 30 | s | assumed time of a waiting unloader to the chopper | dispatch | KEEP-BEHAVIOUR | |

## harvest/UnloaderCoordinator.lua (DEFAULTS, 23-31)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 242 | 23 | emptyFill | 0.05 | share | counts as empty | dispatch | MERGE | -> FieldLogistics.emptyFill |
| 243 | 24 | handoverFill | 0.98 | share | hand over from here | dispatch | KEEP-BEHAVIOUR | |
| 244 | 25 | reserve | 0.10 | share | replacement there while this much room left | dispatch | KEEP-BEHAVIOUR | |
| 245 | 26 | yieldSafetyFactor | 2 | factor | crop yield may be this much higher (not traffic) | dispatch | KEEP-BEHAVIOUR | |
| 246 | 27 | prepTime | 10.0 | s | catch up and settle in | dispatch | KEEP-BEHAVIOUR | |
| 247 | 28 | fallbackCallFill | 0.7 | share | call at this fill without a fill rate | dispatch | KEEP-BEHAVIOUR | |
| 248 | 29 | callAtFill | nil | share | call at the latest at this fill (off) | dispatch | KEEP-BEHAVIOUR | |
| 249 | 30 | callBuffer | 1.2 | factor | call when the active lasts <= this x the way | dispatch | KEEP-BEHAVIOUR | |
| 250 | 31 | maxQueue | 3 | count | called besides the active one | dispatch | KEEP-BEHAVIOUR | |

## harvest/NarrowPassages.lua

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 251 | 22 | cellSize | 4 | m | passage cells | M2 | REMOVE | |

## harvest/StuckWatch.lua

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 252 | 22 | CHOPPER | 4 | rank | rank of a chopper | M5 | MERGE | -> one central priority order |
| 253 | 25 | stuckTime | 3 | s | wanting to drive without moving | M5 | UNCLEAR | the "nothing moves here" log is a user decision; could stay as a watchdog of the wait-for graph; = patience 3 |
| 254 | 26 | moveEps | 0.3 | m | less counts as not moving | M5 | UNCLEAR | as above |
| 255 | 27 | blockReach | 20 | m | blocker at most this far | M5 | REMOVE | the wait-for graph knows the blocker |

## harvest/ApproachStrategies.lua (inline only)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 256 | 164/205/245/289 | (inline) speed > 0.1 | 0.1 | m/s | chopper counts as moving | dispatch | MERGE | -> standingSpeed |
| 257 | 196 | (inline) 0.5 | 0.5 | m/s | min closing speed in the courseEntry estimate | dispatch | KEEP-BEHAVIOUR | |
| 258 | 73 | (inline) s + 1 | 1 | m | heading sample on the course | planning | KEEP-BEHAVIOUR | |

## harvest/ParkingLot.lua (DEFAULTS, 23-26; inline)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 259 | 23 | bayWidth | 4.5 | m | bay width | parking | KEEP-BEHAVIOUR | |
| 260 | 24 | bayLength | 18 | m | bay length | parking | KEEP-BEHAVIOUR | rig 16 m + 2 |
| 261 | 25 | angle | pi/4 | rad | bays to the line | parking | KEEP-BEHAVIOUR | user: 45 deg |
| 262 | 26 | setBack | 2 | m | line to nearest bay corner | parking | KEEP-BEHAVIOUR | |
| 263 | 87 | (inline) beyond default | 1 | m | exit path over the line | parking | KEEP-BEHAVIOUR | |
| 264 | 91 | (inline) step | 0.5 | m | exit path sampling | parking | KEEP-BEHAVIOUR | |
| 265 | 103 | (inline) depth + 1 | 1 | m | out of the bay before turning | parking | KEEP-BEHAVIOUR | |

## harvest/FieldCoordinator.lua (DEFAULTS, 80-89)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 266 | 80 | minGap | 25.0 | m | gap along the outer course | M7 | MERGE | -> HarvestOperation.ringGap (40 overrides it) |
| 267 | 81 | deceleration | 1.0 | m/s^2 | smooth stop at the allowed point | M7 | REMOVE | |
| 268 | 82 | sampleStep | 1.0 | m | sampling inner -> outer mapping | M7 | REMOVE | |
| 269 | 83 | searchWindow | 50.0 | m | forward search of the projection | M7 | REMOVE | |
| 270 | 84 | startTolerance | 2.0 | m | first projection tolerance | M7 | REMOVE | |
| 271 | 85 | reacquireDistance | 10.0 | m | lost progress: search the rest | M7 | REMOVE | |
| 272 | 86 | contestLateral | 19.0 | m | other chopper this close across blocks that side | M7 | UNCLEAR | also used for poseAfterTurn; 19 = 7+5+7 only for the nominal pipe place |
| 273 | 89 | contestAlong | 50.0 | m | ... and this close along | M7 | UNCLEAR | HarvestOperation sets 25 (= ringGap - contestMargin) |

Ring projection machinery (267-271) goes with the hold; it stays only if the chopper order on the rings is kept
outside the reservation.

## drive/FieldPathPlanner.lua (DEFAULTS, 68-77; module locals)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 274 | 68 | speed | 15/3.6 | m/s | cost speed | physical | MERGE | -> UnloaderNavigator.fieldSpeed |
| 275 | 69 | cellSize | 2 | m | grid nodes | planning | KEEP-BEHAVIOUR | canonical |
| 276 | 70 | sampleSpacing | 1 | m | drivability samples | planning | KEEP-BEHAVIOUR | |
| 277 | 71 | width | 3 | m | vehicle width | physical | MERGE | -> UnloaderNavigator.width |
| 278 | 72 | margin | 0.25 | m | free beside the vehicle | planning | KEEP-BEHAVIOUR | canonical |
| 279 | 74 | turningRadius | 6 | m | full lock | physical | MERGE | -> UnloaderNavigator.turningRadius |
| 280 | 75 | step | 0.5 | m | path point spacing | planning | KEEP-BEHAVIOUR | |
| 281 | 76 | padding | 30 | m | flood bounds without bounds | planning | KEEP-BEHAVIOUR | |
| 282 | 77 | maxChecks | 3000 | count | Dubins validations per plan | planning | KEEP-BEHAVIOUR | |
| 283 | 83 | UNITS / DIAGONAL_UNITS | 12 / 17 | units | integer grid costs | planning | KEEP-BEHAVIOUR | algorithm |
| 284 | 84 | BUCKETS | 256 | count | bucket queue | planning | KEEP-BEHAVIOUR | algorithm |
| 285 | 305 | (inline) seed radius 1..2 | 1, 2 | cells | start seeds | planning | KEEP-BEHAVIOUR | |
| 286 | 425 | COARSE | 8 | samples | coarse-first validation | planning | KEEP-BEHAVIOUR | algorithm |
| 287 | 586 | (inline) 2*pi*R | 2pi | factor | hop may be longer by a full turn | planning | KEEP-BEHAVIOUR | |
| 288 | 631-635 | (inline) wall box 1 m..2R, +-R | 1, 2 | m, factor | walls behind start / ahead of goal | planning | KEEP-BEHAVIOUR | navigator box is +-3R wide |
| 289 | 676 | (inline) offsets c, c/2 | 1/2 | factor | width samples | planning | KEEP-BEHAVIOUR | |

## drive/PathFollower.lua (DEFAULTS, 32-42)

| # | Line | Name | Value | Unit | Meaning | Mechanism | Verdict | Note |
|---|---|---|---|---|---|---|---|---|
| 290 | 32 | lookahead | 3.0 | m | pure pursuit lookahead | planning | KEEP-BEHAVIOUR | |
| 291 | 33 | speed | 10/3.6 | m/s | default forward speed | physical | KEEP-BEHAVIOUR | callers override with 15 km/h |
| 292 | 34 | maxReverseSpeed | 10/3.6 | m/s | default reverse speed | physical | KEEP-BEHAVIOUR | callers pass 1.5 m/s |
| 293 | 35 | deceleration | 1.0 | m/s^2 | stop at cusp / end | physical | KEEP-BEHAVIOUR | escort assumes 2.0 |
| 294 | 36 | creepSpeed | 0.3 | m/s | slowest approaching a cusp | planning | KEEP-BEHAVIOUR | |
| 295 | 37 | cuspTolerance | 0.5 | m | cusp reached | planning | KEEP-BEHAVIOUR | |
| 296 | 38 | endTolerance | 1.0 | m | end reached | planning | KEEP-BEHAVIOUR | |
| 297 | 39 | stopAtEnd | false | bool | brake to stand at the end | planning | KEEP-BEHAVIOUR | |
| 298 | 40 | stopTolerance | 0.1 | m | finished before the last point | planning | KEEP-BEHAVIOUR | |
| 299 | 41 | endLookahead | 1.0 | m | shortest lookahead on final approach | planning | KEEP-BEHAVIOUR | |
| 300 | 42 | searchDistance | 15 | m | closest point search ahead | planning | KEEP-BEHAVIOUR | |
