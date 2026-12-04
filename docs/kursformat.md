# Kursformat (Schnittstelle zwischen Kurs-Erzeugung, Fahrer und Abfahrer)

Ein Kurs ist eine reine Lua-Tabelle ohne Engine-Objekte. Erzeugt wird er von `scripts/course/`,
gefahren von `scripts/drive/`. Der Abfahrer (`scripts/harvest/`) liest daraus, wo das Vorgewende ist
und auf welcher Seite schon geerntet ist.

## Koordinaten

- Welt-Koordinaten in Metern, `x` und `z` wie in GIANTS. Die Höhe (`y`) holt der Fahrer zur Laufzeit vom Terrain.
- Konvention: Ein Fahrzeug, das in Richtung +z schaut, hat seine linke Seite bei +x.
- Feldgrenze: Liste von Punkten `{ x =, z = }`, egal ob im oder gegen den Uhrzeigersinn, ohne Wiederholung des ersten Punktes.

## Kurs

```lua
course = {
    vehicleIndex = 1,        -- 1..nVehicles
    nVehicles = 2,
    workingWidth = 9.0,      -- m, Arbeitsbreite des Ernters
    strategy = "convoy",     -- wie mehrere Ernter aufgeteilt sind (siehe Kurs-Erzeugung)
    waypoints = { wp1, wp2, ... },
}
```

## Wegpunkt

```lua
wp = {
    x = 12.5, z = -40.0,
    section = "headland",    -- "headland" | "row" | "connect" (Verbindungsfahrt ohne Arbeit)
    headlandIndex = 1,       -- nur bei section == "headland": 1 = äußerste Runde
    rowIndex = 7,            -- nur bei section == "row": laufende Nummer der Bahn im ganzen Feld
    turnStart = true,        -- letzter Punkt vor einem Wendemanöver
    turnEnd = true,          -- erster Punkt nach einem Wendemanöver
    harvestedSide = "left",  -- auf welcher Seite (in Fahrtrichtung) schon geerntet ist: "left" | "right" | nil
                             -- nil = beide Seiten stehen noch (Anschneiden), der Abfahrer fährt dann hinterher
}
```

Regeln:
- Auf geraden Stücken liegen die Punkte höchstens 5 m auseinander, in Kurven dichter.
- **Wendemanöver sind nicht im Kurs.** Zwischen einem Punkt mit `turnStart` und dem nächsten mit `turnEnd` erzeugt
  der Fahrer das Manöver zur Laufzeit selbst, passend zu Fahrzeug, Wenderadius und Platz.
- `harvestedSide` muss stimmen, auch beim Wechsel zwischen Vorgewende und Bahnen. Der Abfahrer stellt sich
  immer auf diese Seite, weil dort keine Frucht mehr steht.
