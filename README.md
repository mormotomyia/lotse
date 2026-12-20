# Lotse

FS25_Lotse, a mod for Farming Simulator 25: it drives forage harvesters and their unloaders. The player puts an order
together (a field, the work, the rigs for it, the silo) and starts it; the helpers of the game then drive the chopper over
the field and the unloaders beside it, by the AutoDrive road network to the silo and back.

What it does so far:
- One chopper with any number of unloaders. Pause, go on, replace (at once or after 30 s), add one more while it runs, end it.
- The fields are read from the ground, not from the map: parted ones ("13a", "13b"), ones put together ("1+2") and new ones.
- Each part of a parted field gets a destination in AutoDrive ("Field 13a"), in the folder "Fields" ("Felder"): on the field, on
  a way of its own from and to both lanes of the road.
- A field with corners missing (an L) is cut into rectangles, worked one after the other by the same crew.
- A field with nothing cut: the chopper cuts the headland itself, as wide as the rigs need to turn.
- The silo: an unloading trigger, or a bunker silo open at both ends that the full ones tip into while they drive through.
- Two windows in the game's own GUI, English and German: Left Alt + L in a rig opens its order, on foot the list of all
  rigs. The field is chosen on the game's big map. When something cannot be done, the window says why.
- The way of the rig the player sits in is shown in the terrain and on the map.

Not yet: combines, more than one chopper per order in the game, multiplayer.
It needs AutoDrive (its road network and a destination by the silo); it does not need Courseplay.

Where it stands in detail: [drive-lab/notes/status.md](drive-lab/notes/status.md).

License: **GPL-3.0-or-later** (see [LICENSE](LICENSE)). Code taken from Courseplay (GPL-3.0) and AutoDrive (MIT) keeps its
copyright notice. `tests/lib/luaunit.lua` is under the BSD license.

## How it came about

The project began as "fs25-ai-perf": why are AutoDrive and Courseplay slow in FS25 or cost FPS? The measurement mod
`FS25_PerfProbe` and the reading of their code ([docs/findings.md](docs/findings.md)) came first, then the blueprint of an
own mod ([docs/architecture.md](docs/architecture.md)). A first logistics approach (`mod/FS25_Lotse`, `tests/sim/`,
`features/`, `docs/driver.md` and others) was replaced on 2026-12-08 by drive-lab, which learns to drive first, and
removed on 2026-12-18; its last state is the git tag `old-logistics-approach`.

## Contents

