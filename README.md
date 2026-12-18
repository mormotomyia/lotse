# fs25-ai-perf

Goal: find out why AutoDrive and Courseplay are slow in FS25 or cost FPS, and then do better
(fix, fork or our own mod - we decide after measuring).

Status: **measurement phase**. Findings from the code are in [docs/findings.md](docs/findings.md).

License: **GPL-3.0-or-later** (see [LICENSE](LICENSE)). Code taken from Courseplay (GPL-3.0) and
AutoDrive (MIT) keeps its copyright notice. `tests/lib/luaunit.lua` is under the BSD license.

## Contents

| Path | What |
|---|---|
| `probe/FS25_PerfProbe/` | Measurement mod. Measures AutoDrive and Courseplay functions in the running game, changes no behaviour. `FrameBreakdown.lua` splits every frame into game, every mod and engine (see below). |
| `drive-lab/` | The driving itself, in a simulation ([README](drive-lab/README.md)). |
| `game/` | The mod FS25_Lotse: `drive-lab/lua` in the game. See [below](#the-mod-fs25_lotse). |
| `tools/build-lotse.ps1` | Builds and checks it. |
| `tools/gpu-log.ps1` | Writes the graphics card's load and memory (nvidia-smi) while the game runs. |
| `tools/fps_report.lua` | Report "Wohin die Bildzeit geht" (HTML, German) from log.txt and the graphics card log. |
| `tools/build.ps1` | Packs the measurement mod into `dist/FS25_PerfProbe.zip`, with `-Install` directly into the mod folder. |
| `tools/analyze.ps1` | Evaluates the `[PerfProbe]` lines from `log.txt`. |
| `docs/findings.md` | What stands out in the code of AutoDrive 3.0.1.4 / Courseplay 8.1.0.3. |
| `docs/architecture.md` | Blueprint for the new mod. |
| `tests/` | Lua and PowerShell tests, replicas of the game functions, test data. |
| `tools/test.ps1` | Runs all tests. |

## Tests

Work here is test-driven: no code without tests.

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\test.ps1
```

- **Lua tests** (`tests/test_*.lua`) run with LuaJIT, which behaves like the Lua 5.1 in FS25 (`winget install DEVCOM.LuaJIT`).
  `tests/mocks/engine.lua` replicates the game functions (timers, console, text output, etc.).
  Time there only advances when a test advances it, so time measurements can be checked exactly.
- **PowerShell tests** (`tests/*.Tests.ps1`) run with Pester 3.4, which ships with Windows.
- Test runner: `tests/lib/luaunit.lua` (luaunit 3.3, BSD license, Philippe Fremy), taken from Courseplay.

## The mod FS25_Lotse

`game/FS25_Lotse` is the link between the game and `drive-lab/lua` (behaviour: `drive-lab/features/game_link.feature`,
`orders.feature`). So far a helper of the game drives one vehicle along a given course, and the player makes an order
(field + work), puts his rigs into it and starts it, in two windows: Left Alt + L in a rig opens its window, on foot the
list of all rigs. Starting does not drive anything yet: the driving part plugs into `Lotse.crews` (`Link.lua`).

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\build-lotse.ps1
```

This puts `dist/FS25_Lotse.zip` together and checks it; it installs nothing.

| Path | What |
|---|---|
| `game/build.lua` | Wraps every module of `drive-lab/lua` for the mod's loader. The modules are never copied or changed by hand. |
| `game/convert/` | Makes what waits for the next frame do so without coroutines (below). |
| `game/FS25_Lotse/scripts/Loader.lua` | `require` and what else the game's Lua does not have. |
| `.../VehicleReader.lua` | A vehicle of the game as a `sim.Vehicles` rig or chopper: sizes, axles, hitch, where it is. |
| `.../Controls.lua` | Curvature and speed from `drive.Driver` to steering wheel and pedals. |
| `.../CourseTask.lua`, `CourseJob.lua` | The helper's job. |
| `.../Main.lua` | `Lotse.drive(vehicle, sections, options)`; console commands `lotseShow` and `lotseDrive`. |
| `.../Office.lua`, `OrderWindow.lua`, `RigList.lua`, `gui/` | The two windows, in the game's own GUI; what they show and what can be pressed is `drive-lab/lua/order/Desk.lua`. |
| `.../Rigs.lua`, `Places.lua`, `Savegame.lua` | The player's vehicles, fields and silos (bunker silos too) as `order` takes them; order and names in the savegame. |
| `.../Link.lua` | `Lotse.crews`: the calls from the order to whoever drives (start, stop, pause, replace, goOn, add ...). |
| `game/check/` | The game outside the game: its own scripts from `sdk/debugger/gameSource.zip`, its Lua's library, its scene graph, real vehicles from their files, and their motion; its GUI with its own font and profiles (`gui.lua`, `font.lua`), a farm with fields, silos and vehicles (`farm.lua`). |

The checks are the tests `drive-lab/tests/test_game_*.lua`; those that need the game are skipped without it.
`luajit game/check/pictures.lua <folder>` draws the windows with example data, in German (`drive-lab/notes/order-window`).
`luajit game/check/lab_in_game_lua.lua` runs all of the lab's tests with the modules as the mod has them.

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
`game/check/farm.lua`, the shapes of the game's textures and the names of its keys in the pictures.

## Measuring

The scripts are called with `-ExecutionPolicy Bypass`. This allows only this one call to run a script
and changes no system setting. A direct `.\tools\build.ps1` fails if
Windows blocks scripts (default).

1. Build and install the mod (in the repo folder):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\build.ps1 -Install
   ```
2. Enable the developer console (for the `pp*` commands): in
   `Documents\My Games\FarmingSimulator2025\game.xml`, under `<development>`, set `<controls>true</controls>`.
   The console then opens with the `^` key (German keyboard).
   Without the console the mod still measures, but everything goes under the name `default`.
3. In the game, enable `FS25_PerfProbe` together with AutoDrive and Courseplay in the savegame.
   A yellow display appears at the top centre of the screen (FPS, ms per frame for AutoDrive and Courseplay).
4. Start each scenario with `ppTag <name>`, e.g. `ppTag ad_3fahrzeuge`, then play for 2-3 minutes.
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

### Where the frame time goes (PerfProbe 0.2)

Behaviour: [features/frame_breakdown.feature](features/frame_breakdown.feature). No console needed: just play.

PerfProbe splits every frame into the Lua time of the game (vehicles, placeables, game systems, the rest), the Lua
time of every mod (its specializations and its own per-frame code) and the rest the engine needs (graphics,
physics, loading). At every frame over 50 ms it notes which parts took the time, how the Lua memory changed and
the situation (vehicles, moving vehicles, pallets, helpers, bales, logs, animals, camera height). The display
gets a fourth line: frame = Lua (game, mods) + engine/GPU, Lua memory.

1. Before or while playing, log the graphics card (ends by itself when the game ends):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\gpu-log.ps1
   ```
2. Play normally.
3. Make the report (all `results\gpu-*.csv` of the session can be given):
   ```powershell
   luajit tools\fps_report.lua "$env:USERPROFILE\Documents\My Games\FarmingSimulator2025\log.txt" results\fps-bericht.html (Get-ChildItem results\gpu-*.csv).FullName
   ```

The report says whether the graphics card is the bottleneck (busy >= 90 % in the seconds below 40 FPS), or the
game's main thread (<= 80 %), ranks mods and vehicles by ms per frame and lists the longest stutters with the
engine's own log lines around them.

Limits: the engine part is not measured directly, it is frame time minus Lua time. Lua code the game runs outside
the mission's update and draw (menus, physics callbacks) counts as engine. The tests check the hooks against the
game's own Lua (sdk/debugger/gameSource.zip); that `g_modEventListeners` holds the mods' listeners and that the
main loop calls `g_currentMission:update` is not in that source and is reported in log.txt (`I;breakdown;...`,
`tick=mission`, `listeners=N`).

### Removing

Delete `FS25_PerfProbe.zip` from the mod folder, or disable it in the savegame.
