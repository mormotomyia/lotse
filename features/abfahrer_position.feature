# language: de
Funktionalität: Wo fährt der Abfahrer am Häcksler?
  Seitlich nur dort, wo schon geerntet ist und Platz ist, sonst hinter dem Häcksler in der Schneise,
  die der Häcksler gerade freimacht. Der Häcksler-Fahrer kann die Seite selbst vorgeben.
  Fährt der Häcksler im Uhrzeigersinn um das Feld, wird links frei.

  Grundlage:
    Angenommen ein Häcksler fährt mit 10 km/h geradeaus
    Und er erntet 7.5 m breit

  Szenario: Links ist geerntet: links fahren
    Angenommen links vom Häcksler ist schon geerntet
    Und rechts steht noch Bestand
    Dann fährt der Abfahrer links neben dem Häcksler

  Szenario: Rechts ist geerntet: rechts fahren
    Angenommen rechts vom Häcksler ist schon geerntet
    Und links steht noch Bestand
    Dann fährt der Abfahrer rechts neben dem Häcksler

  Szenario: Beide Seiten frei: die Seite, die beim Umrunden frei bleibt
    Angenommen auf beiden Seiten ist schon geerntet
    Und der Häcksler umrundet das Feld im Uhrzeigersinn
    Dann fährt der Abfahrer links neben dem Häcksler

  Szenario: Schneise schneiden: keine Seite frei, hinter dem Häcksler fahren
    Angenommen auf keiner Seite ist schon geerntet
    Dann fährt der Abfahrer hinter dem Häcksler
    Und er bleibt in der Schneise, die der Häcksler freimacht

  Szenario: Hinten mit echtem Abstand, nicht einen halben Meter
    Angenommen auf keiner Seite ist schon geerntet
    Dann ist die Lücke zwischen Häcksler und Abfahrer mindestens 4 m
    Und der Wagen des Abfahrers bleibt in Reichweite des Rohrs

  Szenario: Langsamer Häcksler: der Abfahrer fährt dichter auf
    Angenommen auf keiner Seite ist schon geerntet
    Und der Häcksler fährt 5 km/h
    Dann ist die Lücke zwischen Häcksler und Abfahrer kleiner als bei 10 km/h
    Aber mindestens 3 m

  Szenario: Mit dem Abfahrer hinten fährt der Häcksler höchstens 10 km/h
    Angenommen auf keiner Seite ist schon geerntet
    Und der Häcksler will 15 km/h fahren
    Dann darf der Häcksler höchstens 10 km/h fahren

  Szenario: Mit dem Abfahrer seitlich darf der Häcksler schnell fahren
    Angenommen links vom Häcksler ist schon geerntet
    Und der Häcksler will 20 km/h fahren
    Dann darf der Häcksler 20 km/h fahren

  Szenario: Häcksler bremst: der Abfahrer fährt ihm nicht hinten rein
    Angenommen auf keiner Seite ist schon geerntet
    Und der Abfahrer fährt mit Sicherheitsabstand hinter dem Häcksler
    Wenn der Häcksler bis zum Stillstand bremst
    Dann hält der Abfahrer mit Abstand hinter dem Häcksler

  Szenario: Leicht versetzt dahinter, aber nicht in den Bestand
    Angenommen auf keiner Seite ist schon geerntet
    Und der Abfahrer ist 3 m breit
    Dann fährt er höchstens 2.25 m versetzt hinter dem Häcksler

  Szenario: Der Häcksler-Fahrer gibt die Seite vor
    Angenommen auf beiden Seiten ist schon geerntet
    Und der Häcksler-Fahrer will den Abfahrer rechts haben
    Dann fährt der Abfahrer rechts neben dem Häcksler

  Szenario: Vorgabe geht nicht, weil dort Bestand steht: hinten statt in den Bestand
    Angenommen links vom Häcksler ist schon geerntet
    Und rechts steht noch Bestand
    Und der Häcksler-Fahrer will den Abfahrer rechts haben
    Dann fährt der Abfahrer hinter dem Häcksler

  Szenario: Der Häcksler-Fahrer will ihn hinten haben
    Angenommen links vom Häcksler ist schon geerntet
    Und der Häcksler-Fahrer will den Abfahrer hinten haben
    Dann fährt der Abfahrer hinter dem Häcksler

  Szenario: Häcksler setzt zurück: Abfahrer macht hinten Platz
    Angenommen auf keiner Seite ist schon geerntet
    Wenn der Häcksler rückwärts fährt
    Dann fährt der Abfahrer auch zurück und hält den Abstand
