# Network check ("Netzprüfung") – status 2026-12-10: done, not committed

## What it is
- `lua/network/ADCheck.lua`: `ADCheck.check(g, opts)` → `{ findings = [{kind, severity, x, z, nodes, text, fix, value}], summary = {[kind] = {count, errors, warns, infos}} }`.
  `text` says what is wrong, `fix` what to do (both German). Thresholds in `ADCheck.DEFAULTS`.
- `check.lua` (CLI): `luajit drive-lab/check.lua <xml>` → JSON `{mapName, findings, summary, seconds}` or `{error}`.
- Server: `GET /check/<id>` with the ids of `/networks` (same as `/network/<id>`), via `Get-NetworkRoute` in `tools/serve-lib.ps1`.
  **The main server on port 8770 must be restarted to get the route.**
- Page `web/index.html`, section "Straßennetz (AutoDrive)": button "Netz prüfen", checkbox "Hinweise zeigen".
  - Map: one symbol per finding above the network. Colour = severity (red error, orange warning, grey hint), shape = kind. Symbols closer than 26 px are one circle with the count, in the worst one's colour.
  - List: grouped by kind with German titles and counts. A click zooms to the finding (left of the legend) and draws a ring; its nodes and the links between them are emphasised.
  - Legend: severities, the shapes of the kinds found, the cluster circle.
  - Drawing the whole user network plus the findings takes about 1 ms.

## The kinds
- radius: below 6 m error, below 11 m warning.
- kink: 25° or more at one node without a curve.
- zigzag: a node more than 0.3 m off its neighbours' line; below 0.5 m only a hint.
- spacing: points too close, or too far apart on a curve or a straight.
- laneGap: the gap to the opposite direction.
- stray: a point outside the map or far from everything.
- reach: AutoDrive's 80° turn rule.
- speed: AutoDrive's angle-based speed against sqrt(1.5·R). Too fast means over 1.5×; needlessly slow is a hint.
- data: half links, links to missing nodes, user duplicates.
- map: see "Tuning".

## Tuning on the user's network (savegame3, 9907 nodes; 0.2 s)

| kind | before | after | error | warn | info |
|---|---|---|---|---|---|
| radius | 96 | 61 | 23 | 38 | 0 |
| kink | 47 | 30 | 3 | 27 | 0 |
| reach | 37 | 22 | 4 | 9 | 9 |
| speed | 121 | 13 | 0 | 4 | 9 |
| spacing | 15 | 11 | 0 | 11 | 0 |
| zigzag | 11 | 11 | 0 | 5 | 6 |
| laneGap | 40 | 10 | 0 | 10 | 0 |
| stray | 2 | 2 | 2 | 0 | 0 |
| data | 66 | 0 | – | – | – |
| map (new) | – | 49 | 0 | 0 | 49 |
| **total** | **435** | **209** | **32** | **104** | **73** |

The work list is 136 errors and warnings. The 73 hints are hidden on the page unless asked for.

What changed:
- **Map roads.** A geometry finding whose nodes are all flag 2 is the map's own traffic system (ids 1…≈8616 on this map). It becomes kind `map`, severity info, one per junction (merged within 40 m). The text says "Straße der Karte (Verkehrssystem)".
- **Duplicates.** All 66 were pairs of the map's traffic-system nodes. The map starts two lanes at one place (e.g. 2 and 24, both after 1). These are no longer findings. Duplicates involving a user node stay.
- **The "30 half links" from the first note were wrong.** They are 30 self-references (a node listing itself as incoming). AutoDrive ignores them, so they are not reported. There are no real half links or missing links.
- **Speed.** Too fast at a tight corner or a kink is part of that finding ("…; AutoDrive fährt hier bis 27 km/h, die Kurve verträgt 11 km/h"). A needlessly-slow hint beside one is dropped. fastFactor went from 1.3 to 1.5.
- **Reach**:
  - Every refused turn on the way is named, via a 0-1 search: the way with the fewest refused turns, not only the first.
  - Traps and dead parts within 30 m are one finding.
  - A marker's finding also covers the trap before it. For Feld 10, 9906 is no longer a separate "Falle".
