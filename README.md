# fs25-ai-perf

Ziel: herausfinden, warum AutoDrive und Courseplay in FS25 langsam sind bzw. FPS kosten, und es danach
besser machen (Fix, Fork oder eigener Mod - entscheiden wir nach der Messung).

Stand: **Messphase**. Befunde aus dem Code stehen in [docs/befunde.md](docs/befunde.md).

Lizenz: **GPL-3.0-or-later** (siehe [LICENSE](LICENSE)). Übernommener Code aus Courseplay (GPL-3.0) und
AutoDrive (MIT) behält seinen Copyright-Hinweis. `tests/lib/luaunit.lua` steht unter BSD-Lizenz.

## Inhalt

| Pfad | Was |
|---|---|
| `probe/FS25_PerfProbe/` | Mess-Mod. Misst AutoDrive- und Courseplay-Funktionen im laufenden Spiel, ändert kein Verhalten. |
| `tools/build.ps1` | Packt den Mess-Mod nach `dist/FS25_PerfProbe.zip`, mit `-Install` direkt in den Mod-Ordner. |
| `tools/analyze.ps1` | Wertet die `[PerfProbe]`-Zeilen aus der `log.txt` aus. |
| `docs/befunde.md` | Was im Code von AutoDrive 3.0.1.4 / Courseplay 8.1.0.3 auffällt. |
| `docs/architektur.md` | Bauplan für den neuen Mod. |
| `tests/` | Lua- und PowerShell-Tests, Nachbildung der Spiel-Funktionen, Testdaten. |
| `tools/test.ps1` | Führt alle Tests aus. |

## Tests

Hier wird test-driven gearbeitet: kein Code ohne Tests.

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\test.ps1
```

- **Lua-Tests** (`tests/test_*.lua`) laufen mit LuaJIT, das sich wie das Lua 5.1 in FS25 verhält (`winget install DEVCOM.LuaJIT`).
  Die Spiel-Funktionen (Zeitgeber, Konsole, Textausgabe usw.) bildet `tests/mocks/engine.lua` nach.
  Die Zeit läuft dort nur, wenn ein Test sie weiterstellt, deshalb sind Zeitmessungen exakt prüfbar.
- **PowerShell-Tests** (`tests/*.Tests.ps1`) laufen mit dem in Windows enthaltenen Pester 3.4.
- Test-Runner: `tests/lib/luaunit.lua` (luaunit 3.3, BSD-Lizenz, Philippe Fremy), übernommen aus Courseplay.

## Messen

Die Skripte werden mit `-ExecutionPolicy Bypass` aufgerufen. Das erlaubt nur diesem einen Aufruf, ein Skript
auszuführen, und ändert keine Systemeinstellung. Ein direktes `.\tools\build.ps1` scheitert, wenn
Windows Skripte blockiert (Standard).

1. Mod bauen und installieren (im Repo-Ordner):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\build.ps1 -Install
   ```
2. Entwicklerkonsole aktivieren (für die `pp*`-Befehle): in
   `Documents\My Games\FarmingSimulator2025\game.xml` unter `<development>` `<controls>true</controls>` setzen.
   Die Konsole öffnet sich dann mit der Taste `^` (deutsche Tastatur).
   Ohne Konsole misst der Mod trotzdem, nur alles unter dem Namen `default`.
3. Im Spiel `FS25_PerfProbe` zusammen mit AutoDrive und Courseplay im Spielstand aktivieren.
   Oben in der Bildmitte erscheint eine gelbe Anzeige (FPS, ms pro Frame für AutoDrive und Courseplay).
4. Jedes Szenario mit `ppTag <name>` starten, z. B. `ppTag ad_3fahrzeuge`, dann 2-3 Minuten spielen.
5. Spiel beenden (oder `ppReport`), dann auswerten:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\analyze.ps1 -OutFile results\lauf1.md
   ```

### Testszenarien

Immer derselbe Spielstand, gleiche Kameraposition, Grafik-Einstellungen nicht ändern.

| Tag | Was |
|---|---|
| `leer` | Kein Fahrzeug fährt. Grundlast der Mods. |
| `ad_fahrt_1` / `ad_fahrt_3` | 1 bzw. 3 AutoDrive-Fahrzeuge zu einem weit entfernten Ziel schicken. |
| `ad_abfahrer_2` | 2 AutoDrive-Abfahrer an einem Drescher (Wegsuche zum Drescher). |
| `cp_feld_1` / `cp_feld_3` | 1 bzw. 3 Courseplay-Feldarbeiter mit vielen Wenden. |
| `cp_abfahrer_2` | Courseplay-Drescher mit 2 Courseplay-Abfahrern. |
| `mix` | Typische eigene Situation mit beiden Mods. |

### Konsolenbefehle

| Befehl | Wirkung |
|---|---|
| `ppTag <name>` | Neues Mess-Segment beginnen. |
| `ppReport` | Summen pro Funktion jetzt in die log.txt schreiben. |
| `ppHud` | Anzeige ein/aus. |
| `ppDetail` | Zusätzlich innere Funktionen messen (Kollisionsprüfung pro Knoten usw.). Kostet selbst Zeit, nur gezielt verwenden. |
| `ppSpike <ms>` | Ab welcher Frame-Zeit ein Ruckler einzeln protokolliert wird (Standard 50). |
| `ppEnable` | Messung aus/ein. |

### Entfernen

`FS25_PerfProbe.zip` aus dem Mod-Ordner löschen bzw. im Spielstand deaktivieren.
