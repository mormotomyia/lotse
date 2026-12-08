# Network check ("Netzprüfung") – status 2026-12-08, paused for the night

## Done
- `lua/network/ADCheck.lua` (new): `ADCheck.check(g, opts)` → `{ findings = [{kind, severity, x, z, nodes, text (German), value}], summary = {[kind] = {count, errors, warns, infos}} }`.
  The thresholds are parameters in `ADCheck.DEFAULTS`. Neighbouring findings of the same kind are merged: they share or link nodes, or lie within the merge distance of the kind. The merged finding keeps the worst value.
  The kinds:
  - `radius`: the circumradius at 3 m along the lane each side. When the neighbours are farther apart, the circle goes through the nodes themselves. Below 6 m it is an error, below 11 m (`rigRadius`) a warning. Curves of the map's own traffic system are named.
  - `kink`: a turn of 25° or more at one node whose neighbours do not turn the same way.
  - `zigzag`: a node that jumps sideways off the line of its neighbours.
  - `spacing`: points closer than 0.3 m, or farther apart than 30 m on a curve or 60 m on a straight.
  - `laneGap`: the gap between opposite one-way lanes (2–12 m apart) is compared with the median of that lane pair. A finding is made where it is off by 1 m or more, or where it jumps by 1 m within 30 m.
  - `stray`: a point outside the map. The map size is taken from the 1st–99th percentile of the points, or from `opts.mapSize`. A point more than 300 m from everything else is a stray too.
  - `reach`: this uses AutoDrive's own turn rule (80°) on the edge states, the main part's strongly connected component, and forward and backward reachability.
  - `speed`: AutoDrive's angle-based speed compared with sqrt(1.5·R). More than 1.3× the drivable speed is a warning. Below 0.4× it is info ("needlessly slow").
  - `data`: an incoming link without its out, links to missing nodes (from the raw XML), and duplicate positions.

  Precedence: a zigzag hides a kink, and a kink hides radius and speed findings around it.
- `check.lua` (new CLI): `luajit drive-lab/check.lua <xml>` prints JSON `{mapName, findings, summary, seconds}`, or `{error}` when it fails.
- `tests/test_check.lua` (new, 35 tests) and the fixture `tests/data/check_small.xml`. **34 pass, 1 is red; see below.**

## In progress / red
- `TestCheckUserNetwork.testFindsWhatTheUserSees` is RED.
  - The strays 6015 and 9334 are found. Feld 1 (9030) is found with the correct reason: "bei 9049 ist die Abbiegung nach 9050 85° scharf".
  - Feld 10 (9908) gets no marker finding.
  - Feld 11 (9906) only appears as "Falle: kein Weg zurück ins Netz", without the marker text.
  - Feld 1 also says "nicht erreichbar", which is suspicious.
  - Suspicions:
    - The marker loop in `checkReach` skips markers that are `covered` already. Feld 10/11 may be covered by an earlier marker's region.
    - The marker's "reached" test may be wrong. The in-edges may not be in F, or the largest SCC may not be the expected main part.
  - Next step: debug with the scratch script that runs the check on the user's file and prints the findings for 9030, 9908 and 9906.
- Not tuned yet. There are 435 findings on the user's network, which is too many to read.

## Counts on the user's network (savegame3, 9908 nodes), first run, untuned
0.30 s in total (LuaJIT).

| kind | count | error | warn | info |
|---|---|---|---|---|
| radius | 96 | 53 | 43 | 0 |
| speed | 121 | 0 | 95 | 26 |
| data | 66 | 0 | 66 | 0 |
| kink | 47 | 3 | 44 | 0 |
| laneGap | 40 | 0 | 40 | 0 |
| reach | 37 | 4 | 11 | 22 |
| spacing | 15 | 0 | 15 | 0 |
| zigzag | 11 | 0 | 11 | 0 |
| stray | 2 | 2 | 0 | 0 |

- Many of the radius errors are the map's traffic-system corners. These are 90° corners over about 10 m, R about 5–6 m; for example nodes 11–16 at (1403, 1920).
- The data findings (66) are the 30 incoming links without their out, plus about 36 duplicate positions. Check whether these are pairs that are really meant.

## Next
1. Fix the reach test above. Check the "covered" logic and the marker reached/leave logic.
2. Tune against the user's network so that only real problems remain:
   - speed: perhaps merge only per curve, or drop "too fast" where a radius finding already covers the place;
   - radius: perhaps group the map's traffic-system corners;
   - data: look at the duplicates.
3. Server:
   - add the route `GET /check/<id>` in `tools/serve.ps1`, which runs `Invoke-LabFile $lua $lab 'check.lua' $file` with the same ids as `/network/<id>`;
   - add a Pester test in `tools/serve-lib.Tests.ps1` for check.lua through `Invoke-LabFile`.
4. Page `web/index.html`, network section:
   - a "Netz prüfen" button, symbols by severity and kind, clusters when zoomed out;
   - a list grouped by kind with German titles; clicking an entry zooms to it;
   - legend entries for the symbols.

   Verify it on a server of our own on port 8771, and take screenshots `check-*.png`.
5. Write the report: the checks, the counts, examples and the timings.

## Files changed (all new)
- `drive-lab/lua/network/ADCheck.lua`
- `drive-lab/check.lua`
- `drive-lab/tests/test_check.lua`
- `drive-lab/tests/data/check_small.xml`
- `drive-lab/notes/network-check-status.md` (this note)

Not touched yet: `tools/serve.ps1`, `tools/serve-lib.ps1`, `tools/serve-lib.Tests.ps1`, `web/index.html`. `ADNetwork.lua` was not edited; only its API is used, read-only. Nothing is committed.

## Server
`serve.ps1` is unchanged so far. Once the `/check/<id>` route is added, the main server on port 8770 must be restarted to pick it up. No server was started on 8771, and no browser tab was opened.
