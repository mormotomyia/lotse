# The bunker silo (Fahrsilo): what the game does, and how the Lotse tips into one

Decided by the user on 2026-12-15: the unloaders (tractor + loader wagon, the hardest one a Claas Cargos 750/760) bring the
chaff into a bunker silo too, not only to an unloading trigger. The user compacts and pushes himself (wheel loader or
roller); the Lotse only tips properly. How: drive through, forwards into the silo, unloading while driving, so the load
spreads over the length; then out again. Decided on 2026-12-15 too: only silos open at both ends (drive through); one
closed at one end is not wanted at all ("das ist dumm"): the Lotse refuses it and says why.

The game's scripts: `build/gamesource/dataS/scripts` (sdk/debugger/gameSource.zip, unpacked by tools/build-lotse.ps1; what
`game/check/game.lua` loads). The game's data: `<Steam>/steamapps/common/Farming Simulator 25/data`. The wagons:
`FS25_claasFlieglTrailerPack.zip` of the user's mods folder.

## What the game does

### The silo and its area
- A bunker silo is an object of class `BunkerSilo` (`objects/BunkerSilo.lua`), made by the placeable specialization
  `PlaceableBunkerSilo` (`placeables/specializations/PlaceableBunkerSilo.lua:78`: `spec.bunkerSilo = BunkerSilo.new(...)`,
  loaded from `placeable.bunkerSilo` of the placeable's XML). So from a placeable: `placeable.spec_bunkerSilo.bunkerSilo`.
- Its area is three nodes (`BunkerSilo.lua:88-94`): `area#startNode`, `#widthNode`, `#heightNode`, read once as world
  positions `bunkerSiloArea.sx, sz` (a corner), `wx, wz` (the corner across the width), `hx, hz` (the corner along the
  length; "height" is the length). The directions `dwx/dwz` (width) and `dhx/dhz` (length), and their normalised ones
  (`BunkerSilo.lua:96-104`). The area is a parallelogram (in practice a rectangle): s, s + dw, s + dh, s + dw + dh.
- An inner area the same way (`BunkerSilo.lua:106-113`, `innerArea#...`, the outer one if not given): inside the walls.
  The fill level is measured there (`BunkerSilo.lua:508-534`, `updateFillLevel`: `DensityMapHeightUtil.getFillLevelAtArea` of
  the input fill type, chaff, while the state is `STATE_FILL`), every 200 to 300 ms (`BunkerSilo.lua:481-491`).
- The "front" is the start node's end (`BunkerSilo.lua:720-734`, `getIsCloserToFront`: the middle of the s-w edge against
  the middle of the far edge). Front and back only matter to the game for opening the covered silo
  (`isOpenedAtFront/Back`, `BunkerSilo.lua:49-50, 631-646`), not for driving in.
- Walls: only `wallLeft` and `wallRight` (`BunkerSilo.lua:152-166`, nodes with a collision). There is no node for a back
  wall: whether an end is closed is in the shape only. Courseplay finds out by a ray along the middle from both ends: does
  it hit the same placeable (Courseplay `scripts/silo/BunkerSiloWrapper.lua:289-347`; `OPEN` when neither end is closed).
  In detail (CpBunkerSilo:initialize): from the middle of the start corner's edge, 2 m into the silo, at the terrain's
  height there + 2 m, `raycastAll` along the length, `length + 2` m; the callback takes `g_currentMission:getNodeObject` of
  the hit and compares it with the silo (`object:isa(Placeable)` and `object.spec_bunkerSilo.bunkerSilo == silo`): hit =
  the back end is closed. The same from the far corner's edge backwards: hit = the front end is closed. The Lotse does the
  same (`team.SiloEnds`: the two rays and what a hit means; the game part casts them).
- The base game's silos (data/placeables/brandless/bunkerSilos/*/*.xml and .i3d, nodes `siloArea*`, `siloInnerArea*`):
  small 6.5 x 31 m (inner 5.5 m wide), medium 8.5 x 39 m (inner 7.5), large 13 x 58 m (inner 11.5); open at both ends, side
  walls only; `isExtendable`, set side by side `siloToSiloDistance` apart (6.5 / 13 m). planET's BGA silo the same way
  (data/placeables/planET/bgaBunkerSilo/bgaBunkerSilo.xml:71-77). Silos of maps and mods may have a back wall: the Lotse does not use those.

