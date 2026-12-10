# Network editor ("Netz bearbeiten") – status 2026-12-10: first version done, not committed

## What it is
Draw AutoDrive roads anywhere on the map, precisely, with a minimum radius and a fixed lane spacing, join them to the
network, edit nodes and links, repair tight corners, and save a valid AutoDrive network. Asked for by the user on
2026-12-10 (AutoDrive's own editor draws only where the vehicle stands, and imprecisely).

## Design
- Edit state = a snapshot of the base network + a list of operations. The page keeps the list; on every change the
  server replays it in Lua (`edit.lua` → `lua/network/ADEdit.lua`) and runs the network check on the result. Undo/redo
  = popping/pushing the list. The same Lua can later run in the game mod.
- Ids while editing: the base's ids stay, new nodes get ids after the largest (never reused), deleted ids leave holes.
  Saving renumbers densely: AutoDrive keeps waypoints in an array (`wayPoints[id]`, `#wayPoints`; `removeWayPoint`
  shifts later ids down; FS25_AutoDrive.zip scripts/Manager/GraphManager.lua).
- New nodes get y = -1: AutoDrive puts y == -1 onto the terrain when a game loads
  (`ADGraphManager:checkYPositionIntegrity` from `AutoDrive:init`). Split nodes take the height between their
  neighbours; moved nodes keep theirs.
- Saving writes the edited `<waypoints>` and `<mapmarker>` into the original file's text: AutoDrive's settings stay.
  An unedited network comes out byte for byte (tested on the savegame3 snapshot).
- Right-hand traffic: on a two-lane road the lane driving as drawn is on the right.
- Joining: each lane end joins the lane near it whose direction fits best (the arriving lane into the same direction,
  the leaving one out of the other), through an arc of the minimum radius tangent to both (Bezier, angle iterated when
  the joined lane curves), else the largest that fits (warning). The joining point is an existing node a little further
  on, or the link is split.
- Corner repair: the run of nodes (a finding's nodes) is replaced by an arc tangent to the legs before and after; leg
  nodes inside the arc's reach go (if simple and on the line); a junction stops it (then the largest radius that fits,
  warning). Markers on removed nodes move to the nearest new node.

## Node placement and the check
ADCheck measures a curve's radius through the points 3 m along the node line (interpolated on the links). On links
not exactly 3 m long that reads too small (an 11 m arc with 2.6 m links reads 10). So in curves tighter than 25 m the
editor puts nodes exactly 3 m apart (1.5 m below 9.4 m radius), stepped from the end where a tight stretch reaches the
line's end; elsewhere sqrt(8 R · 0.08 m), 2..15 m. Arcs the editor makes aim 4 % above the minimum and are widened up to
4 times while the check would still find them too tight. Warnings use the check's own measurement.

## Server routes (tools/serve.ps1; the main server on 8770 needs a restart)
- `POST /edit/start` `{base}` → snapshot copy in %TEMP%\drive-lab-edit\<token>.xml, `{token}` (older than a day: cleared)
- `POST /edit` `{token, ops, check, info}` → `{nodes, edges, markers, junctions, bounds, results, check, spacing, seconds}`
- `POST /edit/xml` `{token, ops}` → the XML (download)
- `POST /networks/<name>` `{token, ops, overwrite}` → drive-lab/networks/<name>.xml (400 bad name, 409 exists)

## Operations (ADEdit.apply)
road, move, delete, deleteEdge, link, edgeKind, marker, unmarker, split, repair, flags. A failing one changes nothing
(road/repair restore a copy) and gives `{error}`; the page then drops it from its list.

## Measured
- savegame3 (9907 nodes): replay + check + JSON 0.3–0.4 s in Lua, about 0.5 s per change round trip.
- Typical lane spacing of the user's own two-direction roads: 5.5 m (median of lane pairs; the map's roads: 3.4 m).

## Verified in the browser (own server on 8771, stopped)
Two-lane road joined to the map road west of Silage 3 (no geometry findings on it, only the expected dead end at its
free start); the 4 m corner at 9532 repaired with 11 m (finding gone); move, link kind, undo/redo; saved as
`networks/savegame3-editor-test.xml` (dense ids, settings kept, BOM). Screenshots: session scratchpad `edit-*.png`.

## Tests
- `tests/test_edit.lua`: 41 tests, green (full suite 327: one red, the other agent's TestRealScenarios.testFiftyVehiclesOnTheWholeMap).
- `tools/serve-lib.Tests.ps1`: 34 tests, green (12 new).

## Second version (open)
- T-junctions turning both ways (each lane to both directions), crossings, roundabouts as one tool.
- Repairing both lanes of a road at once with concentric arcs (now each lane on its own).
- Region-only check while dragging; a live preview of the joins (now they appear after "übernehmen").
- Moving several nodes, rotating/offsetting a drawn road, editing a road's anchors after committing it.
- Setting subprio / other flags in the UI (op `flags` exists), marker groups.
- Terrain heights for new nodes (now -1: AutoDrive takes the terrain on load; bridges need care).
