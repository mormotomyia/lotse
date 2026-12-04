# language: de
Funktionalität: Wegberechnung kostet keine FPS und niemand wartet auf sie
  Heute steht ein Courseplay-Fahrzeug still, während es rechnet, und darf dabei bis zu 20 ms pro Frame verbrauchen.
  AutoDrive lässt immer nur ein Fahrzeug gleichzeitig rechnen.

  @offen
  Szenario: Alle Fahrzeuge zusammen rechnen höchstens 3 ms pro Frame
    Angenommen 4 Fahrzeuge brauchen gleichzeitig einen neuen Weg
    Dann rechnen alle 4 zusammen höchstens 3 ms pro Frame

  @offen
  Szenario: Das dringendste Fahrzeug rechnet zuerst
    Angenommen der Häcksler braucht in 10 Sekunden einen neuen Abfahrer
    Und ein anderes Fahrzeug fährt zum Hof
    Dann bekommt der Abfahrer für den Häcksler zuerst Rechenzeit

  @offen
  Szenario: Losfahren, während der Weg noch verbessert wird
    Angenommen ein Abfahrer braucht einen Weg zum Häcksler
    Dann fährt er sofort mit einem vorläufigen Weg los
    Und der Weg wird während der Fahrt verbessert

  @offen
  Szenario: Gleiche Wege werden nicht doppelt berechnet
    Angenommen zwei Abfahrer fahren dieselbe Strecke zum Silo
    Dann wird der Weg nur einmal berechnet
