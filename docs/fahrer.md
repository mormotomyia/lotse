# Fahrer für Ernter (Drescher, Häcksler)

Der Fahrer lässt einen Ernter einen Feldkurs ([kursformat.md](kursformat.md)) abfahren, wendet selbst am
Vorgewende und liefert dem Abfahrer (`ChopperEscort`) den Zustand des Ernters. Er ist reines Lua ohne
Engine-Aufrufe. Die Anbindung an GIANTS kommt später (siehe unten).

| Datei (`mod/FS25_Lotse/scripts/drive/`) | Was |
|---|---|
| `HarvesterDriver.lua` | Fahrer: Fortschritt, Lenkung, Tempo, Zustand für den Abfahrer, Warten aufs Abladen |
| `DrivePath.lua` | Kurs plus eingefügte Wendemanöver, Suche der eigenen Position, Punkt in Entfernung s |
| `TurnPlanner.lua` | Erzeugt das Wendemanöver aus dem Wenderadius |
| `Dubins.lua` | Dubins-Kurven, aus Courseplay übernommen (MIT-Hinweis von Andrew Walker bleibt) |

## So arbeitet er

1. **Pfad bauen** (beim Anlegen): Zwischen `turnStart` und dem nächsten `turnEnd` wird ein Wendemanöver
   eingefügt. Punkte dazwischen werden ignoriert. Geplant wird mit `turningRadius * turnRadiusMargin`
   (Standard 1,2), damit beim Lenken Reserve bleibt.
2. **Fortschritt**: Pro Update wird der nächstgelegene Pfadpunkt *vor* dem zuletzt bekannten gesucht
   (höchstens 20 m weit). Segmente, die mehr als 90° gegen die Fahrtrichtung zeigen, zählen nicht. So stört
   weder ein überfahrener Wegpunkt noch die benachbarte, entgegengesetzte Bahn. Liegt das Fahrzeug mehr als
   5 m daneben, wird der ganze restliche Pfad durchsucht.
3. **Lenkung**: Pure Pursuit. Das Ziel liegt `Tempo * 1,2 s` (3 bis 8 m) weiter auf dem Pfad.
4. **Tempo**: Arbeitstempo auf Bahnen, Wendetempo in Wenden. Vor Wenden, Kurven (Querbeschleunigung) und
   dem Kursende wird mit 0,5 m/s² vorausschauend gebremst. Am Kursende hält er an (`finished`).
5. **Warten aufs Abladen**: `setWaitForUnload(true)` hält sofort an Ort und Stelle,
   `setWaitForUnload(false)` fährt weiter.

## Wendemanöver

Alle Manöver fahren nur vorwärts und enden genau auf der Linie der nächsten Bahn. Die letzten 4 m
(`turnExitStraight`) sind gerade, damit das Fahrzeug bei `turnEnd` gerade steht.

| Typ | Wann | Form |
|---|---|---|
| `uTurn` | nächste Bahn mindestens 2 × Radius entfernt | Bogen, Gerade, Bogen |
| `bulb` (Birne, Omega) | nächste Bahn näher | erst kurz weg von der nächsten Bahn, große Schleife, zurück |
| `dubins` | kein Bahnwechsel (z. B. Ecke) | kürzeste Dubins-Kurve |

Platzbedarf ins Vorgewende hinein (`turn.depth`): bei der U-Wende Radius + 4 m, bei der Birne bis etwa
2,3 × Radius + 4 m (Radius 6 m, Bahnabstand 2 m: gut 17 m).

## Schnittstelle

```lua
local driver = HarvesterDriver.new(course, { turningRadius = 6, workingSpeed = 3, turnSpeed = 1.5 })
local cmd = driver:update(dt, { x =, z =, dirX =, dirZ =, speed = })   -- speed in m/s
-- cmd.localX, cmd.localZ, cmd.moveForwards, cmd.allowedToDrive, cmd.maxSpeedKmh, cmd.speed, cmd.finished
local state = driver:getState()   -- direkt für ChopperEscort.compute(state, unloader)
```

`getState()` liefert `x, z, dirX, dirZ, speed, turnRate` (rad/s, positiv = links, gelenkte Krümmung ×
Tempo), `pipeSide` (`harvestedSide` des aktuellen Wegpunkts, in der Wende die der gerade fertigen Bahn,
`false` beim Anschneiden), `distanceToHeadland` (m entlang des Pfads bis zum nächsten `turnStart`,
`nil` wenn keiner mehr kommt) und `isTurning`.

## Was die Engine-Anbindung tun muss

- Jedes Frame `driver:update` aufrufen und den Befehl an
  `AIVehicleUtil.driveToPoint(vehicle, dt, acc, cmd.allowedToDrive, cmd.moveForwards, cmd.localX, cmd.localZ, cmd.maxSpeedKmh)`
  geben.
- Als Pose die Mitte der **nicht gelenkten Achse** übergeben (wie der AI-Richtungsknoten). Drescher und
  Häcksler lenken hinten, dort ist es die Vorderachse. Tempo in m/s (`getLastSpeed()` ist km/h).
- `turningRadius` vom Fahrzeug holen (z. B. `maxTurningRadius`, mit angehängtem Schneidwerk ggf. größer).
- Schneidwerk bzw. Pick-up bei `turnStart` heben und bei `turnEnd` senken, Abtanken/Rohr bedienen.
- `setWaitForUnload` setzen, wenn der Tank voll ist und kein Abfahrer da ist.

## Grenzen

- Nur vorwärts, kein K-Turn (Rückwärtswende). Bei schmalem Vorgewende fehlt deshalb eine Lösung.
- Ob das Vorgewende tief genug ist, wird nicht geprüft (Feldgrenze, Hindernisse, Frucht).
- Dubins-Kurven haben Krümmungssprünge. Das fängt nur die Radius-Reserve auf.
- Ecken im Kurs ohne `turnStart` werden einfach nachgefahren. Sie müssen mit dem Wenderadius fahrbar sein.
- Anhänger, Hang und Schlupf sind nicht berücksichtigt. Getestet ist nur im Simulator
  (`tests/sim/Vehicle.lua`, kinematisches Einspurmodell). Dessen Lenkung ist eine Näherung von
  `driveToPoint`, die Abweichung ist in der Datei beschrieben.

## Tests

`tests/test_drive_*.lua`, Simulator und Testkurse in `tests/sim/`. Geprüft wird unter anderem: Gerade mit
< 0,3 m Abweichung, sanfte Kurven, U-Wende und Birne nach links und rechts (Ende < 0,5 m und < 5° neben der
nächsten Bahn, nie mehr Lenkeinschlag als möglich, in der Wende langsamer), Zustand für den Abfahrer,
Anhalten am Kursende und beim Warten.
