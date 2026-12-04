# language: de
Funktionalität: Der Häcksler sagt dem Abfahrer, was in den nächsten Metern kommt
  Der Häcksler schaut nicht nur 5 m voraus, sondern mindestens so weit, wie Häcksler und Abfahrer
  hintereinander lang sind, und mindestens 5 s Fahrzeit. Ändert sich dort etwas, erfährt der Abfahrer es
  vorher, nicht erst, wenn es passiert.

  Grundlage:
    Angenommen ein Häcksler fährt mit 10 km/h geradeaus
    Und links vom Häcksler ist schon geerntet
    Und der Abfahrer fährt links neben dem Häcksler

  @offen
  Szenario: Vorgewende kommt: der Abfahrer weiß es vorher
    Wenn das Vorgewende in 15 m beginnt
    Dann weiß der Abfahrer, dass in 15 m das Vorgewende beginnt
    Und er gibt schon jetzt mehr Platz

  @offen
  Szenario: Die freie Seite endet: rechtzeitig nach hinten
    Wenn links in 15 m wieder Bestand steht
    Dann wechselt der Abfahrer schon jetzt hinter den Häcksler
    Und er ist hinten, bevor der Bestand beginnt

  @offen
  Szenario: Die Seite wechselt: hinten herum auf die andere Seite
    Wenn in 20 m links Bestand und rechts geerntet ist
    Dann fährt der Abfahrer hinter dem Häcksler auf die rechte Seite
    Und er fährt nicht vor dem Häcksler herum

  @offen
  Szenario: Kurve kommt: der Abfahrer stellt sich vorher darauf ein
    Wenn der Kurs in 15 m nach links abbiegt
    Dann weicht der Abfahrer schon vor der Kurve aus

  @offen
  Szenario: Das Ende des Feldstücks kommt: der Häcksler fährt nicht weiter vor
    Wenn der Häcksler in 10 m am Ende ist und dort nicht weiterfährt
    Dann fährt der Abfahrer nicht neben das Ende hinaus

  @offen
  Szenario: Die Vorausschau reicht mindestens über das ganze Gespann
    Angenommen der Häcksler ist 9 m lang
    Und der Abfahrer mit Wagen ist 16 m lang
    Dann schaut der Häcksler mindestens 30 m voraus

  @offen
  Szenario: Schnell gefahren: die Vorausschau reicht mindestens 5 Sekunden
    Angenommen der Häcksler fährt 30 km/h zum nächsten Feldstück
    Dann schaut der Häcksler mindestens 42 m voraus

  @offen
  Szenario: Nichts ändert sich: es wird nichts neu gerechnet
    Wenn sich in den nächsten 15 m nichts ändert
    Dann bekommt der Abfahrer keine neue Nachricht
