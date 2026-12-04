# Befunde aus dem Code (noch ungemessen)

Untersucht: AutoDrive 3.0.1.4 und Courseplay 8.1.0.3, so wie sie im lokalen Mod-Ordner liegen.
Alles hier ist aus dem Lesen des Codes abgeleitet. Was davon im Spiel wirklich zählt, soll die Messung zeigen.

## Courseplay

**Wegsuche (Wenden, Anfahrt aufs Feld, Abfahrer) wird über Frames verteilt, aber mit großem Budget pro Fahrzeug.**

- `scripts/pathfinder/HybridAStar.lua:629-637`: Die Schleife bricht nach `yieldAfter` Iterationen
  **oder** nach 20 ms ab und macht im nächsten Frame weiter (`PathfinderController:update` ruft dazu `resume()` auf).
- `yieldAfter` ist 100 (`PathfinderUtil.lua:424/426`), das Maximum 40 000 Iterationen (`HybridAStar.lua:491`).
  Eine Suche kann also bis zu 400 Frames dauern, also mehrere Sekunden.
- In dieser Zeit steht das Fahrzeug still (`PathfinderController:getDriveData` gibt Geschwindigkeit 0 zurück).
- Jedes Fahrzeug, das gerade sucht, darf bis zu 20 ms pro Frame verbrauchen. Bei 3 Fahrzeugen sind das bis zu 60 ms,
  das reicht für einen FPS-Einbruch von 60 auf unter 15.
- Teurer Teil pro Iteration vermutlich: Kollisionsprüfung pro Knoten (`PathfinderConstraints:isValidNode`,
  `PathfinderCollisionDetector:findCollidingShapes` mit `overlapBox`) und Dubins/Reeds-Shepp pro Nachfolger
  (`HybridAStar.lua:687`).
- `initRun` (Prüfung eines direkten Weges vor der eigentlichen Suche) läuft ohne Unterbrechung.
- Der Kommentar „GIANTS hat Coroutines entfernt“ (`HybridAStar.lua:33-49`) ist für die Verteilung über Frames
  nicht entscheidend: die Unterbrechung ist inzwischen von Hand gebaut (Rückgabe `done = false`).

## AutoDrive

**Die Wegsuche abseits des Straßennetzes läuft für immer nur ein Fahrzeug gleichzeitig.**

- `scripts/Manager/Scheduler.lua`: `ADScheduler` hält eine Warteschlange. Alle 3 s (`UPDATE_TIME = 3000`) wird
  reihum genau ein Fahrzeug aktiv geschaltet. Alle anderen pausieren (`addDelayTimer(5000)`).
- Kommt ein Fahrzeug dazu, während schon eins sucht, wartet es erstmal 5 s.
- Rechenschritte pro Frame: 2-8 (`MIN/MAX_STEPS_PER_FRAME`), beim neuen Pfadfinder mal 20 (`PathFinderModule.lua:911`).
  Die Zahl wird gesenkt, wenn die aktuellen FPS unter dem Durchschnitt liegen.
  Auf einem ohnehin langsamen Rechner bleibt sie also beim Minimum.
- Folge: Die Wartezeit wächst linear mit der Zahl der Fahrzeuge, die gleichzeitig einen Weg brauchen. Gleichzeitig
  kostet das pro Frame wenig. Das passt zu „ultra langsam, aber ruckelt nicht“.
- Korrektur zu einer ersten Vermutung: `PathFinderModule.MAX_PATHFINDER_STEPS_PER_FRAME = 2` (Zeile 63) wird
  offenbar nirgends verwendet. Entscheidend ist der Scheduler.

**Straßennetz-Routing läuft am Stück.**

- `scripts/PathCalculation.lua` (`ADPathCalculator:GetPath`): Suche im Wegpunkt-Netz in einem Frame,
  `MAX_ITERATIONS = 10 000 000`. Auf großen Netzen ein möglicher Einzel-Ruckler beim Losfahren. Muss gemessen werden.

## Was die Messung klären soll

1. Wie viele ms pro Frame kostet eine Courseplay-Wegsuche wirklich, und wie lange dauert sie? (`P`-Zeilen, Klasse `HybridAStar*`)
2. Welcher Teil davon ist Kollisionsprüfung? (`ppDetail`, dann `PathfinderConstraints.isValidNode` vs. `HybridAStar.run`)
3. Wie lange warten AutoDrive-Fahrzeuge in der Warteschlange gegenüber der reinen Rechenzeit? (`P`-Zeilen, Spalte Warte-Frames)
4. Gibt es Ruckler durch `ADPathCalculator.GetPath`? (`S`-Zeilen)
5. Grundlast ohne Wegsuche: was kosten AutoDrive und Courseplay pro Frame, wenn Fahrzeuge einfach fahren?
