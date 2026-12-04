# Neuer Mod: Bauplan

Arbeitsname: **FS25_Lotse**. Der Name lässt sich später ändern.

## Ziel

Ein Mod ersetzt im Alltag AutoDrive und Courseplay für diese Aufgaben:

1. **Hinfahren**: Ein Fahrzeug fährt über das Straßennetz zu einem Ziel.
2. **Transport**: An A abholen bzw. beladen, nach B fahren und dort abladen, auf Wunsch wiederholen.
3. **Abfahren** bei Drescher **und** Häcksler. Den Ernter fährt Courseplay oder der Spieler selbst.
4. **Abstimmung zwischen Fahrzeugen**:
   - Der passende Abfahrer wird gerufen, und Abfahrer übergeben an den nächsten.
   - Bei Gegenverkehr wird rechts ausgewichen.
   - Fahrzeuge blockieren sich nicht gegenseitig.

Rahmen:
- **Nur Einzelspieler.** Es gibt keine Netzwerk-Synchronisation.
- **Das AutoDrive-Straßennetz wird weiterverwendet**, die Routen musst du also nicht neu anlegen. AutoDrive bleibt dafür installiert. Den eigenen Feldkurs des Ernters fährt weiterhin Courseplay.
- **Lizenz: GPL-3.0-or-later** (entschieden am 04.12.2026, Text in `LICENSE`). Andere dürfen den Mod nutzen und weitergeben.
  - **Courseplay** (GPL-3.0-or-later): Gute Teile übernehmen wir direkt, z. B. Kurs-Erzeugung auf dem Feld, Hybrid A* und Dubins/Reeds-Shepp. Der Copyright-Kopf der Datei bleibt erhalten, ergänzt um einen Hinweis, was wir geändert haben.
  - **AutoDrive** (MIT, LICENSE im GitHub-Repo Stephan-S/FS25_AutoDrive): Darf ebenfalls übernommen werden. Der MIT-Hinweis „Copyright (c) 2024 Stephan Schlosser“ muss bei übernommenem Code erhalten bleiben.
  - **Übernommener Code bekommt Tests**, bevor wir ihn ändern. Erst sichern Tests das bisherige Verhalten ab, dann wird umgebaut.
- **Multiplayer:** vorerst nur Einzelspieler. Ob und wie Multiplayer geht, klären wir später.
- **Test-driven:** Kein Code ohne Tests (siehe README).

## Lehren aus AutoDrive und Courseplay

Was wir anders machen (Details in [befunde.md](befunde.md)):

| Problem heute | Lösung im neuen Mod |
|---|---|
| Fahrzeug steht still, während es den Weg berechnet. | Es fährt mit einem vorläufigen Weg los, der laufend verbessert wird. |
| Courseplay: bis zu 20 ms Rechenzeit pro Fahrzeug und Frame. | Ein **gemeinsames Rechenbudget** für alle Fahrzeuge, z. B. 3 ms pro Frame. Das Dringendste wird zuerst gerechnet. |
| AutoDrive: immer nur ein Fahrzeug darf rechnen, reihum alle 3 s. | Alle Fahrzeuge teilen sich das Budget. Es gibt keine Warteschlange mit festen Pausen. |
| Es wird zur *alten* Position des Ernters geplant. | Wir **sagen vorher**, wo der Ernter sein wird. Fährt Courseplay, lesen wir seinen Kurs aus, sonst rechnen wir mit Richtung und Tempo. |
| Unterwegs wird nicht neu geplant. | Fortlaufend nachplanen, solange das Ziel sich bewegt. |
| AutoDrive fährt im Notfall durch die Frucht. | Frucht hat hohe Kosten, wird aber nie einfach abgeschaltet. Gibt es keinen Weg, wartet das Fahrzeug, statt durch die Frucht zu fahren. |
| Der Anhänger wird kaum geprüft. | Das ganze Gespann wird als Fläche gegen Frucht und Hindernisse geprüft. |
| Courseplay ruft einen Abfahrer am anderen Ende der Karte. | Der Abfahrer wird nach **echter Ankunftszeit** gewählt, also Weglänge plus Füllstand, nicht nach Luftlinie. |
| Es gibt keine Übergabe zwischen Abfahrern. | Der nächste Abfahrer fährt los, bevor der aktuelle voll ist. |
| Fahrzeuge fahren frontal aufeinander zu. | Auf Strecken in beide Richtungen fährt jedes Fahrzeug **rechts versetzt**. Engstellen und Kreuzungen werden reserviert. |