| Path | What |
|---|---|
| `drive-lab/` | Everything that decides how the rigs drive, in a simulation, with its own tests and behaviour (`features/`) ([README](drive-lab/README.md)). |
| `game/` | The mod FS25_Lotse: `drive-lab/lua` in the game. See [below](#the-mod-fs25_lotse). |
| `tools/build-lotse.ps1` | Builds the mod and checks it with the game's own scripts. |
| `tools/test-all.ps1` | Runs all tests (here and in drive-lab) on all cores at once. |
| `tools/test.ps1` | Runs only the tests of `tests/`, one after the other. |
| `drive-lab/tools/Install-NetworkEditor.ps1` | The AutoDrive network editor (draw roads precisely, check and repair the network, save it into the savegame) in a folder of its own, with an icon on the desktop. |
| `probe/FS25_PerfProbe/` | The measurement mod. Measures AutoDrive and Courseplay functions in the running game, changes no behaviour. See [below](#fs25_perfprobe-measuring-autodrive-and-courseplay). |
| `tools/build.ps1`, `tools/analyze.ps1` | Pack the measurement mod; evaluate its `[PerfProbe]` lines from `log.txt`. |
| `docs/` | What stands out in the code of AutoDrive 3.0.1.4 / Courseplay 8.1.0.3, and the first blueprint of the mod. |
| `tests/` | Tests of the measurement mod and the tools, replicas of the game functions, test data; luaunit (`tests/lib`, drive-lab uses it too) and a Gherkin parser (`tests/bdd`). |

## Tests

Work here is test-driven: no code without tests.

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\test-all.ps1
```

`tools/test-all.ps1` runs every test of `tests/`, `drive-lab/tests/` and the Pester tests, each file in a process of its
own, as many at once as there are cores (`-Jobs 8` for fewer, e.g. while playing). A file that took long before is split
by its test methods; the times are kept in `build/test-times.txt` of the main checkout, shared by all worktrees. A piece
that fails runs once more without the others: green then is reported as "green only without the others" (for tests that
measure wall-clock time), red again is red. A piece that takes longer than `-Timeout` (900 s) is stopped and counts as
failed. `-Only <regex>` / `-Skip <regex>` pick pieces by file name. Logs: `build/test-run/`.

On GitHub every push runs the tests too (`.github/workflows/tests.yml`): the Lua tests split over 8 Linux machines
(`-Shards 8 -Shard <k>`, parts of about the same time by `tests/test-times.txt`), the Pester tests on Windows. The
checks against the game skip themselves there. After a full run, `-SaveTimes` writes `tests/test-times.txt` anew;
commit it, so the parts stay even.

- **Lua tests** run with LuaJIT, which behaves like the Lua 5.1 the game's Lua comes from
  (`winget install DEVCOM.LuaJIT`). `tests/mocks/engine.lua` replicates the game functions (timers, console, text output,
  etc.). Time there only advances when a test advances it, so time measurements can be checked exactly.
- **PowerShell tests** (`*.Tests.ps1`) run with Pester 3.4, which ships with Windows.
- Test runner: `tests/lib/luaunit.lua` (luaunit 3.3, BSD license, Philippe Fremy), taken from Courseplay.
- The tests `drive-lab/tests/test_game_*.lua` need the installed game (its scripts in `sdk/debugger/gameSource.zip`);
  without it they are skipped.

## The mod FS25_Lotse

`game/FS25_Lotse` is the link between the game and `drive-lab/lua` (behaviour: `drive-lab/features/game_link.feature`,
`orders.feature`, `crew_in_game.feature`). The lab's modules decide everything; the mod's scripts only read the game and
do what the modules say, through the game's own helpers.

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\build-lotse.ps1
```

This puts `dist/FS25_Lotse.zip` together and checks it; it installs nothing. To play it, copy the zip into
`Documents\My Games\FarmingSimulator2025\mods` and restart the game (it reads mods only at its start).

A version is a git tag `lotse-v<a.b.c.d>` on main (`drive-lab/features/versions.feature`). The build takes the number from
the tag of the commit it builds; without a tag, or with the mod's sources changed since, it stops. `-Untagged` builds
anyway, as 0.0.0.0, never to be installed. `modDesc.xml` in the sources always says 0.0.0.0.

| Path | What |
|---|---|
| `game/build.lua` | Wraps every module of `drive-lab/lua` for the mod's loader. The modules are never copied or changed by hand. |
| `game/convert/` | Makes what waits for the next frame do so without coroutines (below). |
| `game/FS25_Lotse/scripts/Loader.lua` | `require` and what else the game's Lua does not have. |
| `.../Main.lua` | Starts it all: `Lotse.crews`, the windows, each frame's work; console commands `lotseShow` and `lotseDrive`. |
| `.../Crew.lua`, `CrewJob.lua`, `CrewTask.lua` | What only the game can do for the crews (`work.Crews`): find and read a rig, hire a helper of the game for it, which steers and drives every frame as the crew says, and let it go again. |
| `.../VehicleReader.lua`, `Controls.lua` | A vehicle of the game as a `sim.Vehicles` rig or chopper; curvature and speed from `drive.Driver` to steering wheel and pedals. |
| `.../Machines.lua` | Header, pipe, wagon: what the crew wants of the machines, done with the game's own functions. |
| `.../FieldReader.lua`, `Network.lua`, `BunkerSilos.lua` | The fields as they lie on the ground (`work.FieldGround`), and one of them as `work.FieldShape` needs it; the running AutoDrive's road network; the map's bunker silos and a wagon's tipping. |
| `.../FieldTargets.lua` | The destinations on parted fields in the running AutoDrive, with their ways (`network.FieldTargets` decides which and where). |
| `.../Office.lua`, `OrderWindow.lua`, `RigList.lua`, `FieldPicker.lua`, `gui/` | The two windows and the big map to choose the field on, in the game's own GUI; what they show and what can be pressed is `drive-lab/lua/order/Desk.lua`. |
| `.../Rigs.lua`, `Places.lua`, `Savegame.lua` | The player's vehicles, fields and silos as `order` takes them; orders and names in the savegame. |
| `.../WayShow.lua` | The way of the rig the player sits in, in the terrain and on the map. |
| `.../CourseTask.lua`, `CourseJob.lua` | A helper drives one vehicle along a given course (`lotseDrive`). |
| `game/check/` | The game outside the game: its own scripts from `sdk/debugger/gameSource.zip`, its Lua's library, its scene graph, real vehicles from their files, and their motion; its GUI with its own font and profiles (`gui.lua`, `font.lua`), a farm with fields, silos and vehicles (`farm.lua`). |

`luajit game/check/pictures.lua <folder>` draws the windows with example data, in German (`drive-lab/notes/order-window`,
`drive-lab/notes/field-on-map`). `luajit game/check/lab_in_game_lua.lua` runs all of the lab's tests with the modules as
the mod has them.

What the game's Lua is (read from its program file, build of 2026-11-23): Luau, interpreted. It has no `require`, `io`,
`os`, `jit`, `ffi`, and **no `coroutine`**. The lab's planners share their work among frames with coroutines and keep
doing so; the build converts them (`game/convert/convert.lua` says how):

- `waits.lua` finds, over all modules at once, which functions may be under way when the work waits: about 100 of 900.
  Only these are written anew, every token on its own line, so an error in the game names the line of the lab's file.
- What the converter does not know stops the build with module and line: `...` in a function that waits, waiting inside
  `pcall`, `table.sort` or a loop's iterator, assigning to a loop's own variable, `t[f()] = x` with an `f` that waits.
- Code of the mod's own that waits, or hands a function on that does, has to go through the converter too. If work
  waits through something that was not converted, that is an error at once ("was not converted"). So new code that waits
  needs a test that makes it wait, run with `luajit game/check/lab_in_game_lua.lua` (TEST_ONLY=<file> for one).
- `luajit game/check/steps.lua` shows what it costs: 1.04 to 1.26 times the steps for the shared work, nothing for the rest
  of a frame (2026-12-14). `luajit game/check/luau_times.lua <luau.exe>` times whole fields in Luau itself.

With `LOTSE_LUAU=<luau.exe>` (or one in `build/luau*/bin`) `test_game_luau.lua` checks the result in the official Luau.

Only assumed, as the game's scripts leave it out or the engine does it: `Game.REBUILT` in `game/check/game.lua`, how the
tyres turn these angles into a curve, and how hard the vehicle accelerates and brakes; `Gui.REBUILT` and
`Gui.NOT_IN_THE_ZIP` in `game/check/gui.lua` (the dialog for a name as Courseplay calls it), the header of
`game/check/farm.lua`, the shapes of the game's textures and the names of its keys in the pictures. More in
`drive-lab/notes/game-assumptions.md`.

## FS25_PerfProbe: measuring AutoDrive and Courseplay

The scripts are called with `-ExecutionPolicy Bypass`. This allows only this one call to run a script
and changes no system setting. A direct `.\tools\build.ps1` fails if Windows blocks scripts (default).

1. Build and install the mod (in the repo folder); without `-Install` it only goes to `dist/FS25_PerfProbe.zip`:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\build.ps1 -Install
   ```
2. Enable the developer console (for the `pp*` commands): in
   `Documents\My Games\FarmingSimulator2025\game.xml`, under `<development>`, set `<controls>true</controls>`.
   The console then opens with the `^` key (German keyboard).
   Without the console the mod still measures, but everything goes under the name `default`.
3. In the game, enable `FS25_PerfProbe` together with AutoDrive and Courseplay in the savegame.
   A yellow display appears at the top centre of the screen (FPS, ms per frame for AutoDrive and Courseplay).
4. Start each scenario with `ppTag <name>`, e.g. `ppTag ad_fahrt_3`, then play for 2-3 minutes.
5. Quit the game (or run `ppReport`), then evaluate:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\analyze.ps1 -OutFile results\lauf1.md
   ```

### Test scenarios

Always the same savegame, the same camera position, do not change the graphics settings.

| Tag | What |
|---|---|
| `leer` | No vehicle drives. Base load of the mods. |
| `ad_fahrt_1` / `ad_fahrt_3` | Send 1 or 3 AutoDrive vehicles to a distant destination. |
| `ad_abfahrer_2` | 2 AutoDrive unloaders at a combine (path finding to the combine). |
| `cp_feld_1` / `cp_feld_3` | 1 or 3 Courseplay field workers with many turns. |
| `cp_abfahrer_2` | Courseplay combine with 2 Courseplay unloaders. |
| `mix` | A typical situation of your own with both mods. |

### Console commands

| Command | Effect |
|---|---|
| `ppTag <name>` | Start a new measurement segment. |
| `ppReport` | Write the totals per function to log.txt now. |
| `ppHud` | Display on/off. |
| `ppDetail` | Also measure inner functions (collision check per node, etc.). Costs time itself, use only when needed. |
| `ppSpike <ms>` | Frame time from which a stutter is logged individually (default 50). |
| `ppEnable` | Measurement off/on. |

### Removing

Delete `FS25_PerfProbe.zip` from the mod folder, or disable it in the savegame.