### How chaff gets into it
- The silo takes nothing itself: there is no trigger for the wagon. The wagon tips to the ground (`Dischargeable`,
  `vehicles/specializations/Dischargeable.lua`); what lies on the ground inside the inner area counts as the silo's fill.
  `g_densityMapHeightManager:setConvertingFillTypeAreas(bunkerSiloArea, acceptedFillTypes, inputFillType)`
  (`BunkerSilo.lua:147`): grass and dry grass tipped there turn into chaff. Accepted by default: "chaff grass_windrow
  dryGrass_windrow" (`BunkerSilo.lua:121`).
- Tipping to the ground: `Dischargeable:dischargeToGround` (`Dischargeable.lua:1014-1060`) drops along a line across the
  discharge node (half of `info#width` each side, `Dischargeable.lua:764`: `localToWorld(info.node, -info.width, ...)` to `+info.width`,
  `DensityMapHeightUtil.tipToGroundAroundLine`, line 1046). Each frame `emptySpeed * emptyFactor * dt` litres
  (`Dischargeable.lua:651`); `emptySpeed` is l/s in the XML (`Dischargeable.lua:86, 749`, times
  `Platform.gameplay.dischargeSpeedFactor`, set by the engine, not in the scripts).
- It may tip while it moves: nothing in `Dischargeable` or `Trailer` stops it or limits the speed (neither registers a speed
  limit; only tools like `BunkerSiloCompacter` have one, `BunkerSiloCompacter.lua:28, 153`, "useSpeedLimit", default off).
  So the heap is spread by driving while tipping, and how thick it lies is emptySpeed / speed.
- It tips only where the farm may (`getCanDischargeToLand`, `Dischargeable.lua:1192-1230`: own land, or
  `canDischargeToGroundAnywhere`), and only on terrain hit by its ray (`getCanDischargeToGround`, line 1167-1186).
- A trailer's tip side: `Trailer:getDischargeNodeEmptyFactor` (`Trailer.lua:945-970`): nothing comes out until the tip
  animation and the door animation reach `startTipTime`, then `currentEmptyFactor` (rising with the animation's parts).

### The loader wagons (FS25_claasFlieglTrailerPack)
- Cargos 750 (`cargos/cargos750.xml`): 44,500 l (line 346), `emptySpeed="3178"` l/s (line 450): empty in 14 s; the
  discharge line `info width="2.5"` (line 451), so 2.5 m wide (halved when read, `Dischargeable.lua:764`); the node at the very rear (cargos750.i3d `dischargeNode01`
  z -6.05, the body ends at -6.1). Tip side back only (line 405), animation parts: the empty factor rises from 0 at 0.5 s
  to 1 at 2 s of the animation (lines 278-279).
- Cargos 760 (`cargos/cargos760.xml`): 51,000 l (line 389), `emptySpeed="3642"` l/s (line 493): also 14 s; the same line.
- Both: `<steeringAxleAngleScale startSpeed="0" endSpeed="90" backwards="false"/>` (750 line 186, 760 line 222): reversing,
  the forced-steered axles go straight. The lab's wagons have it (`sim/Vehicles.lua`, `steering.backwards = false`).

### Who compacts
- Every vehicle in the silo's interaction trigger that moves compacts, by its mass (`BunkerSilo.lua:412-474`,
  `vehiclesInRange` from `interactionTriggerCallback`, line 875-920), the unloaders too. The silo can be closed only at 100 %
  compacted (`BunkerSilo.lua:772-774`).

## Courseplay (FS25), as a reference only
- Courseplay's unloader never drives into a bunker silo: when full it hands over to the game's unloading or AutoDrive
  (`AIDriveStrategyUnloadCombine.lua:1315-1357`). It tips on a heap on the field: rear tippers back up until the discharge
  node is in the heap's area, then tip while driving forwards straight (`:2870-2915`).
- Its bunker silo work (the compactor, `AIDriveStrategyBunkerSilo.lua`; the silo loader): reads `bunkerSiloArea.inner`
  (`BunkerSiloWrapper.lua:266-271`); lanes `ceil(width / workWidth)`, 0.5 m off the walls
  (`BunkerSiloVehicleController.lua:4, 96-143`); drives straight in and straight back out along the same lane
  (`AIDriveStrategyBunkerSilo.lua:444-512`); with both ends open either end. It waits (parks) while an unloader is in the
  silo or in a zone 50 m before it (`BunkerSiloWrapper.lua:366-419, 656-692`).

## How the Lotse tips (decided here; the driving details are the Lotse's)

### Into and out of the silo
- Only a silo open at both ends: `team.SiloEnds.usable` (the rays above); `Trips.connect` refuses another one before
  anybody sets off, with the reason in plain words.