## Aufbau in Schichten

```
Jobs           Hinfahren | Transport | Abfahren (Drescher, Häcksler)
Koordination   Abfahrer-Auswahl + Übergabe | Verkehr (rechts fahren, Reservierungen)
Planung        Straßen-Route (A* im AD-Netz) | Feld-Weg (Hybrid A*) | Rechenbudget
Fahren         Weg folgen (Lenkung, Tempo, Gespann)
Grundlage      AD-Netz einlesen | Fahrzeug übernehmen | Fruchtkarte | Messung
```

- **AD-Netz einlesen**: Wegpunkte und Ziele aus dem laufenden AutoDrive übernehmen und in eine kompakte eigene Struktur bringen. Ändert sich das Netz im AD-Editor, wird es neu eingelesen.
- **Straßen-Route**: A* im Netz. Ergebnisse werden zwischengespeichert, weil viele Fahrzeuge dieselben Wege fahren. Belegte Strecken kosten mehr.
- **Feld-Weg**: Hybrid A* nach dem Vorbild von Courseplay, aber im gemeinsamen Budget. Die Frucht wird pro Feld als Kostenraster zwischengespeichert, statt bei jedem Schritt das Spiel abzufragen.
- **Fahren**: Dem Weg mit vorausschauender Lenkung folgen. Das Tempo richtet sich nach Kurven und Abstand zum Vordermann.
- **Ernte-Koordination**: Pro Ernter ein Koordinator. Er kennt die vorhergesagte Position, den Füllstand und die Ankunftszeit aller Abfahrer. Beim Häcksler hält er den Abfahrer neben dem Rohr und regelt den Abstand in Längs- und Querrichtung.

## Reihenfolge

Alle drei Funktionen kommen. **Das Abfahren an Häcksler und Drescher kommt zuerst**, weil es heute am schlechtesten
funktioniert. Bis der Transport fertig ist, kann AutoDrive die volle Ladung wegfahren.

| Meilenstein | Inhalt | Was du testen kannst |
|---|---|---|
| **M0** Grundgerüst | Mod lädt, übernimmt ein Fahrzeug und lenkt es auf einen Punkt bzw. folgt einem Weg | Per Konsole ein Fahrzeug einem anderen hinterherfahren lassen |
| **M1** Häcksler abfahren | Begleitverhalten (siehe unten), Vorhersage, Wechsel bei voll | 2 Abfahrer an einem Courseplay- oder Spieler-Häcksler |
| **M2** Drescher abfahren | Treffpunkt, Auswahl nach Ankunftszeit, Übergabe | 2 Abfahrer an einem Courseplay-Drescher |
| **M3** Feld-Weg | Hybrid A* mit Frucht-Kosten, vom Feld aufs Netz und zurück, Rechenbudget | Abfahrer fährt vom Feldrand zum Ernter, ohne durch die Frucht zu fahren |
| **M4** Hinfahren + Transport | Fahren im AD-Netz, Beladen/Abladen, Schleifen A→B→A | Ladung selbst wegfahren lassen, AutoDrive wird nicht mehr gebraucht |
| **M5** Verkehr | Rechts fahren, Begegnungen, Reservierungen | Gegenverkehr auf schmalen Wegen |
| **M6** Bedienung | HUD statt Konsole | - |

### Begleitverhalten am Häcksler (Vorgabe)

So wie es in der Praxis aussieht:
- Der Abfahrer fährt neben dem Rohr und hält Abstand und Position in Längs- und Querrichtung.
- **Lenkt der Häcksler zur Seite des Abfahrers**, auch nur leicht, weicht der Abfahrer sofort weiter zur Seite aus.
- **Vor dem Vorgewende** gibt der Abfahrer mehr Raum.
- **Beim Wenden** ordnet er sich hinter oder schräg hinter dem Häcksler ein, damit der frei rangieren kann. Danach setzt er sich wieder ans Rohr.
- **Beim Anschneiden** (keine freie Seite) fährt er hinter dem Häcksler.
- Ist der Abfahrer voll, übernimmt der nächste, ohne Lücke.

## Wie getestet wird

- **Im Spiel**: Nach jedem Meilenstein testest du, und ich werte die `log.txt` aus.
- **Ohne Spiel**: Begleitverhalten, Planer, Vorhersage und Abfahrer-Auswahl sind reines Lua und werden zuerst als Tests geschrieben (LuaJIT, `tools/test.ps1`).
