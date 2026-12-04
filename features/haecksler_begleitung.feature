# language: de
Funktionalität: Abfahrer begleitet den Häcksler
  Der Abfahrer fährt neben dem Rohr und macht dem Häcksler Platz, so wie ein Fahrer es tun würde.
  Lenkstärken: "ganz leicht" 0,01 rad/s, "leicht" 0,02 rad/s, "deutlich" 0,06 rad/s, "scharf" 0,4 rad/s.

  Grundlage:
    Angenommen ein Häcksler fährt mit 10 km/h geradeaus
    Und das Rohr zeigt nach rechts
    Und der Abfahrer fährt neben dem Rohr

  Szenario: Neben dem Rohr mitfahren
    Dann fährt der Abfahrer neben dem Häcksler
    Und er fährt 7 m seitlich vom Häcksler
    Und er fährt genauso schnell wie der Häcksler

  Szenario: Schon ganz leichtes Einlenken zum Abfahrer hin macht Platz
    Wenn der Häcksler ganz leicht nach rechts lenkt
    Dann weicht der Abfahrer zur Seite aus
    Und er fährt mindestens 8.5 m seitlich vom Häcksler

  Szenario: Je stärker der Häcksler zum Abfahrer lenkt, desto mehr Platz
    Wenn der Häcksler leicht nach rechts lenkt
    Und danach deutlich nach rechts lenkt
    Dann ist der Abstand beim deutlichen Lenken größer als beim leichten

  Szenario: Lenken vom Abfahrer weg ändert nichts
    Wenn der Häcksler deutlich nach links lenkt
    Dann fährt der Abfahrer neben dem Häcksler
    Und er fährt 7 m seitlich vom Häcksler

  Szenario: Scharfes Einlenken zum Abfahrer hin: zurückfallen lassen
    Wenn der Häcksler scharf nach rechts lenkt
    Dann lässt sich der Abfahrer hinter den Häcksler zurückfallen
    Und er fährt mindestens 12 m hinter dem Häcksler

  Szenario: Vor dem Vorgewende mehr Platz geben
    Wenn das Vorgewende noch 20 m entfernt ist
    Dann gibt der Abfahrer vor dem Vorgewende mehr Platz
    Und er fährt mindestens 9.5 m seitlich vom Häcksler
    Und er fährt mindestens 6 m hinter dem Häcksler

  Szenario: Vorgewende noch weit weg
    Wenn das Vorgewende noch 40 m entfernt ist
    Dann fährt der Abfahrer neben dem Häcksler

  Szenario: Wenden vom Abfahrer weg: schräg dahinter warten
    Wenn der Häcksler am Vorgewende nach links wendet
    Dann wartet der Abfahrer schräg hinter dem Häcksler
    Und er fährt mindestens 12 m hinter dem Häcksler

  Szenario: Wenden zum Abfahrer hin: direkt dahinter warten
    Wenn der Häcksler am Vorgewende nach rechts wendet
    Dann wartet der Abfahrer direkt hinter dem Häcksler
    Und er fährt mindestens 12 m hinter dem Häcksler

  Szenario: Nach der Wende erst zur Seite, dann nach vorn
    Angenommen der Abfahrer steht 12 m direkt hinter dem Häcksler
    Wenn der Häcksler wieder geradeaus fährt
    Dann fährt der Abfahrer zuerst zur Seite
    Und er fährt nicht weiter nach vorne

  Szenario: Anschneiden: noch keine freie Seite
    Angenommen auf keiner Seite ist schon geerntet
    Dann fährt der Abfahrer hinter dem Häcksler her

  Szenario: Weit zurück: mit bis zu 40 km/h über das Feld aufholen
    Angenommen der Abfahrer ist 50 m zu weit hinten
    Dann fährt er 40 km/h

  Szenario: Nie schneller als 40 km/h auf dem Feld
    Angenommen der Abfahrer ist 200 m zu weit hinten
    Dann fährt er höchstens 40 km/h

  Szenario: Kurz vor dem Ziel rechtzeitig auf Häcksler-Tempo bremsen
    Angenommen der Abfahrer ist 3 m zu weit hinten
    Dann fährt er schneller als der Häcksler
    Aber höchstens so schnell, dass er bis zum Ziel auf Häcksler-Tempo bremsen kann

  Szenario: Schneller Häcksler mit 20 km/h: der Abfahrer kommt mit
    Angenommen der Häcksler fährt 20 km/h
    Und der Abfahrer ist 20 m zu weit hinten
    Dann fährt er schneller als der Häcksler

  Szenario: Zu weit vorne: langsamer werden, aber nie rückwärts
    Angenommen der Abfahrer ist 50 m zu weit vorne
    Dann bleibt er stehen und fährt nicht rückwärts

  Szenario: Häcksler steht: Lenken bewegt den Abfahrer nicht
    Angenommen der Häcksler steht
    Wenn der Häcksler scharf nach rechts lenkt
    Dann fährt der Abfahrer neben dem Häcksler