- **Texts** are "what is wrong – what is needed", plus `fix`. Example: "Kurve mit 7 m Radius – für Gespann mit Cargos 11 m nötig" → "Bogen weiter ziehen (mind. 11 m Radius)".
- **Rounding.** A radius is no longer rounded up to the limit ("5,9 m", not "6 m … mind. 6 m").

## The reach bug (TODO 1)
- The red test used wrong ids. The XML has Feld 10 at **9907** and Feld 11 at **9905** (mm40 `<id>9907.000000</id>`); there is no node 9908.
- Feld 1 (9030) **is** unreachable by AutoDrive's rule, and `ADNetwork.route` agrees (`route(8994, 9030)` = nil):
  - the branch east leaves 8995 at 105° (to 9032);
  - the field's lane is joined from the road by a 66 m link at 84° (9043 → 9025), arriving at 117° (9025 → 9026);
  - it is left by a 56 m link at 85° (9030 → 9049 → 9050).

  So the finding names all of these. The earlier wish "must not be marked unreachable" contradicts the lab's AutoDrive model. If the game really drives there, the 80° rule in `ADNetwork.transit` must be checked against AutoDrive's source.

## Most striking problems on the user's map
- Feld 1 (9030, x 1807 z −1570): no way in or out, see above.
- Feld 10 (9907, x −1193 z −1248): reached only by a 104° turn at 9906, no link out.
- Feld 11 (9905, x −514 z −1248): no link out of the marker.
- Straw (9086, x 1663 z −1736): reached only by a 98° turn at 8762 → 9071.
- Strays 6015 (x −3730 z 1375, a 5204 m link into the map) and 9334 (x −3615 z −3690).
- Map road dead end at 3254 (x −482 z 15): its other direction (117 points from 3354) is never reached.
- Corners of R 4 m at user nodes:
  - 9532 (x 822 z −1212; AutoDrive 20 km/h, allowed 12);
  - 9170 (x 1726 z −1837, a hook; 27 km/h vs 11);
  - 9269/9318 (x 962 z −1156);
  - 8988–8993 (x 1746 z −1627).
- Two directions 10.1 m apart instead of 5.4 m: 8824/8881… (x 1711 z −1837); 9.8 instead of 5.8 at 8783 (x 1590 z −1820).
- Kink of 64° at Feld 16 (9166, x 677 z −1281), with room for only 5 m of radius. A 16.9 m zig-zag at 8823 (x −501 z 528).
- 66 m between points in a curve: 9043 → 9025 (Feld 1's lead-in).

## Tests
- `tests/test_check.lua`: 44 tests, all green. Includes the user's network (skipped without the file).
- `tools/serve-lib.Tests.ps1`: 22 tests, all green. New: `Get-NetworkRoute`, check.lua through `Invoke-LabFile`.
- The full Lua suite: 241 tests, 6 red, none in the check:
  - `TestChallenges.test_l3_7_kreuzung_*` (2-b, 3-a, 3-b, 4-b): the other agent's new scenarios, in progress.
  - `TestNetworkUserFile.testLoadsTheUsersNetworkFast` expects 9908 nodes; the file now has 9907.
- Verified in the browser on a server of my own (port 8771; stopped afterwards). Screenshots are in the session scratchpad: `check-map.png`, `check-list.png`, `check-corner.png`, `check-lanegap.png`, `check-kink.png`.

## Open / ideas
- 136 errors and warnings is still a long list. Many are the user's farm-yard paths, e.g. around (780 … 980, −1260 … −1100).
  - If the user says yard manoeuvring corners are fine, a "Hof" area (flag or marker group) could lower them to hints.
- The real AutoDrive driving speed uses look-ahead. The speed check uses the route-cost rule (`getDriveTimeBetweenNodes`), as the lab does.
- Not yet possible: clicking a symbol on the map. Left click belongs to the course tool.

## Files
- New: `check.lua`, `lua/network/ADCheck.lua`, `tests/test_check.lua`, `tests/data/check_small.xml`.
- Changed: `tools/serve.ps1`, `tools/serve-lib.ps1`, `tools/serve-lib.Tests.ps1`, `web/index.html` (network section only: Netzprüfung controls, CSS, legend container, `drawChecks()` call in `draw()`, the check JS block after `netFit`).
- `ADNetwork.lua` was used read-only. Nothing is committed.
