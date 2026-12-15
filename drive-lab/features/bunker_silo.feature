Feature: The full unloader tips into a bunker silo (lesson 6, decided by the user 2026-12-15)
  The chaff goes into a bunker silo (Fahrsilo), not only to an unloading trigger. The user compacts and pushes it himself
  with a wheel loader or a roller, his way unknown to the Lotse; the Lotse only tips properly: it drives forwards through
  the silo and unloads while it drives, so the load spreads over the length, and out of the other end.
  Only silos open at both ends are used; one closed at one end is not wanted at all (the user, 2026-12-15;
  bunker_silo_ends.feature). The way by road is the same as to an unloading trigger (silo_by_road.feature): it ends at the
  silo's marker. What the game's silo is and how the game tips: drive-lab/notes/bunker-silo.md.

  Background:
    Given one chopper and its unloaders, each a Fendt 1050 with a Cargos 750 (44,500 litres, empty in 14 s while tipping)
    And a bunker silo of the game open at both ends: its inner area by three corners
    And the silo's marker of the network before one of its ends

  Scenario: The silo as the game has it  [TestBunker.testTheSiloFromTheGamesArea, TestBunker.testTheMarkerLiesBeforeAnEnd]
    Given the three corners of its inner area (start, across, along)
    Then the Lotse knows its length, its width inside its walls and where each end is
    And a marker inside the silo, or not before one of its ends, it says so before anybody sets off

  Scenario: A silo closed at one end is not used  [TestBunker.testASiloClosedAtOneEndIsRefused, TestBunkerSilo.testAClosedSiloIsRefused]
    Given the silo's marker before a bunker silo whose ray along its middle hits a wall at its far end
    Then the Lotse says, before anybody sets off, that the silo is closed at one end and it only drives through silos open at both ends
    And nobody drives into it

  Scenario: Lanes across the width  [TestBunker.testLanesAcrossTheWidth]
    Then the rig keeps 0.5 m to each wall
    And there are as many lanes as the wagon's discharge line (2.5 m wide on the Cargos) needs to cover the width less the two 0.5 m
    And in a silo with room for one only it drives in the middle

  Scenario: The heap grows evenly  [TestBunker.testEveryPlaceOnceARound, TestBunker.testTheFarthestInFirst, TestBunker.testThePiecesCoverTheWholeLength]
    Given the places to tip: each lane cut along into pieces no longer than one load covers at the tipping speed
    Then the pieces reach from the end it comes in at to the far end
    And every place gets one load in a round before any place gets a second one
    And in a round the piece farthest in comes first, the lanes taken in turn from one side to the other

  Scenario: As fast as spreads the load  [TestBunker.testTheSpeedSpreadsTheLoad, TestBunkerSilo.testTheLoadSpreadsOverItsPiece]
    Then it drives so fast that the wagon is empty at the end of its piece, at most 8 km/h
    And it tips only while its rear is over its piece and it drives at least half that speed
    And when it has to stop it stops tipping, and tips again when it drives on
    And what is left at the end of its piece it tips on along its lane

  Scenario: Drive through  [TestBunker.testItDrivesThrough, TestBunkerSilo.testDriveThrough]
    Then the rig comes onto its lane before the silo and drives in straight
    And it drives straight through it and out of the other end, and on to the road beyond it
    And it never backs and never touches a wall

  Scenario: The compactor is in the silo, its way unknown  [TestTraffic.testAVehicleWhoseWayNobodyKnows, TestBunkerSilo.testRuleAToTheCompactor]
    Given the user's compactor drives about in the silo
    Then the Lotse sees only where it is: its body is an obstacle that moves
    And rule A holds to it along the unloader's own way, front to rear

  Scenario: It waits outside while its lane is taken  [TestBunker.testItWaitsOutsideWhileTheLaneIsTaken, TestBunker.testAnotherPlaceWhoseLaneIsFree]
    Given the compactor is in the lane of the next place
    Then the next place of the round whose lane is free is taken instead
    And when no lane is free the full one waits at the marker, outside the silo

  Scenario: One in the silo at a time  [TestBunker.testOneInTheSiloAtATime, TestBunkerSilo.testOneInTheSiloAtATime]
    Given a full one comes while another one is in the silo
    Then it waits at the marker until the other one is back on the road
    And two unloaders are never in the silo at once

  Scenario: All of it in the silo  [TestBunkerSilo.testAllOfItLandsInTheSilo]
    Then every litre the wagons tip lands inside the silo's inner area, and they come back empty
    And all of the maize lands in the wagons, nobody touches another, breaks rule A or drives through standing maize

  Scenario: An unloading trigger as before  [TestBunker.testATriggerAsBefore, TestSiloByRoad.testThereAndBack]
    Given the silo is an unloading trigger
    Then the full one unloads standing at the marker, as before

  Scenario: Nothing takes long in one frame  [TestBunker.testTheWaysAreWorkedOutALittleEachFrame]
    Then the ways into and through the silo, one for each lane, are worked out once, a little each frame
    And in the game's Lua that works without coroutines

  Scenario: In the game  [TestGameBunker]
    Then the Lotse finds the map's bunker silos (placeables with the bunker-silo spec, several of one placeable too) and their inner areas
    And it casts the two rays of each with the game's raycastAll: one closed at an end is not used, though a vehicle stands in it
    And it reads the wagon's discharge from the game: litres a second, how wide the line is, where it leaves the wagon
    And it starts tipping as the player's key does, only where the game allows it (else it says why), and stops it

  Scenario: Lesson 6: a full one by road into the silo and back  [TestChallenges]
    Given the field by the road of the user's network and a silo open at both ends at the marker "Silage-2"
    And the user's compactor drives to and fro in it
    Then the full one comes by road, tips through the silo, leaves it and comes back by road
