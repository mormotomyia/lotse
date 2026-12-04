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
      | A    | 0         | 300     |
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

  Szenario: Der nächste wird so gerufen, dass er rechtzeitig ankommt
    Angenommen A begleitet bereits den Häcksler
    Und B ist leer und braucht 60 Sekunden bis zum Häcksler
    Wenn A zu 80 Prozent voll ist
    Dann wartet B noch
    Wenn A zu 85 Prozent voll ist
    Dann fährt B zum Häcksler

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

  @offen
  Szenario: Häcksler wartet, bis der neue Abfahrer am Rohr ist
    Angenommen A begleitet bereits den Häcksler
    Und B ist leer und braucht 60 Sekunden bis zum Häcksler
    Wenn A voll ist
    Dann muss der Häcksler anhalten, bis B neben dem Rohr ist

  @offen
  Szenario: Die Ankunftszeit kommt aus dem echten Weg, nicht aus der Luftlinie
    Angenommen B ist in Luftlinie näher, muss aber um das Feld herum fahren
    Dann wird B nach seiner Fahrzeit eingeplant