- The way by road ends at the silo's marker, as for an unloading trigger. The marker lies before one end of the silo
  (outside it); there the next one waits while another one is in the silo. A marker inside the silo, or not before
  one of its ends, the mod refuses before anybody sets off (ending the way by road before it is not built).
- From the marker the Lotse plans its own way (plan.Planner, forwards preferred, the silo's walls as obstacles) onto the
  lane it tips in, so far before the end that the whole rig comes in straight; then straight along the lane.
- It drives through and out of the other end, then onto the road where it goes on. It never backs in the silo.
- The road again: the first node of the way back from the marker that is outside the silo (and its approach) and beyond the
  place where the next one waits. The way back by road starts there, as it does from a marker.

### Where it tips: lanes across, pieces along
- Lanes across the inner width: the rig keeps 0.5 m to each wall (as Courseplay), the outer lanes right there, the others
  evenly between them: as many as the wagon's discharge line (2.5 m on the Cargos) needs to cover the width less the two
  0.5 m (medium silo: 3 lanes 1.8 m apart, large: 5 lanes 1.9 m apart, small: 2 lanes 1.6 m apart); one in the middle if
  the rig has no room beside it.
- Along the lane: the whole length, from the end it comes in at to the far end, cut into equal pieces, each no longer
  than what one load covers at the tipping speed (14 s x 8 km/h = 31 m on the Cargos).
- The order: a round over all places (lane x piece), the piece farthest in first, the lanes alternating sides from one
  wall to the other; every place gets one load a round, so the heap grows by one layer everywhere before any place gets a
  second one. A place whose lane is taken (the compactor in it) is skipped for now and comes later in the same round.
- The speed while tipping: so that the wagon is empty at the end of its piece (piece length x emptySpeed / litres in it),
  at most 8 km/h (a driving detail, not a rule of the user's). It tips only while it moves at least half that speed; when
  it has to stop (the compactor in front, rule A), it stops tipping too, and goes on when it drives again.

### The compactor and the others
- The player's compactor is in the silo, its way unknown: it is a moving obstacle, its body only (traffic.Traffic: a
  vehicle whose way nobody knows). Rule A holds to it along the unloader's own way, front to rear, forwards and backwards.
- One unloader in the silo at a time: from leaving the marker until it is back on the road. The next one waits at the
  marker. Before it sets off into the silo its lane must be free of the compactor, with 1 m to spare beside it (its way is unknown); else it takes the next place of the
  round whose lane is free, or waits.

### The game side (game/FS25_Lotse/scripts/BunkerSilos.lua, 2026-12-15)
- The map's silos: `g_currentMission.placeableSystem:getBunkerSilos()` gives placeables; one silo
  (`spec_bunkerSilo.bunkerSilo`) or several side by side (`spec_multiBunkerSilo.bunkerSilos`), each with
  `bunkerSiloArea.inner` (sx, sz, wx, wz, hx, hz). The one by a marker: the nearest middle of an inner area, within 100 m.
- Open ends: the two rays of `team.SiloEnds`, cast with `raycastAll` from the terrain's height + 2 m; a hit whose
  `g_currentMission:getNodeObject` is the silo's own placeable closes the far end; other hits (a vehicle in the silo) are
  passed by (the callback returns true to go on, as the game's `PushHandTool:playerRaycastCallback`).
- Tipping: as the player's key (`Dischargeable.actionEventToggleDischargeToGround`): `getCanDischargeToGround`,
  `getCanDischargeToLand`, `getCanDischargeAtPosition` of the current discharge node, then
  `setDischargeState(Dischargeable.DISCHARGE_STATE_GROUND)`; off: `DISCHARGE_STATE_OFF`. The trailer's tip animation
  follows (`Trailer:onDischargeStateChanged` calls `startTipping` / `stopTipping`), so the mod does not call those.
- The wagon's discharge: `getCurrentDischargeNode()`: `emptySpeed` x 1000 = l/s (with the platform's factor),
  `info.width` x 2 = the line, `info.node` + `info.zOffset` = where it leaves (behind the body). `VehicleReader` puts rate
  and width into the trailer's `drop`, as the lab's wagons have it.

### Not yet (for the game)
- Nothing calls `Lotse.BunkerSilos` yet but `VehicleReader`: the crews in the game (Trips with a bunker silo: the marker's
  silo, `hitsItself`, tipping on and off with `Trips:unloads`) are not linked; the others' bodies for "is the lane
  free" neither. Its own count of what it tipped could be replaced by the real heap
  (`DensityMapHeightUtil.getFillLevelAtArea` per place).
- The tip animation's start (0.5 to 2 s until full flow) is not in the lab: the first metres of each piece get a little less.
