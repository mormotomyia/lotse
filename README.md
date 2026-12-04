# fs25-ai-perf

Goal: find out why AutoDrive and Courseplay are slow in FS25 or cost FPS, and then do better
(fix, fork or our own mod - we decide after measuring).

Status: **measurement phase**. Findings from the code are in [docs/findings.md](docs/findings.md).

License: **GPL-3.0-or-later** (see [LICENSE](LICENSE)). Code taken from Courseplay (GPL-3.0) and
AutoDrive (MIT) keeps its copyright notice. `tests/lib/luaunit.lua` is under the BSD license.

## Contents

| Path | What |
|---|---|
| `probe/FS25_PerfProbe/` | Measurement mod. Measures AutoDrive and Courseplay functions in the running game, changes no behaviour. |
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

### Removing

Delete `FS25_PerfProbe.zip` from the mod folder, or disable it in the savegame.
