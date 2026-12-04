# language: de
Funktionalität: Abfahrer stimmen sich am Häcksler ab
  Die Abfahrer reden miteinander, statt dumm zu warten: Der nächste wird nach seiner Ankunftszeit
  ausgesucht und so früh gerufen, dass er da ist, wenn der aktuelle voll ist.

  Grundlage:
    Angenommen ein Abfahrer fasst 40000 Liter
    Und der Häcksler füllt 100 Liter pro Sekunde

  Szenario: Der schnellste kommt, nicht der erste in der Liste
    Angenommen diese Abfahrer:
      | Name | Füllstand | Anfahrt |
      | A    | 0         | 100     |
      | B    | 0         | 20      |
    Wenn die Abfahrer verteilt werden
    Dann begleitet B den Häcksler
    Und A wartet

  Szenario: Ein beladener Abfahrer wird nicht geschickt, auch wenn er näher ist
    Angenommen diese Abfahrer:
      | Name | Füllstand | Anfahrt |
      | A    | 50        | 5       |
      | B    | 0         | 60      |
    Wenn die Abfahrer verteilt werden
    Dann begleitet B den Häcksler

  Szenario: Es wird nur ein Ersatz gerufen
    Angenommen A begleitet bereits den Häcksler
    Und B ist leer und braucht 60 Sekunden bis zum Häcksler
    Und C ist leer und braucht 61 Sekunden bis zum Häcksler
    Wenn A zu 90 Prozent voll ist
    Dann fährt B zum Häcksler
    Und C wartet

  Szenario: Übergabe ohne Lücke
    Angenommen A begleitet bereits den Häcksler
    Und B wartet schon hinter dem Häcksler
    Wenn A voll ist
    Dann fährt A zum Abladen
    Und B begleitet den Häcksler
    Und der Häcksler muss nicht anhalten

  Szenario: Der Häcksler hält nur an, wenn wirklich niemand übernehmen kann
    Angenommen A begleitet bereits den Häcksler
    Wenn A voll ist
    Dann fährt A zum Abladen
    Und der Häcksler muss anhalten

  Szenario: Ein abgeladener Abfahrer ist wieder dran
    Angenommen A begleitet bereits den Häcksler
    Und A ist voll und fährt zum Abladen
    Wenn A wieder leer ist
    Dann begleitet A den Häcksler
    Und der Häcksler muss nicht anhalten

  Szenario: Zweiten Abfahrer spätestens beim eingestellten Füllstand rufen
    Angenommen der zweite Abfahrer wird spätestens bei 50 Prozent gerufen
    Und A begleitet bereits den Häcksler
    Und B ist leer und braucht 20 Sekunden bis zum Häcksler
    Wenn A zu 49 Prozent voll ist
    Dann wartet B noch
    Wenn A zu 50 Prozent voll ist
    Dann fährt B zum Häcksler

  Szenario: Gerufen wird nach dem gemessenen Durchsatz, nicht nach einem festen Wert
    Angenommen A begleitet bereits den Häcksler
    Und B ist leer und braucht 60 Sekunden bis zum Häcksler
    Und der Häcksler hat in den letzten 20 Sekunden 200 Liter pro Sekunde geerntet
    Dann wird B früher gerufen als bei 100 Litern pro Sekunde

  Szenario: Der Ertrag kann sich verdoppeln: B wird so früh gerufen, dass es trotzdem reicht
    Angenommen A begleitet bereits den Häcksler
    Und B ist leer und braucht 60 Sekunden bis zum Häcksler
    Und B braucht 10 Sekunden zum Aufholen und Einstellen
    Wenn A zu 50 Prozent voll ist
    Dann wartet B noch
    Wenn A zu 60 Prozent voll ist
    Dann fährt B zum Häcksler
    # 40000 l, 100 l/s gemessen, gerechnet wird mit 200 l/s und 10 % Reserve. B braucht 60 s + 10 s.
    # bei 50 %: (90 % - 50 %) * 40000 l / 200 l/s = 80 s, das reicht noch
    # bei 60 %: (90 % - 60 %) * 40000 l / 200 l/s = 60 s, jetzt muss B los

  @offen
  Szenario: Wer nicht gebraucht wird, wartet am Feldrand und nicht irgendwo
    Angenommen A begleitet bereits den Häcksler
    Und B ist leer und noch nicht gerufen
    Dann wartet B am Feldrand im Vorgewende

  Szenario: Bei 0 Prozent fahren beide Abfahrer immer mit
    Angenommen der zweite Abfahrer wird bei 0 Prozent gerufen
    Und A begleitet bereits den Häcksler
    Und B ist leer und braucht 20 Sekunden bis zum Häcksler
    Dann fährt B zum Häcksler
    Und B wartet danach hinter dem Häcksler, bis A voll ist

  Szenario: Wechsel, sobald der neue in Reichweite des Rohrs ist
    Angenommen A begleitet bereits den Häcksler
    Und B wartet schon hinter dem Häcksler
    Wenn A voll ist
    Dann begleitet B den Häcksler
    Und B fährt an die Position am Rohr
    Und der Häcksler fährt weiter

  Szenario: Kein zweiter Abfahrer: ab 98 Prozent sanft langsamer werden
    Angenommen A begleitet bereits den Häcksler
    Und es gibt keinen zweiten Abfahrer
    Wenn A zu 97 Prozent voll ist
    Dann fährt der Häcksler mit voller Geschwindigkeit
    Wenn A zu 99 Prozent voll ist
    Dann fährt der Häcksler langsamer
    Wenn A voll ist
    Dann steht der Häcksler

  Szenario: Der zweite kommt zu spät: sanft langsamer werden und auf ihn warten
    Angenommen A begleitet bereits den Häcksler
    Und B ist leer und braucht 60 Sekunden bis zum Häcksler
    Wenn A voll ist
    Dann steht der Häcksler
    Wenn B in Reichweite des Rohrs ist
    Dann fährt der Häcksler weiter

  @offen
  Szenario: Die Ankunftszeit kommt aus dem echten Weg, nicht aus der Luftlinie
    Angenommen B ist in Luftlinie näher, muss aber um das Feld herum fahren
    Dann wird B nach seiner Fahrzeit eingeplant
