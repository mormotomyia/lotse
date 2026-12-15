# The bunker silo: where it stands (2026-12-15)

Branch `bunker-silo` (from `plan-in-slices`), local only, not merged, not pushed, nothing installed.
The facts of the game and the decisions: `notes/bunker-silo.md`. The behaviour: `features/bunker_silo.feature`,
`features/bunker_silo_ends.feature`.

## Decided by the user on 2026-12-15
- Only bunker silos open at both ends (drive through). A silo closed at one end is not wanted at all ("das ist dumm"):
  the Lotse refuses it before anybody sets off and says why. Backing out of a silo is gone from the lab, its tests and
  its scenarios.

## What works in the lab
- `team.SiloEnds` (mod side): is a silo open at both ends. The game has no node for an end wall; as Courseplay does, a ray
  along the silo's middle from 2 m inside each end towards the other, 2 m above the ground, `length + 2` m: a hit on the
  silo's own placeable closes the far end. `SiloEnds.rays` gives the two rays, the game part casts them, `SiloEnds.usable`
  says yes or why not. The same file (and `tests/test_silo_ends.lua`, `features/bunker_silo_ends.feature`) is in the
  branch `order-window`, byte for byte: the merge makes it one.
- `team.Bunker` (mod side): the silo from the game's inner area (three corners); lanes across (0.5 m to the walls, as many
  as the 2.5 m discharge line needs), pieces along the whole length (at most what a load covers at 8 km/h: 31 m on the
  Cargos), a round over all places (farthest in first), the speed that spreads the load, the ways in and through planned
  with `plan.Planner` a little each frame, one unloader in the silo at a time, a lane only taken when it is free (1 m to
  spare beside it, as the compactor's way is unknown).
- `team.Trips`: the silo's kind behind one function (`Trips.siloKind`: unloading trigger or bunker silo). `Trips.connect`
  refuses a silo closed at an end (`SiloEnds.usable`). With a bunker silo the way by road ends at the marker; the next one
  waits there; its turn, it drives in on its lane, tips, drives through and out of the other end, and joins the road where
  the way back from the marker has left the silo (only where it gets forwards, without a loop). The way back by road is
  planned from there.
- `traffic.Traffic`: a vehicle whose way nobody knows (`{ unknown = true }`): its body only.
- The lab (`Lab.lua`): `field.bunker` in a challenge (`open`: the world's end walls; the mod sees them only by the rays,
  `Lab.bunkerRay`); the walls are obstacles; the wagons tip at their rear at the rate of their files (Cargos 750:
  3178 l/s), where it lands is recorded (`result.bunker.drops`); the player's compactor (a chopper with its header folded,
  `compactor = { passes }`) drives to and fro in the silo, never out of it; it is polite: it does not drive into the lane
  of an unloader in the silo. Rule A is not judged for the compactor (it is the player's), only for the others towards it.
  The silo's yard (30 m round its ends) counts as road for the lab's "out of the field" check.
- Tests: `tests/test_silo_ends.lua` (4), `tests/test_bunker.lua` (14), `tests/test_bunker_silo.lua` (6: whole runs through
  the silo, and the silo closed at one end refused), `TestTraffic.testAVehicleWhoseWayNobodyKnows`. Also green with the
  modules as the mod has them (`luajit game/check/lab_in_game_lua.lua`, TEST_ONLY=test_bunker, test_silo_ends).
- Lesson 6: `challenges/l6-1-fahrsilo.json` (judged by `tests/test_bunker_silo.lua`), viewer
  `results/lektion-6-fahrsilo.html` (`luajit tools/make_viewer.lua ../results/lektion-6-fahrsilo.html l6-`).

## The game side (`game/FS25_Lotse/scripts/BunkerSilos.lua`)
- Finds the map's bunker silos (placeables with `spec_bunkerSilo` or `spec_multiBunkerSilo`) and their inner areas, the one
  by a marker, which are open at both ends (the rays of `team.SiloEnds` cast with `raycastAll`), reads the wagon's
  discharge (l/s, width, where it leaves; also into `VehicleReader`'s trailer `drop`), tips on and off as the player's
  key does. `tests/test_game_bunker.lua` (4), with the game's scripts and the user's Cargos 750.
- Checked against the game's scripts: every function it calls on a vehicle, a manager or as a global is one the game's
  scripts have or call (`test_game_code.lua`: `testItOnlyUsesWhatTheGameHas`, and `testItOnlyCallsWhatTheGamesManagersHave`
  taken over from the branch order-window by cherry-pick; its least number of calls is 5 here, 30 there: on merging
  take 30); the Cargos' discharge read by the game's paths and names (`Dischargeable:loadDischargeNode`): 3178 l/s, 2.5 m,
  6 m behind its body; `getCurrentDischargeNode` and `getDischargeState` are the game's own functions there.
- Only assumed (the engine, not in the zip of the scripts): `raycastAll` calls back before it returns and, without a
  collision mask, hits a placeable's walls (Courseplay relies on both); the values of `Dischargeable.DISCHARGE_STATE_*`
  (blank in the zip; 0, 1, 2 as in FS22) are not needed by the mod, it uses the names; `dischargeSpeedFactor` 1 in the
  check; that `setDischargeState(GROUND)` from a script while driving tips as the player's key does (the key calls just
  that); `getCanDischargeToGround` / `ToLand` / `AtPosition` are recorded in the check, not run (they need the discharge
  node's raycast and the density map).
- Built with `tools/build-lotse.ps1` (the mod as built passes the `test_game_*` tests), `dist/FS25_Lotse.zip`, not
  installed. The Luau tests with the real luau.exe (`LOTSE_LUAU`) green.

## Made up, for the lab only
- Both silos are invented next to the markers "Silage-2" (11.5 m x 45 m, open at both ends) and "Silage-1" (the game's
  large one, 11.5 m x 58 m, back wall: only to show it is refused). The network's four parallel lanes Silage-1 .. 4 look
  like drive-through silos of the user's map; which silos really are there is not known.
- The compactor's lanes and its politeness are the lab's player, not the mod.

## Not yet / open
- In the game nothing calls `Lotse.BunkerSilos` yet but `VehicleReader`: the crews (Trips with the marker's silo, its
  `hitsItself`, tipping on and off by `Trips:unloads`) and the others' bodies for "is the lane free" are not linked.
- The branch order-window casts the same rays in its `scripts/Places.lua` (a copy of a few lines): on merging, Places
  should ask `Lotse.BunkerSilos` instead.
- The tip animation (0.5 to 2 s until full flow) is not in the lab.
- One heap for all: the places are worked out with the first unloader's wagon.
- The marker has to lie before one end, outside the silo (else the mod says so). If the user's markers lie inside his
  silos, the way by road has to end before them: not built.
- A compactor that stays in the way blocks the silo: the unloader waits at the marker as long as no lane is free.
