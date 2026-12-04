# Feldkurs für 1 bis 4 Ernter

Erzeugt die Kurse für Mähdrescher oder Häcksler auf einem Feld, im Format von [kursformat.md](kursformat.md).
Reines Lua ohne Engine-Aufrufe, Code in `mod/FS25_Lotse/scripts/course/`, Tests in `tests/test_course_*.lua`.

| Datei | Was |
|---|---|
| `CourseGeometry.lua` | Polygon-Helfer: Fläche, innen/außen, Versatz nach innen, Bahn-Koordinaten, Schnittpunkte |
| `HeadlandPlan.lua` | Aus Courseplay übernommen: Rundenzahl auf Vielfaches der Ernter-Zahl, Runden reihum verteilen, Länge des Übergangs zur nächsten Runde |
| `CourseCoverage.lua` | Raster über das Feld: wann jede Zelle zuerst geerntet wird und von wie vielen Durchgängen |
| `ConflictChecker.lua` | Fährt alle Kurse gleichzeitig ab und meldet kleinsten Abstand und Gegenverkehr |
| `FieldCourse.lua` | Der Generator: `FieldCourse.generate(p)` |

Ladereihenfolge in `modDesc.xml`: CourseGeometry, HeadlandPlan, CourseCoverage, ConflictChecker, FieldCourse.

## Aufruf

```lua
local courses, err = FieldCourse.generate({
    boundary = { { x =, z = }, ... },   -- Feldgrenze
    workingWidth = 9.0,                 -- m
    headerWidth = 10.5,                 -- m, >= workingWidth (Schneidwerk steht über)
    nVehicles = 2,                      -- 1..4
    nHeadlands = 2,                     -- Vorgewende-Runden, >= 0
    turningRadius = 6.0,                -- m
    rowAngle = nil,                     -- rad, Standard: entlang der längsten Feldkante
})
-- courses[v] = { vehicleIndex, nVehicles, workingWidth, headerWidth, strategy = "lands", startDelay, waypoints }
```

Bei ungültiger Eingabe oder nicht unterstütztem Feld: `nil` und eine Fehlermeldung.

**Ergänzungen zum Kursformat** (bitte in `kursformat.md` aufnehmen):
- `course.headerWidth` (m).
- `course.startDelay`: so viele Meter (bei gleicher Geschwindigkeit) wartet das Fahrzeug am ersten Wegpunkt, bevor es losfährt.
- Vorgewende-Ecke, die das Fahrzeug mit seinem Wenderadius nicht ausfahren kann: zwei Wegpunkte **am selben Ort**,
  der erste mit `turnStart`, der zweite mit `turnEnd`. Der Fahrer wendet dort von der alten in die neue Richtung.

## Strategie „lands" (Beete) und warum

**Was Courseplay macht** (`FieldworkCourseMultiVehicle.lua`): Die Ernter fahren als Konvoi. Der Mittelteil wird mit
der Summe der Arbeitsbreiten erzeugt, jedes Fahrzeug fährt seitlich versetzt. Am Bahnende wendet der Vorderste
in die nächste Gruppenbahn und kommt zurück, während die Hinteren noch in der alten Bahn hinfahren. Die neue Bahn
des einen liegt direkt neben der alten Bahn des anderen: **Gegenverkehr auf Nachbarbahnen** mit überlappenden
Schneidwerken. Außerdem kreuzen sich die Wendewege. Genau das ist die Beschwerde über bestehende Mods.
Die Tests zeigen, dass der Prüfer so etwas erkennt (`testNaiveSplitIsDetected`, `testReversingOneLandIsANaiveSplitAndIsDetected`).

**Was wir machen:**
1. **Vorgewende zuerst**, alle in derselben Drehrichtung. Rundenzahl und Verteilung wie Courseplay (aufrunden auf
   ein Vielfaches der Ernter, Runden reihum). Jeder beginnt seine Runden so, dass er genau hinter der ersten Bahn
   seines Beets aufhört. Dadurch fährt der äußere Ernter immer vor dem inneren.
2. **`startDelay`**: Wer weniger Vorgewende hat, startet später. Alle verlassen das Vorgewende im selben Moment.
   Keiner wendet auf einem Vorgewende, das noch geerntet wird.
3. **Beete**: Die Bahnen (gleichmäßig verteilt, höchstens eine Arbeitsbreite Abstand) werden in nVehicles
   zusammenhängende Beete mit etwa gleicher Arbeit geteilt. Jeder Ernter fährt sein Beet hin und her, **alle Beete
   in dieselbe Richtung**. Eine Beet-Grenze wird vom einen Nachbarn ganz am Anfang und vom anderen ganz am Ende
   geerntet, die beiden treffen sich dort nie.
