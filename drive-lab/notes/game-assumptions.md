# What the mod assumed about the game, checked against sources (2026-12-15)

The check (`game/check`) runs the mod on the game's script zip (`sdk/debugger/gameSource.zip`, game 1.26.0.0). What
that zip leaves out was only assumed. Each assumption below was checked read-only against: the game install's
`sdk/debugger/scriptBinding.xml` (the engine functions' own docs), `sdk/collisionMasks.txt`,
`shared/collisionMaskFlags.xml`, the bunker silos' `.i3d` files under `data/placeables`, the zip's scripts, and the
user's installed Courseplay 8.1.0.3 and AutoDrive 3.0.1.4. The public GIANTS LUADOC for FS25 and the community LUADOC
(umbraprior.github.io/FS25-Community-LUADOC) have the same text as the zip, so nothing more there.

## 1. `raycastAll`: callbacks before it returns; hits a placeable's walls

- **Synchronous: confirmed.** `scriptBinding.xml:4625`: "Raycast rigid body objects synchronously. Callbacks will be
  performed before the function returns". FS25 split the old `async` parameter off into `raycastAllAsync`
  (`scriptBindingChanges.txt`, version 1.0.0.0). The game's own code reads the result right after the call
  (`PushHandTool.lua:1013-1014`, `Rideable.lua:903-904`).
- **The callback's return: true goes on to the next hit, confirmed.** The binding names the return
  `boolean continueReporting`; its description says the opposite ("If the callback function returns true any possible
  following callbacks will be omitted"), but the game's own callbacks return true to skip a hit and false once they
  have the one they want (`PushHandTool.lua:1023-1037`, `Rideable.lua:1138-1153`). The mod does the same.
- **A hit names the placeable: confirmed.** `Placeable:finalizePlacement` maps every rigid body of a placeable to it
  (`Placeable.lua:744-747`, `collectPickObjects` 1455-1463), so `g_currentMission:getNodeObject(hit)` is the placeable.
- **Without a collision mask: still unknown, now avoided.** The binding says only `collisionMask [optional]`, no
  default. FS25 has a new collision system (`sdk/collisionMasks.txt`): an object has a group and a mask; for queries the
  mask selects the groups one way. The walls of the game's bunker silos, of the user's `FS25_BunkerSiloModularSet` and
  of the planET BGA silo have `collisionFilterGroup="0x1024"` (BUILDING + AI_BLOCKING + CAMERA_BLOCKING, *no*
  STATIC_OBJECT); `FS25_BulkBunker` 0x1034. Courseplay casts without a mask (`BunkerSiloWrapper.lua:293`). **Fixed:**
  the mod now casts with `CollisionFlag.BUILDING + CollisionFlag.STATIC_OBJECT` (`BunkerSilos.lua`, `hitsItself`). The
  check's `CollisionFlag` now has the real bits of `shared/collisionMaskFlags.xml` (it was 1 for every name), and its
  `raycastAll` stand-ins (`test_game_bunker.lua`, `farm.lua`) refuse a ray without a mask and hit a wall only where
  the mask has a bit of its group.

## 2. Tipping to the ground from a script while driving

- **`setDischargeState(GROUND)` from a script tips: confirmed.** It is the same function the key ends in
  (`Dischargeable.lua:1089-1091`: `setManualDischargeState` calls it). While the state is GROUND the server discharges
  every tick wherever the game's checks hold (`Dischargeable.lua:630-655`); nothing there asks for standing still.
  AutoDrive 3.0.1.4 tips into bunker silos while driving forward exactly so (`TrailerModule.lua:695-705`). A trailer
  starts its tip animation on the state change (`Trailer.lua:1083-1090`).
- **"As the player's key": partly contradicted, fixed.** The key (`Dischargeable.actionEventToggleDischargeToGround`,
  `Dischargeable.lua:2024-2045`) first asks `getCanToggleDischargeToGround()` (the node may tip to the ground at all and
  does not start by itself, `Dischargeable.lua:1342-1346`) and sets the state by `setManualDischargeState`, which a
  Trailer overwrites (`Trailer.lua:1184-1193`); Courseplay does the same (`TrailerController.lua:57`). The mod skipped
  the first check and called `setDischargeState`. Now `BunkerSilos.tip` asks `getCanToggleDischargeToGround` first
  ("the wagon never tips to the ground") and both `tip` and `stop` use `setManualDischargeState`. The check's discharge
  nodes now carry `canDischargeToGround` / `canStartGroundDischargeAutomatically` as `loadDischargeNode` reads them, and
  the Cargos 750 passes the game's own `getCanToggleDischargeToGround`.
- **The `getCanDischargeTo*` checks: confirmed as in the zip** (`Dischargeable.lua:1167-1265`; Trailer adds the tip
  side's `canTip`, `Trailer.lua:974-1009`). Their inputs (the discharge node's raycast `dischargeHitTerrain`, farmland,
  density map) are the engine's and stay replaced in the check.
- **The values of `DISCHARGE_STATE_*`: still unknown, and they do not matter.** Lines 14-39 of `Dischargeable.lua` are
  blank in the zip, the LUADOCs do not show them; the game's scripts, Courseplay, AutoDrive and the mod only name them.
  The check's 0, 1, 2 need only differ.
- Known delays before crop leaves (not in the lab): the Cargos' door opens to 0.15 of its animation and the
  tip-side empty factor rises from 0.5 to 2 s (`cargos750.xml:278-279, 406`, `Trailer.lua:945-965`); the server waits
  until the discharge effect is fully visible (`Dischargeable.lua:648`, fade 0.5 s). AutoDrive skips the last one by
  clearing `lastEffect`; the mod does not.

## 3. Others' outline from `vehicle.size`

**Confirmed.** `Vehicle.lua:983` fills `self.size` by `StoreItemUtil.getSizeValuesFromXML` with rotation 0 (no
swapping, `StoreItemUtil.lua:343-353`): `vehicle.base.size#width/length/lengthOffset`. The game itself puts the front
at `localToWorld(rootNode, 0, 0, lengthOffset + length / 2)` and the rear at `lengthOffset - length / 2`
(`AIDrivable.lua:530-531`, `AIAutomaticSteering.lua:444-449`); Courseplay the same (`AIUtil.lua:400, 428`). The mod's
front = length/2 + lengthOffset, rear = length/2 - lengthOffset (`Crew.lua:100`, `VehicleReader.lua:61-62`) agrees.
`widthOffset` is left out by the mod (0 in the files seen).

## 4. YesNoDialog and TextInputDialog

- **YesNoDialog: confirmed.** The zip has only its `inputEvent`, but the game's own callers show the call:
  `YesNoDialog.show(callback, target, text, title)`, with a target the callback is `callback(target, yes)`
  (`PalletFiller.lua:1347-1353`, `PlaceableTrainSystem.lua:619, 1184`, `ProductionPoint.lua:1395-1405`). The mod's
  call (`OrderWindow.lua:87`) matches.
- **TextInputDialog: still unknown in the game's own code** (not in the zip, not in either LUADOC, the game's archives
  are encrypted). Courseplay 8.1.0.3 calls it four times the same way the mod does:
  `show(callback, target, defaultText, prompt, imePrompt, maxCharacters, confirmText, args)`, callback
  `(target, text, clickOk, args)` (`CpCourseManagerFrame.lua:636-645`, `CustomFieldManager.lua:126-131`,
  `BaseBrush.lua:75-78`, `AIParameterSettingList.lua:554`). No other installed mod (but the user's own root-crop store)
  calls it. Taken as Courseplay has it.

## 5. AutoDrive's network from `FS25_AutoDrive.ADGraphManager`

**Confirmed.** Courseplay reaches AutoDrive the same way, through the mod's table: `FS25_AutoDrive and
FS25_AutoDrive.AutoDrive` (`Courseplay.lua:123`); `ADGraphManager` is a global of AutoDrive's scripts
(`GraphManager.lua:1`). `getWayPoints()` returns `self.wayPoints`, "a linear, continuous array" by id
(`GraphManager.lua:35-37`); a waypoint is `{ id, x, y, z, out, incoming, flags, colors, fieldID }`
(`createNode`, `GraphManager.lua:984-996`; loaded so in `XML.lua:430-473`). `getMapMarkers()` returns
`{ id, name, group, markerIndex }` (`GraphManager.lua:367-372`, `XML.lua:491`). The table only exists under the zip's
own name `FS25_AutoDrive` (AutoDrive warns otherwise, `register.lua:363-378`); the user's zip has that name.

## 6. Open ground round a field with nothing cut (2026-12-15, with the headland)

**Assumed, not checked.** A full unloader that cannot turn round on the headland leaves the field over its edge
(features/headland.feature; the user: a field is open to the outside nearly everywhere). `work.FieldShape.open` counts a
field as open when `FieldReader`'s `isFree` (overlapBox: static objects, buildings, trees) finds nothing 20 m beyond
the strip all round. Not seen there: a neighbour's crop, water, ditches, slopes, the edge of the map. Where something is
in the way the field counts as closed and a full one goes round to the gate (as without open ground in the lab).