4. **Zeitregel an der Beet-Grenze** (`splitLands`): Ein Ernter darf seine letzte Bahn erst erreichen, wenn der
   Nachbar seine erste Bahn mindestens 50 m (`landClearance`) vorher verlassen hat. Sonst wird die Grenze verschoben,
   notfalls gibt es einen Fehler („no safe split", dann weniger Ernter).
5. **Mindestabstand**: Ernter in verschiedenen Beeten sind mindestens zwei Bahnen auseinander. Deshalb muss gelten
   2 × Bahnabstand ≥ headerWidth + 1 m, sonst Fehler.

Warum nicht Konvoi mit Versatz: Bei gleicher Geschwindigkeit holt der innere Ernter in jeder Kurve auf (pro
90°-Ecke etwa 2 Arbeitsbreiten), der Versatz ist nach wenigen Runden weg. Beim Wenden bleibt das Problem oben.
Beete brauchen keine Abstimmung während der Arbeit, jeder Ernter hat seinen eigenen Abfahrer-Bereich.

## harvestedSide

Wird aus dem geplanten Zeitablauf berechnet (`CourseCoverage`): Eine Seite gilt als geerntet, wenn die Stelle eine
Arbeitsbreite daneben von einem *anderen* Durchgang (Bahn oder Vorgewende-Runde, auch eines anderen Ernters) vorher
geerntet wurde und im Feld liegt. Sind beide Seiten frei, gilt `preferredSide` (Standard `left`, Rohr des Dreschers).
- Äußerste Vorgewende-Runde: `nil` (außen ist Feldrand).
- Erste Bahn ohne Vorgewende und die erste Bahn jedes weiteren Beets: `nil` (Anschneiden, Abfahrer fährt hinterher).

## Unterstützt

- Rechtecke, gedrehte Rechtecke, konvexe Vielecke, runde Felder mit dichter Grenze, L-Form (beide Richtungen,
  Bahnen längs und quer).
- 1 bis 4 Ernter, 0 bis n Vorgewende-Runden, beliebiger Bahnwinkel.
- Dichte Feldgrenzen wie im Spiel (Punkte, die weniger als 5 cm von der Geraden abweichen, werden entfernt).
- Mit Vorgewende reichen die Bahnen so weit, wie ihr Schnittstreifen ins Innere ragt. Schräge Enden und
  schmale Stufen bleiben so nicht stehen, die Bahn läuft dafür teils über das schon geerntete Vorgewende.

Geprüft in den Tests: kein Gegenverkehr, Abstand immer ≥ headerWidth + 1 m, Abdeckung ≥ 98 %, keine Lücke größer
als eine Arbeitsbreite², doppelt geerntet ≤ 5 %. Eine Zufallsprüfung über 500 Felder fand keinen unsicheren Kurs.

## Prüfmodell (ConflictChecker)

- Alle fahren gleich schnell, Zeit in gefahrenen Metern. Vor dem Start und nach dem Ende steht das Fahrzeug am
  ersten bzw. letzten Wegpunkt und zählt als Hindernis.
- **Wendemanöver werden als gerade Verbindung gleicher Geschwindigkeit angenähert.** Echte Wenden dauern länger.
- Gegenverkehr: Fahrtrichtungen mehr als 135° auseinander, aufeinander zu, näher als 50 m und seitlich weniger als
  headerWidth + Rand auseinander.

## Grenzen und nächste Schritte

- **Gleiche Geschwindigkeit ist nur das Modell.** Im Spiel sollte der Fahrer (a) am Beginn seines Beets warten, bis
  alle Ernter das Vorgewende beendet haben (statt `startDelay` nur abzuwarten), und (b) vor der letzten Bahn prüfen,
  ob der Nachbar seine erste Bahn verlassen hat. Vorschlag: Wegpunkt-Flag `waitForGroup` bzw. Grenzbahn-Info im Kurs.
- Felder, die eine Bahn mehrfach schneidet (U-Form, konkav quer zur Bahnrichtung): Fehler. Später in Blöcke
  teilen wie Courseplay (`Block.lua`, `Center.lua`).
- Inseln im Feld: nicht unterstützt.
- Ohne Vorgewende bleiben an schrägen Rändern und Stufen kleine Lücken (die Bahnmitte bleibt im Feld).
- Mit Vorgewende und schrägen Rändern bis etwa 10 % doppelt geerntet (Bahnenden über dem Vorgewende).
- Vorgewende-Ecken sind scharf (Wende durch den Fahrer), nicht mit dem Wenderadius gerundet. Übergang zur nächsten
  Runde ist eine gerade Schräge mit Courseplays Übergangslänge, kein Dubins-Pfad.
- Versatz nach innen mit einfacher Gehrung: sehr zerklüftete Grenzen oder viele Runden auf kleinen Feldern geben
  den Fehler „field too small".
- Ungleich lange Bahnen (runde Felder, L-Formen) können bei 4 Erntern „no safe split" ergeben.
